# SPDX-License-Identifier: AGPL-3.0-or-later
"""Optional Redis adapters behind the app/ports.py contracts.

Enabled only via ``ISGHAA_STORE_BACKEND=redis`` (+ ``ISGHAA_REDIS_URL``);
the default remains in-memory. The ``redis`` package is an optional
dependency (requirements-store.txt) imported lazily by
app/store_backends.py — this module itself only duck-types the client,
so contract tests can drive it with a fake and no server.

Semantics deliberately mirror the in-memory implementations:

* quota reserve judges over-quota on usage BEFORE the deduction and
  deducts atomically (one Lua script, integer milliseconds); over
  quota lowers priority, never rejects; refunds target the
  reservation day and floor at zero;
* queue order is the exact ``jobs.choose_next`` fairness key
  (band: normal/aged-low before fresh low; then the per-identity
  fair round stamped at submit; then arrival), with the same
  global + per-identity waiting caps and explicit refusals;
* finished job records are pruned after the retention window.

Audio locality (honest limit): a job may only be claimed by the
instance that accepted its upload, because the audio is a temp file
on that instance and is deleted after analysis; it is never written
to Redis. Queue members therefore carry the owning instance id, and
each instance heartbeats in Redis. Jobs left queued/running by an
instance whose heartbeat expired are recovered: marked failed
(``SERVICE_SHUTDOWN``) and handed to ``on_dropped`` so the caller
refunds their quota. Cross-instance execution would need the audio
handoff decision in docs/scaling-redis-postgres.md first.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import math
import time
import uuid
from datetime import date, datetime, timezone
from typing import Awaitable, Callable

from .idempotency import (
    CONFLICT,
    MAX_BOUND_KEYS_PER_FINGERPRINT,
    PENDING_STALE_SECONDS,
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

log = logging.getLogger("isghaa.redis_store")

_QUOTA_TTL_SECONDS = 48 * 3600  # reservation day + refund window

# Lua scripts. The marker comment on line 1 lets the test fake dispatch
# on script identity; against a real server the script itself runs.
_RESERVE_LUA = """-- isghaa:quota_reserve
local after = redis.call('INCRBY', KEYS[1], ARGV[1])
if redis.call('TTL', KEYS[1]) < 0 then
  redis.call('EXPIRE', KEYS[1], ARGV[2])
end
return {after - tonumber(ARGV[1]), after}
"""

_REFUND_LUA = """-- isghaa:quota_refund
if redis.call('EXISTS', KEYS[1]) == 0 then return 0 end
local cur = tonumber(redis.call('GET', KEYS[1]) or '0')
local new = math.max(0, cur - tonumber(ARGV[1]))
redis.call('SET', KEYS[1], new, 'KEEPTTL')
return new
"""

# Queue members: '<seq>:<instance_id>:<identity_hash>:<fair_round>:<job_id>'
# (identity hashed, never raw, in the queue sets; the job record
# already carries the identity for ownership checks). Members
# written by older versions ('<seq>:<instance_id>:<job_id>') parse
# with identity_hash='' and fair_round=0, so an upgrade with jobs
# still queued drains them FIFO-in-band instead of stranding them.
_MEMBER_PARSE_LUA = """
local function parse_member(member)
  local seq, instance, idhash, round, job_id = string.match(
    member, '^(%d+):([^:]+):([^:]*):(%d+):(.+)$')
  if seq then
    return tonumber(seq), instance, idhash, tonumber(round), job_id
  end
  seq, instance, job_id = string.match(member, '^(%d+):([^:]+):(.+)$')
  return tonumber(seq), instance, '', 0, job_id
end
"""

# KEYS: normal, low, seq, running.
# ARGV: max_size, score_ms, instance, job_id, priority,
# identity_hash, max_waiting_per_identity, aged_cutoff_ms,
# hard_aged_cutoff_ms.
# Returns {position, fair_round} or {0, refusal}. Capacity caps,
# fair-round stamp, and position are one atomic step. The scans are
# O(waiting) — bounded by the global cap (default 1000) — like the
# position count this replaces.
_SUBMIT_LUA = "-- isghaa:queue_submit\n" + _MEMBER_PARSE_LUA + """
if redis.call('ZCARD', KEYS[1]) + redis.call('ZCARD', KEYS[2])
    >= tonumber(ARGV[1]) then
  return {0, 'queue_full'}
