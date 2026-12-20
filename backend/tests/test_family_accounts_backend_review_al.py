# SPDX-License-Identifier: AGPL-3.0-or-later
"""Family/accounts/sync backend review (al).

Defect pinned: cancelling the guard task while it awaited the
upload body (shutdown / transport teardown) skipped spool.close(),
so a spooled recording that had rolled to disk stayed on disk
until the next startup orphan sweep instead of being deleted
with the request — audio retention the privacy contract forbids.
The disconnect/oversized/timeout returns already closed it;
cancellation was the one exit that did not.
"""
import asyncio
import tempfile

from app.config import Settings
from app.main import _GuardMiddleware, _RateLimiter
from app.metrics import MetricsRegistry


def test_guard_spool_closed_on_cancellation_mid_upload(
        tmp_audio_dir, monkeypatch):
    tmp_audio_dir.mkdir(parents=True)
    # O_TMPFILE platforms give the spool no directory name, so
    # track close() itself rather than listing the tmp dir.
    spools = []
    real_spooled = tempfile.SpooledTemporaryFile

    def recording_spooled(*args, **kwargs):
        spool = real_spooled(*args, **kwargs)
        spools.append(spool)
        return spool

    monkeypatch.setattr(
        "app.main.tempfile.SpooledTemporaryFile", recording_spooled)

    async def downstream(scope, receive, send):  # pragma: no cover
        raise AssertionError("downstream must not run")

    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    guard = _GuardMiddleware(
        downstream,
        settings=settings,
        metrics=MetricsRegistry(),
        limiter=_RateLimiter(100),
        ip_limiter=_RateLimiter(100),
        poll_limiter=_RateLimiter(100),
        poll_ip_limiter=_RateLimiter(100),
        resolve_identity=lambda authorization, client_id: "legacy:x",
        client_ip=lambda request: "127.0.0.1",
    )
    scope = {
        "type": "http",
        "method": "POST",
        "path": "/v1/analyze",
        "headers": [
            (b"content-type",
             b"multipart/form-data; boundary=----test"),
            (b"transfer-encoding", b"chunked"),
        ],
        "client": ("127.0.0.1", 1234),
    }

    async def scenario():
        second_read = asyncio.Event()
        reads = 0

        async def receive():
            nonlocal reads
            reads += 1
            if reads == 1:
                # Past the 1 MiB RAM spool: rolls to a disk file.
                return {
                    "type": "http.request",
                    "body": b"x" * (1024 * 1024 + 4096),
                    "more_body": True,
                }
            second_read.set()
            await asyncio.sleep(3600)  # body never finishes

        async def send(message):  # pragma: no cover
            raise AssertionError("no response expected")

        task = asyncio.create_task(guard(scope, receive, send))
        await asyncio.wait_for(second_read.wait(), timeout=5)
        # The recording is spooled (rolled past RAM) in flight.
        assert len(spools) == 1 and not spools[0].closed
        task.cancel()
        try:
            await task
        except asyncio.CancelledError:
            pass
        else:  # pragma: no cover
            raise AssertionError("cancellation must propagate")

    asyncio.run(scenario())
    # Closed (deleted) with the request, not left for the
    # startup sweep; and nothing named remains either.
    assert spools[0].closed
    assert list(tmp_audio_dir.iterdir()) == []
