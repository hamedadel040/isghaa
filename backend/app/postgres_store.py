# SPDX-License-Identifier: AGPL-3.0-or-later
"""Optional Postgres adapters behind the app/ports.py contracts.

Enabled only via ``ISGHAA_STORE_BACKEND=postgres`` (+
``ISGHAA_POSTGRES_DSN``); the default remains in-memory. ``psycopg``
is an optional dependency (requirements-store.txt) imported lazily by
app/store_backends.py — this module only duck-types a DB-API-ish
connection (autocommit), so contract tests can drive it with a fake
and no server.

Semantics mirror the in-memory implementations (see
app/redis_store.py module docstring): atomic quota reserve judging
over-quota on pre-deduction usage, refund to the reservation day
floored at zero, the exact ``jobs.choose_next`` fairness key
(band, per-identity fair round stamped at submit, arrival) with
global + per-identity waiting caps, retention pruning of
finished records, and crash recovery of jobs whose owning instance
stopped heartbeating. Audio is never stored: the ``record`` jsonb is
``Job.to_record()`` and execution stays on the uploading instance
(audio temp file locality).

One shared connection serialised by one lock: correct and simple for
the first durable step; a connection pool is the scaling follow-up
(docs/scaling-redis-postgres.md). Timestamps are supplied by the
application in UTC, so instances need roughly synchronised clocks.
"""
from __future__ import annotations

import asyncio
import json
import logging
import math
import threading
import time
import uuid
from datetime import date, datetime, timedelta, timezone
from typing import Awaitable, Callable

from .idempotency import (
    CLAIMED,
    CONFLICT,
    EXISTING,
    MAX_BOUND_KEYS_PER_FINGERPRINT,
    STATE_PENDING,
    ClaimResult,
    IdempotencyRecord,
)
from .job_record import record_to_job
from .jobs import (
    DEFAULT_MAX_WAITING_PER_IDENTITY,
    DEFAULT_QUEUE_MAX_WAIT_SECONDS,
    REFUSAL_IDENTITY_LIMIT,
    REFUSAL_QUEUE_FULL,
    Job,
    QueueSubmission,
    delete_audio_file,
)
from .quota import QuotaSnapshot

log = logging.getLogger("isghaa.postgres_store")

SCHEMA_DDL = (
    """
    CREATE TABLE IF NOT EXISTS isghaa_quota_daily (
        identity text NOT NULL,
        quota_day date NOT NULL,
        used_ms bigint NOT NULL DEFAULT 0 CHECK (used_ms >= 0),
        PRIMARY KEY (identity, quota_day)
    )
    """,
    """
    CREATE TABLE IF NOT EXISTS isghaa_jobs (
        id text PRIMARY KEY,
        seq bigint GENERATED ALWAYS AS IDENTITY,
        identity text NOT NULL,
        priority text NOT NULL CHECK (priority IN ('normal','low')),
        over_quota boolean NOT NULL,
        status text NOT NULL
            CHECK (status IN ('queued','running','succeeded','failed')),
        record jsonb NOT NULL,
        instance_id text,
        enqueued_at timestamptz,
        finished_at timestamptz,
        created_at timestamptz NOT NULL DEFAULT now()
    )
    """,
    # Fairness round stamped at submit (app/jobs.py). ADD COLUMN IF
    # NOT EXISTS migrates tables created before fairness; queued
    # legacy rows keep the default 0 and drain FIFO-in-band.
    "ALTER TABLE isghaa_jobs ADD COLUMN IF NOT EXISTS "
    "fair_round integer NOT NULL DEFAULT 0",
    "CREATE INDEX IF NOT EXISTS isghaa_jobs_claim_idx "
    "ON isghaa_jobs (status, instance_id, enqueued_at, seq)",
    # Per-identity waiting-cap / fair-round counts at submit.
    "CREATE INDEX IF NOT EXISTS isghaa_jobs_identity_queue_idx "
    "ON isghaa_jobs (identity, status)",
    # Fairness-order position count at submit.
    "CREATE INDEX IF NOT EXISTS isghaa_jobs_fair_idx "
    "ON isghaa_jobs (status, fair_round, seq)",
    "CREATE INDEX IF NOT EXISTS isghaa_jobs_prune_idx "
    "ON isghaa_jobs (finished_at) WHERE finished_at IS NOT NULL",
    """
    CREATE TABLE IF NOT EXISTS isghaa_instances (
        instance_id text PRIMARY KEY,
        heartbeat_at timestamptz NOT NULL
    )
    """,
    # Idempotency records (app/idempotency.py): one row per
    # (identity, content fingerprint); key bindings point at a
    # fingerprint. Epoch-double timestamps mirror the record shape.
    """
    CREATE TABLE IF NOT EXISTS isghaa_idempotency_records (
        identity_hash text NOT NULL,
        fingerprint text NOT NULL,
        job_id text NOT NULL,
        state text NOT NULL CHECK (state IN ('pending','complete')),
        priority text,
        over_quota boolean NOT NULL DEFAULT false,
        queue_position integer,
        quota jsonb,
        created_at double precision NOT NULL,
        updated_at double precision NOT NULL,
        expires_at double precision NOT NULL,
        PRIMARY KEY (identity_hash, fingerprint)
    )
    """,
    """
    CREATE TABLE IF NOT EXISTS isghaa_idempotency_keys (
        identity_hash text NOT NULL,
        key_hash text NOT NULL,
        fingerprint text NOT NULL,
        PRIMARY KEY (identity_hash, key_hash)
    )
    """,
    # Retention/binding-cap lookups must not seq-scan tables that
    # grow with rotating identities: prune_expired deletes records
    # by expires_at and orphan keys by (identity_hash, fingerprint);
    # the binding cap counts keys per fingerprint; quota prune
    # deletes by day; orphan recovery filters instances by
    # heartbeat age.
    "CREATE INDEX IF NOT EXISTS isghaa_idempotency_records_expires_idx "
    "ON isghaa_idempotency_records (expires_at)",
    "CREATE INDEX IF NOT EXISTS isghaa_idempotency_keys_fingerprint_idx "
    "ON isghaa_idempotency_keys (identity_hash, fingerprint)",
    "CREATE INDEX IF NOT EXISTS isghaa_quota_daily_day_idx "
    "ON isghaa_quota_daily (quota_day)",
    "CREATE INDEX IF NOT EXISTS isghaa_instances_heartbeat_idx "
    "ON isghaa_instances (heartbeat_at)",
)