end
local own_waiting, own_in_flight = 0, 0
for k = 1, 3 do
  local key = KEYS[k]
  if k == 3 then key = KEYS[4] end
  local members = redis.call('ZRANGE', key, 0, -1)
  for i = 1, #members do
    local _, _, idhash = parse_member(members[i])
    if idhash == ARGV[6] then
      own_in_flight = own_in_flight + 1
      if k < 3 then own_waiting = own_waiting + 1 end
    end
  end
end
if own_waiting >= tonumber(ARGV[7]) then
  return {0, 'identity_queue_limit'}
end
local seq = redis.call('INCR', KEYS[3])
local round = own_in_flight
local member = string.format('%020d:%s:%s:%d:%s',
  seq, ARGV[3], ARGV[6], round, ARGV[4])
local key = KEYS[1]
if ARGV[5] == 'low' then key = KEYS[2] end
redis.call('ZADD', key, ARGV[2], member)
local aged_cutoff = tonumber(ARGV[8])
local new_band = 0
if ARGV[5] == 'low' and tonumber(ARGV[2]) > aged_cutoff then
  new_band = 1
end
local ahead = 0
for k = 1, 2 do
  local members = redis.call('ZRANGE', KEYS[k], 0, -1, 'WITHSCORES')
  for i = 1, #members, 2 do
    local mseq, _, _, mround = parse_member(members[i])
    if mseq ~= seq then
      local band = 0
      if tonumber(members[i + 1]) <= tonumber(ARGV[9]) then
        band = -1
      elseif k == 2 and tonumber(members[i + 1]) > aged_cutoff then
        band = 1
      end
      if band < new_band
          or (band == new_band and mround < round)
          or (band == new_band and mround == round and mseq < seq) then
        ahead = ahead + 1
      end
    end
  end
end
return {ahead + 1, round}
"""

# Claim mirrors jobs.choose_next exactly over this instance's own
# jobs (audio locality): minimum (band, fair_round, seq). O(waiting)
# scan per claim, bounded by the global cap.
# KEYS: normal, low, running.
# ARGV: instance, aged_cutoff_ms, now_ms, hard_aged_cutoff_ms.
_CLAIM_LUA = "-- isghaa:queue_claim\n" + _MEMBER_PARSE_LUA + """
local instance = ARGV[1]
local aged_cutoff = tonumber(ARGV[2])
local chosen, chosen_key = nil, nil
local best_band, best_round, best_seq = nil, nil, nil
for k = 1, 2 do
  local members = redis.call('ZRANGE', KEYS[k], 0, -1, 'WITHSCORES')
  for i = 1, #members, 2 do
    local seq, owner, _, round = parse_member(members[i])
    if owner == instance then
      local band = 0
      if tonumber(members[i + 1]) <= tonumber(ARGV[4]) then
        band = -1
      elseif k == 2 and tonumber(members[i + 1]) > aged_cutoff then
        band = 1
      end
      if not chosen or band < best_band
          or (band == best_band and round < best_round)
          or (band == best_band and round == best_round
            and seq < best_seq) then
        chosen, chosen_key = members[i], KEYS[k]
        best_band, best_round, best_seq = band, round, seq
      end
    end
  end
