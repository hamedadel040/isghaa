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
* queue order is normal-before-low with the same anti-starvation
  rule as ``jobs.choose_next`` (promote only when the oldest waiting
  job overall is an aged low job);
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
import json
import logging
import time
import uuid
from datetime import date, datetime, timezone
from typing import Awaitable, Callable

from .idempotency import (
    CONFLICT,
    PENDING_STALE_SECONDS,
    ClaimResult,
    IdempotencyRecord,
)
from .job_record import record_to_job
from .jobs import PRIORITY_LOW, PRIORITY_NORMAL, Job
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

_SUBMIT_LUA = """-- isghaa:queue_submit
if redis.call('ZCARD', KEYS[1]) + redis.call('ZCARD', KEYS[2])
    >= tonumber(ARGV[1]) then
  return false
end
local seq = redis.call('INCR', KEYS[3])
local member = string.format('%020d:%s:%s', seq, ARGV[3], ARGV[4])
local key = KEYS[1]
if ARGV[5] == 'low' then key = KEYS[2] end
redis.call('ZADD', key, ARGV[2], member)
local ahead = 0
local function count_earlier(k)
  local members = redis.call('ZRANGE', k, 0, -1)
  for i = 1, #members do
    if tonumber(string.match(members[i], '^(%d+):')) < seq then
      ahead = ahead + 1
    end
  end
end
if ARGV[5] == 'normal' then
  count_earlier(KEYS[1])
else
  count_earlier(KEYS[1])
  count_earlier(KEYS[2])
end
return ahead + 1
"""

# Claim mirrors jobs.choose_next exactly: promote an aged low job only
# when it is the oldest waiting job overall; else oldest normal; else
# oldest low. Only this instance's jobs are claimable (audio locality).
_CLAIM_LUA = """-- isghaa:queue_claim
local instance = ARGV[1]
local aged_cutoff = tonumber(ARGV[2])
local function first_own(key)
  local members = redis.call('ZRANGE', key, 0, -1, 'WITHSCORES')
  for i = 1, #members, 2 do
    if string.match(members[i], '^%d+:([^:]+):') == instance then
      return members[i], tonumber(members[i + 1])
    end
  end
  return nil, nil
end
local low_member, low_score = first_own(KEYS[2])
local normal_member, normal_score = first_own(KEYS[1])
local chosen, chosen_key = nil, nil
if low_member and low_score <= aged_cutoff
    and (not normal_member or low_score < normal_score
      or (low_score == normal_score and low_member < normal_member)) then
  chosen, chosen_key = low_member, KEYS[2]
elseif normal_member then
  chosen, chosen_key = normal_member, KEYS[1]
elseif low_member then
  chosen, chosen_key = low_member, KEYS[2]
end
if not chosen then return false end
redis.call('ZREM', chosen_key, chosen)
redis.call('ZADD', KEYS[3], ARGV[3], chosen)
return chosen
"""


def _to_ms(seconds: float) -> int:
    return int(round(seconds * 1000))


class RedisQuota:
    """QuotaPort on Redis: integer-ms counters, 48h TTL per day key."""

    def __init__(self, client, daily_limit_minutes: float,
                 prefix: str = "isghaa") -> None:
        self._client = client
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
            # ZREM is the race guard: only the pruner that removes
            # the index entry counts (and deletes) the record.
            if self._client.zrem(self._finished_key, job_id):
                self._client.delete(self._job_key(job_id))
                removed += 1
        return removed


def _parse_member(member: str) -> tuple[str, str]:
    """'<seq>:<instance_id>:<job_id>' -> (instance_id, job_id)."""
    _, instance_id, job_id = member.split(":", 2)
    return instance_id, job_id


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
    ) -> None:
        self._client = client
        self.store = store
        self._max_concurrency = max_concurrency
        self._max_size = max_size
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
            await asyncio.sleep(max(self._heartbeat_ttl / 3, 0.01))
            if self._stopping:
                break
            try:
                self._heartbeat()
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
        self._workers = []
        dropped: list[Job] = []
        for key in (self._normal_key, self._low_key):
            for member in self._client.zrange(key, 0, -1):
                owner, job_id = _parse_member(member)
                if owner != self.instance_id:
                    continue
                if not self._client.zrem(key, member):
                    continue
                job = self._registry.pop(job_id, None)
                if job is None:
                    continue
                job.audio_path.unlink(missing_ok=True)
                job.audio_deleted = not job.audio_path.exists()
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
    async def submit(self, job: Job) -> int | None:
        if self._stopping:
            # Shutdown race: accepting now would strand the job
            # queued with its audio on this disk and no worker to
            # run it (recovery would only fail it after the
            # heartbeat TTL). Refuse like a full queue: the caller
            # refunds quota and deletes the audio.
            return None
        job.instance_id = self.instance_id
        job.enqueued_at = datetime.now(timezone.utc)
        self._registry[job.id] = job
        try:
            self.store.put(job)
            position = self._client.eval(
                _SUBMIT_LUA, 3,
                self._normal_key, self._low_key, self._seq_key,
                self._max_size, int(time.time() * 1000),
                self.instance_id, job.id, job.priority,
            )
        except BaseException:
            self._registry.pop(job.id, None)
            self._delete_record_quietly(job.id)
            raise
        if position is None:  # queue genuinely full (capacity)
            self._registry.pop(job.id, None)
            self._delete_record_quietly(job.id)
            return None
        return int(position)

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
                if not self._client.zrem(key, member):
                    continue  # another instance recovered it first
                job = self.store.get(job_id)
                if job is None or job.status in ("succeeded", "failed"):
                    continue
                job.status = "failed"
                job.error = "SERVICE_SHUTDOWN"
                job.finished_at = datetime.now(timezone.utc)
                self.store.update(job)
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
                # the record rather than wedge the queue.
                log.error("claimed job %s missing from registry", job_id)
                self._client.zrem(self._running_key, member)
                record = self.store.get(job_id)
                if record is not None and record.status not in (
                        "succeeded", "failed"):
                    record.status = "failed"
                    record.error = "SERVICE_SHUTDOWN"
                    record.finished_at = datetime.now(timezone.utc)
                    self.store.update(record)
                    if self._on_dropped is not None:
                        self._on_dropped(record)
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
# record_key_prefix, identity_hash, key_hash.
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
local function new_record()
  local rec = {
    identity_hash = ARGV[9], fingerprint = fingerprint,
    job_id = ARGV[2], state = 'pending', over_quota = false,
    created_at = tonumber(ARGV[3]), updated_at = tonumber(ARGV[3]),
    expires_at = tonumber(ARGV[4]),
  }
  local encoded = cjson.encode(rec)
  redis.call('SET', KEYS[1], encoded, 'EX', tonumber(ARGV[5]))
  redis.call('SET', KEYS[2], fingerprint, 'EX', tonumber(ARGV[5]))
  redis.call('SADD', KEYS[3], ARGV[10])
  redis.call('EXPIRE', KEYS[3], tonumber(ARGV[5]))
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
  redis.call('SET', KEYS[2], fingerprint, 'EX', ttl)
  redis.call('SADD', KEYS[3], ARGV[10])
  redis.call('EXPIRE', KEYS[3], ttl)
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
