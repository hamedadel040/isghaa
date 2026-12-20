# SPDX-License-Identifier: AGPL-3.0-or-later
"""Per-device token revocation (individual, no secret rotation).

Device tokens stay stateless HMAC (app/device_auth.py); revocation
adds one deny-list check after signature+expiry verification, so a
single abused/leaked device is cut off (401 DEVICE_TOKEN_REVOKED)
while every other device keeps working. A forged token naming a
revoked id still fails as DEVICE_TOKEN_INVALID — revocation state is
never an oracle for unsigned ids.

Storage is a plain file (``ISGHAA_REVOKED_DEVICES_FILE``), one
SHA-256 hash of a device id per line — never the id or token itself,
so the file enumerates nobody. The file is re-read whenever it
changes (inode/mtime/size), so the admin CLI
(``scripts/revoke_device.py``) takes effect without a restart and
without any new HTTP admin surface or admin credential: whoever can
write the file already has host access. Unset = empty in-memory
registry (programmatic revoke only, lost on restart).

Honest limits: the file is host-local — multi-host deployments must
sync it to every instance (config management) or move the set to the
shared store later; revocation blocks new submissions and job reads
but a job already queued/running finishes (its result stays
unreadable, audio still deleted); and a revoked anonymous device can
re-register a fresh identity — this cuts off one identity, it is not
a ban of a person (registration rate limit + quota still apply).
"""
from __future__ import annotations

import hashlib
import logging
import os
import re
import tempfile
import threading
from contextlib import contextmanager
from pathlib import Path

from .log_safety import install_log_safety

install_log_safety()
log = logging.getLogger("isghaa.device_revocation")

_DEVICE_ID_RE = re.compile(r"^[0-9a-f]{32}$")
_HASH_RE = re.compile(r"^[0-9a-f]{64}$")
# Domain-separated so the hash can never be confused with a hash of
# the bare id computed for some other purpose.
_HASH_DOMAIN = b"isghaa:revoked-device:v1:"


def hash_device_id(device_id: str) -> str:
    """SHA-256 hex stored in the revocation file for ``device_id``."""
    if not _DEVICE_ID_RE.match(device_id or ""):
        raise ValueError("device_id must be 32 lowercase hex characters")
    return hashlib.sha256(_HASH_DOMAIN + device_id.encode("ascii")).hexdigest()


def extract_device_id(value: str) -> str:
    """Accept a bare device id, a ``device:<id>`` identity, or a full
    ``v1.…`` token (admin pasting what was leaked/reported) and return
    the device id. The token is parsed, never verified or echoed:
    revoking an id needs no proof the token was genuine — a bogus id
    in the list harms nobody, ids are 128-bit random."""
    raw = (value or "").strip()
    if raw.startswith("device:"):
        raw = raw[len("device:"):]
    elif raw.startswith("v1."):
        parts = raw.split(".")
        raw = parts[1] if len(parts) == 5 else ""
    if not _DEVICE_ID_RE.match(raw):
        raise ValueError(
            "expected a device_id (32 hex), device:<id>, or a v1 device token"
        )
    return raw


def parse_revoked_hashes(text: str) -> frozenset[str]:
    """Strict file format: one 64-hex hash per line, blank lines and
    ``#`` comments allowed. Anything else is an operator error and
    raises (line number only, never the content)."""
    hashes: set[str] = set()
    for number, line in enumerate(text.splitlines(), start=1):
        entry = line.strip()
        if not entry or entry.startswith("#"):
            continue
        if not _HASH_RE.match(entry):
            raise ValueError(
                f"revoked-devices file line {number} is not a "
                "SHA-256 hash (use scripts/revoke_device.py)"
            )
        hashes.add(entry)
    return frozenset(hashes)


def write_revoked_hashes(path: Path, hashes: frozenset[str]) -> None:
    """Atomically replace the revocation file (temp file in the same
    directory + fsync + os.replace, mode 0600), so a reader never
    sees a half-written list and the inode change guarantees the
    running app notices the update."""
    path.parent.mkdir(parents=True, exist_ok=True)
    body = "".join(f"{h}\n" for h in sorted(hashes))
    fd, tmp_name = tempfile.mkstemp(
        dir=path.parent, prefix=".revoked-devices-", suffix=".tmp"
    )
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="ascii") as tmp:
            tmp.write(body)
            tmp.flush()
            os.fsync(tmp.fileno())
        os.replace(tmp_name, path)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise
    # Fsync the directory too (best-effort): without it a power
    # loss can roll back the rename itself and silently resurrect
    # a revoked device after reboot.
    try:
        dir_fd = os.open(path.parent, os.O_RDONLY)
        try:
            os.fsync(dir_fd)
        finally:
            os.close(dir_fd)
    except OSError:
        pass


_writer_locks_guard = threading.Lock()
_writer_locks: dict[str, threading.Lock] = {}