end
if not chosen then return false end
redis.call('ZREM', chosen_key, chosen)
redis.call('ZADD', KEYS[3], ARGV[3], chosen)
return chosen
"""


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


class RedisQuota:
    """QuotaPort on Redis: integer-ms counters, 48h TTL per day key."""

    def __init__(self, client, daily_limit_minutes: float,
                 prefix: str = "isghaa") -> None:
        self._client = client
        if not math.isfinite(daily_limit_minutes) or (
            daily_limit_minutes <= 0
        ):
            raise ValueError(
                "daily_limit_minutes must be positive and finite")
        self._limit_ms = _to_ms(daily_limit_minutes * 60.0)
        self._prefix = prefix

    def _key(self, identity: str, day: date) -> str:
        return f"{self._prefix}:quota:{{{identity}}}:{day.isoformat()}"

    def _snapshot(self, identity: str, day: date, used_ms: int,
                  over_quota: bool) -> QuotaSnapshot:
        return QuotaSnapshot(
            daily_limit_minutes=self._limit_ms / 60000.0,
            used_minutes=round(used_ms / 60000.0, 4),
            remaining_minutes=round(
                max(0, self._limit_ms - used_ms) / 60000.0, 4),
            over_quota=over_quota,
            quota_day=day.isoformat(),
        )

    def reserve(self, identity: str, duration_seconds: float) -> QuotaSnapshot:
        today = datetime.now(timezone.utc).date()
        before_ms, after_ms = self._client.eval(
            _RESERVE_LUA, 1, self._key(identity, today),
            _to_ms(duration_seconds), _QUOTA_TTL_SECONDS,
        )
        return self._snapshot(
            identity, today, int(after_ms),
            over_quota=int(before_ms) >= self._limit_ms,
        )

    def refund(self, identity: str, duration_seconds: float,
               quota_day: str | None = None) -> None:
        try:
            day = date.fromisoformat(quota_day) if quota_day else None
        except ValueError:
            day = None
        day = day or datetime.now(timezone.utc).date()
        self._client.eval(
            _REFUND_LUA, 1, self._key(identity, day),
            _to_ms(duration_seconds),
        )

    def snapshot(self, identity: str) -> QuotaSnapshot:
        today = datetime.now(timezone.utc).date()
        used_ms = int(self._client.get(self._key(identity, today)) or 0)
        return self._snapshot(
            identity, today, used_ms,
            over_quota=used_ms >= self._limit_ms,
        )


class RedisJobStore:
    """JobStorePort on Redis: JSON record per job (never audio) plus a
    finished-at sorted-set index driving retention pruning."""

    def __init__(self, client, prefix: str = "isghaa") -> None:
        self._client = client
        self._prefix = prefix

    def _job_key(self, job_id: str) -> str:
        return f"{self._prefix}:job:{{{job_id}}}"

    @property
    def _finished_key(self) -> str:
        return f"{self._prefix}:jobs:finished"

    def put(self, job: Job) -> None:
        self._client.set(self._job_key(job.id),
                         json.dumps(job.to_record()))
        if job.finished_at is not None:
            self._client.zadd(
                self._finished_key,
                {job.id: job.finished_at.timestamp()},
            )

    # Durable store: every transition must be written, unlike the
    # in-memory store where update() is a no-op.
    update = put

    def get(self, job_id: str) -> Job | None:
        raw = self._client.get(self._job_key(job_id))
        if raw is None:
            return None
        try:
            return record_to_job(json.loads(raw))
        except (ValueError, TypeError):
            # Corrupt/legacy-incompatible record: "not found", never
            # a 500. Contents are not logged (identity inside).
            log.warning("corrupt job record in redis store; treating as missing")
            return None

    def delete(self, job_id: str) -> None:
        """Extra (not in the port): roll back a record whose queue
        submission was refused for capacity."""
        self._client.delete(self._job_key(job_id))
        self._client.zrem(self._finished_key, job_id)

    def prune_finished(self, retention_seconds: float) -> int:
        cutoff = time.time() - retention_seconds
        stale = self._client.zrangebyscore(
            self._finished_key, "-inf", f"({cutoff}")
        removed = 0
        for job_id in stale:
            # Delete the record BEFORE the index entry: if the
            # record delete fails, the index entry remains and a
            # later prune retries. The old order (index first)
            # orphaned the record forever on a transient failure
            # — finished results are user data with a retention
            # promise. ZREM stays the race guard for counting:
            # only the pruner that removes the index entry counts
            # it (record deletion itself is idempotent).
            self._client.delete(self._job_key(job_id))
            if self._client.zrem(self._finished_key, job_id):
                removed += 1
        return removed


def _parse_member(member: str) -> tuple[str, str]:
    """Queue member -> (instance_id, job_id). Accepts the current
    '<seq>:<instance>:<identity_hash>:<fair_round>:<job_id>' and the
    legacy '<seq>:<instance>:<job_id>' written before fairness."""
    parts = member.split(":")
    return parts[1], parts[-1]


def _identity_hash(identity: str) -> str:
    # Queue members carry a hash, never the raw identity (the job
    # record already holds it for ownership). 128 bits is far past
    # accidental-collision range for queue fairness grouping.
    return hashlib.sha256(identity.encode("utf-8")).hexdigest()[:32]


class RedisJobQueue:
    """JobQueuePort on Redis sorted sets + in-process workers.

    Waiting/running membership is shared (global capacity, position,
    depth, crash recovery); execution stays on the submitting
    instance (audio locality — see module docstring).
    """

    def __init__(
        self,
        client,
        store,
        *,
        max_concurrency: int,
        max_size: int,
        low_priority_max_wait_seconds: float,
        handler: Callable[[Job], Awaitable[None]],
        prefix: str = "isghaa",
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
        self._client = client
        self.store = store
        self._max_concurrency = max_concurrency
        self._max_size = max_size
        self._max_waiting_per_identity = max_waiting_per_identity
        self._queue_max_wait = queue_max_wait_seconds
        self._low_max_wait = low_priority_max_wait_seconds
        self._handler = handler
        self._prefix = prefix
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

    # -- keys ----------------------------------------------------------
    @property
    def _normal_key(self) -> str:
        return f"{self._prefix}:queue:normal"

    @property
    def _low_key(self) -> str:
        return f"{self._prefix}:queue:low"

    @property
    def _running_key(self) -> str:
        return f"{self._prefix}:queue:running"

    @property
    def _seq_key(self) -> str:
        return f"{self._prefix}:queue:seq"

    def _heartbeat_key(self, instance_id: str) -> str:
        return f"{self._prefix}:instance:{instance_id}"

    def _heartbeat(self) -> None:
        self._client.set(self._heartbeat_key(self.instance_id), "1",
                         px=max(1, int(self._heartbeat_ttl * 1000)))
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
        # Dedicated heartbeat/recovery task: if every worker is busy
        # in a long analysis (> heartbeat TTL), the instance must
        # still heartbeat — otherwise another instance would recover
        # its RUNNING jobs as failed and refund their quota while
        # they are still executing.
        self._heartbeat_task = asyncio.create_task(
            self._heartbeat_loop(), name="isghaa-heartbeat")
        self._workers = [
            asyncio.create_task(self._worker(), name=f"isghaa-worker-{i}")
            for i in range(self._max_concurrency)
        ]
        # Recover jobs orphaned by dead instances before serving.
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
        """Like the in-memory queue: queued own jobs fail terminally,
        audio deleted, returned for quota refund. Running jobs are
        cancelled through the handler (which refunds)."""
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
        dropped: list[Job] = []
        for key in (self._normal_key, self._low_key):
            for member in self._client.zrange(key, 0, -1):
                owner, job_id = _parse_member(member)
                if owner != self.instance_id:
                    continue
                job = self._registry.get(job_id)
                if job is None:
                    # No live job object (should not happen): leave
                    # the member queued so another instance's crash
                    # recovery fails + refunds it once this
                    # heartbeat is gone, instead of stranding the
                    # record queued forever with quota charged.
                    continue
                if not self._client.zrem(key, member):
                    continue
                self._registry.pop(job_id, None)
                job.audio_deleted = delete_audio_file(job.audio_path)
                job.status = "failed"
                job.error = "SERVICE_SHUTDOWN"
                job.finished_at = datetime.now(timezone.utc)
                try:
                    self.store.update(job)
                except Exception:
                    log.exception("job store update failed for job %s",
                                  job.id)
                dropped.append(job)
        try:
            self._client.delete(self._heartbeat_key(self.instance_id))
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
        job.enqueued_at = datetime.now(timezone.utc)
        self._registry[job.id] = job
        now_ms = int(time.time() * 1000)
        try:
            self.store.put(job)
            position, extra = self._client.eval(
                _SUBMIT_LUA, 4,
                self._normal_key, self._low_key, self._seq_key,
                self._running_key,
                self._max_size, now_ms,
                self.instance_id, job.id, job.priority,
                _identity_hash(job.identity),
                self._max_waiting_per_identity,
                now_ms - int(self._low_max_wait * 1000),
                now_ms - int(2 * self._low_max_wait * 1000),
            )
        except BaseException:
            self._registry.pop(job.id, None)
            # The Lua script may have applied before its
            # acknowledgement was lost (connection dropped): the
            # member would otherwise stay queued with no live
            # registry entry while the caller refunds quota and
            # deletes the audio — occupying capacity and the
            # identity's waiting cap until a worker claims it,
            # and risking a second refund from the
            # missing-registry path. Roll it back best-effort,
            # like the record.
            self._remove_member_quietly(job.id)
            self._delete_record_quietly(job.id)
            raise
        if not position:  # explicit refusal (capacity / identity cap)
            self._registry.pop(job.id, None)
            self._delete_record_quietly(job.id)
            refusal = (
                extra if extra in (REFUSAL_QUEUE_FULL,
                                   REFUSAL_IDENTITY_LIMIT)
                else REFUSAL_QUEUE_FULL
            )
            return QueueSubmission(refusal=refusal)
        job.fair_round = int(extra)
        return QueueSubmission(position=int(position))

    def _remove_member_quietly(self, job_id: str) -> None:
        """Best-effort removal of this instance's waiting member
        for ``job_id`` after a failed submit (see submit). A
        malformed member is skipped, never allowed to block the
        rollback of ours; a store failure is logged and the
        member is left for the worker/recovery paths."""
        try:
            for key in (self._normal_key, self._low_key):
                for member in self._client.zrange(key, 0, -1):
                    parts = member.split(":")
                    if (
                        len(parts) >= 3
                        and parts[1] == self.instance_id
                        and parts[-1] == job_id
                    ):
                        self._client.zrem(key, member)
        except Exception:
            log.exception(
                "could not roll back queue member for job %s", job_id)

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
        return (self._client.zcard(self._normal_key)
                + self._client.zcard(self._low_key))

    @property
    def running(self) -> int:
        return self._running

    def expire_waiting(self) -> list[Job]:
        """Fail own jobs that waited past the ceiling. Winning the
        ZREM from a waiting set is the atomic claim race: if a
        worker claimed the job first, the member is in the running
        set and expiry does nothing."""
        now = time.monotonic()
        candidates = {
            job.id: job for job in list(self._registry.values())
            if job.status == "queued"
            and now - job.enqueued_monotonic >= self._queue_max_wait
        }
        if not candidates:
            return []
        expired: list[Job] = []
        for key in (self._normal_key, self._low_key):
            for member in self._client.zrange(key, 0, -1):
                owner, job_id = _parse_member(member)
                job = candidates.get(job_id)
                if owner != self.instance_id or job is None:
                    continue
                if not self._client.zrem(key, member):
                    continue  # claimed first
                candidates.pop(job_id, None)
                self._registry.pop(job_id, None)
                job.audio_deleted = delete_audio_file(job.audio_path)
                job.status = "failed"
                job.error = "QUEUE_WAIT_TIMEOUT"
                job.finished_at = datetime.now(timezone.utc)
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
                        log.exception(
                            "on_dropped failed for job %s", job.id)
        return expired

    # -- crash recovery --------------------------------------------------
    def recover_orphaned(self) -> list[Job]:
        """Fail queued/running jobs of instances whose heartbeat has
        expired, refunding via ``on_dropped``. Their audio (if any
        survived) is on the dead instance's disk, outside this
        record; the startup orphan sweep owns that cleanup."""
        recovered: list[Job] = []
        alive: dict[str, bool] = {}
        for key in (self._normal_key, self._low_key, self._running_key):
            for member in self._client.zrange(key, 0, -1):
                owner, job_id = _parse_member(member)
                if owner == self.instance_id:
                    continue
                if owner not in alive:
                    alive[owner] = bool(
                        self._client.exists(self._heartbeat_key(owner)))
                if alive[owner]:
                    continue
                # Read the record BEFORE winning the ZREM: the
                # refund needs the job's identity/duration, so a
                # transient store failure here must leave the
                # member in place for the next recovery sweep.
                # (Removing first and then failing to read lost
                # the refund permanently — nothing retries a
                # member that is already gone.) Two recoverers
                # may both read; only the ZREM winner refunds.
                try:
                    job = self.store.get(job_id)
                except Exception:
                    log.exception(
                        "orphan job %s unreadable during recovery; "
                        "leaving it for the next sweep", job_id)
                    continue
                if not self._client.zrem(key, member):
                    continue  # another instance recovered it first
                if job is None or job.status in ("succeeded", "failed"):
                    continue
                job.status = "failed"
                job.error = "SERVICE_SHUTDOWN"
                job.finished_at = datetime.now(timezone.utc)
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
                        log.exception(
                            "on_dropped failed for job %s", job.id)
        return recovered

    # -- workers ---------------------------------------------------------
    async def _worker(self) -> None:
        while not self._stopping:
            try:
                aged_cutoff_ms = int(
                    (time.time() - self._low_max_wait) * 1000)
                member = self._client.eval(
                    _CLAIM_LUA, 3,
                    self._normal_key, self._low_key, self._running_key,
                    self.instance_id, aged_cutoff_ms,
                    int(time.time() * 1000),
                    aged_cutoff_ms - int(self._low_max_wait * 1000),
                )
            except asyncio.CancelledError:
                raise
            except Exception:
                # Store outage must not kill the worker; jobs stay
                # queued in Redis and resume when it returns.
                log.exception("queue claim failed; retrying")
                await asyncio.sleep(max(self._poll, 1.0))
                continue
            if member is None:
                await asyncio.sleep(self._poll)
                continue
            _, job_id = _parse_member(member)
            job = self._registry.get(job_id)
            if job is None:
                # Own member but no live job object (should not
                # happen: registry is filled before submit). Fail
                # the record rather than wedge the queue. Isolated:
                # a store failure here must not kill the worker
                # and silently shrink concurrency.
                log.error("claimed job %s missing from registry", job_id)
                try:
                    # Read before removing the running member: if
                    # the read fails transiently, the member stays
                    # and crash recovery after a restart can still
                    # fail + refund the job. Removing first lost
                    # the refund permanently.
                    record = self.store.get(job_id)
                    self._client.zrem(self._running_key, member)
                    if record is not None and record.status not in (
                            "succeeded", "failed"):
                        record.status = "failed"
                        record.error = "SERVICE_SHUTDOWN"
                        record.finished_at = datetime.now(timezone.utc)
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
                    self._client.zrem(self._running_key, member)
                except Exception:
                    log.exception("running-set cleanup failed for %s",
                                  job.id)
                try:
                    self.store.update(job)
                except Exception:
                    log.exception(
                        "job store update failed for job %s", job.id)


# Idempotency claim (app/idempotency.py): key-binding check,
# fingerprint-record check, and pending-record creation as one Lua
# step, so concurrent duplicate uploads cannot both be claimed.
# KEYS: record key, key-binding key, bindings-index set key (all
# hash-tagged by identity hash -> one cluster slot).
# ARGV: fingerprint, job_id, now, expires_at, retention_ttl,
# supersede_job_id ("" for none), pending_stale_before,
# record_key_prefix, identity_hash, key_hash, max_bound_keys.
# Bindings per fingerprint are capped (app/idempotency.py): past
# the cap a rotating key is not bound, so replay-by-fingerprint
# still works but storage cannot grow without bound.
_IDEM_CLAIM_LUA = """-- isghaa:idem_claim
local fingerprint = ARGV[1]
local bound = redis.call('GET', KEYS[2])
if bound and bound ~= fingerprint then
  if redis.call('GET', ARGV[8] .. bound) then
    return {'conflict', ''}
  end
  redis.call('DEL', KEYS[2])
  bound = false