def ensure_schema(connection) -> None:
    """Create tables if missing (idempotent). Needs DDL permission;
    otherwise pre-create from SCHEMA_DDL / the scaling doc."""
    with connection.cursor() as cur:
        for ddl in SCHEMA_DDL:
            cur.execute(ddl)


def _to_ms(seconds: float) -> int:
    # Ceil, never round: a sub-half-millisecond segment (one WAV
    # frame) rounded to 0 ms and was analysed free forever, while
    # the in-memory adapter charged its exact fraction. Reserve
    # and refund compute the same ceil from the same duration, so
    # a refund still returns exactly what was charged.
    # Negative/NaN/inf durations are refused here exactly as in
    # the in-memory adapter: a negative reservation would mint
    # quota in the shared counter, and the HTTP layer's duration
    # validation must not be the only line of defence.
    if not math.isfinite(seconds) or seconds < 0:
        raise ValueError("duration_seconds must be finite and >= 0")
    return int(math.ceil(seconds * 1000))


def _now() -> datetime:
    return datetime.now(timezone.utc)


class _Base:
    def __init__(self, connection, lock: threading.Lock | None = None):
        self._conn = connection
        self._lock = lock or threading.Lock()

    def _execute(self, sql: str, params=()):
        with self._conn.cursor() as cur:
            cur.execute(sql, params)
            return cur

    def _fetchone(self, sql: str, params=()):
        with self._conn.cursor() as cur:
            cur.execute(sql, params)
            return cur.fetchone()

    def _fetchall(self, sql: str, params=()):
        with self._conn.cursor() as cur:
            cur.execute(sql, params)
            return cur.fetchall()


class PostgresQuota(_Base):
    """QuotaPort on Postgres: one atomic upsert per reservation."""

    def __init__(self, connection, daily_limit_minutes: float,
                 lock: threading.Lock | None = None) -> None:
        super().__init__(connection, lock)
        if not math.isfinite(daily_limit_minutes) or (
            daily_limit_minutes <= 0
        ):
            raise ValueError(
                "daily_limit_minutes must be positive and finite")
        self._limit_ms = _to_ms(daily_limit_minutes * 60.0)
        self._last_cleanup_day: date | None = None

    def _snapshot(self, day: date, used_ms: int,
                  over_quota: bool) -> QuotaSnapshot:
        return QuotaSnapshot(
            daily_limit_minutes=self._limit_ms / 60000.0,
            used_minutes=round(used_ms / 60000.0, 4),
            remaining_minutes=round(
                max(0, self._limit_ms - used_ms) / 60000.0, 4),
            over_quota=over_quota,
            quota_day=day.isoformat(),
        )

    def prune_old(self, keep_days: int = 2) -> None:
        """Delete quota rows older than the refund window.

        Mirrors the Redis adapter's 48h TTL and the in-memory
        adapter's daily sweep: without this, (identity, day) rows
        would accumulate forever — a retention leak the privacy
        policy does not allow. Acquires the lock itself; do not
        call with the lock already held."""
        cutoff = _now().date() - timedelta(days=keep_days)
        with self._lock:
            self._execute(
                """/* isghaa:quota_prune */
                DELETE FROM isghaa_quota_daily WHERE quota_day < %s
                """,
                (cutoff,),
            )

    def reserve(self, identity: str, duration_seconds: float) -> QuotaSnapshot:
        today = _now().date()
        amount = _to_ms(duration_seconds)
        # Opportunistic retention sweep once per day change, like
        # the in-memory adapter; never on every request.
        if self._last_cleanup_day != today:
            self._last_cleanup_day = today
            try:
                self.prune_old()
            except Exception:
                log.exception("quota retention prune failed")
        with self._lock:
            before_ms, after_ms = self._fetchone(
                """/* isghaa:quota_reserve */
                INSERT INTO isghaa_quota_daily (identity, quota_day, used_ms)
                VALUES (%s, %s, %s)
                ON CONFLICT (identity, quota_day) DO UPDATE
                    SET used_ms = isghaa_quota_daily.used_ms + EXCLUDED.used_ms
                RETURNING used_ms - %s AS used_before_ms, used_ms
                """,
                (identity, today, amount, amount),
            )
        return self._snapshot(
            today, int(after_ms),
            over_quota=int(before_ms) >= self._limit_ms,
        )

    def refund(self, identity: str, duration_seconds: float,
               quota_day: str | None = None) -> None:
        try:
            day = date.fromisoformat(quota_day) if quota_day else None
        except ValueError:
            day = None
        day = day or _now().date()
        with self._lock:
            self._execute(
                """/* isghaa:quota_refund */
                UPDATE isghaa_quota_daily
                SET used_ms = GREATEST(0, used_ms - %s)
                WHERE identity = %s AND quota_day = %s
                """,
                (_to_ms(duration_seconds), identity, day),
            )

    def snapshot(self, identity: str) -> QuotaSnapshot:
        today = _now().date()
        with self._lock:
            row = self._fetchone(
                """/* isghaa:quota_snapshot */
                SELECT used_ms FROM isghaa_quota_daily
                WHERE identity = %s AND quota_day = %s
                """,
                (identity, today),
            )
        used_ms = int(row[0]) if row else 0
        return self._snapshot(
            today, used_ms, over_quota=used_ms >= self._limit_ms)


