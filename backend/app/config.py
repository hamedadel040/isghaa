# SPDX-License-Identifier: AGPL-3.0-or-later
"""Runtime settings, all overridable via environment variables."""
from __future__ import annotations

import math
import os
import re
from dataclasses import dataclass, field
from pathlib import Path

from .compute_device import normalize_device_request, normalize_dtype_request

from .client_ip import parse_trusted_proxies


def _env_float(name: str, default: float) -> float:
    raw = os.getenv(name)
    return default if raw is None or raw == "" else float(raw)


def _env_int(name: str, default: int) -> int:
    raw = os.getenv(name)
    return default if raw is None or raw == "" else int(raw)


_TRUE_VALUES = {"1", "true", "yes", "on"}
_FALSE_VALUES = {"0", "false", "no", "off"}


def _env_bool(name: str) -> bool:
    return _env_bool_default(name, False)


def _env_bool_default(name: str, default: bool) -> bool:
    raw = (os.getenv(name) or "").strip().lower()
    if not raw:
        return default
    if raw in _TRUE_VALUES:
        return True
    if raw in _FALSE_VALUES:
        return False
    # A typo'd boolean (ISGHAA_METRICS_ENABLED=disabled,
    # ISGHAA_MODEL_WARMUP=flase) used to fall back to the default
    # silently, so the operator believed a surface was off while
    # it stayed on. Fail at startup like every other invalid
    # setting; the value itself is not echoed.
    raise ValueError(
        f"{name} must be a boolean (1/0, true/false, yes/no, on/off)"
    )