end
local raw = redis.call('GET', KEYS[1])
local function bind(ttl)
  if redis.call('SISMEMBER', KEYS[3], ARGV[10]) == 1
      or redis.call('SCARD', KEYS[3]) < tonumber(ARGV[11]) then
    redis.call('SET', KEYS[2], fingerprint, 'EX', ttl)
    redis.call('SADD', KEYS[3], ARGV[10])
    redis.call('EXPIRE', KEYS[3], ttl)
  end
end
local function new_record()
  local rec = {
    identity_hash = ARGV[9], fingerprint = fingerprint,
    job_id = ARGV[2], state = 'pending', over_quota = false,
    created_at = tonumber(ARGV[3]), updated_at = tonumber(ARGV[3]),
    expires_at = tonumber(ARGV[4]),
  }
  local encoded = cjson.encode(rec)
  redis.call('SET', KEYS[1], encoded, 'EX', tonumber(ARGV[5]))
  bind(tonumber(ARGV[5]))
  return {'claimed', encoded}
end
if not raw then
  return new_record()
end
local rec = cjson.decode(raw)
if ARGV[6] ~= '' and rec.job_id == ARGV[6]
    and (rec.state ~= 'pending'
      or tonumber(rec.updated_at) <= tonumber(ARGV[7])) then
  return new_record()
