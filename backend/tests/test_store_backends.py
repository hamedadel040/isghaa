# SPDX-License-Identifier: AGPL-3.0-or-later
"""Contract tests for the optional Redis/Postgres store backends.

The same behavioural contract runs against the in-memory
implementations and the durable adapters driven by fakes (no external
server, no extra dependency): quota reserve/refund, job record
round-trip + retention expiry, queue priority / anti-starvation /
capacity / shutdown-drop. The fakes implement the Redis commands and
dispatch Lua/SQL by the marker comments in the adapters, so these
tests prove adapter logic and cross-backend parity — they do NOT
prove the Lua scripts or SQL against a real server. That proof is
the env-gated integration smoke at the bottom
(ISGHAA_TEST_REDIS_URL / ISGHAA_TEST_POSTGRES_DSN), skipped unless a
real server is provided.
"""
import asyncio
import json
import os
import sys
import threading
import time
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.jobs import (
    PRIORITY_LOW,
    PRIORITY_NORMAL,
    InMemoryJobStore,
    Job,
    JobQueue,
)
from app.main import create_app
from app.model_port import (
    AnalysisRequest,
    AnalysisResult,
    RecitationError,
    WordPosition,
)
from app.idempotency import InMemoryIdempotencyStore
from app.ports import (
    IdempotencyPort,
    JobQueuePort,
    JobStorePort,
    QuotaPort,
)
from app.postgres_store import (
    PostgresIdempotencyStore,
    PostgresJobQueue,
    PostgresJobStore,
    PostgresQuota,
    ensure_schema,
)
from app.quota import DailyQuota
from app.redis_store import (
    RedisIdempotencyStore,
    RedisJobQueue,
    RedisJobStore,
    RedisQuota,
)
from app.store_backends import build_store_backend
from tests.conftest import post_analyze, wait_for_job


