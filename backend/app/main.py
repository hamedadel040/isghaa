# SPDX-License-Identifier: AGPL-3.0-or-later
"""Isghaa (إصغاء) recitation-analysis backend — API layer.

Contract (canonical version: docs/api-contract.md, pinned by
tests/test_api_contract.py; README summarises it):
  GET  /health                 liveness + queue/model status (no auth)
  GET  /ready                  readiness: model warmup + store (no auth)
  GET  /metrics                Prometheus-text aggregate metrics
  GET  /admin/monitor          local monitoring dashboard (HTML)
  GET  /admin/monitor.json     aggregate JSON behind the dashboard
                               (metrics/monitor: ISGHAA_METRICS_TOKEN
                               if set, else loopback peers only)
  POST /v1/devices/register    anonymous device identity -> 201
                               {device_id, device_token, expires_at}
  POST /v1/analyze             multipart audio + surah/ayah range +
                               riwaya -> 202 {job_id, priority,
                               quota, poll_url}. Optional
                               Idempotency-Key header: same key or
                               same content fingerprint (audio +
                               range) replays the original job with
                               no second quota reservation
                               (idempotent_replay=true); same key
                               with different content -> 409
                               IDEMPOTENCY_KEY_CONFLICT; duplicate
                               while accepting -> 409
                               IDEMPOTENCY_IN_PROGRESS. No header =
                               legacy behaviour (always a new job).
                               See app/idempotency.py.
  GET  /v1/jobs/{job_id}       job status and, when done, the result

Auth: production identity is the per-device HMAC-signed token from
registration (``Authorization: Bearer v1.…``); quota and job ownership
bind to the identity inside the verified token only. The legacy shared
``ISGHAA_API_TOKEN`` + ``X-Client-Id`` path remains optional for
development/compatibility and lives in a separate identity namespace,
so it can never read a device job or spend a device quota.

Privacy: uploaded audio is written to a temp file, analysed, and
deleted immediately afterwards — including on error. It is never
stored, logged, or retained by the model port.
"""
from __future__ import annotations

import asyncio
import ipaddress
import json
import logging
import math
import os
import re
import secrets
import stat
import tempfile
import time
import uuid
from collections import defaultdict, deque
from contextlib import asynccontextmanager
from dataclasses import asdict
from datetime import datetime, timezone
from pathlib import Path

from fastapi import FastAPI, File, Form, Header, HTTPException, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.exception_handlers import http_exception_handler
from fastapi.exceptions import RequestValidationError
from fastapi.responses import HTMLResponse, JSONResponse, PlainTextResponse
from starlette.datastructures import Headers
from starlette.exceptions import HTTPException as StarletteHTTPException

from .alerts import AlertEvaluator
from .audio import ALLOWED_SUFFIXES, matches_magic, wav_duration_seconds
from .client_ip import (
    parse_trusted_proxies,
    resolve_client_ip,
    resolve_client_ip_for_authorization,
)
from .config import Settings
from .device_auth import (
    TOKEN_PREFIX,
    DeviceTokenError,
    device_identity,
    issue_device_token,
    verify_device_token,
)
from .device_revocation import DeviceRevocationRegistry
from .idempotency import (
    CLAIMED,
    CONFLICT,
    IDEMPOTENCY_KEY_RE,
    ContentFingerprint,
    IdempotencyRecord,
    InMemoryIdempotencyStore,
    hash_identity,
    hash_key,
)
from .log_safety import install_log_safety
from .jobs import (
    PRIORITY_LOW,
    PRIORITY_NORMAL,
    REFUSAL_IDENTITY_LIMIT,
    Job,
    QueueSubmission,
    delete_audio_file,
)
from .metrics import MetricsRegistry, ReadinessState
from .monitor import (
    MONITOR_CSP,
    MONITOR_HTML,
    build_monitor_payload,
    metrics_access_allowed,
)
from .model_port import (
    AnalysisRequest,
    FakeModel,
    ModelPort,
    RecitationError,
    WordPosition,
    clean_tajweed_codes,
    validate_analysis_result,
)
from .muaalem_model import MuaalemModelPort
from .ports import (
    IdempotencyPort,
    JobQueuePort,
    JobStorePort,
    QuotaPort,
)
from .quran import normalize_riwaya, validate_range
from .store_backends import build_store_backend

VERSION = "0.1.0"
_CHUNK = 64 * 1024
# Queue/store snapshot behind /health, /ready, /metrics and
# /admin/monitor.json is cached this long (see _queue_snapshot):
# on a durable backend each read is a store round-trip, and
# /health+/ready are unauthenticated, so uncached scrapes let a
# polling flood serialise the API behind the store (Postgres:
# the single shared-connection lock). 1s bounds store reads to
# one per second per process; readiness/store state can lag a
# real change by at most this much.
_QUEUE_SNAPSHOT_TTL_SECONDS = 1.0
install_log_safety()
log = logging.getLogger("isghaa.api")
# X-Client-Id (legacy shared-token path only) is a quota key, not a
# credential: keep it short and boring so it cannot bloat memory or
# smuggle control characters into logs. Device identities never come
# from this header — only from a verified signed token.
_CLIENT_ID_RE = re.compile(r"^[A-Za-z0-9._-]{1,128}$")
# Auth-failure budgets per client IP per minute, per surface.
# Submission/poll limits only run AFTER successful authentication,
# so without these, credential guessing (forged device tokens,
# the legacy shared token, the metrics token) ran at full request
# rate forever. Only failures count — successful authentication
# never consumes the budget — but once the budget is spent the
# surface refuses BEFORE verifying, so even a correct credential
# from that IP waits out the window: bounded NAT collateral
# (<=60s, thresholds far above legitimate retry behaviour) in
# exchange for a hard guessing ceiling. Fixed values, like the
# poll limits; the metrics surface is operator-only, so its
# budget is tighter.
_AUTH_FAILURE_LIMIT_PER_MINUTE = 120
_METRICS_AUTH_FAILURE_LIMIT_PER_MINUTE = 60


class _AuthFailure(Exception):
    """Auth/identity failure with a client-safe uniform error body."""

    def __init__(self, status: int, code: str, message_ar: str, message_en: str):
        super().__init__(code)
        self.status, self.code = status, code
        self.message_ar, self.message_en = message_ar, message_en


class _RateLimiter:
    """Sliding-window limiter for submissions, per (IP, client id).

    In-memory/per-process like the quota; a multi-instance deployment
    needs this (and quota) in shared storage. The IP key comes from
    app/client_ip.py: X-Forwarded-For is honoured only from an
    explicitly trusted proxy peer, never from a direct client.
    """

    # Hard cap on distinct buckets: rotating keys (identities, or
    # source IPs behind a botnet) must not grow this dict without
    # bound inside one window. Past the cap a NEW key is refused
    # (429) until idle buckets expire; known keys keep working.
    _MAX_BUCKETS = 20000

    def __init__(self, per_minute: int) -> None:
        self._limit = per_minute
        self._hits: dict[tuple[str, str], deque[float]] = defaultdict(deque)
        self._last_cleanup = 0.0

    def _cleanup(self, now: float) -> None:
        # Rotating keys must not grow this dict forever: drop
        # buckets idle for a full window (not just empty ones,
        # which rotating keys never become on their own). The
        # scan is throttled by the callers: unthrottled, every
        # allowed request past 10k keys paid an O(n) scan, so key
        # rotation was itself a CPU amplifier.
        self._last_cleanup = now
        for k in [k for k, v in self._hits.items()
                  if not v or now - v[-1] >= 60.0]:
            del self._hits[k]

    def check(self, key: tuple[str, str]) -> float | None:
        """None if a hit would be allowed, else Retry-After seconds.

        Records nothing and — crucially — creates no bucket for a
        new key: the guard checks the per-identity and aggregate
        per-IP limiters together and records only when BOTH pass.
        Recording the per-identity hit first (the previous order)
        meant every aggregate-rejected rotation still minted a
        fresh bucket, so one IP rotating identities grew the dict
        without bound while being "rate limited"."""
        now = time.monotonic()
        hits = self._hits.get(key)
        if hits is None:
            if len(self._hits) >= self._MAX_BUCKETS:
                if now - self._last_cleanup >= 10.0:
                    self._cleanup(now)
                if len(self._hits) >= self._MAX_BUCKETS:
                    return 60.0
            return None
        while hits and now - hits[0] >= 60.0:
            hits.popleft()
        if len(hits) >= self._limit:
            return max(1.0, 60.0 - (now - hits[0]))
        return None

    def record(self, key: tuple[str, str]) -> None:
        """Record one hit; call only after check() passed for every
        limiter guarding the request (no await in between, so the
        check/record pair is atomic on the event loop)."""
        now = time.monotonic()
        self._hits[key].append(now)
        if len(self._hits) > 10000 and now - self._last_cleanup >= 10.0:
            self._cleanup(now)

    def allow(self, key: tuple[str, str]) -> float | None:
        """None if allowed, else seconds to wait (Retry-After)."""
        retry = self.check(key)
        if retry is None:
            self.record(key)
        return retry


def _rate_limit_bucket(client_ip_value: str) -> str:
    """Rate-limit key for an IP: IPv4 exact, IPv6 collapsed to its
    /64. A single IPv6 host normally owns a whole /64 (privacy
    addresses rotate freely inside it), so keying on the exact
    address would let one host mint identities / submit without
    ever hitting a per-IP limit. IPv4 stays exact: NAT already
    shares one address between many users, and widening to a
    subnet would punish unrelated neighbours. Only limiter keys
    use this — the metrics loopback check keeps the exact peer."""
    try:
        address = ipaddress.ip_address(client_ip_value)
    except ValueError:
        return client_ip_value  # e.g. TestClient's "testclient"
    if isinstance(address, ipaddress.IPv6Address):
        if address.ipv4_mapped is not None:
            return str(address.ipv4_mapped)
        return str(ipaddress.IPv6Network(
            (address, 64), strict=False).network_address) + "/64"
    return str(address)