end
if rec.state ~= 'pending' then
  local ttl = redis.call('TTL', KEYS[1])
  if ttl < 1 then ttl = tonumber(ARGV[5]) end
  bind(ttl)
end
return {'existing', raw}
"""

# ARGV: job_id, priority, over_quota (1/0), queue_position,
# quota_json, now.
_IDEM_COMPLETE_LUA = """-- isghaa:idem_complete
local raw = redis.call('GET', KEYS[1])
if not raw then return 0 end
local rec = cjson.decode(raw)
if rec.job_id ~= ARGV[1] then return 0 end
rec.state = 'complete'
rec.priority = ARGV[2]
rec.over_quota = ARGV[3] == '1'
rec.queue_position = tonumber(ARGV[4])
rec.quota = cjson.decode(ARGV[5])
rec.updated_at = tonumber(ARGV[6])
redis.call('SET', KEYS[1], cjson.encode(rec), 'KEEPTTL')
return 1
"""

# KEYS: record key, bindings-index set key.
# ARGV: job_id, key_binding_key_prefix.
_IDEM_RELEASE_LUA = """-- isghaa:idem_release
local raw = redis.call('GET', KEYS[1])
if not raw then return 0 end
local rec = cjson.decode(raw)
if rec.job_id ~= ARGV[1] or rec.state ~= 'pending' then return 0 end
redis.call('DEL', KEYS[1])
local members = redis.call('SMEMBERS', KEYS[2])
for i = 1, #members do
  redis.call('DEL', ARGV[2] .. members[i])