@contextmanager
def _writer_lock(path: Path):
    """Serialize read-modify-write across threads AND processes.

    The advisory flock lives here, not only in the admin CLI, so a
    programmatic writer and a CLI writer (or two CLIs) cannot lose
    each other's revocation: without it, writer A reloads, writer B
    revokes and writes, then A writes its stale set + its own entry
    and B's revocation silently disappears. Readers never lock —
    atomic replace gives them a whole old or whole new list. The
    lock key/file use the resolved path so relative/absolute and
    symlinked-directory aliases of the same file share one lock.
    Local filesystem only: flock over NFS is unreliable, which the
    host-local design already assumes."""
    resolved = path.resolve()
    with _writer_locks_guard:
        thread_lock = _writer_locks.setdefault(
            str(resolved), threading.Lock()
        )
    with thread_lock:
        try:
            import fcntl
        except ImportError:  # non-POSIX dev machine: threads only
            yield
            return
        resolved.parent.mkdir(parents=True, exist_ok=True)
        lock_path = resolved.with_name(resolved.name + ".lock")
        fd = os.open(lock_path, os.O_RDWR | os.O_CREAT, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(fd, fcntl.LOCK_UN)
        finally:
            os.close(fd)


class DeviceRevocationRegistry:
    """Thread-safe revoked-device set, optionally file-backed.

    With ``path`` set the file must already exist and parse at
    construction (a typo'd path fails startup instead of silently
    disabling revocation), and every check stats the file and
    reloads on change. If a later edit makes it unreadable/corrupt,
    the last good set stays in force and the failure is logged once
    per file version — new revocations then do not apply until the
    file is fixed, which the log line makes visible.
    """

    def __init__(
        self,
        path: Path | None = None,
        initial_device_ids: tuple[str, ...] = (),
    ) -> None:
        self._path = path
        self._lock = threading.Lock()
        self._hashes: frozenset[str] = frozenset(
            hash_device_id(d) for d in initial_device_ids
        )
        self._stamp: tuple[int, int, int] | None = None
        # Stamp of the last unreadable version already logged. A
        # deleted file has stamp None, so it needs its own sentinel
        # value: comparing None == None would silently skip the
        # "file disappeared" log forever.
        self._failed_stamp: tuple[int, int, int] | None = None
        self._failed_missing = False
        if path is not None:
            if initial_device_ids:
                # The file is the source of truth when configured;
                # silently dropping the initial ids would un-revoke
                # them, so refuse the ambiguous combination loudly.
                raise ValueError(
                    "initial_device_ids cannot combine with a "
                    "revoked-devices file (the file is authoritative)"
                )
            # Fail fast: missing/corrupt at startup is a config error.
            self._hashes = self._read_file()
            self._stamp = self._stat_stamp()

    # -- file handling -------------------------------------------------
    def _stat_stamp(self) -> tuple[int, int, int] | None:
        assert self._path is not None
        try:
            st = self._path.stat()
        except OSError:
            return None
        return (st.st_ino, st.st_mtime_ns, st.st_size)

    def _read_file(self) -> frozenset[str]:
        assert self._path is not None
        return parse_revoked_hashes(self._path.read_text(encoding="ascii"))

    def _reload_if_changed(self) -> None:
        if self._path is None:
            return
        stamp = self._stat_stamp()
        with self._lock:
            if stamp is not None and stamp == self._stamp:
                return
            if stamp is None and self._failed_missing:
                return  # deletion already logged once
            if stamp is not None and stamp == self._failed_stamp:
                return  # this bad version already logged once
            try:
                if stamp is None:
                    raise OSError("revoked-devices file disappeared")
                hashes = self._read_file()
            except (OSError, ValueError, UnicodeDecodeError):
                # Keep the last good set; log once per bad version
                # (and once for a deletion, via _failed_missing).
                self._failed_stamp = stamp
                self._failed_missing = stamp is None
                log.exception(
                    "revoked-devices file unreadable/invalid; keeping "
                    "last good set of %d (fix the file: new "
                    "revocations are NOT applying)",
                    len(self._hashes),
                )
                return
            self._hashes = hashes
            self._stamp = stamp
            self._failed_stamp = None
            self._failed_missing = False

    # -- queries / mutation ---------------------------------------------
    def is_revoked(self, device_id: str) -> bool:
        if not _DEVICE_ID_RE.match(device_id or ""):
            return False
        self._reload_if_changed()
        return hash_device_id(device_id) in self._hashes

    def __len__(self) -> int:
        self._reload_if_changed()
        return len(self._hashes)

    def hashes(self) -> frozenset[str]:
        self._reload_if_changed()
        return self._hashes

    def revoke(self, device_id: str) -> bool:
        """Revoke one device; True if newly added. File-backed
        registries write through atomically (the CLI path); an
        in-memory registry is process-local and lost on restart."""
        return self._mutate(hash_device_id(device_id), add=True)

    def unrevoke(self, device_id: str) -> bool:
        """Lift a revocation; True if it was present. The same token
        works again (until expiry) — use for a false-positive abuse
        call, not as a routine undo for a leaked token."""
        return self._mutate(hash_device_id(device_id), add=False)

    def _mutate(self, hashed: str, *, add: bool) -> bool:
        if self._path is None:
            with self._lock:
                if add == (hashed in self._hashes):
                    return False
                self._hashes = (
                    self._hashes | {hashed}
                    if add
                    else self._hashes - {hashed}
                )
                return True
        with _writer_lock(self._path):
            # Fresh read UNDER the writer lock: basing the update
            # on a set reloaded before another writer landed would
            # silently un-revoke that writer's device (lost
            # update). A corrupt file fails loudly instead of being
            # overwritten from the stale last-good set; a deleted
            # file is recreated from last-good (recovery path).
            try:
                current = self._read_file()
            except FileNotFoundError:
                current = self._hashes
            with self._lock:
                if add == (hashed in current):
                    self._hashes = current
                    self._stamp = self._stat_stamp()
                    return False
                updated = (
                    current | {hashed} if add else current - {hashed}
                )
                write_revoked_hashes(self._path, updated)
                self._hashes = updated
                self._stamp = self._stat_stamp()
                self._failed_stamp = None
                self._failed_missing = False
                return True