_JOB_UPSERT_SQL = """/* isghaa:job_upsert */
INSERT INTO isghaa_jobs
    (id, identity, priority, over_quota, status, record,
     instance_id, enqueued_at, finished_at, fair_round)
VALUES (%s, %s, %s, %s, %s, %s::jsonb, %s, %s, %s, %s)
ON CONFLICT (id) DO UPDATE SET
    identity = EXCLUDED.identity,
    priority = EXCLUDED.priority,
    over_quota = EXCLUDED.over_quota,
    status = EXCLUDED.status,
    record = EXCLUDED.record,
    fair_round = EXCLUDED.fair_round,
    instance_id = COALESCE(EXCLUDED.instance_id, isghaa_jobs.instance_id),
    enqueued_at = COALESCE(isghaa_jobs.enqueued_at, EXCLUDED.enqueued_at),
    finished_at = EXCLUDED.finished_at
"""


def _job_upsert_params(job: Job) -> tuple:
    return (
        job.id, job.identity, job.priority, job.over_quota, job.status,
        json.dumps(job.to_record()), job.instance_id, job.enqueued_at,
        job.finished_at, job.fair_round,
    )


class PostgresJobStore(_Base):
    """JobStorePort on Postgres: record jsonb + claim/prune columns."""

    def put(self, job: Job) -> None:
        with self._lock:
            self._execute(_JOB_UPSERT_SQL, _job_upsert_params(job))

    update = put  # durable: every transition is written

    def get(self, job_id: str) -> Job | None:
        with self._lock:
            row = self._fetchone(
                """/* isghaa:job_get */
                SELECT record, instance_id, enqueued_at
                FROM isghaa_jobs WHERE id = %s
                """,
                (job_id,),
            )
        if row is None:
            return None
        try:
            record = row[0] if isinstance(row[0], dict) else json.loads(row[0])
            job = record_to_job(record)
        except (ValueError, TypeError):
            log.warning(
                "corrupt job record in postgres store; treating as missing"
            )
            return None
        job.instance_id = row[1]
        job.enqueued_at = row[2]
        return job

    def delete(self, job_id: str) -> None:
        """Extra (not in the port): roll back a refused submission."""
        with self._lock:
            self._execute(
                "/* isghaa:job_delete */ DELETE FROM isghaa_jobs "
                "WHERE id = %s",
                (job_id,),
            )

    def prune_finished(self, retention_seconds: float) -> int:
        cutoff = _now() - timedelta(seconds=retention_seconds)
        with self._lock:
            rows = self._fetchall(
                """/* isghaa:job_prune */
                DELETE FROM isghaa_jobs
                WHERE finished_at IS NOT NULL AND finished_at < %s
                RETURNING id
                """,
                (cutoff,),
            )
        return len(rows)