class _GuardMiddleware:
    """Pure-ASGI guard for the authenticated upload surface.

    Runs, in order, before routing/multipart parsing:
    0. header sanity (count/total size, duplicate singleton
       headers, oversized credential headers) and strict
       Content-Length / Transfer-Encoding parsing — ambiguous
       framing is refused, never guessed;
    1. Content-Length fast-path rejection of oversized bodies
       (audio cap on /v1/analyze, a small cap everywhere else);
    2. authentication for /v1/analyze and /v1/jobs/* (identity is
       stashed in scope state for the handler);
    3. submission rate limits (per IP+identity and aggregate
       per-IP) for POST /v1/analyze, and generous polling limits
       for GET /v1/jobs/*;
    4. for /v1/analyze, Content-Type (multipart + sane boundary)
       and Idempotency-Key shape, before a byte is spooled;
    5. a hard cap on ACTUAL streamed body bytes, under a whole-body
       deadline (slow-drip bodies get 408, not a pinned spool):
       the body is spooled (RAM to 1MiB, then a temp file) while
       counting, and aborted with 413 the moment it passes
       max_audio_bytes + multipart margin. A chunked upload
       carries no Content-Length for step 1, and without this the
       multipart parser spooled it to disk in full before the
       handler's streaming cap ran — one anonymous device could
       fill the disk with a single request. The spooled body is
       then replayed to the downstream app and deleted.

    Pure ASGI (not BaseHTTPMiddleware) so the body handling and
    disconnect semantics stay exact. Security headers are added
    to every response passing through.
    """

    def __init__(self, app, *, settings, metrics, limiter,
                 ip_limiter, poll_limiter, poll_ip_limiter,
                 auth_fail_limiter=None,
                 resolve_identity, client_ip) -> None:
        self._app = app
        self._settings = settings
        self._metrics = metrics
        self._limiter = limiter
        self._ip_limiter = ip_limiter
        self._poll_limiter = poll_limiter
        self._poll_ip_limiter = poll_ip_limiter
        self._auth_fail_limiter = (
            auth_fail_limiter
            if auth_fail_limiter is not None
            else _RateLimiter(_AUTH_FAILURE_LIMIT_PER_MINUTE)
        )
        self._resolve_identity = resolve_identity
        self._client_ip = client_ip
        self._max_body_bytes = settings.max_audio_bytes + 64 * 1024
        self._max_non_audio_body_bytes = (
            settings.max_non_audio_body_bytes)
        self._body_timeout = settings.request_body_timeout_seconds

    async def _send_json(self, send, status: int, payload: dict,
                         extra_headers=()) -> None:
        body = json.dumps(payload).encode()
        await send({
            "type": "http.response.start",
            "status": status,
            "headers": [
                (b"content-type", b"application/json"),
                (b"content-length", str(len(body)).encode()),
                (b"x-content-type-options", b"nosniff"),
                (b"cache-control", b"no-store"),
                (b"referrer-policy", b"no-referrer"),
                *extra_headers,
            ],
        })
        await send({"type": "http.response.body", "body": body})

    async def _send_error(self, send, status, code, ar, en,
                          extra_headers=()) -> None:
        await self._send_json(
            send, status,
            {"detail": {"code": code, "message_ar": ar,
                        "message_en": en}},
            extra_headers=extra_headers,
        )

    async def __call__(self, scope, receive, send) -> None:
        if scope["type"] != "http":
            await self._app(scope, receive, send)
            return
        method = scope["method"]
        path = scope["path"]
        headers = Headers(scope=scope)
        is_analyze = method == "POST" and path == "/v1/analyze"
        body_cap = (
            self._max_body_bytes if is_analyze
            else self._max_non_audio_body_bytes
        )
        too_large_code = (
            "AUDIO_TOO_LARGE" if is_analyze else "REQUEST_TOO_LARGE"
        )

        # -- 0. Header/framing sanity, before anything is read.
        # The ASGI server already bounds raw headers, but the guard
        # must not depend on which server/proxy framed the request:
        # duplicate singleton headers (two Content-Lengths, two
        # Authorization lines) and CL+TE together are the classic
        # request-smuggling shapes, and a multi-KiB credential
        # header is never legitimate here.
        raw_headers = scope.get("headers", [])
        singleton_limits = {
            b"authorization": 4096,
            b"content-length": 32,
            b"content-type": 512,
            b"transfer-encoding": 64,
            b"idempotency-key": 8192,
            b"x-client-id": 8192,
            b"x-metrics-token": 4096,
            b"host": 512,
        }
        seen_singletons: set[bytes] = set()
        header_bytes = 0
        framing_error = len(raw_headers) > 100
        for name, value in raw_headers:
            lname = name.lower()
            header_bytes += len(name) + len(value) + 4
            if header_bytes > 64 * 1024:
                framing_error = True
                break
            limit = singleton_limits.get(lname)
            if limit is not None:
                if lname in seen_singletons or len(value) > limit:
                    framing_error = True
                    break
                seen_singletons.add(lname)
        length = headers.get("content-length")
        transfer_encoding = headers.get("transfer-encoding")
        declared_length: int | None = None
        if not framing_error and length is not None:
            stripped = length.strip()
            if not re.fullmatch(r"[0-9]{1,20}", stripped):
                framing_error = True  # negative / signed / junk
            else:
                declared_length = int(stripped)
        if not framing_error and transfer_encoding is not None:
            if length is not None or (
                transfer_encoding.replace(" ", "").lower() != "chunked"
            ):
                framing_error = True
        if framing_error:
            self._metrics.record_error("validation")
            await self._send_error(
                send, 400, "BAD_REQUEST",
                "طلب غير صالح.", "Bad request.")
            return

        # -- 1. Declared-size fast path (route-specific cap).
        if declared_length is not None and declared_length > body_cap:
            self._metrics.record_error("audio")
            # AUDIO_TOO_LARGE names the audio file itself; an
            # oversized body on any other route (register,
            # health, ...) is a plain request-size refusal, so
            # clients never branch on an audio code for a
            # request that carried no audio.
            await self._send_error(
                send, 413, too_large_code,
                "حجم الطلب يتجاوز الحد المسموح.",
                "Request body exceeds the size limit.")
            return

        # Authenticate BEFORE routing/multipart parsing, so an
        # unauthenticated or forged-token upload is rejected
        # without spooling its body to disk. OPTIONS (CORS
        # preflight) carries no credentials and is handled by
        # the CORS middleware downstream.
        if method != "OPTIONS" and (
            path == "/v1/analyze" or path.startswith("/v1/jobs/")
        ):
            # Credential-guessing ceiling (see the constants at
            # module top): checked before verification, recorded
            # only on a 401 failure, so legitimate clients never
            # spend it and a guessing IP is refused outright once
            # the minute's failure budget is gone.
            auth_fail_key = (
                _rate_limit_bucket(self._client_ip(Request(scope))),
                "auth-fail",
            )
            retry = self._auth_fail_limiter.check(auth_fail_key)
            if retry is not None:
                self._metrics.record_error("rate_limited")
                await self._send_json(
                    send, 429, {"detail": {
                        "code": "RATE_LIMITED",
                        "message_ar": "محاولات مصادقة فاشلة كثيرة في وقت قصير؛ انتظر قليلًا ثم حاول.",
                        "message_en": "Too many failed authentication attempts; retry shortly."}},
                    extra_headers=[
                        (b"retry-after", str(int(retry)).encode())],
                )
                return
            try:
                identity = self._resolve_identity(
                    headers.get("authorization"),
                    headers.get("x-client-id"),
                )
            except _AuthFailure as failure:
                self._metrics.record_error("auth")
                if failure.status == 401:
                    self._auth_fail_limiter.record(auth_fail_key)
                await self._send_json(
                    send, failure.status, {"detail": {
                        "code": failure.code,
                        "message_ar": failure.message_ar,
                        "message_en": failure.message_en}},
                    # RFC 9110: a 401 must carry a challenge.
                    extra_headers=[(b"www-authenticate", b"Bearer")]
                    if failure.status == 401 else [],
                )
                return
            scope.setdefault("state", {})["identity"] = identity

        if method == "GET" and path.startswith("/v1/jobs/"):
            # Polling was unlimited: one identity could flood job
            # reads, and on the Postgres backend every read queues
            # on the single shared-connection lock, serialising the
            # whole API. Generous caps (300/min per IP+identity,
            # 900/min aggregate per IP — far above an app polling
            # a few jobs once a second) bound that without touching
            # legitimate polling. Checked/recorded as a pair, like
            # submissions, so rotation mints no buckets.
            bucket = _rate_limit_bucket(
                self._client_ip(Request(scope)))
            identity_key = (bucket, scope["state"]["identity"])
            ip_key = (bucket, "poll-ip")
            retry = self._poll_limiter.check(identity_key)
            if retry is None:
                retry = self._poll_ip_limiter.check(ip_key)
            if retry is not None:
                self._metrics.record_error("rate_limited")
                await self._send_json(
                    send, 429, {"detail": {
                        "code": "RATE_LIMITED",
                        "message_ar": "طلبات كثيرة في وقت قصير؛ انتظر قليلًا ثم حاول.",
                        "message_en": "Too many requests; retry shortly."}},
                    extra_headers=[
                        (b"retry-after", str(int(retry)).encode())],
                )
                return
            self._poll_limiter.record(identity_key)
            self._poll_ip_limiter.record(ip_key)

        if is_analyze:
            # Rate-limit before the upload is read/spooled: a
            # limited flood must not pay (or make us pay) full
            # upload + spool cost per request.
            bucket = _rate_limit_bucket(
                self._client_ip(Request(scope)))
            identity_key = (bucket, scope["state"]["identity"])
            ip_key = (bucket, "analyze-ip")
            # Check BOTH, then record BOTH: recording the
            # per-identity hit before the aggregate check let
            # aggregate-rejected identity rotation mint a fresh
            # limiter bucket per request (unbounded dict growth
            # from one IP while nominally rate-limited).
            retry = self._limiter.check(identity_key)
            if retry is None:
                retry = self._ip_limiter.check(ip_key)
            if retry is not None:
                self._metrics.record_error("rate_limited")
                await self._send_json(
                    send, 429, {"detail": {
                        "code": "RATE_LIMITED",
                        "message_ar": "طلبات كثيرة في وقت قصير؛ انتظر قليلًا ثم حاول.",
                        "message_en": "Too many submissions; retry shortly."}},
                    extra_headers=[
                        (b"retry-after", str(int(retry)).encode())],
                )
                return
            self._limiter.record(identity_key)
            self._ip_limiter.record(ip_key)
            # Cheap shape checks BEFORE spooling up to 10 MiB: a
            # non-multipart body or a malformed Idempotency-Key
            # used to be discovered only after the whole upload
            # was spooled and multipart-parsed.
            content_type = headers.get("content-type") or ""
            media_type, _, params = content_type.partition(";")
            boundary = None
            for param in params.split(";"):
                key, _, value = param.partition("=")
                if key.strip().lower() == "boundary":
                    boundary = value.strip().strip('"')
            media = media_type.strip().lower()
            if content_type.strip() and (
                # urlencoded is allowed through to field
                # validation (it cannot carry the file, so it
                # 422s there, as before); anything that is not a
                # form encoding at all is refused before spooling.
                media not in (
                    "multipart/form-data",
                    "application/x-www-form-urlencoded",
                )
                or (
                    media == "multipart/form-data"
                    and (
                        not boundary
                        or not re.fullmatch(
                            r"[A-Za-z0-9'()+_,\-./:=?]{1,70}",
                            boundary)
                    )
                )
            ):
                self._metrics.record_error("validation")
                await self._send_error(
                    send, 415, "UNSUPPORTED_MEDIA_TYPE",
                    "يجب إرسال الصوت بصيغة multipart/form-data.",
                    "Audio must be sent as multipart/form-data.")
                return
            idempotency_key = (
                headers.get("idempotency-key") or "").strip()
            if idempotency_key and not IDEMPOTENCY_KEY_RE.match(
                idempotency_key
            ):
                self._metrics.record_error("validation")
                await self._send_error(
                    send, 422, "INVALID_IDEMPOTENCY_KEY",
                    "مفتاح عدم التكرار غير صالح.",
                    "Invalid Idempotency-Key.")
                return

        spool = None
        downstream_receive = receive
        # Spool any body that actually arrives (analyze always, so
        # an empty/missing body still reaches validation; other
        # routes only when a body is declared or chunked) under
        # the route cap AND a whole-body deadline. Without the
        # deadline a slow-drip upload pinned its connection and
        # spool file indefinitely; without spooling non-audio
        # routes, a chunked register/health body was unbounded.
        if is_analyze or transfer_encoding is not None or (
            declared_length or 0
        ) > 0:
            tmp_dir = self._settings.tmp_dir
            if tmp_dir is not None:
                tmp_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
            spool = tempfile.SpooledTemporaryFile(
                max_size=min(1024 * 1024, body_cap),
                dir=str(tmp_dir) if tmp_dir is not None else None,
                # The spooled body carries the recording: name it
                # like the analysis temp file so, where the
                # platform gives the spool a directory name (not
                # O_TMPFILE), a crash mid-upload leaves an isghaa-*
                # orphan the startup sweep deletes, not an
                # anonymous tmp* file it skips.
                prefix="isghaa-spool-",
            )
            seen = 0
            deadline = time.monotonic() + self._body_timeout
            # Cancellation (shutdown / transport teardown)
            # while awaiting the body must close the spool
            # too: it carries the recording, and an unclosed
            # spool kept the audio on disk until the next
            # startup sweep instead of deleting it with the
            # request. The refused/disconnect returns below
            # already closed it; close() is idempotent.
            try:
                while True:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        spool.close()
                        self._metrics.record_error("request_timeout")
                        await self._send_error(
                            send, 408, "REQUEST_TIMEOUT",
                            "استغرق إرسال الطلب وقتًا طويلًا؛ حاول مجددًا.",
                            "Request body took too long to arrive; "
                            "retry.")
                        return
                    try:
                        message = await asyncio.wait_for(
                            receive(), timeout=remaining)
                    except TimeoutError:
                        spool.close()
                        self._metrics.record_error("request_timeout")
                        await self._send_error(
                            send, 408, "REQUEST_TIMEOUT",
                            "استغرق إرسال الطلب وقتًا طويلًا؛ حاول مجددًا.",
                            "Request body took too long to arrive; "
                            "retry.")
                        return
                    if message["type"] == "http.disconnect":
                        spool.close()
                        return  # client went away mid-upload
                    if message["type"] != "http.request":
                        continue
                    chunk = message.get("body", b"")
                    seen += len(chunk)
                    if seen > body_cap:
                        spool.close()
                        self._metrics.record_error("audio")
                        await self._send_error(
                            send, 413, too_large_code,
                            "حجم الطلب يتجاوز الحد المسموح.",
                            "Request body exceeds the size limit.")
                        return
                    spool.write(chunk)
                    if not message.get("more_body", False):
                        break
            except BaseException:
                spool.close()
                raise
            spool.seek(0)
            exhausted = False

            async def replay_receive():
                nonlocal exhausted
                if exhausted:
                    # Body fully replayed: anything further is the
                    # disconnect signal from the real transport.
                    return await receive()
                chunk = spool.read(_CHUNK)
                if chunk:
                    return {"type": "http.request", "body": chunk,
                            "more_body": True}
                exhausted = True
                return {"type": "http.request", "body": b"",
                        "more_body": False}

            downstream_receive = replay_receive

        async def send_with_security_headers(message) -> None:
            if message["type"] == "http.response.start":
                present = {name.lower()
                           for name, _ in message.get("headers", [])}
                extra = [
                    (name, value)
                    for name, value in (
                        (b"x-content-type-options", b"nosniff"),
                        (b"cache-control", b"no-store"),
                        (b"referrer-policy", b"no-referrer"),
                    )
                    if name not in present
                ]
                if extra:
                    message = {**message, "headers": [
                        *message.get("headers", []), *extra]}
            await send(message)

        try:
            await self._app(scope, downstream_receive,
                            send_with_security_headers)
        finally:
            if spool is not None:
                spool.close()


