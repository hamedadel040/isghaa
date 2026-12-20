# SPDX-License-Identifier: AGPL-3.0-or-later
"""Server-side idempotency for ``POST /v1/analyze`` uploads.

A client that sends an ``Idempotency-Key`` header (the app always
does: one stable key per logical submission) gets exactly-once
*submission* semantics per identity:

* same key + same content fingerprint -> the original job is
  returned again (``idempotent_replay``), with no second quota
  reservation and no second queue entry;
* different key + same fingerprint (same audio bytes + surah/ayah
  range + riwaya) -> also the original job, and the new key is
  bound to it, so re-uploading the same recording after an
  ambiguous network failure resumes the same job instead of
  duplicating the analysis;
* same key + different fingerprint -> ``409
  IDEMPOTENCY_KEY_CONFLICT`` (the key was reused for different
  content; nothing is queued and no quota is spent);
* a duplicate arriving while the first submission is still being
  accepted -> ``409 IDEMPOTENCY_IN_PROGRESS`` with ``Retry-After``;
  retrying with the same key then replays the accepted job.

Without the header the legacy behaviour is unchanged: every upload
is a new job (old clients are never silently deduplicated).

Records are scoped by a SHA-256 hash of the authenticated identity,
so one device can never replay (or even probe) another device's
submission, and neither the raw key nor the raw identity is stored.
The audio itself is never stored: only its fingerprint.

Durability follows the configured store backend: the in-memory
store below is per-process (a restart forgets records, exactly like
the in-memory quota/jobs), while the Redis/Postgres adapters
(app/redis_store.py / app/postgres_store.py) persist records across
restarts and share them between instances. Records expire after
``ISGHAA_IDEMPOTENCY_RETENTION_SECONDS`` (default 24h); the
effective replay window is also bounded by job retention — once the
job record itself has been pruned, a re-upload is a fresh job.

A record whose job *failed* (quota already refunded) or was pruned
does not block a retry: the next submission supersedes it and runs
as a new job, so a failed analysis can always be retried with the
same recording. A ``pending`` record (claimed, job not yet accepted)
older than ``PENDING_STALE_SECONDS`` is likewise superseded when no
job exists for it, or when its job already failed (quota refunded)
— that is the crash-between-claim-and-submit recovery path, and
adopting the failed job would replay the failure until retention
expiry instead of letting the recording be retried.

Key bindings per fingerprint are capped
(``MAX_BOUND_KEYS_PER_FINGERPRINT``): replaying the same recording
under endlessly rotating keys must not grow storage without bound
inside the retention window. Past the cap a new key is simply not
bound — replay by content fingerprint still returns the original
job; only conflict detection for that unbound key is given up.
"""
from __future__ import annotations

import hashlib
import re
import threading
import time
from dataclasses import dataclass, field

# Client keys: UUIDs from the app; keep them short and boring so a
# key cannot bloat storage or smuggle control characters into logs.
IDEMPOTENCY_KEY_RE = re.compile(r"^[A-Za-z0-9._-]{8,128}$")

# A pending claim covers only quota-reserve + queue-submit (the
# upload is already streamed and validated before claiming), so it
# normally completes in well under a second. Past this age the
# claiming process is presumed dead and the claim may be superseded.
PENDING_STALE_SECONDS = 120.0

# Cap on Idempotency-Keys bound to one (identity, fingerprint)
# record; see the module docstring. 64 is far above legitimate
# retry behaviour (the app uses one stable key per submission).
MAX_BOUND_KEYS_PER_FINGERPRINT = 64

STATE_PENDING = "pending"
STATE_COMPLETE = "complete"

# claim() outcomes.
CLAIMED = "claimed"        # caller owns the claim; proceed to submit
EXISTING = "existing"      # a record already exists; inspect/replay it
CONFLICT = "conflict"      # key bound to a different fingerprint


def hash_identity(identity: str) -> str:
    return hashlib.sha256(identity.encode()).hexdigest()


def hash_key(key: str) -> str:
    return hashlib.sha256(key.encode()).hexdigest()


class ContentFingerprint:
    """Streaming SHA-256 over canonical request metadata + audio.

    The metadata binds the fingerprint to the requested range, so
    the same audio submitted for a different surah/ayah range is a
    different submission. Filename and declared duration are
    deliberately excluded: they may legitimately vary between
    retries of the same recording, while the audio bytes and range
    may not.
    """

    def __init__(self, *, surah: int, ayah_start: int, ayah_end: int,
                 riwaya: str) -> None:
        self._hash = hashlib.sha256()
        self._hash.update(
            f"isghaa-analysis-v1|{surah}|{ayah_start}|{ayah_end}|"
            f"{riwaya}|".encode()
        )

    def update(self, chunk: bytes) -> None:
        self._hash.update(chunk)

    def hexdigest(self) -> str:
        return self._hash.hexdigest()