# ---------------------------------------------------------------------
# Fake Redis: strings, sorted sets, TTLs, and eval() dispatch on the
# adapters' Lua marker comments (mirroring each script's semantics).
# ---------------------------------------------------------------------
class FakeRedis:
    def __init__(self):
        self.strings: dict[str, str] = {}
        self.zsets: dict[str, dict[str, float]] = defaultdict(dict)
        self.sets: dict[str, set] = defaultdict(set)
        self.expires: dict[str, float] = {}
        self.closed = False
        self.fail_zcard = False

    def _purge(self, key):
        deadline = self.expires.get(key)
        if deadline is not None and time.monotonic() >= deadline:
            self.strings.pop(key, None)
            self.zsets.pop(key, None)
            self.sets.pop(key, None)
            self.expires.pop(key, None)

    def ping(self):
        return True

    def get(self, key):
        self._purge(key)
        return self.strings.get(key)

    def set(self, key, value, ex=None, px=None, keepttl=False):
        self.strings[key] = str(value)
        if px is not None:
            self.expires[key] = time.monotonic() + px / 1000
        elif ex is not None:
            self.expires[key] = time.monotonic() + ex
        elif not keepttl:
            self.expires.pop(key, None)
        return True

    def delete(self, *keys):
        removed = 0
        for key in keys:
            if key in self.strings or key in self.zsets or key in self.sets:
                removed += 1
            self.strings.pop(key, None)
            self.zsets.pop(key, None)
            self.sets.pop(key, None)
            self.expires.pop(key, None)
        return removed

    def exists(self, key):
        self._purge(key)
        return 1 if (
            key in self.strings or key in self.zsets or key in self.sets
        ) else 0

    def sadd(self, key, *members):
        self._purge(key)
        before = len(self.sets[key])
        self.sets[key].update(members)
        return len(self.sets[key]) - before

    def smembers(self, key):
        self._purge(key)
        return list(self.sets[key])

    def sismember(self, key, member):
        self._purge(key)
        return 1 if member in self.sets.get(key, ()) else 0

    def scard(self, key):
        self._purge(key)
        return len(self.sets.get(key, ()))

    def expire(self, key, seconds):
        if not self.exists(key):
            return 0
        self.expires[key] = time.monotonic() + seconds
        return 1

    def ttl(self, key):
        self._purge(key)
        if key not in self.strings and key not in self.zsets:
            return -2
        if key not in self.expires:
            return -1
        return int(self.expires[key] - time.monotonic())

    def zadd(self, key, mapping):
        added = 0
        for member, score in mapping.items():
            if member not in self.zsets[key]:
                added += 1
            self.zsets[key][member] = float(score)
        return added

    def zrem(self, key, member):
        return 1 if self.zsets[key].pop(member, None) is not None else 0

    def zcard(self, key):
        if self.fail_zcard:
            raise ConnectionError("fake redis down")
        self._purge(key)
        return len(self.zsets[key])

    def _sorted(self, key):
        self._purge(key)
        return sorted(self.zsets[key].items(),
                      key=lambda item: (item[1], item[0]))

    def zrange(self, key, start, end, withscores=False):
        items = self._sorted(key)
        if end == -1:
            items = items[start:]
        else:
            items = items[start:end + 1]
        if withscores:
            flat = []
            for member, score in items:
                flat.extend([member, score])
            return flat
        return [member for member, _ in items]

    def zrangebyscore(self, key, minimum, maximum):
        def parse(raw, default):
            if raw in ("-inf", "+inf"):
                return default, False
            exclusive = str(raw).startswith("(")
            return float(str(raw).lstrip("(")), exclusive

        low, low_excl = parse(minimum, float("-inf"))
        high, high_excl = parse(maximum, float("inf"))
        return [
            member for member, score in self._sorted(key)
            if (score > low if low_excl else score >= low)
            and (score < high if high_excl else score <= high)
        ]

    def eval(self, script, numkeys, *args):
        keys, argv = args[:numkeys], args[numkeys:]
        marker = script.splitlines()[0].strip()
        if marker == "-- isghaa:quota_reserve":
            key, (amount, ttl) = keys[0], argv
            after = int(self.strings.get(key, "0")) + int(amount)
            self.strings[key] = str(after)
            if self.ttl(key) < 0:
                self.expire(key, int(ttl))
            return [after - int(amount), after]
        if marker == "-- isghaa:quota_refund":
            key, (amount,) = keys[0], argv
            if not self.exists(key):
                return 0
            new = max(0, int(self.strings.get(key, "0")) - int(amount))
            self.set(key, new, keepttl=True)
            return new
        if marker == "-- isghaa:queue_submit":
            normal_key, low_key, seq_key, running_key = keys
            (max_size, score, instance, job_id, priority,
             idhash, max_waiting, aged_cutoff, hard_cutoff) = argv
            if self.zcard(normal_key) + self.zcard(low_key) >= int(max_size):
                return [0, "queue_full"]

            def parse(member):
                parts = member.split(":")
                if len(parts) == 5:
                    return (int(parts[0]), parts[1], parts[2],
                            int(parts[3]), parts[4])
                return int(parts[0]), parts[1], "", 0, parts[2]

            own_waiting = own_in_flight = 0
            for key in (normal_key, low_key, running_key):
                for m in self.zsets[key]:
                    if parse(m)[2] == idhash:
                        own_in_flight += 1
                        if key != running_key:
                            own_waiting += 1
            if own_waiting >= int(max_waiting):
                return [0, "identity_queue_limit"]
            seq = int(self.strings.get(seq_key, "0")) + 1
            self.strings[seq_key] = str(seq)
            round_ = own_in_flight
            member = f"{seq:020d}:{instance}:{idhash}:{round_}:{job_id}"
            self.zadd(low_key if priority == "low" else normal_key,
                      {member: float(score)})
            new_band = 1 if (priority == "low"
                             and float(score) > float(aged_cutoff)) else 0
            ahead = 0
            for key in (normal_key, low_key):
                for m, mscore in self.zsets[key].items():
                    mseq, _, _, mround, _ = parse(m)
                    if mseq == seq:
                        continue
                    band = (-1 if mscore <= float(hard_cutoff)
                            else 1 if (key == low_key
                                       and mscore > float(aged_cutoff))
                            else 0)
                    if (band, mround, mseq) < (new_band, round_, seq):
                        ahead += 1
            return [ahead + 1, round_]
        if marker == "-- isghaa:queue_claim":
            normal_key, low_key, running_key = keys
            instance, aged_cutoff, now_ms, hard_cutoff = argv

            def parse(member):
                parts = member.split(":")
                if len(parts) == 5:
                    return (int(parts[0]), parts[1], parts[2],
                            int(parts[3]), parts[4])
                return int(parts[0]), parts[1], "", 0, parts[2]

            best = None  # ((band, round, seq), key, member)
            for key in (normal_key, low_key):
                for member, score in self.zsets[key].items():
                    seq, owner, _, round_, _ = parse(member)
                    if owner != instance:
                        continue
                    band = (-1 if score <= float(hard_cutoff)
                            else 1 if (key == low_key
                                       and score > float(aged_cutoff))
                            else 0)
                    cand = ((band, round_, seq), key, member)
                    if best is None or cand[0] < best[0]:
                        best = cand
            if best is None:
                return None
            _, chosen_key, chosen = best
            self.zrem(chosen_key, chosen)
            self.zadd(running_key, {chosen: float(now_ms)})
            return chosen
        if marker == "-- isghaa:idem_claim":
            record_key, key_key, bindings_key = keys
            (fingerprint, job_id, now, expires, ttl, supersede,
             stale_before, record_prefix, identity_hash,
             key_hash, max_bound_keys) = argv

            def bind(bind_ttl):
                # Mirror the Lua binding cap.
                if (self.sismember(bindings_key, key_hash)
                        or self.scard(bindings_key)
                        < int(max_bound_keys)):
                    self.set(key_key, fingerprint, ex=int(bind_ttl))
                    self.sadd(bindings_key, key_hash)
                    self.expire(bindings_key, int(bind_ttl))

            def new_record():
                record = {
                    "identity_hash": identity_hash,
                    "fingerprint": fingerprint,
                    "job_id": job_id,
                    "state": "pending",
                    "over_quota": False,
                    "created_at": float(now),
                    "updated_at": float(now),
                    "expires_at": float(expires),
                }
                encoded = json.dumps(record)
                self.set(record_key, encoded, ex=int(ttl))
                bind(ttl)
                return ["claimed", encoded]

            bound = self.get(key_key)
            if bound is not None and bound != fingerprint:
                if self.get(record_prefix + bound) is not None:
                    return ["conflict", ""]
                self.delete(key_key)
            raw = self.get(record_key)
            if raw is None:
                return new_record()
            record = json.loads(raw)
            if (supersede and record["job_id"] == supersede
                    and (record["state"] != "pending"
                         or float(record["updated_at"])
                         <= float(stale_before))):
                return new_record()
            if record["state"] != "pending":
                remaining = self.ttl(record_key)
                if remaining < 1:
                    remaining = int(ttl)
                bind(remaining)
            return ["existing", raw]
        if marker == "-- isghaa:idem_complete":
            record_key = keys[0]
            job_id, priority, over_quota, position, quota, now = argv
            raw = self.get(record_key)
            if raw is None:
                return 0
            record = json.loads(raw)
            if record["job_id"] != job_id:
                return 0
            record.update(
                state="complete", priority=priority,
                over_quota=over_quota == "1",
                queue_position=int(position), quota=json.loads(quota),
                updated_at=float(now),
            )
            self.set(record_key, json.dumps(record), keepttl=True)
            return 1
        if marker == "-- isghaa:idem_release":
            record_key, bindings_key = keys
            job_id, key_prefix = argv
            raw = self.get(record_key)
            if raw is None:
                return 0
            record = json.loads(raw)
            if record["job_id"] != job_id or record["state"] != "pending":
                return 0
            self.delete(record_key)
            for member in self.smembers(bindings_key):
                self.delete(key_prefix + member)
            self.delete(bindings_key)
            return 1
        raise AssertionError(f"unknown Lua marker: {marker}")

    def close(self):
        self.closed = True