class PostgresJobQueue(_Base):
    """JobQueuePort on Postgres + in-process workers (own jobs only;
    see module docstring on audio locality and recovery)."""

    def __init__(
        self,
        connection,
        store: PostgresJobStore,
        *,
        max_concurrency: int,
        max_size: int,
        low_priority_max_wait_seconds: float,
        handler: Callable[[Job], Awaitable[None]],
        lock: threading.Lock | None = None,
        on_dropped: Callable[[Job], None] | None = None,
        poll_interval_seconds: float = 0.05,
        heartbeat_ttl_seconds: float = 30,
        recovery_interval_seconds: float = 30.0,
        instance_id: str | None = None,
        max_waiting_per_identity: int = DEFAULT_MAX_WAITING_PER_IDENTITY,
        queue_max_wait_seconds: float = DEFAULT_QUEUE_MAX_WAIT_SECONDS,
    ) -> None:
        if max_waiting_per_identity <= 0:
            raise ValueError("max_waiting_per_identity must be positive")
        if not math.isfinite(queue_max_wait_seconds) or (
            queue_max_wait_seconds <= 0
        ):
            raise ValueError(
                "queue_max_wait_seconds must be positive and finite")
        super().__init__(connection, lock)
        self.store = store
        self._max_concurrency = max_concurrency
        self._max_size = max_size
        self._max_waiting_per_identity = max_waiting_per_identity
        self._queue_max_wait = queue_max_wait_seconds
        self._low_max_wait = low_priority_max_wait_seconds
        self._handler = handler
        self._on_dropped = on_dropped
        self._poll = poll_interval_seconds
        self._heartbeat_ttl = heartbeat_ttl_seconds
        self._recovery_interval = recovery_interval_seconds
        self.instance_id = instance_id or uuid.uuid4().hex
        self._registry: dict[str, Job] = {}
        self._running = 0
        self._workers: list[asyncio.Task] = []
        self._heartbeat_task: asyncio.Task | None = None
        self._stopping = False
        self._last_heartbeat = 0.0
        self._last_recovery = 0.0

    def _heartbeat(self) -> None:
        with self._lock:
            self._execute(
                """/* isghaa:instance_heartbeat */
                INSERT INTO isghaa_instances (instance_id, heartbeat_at)
                VALUES (%s, %s)
                ON CONFLICT (instance_id) DO UPDATE
                    SET heartbeat_at = EXCLUDED.heartbeat_at
                """,
                (self.instance_id, _now()),
            )
        self._last_heartbeat = time.monotonic()

    # -- lifecycle -----------------------------------------------------
    async def start(self) -> None:
        if self._workers or self._heartbeat_task is not None:
            # Already running (re-entered lifespan): a second
            # start would leak a duplicate worker pool +
            # heartbeat task that stop() no longer tracks.
            return
        self._stopping = False
        self._heartbeat()
        # Dedicated heartbeat/recovery task (see redis_store): busy
        # workers must not let the heartbeat lapse, or another
        # instance recovers RUNNING jobs and refunds them mid-flight.
        self._heartbeat_task = asyncio.create_task(
            self._heartbeat_loop(), name="isghaa-heartbeat")
        self._workers = [
            asyncio.create_task(self._worker(), name=f"isghaa-worker-{i}")
            for i in range(self._max_concurrency)
        ]
        try:
            self.recover_orphaned()
        except Exception:
            log.exception("orphan recovery failed at startup")
        self._last_recovery = time.monotonic()

    async def _heartbeat_loop(self) -> None:
        while not self._stopping:
            await asyncio.sleep(min(
                max(self._heartbeat_ttl / 3, 0.01),
                max(0.05, self._queue_max_wait / 4),
            ))
            if self._stopping:
                break
            try:
                self._heartbeat()
                self.expire_waiting()
                now = time.monotonic()
                if now - self._last_recovery >= self._recovery_interval:
                    self._last_recovery = now
                    self.recover_orphaned()
            except asyncio.CancelledError:
                raise
            except Exception:
                log.exception("heartbeat/recovery failed; retrying")

    async def stop(self) -> list[Job]:
        self._stopping = True
        if self._heartbeat_task is not None:
            self._heartbeat_task.cancel()
            try:
                await self._heartbeat_task
            except asyncio.CancelledError:
                pass
            self._heartbeat_task = None
        for task in self._workers:
            task.cancel()
        for task in self._workers:
            try:
                await task
            except asyncio.CancelledError:
                pass
            except Exception:
                # A worker whose handler raised something other
                # than CancelledError during shutdown (e.g. the
                # quota-refund store failing) must not abort
                # stop(): the remaining workers, the queued-job
                # drain, and the caller's refunds still have to run.
                log.exception("worker raised during shutdown")
        self._workers = []
        with self._lock:
            rows = self._fetchall(
                """/* isghaa:queue_own_queued */
                SELECT id FROM isghaa_jobs
                WHERE status = 'queued' AND instance_id = %s
                ORDER BY seq
                """,
                (self.instance_id,),
            )
        dropped: list[Job] = []
        for (job_id,) in rows:
            job = self._registry.pop(job_id, None)
            if job is None:
                continue
            job.audio_deleted = delete_audio_file(job.audio_path)
            job.status = "failed"
            job.error = "SERVICE_SHUTDOWN"
            job.finished_at = _now()
            try:
                self.store.update(job)
            except Exception:
                log.exception("job store update failed for job %s", job.id)
            dropped.append(job)
        try:
            with self._lock:
                self._execute(
                    "/* isghaa:instance_delete */ "
                    "DELETE FROM isghaa_instances WHERE instance_id = %s",
                    (self.instance_id,),
                )
        except Exception:
            log.exception("heartbeat delete failed")
        return dropped

    # -- producer / lookup ---------------------------------------------
    async def submit(self, job: Job) -> QueueSubmission:
        if self._stopping:
            # Shutdown race: accepting now would strand the job
            # queued with its audio on this disk and no worker to
            # run it (recovery would only fail it after the
            # heartbeat TTL). Refuse like a full queue: the caller
            # refunds quota and deletes the audio.
            return QueueSubmission(refusal=REFUSAL_QUEUE_FULL)
        job.instance_id = self.instance_id
        job.enqueued_monotonic = time.monotonic()
        job.enqueued_at = _now()
        self._registry[job.id] = job
        try:
            with self._lock:
                # Capacity caps + fair-round stamp + insert in one
                # transaction under an advisory lock, so concurrent
                # instances cannot race past either cap or stamp
                # two jobs of one identity with the same round.
                self._execute("/* isghaa:tx_begin */ BEGIN")
                try:
                    self._execute(
                        "/* isghaa:queue_submit_lock */ "
                        "SELECT pg_advisory_xact_lock("
                        "hashtext('isghaa-queue-submit'))"
                    )
                    (queued,) = self._fetchone(
                        """/* isghaa:queue_count */
                        SELECT count(*) FROM isghaa_jobs
                        WHERE status = 'queued'
                        """
                    )
                    if queued >= self._max_size:
                        self._execute(
                            "/* isghaa:tx_rollback */ ROLLBACK")
                        self._registry.pop(job.id, None)
                        return QueueSubmission(
                            refusal=REFUSAL_QUEUE_FULL)
                    own_waiting, own_in_flight = self._fetchone(
                        """/* isghaa:queue_identity_counts */
                        SELECT
                          count(*) FILTER (WHERE status = 'queued'),
                          count(*)
                        FROM isghaa_jobs
                        WHERE identity = %s
                          AND status IN ('queued', 'running')
                        """,
                        (job.identity,),
                    )
                    if own_waiting >= self._max_waiting_per_identity:
                        self._execute(
                            "/* isghaa:tx_rollback */ ROLLBACK")
                        self._registry.pop(job.id, None)
                        return QueueSubmission(
                            refusal=REFUSAL_IDENTITY_LIMIT)
                    job.fair_round = int(own_in_flight)
                    self._execute(_JOB_UPSERT_SQL,
                                  _job_upsert_params(job))
                    aged_cutoff = _now() - timedelta(
                        seconds=self._low_max_wait)
                    hard_aged_cutoff = _now() - timedelta(
                        seconds=2 * self._low_max_wait)
                    my_band = 1 if job.priority == "low" else 0
                    (ahead,) = self._fetchone(
                        """/* isghaa:queue_position_fair */
                        SELECT count(*) FROM isghaa_jobs
                        WHERE status = 'queued' AND id <> %s
                          AND (
                            CASE WHEN enqueued_at <= %s THEN -1
                                 WHEN priority = 'low'
                                      AND enqueued_at > %s
                                 THEN 1 ELSE 0 END,
                            fair_round, seq
                          ) < (%s, %s,
                               (SELECT seq FROM isghaa_jobs
                                WHERE id = %s))
                        """,
                        (job.id, hard_aged_cutoff, aged_cutoff,
                         my_band, job.fair_round, job.id),
                    )
                    self._execute("/* isghaa:tx_commit */ COMMIT")
                    return QueueSubmission(position=int(ahead) + 1)
                except BaseException:
                    try:
                        self._execute(
                            "/* isghaa:tx_rollback */ ROLLBACK")
                    except Exception:
                        pass
                    raise
        except BaseException:
            self._registry.pop(job.id, None)
            # COMMIT may have applied before its acknowledgement
            # was lost (connection dropped): the row would
            # otherwise stay queued with no live registry entry
            # while the caller refunds quota and deletes the
            # audio — occupying capacity and the identity's
            # waiting cap, and the worker's missing-registry
            # path would refund a second time. Roll the row back
            # best-effort (mirrors the Redis adapter); if the
            # transaction truly rolled back there is no row and
            # the delete is a no-op.
            self._delete_record_quietly(job.id)
            raise

    def _delete_record_quietly(self, job_id: str) -> None:
        delete = getattr(self.store, "delete", None)
        if delete is None:
            return
        try:
            delete(job_id)
        except Exception:
            log.exception("could not roll back job record %s", job_id)

    def get(self, job_id: str) -> Job | None:
        return self.store.get(job_id)

    def prune_finished(self, retention_seconds: float) -> int:
        return self.store.prune_finished(retention_seconds)

    @property
    def depth(self) -> int:
        with self._lock:
            (queued,) = self._fetchone(
                """/* isghaa:queue_count */
                SELECT count(*) FROM isghaa_jobs WHERE status = 'queued'
                """
            )
        return int(queued)

    @property
    def running(self) -> int:
        return self._running

    def expire_waiting(self) -> list[Job]:
        """Fail own jobs that waited past the ceiling. The status
        flip is atomic (queued -> failed, own instance only), so a
        worker claim racing expiry wins or loses exactly once."""
        now = time.monotonic()
        candidates = [
            job for job in list(self._registry.values())
            if job.status == "queued"
            and now - job.enqueued_monotonic >= self._queue_max_wait
        ]
        expired: list[Job] = []
        for job in candidates:
            with self._lock:
                row = self._fetchone(
                    """/* isghaa:queue_expire_one */
                    UPDATE isghaa_jobs SET status = 'failed'
                    WHERE id = %s AND status = 'queued'
                      AND instance_id = %s
                    RETURNING id
                    """,
                    (job.id, self.instance_id),
                )
            if row is None:
                continue  # claimed first
            self._registry.pop(job.id, None)
            job.audio_deleted = delete_audio_file(job.audio_path)
            job.status = "failed"
            job.error = "QUEUE_WAIT_TIMEOUT"
            job.finished_at = _now()
            try:
                self.store.update(job)
            except Exception:
                log.exception(
                    "job store update failed for job %s", job.id)
            log.warning(
                "job %s expired in queue; audio deleted, quota "
                "refunded", job.id)
            expired.append(job)
            if self._on_dropped is not None:
                try:
                    self._on_dropped(job)
                except Exception:
                    log.exception("on_dropped failed for job %s", job.id)
        return expired

    # -- crash recovery --------------------------------------------------
    def recover_orphaned(self) -> list[Job]:
        cutoff = _now() - timedelta(seconds=self._heartbeat_ttl)
        with self._lock:
            rows = self._fetchall(
                """/* isghaa:queue_orphans */
                SELECT id FROM isghaa_jobs
                WHERE status IN ('queued', 'running')
                  AND instance_id IS NOT NULL
                  AND instance_id <> %s
                  AND instance_id NOT IN (
                      SELECT instance_id FROM isghaa_instances
                      WHERE heartbeat_at > %s)
                """,
                (self.instance_id, cutoff),
            )
            # Dead instances' heartbeat rows otherwise accumulate
            # one per process restart forever (each start mints a
            # fresh instance id); prune them with the recovery
            # that just proved them dead.
            self._execute(
                """/* isghaa:instance_prune */
                DELETE FROM isghaa_instances
                WHERE heartbeat_at <= %s AND instance_id <> %s
                """,
                (cutoff, self.instance_id),
            )
        recovered: list[Job] = []
        for (job_id,) in rows:
            # Read the record BEFORE flipping the status: the
            # refund needs the job's identity/duration, so a
            # transient store failure here must leave the row
            # queued/running for the next recovery sweep.
            # (Flipping first and then failing to read lost the
            # refund permanently — a 'failed' row is never
            # retried.) Two recoverers may both read; only the
            # one whose UPDATE flips the status refunds.
            try:
                job = self.store.get(job_id)
            except Exception:
                log.exception(
                    "orphan job %s unreadable during recovery; "
                    "leaving it for the next sweep", job_id)
                continue
            with self._lock:
                row = self._fetchone(
                    """/* isghaa:queue_recover_one */
                    UPDATE isghaa_jobs SET status = 'failed'
                    WHERE id = %s AND status IN ('queued', 'running')
                    RETURNING id
                    """,
                    (job_id,),
                )
            if row is None or job is None:
                # Another recoverer won, the job finished meanwhile,
                # or the record is corrupt/missing (flipped above
                # so it is not rescanned forever; no refund is
                # possible without the record).
                continue
            job.status = "failed"
            job.error = "SERVICE_SHUTDOWN"
            job.finished_at = _now()
            try:
                self.store.update(job)
            except Exception:
                log.exception(
                    "job store update failed for job %s", job.id)
            recovered.append(job)
            if self._on_dropped is not None:
                try:
                    self._on_dropped(job)
                except Exception:
                    log.exception("on_dropped failed for job %s", job.id)
        return recovered

    # -- workers ---------------------------------------------------------
    def _claim(self) -> str | None:
        aged_cutoff = _now() - timedelta(seconds=self._low_max_wait)
        hard_aged_cutoff = _now() - timedelta(
            seconds=2 * self._low_max_wait)
        with self._lock:
            row = self._fetchone(
                """/* isghaa:queue_claim */
                WITH ranked AS (
                    SELECT id,
                           CASE WHEN enqueued_at <= %s THEN -1
                                WHEN priority = 'low'
                                     AND enqueued_at > %s
                                THEN 1 ELSE 0 END AS band,
                           fair_round, seq
                    FROM isghaa_jobs
                    WHERE status = 'queued' AND instance_id = %s
                    FOR UPDATE SKIP LOCKED
                ), next AS (
                    SELECT id FROM ranked
                    ORDER BY band, fair_round, seq
                    LIMIT 1
                )
                UPDATE isghaa_jobs j
                SET status = 'running',
                    record = jsonb_set(j.record, '{status}', '"running"')
                FROM next
                WHERE j.id = next.id
                RETURNING j.id
                """,
                (hard_aged_cutoff, aged_cutoff, self.instance_id),
            )
        return row[0] if row else None

    async def _worker(self) -> None:
        while not self._stopping:
            try:
                job_id = self._claim()
            except asyncio.CancelledError:
                raise
            except Exception:
                log.exception("queue claim failed; retrying")
                await asyncio.sleep(max(self._poll, 1.0))
                continue
            if job_id is None:
                await asyncio.sleep(self._poll)
                continue
            job = self._registry.get(job_id)
            if job is None:
                # Isolated: a store failure here must not kill the
                # worker and silently shrink concurrency.
                log.error("claimed job %s missing from registry", job_id)
                try:
                    record = self.store.get(job_id)
                    if record is not None and record.status not in (
                            "succeeded", "failed"):
                        record.status = "failed"
                        record.error = "SERVICE_SHUTDOWN"
                        record.finished_at = _now()
                        try:
                            self.store.update(record)
                        except Exception:
                            log.exception(
                                "job store update failed for job %s",
                                record.id)
                        if self._on_dropped is not None:
                            self._on_dropped(record)
                except Exception:
                    log.exception(
                        "missing-registry cleanup failed for job %s",
                        job_id)
                continue
            self._running += 1
            try:
                await self._handler(job)
            except asyncio.CancelledError:
                raise
            except Exception:
                log.exception("job handler failed for job %s", job.id)
            finally:
                self._running -= 1
                self._registry.pop(job.id, None)
                try:
                    self.store.update(job)
                except Exception:
                    log.exception(
                        "job store update failed for job %s", job.id)