@dataclass
class IdempotencyRecord:
    identity_hash: str
    fingerprint: str
    job_id: str
    state: str = STATE_PENDING
    # Filled at completion: the original acceptance response fields,
    # replayed verbatim (status is read live from the job instead).
    priority: str | None = None
    over_quota: bool = False
    queue_position: int | None = None
    quota: dict | None = None
    created_at: float = field(default_factory=time.time)
    updated_at: float = field(default_factory=time.time)
    expires_at: float = 0.0

    def to_dict(self) -> dict:
        return {
            "identity_hash": self.identity_hash,
            "fingerprint": self.fingerprint,
            "job_id": self.job_id,
            "state": self.state,
            "priority": self.priority,
            "over_quota": self.over_quota,
            "queue_position": self.queue_position,
            "quota": self.quota,
            "created_at": self.created_at,
            "updated_at": self.updated_at,
            "expires_at": self.expires_at,
        }

    @classmethod
    def from_dict(cls, raw: object) -> "IdempotencyRecord":
        """Rebuild from a durable store; corrupt records raise
        ValueError (callers treat as missing) instead of crashing
        or replaying nonsense. Unknown extra fields are ignored."""
        if not isinstance(raw, dict):
            raise ValueError("corrupt idempotency record")

        def bounded_str(field: str) -> str:
            value = raw.get(field)
            if not isinstance(value, str) or not value or len(value) > 256:
                raise ValueError(f"corrupt idempotency record: {field}")
            return value

        def finite_float(field: str) -> float:
            value = raw.get(field, 0.0)
            if isinstance(value, bool) or not isinstance(value, (int, float)):
                raise ValueError(f"corrupt idempotency record: {field}")
            result = float(value)
            # Bounded epoch range: a corrupt expires_at far in the
            # future would pin the record (and its quota replay)
            # effectively forever; negative times are nonsense.
            if not (0.0 <= result <= 4102444800.0):  # ..2100-01-01 UTC
                raise ValueError(f"corrupt idempotency record: {field}")
            return result

        state = raw.get("state", STATE_PENDING)
        if state not in (STATE_PENDING, STATE_COMPLETE):
            raise ValueError("corrupt idempotency record: state")
        priority = raw.get("priority")
        if priority is not None and priority not in ("normal", "low"):
            raise ValueError("corrupt idempotency record: priority")
        queue_position = raw.get("queue_position")
        if queue_position is not None and (
            isinstance(queue_position, bool)
            or not isinstance(queue_position, int)
            or queue_position < 0
            or queue_position > 1_000_000
        ):
            raise ValueError("corrupt idempotency record: queue_position")
        quota = raw.get("quota")
        if quota is not None and (
            not isinstance(quota, dict)
            or len(quota) > 32
            or any(
                not isinstance(k, str)
                or len(k) > 64
                or not isinstance(v, (bool, int, float, str))
                or (isinstance(v, float) and not (0.0 <= abs(v) <= 1e12))
                or (isinstance(v, str) and len(v) > 256)
                for k, v in quota.items()
            )
        ):
            # Quota is replayed to the client; a corrupt nested
            # blob must not become an unbounded payload.
            raise ValueError("corrupt idempotency record: quota")
        over_quota = raw.get("over_quota", False)
        if not isinstance(over_quota, bool):
            raise ValueError("corrupt idempotency record: over_quota")
        return cls(
            identity_hash=bounded_str("identity_hash"),
            fingerprint=bounded_str("fingerprint"),
            job_id=bounded_str("job_id"),
            state=state,
            priority=priority,
            over_quota=over_quota,
            queue_position=queue_position,
            quota=quota,
            created_at=finite_float("created_at"),
            updated_at=finite_float("updated_at"),
            expires_at=finite_float("expires_at"),
        )

    @property
    def is_pending(self) -> bool:
        return self.state == STATE_PENDING

    def pending_is_stale(self, now: float | None = None) -> bool:
        return self.is_pending and (
            (now if now is not None else time.time()) - self.updated_at
            >= PENDING_STALE_SECONDS
        )


@dataclass(frozen=True)
class ClaimResult:
    outcome: str  # CLAIMED | EXISTING | CONFLICT
    record: IdempotencyRecord | None = None