def _error(status: int, code: str, message_ar: str, message_en: str,
           headers: dict | None = None) -> HTTPException:
    return HTTPException(
        status_code=status,
        detail={"code": code, "message_ar": message_ar, "message_en": message_en},
        headers=headers,
    )


def _is_int(value: object) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _error_payload(error: RecitationError, request: AnalysisRequest) -> dict:
    """Serialize one error: legacy flat fields verbatim (old clients
    unchanged) plus the optional contract-v2 ``position``.

    A position is only sent when it is internally consistent with the
    request and the legacy fields — a model returning a wrong surah,
    an ayah outside the requested range, a mismatched ayah/word, or a
    negative index gets ``position: null`` instead of making clients
    highlight the wrong word. The note itself is never dropped.
    """
    payload = asdict(error)
    # Alignment metadata is additive; sanitise it like position so a
    # misbehaving model cannot send a non-finite/out-of-range
    # confidence or a non-boolean uncertain flag to clients.
    confidence = error.alignment_confidence
    payload["alignment_confidence"] = (
        float(confidence)
        if isinstance(confidence, (int, float))
        and not isinstance(confidence, bool)
        and math.isfinite(confidence)
        and 0.0 <= confidence <= 1.0
        else None
    )
    payload["alignment_uncertain"] = error.alignment_uncertain is True
    method = error.alignment_method
    payload["alignment_method"] = (
        method if isinstance(method, str) and 0 < len(method) <= 64 else None
    )
    payload["tajweed_codes"] = list(clean_tajweed_codes(error.tajweed_codes))
    position = error.position
    valid = (
        isinstance(position, WordPosition)
        and _is_int(position.surah)
        and position.surah == request.surah
        and _is_int(position.ayah)
        and position.ayah == error.ayah
        and request.ayah_start <= position.ayah <= request.ayah_end
        and (
            position.word_index is None
            or (
                _is_int(position.word_index)
                and position.word_index >= 0
                and position.word_index == error.word_index
            )
        )
        and (
            position.word_index_in_range is None
            or (
                _is_int(position.word_index_in_range)
                and position.word_index_in_range >= 0
            )
        )
        # Uncertain alignment must never highlight a word.
        and not (
            payload["alignment_uncertain"]
            and position.word_index is not None
        )
    )
    payload["position"] = asdict(position) if valid else None
    return payload


def _valid_count(value: object) -> int | None:
    """A model-reported count, or None when absent/malformed."""
    return value if _is_int(value) and value >= 0 else None


def _result_summary(result, request: AnalysisRequest) -> dict:
    """Contract-v3 additive summary: labelled-confidence tallies and
    recitation coverage, computed deterministically from the result
    itself (never a model-invented score).

    ``certain_errors`` counts errors whose alignment is not marked
    uncertain; ``uncertain_errors`` the rest. ``coverage_ratio`` is
    predicted/reference phoneme count clamped to 1.0 — a heuristic
    completeness signal (a half-recited range scores ~0.5), not an
    accuracy measure — and ``None`` when the model reported no
    phoneme counts, which clients must treat as uncertain.
    """
    errors = result.errors
    uncertain = sum(1 for e in errors if e.alignment_uncertain is True)
    reference_phonemes = _valid_count(result.reference_phoneme_count)
    predicted_phonemes = _valid_count(result.predicted_phoneme_count)
    coverage = (
        min(1.0, predicted_phonemes / reference_phonemes)
        if reference_phonemes and predicted_phonemes is not None
        else None
    )
    return {
        "range_ayah_count": request.ayah_end - request.ayah_start + 1,
        "total_errors": len(errors),
        "certain_errors": len(errors) - uncertain,
        "uncertain_errors": uncertain,
        "high_severity_certain_errors": sum(
            1
            for e in errors
            if e.alignment_uncertain is not True and e.severity == "high"
        ),
        "reference_word_count": _valid_count(result.reference_word_count)
        or None,
        "coverage_ratio": coverage,
    }


def _build_model(settings: Settings) -> ModelPort:
    if settings.model_backend == "fake":
        return FakeModel()
    if settings.model_backend == "muaalem":
        return MuaalemModelPort(
            model_path=settings.model_path,
            dtype=settings.model_dtype,
            torch_threads=settings.model_threads,
            max_audio_seconds=settings.max_audio_seconds,
            device=settings.model_device,
        )
    raise ValueError(
        f"Unknown ISGHAA_MODEL_BACKEND={settings.model_backend!r} "
        "(expected 'fake' or 'muaalem')"
    )


def _orphan_audio_min_age_seconds(settings: Settings) -> float:
    """Age past which an isghaa-* temp file cannot belong to a
    live job on ANY instance sharing the directory: one upload
    spool (body deadline) + the queue-wait ceiling + the
    analysis ceiling, plus margin. A younger file may be a
    queued/running recording of a sibling instance and is never
    touched by the age-bounded sweep."""
    return (
        settings.request_body_timeout_seconds
        + settings.queue_max_wait_seconds
        + settings.analysis_timeout_seconds
        + 300.0
    )


def _sweep_orphan_audio(
    directory: Path, *, min_age_seconds: float,
    now: float | None = None,
) -> int:
    """Delete isghaa-* temp audio files at least
    ``min_age_seconds`` old; return how many were deleted.

    ``min_age_seconds=0`` is the startup sweep of a dedicated
    per-instance directory (every file there belongs to a dead
    process). A positive age is the sweep for a shared directory
    (the system temp default, or periodic retries of a failed
    deletion): only files older than any live job's maximum
    lifetime are removed, so a sibling instance's queued audio
    is never deleted under it. Directories are never removed,
    symlinks are unlinked without following them, and no file
    name is ever logged (a planted name could carry arbitrary
    text into the log)."""
    current = time.time() if now is None else now
    swept = 0
    try:
        candidates = list(directory.glob("isghaa-*"))
    except OSError:
        log.warning("could not scan temp audio directory for orphans")
        return 0
    for orphan in candidates:
        try:
            info = orphan.lstat()
            if stat.S_ISDIR(info.st_mode):
                continue
            if current - info.st_mtime < min_age_seconds:
                continue
            orphan.unlink()
            swept += 1
        except OSError:
            log.warning("could not delete an orphan temp audio file")
    if swept:
        log.info("deleted %d orphan temp audio file(s)", swept)
    return swept