end
redis.call('DEL', KEYS[2])
return 1
"""


class RedisIdempotencyStore:
    """IdempotencyPort on Redis: one JSON record per (identity,
    fingerprint) plus key->fingerprint bindings, all TTL'd by the
    retention window. Survives restarts and is shared between
    instances, unlike the in-memory store."""

    def __init__(self, client, retention_seconds: float,
                 prefix: str = "isghaa") -> None:
        self._client = client
        self._retention = retention_seconds
        self._prefix = prefix

    def _record_key(self, identity_hash: str, fingerprint: str) -> str:
        return f"{self._prefix}:idem:rec:{{{identity_hash}}}:{fingerprint}"

    def _record_prefix(self, identity_hash: str) -> str:
        return f"{self._prefix}:idem:rec:{{{identity_hash}}}:"

    def _key_key(self, identity_hash: str, key_hash: str) -> str:
        return f"{self._prefix}:idem:key:{{{identity_hash}}}:{key_hash}"

    def _key_prefix(self, identity_hash: str) -> str:
        return f"{self._prefix}:idem:key:{{{identity_hash}}}:"

    def _bindings_key(self, identity_hash: str, fingerprint: str) -> str:
        return f"{self._prefix}:idem:bind:{{{identity_hash}}}:{fingerprint}"

    def claim(self, *, identity_hash, key_hash, fingerprint, job_id,
              supersede_job_id=None):
        now = time.time()
        outcome, raw = self._client.eval(
            _IDEM_CLAIM_LUA, 3,
            self._record_key(identity_hash, fingerprint),
            self._key_key(identity_hash, key_hash),
            self._bindings_key(identity_hash, fingerprint),
            fingerprint, job_id, now, now + self._retention,
            max(1, int(self._retention)), supersede_job_id or "",
            now - PENDING_STALE_SECONDS,
            self._record_prefix(identity_hash), identity_hash, key_hash,
            MAX_BOUND_KEYS_PER_FINGERPRINT,
        )
        try:
            record = (
                IdempotencyRecord.from_dict(json.loads(raw)) if raw else None
            )
        except (ValueError, TypeError):
            # Corrupt stored record: refuse safely (409) rather than
            # 500 or risk a duplicate quota reservation.
            log.warning("corrupt idempotency record in redis; refusing claim")
            return ClaimResult(CONFLICT)
        return ClaimResult(outcome, record)

    def complete(self, *, identity_hash, fingerprint, job_id, priority,
                 over_quota, queue_position, quota) -> bool:
        return bool(self._client.eval(
            _IDEM_COMPLETE_LUA, 1,
            self._record_key(identity_hash, fingerprint),
            job_id, priority, "1" if over_quota else "0",
            queue_position, json.dumps(quota), time.time(),
        ))

    def release(self, *, identity_hash, fingerprint, job_id) -> bool:
        return bool(self._client.eval(
            _IDEM_RELEASE_LUA, 2,
            self._record_key(identity_hash, fingerprint),
            self._bindings_key(identity_hash, fingerprint),
            job_id, self._key_prefix(identity_hash),
        ))

    def prune_expired(self) -> int:
        return 0  # Redis TTLs expire records and bindings.