class InMemoryIdempotencyStore:
    """IdempotencyPort implementation, per-process (see module notes).

    ``claim`` is atomic under one lock: checking the key binding and
    the fingerprint record and creating the pending record happen as
    one step, so concurrent duplicate uploads cannot both proceed.
    """

    def __init__(self, retention_seconds: float) -> None:
        self._retention = retention_seconds
        self._lock = threading.Lock()
        # (identity_hash, fingerprint) -> record
        self._records: dict[tuple[str, str], IdempotencyRecord] = {}
        # (identity_hash, key_hash) -> fingerprint
        self._keys: dict[tuple[str, str], str] = {}
        # Reverse index (identity_hash, fingerprint) -> {key_hash}.
        # Without it, deleting one record scanned every bound key,
        # so prune_expired over n stale records was O(n^2) — 3000
        # expired records took ~0.4s of event-loop time, and a
        # retention window's worth of rotating identities would
        # stall the API for minutes in the prune loop.
        self._keys_by_record: dict[tuple[str, str], set[str]] = {}

    # -- internals (lock held) -----------------------------------------
    def _live_record(
        self, identity_hash: str, fingerprint: str, now: float
    ) -> IdempotencyRecord | None:
        record = self._records.get((identity_hash, fingerprint))
        if record is not None and record.expires_at <= now:
            self._delete_locked(identity_hash, fingerprint)
            return None
        return record

    def _delete_locked(self, identity_hash: str, fingerprint: str) -> None:
        self._records.pop((identity_hash, fingerprint), None)
        for key_hash in self._keys_by_record.pop(
                (identity_hash, fingerprint), ()):
            self._keys.pop((identity_hash, key_hash), None)

    def _bind_locked(
        self, identity_hash: str, key_hash: str, fingerprint: str
    ) -> bool:
        """Bind key -> fingerprint unless the per-record cap is
        already reached by other keys (module docstring)."""
        bound_keys = self._keys_by_record.setdefault(
            (identity_hash, fingerprint), set())
        if key_hash not in bound_keys and (
            len(bound_keys) >= MAX_BOUND_KEYS_PER_FINGERPRINT
        ):
            return False
        bound_keys.add(key_hash)
        self._keys[(identity_hash, key_hash)] = fingerprint
        return True

    def _new_record_locked(
        self, identity_hash: str, key_hash: str, fingerprint: str,
        job_id: str, now: float,
    ) -> IdempotencyRecord:
        record = IdempotencyRecord(
            identity_hash=identity_hash,
            fingerprint=fingerprint,
            job_id=job_id,
            created_at=now,
            updated_at=now,
            expires_at=now + self._retention,
        )
        self._records[(identity_hash, fingerprint)] = record
        self._bind_locked(identity_hash, key_hash, fingerprint)
        return record

    # -- port ------------------------------------------------------------
    def claim(
        self,
        *,
        identity_hash: str,
        key_hash: str,
        fingerprint: str,
        job_id: str,
        supersede_job_id: str | None = None,
    ) -> ClaimResult:
        now = time.time()
        with self._lock:
            bound = self._keys.get((identity_hash, key_hash))
            if bound is not None and bound != fingerprint:
                # Key bound to other content: conflict, unless that
                # record has expired (then the key is free again).
                if self._live_record(identity_hash, bound, now) is not None:
                    return ClaimResult(CONFLICT)
                self._keys.pop((identity_hash, key_hash), None)
                bound = None
            existing = self._live_record(identity_hash, fingerprint, now)
            if existing is None:
                return ClaimResult(
                    CLAIMED,
                    self._new_record_locked(
                        identity_hash, key_hash, fingerprint, job_id, now),
                )
            if (
                supersede_job_id is not None
                and existing.job_id == supersede_job_id
                and (not existing.is_pending
                     or existing.pending_is_stale(now))
            ):
                # Failed/pruned job, or a dead pending claim: replace
                # it, keeping every key already bound to this
                # fingerprint pointed at the new job.
                record = IdempotencyRecord(
                    identity_hash=identity_hash,
                    fingerprint=fingerprint,
                    job_id=job_id,
                    created_at=now,
                    updated_at=now,
                    expires_at=now + self._retention,
                )
                self._records[(identity_hash, fingerprint)] = record
                self._bind_locked(identity_hash, key_hash, fingerprint)
                return ClaimResult(CLAIMED, record)
            if not existing.is_pending:
                # Bind this key to the completed record so reusing it
                # for different content conflicts from now on
                # (subject to the per-record binding cap).
                self._bind_locked(identity_hash, key_hash, fingerprint)
            return ClaimResult(EXISTING, existing)

    def complete(
        self,
        *,
        identity_hash: str,
        fingerprint: str,
        job_id: str,
        priority: str,
        over_quota: bool,
        queue_position: int,
        quota: dict,
    ) -> bool:
        """Mark a pending claim accepted. False if the claim was
        superseded meanwhile (the job still ran; only the replay
        record points at the superseding job)."""
        now = time.time()
        with self._lock:
            record = self._live_record(identity_hash, fingerprint, now)
            if record is None or record.job_id != job_id:
                return False
            record.state = STATE_COMPLETE
            record.priority = priority
            record.over_quota = over_quota
            record.queue_position = queue_position
            record.quota = quota
            record.updated_at = now
            return True

    def release(
        self, *, identity_hash: str, fingerprint: str, job_id: str
    ) -> bool:
        """Drop a pending claim whose submission was refused (queue
        full, store error): no job exists, so a retry with the same
        key/recording must be free to submit afresh. A completed
        record is never released here."""
        with self._lock:
            record = self._records.get((identity_hash, fingerprint))
            if (
                record is None
                or record.job_id != job_id
                or not record.is_pending
            ):
                return False
            self._delete_locked(identity_hash, fingerprint)
            return True

    def prune_expired(self) -> int:
        now = time.time()
        with self._lock:
            stale = [
                (ih, fp) for (ih, fp), record in self._records.items()
                if record.expires_at <= now
            ]
            for identity_hash, fingerprint in stale:
                self._delete_locked(identity_hash, fingerprint)
            return len(stale)