def create_app(
    settings: Settings | None = None,
    model: ModelPort | None = None,
    quota: QuotaPort | None = None,
    job_store: JobStorePort | None = None,
    queue: JobQueuePort | None = None,
    device_revocation: DeviceRevocationRegistry | None = None,
    idempotency_store: IdempotencyPort | None = None,
) -> FastAPI:
    """App factory. ``quota``/``job_store``/``queue``/
    ``idempotency_store`` accept any implementation of the
    app/ports.py interfaces. Whatever is not injected comes from
    the configured store backend (``ISGHAA_STORE_BACKEND``: memory
    by default, or the optional Redis/Postgres adapters —
    docs/scaling-redis-postgres.md). Injecting quota/job_store/
    queue without an idempotency store keeps the historical
    no-touch-the-backend behaviour and uses in-memory idempotency."""
    settings = settings or Settings.from_env()
    if (
        not settings.api_token
        and not settings.device_token_secret
        and not settings.allow_unauthenticated
    ):
        raise ValueError(
            "ISGHAA_DEVICE_TOKEN_SECRET (production) or ISGHAA_API_TOKEN "
            "(legacy/dev) is required (or set "
            "ISGHAA_ALLOW_UNAUTHENTICATED=1 for local development only)"
        )
    model = model or _build_model(settings)
    metrics = MetricsRegistry()
    readiness = ReadinessState(warmup_enabled=settings.model_warmup)
    # Local alert state for the dashboard/checker (app/alerts.py);
    # sends nothing anywhere. Continuous alerting is the
    # Prometheus rules in ops/prometheus-alerts.yml.
    alert_evaluator = AlertEvaluator()
    # Revocation deny-list: injected (tests) or built from the
    # configured file (missing/corrupt file = startup error).
    # NB: `is not None`, not `or` — an empty registry is falsy via
    # __len__ and must not be silently replaced.
    revocation = (
        device_revocation
        if device_revocation is not None
        else DeviceRevocationRegistry(path=settings.revoked_devices_file)
    )
    trusted_proxies = parse_trusted_proxies(settings.trusted_proxy_ips)
    # Build the configured backend only for the pieces not injected,
    # so tests injecting all three never touch Redis/Postgres.
    backend = None
    if quota is None or job_store is None or queue is None:
        backend = build_store_backend(settings)
        quota = quota or backend.quota
        job_store = job_store or backend.job_store
        if idempotency_store is None:
            idempotency_store = backend.idempotency
    if idempotency_store is None:
        idempotency_store = InMemoryIdempotencyStore(
            settings.idempotency_retention_seconds
        )
    idempotency = idempotency_store

    def refund_quota(identity: str, duration_seconds: float,
                     quota_day: str | None = None) -> None:
        # Single refund path so aggregate quota metrics can never
        # drift from actual refunds (timeout/failure/cancel/drop).
        quota.refund(identity, duration_seconds, quota_day)
        metrics.record_quota_refund(duration_seconds)

    def refund_quota_quietly(identity: str, duration_seconds: float,
                             quota_day: str | None = None) -> None:
        # Refund on a path that must still delete the audio and
        # answer the client (queue refusal / submit failure) or
        # reach its terminal state (handle_job failure paths): a
        # durable quota store being down is exactly when those
        # paths run, and letting the refund raise there leaked
        # the temp recording on disk until the next startup sweep
        # and turned an explicit 503/429 into a bare 500. The
        # charge may stand (logged); the audio never does.
        # Exactly one attempt, never a retry: a refund is not
        # idempotent in any adapter, so a store error raised
        # after the refund was applied (ack lost on a dropped
        # connection) must not be retried — the second refund
        # would erase another job's charge for the same day.
        # In handle_job the queue-wait-expiry refund also sat
        # inside the analysis try block, so that error fell into
        # the generic handler, relabelled the job
        # ANALYSIS_FAILED, and refunded again.
        try:
            refund_quota(identity, duration_seconds, quota_day)
        except Exception:
            log.exception("quota refund failed")

    async def handle_job(job: Job) -> None:
        job.status = "running"
        job.started_at = datetime.now(timezone.utc)
        analysis_started = time.monotonic()
        outcome = "failed"
        analysis_deadline: asyncio.Timeout | None = None
        try:
            if (
                time.monotonic() - job.enqueued_monotonic
                >= settings.queue_max_wait_seconds
            ):
                # Belt to the queue reaper's braces (injected
                # queues may not reap): never analyse audio that
                # waited past the ceiling.
                outcome = "timeout"
                job.status = "failed"
                job.error = "QUEUE_WAIT_TIMEOUT"
                log.warning(
                    "job %s expired in queue; audio deleted, quota "
                    "refunded", job.id)
                refund_quota_quietly(
                    job.identity, job.request.duration_seconds,
                    job.quota_day)
                return
            if readiness.warmup_failed:
                # Queued while warmup was still pending, claimed
                # after it failed terminally: fail fast like a new
                # submission (MODEL_NOT_READY there) instead of
                # re-attempting the broken model load once per
                # queued job, pinning workers behind load failures
                # the process already knows are terminal.
                job.status = "failed"
                job.error = "ANALYSIS_FAILED"
                log.warning(
                    "job %s not analysed: model warmup failed; "
                    "audio deleted, quota refunded", job.id)
                refund_quota_quietly(
                    job.identity, job.request.duration_seconds,
                    job.quota_day)
                return
            job_store.update(job)
            async with asyncio.timeout(
                settings.analysis_timeout_seconds
            ) as analysis_deadline:
                raw_result = await model.analyze(
                    job.audio_path, job.request)
            # Boundary check before anything is stored or charged
            # as success: a structurally invalid result fails the
            # job (refunded, below) instead of succeeding and then
            # 500ing on every poll; fake labelling is enforced here
            # rather than trusted from the adapter.
            job.result = validate_analysis_result(
                raw_result, job.request, model_is_fake=model.is_fake)
            job.status = "succeeded"
            outcome = "succeeded"
        except TimeoutError:
            if analysis_deadline is None or not analysis_deadline.expired():
                # The model raised TimeoutError itself (e.g. an
                # inner ffmpeg/library deadline) well before our
                # ceiling: that is a model failure, not our timeout
                # — labelling it ANALYSIS_TIMEOUT would send the
                # user/operator chasing the wrong limit.
                job.status = "failed"
                job.error = "ANALYSIS_FAILED"
                log.exception(
                    "model raised TimeoutError spontaneously for job %s",
                    job.id)
                refund_quota_quietly(
                    job.identity, job.request.duration_seconds,
                    job.quota_day)
            else:
                outcome = "timeout"
                # Hung/slow model: fail terminally, refund, and free
                # the worker instead of pinning it forever.
                job.status = "failed"
                job.error = "ANALYSIS_TIMEOUT"
                log.warning("analysis timed out for job %s after %.3fs",
                            job.id, settings.analysis_timeout_seconds)
                refund_quota_quietly(
                    job.identity, job.request.duration_seconds,
                    job.quota_day)
        except asyncio.CancelledError:
            task = asyncio.current_task()
            if task is None or task.cancelling() == 0:
                # The model raised CancelledError itself without the
                # worker being cancelled (chaos/buggy adapter):
                # treating it as shutdown would silently kill this
                # worker and shrink concurrency. Fail the job only.
                job.status = "failed"
                job.error = "ANALYSIS_FAILED"
                log.exception(
                    "model raised CancelledError spontaneously for job %s",
                    job.id)
                refund_quota_quietly(
                    job.identity, job.request.duration_seconds,
                    job.quota_day)
            else:
                # Shutdown mid-analysis: terminal state + quota
                # refund, then propagate so the worker actually stops.
                outcome = "cancelled"
                job.status = "failed"
                job.error = "ANALYSIS_CANCELLED"
                refund_quota_quietly(
                    job.identity, job.request.duration_seconds,
                    job.quota_day)
                raise
        except Exception:  # model failure must not kill the worker
            job.status = "failed"
            # Never echo exception text (paths, ffmpeg stderr) to clients.
            job.error = "ANALYSIS_FAILED"
            log.exception("analysis failed for job %s", job.id)
            refund_quota_quietly(
                job.identity, job.request.duration_seconds,
                job.quota_day)
        finally:
            metrics.record_job(
                outcome, time.monotonic() - analysis_started
            )
            if outcome != "succeeded":
                metrics.record_error(
                    "queue_wait_timeout"
                    if job.error == "QUEUE_WAIT_TIMEOUT"
                    else f"analysis_{outcome}"
                )
            # Audio is deleted ALWAYS: success, model error, anything.
            job.audio_deleted = delete_audio_file(job.audio_path)
            job.finished_at = datetime.now(timezone.utc)
            try:
                job_store.update(job)
            except Exception:
                log.exception("job store update failed for job %s", job.id)

    def refund_dropped(dropped: Job) -> None:
        # Queue-expired and crash-recovered jobs: their quota
        # reservation is refunded to its original day, exactly like
        # stop()-dropped jobs in the lifespan below.
        if dropped.error == "QUEUE_WAIT_TIMEOUT":
            metrics.record_error("queue_wait_timeout")
        refund_quota(dropped.identity,
                     dropped.request.duration_seconds,
                     dropped.quota_day)

    if queue is None:
        assert backend is not None
        queue = backend.make_queue(handle_job, on_dropped=refund_dropped,
                                   store=job_store)

    _prune_last_run: list[float | None] = [None]

    def prune_finished_quietly() -> None:
        # Retention cleanup is best-effort: a durable-store hiccup
        # must not fail an otherwise valid request (the next call
        # retries the prune). Throttled to once per 10s process-wide:
        # this runs on every submission and every job poll, and on
        # the Postgres backend each prune is two DELETE scans under
        # the single shared-connection lock — unthrottled, ordinary
        # polling (let alone a polling flood) serialised the whole
        # API behind retention housekeeping. Retention windows are
        # an hour / a day; evicting up to 10s late changes nothing.
        now = time.monotonic()
        if _prune_last_run[0] is not None and now - _prune_last_run[0] < 10.0:
            return
        _prune_last_run[0] = now
        try:
            queue.prune_finished(settings.job_retention_seconds)
        except Exception:
            log.exception("job retention prune failed")
        try:
            idempotency.prune_expired()
        except Exception:
            log.exception("idempotency retention prune failed")

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        if settings.tmp_dir is not None:
            settings.tmp_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
            # Orphan sweep: any isghaa-* file present before start
            # belongs to a dead process (crash/kill) and is a
            # recording that must not linger — even with a durable
            # store backend, queued audio is instance-local and a
            # restarted instance cannot resume it (its jobs are
            # recovered as failed + refunded). tmp_dir must
            # therefore be dedicated to this instance, never shared
            # between live instances.
            _sweep_orphan_audio(settings.tmp_dir, min_age_seconds=0)
        else:
            # No dedicated tmp_dir: audio lands in the shared
            # system temp, where an unconditional sweep could
            # delete a sibling instance's queued recording. The
            # age-bounded sweep still removes crash orphans once
            # they are older than any live job can be, instead of
            # leaving a recording on disk until OS temp cleanup.
            _sweep_orphan_audio(
                Path(tempfile.gettempdir()),
                min_age_seconds=_orphan_audio_min_age_seconds(settings),
            )
        await queue.start()

        async def _warmup() -> None:
            # Background: /health (liveness) must answer while the
            # weights load; /ready turns green only after a dummy
            # inference succeeds. A failure is terminal for this
            # process (restart to retry) and makes /v1/analyze fail
            # fast instead of spending quota on unrunnable jobs.
            warmup_deadline: asyncio.Timeout | None = None
            try:
                warmup = getattr(model, "warmup", None)
                if warmup is not None:
                    # Explicit ceiling: a hung weight load must
                    # fail readiness, not leave it pending forever
                    # while analyze queues audio onto a model that
                    # never becomes ready. Cancelling cannot kill
                    # a load thread already running (to_thread);
                    # it frees readiness to report the failure.
                    async with asyncio.timeout(
                        settings.model_warmup_timeout_seconds
                    ) as warmup_deadline:
                        await warmup()
            except TimeoutError:
                readiness.mark_failed()
                metrics.record_warmup("failed")
                metrics.record_error("warmup_failed")
                if warmup_deadline is not None and warmup_deadline.expired():
                    log.error(
                        "model warmup timed out after %.3fs; replica "
                        "is not ready (restart to retry)",
                        settings.model_warmup_timeout_seconds,
                    )
                else:
                    # Inner/library TimeoutError before our ceiling:
                    # still a warmup failure, but say so honestly
                    # instead of blaming the configured timeout.
                    log.exception(
                        "model warmup raised TimeoutError "
                        "spontaneously; replica is not ready "
                        "(restart to retry)"
                    )
            except asyncio.CancelledError:
                task = asyncio.current_task()
                if task is not None and task.cancelling() > 0:
                    raise  # shutdown during warmup; state stays pending
                # The model raised CancelledError itself without the
                # warmup task being cancelled (buggy adapter, same
                # chaos case handle_job guards): propagating would
                # leave readiness "pending" forever — /ready 503
                # with no failure recorded and /v1/analyze still
                # accepting jobs onto a model that never warmed.
                # Record it as the warmup failure it is.
                readiness.mark_failed()
                metrics.record_warmup("failed")
                metrics.record_error("warmup_failed")
                log.exception(
                    "model warmup raised CancelledError spontaneously; "
                    "replica is not ready (restart to retry)"
                )
            except Exception:
                readiness.mark_failed()
                metrics.record_warmup("failed")
                metrics.record_error("warmup_failed")
                log.exception(
                    "model warmup failed; replica is not ready "
                    "(check model path/device/dtype, then restart)"
                )
            else:
                readiness.mark_ready()
                metrics.record_warmup("succeeded")
                log.info("model warmup succeeded; replica is ready")

        warmup_task = (
            asyncio.create_task(_warmup(), name="isghaa-model-warmup")
            if settings.model_warmup
            else None
        )

        async def _retention_prune_loop() -> None:
            # Retention must not depend on user traffic: pruning
            # only on submit/poll meant finished results (user
            # data) and idempotency records outlived their
            # retention window indefinitely on an idle service.
            # Prune once at startup (durable stores may hold
            # already-expired records from before a restart), then
            # every minute; prune_finished_quietly throttles and
            # swallows store errors, so this loop cannot die on a
            # store hiccup.
            sweeps = 0
            while True:
                await asyncio.sleep(60.0)
                prune_finished_quietly()
                sweeps += 1
                if sweeps % 10 == 0:
                    # Age-bounded orphan retry every ~10 minutes:
                    # a deletion that failed at job end
                    # (audio_deleted=False), or a crash orphan in
                    # the shared system temp that was too young
                    # at startup, is removed once it is older
                    # than any live job — never before, so a
                    # sibling instance's audio is safe.
                    _sweep_orphan_audio(
                        settings.tmp_dir
                        or Path(tempfile.gettempdir()),
                        min_age_seconds=(
                            _orphan_audio_min_age_seconds(settings)),
                    )

        prune_finished_quietly()
        prune_task = asyncio.create_task(
            _retention_prune_loop(), name="isghaa-retention-prune"
        )
        try:
            yield
        finally:
            prune_task.cancel()
            try:
                await prune_task
            except asyncio.CancelledError:
                pass
            if warmup_task is not None and not warmup_task.done():
                warmup_task.cancel()
                try:
                    await warmup_task
                except asyncio.CancelledError:
                    pass
            # Queued jobs that never ran: audio already deleted by
            # stop(); refund their quota reservations here. One
            # refund failing (durable store down at shutdown) must
            # not skip the remaining refunds.
            try:
                for dropped in await queue.stop():
                    try:
                        refund_quota(dropped.identity,
                                     dropped.request.duration_seconds,
                                     dropped.quota_day)
                    except Exception:
                        log.exception(
                            "quota refund failed for dropped job %s",
                            dropped.id)
            finally:
                if backend is not None:
                    backend.close()

    def client_ip(
        request: Request, *, for_authorization: bool = False
    ) -> str | None:
        """Per-IP rate-limit key: direct peer, unless that peer is a
        configured trusted proxy, in which case the unspoofable
        (rightmost-untrusted) X-Forwarded-For entry — client_ip.py.
        ``for_authorization`` (the metrics loopback gate) fails
        closed with None instead of falling back to a trusted
        proxy peer, which is loopback for a same-host proxy and
        would otherwise admit remote clients sending a malformed
        or oversized forwarding header."""
        peer = request.client.host if request.client else None
        # Combine ALL X-Forwarded-For header lines in wire order
        # (RFC 9110 list-header semantics). headers.get() returns
        # only the FIRST line: if a proxy appends the real client
        # as a second header line instead of extending the client's
        # line, reading only the first would hand the limit key to
        # the client's spoofed value and rotating it would bypass
        # the per-IP limit entirely. Joined, the chain walk in
        # client_ip.py sees the spoof left of the real client.
        forwarded = ", ".join(
            value.decode("latin-1")
            for name, value in request.scope.get("headers", [])
            if name.lower() == b"x-forwarded-for"
        ) or None
        if for_authorization:
            return resolve_client_ip_for_authorization(
                peer, forwarded, trusted_proxies)
        return resolve_client_ip(peer, forwarded, trusted_proxies)

    def _legacy_identity(x_client_id: str | None) -> str:
        raw = (x_client_id or "").strip() or "anonymous"
        if not _CLIENT_ID_RE.match(raw):
            raise _AuthFailure(
                422, "INVALID_CLIENT_ID",
                "معرّف العميل غير صالح.", "Invalid X-Client-Id.")
        # Separate namespace: a legacy client id equal to some device
        # id still cannot touch that device's quota or jobs.
        return f"legacy:{raw}"

    def resolve_identity(
        authorization: str | None, x_client_id: str | None
    ) -> str:
        """Resolve the quota/job-owner identity from credentials.

        Device token: identity comes only from the verified signature
        (X-Client-Id is ignored). Legacy shared token: identity from
        X-Client-Id (dev/compat only). No credential: only the
        explicit unauthenticated local-dev mode, and only when no
        real credential is configured — configuring a device secret
        or shared token closes the open path even if the dev flag
        was left set.
        """
        token: str | None = None
        if authorization:
            scheme, _, rest = authorization.partition(" ")
            if scheme.lower() != "bearer" or not rest.strip():
                raise _AuthFailure(
                    401, "UNAUTHORIZED",
                    "توكن غير صالح أو مفقود.",
                    "Missing or invalid bearer token.")
            token = rest.strip()
        if (
            token is not None
            and settings.api_token
            and secrets.compare_digest(
                token.encode(), settings.api_token.encode()
            )
        ):
            return _legacy_identity(x_client_id)
        if token is not None and token.startswith(TOKEN_PREFIX):
            if not settings.device_token_secret:
                raise _AuthFailure(
                    401, "DEVICE_TOKEN_INVALID",
                    "توكن الجهاز غير صالح.",
                    "Invalid device token.")
            try:
                device_id = verify_device_token(
                    settings.device_token_secret, token
                )
            except DeviceTokenError as exc:
                if exc.code == "DEVICE_TOKEN_EXPIRED":
                    raise _AuthFailure(
                        401, exc.code,
                        "انتهت صلاحية توكن الجهاز؛ سجّل الجهاز من جديد.",
                        "Device token expired; register the device again.",
                    ) from None
                raise _AuthFailure(
                    401, exc.code,
                    "توكن الجهاز غير صالح.",
                    "Invalid device token.") from None
            # Individual revocation, checked only after signature +
            # expiry pass: a forged token naming a revoked id got
            # DEVICE_TOKEN_INVALID above, never this code.
            if revocation.is_revoked(device_id):
                raise _AuthFailure(
                    401, "DEVICE_TOKEN_REVOKED",
                    "أُلغي توكن هذا الجهاز؛ سجّل الجهاز من جديد.",
                    "This device token has been revoked; "
                    "register the device again.")
            return device_identity(device_id)
        if token is not None:
            raise _AuthFailure(
                401, "UNAUTHORIZED",
                "توكن غير صالح أو مفقود.",
                "Missing or invalid bearer token.")
        if (
            settings.allow_unauthenticated
            and not settings.api_token
            and not settings.device_token_secret
        ):
            return _legacy_identity(x_client_id)
        raise _AuthFailure(
            401, "UNAUTHORIZED",
            "يلزم توكن جهاز صالح؛ سجّل الجهاز أولًا.",
            "A valid device token is required; register the device first.")

    def identity_or_raise(
        request: Request,
        authorization: str | None,
        x_client_id: str | None,
    ) -> str:
        identity = getattr(request.state, "identity", None)
        if identity is not None:
            return identity
        try:
            return resolve_identity(authorization, x_client_id)
        except _AuthFailure as failure:
            raise _error(
                failure.status, failure.code,
                failure.message_ar, failure.message_en,
                # RFC 9110: a 401 must carry a challenge (the
                # guard path sends the same header).
                headers={"WWW-Authenticate": "Bearer"}
                if failure.status == 401 else None,
            ) from None


    app = FastAPI(
        title="Isghaa Recitation Analysis API",
        version=VERSION,
        lifespan=lifespan,
        docs_url="/docs" if settings.enable_docs else None,
        redoc_url=None,
        openapi_url="/openapi.json" if settings.enable_docs else None,
    )
    if settings.cors_origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=list(settings.cors_origins),
            allow_methods=["GET", "POST"],
            allow_headers=[
                "Authorization", "Content-Type", "X-Client-Id",
                "Idempotency-Key",
            ],
            # Without this a cross-origin web client cannot read
            # the retry/replay signals the API contract relies on.
            expose_headers=["Retry-After", "Idempotent-Replay"],
            allow_credentials=False,
        )
    limiter = _RateLimiter(settings.rate_limit_per_minute)
    # Aggregate per-IP submission cap (3x the per-identity limit):
    # the per-(IP, identity) limiter alone is bypassed by rotating
    # freshly registered identities, each with its own bucket.
    # 3x leaves room for a few legitimate users behind one NAT
    # (a reciter submits roughly 5 segments/minute) while bounding
    # what one address can push into the queue.
    ip_limiter = _RateLimiter(settings.rate_limit_per_minute * 3)
    # Job polling caps (see _GuardMiddleware): fixed generous
    # values, not tied to the submission limit — polling is cheap
    # per request but was unbounded against the shared store lock.
    poll_limiter = _RateLimiter(300)
    poll_ip_limiter = _RateLimiter(900)
    register_limiter = _RateLimiter(
        settings.device_register_rate_limit_per_minute
    )
    # Auth-failure budgets (module-top constants): device/shared
    # surface in the guard, metrics surface in require_metrics_access.
    auth_fail_limiter = _RateLimiter(_AUTH_FAILURE_LIMIT_PER_MINUTE)
    metrics_auth_fail_limiter = _RateLimiter(
        _METRICS_AUTH_FAILURE_LIMIT_PER_MINUTE)

    # Pure-ASGI guard (auth + rate limit + streamed-body cap
    # before multipart parsing; see _GuardMiddleware).
    app.add_middleware(
        _GuardMiddleware,
        settings=settings,
        metrics=metrics,
        limiter=limiter,
        ip_limiter=ip_limiter,
        poll_limiter=poll_limiter,
        poll_ip_limiter=poll_ip_limiter,
        auth_fail_limiter=auth_fail_limiter,
        resolve_identity=resolve_identity,
        client_ip=client_ip,
    )
    # Added last => outermost: counts every response, including
    # guard rejections (413/auth) that never reach a handler.
    # Route groups are fixed strings; the raw path (which can carry
    # a job id) is never recorded.
    @app.middleware("http")
    async def _count_http(request: Request, call_next):
        path = request.url.path
        if path in ("/health", "/ready", "/metrics"):
            route = path[1:]
        elif path.startswith("/admin/monitor"):
            route = "monitor"
        elif path == "/v1/devices/register":
            route = "register"
        elif path == "/v1/analyze":
            route = "analyze"
        elif path.startswith("/v1/jobs/"):
            route = "job"
        else:
            route = "other"
        try:
            response = await call_next(request)
        except asyncio.CancelledError:
            # Shutdown/disconnect, not a server error: never
            # convert cancellation into a 500 response.
            raise
        except Exception:
            # Unhandled failure: the contract (§2/§7) promises the
            # uniform envelope + security headers on EVERY
            # response, but Starlette's ServerErrorMiddleware sits
            # outside the guard and would answer bare plain-text
            # "Internal Server Error" with neither. Convert here,
            # outermost user middleware, instead of re-raising.
            # The exception is logged through the sanitising
            # filter (type + frames, never the raw message).
            log.exception("unhandled error in request handler")
            metrics.record_http(route, request.method, 500)
            metrics.record_error("server")
            return JSONResponse(
                status_code=500,
                headers={
                    "X-Content-Type-Options": "nosniff",
                    "Cache-Control": "no-store",
                    "Referrer-Policy": "no-referrer",
                },
                content={"detail": {
                    "code": "INTERNAL_ERROR",
                    "message_ar": "حدث خطأ داخلي؛ حاول بعد قليل.",
                    "message_en": "Internal error; retry shortly.",
                }},
            )
        metrics.record_http(route, request.method, response.status_code)
        return response

    # Error-type counting for raised HTTP errors, keyed by the
    # fixed error code -> type map (never client input). Domain
    # errors already carry the uniform envelope
    # {detail:{code,message_ar,message_en}}; framework errors
    # (unknown route, wrong method, field validation) are wrapped
    # into the same envelope here so clients have exactly one
    # error shape to parse (docs/api-contract.md).
    _ERROR_TYPE_BY_CODE = {
        "UNAUTHORIZED": "auth",
        "DEVICE_TOKEN_INVALID": "auth",
        "DEVICE_TOKEN_EXPIRED": "auth",
        "DEVICE_TOKEN_REVOKED": "auth",
        "INVALID_CLIENT_ID": "auth",
        "RATE_LIMITED": "rate_limited",
        "RIWAYA_NOT_SUPPORTED_FOR_AI": "riwaya_not_supported",
        "INVALID_SURAH": "validation",
        "INVALID_AYAH_RANGE": "validation",
        "AYAH_OUT_OF_RANGE": "validation",
        "UNSUPPORTED_AUDIO_FORMAT": "audio",
        "EMPTY_AUDIO": "audio",
        "AUDIO_TOO_LARGE": "audio",
        "AUDIO_TOO_LONG": "audio",
        "DURATION_REQUIRED": "audio",
        "JOB_NOT_FOUND": "not_found",
        "DEVICE_REGISTRATION_DISABLED": "disabled",
        "QUEUE_FULL": "queue_full",
        "IDENTITY_QUEUE_LIMIT": "identity_queue_limit",
        "MODEL_NOT_READY": "model_not_ready",
        "SERVICE_UNAVAILABLE": "store_unavailable",
        "INVALID_IDEMPOTENCY_KEY": "validation",
        "IDEMPOTENCY_KEY_CONFLICT": "idempotency_conflict",
        "IDEMPOTENCY_IN_PROGRESS": "idempotency_in_progress",
        "VALIDATION_ERROR": "validation",
        "NOT_FOUND": "not_found",
        "METHOD_NOT_ALLOWED": "method_not_allowed",
        "REQUEST_TOO_LARGE": "audio",
        "REQUEST_TIMEOUT": "request_timeout",
        "UNSUPPORTED_MEDIA_TYPE": "validation",
        "BAD_REQUEST": "validation",
    }

    # Framework-raised HTTP errors (routing/method) carry a plain
    # string detail; map them onto stable codes + bilingual
    # messages. Any status not listed gets a generic code, never
    # the framework's English-only text.
    _FRAMEWORK_ERRORS = {
        400: ("BAD_REQUEST", "طلب غير صالح.", "Bad request."),
        403: ("FORBIDDEN", "غير مسموح بهذا الطلب.",
              "This request is not allowed."),
        404: ("NOT_FOUND", "المسار غير موجود.", "Route not found."),
        405: ("METHOD_NOT_ALLOWED", "طريقة الطلب غير مدعومة لهذا المسار.",
              "Method not allowed for this route."),
        413: ("REQUEST_TOO_LARGE", "حجم الطلب يتجاوز الحد المسموح.",
              "Request body exceeds the size limit."),
    }

    async def _count_http_error(request: Request, exc):
        code = exc.detail.get("code") if isinstance(exc.detail, dict) else None
        if code in ("METRICS_UNAUTHORIZED", "METRICS_DISABLED") or (
            code == "RATE_LIMITED"
            and (request.url.path == "/metrics"
                 or request.url.path.startswith("/admin/"))
        ):
            # The metrics surface refusing a scrape (including its
            # auth-failure rate limit) is not a service error;
            # counting it would let unauthenticated scraping
            # inflate the very counters it cannot read.
            return await http_exception_handler(request, exc)
        error_type = _ERROR_TYPE_BY_CODE.get(code)
        if error_type is None:
            error_type = {
                401: "auth", 403: "auth", 404: "not_found",
                405: "method_not_allowed", 413: "audio",
                422: "validation", 429: "rate_limited",
            }.get(exc.status_code,
                  "server" if exc.status_code >= 500 else "validation")
        metrics.record_error(error_type)
        if isinstance(exc.detail, dict):
            return await http_exception_handler(request, exc)
        # Wrap framework errors in the uniform envelope, preserving
        # status and headers (e.g. Allow on 405).
        if exc.status_code >= 500:
            code, message_ar, message_en = (
                "INTERNAL_ERROR", "حدث خطأ داخلي؛ حاول بعد قليل.",
                "Internal error; retry shortly.")
        else:
            code, message_ar, message_en = _FRAMEWORK_ERRORS.get(
                exc.status_code,
                ("HTTP_ERROR", "تعذّر تنفيذ الطلب.",
                 "The request could not be completed."))
        return JSONResponse(
            status_code=exc.status_code,
            headers=getattr(exc, "headers", None) or {},
            content={"detail": {"code": code, "message_ar": message_ar,
                                "message_en": message_en}},
        )

    async def _count_validation_error(request: Request, exc):
        metrics.record_error("validation")
        # Same uniform envelope as every other error, plus a
        # machine-readable fields list. The submitted `input`
        # values are deliberately NOT echoed back (they can carry
        # filenames/oversized junk); loc/type/msg is enough for a
        # client to point at the offending field.
        fields = [
            {
                "loc": [str(part) for part in error.get("loc", ())],
                "type": str(error.get("type", "")),
                "msg": str(error.get("msg", "")),
            }
            for error in exc.errors()
        ]
        return JSONResponse(
            status_code=422,
            content={"detail": {
                "code": "VALIDATION_ERROR",
                "message_ar": "بعض حقول الطلب ناقصة أو غير صالحة.",
                "message_en": "Some request fields are missing or invalid.",
                "fields": fields,
            }},
        )

    app.add_exception_handler(StarletteHTTPException, _count_http_error)
    app.add_exception_handler(
        RequestValidationError, _count_validation_error)

    app.state.settings = settings
    app.state.model = model
    app.state.quota = quota
    app.state.queue = queue
    app.state.job_store = job_store
    app.state.idempotency_store = idempotency
    app.state.store_backend = settings.store_backend
    app.state.metrics = metrics
    app.state.readiness = readiness
    app.state.alert_evaluator = alert_evaluator
    app.state.device_revocation = revocation

    _queue_snapshot_last_log: list[float | None] = [None]
    _queue_snapshot_cache: dict = {
        "cached_at": None, "value": None, "task": None}

    def _read_queue_snapshot() -> tuple[int | None, int | None, bool]:
        # With a durable backend, depth reads the shared store; if
        # it is unreachable health/readiness/metrics must still
        # answer (and say so) instead of 500ing. The backend name
        # is safe to expose; its URL/DSN never is. Runs in a
        # worker thread (see _queue_snapshot): the adapters are
        # thread-safe for this read (Redis client, Postgres under
        # its shared lock, in-memory counters).
        try:
            return queue.depth, queue.running, True
        except Exception:
            # Throttled: health/ready/metrics are scraped every few
            # seconds, so a down store must not turn into a
            # traceback-per-scrape log flood.
            now = time.monotonic()
            last = _queue_snapshot_last_log[0]
            if last is None or now - last >= 60.0:
                _queue_snapshot_last_log[0] = now
                log.exception("queue depth read failed")
            return None, None, False

    async def _queue_snapshot() -> tuple[int | None, int | None, bool]:
        # Cached + single-flight + off the event loop. The sync
        # store read used to run inline in these async handlers:
        # a hung store (10s socket/statement timeouts) froze the
        # whole loop — /health included — on every scrape, and
        # unauthenticated /health+/ready polling could pin the
        # Postgres shared-connection lock. Now concurrent
        # scrapes share one refresh in a thread and repeats
        # inside the TTL are served from cache; the loop (and
        # liveness) stays responsive while the store hangs, and
        # the first scrape after the timeout reports store_ok
        # false instead of timing out itself.
        cached_at = _queue_snapshot_cache["cached_at"]
        if (_queue_snapshot_cache["value"] is not None
                and cached_at is not None
                and time.monotonic() - cached_at
                < _QUEUE_SNAPSHOT_TTL_SECONDS):
            return _queue_snapshot_cache["value"]
        task = _queue_snapshot_cache["task"]
        if task is None or task.done():
            task = asyncio.create_task(
                asyncio.to_thread(_read_queue_snapshot))
            _queue_snapshot_cache["task"] = task
        # Shield: one scraper disconnecting must not cancel the
        # refresh every other scraper is waiting on.
        value = await asyncio.shield(task)
        _queue_snapshot_cache["value"] = value
        _queue_snapshot_cache["cached_at"] = time.monotonic()
        return value

    @app.get("/health")
    async def health() -> dict:
        # Liveness only: green even while the model warms up or
        # after a failed warmup, so an orchestrator does not
        # restart-loop a process whose real problem is weights /
        # device / dtype. Use /ready to gate traffic.
        queue_depth, running_jobs, store_ok = await _queue_snapshot()
        return {
            "status": "ok",
            "version": VERSION,
            "model_backend": settings.model_backend,
            "model_name": model.name,
            "is_fake_model": model.is_fake,
            "store_backend": settings.store_backend,
            "store_ok": store_ok,
            "max_concurrency": settings.max_concurrency,
            "queue_depth": queue_depth,
            "running_jobs": running_jobs,
            "daily_quota_minutes": settings.daily_quota_minutes,
            "device_auth_enabled": bool(settings.device_token_secret),
            "shared_token_enabled": bool(settings.api_token),
            # POST /v1/analyze honours Idempotency-Key (replay with
            # no second quota charge); clients may safely resume an
            # ambiguous upload with the same key/recording.
            "idempotency_supported": True,
            "model_ready": readiness.model_ready,
            "warmup_state": readiness.state,
        }

    @app.get("/ready")
    async def ready() -> JSONResponse:
        """Readiness for load balancers / orchestrators: 200 only
        after model warmup succeeded (or was explicitly disabled)
        and the store answers; 503 while warming or after a failed
        warmup. Carries the resolved compute device/dtype so an
        operator can verify a replica landed on the intended card
        class — never the model path, GPU name, or any secret."""
        queue_depth, running_jobs, store_ok = await _queue_snapshot()
        snapshot = readiness.snapshot()
        is_ready = snapshot["model_ready"] and store_ok
        return JSONResponse(
            status_code=200 if is_ready else 503,
            content={
                "status": "ready" if is_ready else "not_ready",
                "version": VERSION,
                "model_backend": settings.model_backend,
                "model_name": model.name,
                "is_fake_model": model.is_fake,
                "compute": getattr(model, "compute_info", None),
                "store_backend": settings.store_backend,
                "store_ok": store_ok,
                "queue_depth": queue_depth,
                "running_jobs": running_jobs,
                **snapshot,
            },
        )

    def require_metrics_access(request: Request) -> None:
        """Gate for /metrics + /admin/monitor[.json]: disabled ->
        404; token configured -> token required (Bearer /
        X-Metrics-Token / Basic password); no token -> loopback
        peer only (resolved client IP behind a trusted proxy)."""
        if not settings.metrics_enabled:
            raise _error(
                404, "METRICS_DISABLED",
                "المقاييس غير مفعّلة على هذا الخادم.",
                "Metrics are not enabled on this server.",
            )
        # Credential-guessing ceiling for the operator surface
        # (module-top constants), keyed by the authorization-
        # resolved origin: a malformed forwarding chain behind a
        # trusted proxy lands in the shared unknown-origin bucket,
        # never in a legitimate scraper's. Checked before the
        # token, recorded only on denial.
        origin = client_ip(request, for_authorization=True)
        fail_key = (
            _rate_limit_bucket(origin or "unknown-origin"),
            "metrics-auth-fail",
        )
        retry = metrics_auth_fail_limiter.check(fail_key)
        if retry is not None:
            raise HTTPException(
                status_code=429,
                detail={
                    "code": "RATE_LIMITED",
                    "message_ar": "محاولات مصادقة فاشلة كثيرة في وقت قصير؛ انتظر قليلًا ثم حاول.",
                    "message_en": "Too many failed authentication attempts; retry shortly.",
                },
                headers={"Retry-After": str(int(retry))},
            )
        if metrics_access_allowed(
            configured_token=settings.metrics_token,
            authorization=request.headers.get("authorization"),
            x_metrics_token=request.headers.get("x-metrics-token"),
            peer=origin,
        ):
            return
        metrics_auth_fail_limiter.record(fail_key)
        challenge = (
            'Basic realm="isghaa-monitor", charset="UTF-8"'
            if request.url.path.startswith("/admin/")
            else "Bearer"
        )
        raise HTTPException(
            status_code=401,
            detail={
                "code": "METRICS_UNAUTHORIZED",
                "message_ar": "المقاييس متاحة محليًا أو بمفتاح المقاييس فقط.",
                "message_en": "Metrics require the metrics token "
                              "(or a loopback connection).",
            },
            headers={"WWW-Authenticate": challenge},
        )

    @app.get("/metrics")
    async def metrics_endpoint(request: Request) -> PlainTextResponse:
        """Prometheus-text aggregate metrics: HTTP/request/job/
        warmup counters by fixed outcome, errors by fixed type,
        aggregate quota reservations/refunds, analysis-duration
        histogram, queue/running gauges, model readiness. No
        identities, job ids, paths, or configuration values."""
        require_metrics_access(request)
        queue_depth, running_jobs, store_ok = await _queue_snapshot()
        return PlainTextResponse(
            metrics.render_prometheus(
                queue_depth=queue_depth,
                running_jobs=running_jobs,
                model_ready=readiness.model_ready,
                queue_capacity=settings.queue_max_size,
                max_concurrency=settings.max_concurrency,
                store_ok=store_ok,
                is_fake_model=model.is_fake,
                warmup_disabled=readiness.state == "disabled",
            ),
            media_type="text/plain; version=0.0.4; charset=utf-8",
        )

    @app.get("/admin/monitor.json")
    async def monitor_json(request: Request) -> dict:
        """Aggregate JSON behind the local dashboard. Same access
        gate and same privacy contract as /metrics."""
        require_metrics_access(request)
        queue_depth, running_jobs, store_ok = await _queue_snapshot()
        snapshot = metrics.snapshot()
        readiness_snapshot = readiness.snapshot()
        return build_monitor_payload(
            snapshot=snapshot,
            readiness=readiness_snapshot,
            queue_depth=queue_depth,
            running_jobs=running_jobs,
            store_ok=store_ok,
            store_backend=settings.store_backend,
            model_backend=settings.model_backend,
            is_fake_model=model.is_fake,
            max_concurrency=settings.max_concurrency,
            queue_max_size=settings.queue_max_size,
            daily_quota_minutes=settings.daily_quota_minutes,
            alerts=alert_evaluator.evaluate(
                snapshot=snapshot,
                readiness=readiness_snapshot,
                queue_depth=queue_depth,
                running_jobs=running_jobs,
                store_ok=store_ok,
                is_fake_model=model.is_fake,
                max_concurrency=settings.max_concurrency,
                queue_max_size=settings.queue_max_size,
            ),
        )

    @app.get("/admin/monitor")
    async def monitor_page(request: Request) -> HTMLResponse:
        """Local monitoring dashboard: one self-contained HTML page
        (no external assets) polling /admin/monitor.json."""
        require_metrics_access(request)
        return HTMLResponse(
            MONITOR_HTML,
            headers={
                "Content-Security-Policy": MONITOR_CSP,
                "X-Frame-Options": "DENY",
            },
        )

    @app.post("/v1/devices/register", status_code=201)
    async def register_device(request: Request) -> JSONResponse:
        """Mint an anonymous device identity (no account, no personal
        data). The device id is always server-generated; any
        client-supplied id/body is ignored, so an existing identity
        can never be claimed. Store the token in the platform
        keystore; losing it means registering a fresh identity."""
        if not settings.device_token_secret:
            raise _error(
                503,
                "DEVICE_REGISTRATION_DISABLED",
                "تسجيل الأجهزة غير مفعّل على هذا الخادم.",
                "Device registration is not enabled on this server.",
            )
        retry = register_limiter.allow(
            (_rate_limit_bucket(client_ip(request)), "register"))
        if retry is not None:
            metrics.record_error("rate_limited")
            return JSONResponse(
                status_code=429,
                headers={"Retry-After": str(int(retry))},
                content={"detail": {
                    "code": "RATE_LIMITED",
                    "message_ar": "تسجيلات كثيرة في وقت قصير؛ انتظر قليلًا ثم حاول.",
                    "message_en": "Too many registrations; retry shortly."}})
        issued = issue_device_token(
            settings.device_token_secret, settings.device_token_ttl_seconds
        )
        return JSONResponse(
            status_code=201,
            content={
                "device_id": issued.device_id,
                "device_token": issued.token,
                "token_type": "device",
                "issued_at": datetime.fromtimestamp(
                    issued.issued_at, timezone.utc).isoformat(),
                "expires_at": datetime.fromtimestamp(
                    issued.expires_at, timezone.utc).isoformat(),
                "expires_in_seconds": settings.device_token_ttl_seconds,
                "daily_quota_minutes": settings.daily_quota_minutes,
            },
        )

    @app.post("/v1/analyze", status_code=202)
    async def analyze(
        request: Request,
        file: UploadFile = File(...),
        surah: int = Form(...),
        ayah_start: int = Form(...),
        ayah_end: int = Form(...),
        riwaya: str = Form("hafs"),
        duration_seconds: float | None = Form(None),
        authorization: str | None = Header(None),
        x_client_id: str | None = Header(None),
        idempotency_key: str | None = Header(None),
    ) -> JSONResponse:
        identity = identity_or_raise(request, authorization, x_client_id)
        # Optional Idempotency-Key (app/idempotency.py). Absent/empty
        # = legacy behaviour, always a new job. A malformed key is
        # rejected before any audio/quota handling so it can never
        # silently degrade into a non-idempotent submission.
        idempotency_key = (idempotency_key or "").strip() or None
        if idempotency_key is not None and not IDEMPOTENCY_KEY_RE.match(
            idempotency_key
        ):
            raise _error(
                422, "INVALID_IDEMPOTENCY_KEY",
                "مفتاح عدم التكرار غير صالح.",
                "Invalid Idempotency-Key.",
            )
        if readiness.warmup_failed:
            # Model cannot run on this replica: fail fast before
            # quota/audio handling. (Rate limiting already ran in
            # the guard middleware, before multipart parsing.)
            # While warmup is still pending, jobs queue normally
            # and wait on load.
            metrics.record_request("model_not_ready")
            metrics.record_error("model_not_ready")
            return JSONResponse(
                status_code=503,
                headers={"Retry-After": "30"},
                content={"detail": {
                    "code": "MODEL_NOT_READY",
                    "message_ar": "نموذج التحليل غير جاهز على هذا الخادم؛ حاول بعد قليل.",
                    "message_en": "The analysis model is not ready on this server; retry shortly."}})
        prune_finished_quietly()

        # Hafs-only AI correction, with a clear bilingual message.
        if normalize_riwaya(riwaya) is None:
            raise _error(
                422,
                "RIWAYA_NOT_SUPPORTED_FOR_AI",
                "التصحيح بالذكاء الاصطناعي متاح حاليًا لرواية حفص فقط، "
                "حتى لا يُحسب اختلاف رواية صحيح خطأً. باقي الروايات "
                "متاحة في المصحف والاستماع والحفظ اليدوي بدون تصحيح آلي.",
                "AI correction currently supports Hafs only, so a correct "
                "riwaya difference is never marked wrong. Other riwayat "
                "remain available for mushaf, listening and manual "
                "memorisation without AI correction.",
            )
        range_error = validate_range(surah, ayah_start, ayah_end)
        if range_error is not None:
            raise _error(
                422,
                range_error,
                "نطاق السورة/الآيات غير صالح.",
                "Invalid surah/ayah range.",
            )

        suffix = Path(file.filename or "").suffix.lower()
        if suffix not in ALLOWED_SUFFIXES:
            raise _error(
                422,
                "UNSUPPORTED_AUDIO_FORMAT",
                f"صيغة الصوت غير مدعومة. المدعوم: {', '.join(sorted(ALLOWED_SUFFIXES))}",
                f"Unsupported audio format. Allowed: {', '.join(sorted(ALLOWED_SUFFIXES))}",
            )

        # Stream to a temp file with a hard size cap; delete on any error.
        tmp_dir = settings.tmp_dir or Path(tempfile.gettempdir())
        tmp_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
        audio_path = tmp_dir / f"isghaa-{uuid.uuid4().hex}{suffix}"
        size = 0
        head = b""
        # Content fingerprint for idempotency, hashed while
        # streaming so the audio is never re-read or retained.
        fingerprint = (
            ContentFingerprint(
                surah=surah, ayah_start=ayah_start, ayah_end=ayah_end,
                riwaya="hafs",
            )
            if idempotency_key is not None
            else None
        )
        try:
            fd = os.open(audio_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "wb") as out:
                while chunk := await file.read(_CHUNK):
                    size += len(chunk)
                    if size > settings.max_audio_bytes:
                        raise _error(
                            413,
                            "AUDIO_TOO_LARGE",
                            f"حجم الصوت يتجاوز الحد ({settings.max_audio_bytes} بايت).",
                            f"Audio exceeds the size limit ({settings.max_audio_bytes} bytes).",
                        )
                    if len(head) < 16:
                        head += chunk[: 16 - len(head)]
                    if fingerprint is not None:
                        fingerprint.update(chunk)
                    out.write(chunk)
            if size == 0:
                raise _error(
                    422, "EMPTY_AUDIO", "ملف الصوت فارغ.", "Audio file is empty."
                )

            if not matches_magic(suffix, head):
                raise _error(
                    422, "UNSUPPORTED_AUDIO_FORMAT",
                    "محتوى الملف لا يطابق صيغة الصوت المعلنة.",
                    "File content does not match the declared audio format.",
                )
            duration = wav_duration_seconds(audio_path)
            if duration is None and suffix == ".wav":
                # A .wav whose header the stdlib cannot parse must
                # not fall back to the client-declared duration:
                # that would let a crafted header (which a decoder
                # may still read as long audio) buy quota and the
                # max-duration cap at a declared fraction of a
                # second. WAV duration is server-authoritative or
                # the upload is refused.
                raise _error(
                    422, "UNSUPPORTED_AUDIO_FORMAT",
                    "ملف WAV تالف أو غير قابل للقراءة؛ أعد التسجيل أو أرسله بصيغة أخرى.",
                    "The WAV file is corrupt or unreadable; re-record "
                    "it or send another format.",
                )
            if duration is None:
                duration = duration_seconds
            # NaN/inf would slip past <= and > checks and poison quota.
            if duration is None or not math.isfinite(duration) or duration <= 0:
                raise _error(
                    422,
                    "DURATION_REQUIRED",
                    "تعذّر تحديد مدة الصوت؛ أرسل duration_seconds مع الطلب.",
                    "Could not determine audio duration; send duration_seconds.",
                )
            if duration > settings.max_audio_seconds:
                raise _error(
                    422,
                    "AUDIO_TOO_LONG",
                    f"مدة الصوت تتجاوز الحد ({settings.max_audio_seconds} ثانية). "
                    "قسّم التسميع لمقاطع أقصر.",
                    f"Audio exceeds the duration limit "
                    f"({settings.max_audio_seconds}s). Split the recitation "
                    "into shorter segments.",
                )
        except BaseException:
            delete_audio_file(audio_path)
            raise

        # Idempotency claim, after the upload is fully validated (an
        # invalid upload never burns a key) and before quota (a
        # replay never spends quota twice). The duplicate's audio
        # temp file is deleted on every non-claimed exit: a replay
        # must not become a second stored recording.
        idem_identity_hash = idem_key_hash = idem_fingerprint = None
        claimed_job_id: str | None = None

        def release_claim() -> None:
            if claimed_job_id is None:
                return
            try:
                idempotency.release(
                    identity_hash=idem_identity_hash,
                    fingerprint=idem_fingerprint,
                    job_id=claimed_job_id,
                )
            except Exception:
                # The pending record expires on its own; a failed
                # release must not mask the original refusal.
                log.exception("idempotency release failed")

        def replay_response(
            record: IdempotencyRecord, existing_job: Job
        ) -> JSONResponse:
            metrics.record_request("idempotent_replay")
            quota_payload = record.quota
            if quota_payload is None:
                # Adopted pending record (claiming process died
                # after submitting, before completing): the
                # original snapshot was never stored, but the
                # contract's quota field is always an object —
                # answer with the identity's current snapshot
                # rather than null. A store failure here degrades
                # to null instead of failing the replay.
                try:
                    quota_payload = asdict(quota.snapshot(identity))
                except Exception:
                    log.exception(
                        "quota snapshot failed for idempotent replay")
            return JSONResponse(
                status_code=202,
                headers={"Idempotent-Replay": "true"},
                content={
                    "job_id": existing_job.id,
                    "status": existing_job.status,
                    "priority": record.priority or existing_job.priority,
                    "over_quota": (
                        record.over_quota
                        if record.priority is not None
                        else existing_job.over_quota
                    ),
                    "queue_position": record.queue_position or 0,
                    "poll_url": f"/v1/jobs/{existing_job.id}",
                    "quota": quota_payload,
                    "idempotent_replay": True,
                    "message_ar": (
                        "هذا التسجيل أُرسل من قبل؛ أعدنا طلبك السابق "
                        "نفسه دون خصم حصة جديدة."
                    ),
                    "message_en": (
                        "This recording was already submitted; your "
                        "original request is returned with no new "
                        "quota charge."
                    ),
                },
            )

        def in_progress_response() -> JSONResponse:
            metrics.record_error("idempotency_in_progress")
            return JSONResponse(
                status_code=409,
                headers={"Retry-After": "2"},
                content={"detail": {
                    "code": "IDEMPOTENCY_IN_PROGRESS",
                    "message_ar": (
                        "طلبك السابق نفسه ما زال يُستلم؛ أعد المحاولة "
                        "بعد لحظات بالمفتاح نفسه وستصلك نتيجته دون "
                        "تكرار."
                    ),
                    "message_en": (
                        "Your identical previous submission is still "
                        "being accepted; retry shortly with the same "
                        "key to receive it without duplication."
                    )}},
            )

        if idempotency_key is not None:
            assert fingerprint is not None
            idem_identity_hash = hash_identity(identity)
            idem_key_hash = hash_key(idempotency_key)
            idem_fingerprint = fingerprint.hexdigest()
            supersede_job_id: str | None = None
            for _attempt in range(3):
                candidate_job_id = uuid.uuid4().hex
                try:
                    claim = idempotency.claim(
                        identity_hash=idem_identity_hash,
                        key_hash=idem_key_hash,
                        fingerprint=idem_fingerprint,
                        job_id=candidate_job_id,
                        supersede_job_id=supersede_job_id,
                    )
                except Exception:
                    delete_audio_file(audio_path)
                    log.exception("idempotency claim failed")
                    raise _error(
                        503, "SERVICE_UNAVAILABLE",
                        "الخدمة غير متاحة مؤقتًا؛ حاول بعد قليل.",
                        "Service temporarily unavailable; retry shortly.",
                    ) from None
                if claim.outcome == CONFLICT:
                    delete_audio_file(audio_path)
                    raise _error(
                        409, "IDEMPOTENCY_KEY_CONFLICT",
                        "مفتاح عدم التكرار هذا استُعمل من قبل لتسجيل "
                        "مختلف؛ لم يُنشأ طلب جديد ولم تُخصم حصة.",
                        "This Idempotency-Key was already used for a "
                        "different recording; no new job was created "
                        "and no quota was charged.",
                    )
                if claim.outcome == CLAIMED:
                    claimed_job_id = candidate_job_id
                    break
                record = claim.record
                assert record is not None
                try:
                    existing_job = job_store.get(record.job_id)
                except Exception:
                    delete_audio_file(audio_path)
                    log.exception("idempotency job lookup failed")
                    raise _error(
                        503, "SERVICE_UNAVAILABLE",
                        "الخدمة غير متاحة مؤقتًا؛ حاول بعد قليل.",
                        "Service temporarily unavailable; retry shortly.",
                    ) from None
                if (
                    existing_job is not None
                    and existing_job.identity != identity
                ):
                    # Records are identity-scoped, so this means
                    # store corruption: fail closed, never replay
                    # another identity's job.
                    delete_audio_file(audio_path)
                    log.error(
                        "idempotency record job identity mismatch")
                    raise _error(
                        503, "SERVICE_UNAVAILABLE",
                        "الخدمة غير متاحة مؤقتًا؛ حاول بعد قليل.",
                        "Service temporarily unavailable; retry shortly.",
                    )
                if record.is_pending:
                    if not record.pending_is_stale():
                        delete_audio_file(audio_path)
                        return in_progress_response()
                    if existing_job is None or (
                        existing_job.status == "failed"
                    ):
                        # Claiming process died before submitting,
                        # or after submitting a job that then
                        # failed (quota already refunded) before
                        # the record was completed: take over the
                        # claim. Adopting a failed job would replay
                        # the failure until retention expiry and
                        # block every retry of this recording.
                        supersede_job_id = record.job_id
                        continue
                    # Claiming process died after submitting but
                    # before completing the record: adopt its job.
                    try:
                        idempotency.complete(
                            identity_hash=idem_identity_hash,
                            fingerprint=idem_fingerprint,
                            job_id=record.job_id,
                            priority=existing_job.priority,
                            over_quota=existing_job.over_quota,
                            queue_position=0,
                            quota=asdict(quota.snapshot(identity)),
                        )
                    except Exception:
                        log.exception(
                            "idempotency adopt-complete failed")
                    delete_audio_file(audio_path)
                    return replay_response(record, existing_job)
                if existing_job is None or existing_job.status == "failed":
                    # Pruned result, or a failed job whose quota was
                    # already refunded: a retry must be free to run
                    # as a new job instead of replaying the failure.
                    supersede_job_id = record.job_id
                    continue
                delete_audio_file(audio_path)
                return replay_response(record, existing_job)
            else:
                # Repeatedly raced a changing record; asking the
                # client to retry with the same key is safe.
                delete_audio_file(audio_path)
                return in_progress_response()

        # Quota: deduct up front; over quota -> low priority, not rejection.
        try:
            snapshot = quota.reserve(identity, duration)
        except Exception:
            # Durable quota store unreachable: delete the audio and
            # answer 503 — never queue a job whose quota state is
            # unknown, and never keep the recording.
            release_claim()
            delete_audio_file(audio_path)
            log.exception("quota reserve failed")
            raise _error(
                503, "SERVICE_UNAVAILABLE",
                "الخدمة غير متاحة مؤقتًا؛ حاول بعد قليل.",
                "Service temporarily unavailable; retry shortly.",
            ) from None
        metrics.record_quota_reservation(
            duration, over_quota=snapshot.over_quota)
        priority = PRIORITY_LOW if snapshot.over_quota else PRIORITY_NORMAL
        job = Job(
            request=AnalysisRequest(
                surah=surah,
                ayah_start=ayah_start,
                ayah_end=ayah_end,
                riwaya="hafs",
                duration_seconds=duration,
            ),
            audio_path=audio_path,
            identity=identity,
            priority=priority,
            over_quota=snapshot.over_quota,
            quota_day=snapshot.quota_day,
            # Pre-generated at claim time so the idempotency record
            # names this job even if the process dies mid-submit.
            **({"id": claimed_job_id} if claimed_job_id else {}),
        )
        try:
            submission = await queue.submit(job)
        except asyncio.CancelledError:
            # Client disconnect / shutdown while submit was in
            # flight. If the job never landed in the store it was
            # never accepted: delete the recording, refund, and
            # release the claim exactly like a submit failure —
            # otherwise the audio leaked on disk until the next
            # startup sweep and the charge/claim stuck. If it did
            # land, the accepted job owns the audio and charge:
            # complete the idempotency claim so the client's
            # retry replays it, and touch nothing else. A store
            # lookup failure is treated as accepted (fail safe:
            # never delete/refund under a possibly-live job; the
            # pending claim stale-adopts on retry).
            try:
                accepted_job = job_store.get(job.id)
            except Exception:
                log.exception(
                    "job lookup failed after submit cancellation "
                    "for job %s", job.id)
                accepted_job = job
            if accepted_job is None or accepted_job.identity != identity:
                delete_audio_file(audio_path)
                refund_quota_quietly(
                    identity, duration, snapshot.quota_day)
                release_claim()
            elif claimed_job_id is not None:
                try:
                    idempotency.complete(
                        identity_hash=idem_identity_hash,
                        fingerprint=idem_fingerprint,
                        job_id=claimed_job_id,
                        priority=priority,
                        over_quota=snapshot.over_quota,
                        queue_position=0,
                        quota=asdict(snapshot),
                    )
                except Exception:
                    log.exception(
                        "idempotency complete failed after submit "
                        "cancellation")
            raise
        except Exception:
            # Delete first, refund quietly: if the refund store is
            # the thing that just failed, the recording must not
            # be the casualty (see refund_quota_quietly).
            delete_audio_file(audio_path)
            refund_quota_quietly(identity, duration, snapshot.quota_day)
            release_claim()
            log.exception("queue submit failed for job %s", job.id)
            raise _error(
                503, "SERVICE_UNAVAILABLE",
                "الخدمة غير متاحة مؤقتًا؛ حاول بعد قليل.",
                "Service temporarily unavailable; retry shortly.",
            ) from None
        # Normalise the submission result. Built-in queues return
        # QueueSubmission; an injected legacy queue may still return
        # a bare position int, or None for a full queue.
        if isinstance(submission, QueueSubmission):
            position, refusal = submission.position, submission.refusal
        elif submission is None:
            position, refusal = None, "queue_full"
        else:
            position, refusal = int(submission), None
        if position is None:
            # Explicit backpressure, never a quota refusal: refund +
            # delete + free the idempotency claim either way, and
            # distinguish global capacity (503, everyone's queue is
            # full) from this identity's own waiting cap (429, only
            # this identity must wait for its own jobs to finish) so
            # the client message and the operator metrics are clear.
            # Audio deletion is unconditional and first; a failing
            # refund must not leak the recording or mask the
            # explicit refusal with a 500.
            delete_audio_file(audio_path)
            refund_quota_quietly(identity, duration, snapshot.quota_day)
            release_claim()
            if refusal == REFUSAL_IDENTITY_LIMIT:
                metrics.record_request("identity_queue_limit")
                metrics.record_error("identity_queue_limit")
                return JSONResponse(
                    status_code=429,
                    headers={"Retry-After": "10"},
                    content={
                        "detail": {
                            "code": "IDENTITY_QUEUE_LIMIT",
                            "message_ar": (
                                "عندك مهام منتظرة كثيرة بالفعل؛ "
                                "انتظر انتهاء بعضها ثم أعد الإرسال. "
                                "لم تُخصم حصتك عن هذا الطلب."
                            ),
                            "message_en": (
                                "You already have many jobs waiting; "
                                "wait for some to finish, then resend. "
                                "No quota was charged for this request."
                            ),
                        }
                    },
                )
            metrics.record_request("queue_full")
            metrics.record_error("queue_full")
            return JSONResponse(
                status_code=503,
                headers={"Retry-After": "30"},
                content={
                    "detail": {
                        "code": "QUEUE_FULL",
                        "message_ar": "الطابور ممتلئ مؤقتًا، حاول بعد قليل.",
                        "message_en": "Queue is temporarily full; retry shortly.",
                    }
                },
            )

        if claimed_job_id is not None:
            try:
                idempotency.complete(
                    identity_hash=idem_identity_hash,
                    fingerprint=idem_fingerprint,
                    job_id=claimed_job_id,
                    priority=priority,
                    over_quota=snapshot.over_quota,
                    queue_position=position,
                    quota=asdict(snapshot),
                )
            except Exception:
                # The job is accepted either way; duplicates see the
                # pending record (409, then stale-adopt) instead of
                # a clean replay. Never fail an accepted job here.
                log.exception("idempotency complete failed")

        if snapshot.over_quota:
            message_ar = (
                "تجاوزت حصتك اليومية، فدخل طلبك طابورًا متدرجًا بأولوية "
                "أقل بدل رفضه؛ سيُحلَّل عند توفر سعة."
            )
            message_en = (
                "Daily quota exceeded: your request entered the gradual "
                "low-priority queue instead of being rejected and will be "
                "analysed as capacity frees up."
            )
        else:
            message_ar = "استُلم طلبك ودخل طابور التحليل."
            message_en = "Request accepted and queued for analysis."

        metrics.record_request("accepted")
        return JSONResponse(
            status_code=202,
            content={
                "job_id": job.id,
                # Contract: a fresh acceptance always reports
                # "queued" (the live status is the poll's job).
                # Reading job.status here raced the workers: a
                # fast analysis could already be running/succeeded
                # by the time this response was built.
                "status": "queued",
                "priority": priority,
                "over_quota": snapshot.over_quota,
                "queue_position": position,
                "poll_url": f"/v1/jobs/{job.id}",
                "quota": asdict(snapshot),
                "idempotent_replay": False,
                "message_ar": message_ar,
                "message_en": message_en,
            },
        )

    @app.get("/v1/jobs/{job_id}")
    async def get_job(
        job_id: str,
        request: Request,
        authorization: str | None = Header(None),
        x_client_id: str | None = Header(None),
    ) -> dict:
        identity = identity_or_raise(request, authorization, x_client_id)
        prune_finished_quietly()
        try:
            job = queue.get(job_id)
        except Exception:
            # job_id is attacker-controlled path text: never log it
            # raw (newline log forging). Server-issued ids are
            # 32 hex chars; anything else logs as a placeholder.
            log.exception(
                "job lookup failed for job %s",
                job_id if re.fullmatch(r"[0-9a-f]{32}", job_id)
                else "<malformed>",
            )
            raise _error(
                503, "SERVICE_UNAVAILABLE",
                "الخدمة غير متاحة مؤقتًا؛ حاول بعد قليل.",
                "Service temporarily unavailable; retry shortly.",
            ) from None
        # A job is readable only by the exact identity (device token
        # or legacy client) that submitted it — 404, not 403, so
        # existence is not confirmed to others.
        if job is None or job.identity != identity:
            raise _error(
                404, "JOB_NOT_FOUND", "الطلب غير موجود.", "Job not found."
            )
        result = None
        if job.result is not None:
            result = {
                "model_name": job.result.model_name,
                "is_fake": job.result.is_fake,
                # Additive: old clients ignore unknown fields. v2 adds
                # the optional per-error `position` object; v3 adds
                # the `summary` tallies/coverage. Every v1 field
                # keeps its name, type, and meaning.
                "contract_version": 3,
                "summary": _result_summary(job.result, job.request),
                "warnings": job.result.warnings,
                "errors": [
                    _error_payload(e, job.request) for e in job.result.errors
                ],
            }
        return {
            "job_id": job.id,
            "status": job.status,
            "priority": job.priority,
            "over_quota": job.over_quota,
            "request": asdict(job.request),
            "result": result,
            "error": job.error,
            "audio_deleted": job.audio_deleted,
            "created_at": job.created_at.isoformat(),
            "started_at": job.started_at.isoformat() if job.started_at else None,
            "finished_at": job.finished_at.isoformat() if job.finished_at else None,
        }

    return app


def _default_app() -> FastAPI:
    settings = Settings.from_env()
    if (
        not settings.api_token
        and not settings.device_token_secret
        and not settings.allow_unauthenticated
    ):
        # Importable for tooling/tests, but locked: an unknown random
        # token means every authenticated route 401s until the operator
        # sets ISGHAA_DEVICE_TOKEN_SECRET (or explicitly allows
        # unauthenticated local dev). Never silently open.
        from dataclasses import replace

        settings = replace(settings, api_token=secrets.token_hex(32))
        log.warning(
            "ISGHAA_DEVICE_TOKEN_SECRET unset: API locked (401) until configured"
        )
    return create_app(settings)


app = _default_app()