class PostgresIdempotencyStore(_Base):
    """IdempotencyPort on Postgres (app/idempotency.py semantics).

    ``claim`` runs in one transaction under an advisory lock (like
    queue submit), so the key-binding check, fingerprint check, and
    pending-record insert are atomic across instances. Records
    survive restarts; expiry is enforced on read and by
    ``prune_expired``.
    """

    def __init__(self, connection, retention_seconds: float,
                 lock: threading.Lock | None = None) -> None:
        super().__init__(connection, lock)
        self._retention = retention_seconds

    # -- row helpers (lock held by caller) ------------------------------
    def _get_record(self, identity_hash: str,
                    fingerprint: str) -> IdempotencyRecord | None:
        row = self._fetchone(
            """/* isghaa:idem_get_record */
            SELECT job_id, state, priority, over_quota, queue_position,
                   quota, created_at, updated_at, expires_at
            FROM isghaa_idempotency_records
            WHERE identity_hash = %s AND fingerprint = %s
            """,
            (identity_hash, fingerprint),
        )
        if row is None:
            return None
        quota = row[5]
        if isinstance(quota, str):
            quota = json.loads(quota)
        return IdempotencyRecord(
            identity_hash=identity_hash,
            fingerprint=fingerprint,
            job_id=row[0],
            state=row[1],
            priority=row[2],
            over_quota=bool(row[3]),
            queue_position=row[4],
            quota=quota,
            created_at=float(row[6]),
            updated_at=float(row[7]),
            expires_at=float(row[8]),
        )

    def _delete_record(self, identity_hash: str, fingerprint: str) -> None:
        self._execute(
            """/* isghaa:idem_delete_record */
            DELETE FROM isghaa_idempotency_records
            WHERE identity_hash = %s AND fingerprint = %s
            """,
            (identity_hash, fingerprint),
        )
        self._execute(
            """/* isghaa:idem_delete_keys */
            DELETE FROM isghaa_idempotency_keys
            WHERE identity_hash = %s AND fingerprint = %s
            """,
            (identity_hash, fingerprint),
        )

    def _live_record(self, identity_hash: str, fingerprint: str,
                     now: float) -> IdempotencyRecord | None:
        record = self._get_record(identity_hash, fingerprint)
        if record is not None and record.expires_at <= now:
            self._delete_record(identity_hash, fingerprint)
            return None
        return record

    def _put_record(self, record: IdempotencyRecord) -> None:
        self._execute(
            """/* isghaa:idem_put_record */
            INSERT INTO isghaa_idempotency_records
                (identity_hash, fingerprint, job_id, state, priority,
                 over_quota, queue_position, quota, created_at,
                 updated_at, expires_at)
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s::jsonb, %s, %s, %s)
            ON CONFLICT (identity_hash, fingerprint) DO UPDATE SET
                job_id = EXCLUDED.job_id,
                state = EXCLUDED.state,
                priority = EXCLUDED.priority,
                over_quota = EXCLUDED.over_quota,
                queue_position = EXCLUDED.queue_position,
                quota = EXCLUDED.quota,
                created_at = EXCLUDED.created_at,
                updated_at = EXCLUDED.updated_at,
                expires_at = EXCLUDED.expires_at
            """,
            (
                record.identity_hash, record.fingerprint, record.job_id,
                record.state, record.priority, record.over_quota,
                record.queue_position,
                json.dumps(record.quota) if record.quota is not None
                else None,
                record.created_at, record.updated_at, record.expires_at,
            ),
        )

    def _bind_key(self, identity_hash: str, key_hash: str,
                  fingerprint: str) -> None:
        # Per-record binding cap (app/idempotency.py), checked
        # inside claim's advisory-lock transaction so concurrent
        # instances cannot race past it. A key already bound to
        # this fingerprint always stays bound.
        row = self._fetchone(
            """/* isghaa:idem_count_keys */
            SELECT count(*) FROM isghaa_idempotency_keys
            WHERE identity_hash = %s AND fingerprint = %s
              AND key_hash <> %s
            """,
            (identity_hash, fingerprint, key_hash),
        )
        if row is not None and int(row[0]) >= (
            MAX_BOUND_KEYS_PER_FINGERPRINT
        ):
            return
        self._execute(
            """/* isghaa:idem_bind_key */
            INSERT INTO isghaa_idempotency_keys
                (identity_hash, key_hash, fingerprint)
            VALUES (%s, %s, %s)
            ON CONFLICT (identity_hash, key_hash) DO UPDATE SET
                fingerprint = EXCLUDED.fingerprint
            """,
            (identity_hash, key_hash, fingerprint),
        )

    # -- port ------------------------------------------------------------
    def claim(self, *, identity_hash, key_hash, fingerprint, job_id,
              supersede_job_id=None) -> ClaimResult:
        now = time.time()
        with self._lock:
            self._execute("/* isghaa:tx_begin */ BEGIN")
            try:
                self._execute(
                    "/* isghaa:idem_claim_lock */ "
                    "SELECT pg_advisory_xact_lock("
                    "hashtext('isghaa-idempotency'))"
                )
                row = self._fetchone(
                    """/* isghaa:idem_get_key */
                    SELECT fingerprint FROM isghaa_idempotency_keys
                    WHERE identity_hash = %s AND key_hash = %s
                    """,
                    (identity_hash, key_hash),
                )
                bound = row[0] if row else None
                if bound is not None and bound != fingerprint:
                    if self._live_record(identity_hash, bound,
                                         now) is not None:
                        self._execute(
                            "/* isghaa:tx_rollback */ ROLLBACK")
                        return ClaimResult(CONFLICT)
                    bound = None  # expired: the key is free again
                existing = self._live_record(
                    identity_hash, fingerprint, now)
                if existing is None or (
                    supersede_job_id is not None
                    and existing.job_id == supersede_job_id
                    and (not existing.is_pending
                         or existing.pending_is_stale(now))
                ):
                    record = IdempotencyRecord(
                        identity_hash=identity_hash,
                        fingerprint=fingerprint,
                        job_id=job_id,
                        state=STATE_PENDING,
                        created_at=now,
                        updated_at=now,
                        expires_at=now + self._retention,
                    )
                    self._put_record(record)
                    self._bind_key(identity_hash, key_hash, fingerprint)
                    self._execute("/* isghaa:tx_commit */ COMMIT")
                    return ClaimResult(CLAIMED, record)
                if not existing.is_pending:
                    self._bind_key(identity_hash, key_hash, fingerprint)
                self._execute("/* isghaa:tx_commit */ COMMIT")
                return ClaimResult(EXISTING, existing)
            except BaseException:
                try:
                    self._execute("/* isghaa:tx_rollback */ ROLLBACK")
                except Exception:
                    pass
                raise

    def complete(self, *, identity_hash, fingerprint, job_id, priority,
                 over_quota, queue_position, quota) -> bool:
        now = time.time()
        with self._lock:
            row = self._fetchone(
                """/* isghaa:idem_complete */
                UPDATE isghaa_idempotency_records
                SET state = 'complete', priority = %s,
                    over_quota = %s, queue_position = %s,
                    quota = %s::jsonb, updated_at = %s
                WHERE identity_hash = %s AND fingerprint = %s
                  AND job_id = %s AND expires_at > %s
                RETURNING job_id
                """,
                (priority, over_quota, queue_position,
                 json.dumps(quota), now, identity_hash, fingerprint,
                 job_id, now),
            )
        return row is not None

    def release(self, *, identity_hash, fingerprint, job_id) -> bool:
        with self._lock:
            row = self._fetchone(
                """/* isghaa:idem_release */
                DELETE FROM isghaa_idempotency_records
                WHERE identity_hash = %s AND fingerprint = %s
                  AND job_id = %s AND state = 'pending'
                RETURNING job_id
                """,
                (identity_hash, fingerprint, job_id),
            )
            if row is None:
                return False
            self._execute(
                """/* isghaa:idem_delete_keys */
                DELETE FROM isghaa_idempotency_keys
                WHERE identity_hash = %s AND fingerprint = %s
                """,
                (identity_hash, fingerprint),
            )
        return True

    def prune_expired(self) -> int:
        now = time.time()
        with self._lock:
            rows = self._fetchall(
                """/* isghaa:idem_prune_records */
                DELETE FROM isghaa_idempotency_records
                WHERE expires_at <= %s
                RETURNING identity_hash, fingerprint
                """,
                (now,),
            )
            self._execute(
                """/* isghaa:idem_prune_keys */
                DELETE FROM isghaa_idempotency_keys k
                WHERE NOT EXISTS (
                    SELECT 1 FROM isghaa_idempotency_records r
                    WHERE r.identity_hash = k.identity_hash
                      AND r.fingerprint = k.fingerprint)
                """
            )
        return len(rows)