# ---------------------------------------------------------------------
# Fake Postgres: dict tables, dispatch on the adapters' SQL markers.
# ---------------------------------------------------------------------
class _FakeCursor:
    def __init__(self, conn):
        self._conn = conn
        self._rows = []

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False

    def execute(self, sql, params=()):
        self._rows = self._conn._execute(sql, params or ())

    def fetchone(self):
        return self._rows[0] if self._rows else None

    def fetchall(self):
        return list(self._rows)


class FakePostgresConnection:
    def __init__(self):
        self.quota: dict[tuple, int] = {}
        self.jobs: dict[str, dict] = {}
        self.instances: dict[str, datetime] = {}
        self.idem_records: dict[tuple, dict] = {}
        self.idem_keys: dict[tuple, str] = {}
        self._seq = 0
        self.closed = False

    def cursor(self):
        return _FakeCursor(self)

    def close(self):
        self.closed = True

    def _execute(self, sql, params):
        if sql.strip().upper().startswith(("CREATE", "ALTER")):
            return []
        marker = sql.split("*/")[0].split("/*")[-1].strip()
        handler = getattr(self, "_sql_" + marker.removeprefix("isghaa:"),
                          None)
        assert handler is not None, f"unknown SQL marker: {marker}"
        return handler(params)

    # quota -----------------------------------------------------------
    def _sql_quota_reserve(self, params):
        identity, day, amount, _ = params
        before = self.quota.get((identity, day), 0)
        self.quota[(identity, day)] = before + amount
        return [(before, before + amount)]

    def _sql_quota_refund(self, params):
        amount, identity, day = params
        if (identity, day) in self.quota:
            self.quota[(identity, day)] = max(
                0, self.quota[(identity, day)] - amount)
        return []

    def _sql_quota_prune(self, params):
        (cutoff,) = params
        for key in [k for k in self.quota if k[1] < cutoff]:
            del self.quota[key]
        return []

    def _sql_quota_snapshot(self, params):
        identity, day = params
        used = self.quota.get((identity, day))
        return [(used,)] if used is not None else []

    # jobs ------------------------------------------------------------
    def _sql_job_upsert(self, params):
        (job_id, identity, priority, over_quota, status, record,
         instance_id, enqueued_at, finished_at, fair_round) = params
        row = self.jobs.get(job_id)
        if row is None:
            self._seq += 1
            row = {"seq": self._seq}
            self.jobs[job_id] = row
        row.update(
            id=job_id, identity=identity, priority=priority,
            over_quota=over_quota, status=status,
            record=json.loads(record),
            instance_id=instance_id or row.get("instance_id"),
            enqueued_at=row.get("enqueued_at") or enqueued_at,
            finished_at=finished_at,
            fair_round=fair_round,
        )
        return []

    def _sql_job_get(self, params):
        row = self.jobs.get(params[0])
        if row is None:
            return []
        return [(json.loads(json.dumps(row["record"])),
                 row["instance_id"], row["enqueued_at"])]

    def _sql_job_delete(self, params):
        self.jobs.pop(params[0], None)
        return []

    def _sql_job_prune(self, params):
        cutoff = params[0]
        stale = [jid for jid, row in self.jobs.items()
                 if row["finished_at"] is not None
                 and row["finished_at"] < cutoff]
        for jid in stale:
            del self.jobs[jid]
        return [(jid,) for jid in stale]

    # instances / queue ----------------------------------------------
    def _sql_instance_heartbeat(self, params):
        self.instances[params[0]] = params[1]
        return []

    def _sql_instance_delete(self, params):
        self.instances.pop(params[0], None)
        return []

    def _sql_instance_prune(self, params):
        cutoff, own = params
        for iid in [i for i, hb in self.instances.items()
                    if hb <= cutoff and i != own]:
            del self.instances[iid]
        return []

    def _sql_tx_begin(self, params):
        return []

    _sql_tx_commit = _sql_tx_begin
    _sql_tx_rollback = _sql_tx_begin
    _sql_queue_submit_lock = _sql_tx_begin
    _sql_idem_claim_lock = _sql_tx_begin

    # idempotency -------------------------------------------------------
    def _sql_idem_get_key(self, params):
        fingerprint = self.idem_keys.get((params[0], params[1]))
        return [(fingerprint,)] if fingerprint is not None else []

    def _sql_idem_get_record(self, params):
        row = self.idem_records.get((params[0], params[1]))
        if row is None:
            return []
        return [(
            row["job_id"], row["state"], row["priority"],
            row["over_quota"], row["queue_position"],
            json.loads(json.dumps(row["quota"]))
            if row["quota"] is not None else None,
            row["created_at"], row["updated_at"], row["expires_at"],
        )]

    def _sql_idem_put_record(self, params):
        (identity_hash, fingerprint, job_id, state, priority,
         over_quota, queue_position, quota, created_at, updated_at,
         expires_at) = params
        self.idem_records[(identity_hash, fingerprint)] = {
            "job_id": job_id, "state": state, "priority": priority,
            "over_quota": over_quota,
            "queue_position": queue_position,
            "quota": json.loads(quota) if quota is not None else None,
            "created_at": created_at, "updated_at": updated_at,
            "expires_at": expires_at,
        }
        return []

    def _sql_idem_bind_key(self, params):
        self.idem_keys[(params[0], params[1])] = params[2]
        return []

    def _sql_idem_count_keys(self, params):
        identity_hash, fingerprint, key_hash = params
        return [(sum(
            1 for (ih, kh), fp in self.idem_keys.items()
            if ih == identity_hash and fp == fingerprint
            and kh != key_hash
        ),)]

    def _sql_idem_delete_record(self, params):
        self.idem_records.pop((params[0], params[1]), None)
        return []

    def _sql_idem_delete_keys(self, params):
        for key in [k for k, fp in self.idem_keys.items()
                    if k[0] == params[0] and fp == params[1]]:
            del self.idem_keys[key]
        return []

    def _sql_idem_complete(self, params):
        (priority, over_quota, queue_position, quota, now,
         identity_hash, fingerprint, job_id, _now2) = params
        row = self.idem_records.get((identity_hash, fingerprint))
        if (row is None or row["job_id"] != job_id
                or row["expires_at"] <= now):
            return []
        row.update(
            state="complete", priority=priority,
            over_quota=over_quota, queue_position=queue_position,
            quota=json.loads(quota), updated_at=now,
        )
        return [(job_id,)]

    def _sql_idem_release(self, params):
        identity_hash, fingerprint, job_id = params
        row = self.idem_records.get((identity_hash, fingerprint))
        if (row is None or row["job_id"] != job_id
                or row["state"] != "pending"):
            return []
        del self.idem_records[(identity_hash, fingerprint)]
        return [(job_id,)]

    def _sql_idem_prune_records(self, params):
        stale = [k for k, row in self.idem_records.items()
                 if row["expires_at"] <= params[0]]
        for key in stale:
            del self.idem_records[key]
        return list(stale)

    def _sql_idem_prune_keys(self, params):
        for key in [k for k, fp in self.idem_keys.items()
                    if (k[0], fp) not in self.idem_records]:
            del self.idem_keys[key]
        return []

    def _queued(self):
        return sorted(
            (r for r in self.jobs.values() if r["status"] == "queued"),
            key=lambda r: (r["enqueued_at"], r["seq"]),
        )

    def _sql_queue_count(self, params):
        return [(len(self._queued()),)]

    def _sql_queue_identity_counts(self, params):
        rows = [r for r in self.jobs.values()
                if r["identity"] == params[0]
                and r["status"] in ("queued", "running")]
        return [(sum(1 for r in rows if r["status"] == "queued"),
                 len(rows))]

    def _sql_queue_position_fair(self, params):
        job_id, hard_cutoff, aged_cutoff, my_band, my_round, _ = params
        mine = self.jobs[job_id]["seq"]
        ahead = 0
        for r in self._queued():
            if r["id"] == job_id:
                continue
            band = (-1 if r["enqueued_at"] <= hard_cutoff
                    else 1 if (r["priority"] == "low"
                               and r["enqueued_at"] > aged_cutoff)
                    else 0)
            if (band, r["fair_round"], r["seq"]) < (my_band, my_round, mine):
                ahead += 1
        return [(ahead,)]

    def _sql_queue_own_queued(self, params):
        return [(r["id"],) for r in self._queued()
                if r["instance_id"] == params[0]]

    def _sql_queue_orphans(self, params):
        own, cutoff = params
        live = {iid for iid, hb in self.instances.items() if hb > cutoff}
        return [(r["id"],) for r in self.jobs.values()
                if r["status"] in ("queued", "running")
                and r["instance_id"] is not None
                and r["instance_id"] != own
                and r["instance_id"] not in live]

    def _sql_queue_recover_one(self, params):
        row = self.jobs.get(params[0])
        if row is None or row["status"] not in ("queued", "running"):
            return []
        row["status"] = "failed"
        return [(row["id"],)]

    def _sql_queue_expire_one(self, params):
        job_id, instance = params
        row = self.jobs.get(job_id)
        if (row is None or row["status"] != "queued"
                or row["instance_id"] != instance):
            return []
        row["status"] = "failed"
        return [(row["id"],)]

    def _sql_queue_claim(self, params):
        hard_cutoff, aged_cutoff, instance = params
        own = [r for r in self._queued()
               if r["instance_id"] == instance]
        if not own:
            return []

        def key(r):
            band = (-1 if r["enqueued_at"] <= hard_cutoff
                    else 1 if (r["priority"] == "low"
                               and r["enqueued_at"] > aged_cutoff)
                    else 0)
            return (band, r["fair_round"], r["seq"])

        chosen = min(own, key=key)
        chosen["status"] = "running"
        chosen["record"]["status"] = "running"
        return [(chosen["id"],)]