@dataclass(frozen=True)
class Settings:
    # Legacy shared bearer token, kept OPTIONAL for development /
    # compatibility only: anyone holding it can pick any legacy
    # X-Client-Id, so it must never ship in the app or guard
    # production. Production auth is the per-device signed token
    # below. With neither credential configured, app creation is
    # refused unless allow_unauthenticated is set explicitly (local
    # dev/tests only): a forgotten env var must fail closed.
    api_token: str | None = field(default=None, repr=False)
    allow_unauthenticated: bool = False
    # HMAC secret for anonymous device tokens (app/device_auth.py).
    # Set this in production; registration is disabled without it.
    # Minimum 32 chars — generate with: python3 -c
    # "import secrets; print(secrets.token_hex(32))"
    device_token_secret: str | None = field(default=None, repr=False)
    # Device-token lifetime. On expiry the app re-registers (fresh
    # identity; daily quota makes that cheap, old jobs expire first
    # via job_retention_seconds).
    device_token_ttl_seconds: int = 30 * 24 * 3600
    # Anonymous registrations per client IP per minute. Slows quota
    # farming by minting identities; it cannot fully prevent it
    # (see docs/scaling-redis-postgres.md / README limits).
    device_register_rate_limit_per_minute: int = 10
    # Per-device revocation deny-list file (app/device_revocation.py):
    # one SHA-256 hash of a device id per line, edited only via
    # scripts/revoke_device.py, re-read on change (no restart). None
    # = no file (in-memory registry, empty at startup). A configured
    # but missing/corrupt file is a startup error, never a silent
    # "revocation off".
    revoked_devices_file: Path | None = None
    # Reverse proxies whose X-Forwarded-For may be trusted for the
    # per-IP rate limits (app/client_ip.py): explicit IPs/CIDRs only,
    # e.g. ("127.0.0.1",) for a local nginx. Empty (default) = trust
    # nobody: the header is ignored and the direct peer IP is the
    # limit key, so a client can never spoof its IP. Wildcards are
    # rejected. The proxy must append/overwrite X-Forwarded-For and
    # uvicorn must run --no-proxy-headers (see docs).
    trusted_proxy_ips: tuple[str, ...] = ()
    # Exact CORS origins (comma-separated env). Empty = no CORS at all
    # (native app needs none); never use "*" with an Authorization header.
    cors_origins: tuple[str, ...] = ()
    # POST /v1/analyze submissions per (client IP, identity) per
    # minute, plus an aggregate per-IP cap at 3x this (identity
    # rotation must not multiply the limit; IPv6 keyed by /64).
    rate_limit_per_minute: int = 20
    # Finished jobs (and their results) are evicted after this long.
    job_retention_seconds: float = 3600.0
    # Idempotency records for POST /v1/analyze (app/idempotency.py):
    # within this window a re-upload with the same Idempotency-Key
    # or the same content fingerprint returns the original job with
    # no second quota reservation. The effective window is also
    # bounded by job_retention_seconds (a pruned job cannot be
    # replayed). Durable only with the redis/postgres store backend;
    # the memory backend forgets records on restart, like quota/jobs.
    idempotency_retention_seconds: float = 24 * 3600.0
    # Interactive API docs (/docs, /openapi.json) off unless opted in.
    enable_docs: bool = False
    # Upload limits (per request).
    max_audio_bytes: int = 10 * 1024 * 1024  # 10 MiB
    max_audio_seconds: float = 180.0
    # Whole-body deadline for reading one request body (upload
    # included), enforced in the ASGI guard while spooling: a
    # slow-drip body must not pin a connection + spool file
    # forever. 120s still admits 10 MiB over ~0.7 Mbit/s.
    request_body_timeout_seconds: float = 120.0
    # Body cap for every non-audio route (register/health/poll/...):
    # none of them needs a body at all, so anything past a small
    # JSON-sized allowance is refused early (declared length) and
    # while streaming (chunked), never buffered unbounded.
    max_non_audio_body_bytes: int = 16 * 1024
    # Proposed free quota: 30 analysed minutes/day per user/device.
    # Exceeding it lowers queue priority; it never rejects the request.
    daily_quota_minutes: float = 30.0
    # Internal queue: number of concurrent analyses in this process.
    max_concurrency: int = 2
    queue_max_size: int = 1000
    # Fairness cap: waiting jobs per identity. One identity must not
    # fill the global queue (or the queued-audio disk) and get
    # everyone else refused; excess submissions from that identity
    # alone get an explicit 429 IDENTITY_QUEUE_LIMIT (quota refunded,
    # audio deleted, retry after some of its jobs finish). This is
    # a concurrency/backpressure limit, never a quota refusal:
    # over-quota jobs are still accepted at low priority below it.
    queue_max_waiting_per_identity: int = 16
    # Anti-starvation: a low-priority job waiting longer than this
    # joins the normal scheduling band (still ordered fairly by
    # per-identity round, so an aged low backlog cannot burst ahead
    # of every normal job).
    low_priority_max_wait_seconds: float = 300.0
    # Hard ceiling on queue wait. Past it a still-queued job fails
    # as QUEUE_WAIT_TIMEOUT: audio deleted, quota refunded. Without
    # it, a deep queue (1000 jobs / 2 workers) could retain a
    # recording on disk for days, which breaks the
    # audio-is-never-stored contract even though each individual
    # analysis is time-capped.
    queue_max_wait_seconds: float = 3600.0
    # Hard ceiling for one analysis. A hung model must not pin a
    # worker, the user's quota, and their audio file forever: past
    # this, the job fails as ANALYSIS_TIMEOUT, quota is refunded,
    # and audio is deleted. Generous by default (first job also
    # pays model load; 180s of audio on CPU is ~90s at the measured
    # Kaggle rate). Note: cancelling cannot kill an inference
    # thread already running (asyncio.to_thread) — it frees the
    # worker/quota/audio, the orphan thread finishes on its own.
    analysis_timeout_seconds: float = 600.0
    # Hard ceiling for startup warmup (weight load + dummy
    # inference). A hung load must fail readiness explicitly
    # instead of leaving /ready pending forever while analyze
    # queues jobs (and their audio) onto a model that never
    # becomes ready. Generous: cold load of ~2.4 GiB weights.
    model_warmup_timeout_seconds: float = 900.0
    # "fake" (deterministic, for tests/dev) or "muaalem" (real model,
    # needs requirements-model.txt + ISGHAA_MODEL_PATH).
    model_backend: str = "fake"
    # Local directory of the downloaded obadx/muaalem-model-v3_2
    # weights (outside git). Required when model_backend="muaalem".
    model_path: str | None = None
    # Compute device for the real model: "auto" (CUDA when a GPU is
    # visible, else CPU), "cpu", "cuda", or "cuda:N" to pin one
    # replica to one card. An explicit cuda request with no usable
    # GPU fails warmup/readiness loudly instead of silently running
    # ~40x slower on CPU. See app/compute_device.py.
    model_device: str = "auto"
    # Torch dtype for quran-muaalem: "auto" picks the safe dtype
    # for the resolved device (CPU float32; T4-class float16;
    # Ampere+ bfloat16 — bfloat16 on a T4 died in LayerNorm at
    # warmup on Kaggle, 2026-12-18). An explicit dtype is honoured
    # only when safe on that device, else clamped with a warning
    # surfaced on /ready. NOTE: quran-muaalem 0.4.6 forces float32
    # on CPU regardless, so CPU resident weights are ~2.4 GiB.
    model_dtype: str = "auto"
    # Load the model and run one dummy inference at startup, in the
    # background: /health (liveness) answers immediately, /ready
    # turns green only after warmup succeeds, and a failed warmup
    # makes /v1/analyze fail fast (503, no quota spent) instead of
    # queueing jobs that cannot run. Disabling restores lazy load
    # on the first job; /ready then reports warmup_state=disabled
    # and does not prove the weights are good.
    model_warmup: bool = True
    # GET /metrics (Prometheus text) + GET /admin/monitor (local
    # dashboard): aggregate counters only — no identities, paths,
    # or secrets. With metrics_token set, that token is required
    # (Bearer / X-Metrics-Token / Basic password); without it, only
    # loopback peers may read them (app/monitor.py). Set a token
    # before scraping from another host or forwarding via a proxy.
    metrics_enabled: bool = True
    metrics_token: str | None = field(default=None, repr=False)
    # Torch intra-op threads. None = torch default (all cores). With
    # max_concurrency=2 on a 4-core box, 2 threads/job avoids thrash.
    model_threads: int | None = None
    # Where uploaded audio lives briefly before deletion. None =
    # shared system temp: crash orphans there are swept only once
    # older than any live job (see _sweep_orphan_audio), so set a
    # dedicated per-instance directory in production for an
    # immediate startup sweep.
    tmp_dir: Path | None = None
    # Quota/job-store/queue backend: "memory" (default, single
    # process, no extra dependency), or the optional durable
    # "redis" / "postgres" adapters (requirements-store.txt) behind
    # the same app/ports.py contracts. Selecting a durable backend
    # without its URL/DSN is a startup error, never a silent
    # fallback to memory. URLs/DSNs may carry passwords: they are
    # read from the environment only and never logged or exposed.
    store_backend: str = "memory"
    # repr=False on every secret-bearing field above/below: a stray
    # print(settings) must not leak tokens or DSN passwords.
    redis_url: str | None = field(default=None, repr=False)  # redis:// or rediss:// (TLS)
    redis_key_prefix: str = "isghaa"
    postgres_dsn: str | None = field(default=None, repr=False)

    def __post_init__(self) -> None:
        for name in ("max_audio_seconds", "daily_quota_minutes",
                     "low_priority_max_wait_seconds", "job_retention_seconds",
                     "idempotency_retention_seconds",
                     "analysis_timeout_seconds",
                     "request_body_timeout_seconds",
                     "queue_max_wait_seconds",
                     "model_warmup_timeout_seconds"):
            value = getattr(self, name)
            if not math.isfinite(value) or value <= 0:
                raise ValueError(f"{name} must be a positive finite number")
        for name in ("max_audio_bytes", "max_non_audio_body_bytes",
                     "max_concurrency", "queue_max_size",
                     "queue_max_waiting_per_identity",
                     "rate_limit_per_minute", "device_token_ttl_seconds",
                     "device_register_rate_limit_per_minute"):
            if getattr(self, name) <= 0:
                raise ValueError(f"{name} must be positive")
        for name, ceiling in (
            ("request_body_timeout_seconds", 3600.0),
            ("model_warmup_timeout_seconds", 3600.0),
            ("queue_max_wait_seconds", 24 * 3600.0),
            ("analysis_timeout_seconds", 3600.0),
        ):
            if getattr(self, name) > ceiling:
                raise ValueError(
                    f"{name} must be at most {ceiling:g} seconds; "
                    "a larger value effectively disables the bound"
                )
        if self.max_audio_bytes > 64 * 1024 * 1024:
            raise ValueError(
                "max_audio_bytes must be at most 64 MiB; a larger "
                "value effectively disables the upload bound"
            )
        if self.max_audio_seconds > 3600.0:
            raise ValueError(
                "max_audio_seconds must be at most 3600 seconds"
            )
        if self.max_non_audio_body_bytes > 1024 * 1024:
            raise ValueError(
                "max_non_audio_body_bytes must be at most 1 MiB; "
                "non-audio routes take no meaningful body"
            )
        if self.device_token_ttl_seconds > 366 * 24 * 3600:
            raise ValueError("device_token_ttl_seconds must be at most 366 days")
        # Ceilings on the remaining bounds, same philosophy as
        # above: a value that effectively disables the bound is a
        # startup error, not a silent policy change. Retention is
        # user data (results) / replay state — a week is already
        # far past the 1h/24h defaults; queue/concurrency sizes
        # bound queued-audio disk and the O(waiting) fairness
        # scans; rate limits bound limiter memory; a daily quota
        # past the minutes in a day is "never over quota".
        for name, ceiling in (
            ("job_retention_seconds", 7 * 24 * 3600.0),
            ("idempotency_retention_seconds", 7 * 24 * 3600.0),
            ("low_priority_max_wait_seconds", 24 * 3600.0),
            ("daily_quota_minutes", 1440.0),
        ):
            if getattr(self, name) > ceiling:
                raise ValueError(
                    f"{name} must be at most {ceiling:g}; a larger "
                    "value effectively disables the bound")
        for name, ceiling in (
            ("queue_max_size", 10_000),
            ("queue_max_waiting_per_identity", 10_000),
            ("max_concurrency", 128),
            ("rate_limit_per_minute", 10_000),
            ("device_register_rate_limit_per_minute", 10_000),
        ):
            if getattr(self, name) > ceiling:
                raise ValueError(
                    f"{name} must be at most {ceiling}; a larger "
                    "value effectively disables the bound")
        if self.model_threads is not None and self.model_threads <= 0:
            # torch.set_num_threads(<=0) raises at model load, which
            # would surface only as a failed warmup; fail at startup.
            raise ValueError("model_threads must be positive when set")
        # Validates shape + rejects wildcards; parsed again where used.
        parse_trusted_proxies(self.trusted_proxy_ips)
        if self.api_token is not None and len(self.api_token) < 16:
            # The legacy shared token is dev/compat only, but a
            # short one is online-brute-forceable wherever it is
            # set; same floor as the metrics token.
            raise ValueError(
                "api_token must be at least 16 characters "
                "(generate: secrets.token_hex(32))"
            )
        if self.metrics_token is not None and len(self.metrics_token) < 16:
            raise ValueError(
                "metrics_token must be at least 16 characters "
                "(generate: secrets.token_hex(32))"
            )
        if self.device_token_secret is not None and len(self.device_token_secret) < 32:
            raise ValueError(
                "device_token_secret must be at least 32 characters "
                "(generate: secrets.token_hex(32))"
            )
        # One secret per purpose, never the same value twice:
        # leaking the lowest-value copy (a Prometheus scrape
        # config holding the metrics token, a dev .env holding
        # the legacy shared token) must not silently compromise
        # the others — with the device-token secret an attacker
        # mints tokens for arbitrary device ids and bypasses the
        # registration rate limit entirely. Fail at startup like
        # every other unsafe configuration; values are not echoed.
        _purpose_secrets = {
            "api_token": self.api_token,
            "device_token_secret": self.device_token_secret,
            "metrics_token": self.metrics_token,
        }
        _seen: dict[str, str] = {}
        for _name, _value in _purpose_secrets.items():
            if _value is None:
                continue
            if _value in _seen:
                raise ValueError(
                    f"{_name} must be distinct from "
                    f"{_seen[_value]}: use a separate secret per "
                    "purpose (generate each with "
                    "secrets.token_hex(32))"
                )
            _seen[_value] = _name
        # Exact origins only: scheme + host[:port], nothing else.
        # "https://*", "https://*.example.com", userinfo, paths,
        # queries, and spaces all passed the old prefix check;
        # Starlette would treat them as literal origins that never
        # match (silent CORS breakage) or, for a wildcard-shaped
        # value, invite an operator to believe subdomains are
        # allowed when they are not. Fail at startup instead.
        _origin_re = re.compile(
            r"^https?://"
            r"(?:[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?"
            r"(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)*"
            r"|\[[0-9A-Fa-f:]+\])"
            r"(?::[0-9]{1,5})?$"
        )
        for origin in self.cors_origins:
            if not _origin_re.match(origin):
                raise ValueError(
                    f"invalid CORS origin: {origin!r} (expected an "
                    "exact origin like https://app.example.com, "
                    "no wildcard/path/query)")
            port = origin.rpartition(":")[2]
            if port.isdigit() and not 1 <= int(port) <= 65535:
                raise ValueError(f"invalid CORS origin port: {origin!r}")
        # Normalise + validate compute selection at startup so a
        # typo'd env var fails immediately, not at first inference.
        object.__setattr__(
            self, "model_device", normalize_device_request(self.model_device)
        )
        object.__setattr__(
            self, "model_dtype", normalize_dtype_request(self.model_dtype)
        )
        if self.store_backend not in ("memory", "redis", "postgres"):
            raise ValueError(
                f"invalid store_backend: {self.store_backend!r} "
                "(expected 'memory', 'redis' or 'postgres')"
            )
        if self.store_backend == "redis":
            if not self.redis_url:
                raise ValueError(
                    "ISGHAA_REDIS_URL is required when "
                    "ISGHAA_STORE_BACKEND=redis"
                )
            if not self.redis_url.startswith(("redis://", "rediss://")):
                raise ValueError(
                    "ISGHAA_REDIS_URL must start with redis:// or "
                    "rediss://"
                )
            if not self.redis_key_prefix or any(
                c.isspace() for c in self.redis_key_prefix
            ):
                raise ValueError("redis_key_prefix must be non-empty "
                                 "without whitespace")
        if self.store_backend == "postgres" and not self.postgres_dsn:
            raise ValueError(
                "ISGHAA_POSTGRES_DSN is required when "
                "ISGHAA_STORE_BACKEND=postgres"
            )

    @classmethod
    def from_env(cls) -> "Settings":
        token = os.getenv("ISGHAA_API_TOKEN") or None
        tmp = os.getenv("ISGHAA_TMP_DIR") or None
        cors = tuple(
            o.strip() for o in (os.getenv("ISGHAA_CORS_ORIGINS") or "").split(",")
            if o.strip()
        )
        return cls(
            api_token=token,
            allow_unauthenticated=_env_bool("ISGHAA_ALLOW_UNAUTHENTICATED"),
            device_token_secret=os.getenv("ISGHAA_DEVICE_TOKEN_SECRET") or None,
            device_token_ttl_seconds=_env_int(
                "ISGHAA_DEVICE_TOKEN_TTL_SECONDS", 30 * 24 * 3600
            ),
            device_register_rate_limit_per_minute=_env_int(
                "ISGHAA_DEVICE_REGISTER_RATE_LIMIT_PER_MINUTE", 10
            ),
            revoked_devices_file=(
                Path(os.environ["ISGHAA_REVOKED_DEVICES_FILE"])
                if os.getenv("ISGHAA_REVOKED_DEVICES_FILE")
                else None
            ),
            trusted_proxy_ips=tuple(
                p.strip()
                for p in (os.getenv("ISGHAA_TRUSTED_PROXY_IPS") or "").split(",")
                if p.strip()
            ),
            cors_origins=cors,
            rate_limit_per_minute=_env_int("ISGHAA_RATE_LIMIT_PER_MINUTE", 20),
            job_retention_seconds=_env_float("ISGHAA_JOB_RETENTION_SECONDS", 3600.0),
            idempotency_retention_seconds=_env_float(
                "ISGHAA_IDEMPOTENCY_RETENTION_SECONDS", 24 * 3600.0
            ),
            enable_docs=_env_bool("ISGHAA_ENABLE_DOCS"),
            max_audio_bytes=_env_int("ISGHAA_MAX_AUDIO_BYTES", 10 * 1024 * 1024),
            max_audio_seconds=_env_float("ISGHAA_MAX_AUDIO_SECONDS", 180.0),
            request_body_timeout_seconds=_env_float(
                "ISGHAA_REQUEST_BODY_TIMEOUT_SECONDS", 120.0
            ),
            max_non_audio_body_bytes=_env_int(
                "ISGHAA_MAX_NON_AUDIO_BODY_BYTES", 16 * 1024
            ),
            daily_quota_minutes=_env_float("ISGHAA_DAILY_QUOTA_MINUTES", 30.0),
            # No silent clamping: 0/negative sizes are operator
            # errors and Settings validation rejects them at
            # startup instead of quietly running with 1.
            max_concurrency=_env_int("ISGHAA_MAX_CONCURRENCY", 2),
            queue_max_size=_env_int("ISGHAA_QUEUE_MAX_SIZE", 1000),
            queue_max_waiting_per_identity=_env_int(
                "ISGHAA_QUEUE_MAX_WAITING_PER_IDENTITY", 16),
            low_priority_max_wait_seconds=_env_float(
                "ISGHAA_LOW_PRIORITY_MAX_WAIT_SECONDS", 300.0
            ),
            analysis_timeout_seconds=_env_float(
                "ISGHAA_ANALYSIS_TIMEOUT_SECONDS", 600.0
            ),
            queue_max_wait_seconds=_env_float(
                "ISGHAA_QUEUE_MAX_WAIT_SECONDS", 3600.0
            ),
            model_warmup_timeout_seconds=_env_float(
                "ISGHAA_MODEL_WARMUP_TIMEOUT_SECONDS", 900.0
            ),
            model_backend=(os.getenv("ISGHAA_MODEL_BACKEND") or "fake").lower(),
            model_path=os.getenv("ISGHAA_MODEL_PATH") or None,
            model_device=os.getenv("ISGHAA_MODEL_DEVICE") or "auto",
            model_dtype=os.getenv("ISGHAA_MODEL_DTYPE") or "auto",
            model_warmup=_env_bool_default("ISGHAA_MODEL_WARMUP", True),
            metrics_enabled=_env_bool_default("ISGHAA_METRICS_ENABLED", True),
            metrics_token=os.getenv("ISGHAA_METRICS_TOKEN") or None,
            model_threads=(
                _env_int("ISGHAA_MODEL_THREADS", 0) or None
            ),
            tmp_dir=Path(tmp) if tmp else None,
            store_backend=(
                os.getenv("ISGHAA_STORE_BACKEND") or "memory"
            ).strip().lower(),
            redis_url=os.getenv("ISGHAA_REDIS_URL") or None,
            redis_key_prefix=(
                os.getenv("ISGHAA_REDIS_KEY_PREFIX") or "isghaa"
            ).strip(),
            postgres_dsn=os.getenv("ISGHAA_POSTGRES_DSN") or None,
        )