# ---------------------------------------------------------------------
# Harness: one contract, three backends.
# ---------------------------------------------------------------------
class Harness:
    def __init__(self, name, quota_minutes=1.0):
        self.name = name
        self.fake = None
        if name == "memory":
            self.quota = DailyQuota(quota_minutes)
            self.store = InMemoryJobStore()
            self.idempotency = InMemoryIdempotencyStore(3600.0)
        elif name == "redis":
            self.fake = FakeRedis()
            self.quota = RedisQuota(self.fake, quota_minutes)
            self.store = RedisJobStore(self.fake)
            self.idempotency = RedisIdempotencyStore(self.fake, 3600.0)
        elif name == "postgres":
            self.fake = FakePostgresConnection()
            ensure_schema(self.fake)
            self._lock = threading.Lock()
            self.quota = PostgresQuota(self.fake, quota_minutes,
                                       lock=self._lock)
            self.store = PostgresJobStore(self.fake, lock=self._lock)
            self.idempotency = PostgresIdempotencyStore(
                self.fake, 3600.0, lock=self._lock)
        else:  # pragma: no cover
            raise AssertionError(name)

    def make_queue(self, handler, on_dropped=None, **overrides):
        kwargs = {
            "max_concurrency": 1,
            "max_size": 10,
            "low_priority_max_wait_seconds": 300.0,
            "handler": handler,
        }
        kwargs.update(overrides)
        if self.name == "memory":
            return JobQueue(store=self.store, on_dropped=on_dropped,
                            **kwargs)
        if self.name == "redis":
            return RedisJobQueue(
                self.fake, self.store, on_dropped=on_dropped,
                poll_interval_seconds=0.01,
                recovery_interval_seconds=3600.0, **kwargs)
        return PostgresJobQueue(
            self.fake, self.store, lock=self._lock,
            on_dropped=on_dropped, poll_interval_seconds=0.01,
            recovery_interval_seconds=3600.0, **kwargs)

    def age_job(self, job, seconds):
        """Make a queued job look like it waited ``seconds``."""
        if self.name == "memory":
            job.enqueued_monotonic -= seconds
        elif self.name == "redis":
            for key in ("isghaa:queue:normal", "isghaa:queue:low"):
                for member in list(self.fake.zsets[key]):
                    if member.endswith(":" + job.id):
                        self.fake.zsets[key][member] -= seconds * 1000
        else:
            row = self.fake.jobs[job.id]
            row["enqueued_at"] -= timedelta(seconds=seconds)

    def stored_dump(self) -> str:
        if self.name == "memory":
            return json.dumps(
                [j.to_record() for j in self.store._jobs.values()])
        if self.name == "redis":
            return json.dumps(
                {"strings": self.fake.strings,
                 "zsets": {k: dict(v)
                           for k, v in self.fake.zsets.items()}},
                default=str)
        return json.dumps(self.fake.jobs, default=str)


@pytest.fixture(params=["memory", "redis", "postgres"])
def harness(request):
    return Harness(request.param)


def make_job(tmp_path, label, priority=PRIORITY_NORMAL, identity=None, **kw):
    path = tmp_path / f"{label}.wav"
    path.write_bytes(b"RIFF....")
    return Job(
        request=AnalysisRequest(1, 1, 7, "hafs", 60.0),
        audio_path=path,
        identity=identity or "device:" + "a" * 32,
        priority=priority,
        over_quota=(priority == PRIORITY_LOW),
        quota_day="2026-12-19",
        **kw,
    )


async def wait_until(predicate, timeout=5.0):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if predicate():
            return
        await asyncio.sleep(0.01)
    raise AssertionError("condition not met in time")


class GateHandler:
    """First job blocks until released; records execution order."""

    def __init__(self):
        self.order: list[str] = []
        self.started = asyncio.Event()
        self.release = asyncio.Event()

    async def __call__(self, job):
        self.order.append(job.id)
        if len(self.order) == 1:
            self.started.set()
            await self.release.wait()
        job.status = "succeeded"
        job.finished_at = datetime.now(timezone.utc)
        job.audio_path.unlink(missing_ok=True)
        job.audio_deleted = True


# ---------------------------------------------------------------------
# Contract: quota
# ---------------------------------------------------------------------
def test_quota_contract(harness):
    quota = harness.quota  # 1 minute/day limit
    assert isinstance(quota, QuotaPort)
    first = quota.reserve("device:x", 30.0)
    assert first.over_quota is False
    assert first.used_minutes == 0.5 and first.remaining_minutes == 0.5
    # Crossing the line inside a job keeps normal priority: the
    # judgement is on usage BEFORE this reservation.
    second = quota.reserve("device:x", 30.0)
    assert second.over_quota is False and second.used_minutes == 1.0
    third = quota.reserve("device:x", 10.0)
    assert third.over_quota is True  # low priority, never rejected
    assert third.quota_day == first.quota_day
    # Refund targets the reservation day and floors at zero.
    quota.refund("device:x", 40.0, quota_day=first.quota_day)
    snap = quota.snapshot("device:x")
    assert snap.used_minutes == round(30.0 / 60.0, 4)
    assert snap.over_quota is False
    quota.refund("device:x", 9999.0, quota_day=first.quota_day)
    assert quota.snapshot("device:x").used_minutes == 0.0
    # A refund for another day must not mint minutes today.
    quota.reserve("device:x", 60.0)
    quota.refund("device:x", 60.0, quota_day="2000-01-01")
    assert quota.snapshot("device:x").used_minutes == 1.0
    # Identities are independent.
    assert quota.snapshot("device:y").used_minutes == 0.0


def test_postgres_quota_rows_pruned_after_refund_window():
    # Retention: (identity, day) rows must not accumulate forever;
    # reserve sweeps rows older than the 48h refund window.
    fake = FakePostgresConnection()
    quota = PostgresQuota(fake, 30.0)
    today = datetime.now(timezone.utc).date()
    fake.quota[("device:old", today - timedelta(days=10))] = 60000
    fake.quota[("device:recent", today - timedelta(days=1))] = 60000
    quota.reserve("device:x", 60.0)
    assert ("device:old", today - timedelta(days=10)) not in fake.quota
    assert ("device:recent", today - timedelta(days=1)) in fake.quota


def test_redis_quota_key_has_ttl():
    fake = FakeRedis()
    RedisQuota(fake, 30.0).reserve("device:x", 60.0)
    (key,) = [k for k in fake.strings if ":quota:" in k]
    assert 0 < fake.ttl(key) <= 48 * 3600  # day + refund window expiry


# ---------------------------------------------------------------------
# Contract: job store (record round-trip, retention expiry, no audio)
# ---------------------------------------------------------------------
def test_job_store_contract(harness, tmp_path):
    store = harness.store
    assert isinstance(store, JobStorePort)
    job = make_job(tmp_path, "secret-recitation")
    store.put(job)
    loaded = store.get(job.id)
    assert loaded is not None
    assert loaded.identity == job.identity
    assert loaded.status == "queued"
    assert loaded.request.surah == 1 and loaded.quota_day == "2026-12-19"
    assert "secret-recitation" not in harness.stored_dump()
    assert "audio_path" not in harness.stored_dump()

    job.status = "succeeded"
    job.finished_at = datetime.now(timezone.utc)
    job.result = AnalysisResult(
        model_name="fake-deterministic-v1", is_fake=True,
        warnings=["FAKE_RESULT"],
        errors=[RecitationError(
            ayah=2, type="tajweed", severity="low",
            message_ar="…", message_en="…", word_index=3, is_fake=True,
            position=WordPosition(surah=1, ayah=2, word_index=3,
                                  word_index_in_range=10),
        )],
    )
    store.update(job)
    loaded = store.get(job.id)
    assert loaded.status == "succeeded"
    assert loaded.result.errors[0].position.word_index_in_range == 10
    # Retention: fresh finished job survives, expired one is pruned,
    # queued jobs are never pruned.
    queued = make_job(tmp_path, "still-queued")
    store.put(queued)
    assert store.prune_finished(3600.0) == 0
    job.finished_at = datetime.now(timezone.utc) - timedelta(hours=2)
    store.update(job)
    assert store.prune_finished(3600.0) == 1
    assert store.get(job.id) is None
    assert store.get(queued.id) is not None
    assert store.get("does-not-exist") is None


# ---------------------------------------------------------------------
# Contract: queue priority, anti-starvation, capacity, shutdown
# ---------------------------------------------------------------------
def test_queue_priority_and_position(harness, tmp_path):
    async def scenario():
        handler = GateHandler()
        queue = harness.make_queue(handler)
        assert isinstance(queue, JobQueuePort)
        blocker = make_job(tmp_path, "blocker")
        low = make_job(tmp_path, "low", PRIORITY_LOW)
        normal = make_job(tmp_path, "normal")
        assert (await queue.submit(blocker)).position == 1
        assert (await queue.submit(low)).position == 2
        # Normal overtakes the waiting low job in position too.
        assert (await queue.submit(normal)).position == 2
        assert queue.depth == 3
        await queue.start()
        await asyncio.wait_for(handler.started.wait(), timeout=5)
        handler.release.set()
        await wait_until(lambda: len(handler.order) == 3)
        await queue.stop()
        return handler.order, blocker, low, normal

    order, blocker, low, normal = asyncio.run(scenario())
    assert order == [blocker.id, normal.id, low.id]


def test_queue_anti_starvation_promotes_aged_low(harness, tmp_path):
    async def scenario():
        handler = GateHandler()
        queue = harness.make_queue(handler)
        await queue.start()
        blocker = make_job(tmp_path, "blocker")
        await queue.submit(blocker)
        await asyncio.wait_for(handler.started.wait(), timeout=5)
        low = make_job(tmp_path, "low", PRIORITY_LOW)
        normal = make_job(tmp_path, "normal")
        await queue.submit(low)
        await queue.submit(normal)
        harness.age_job(low, 400)  # waited past the 300s cap
        handler.release.set()
        await wait_until(lambda: len(handler.order) == 3)
        await queue.stop()
        return handler.order, blocker, low, normal

    order, blocker, low, normal = asyncio.run(scenario())
    assert order == [blocker.id, low.id, normal.id]


def test_queue_anti_starvation_oldest_normal_still_first(harness, tmp_path):
    """Exact choose_next parity: an aged low job is promoted only
    when it is the oldest waiting job overall."""
    async def scenario():
        handler = GateHandler()
        queue = harness.make_queue(handler)
        await queue.start()
        blocker = make_job(tmp_path, "blocker")
        await queue.submit(blocker)
        await asyncio.wait_for(handler.started.wait(), timeout=5)
        normal = make_job(tmp_path, "normal")
        low = make_job(tmp_path, "low", PRIORITY_LOW)
        await queue.submit(normal)
        await queue.submit(low)
        # Normal arrived first and waited longest; the low job is
        # aged past the cap but is NOT the oldest waiting job.
        harness.age_job(normal, 500)
        harness.age_job(low, 400)
        handler.release.set()
        await wait_until(lambda: len(handler.order) == 3)
        await queue.stop()
        return handler.order, blocker, low, normal

    order, blocker, low, normal = asyncio.run(scenario())
    assert order == [blocker.id, normal.id, low.id]


def test_queue_fairness_flooder_cannot_monopolise(harness, tmp_path):
    """One identity's backlog must not push a later identity behind
    all of it: the victim's first job (fair round 0) is claimed
    right after the flooder's first, on every backend."""
    async def scenario():
        handler = GateHandler()
        queue = harness.make_queue(handler)
        await queue.start()
        blocker = make_job(tmp_path, "blocker", identity="device:blocker")
        await queue.submit(blocker)
        await asyncio.wait_for(handler.started.wait(), timeout=5)
        flood = [
            make_job(tmp_path, f"flood-{i}", identity="device:flooder")
            for i in range(6)
        ]
        for job in flood:
            assert (await queue.submit(job)).accepted
        victim = make_job(tmp_path, "victim", identity="device:victim")
        submission = await queue.submit(victim)
        # Only the flooder's round-0 job sorts ahead of the victim,
        # not its whole 6-job backlog (pre-fairness position: 7).
        assert submission.position == 2
        handler.release.set()
        await wait_until(lambda: len(handler.order) == 8)
        await queue.stop()
        return handler.order, blocker, flood, victim

    order, blocker, flood, victim = asyncio.run(scenario())
    assert order[:3] == [blocker.id, flood[0].id, victim.id]
    assert order[3:] == [j.id for j in flood[1:]]


def test_queue_identity_waiting_cap_refuses_only_that_identity(
        harness, tmp_path):
    """Per-identity waiting cap: the flooder's excess is refused
    explicitly (no orphan record), other identities still enter."""
    async def scenario():
        queue = harness.make_queue(
            GateHandler(), max_size=100, max_waiting_per_identity=3)
        flood = [
            make_job(tmp_path, f"cap-{i}", identity="device:flooder")
            for i in range(4)
        ]
        results = [await queue.submit(job) for job in flood]
        victim = make_job(tmp_path, "cap-victim",
                          identity="device:victim")
        victim_result = await queue.submit(victim)
        dropped = await queue.stop()
        return results, flood, victim_result, dropped

    results, flood, victim_result, dropped = asyncio.run(scenario())
    assert [r.accepted for r in results] == [True, True, True, False]
    assert results[3].refusal == "identity_queue_limit"
    assert harness.store.get(flood[3].id) is None  # no orphan record
    assert victim_result.accepted
    assert len(dropped) == 4  # 3 flooder + victim, refused job absent


def test_queue_aged_low_backlog_interleaves_with_normal(harness, tmp_path):
    """Gradual priority: aged low jobs join the normal band but are
    fair-round ordered inside it, so a normal arrival is not stuck
    behind the whole aged low backlog of one identity."""
    async def scenario():
        handler = GateHandler()
        queue = harness.make_queue(handler)
        await queue.start()
        blocker = make_job(tmp_path, "blocker", identity="device:blocker")
        await queue.submit(blocker)
        await asyncio.wait_for(handler.started.wait(), timeout=5)
        lows = [
            make_job(tmp_path, f"aged-low-{i}", PRIORITY_LOW,
                     identity="device:over-quota")
            for i in range(4)
        ]
        for job in lows:
            await queue.submit(job)
            harness.age_job(job, 400)  # past the 300s anti-starvation cap
        normal = make_job(tmp_path, "normal", identity="device:normal")
        await queue.submit(normal)
        handler.release.set()
        await wait_until(lambda: len(handler.order) == 6)
        await queue.stop()
        return handler.order, blocker, lows, normal

    order, blocker, lows, normal = asyncio.run(scenario())
    # First aged low (round 0, earlier arrival), then the normal
    # (round 0), then the rest of the low backlog — not all 4 lows
    # before the normal as under the old promotion rule.
    assert order == [blocker.id, lows[0].id, normal.id] + \
        [j.id for j in lows[1:]]


def test_queue_capacity_and_stop_drop(harness, tmp_path):
    async def scenario():
        handler = GateHandler()
        queue = harness.make_queue(handler, max_size=1)
        await queue.start()
        blocker = make_job(tmp_path, "blocker")
        await queue.submit(blocker)
        await asyncio.wait_for(handler.started.wait(), timeout=5)
        waiting = make_job(tmp_path, "waiting")
        assert (await queue.submit(waiting)).accepted
        extra = make_job(tmp_path, "extra")
        extra_sub = await queue.submit(extra)
        assert extra_sub.refusal == "queue_full"  # capacity, not quota
        assert harness.store.get(extra.id) is None  # no orphan record
        dropped = await queue.stop()
        return dropped, waiting

    dropped, waiting = asyncio.run(scenario())
    assert [j.id for j in dropped] == [waiting.id]
    assert waiting.status == "failed"
    assert waiting.error == "SERVICE_SHUTDOWN"
    assert waiting.audio_deleted is True
    assert not Path(waiting.audio_path).exists()
    assert harness.store.get(waiting.id).status == "failed"


# ---------------------------------------------------------------------
# Durable-only: crash recovery of orphaned jobs (+ live instance safe)
# ---------------------------------------------------------------------
@pytest.mark.parametrize("name", ["redis", "postgres"])
def test_orphan_recovery_fails_and_refunds(name, tmp_path):
    harness = Harness(name)
    refunded = []

    async def scenario():
        dead = harness.make_queue(GateHandler())
        queued = make_job(tmp_path, "orphan-queued")
        running = make_job(tmp_path, "orphan-running")
        await dead.submit(queued)
        await dead.submit(running)
        # Simulate the dead instance having claimed `running`, then
        # dying without a heartbeat ever being refreshed.
        running.status = "running"
        harness.store.update(running)
        if name == "redis":
            for key in ("isghaa:queue:normal", "isghaa:queue:low"):
                for member in list(harness.fake.zsets[key]):
                    if member.endswith(":" + running.id):
                        score = harness.fake.zsets[key].pop(member)
                        harness.fake.zadd("isghaa:queue:running",
                                          {member: score})
        survivor = harness.make_queue(
            GateHandler(), on_dropped=refunded.append)
        await survivor.start()  # startup recovery runs here
        await survivor.stop()
        return queued, running

    queued, running = asyncio.run(scenario())
    for job in (queued, running):
        record = harness.store.get(job.id)
        assert record.status == "failed"
        assert record.error == "SERVICE_SHUTDOWN"
    assert {j.id for j in refunded} == {queued.id, running.id}
    assert all(j.quota_day == "2026-12-19" for j in refunded)


@pytest.mark.parametrize("name", ["redis", "postgres"])
def test_live_instance_jobs_not_recovered(name, tmp_path):
    harness = Harness(name)

    async def scenario():
        live = harness.make_queue(GateHandler())
        job = make_job(tmp_path, "live-job")
        await live.submit(job)
        live._heartbeat()  # instance is alive
        other = harness.make_queue(GateHandler())
        recovered = other.recover_orphaned()
        return job, recovered

    job, recovered = asyncio.run(scenario())
    assert recovered == []
    assert harness.store.get(job.id).status == "queued"


@pytest.mark.parametrize("name", ["redis", "postgres"])
def test_heartbeat_survives_busy_workers(name, tmp_path):
    # Regression: heartbeat used to ride the worker loop, so with
    # every worker busy in a long analysis the heartbeat lapsed and
    # another instance recovered RUNNING jobs + refunded them
    # mid-flight. The dedicated heartbeat task must prevent that.
    harness = Harness(name)
    refunded = []

    async def scenario():
        gate = GateHandler()
        live = harness.make_queue(gate, heartbeat_ttl_seconds=0.3)
        job = make_job(tmp_path, "busy-job")
        await live.start()
        await live.submit(job)
        await asyncio.wait_for(gate.started.wait(), timeout=5)
        # Worker busy well past several heartbeat TTLs.
        await asyncio.sleep(0.9)
        other = harness.make_queue(
            GateHandler(), on_dropped=refunded.append,
            heartbeat_ttl_seconds=0.3)
        recovered = other.recover_orphaned()
        status = harness.store.get(job.id).status
        gate.release.set()
        await live.stop()
        return recovered, status

    recovered, status = asyncio.run(scenario())
    assert recovered == []
    assert refunded == []
    assert status in ("running", "queued")


# ---------------------------------------------------------------------
# Configuration: env-only activation, default stays memory
# ---------------------------------------------------------------------
def test_default_backend_is_memory(monkeypatch):
    for var in ("ISGHAA_STORE_BACKEND", "ISGHAA_REDIS_URL",
                "ISGHAA_POSTGRES_DSN"):
        monkeypatch.delenv(var, raising=False)
    settings = Settings.from_env()
    assert settings.store_backend == "memory"
    backend = build_store_backend(settings)
    assert backend.name == "memory"
    assert isinstance(backend.quota, DailyQuota)
    assert isinstance(backend.job_store, InMemoryJobStore)


def test_env_selects_redis(monkeypatch):
    monkeypatch.setenv("ISGHAA_STORE_BACKEND", "redis")
    monkeypatch.setenv("ISGHAA_REDIS_URL", "redis://localhost:6379/0")
    settings = Settings.from_env()
    assert settings.store_backend == "redis"
    assert settings.redis_url == "redis://localhost:6379/0"


def test_invalid_backend_config_fails_closed():
    with pytest.raises(ValueError):
        Settings(store_backend="sqlite")
    with pytest.raises(ValueError):
        Settings(store_backend="redis")  # URL required
    with pytest.raises(ValueError):
        Settings(store_backend="redis", redis_url="http://x")
    with pytest.raises(ValueError):
        Settings(store_backend="postgres")  # DSN required


def test_build_redis_backend_with_injected_fake():
    fake = FakeRedis()
    settings = Settings(store_backend="redis",
                        redis_url="redis://fake.invalid/0")
    backend = build_store_backend(settings, redis_client=fake)
    assert backend.name == "redis"
    assert backend.quota.reserve("device:x", 60.0).used_minutes == 1.0
    backend.close()
    assert fake.closed is False  # injected client stays caller's


def test_build_postgres_backend_with_injected_fake():
    fake = FakePostgresConnection()
    settings = Settings(store_backend="postgres",
                        postgres_dsn="postgresql://fake.invalid/db")
    backend = build_store_backend(settings, postgres_connection=fake)
    assert backend.name == "postgres"
    assert backend.quota.reserve("device:x", 60.0).used_minutes == 1.0
    backend.close()
    assert fake.closed is False


def test_missing_optional_package_is_clear_error(monkeypatch):
    monkeypatch.setitem(sys.modules, "redis", None)
    with pytest.raises(RuntimeError, match="requirements-store"):
        build_store_backend(Settings(
            store_backend="redis", redis_url="redis://localhost/0"))
    monkeypatch.setitem(sys.modules, "psycopg", None)
    with pytest.raises(RuntimeError, match="requirements-store"):
        build_store_backend(Settings(
            store_backend="postgres",
            postgres_dsn="postgresql://localhost/db"))


# ---------------------------------------------------------------------
# API end-to-end on durable backends (fakes behind the real wiring)
# ---------------------------------------------------------------------
@pytest.mark.parametrize("name", ["redis", "postgres"])
def test_api_end_to_end_on_durable_backend(name, tmp_path, monkeypatch):
    fake = FakeRedis() if name == "redis" else FakePostgresConnection()
    settings = Settings(
        tmp_dir=tmp_path / "audio-tmp",
        allow_unauthenticated=True,
        store_backend=name,
        redis_url="redis://fake.invalid/0" if name == "redis" else None,
        postgres_dsn=("postgresql://fake.invalid/db"
                      if name == "postgres" else None),
    )
    import app.main as main_module

    def build_with_fake(s):
        if name == "redis":
            return build_store_backend(s, redis_client=fake)
        return build_store_backend(s, postgres_connection=fake)

    monkeypatch.setattr(main_module, "build_store_backend",
                        build_with_fake)
    app = create_app(settings)
    with TestClient(app) as client:
        health = client.get("/health").json()
        assert health["store_backend"] == name
        assert health["store_ok"] is True
        assert "fake.invalid" not in json.dumps(health)  # no URL leak
        job_id = post_analyze(client, seconds=2.0).json()["job_id"]
        body = wait_for_job(client, job_id)
        assert body["status"] == "succeeded"
        assert body["audio_deleted"] is True
    assert list((tmp_path / "audio-tmp").iterdir()) == []
    # Quota deduction landed in the durable store, not process memory.
    assert app.state.quota.snapshot("legacy:device-1").used_minutes > 0


def test_health_survives_store_outage(tmp_path, monkeypatch):
    fake = FakeRedis()
    settings = Settings(
        tmp_dir=tmp_path / "audio-tmp", allow_unauthenticated=True,
        store_backend="redis", redis_url="redis://fake.invalid/0",
    )
    import app.main as main_module

    monkeypatch.setattr(
        main_module, "build_store_backend",
        lambda s: build_store_backend(s, redis_client=fake))
    # The ops queue/store snapshot is cached for 1s in production
    # (bounded scrape cost); disable the cache here so the outage
    # flip is observable on the next request.
    monkeypatch.setattr(
        main_module, "_QUEUE_SNAPSHOT_TTL_SECONDS", 0.0)
    with TestClient(create_app(settings)) as client:
        assert client.get("/health").json()["store_ok"] is True
        fake.fail_zcard = True
        health = client.get("/health").json()
        assert health["status"] == "ok"
        assert health["store_ok"] is False
        assert health["queue_depth"] is None


# ---------------------------------------------------------------------
# Real-server integration smoke (skipped without a provided server).
# This is the proof for the Lua scripts / SQL themselves:
#   ISGHAA_TEST_REDIS_URL=redis://localhost:6379/15 \
#   ISGHAA_TEST_POSTGRES_DSN=postgresql://.../isghaa_test \
#       .venv/bin/python -m pytest tests/test_store_backends.py -k real
# ---------------------------------------------------------------------
@pytest.mark.skipif(not os.getenv("ISGHAA_TEST_REDIS_URL"),
                    reason="no real Redis provided")
def test_real_redis_backend(tmp_path):
    settings = Settings(store_backend="redis",
                        redis_url=os.environ["ISGHAA_TEST_REDIS_URL"],
                        redis_key_prefix="isghaa-test")
    backend = build_store_backend(settings)
    try:
        _real_backend_smoke(backend, tmp_path)
    finally:
        backend.close()


@pytest.mark.skipif(not os.getenv("ISGHAA_TEST_POSTGRES_DSN"),
                    reason="no real Postgres provided")
def test_real_postgres_backend(tmp_path):
    settings = Settings(
        store_backend="postgres",
        postgres_dsn=os.environ["ISGHAA_TEST_POSTGRES_DSN"])
    backend = build_store_backend(settings)
    try:
        _real_backend_smoke(backend, tmp_path)
    finally:
        backend.close()


def _real_backend_smoke(backend, tmp_path):
    identity = "device:" + "b" * 32
    snap = backend.quota.reserve(identity, 30.0)
    assert snap.over_quota is False
    backend.quota.refund(identity, 30.0, quota_day=snap.quota_day)

    async def scenario():
        handler = GateHandler()
        handler.release.set()
        queue = backend.make_queue(handler)
        await queue.start()
        job = make_job(tmp_path, "real-smoke")
        assert (await queue.submit(job)).accepted
        await wait_until(lambda: len(handler.order) == 1)
        await queue.stop()
        return job

    job = asyncio.run(scenario())
    assert backend.job_store.get(job.id).status == "succeeded"
    assert backend.job_store.prune_finished(0.0) >= 0
