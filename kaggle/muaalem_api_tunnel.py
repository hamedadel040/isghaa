#!/usr/bin/env python3
"""Temporary trial tunnel: the REAL Isghaa backend inside a Kaggle session.

This launcher does not reimplement the API. It runs the project's own
backend (``backend/app``, contract v3 in ``backend/docs/api-contract.md``)
with the real Quran Muaalem model, behind one extra gate, and exposes it
through a free Cloudflare quick tunnel:

    GET  /health              backend health (model_ready, is_fake_model…)
    GET  /ready               readiness after model warmup
    POST /v1/devices/register anonymous device identity -> 201
    POST /v1/analyze          multipart file+surah+ayah_start+ayah_end
                              +riwaya=hafs -> 202 job (queue/quota/
                              idempotency exactly as production)
    GET  /v1/jobs/{job_id}    queued -> running -> succeeded | failed

Every route additionally requires the per-session ``X-API-Key`` printed
once in the banner. The gate exists because device registration is
anonymous by design: without it, anyone who learns the tunnel URL could
mint identities and burn the session's GPU quota. The app's trial
settings send the key on every request; the device token stays the
backend's own auth inside. Metrics/admin are disabled, docs/OpenAPI
stay off, the server binds 127.0.0.1 only (sole ingress is cloudflared),
and ``ISGHAA_TRUSTED_PROXY_IPS=127.0.0.1`` lets the backend's per-IP
rate limits see the real client through Cloudflare's appended
X-Forwarded-For (walked from the right, spoofed entries ignored — see
backend/app/client_ip.py).

Backend code source, in order:
  1. ``ISGHAA_BACKEND_DIR`` if set (a directory containing ``app/main.py``);
  2. ``../backend`` next to this script (running inside a repo checkout,
     e.g. the local contract test);
  3. a shallow clone of the public repo into the Kaggle working dir
     (``ISGHAA_REPO_URL`` / ``ISGHAA_REPO_REF``, default the public
     GitHub repo at ``main``; the resolved commit is logged). Pin
     ``ISGHAA_REPO_REF`` to a commit for a reproducible session.

Model: ``obadx/muaalem-model-v3_2`` downloaded from Hugging Face by the
backend runner (``ISGHAA_MODEL_PATH`` is the HF id), device/dtype
``auto`` (T4 -> float16; bfloat16 on a T4 died in LayerNorm on
2026-12-18, the backend's compute selection knows this). A fresh
``ISGHAA_DEVICE_TOKEN_SECRET`` is generated per session and never
printed. ``MUAALEM_TUNNEL_FAKE_MODEL=1`` switches to the backend's
labelled fake model for a local contract test only — the banner says
FAKE in that case, and results carry ``is_fake=true``; never use it to
judge recitation.

TEMPORARY BY DESIGN: the tunnel URL is random per run and dies the
moment the Kaggle session ends (12 h max, idle timeout, or quota).
Development/trial bridge only, never production hosting; using Kaggle
as a permanent server would violate its terms. Close the session when
done so the weekly GPU quota is not burned. Audio handling, deletion,
quota, and error envelopes are the backend's own (audio is deleted
after analysis; nothing is stored long-term).
"""
# NOTE: no `from __future__ import annotations` here, matching the
# backend modules this launcher imports after ensure_deps() installs
# fastapi: endpoint annotations must resolve at runtime.
import ipaddress
import json
import math
import os
import platform
import re
import secrets
import shutil
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path


def log(*args):
    print(*args, flush=True)


def _env_int(name: str, default: int, lo: int, hi: int) -> int:
    raw = os.environ.get(name, "").strip()
    if not raw:
        return default
    try:
        return max(lo, min(hi, int(raw)))
    except ValueError:
        log(f"WARNING: ignoring invalid {name}; using default {default}.")
        return default


_MODEL_ID_RE = re.compile(r"^[\w.-]+/[\w.-]+$")
_model_env = os.environ.get("MUAALEM_MODEL_ID", "").strip()
if _model_env and _MODEL_ID_RE.match(_model_env):
    MODEL_ID = _model_env
else:
    if _model_env:
        log("WARNING: ignoring malformed MUAALEM_MODEL_ID; using default.")
    MODEL_ID = "obadx/muaalem-model-v3_2"
PORT = _env_int("MUAALEM_API_PORT", 8000, 1, 65535)
FAKE_MODEL = os.environ.get("MUAALEM_TUNNEL_FAKE_MODEL", "").strip() in (
    "1", "true", "yes", "on",
)
REPO_URL = os.environ.get(
    "ISGHAA_REPO_URL", "https://github.com/hamedadel040/isghaa.git"
).strip()
REPO_REF = os.environ.get("ISGHAA_REPO_REF", "main").strip() or "main"


def _load_api_key() -> str:
    env_key = os.environ.get("MUAALEM_API_KEY", "")
    if env_key and len(env_key) >= 16:
        return env_key
    if env_key:
        log("WARNING: MUAALEM_API_KEY is too short (<16 chars); "
            "generating a random key instead.")
    return secrets.token_urlsafe(32)


API_KEY = _load_api_key()


# ---------------------------------------------------------------- deps
# Same pinned sets as benchmark_muaalem.py (measured on Kaggle
# 2026-12-18): quran-muaalem declares only lower bounds, so unpinned
# pip pulled transformers 5.20.2, which broke AutoFeatureExtractor /
# GenerationMixin imports and the model never loaded. torch is NOT
# reinstalled: Kaggle's CUDA build already satisfies >=2.7.0.
# API_DEPS matches backend/requirements.txt floors (multipart >=0.0.18
# is the CVE-2024-53981 fix the backend requires).
API_DEPS = ["fastapi>=0.110,<1.0", "uvicorn>=0.29,<1.0",
            "python-multipart>=0.0.18"]
PINNED_DEPS = [
    "transformers==4.55.4",
    "numpy==2.2.6",
    "tokenizers==0.22.2",
    "huggingface_hub>=0.34,<1.0",
    "quran-muaalem==0.4.6",
] + API_DEPS
FALLBACK_DEPS = [
    "transformers==4.57.6",
    "numpy>=2.2.6,<2.4",
    "tokenizers>=0.22,<=0.23.3",
    "huggingface_hub>=0.34,<1.0",
    "quran-muaalem==0.4.6",
] + API_DEPS
NO_DEPS_FALLBACK = [
    "transformers==4.55.4",
    "numpy==2.2.6",
    "tokenizers==0.22.2",
    "huggingface_hub>=0.34,<1.0",
    "quran-transcript>=0.11.0",
    "diff-match-patch>=20241021",
    "rich>=14.1.0",
] + API_DEPS


def _installed_version(dist: str) -> str | None:
    from importlib import metadata

    try:
        return metadata.version(dist)
    except metadata.PackageNotFoundError:
        return None


def _deps_satisfied() -> bool:
    if FAKE_MODEL:
        # Local contract test: only the backend runtime is needed.
        return all(
            _installed_version(d) is not None
            for d in ("fastapi", "uvicorn", "multipart")
        )
    if _installed_version("transformers") not in ("4.55.4", "4.57.6"):
        return False
    if _installed_version("quran-muaalem") is None:
        return False
    if _installed_version("fastapi") is None:
        return False
    numpy_v = _installed_version("numpy")
    return numpy_v is not None and numpy_v.startswith("2.")


def _pip_install(specs: list[str], extra: list[str] | None = None):
    cmd = [sys.executable, "-m", "pip", "install", "-q"] + (extra or []) + specs
    log("pip install:", " ".join(specs), extra or "")
    subprocess.check_call(cmd)


def _verify_imports() -> bool:
    if FAKE_MODEL:
        code = "import fastapi, uvicorn, multipart\nprint('imports OK')\n"
    else:
        code = (
            "from transformers import AutoFeatureExtractor, AutoModel\n"
            "from transformers.generation import GenerationMixin\n"
            "import numpy, quran_muaalem, fastapi, uvicorn\n"
            "print('imports OK')\n"
        )
    result = subprocess.run(
        [sys.executable, "-c", code], capture_output=True, text=True
    )
    if result.returncode != 0:
        log("Import verification failed:\n", result.stderr[-2000:])
        return False
    log(result.stdout.strip())
    return True


def ensure_deps():
    if "transformers" in sys.modules and not FAKE_MODEL:
        loaded = getattr(sys.modules["transformers"], "__version__", "?")
        if loaded not in ("4.55.4", "4.57.6"):
            log(
                f"WARNING: transformers {loaded} already imported in this "
                "kernel; pinned install will apply on disk but this process "
                "keeps the old module. Restart the kernel and Run All again."
            )
    if _deps_satisfied() and _verify_imports():
        log("Pinned deps already satisfied.")
        return
    if FAKE_MODEL:
        _pip_install(API_DEPS)
        if not _verify_imports():
            raise RuntimeError("backend runtime deps failed import check")
        return
    try:
        _pip_install(PINNED_DEPS)
        if _verify_imports():
            return
        raise RuntimeError("primary pins installed but imports still broken")
    except Exception as exc:  # noqa: BLE001
        log("Primary pinned install failed, trying fallback set:", exc)
    try:
        _pip_install(FALLBACK_DEPS)
        if _verify_imports():
            return
        raise RuntimeError("fallback pins installed but imports still broken")
    except Exception as exc:  # noqa: BLE001
        log("Fallback install failed, trying --no-deps last resort:", exc)
    _pip_install(NO_DEPS_FALLBACK)
    _pip_install(["quran-muaalem==0.4.6"], extra=["--no-deps"])
    if not _verify_imports():
        raise RuntimeError(
            "All dependency sets failed import verification; see log above. "
            "Restart the Kaggle kernel and Run All from the install cell."
        )


# ---------------------------------------------------------------- backend
def _is_backend_dir(path: Path) -> bool:
    return (path / "app" / "main.py").is_file() and (
        path / "app" / "config.py"
    ).is_file()


def _working_dir() -> Path:
    kaggle = Path("/kaggle/working")
    return kaggle if kaggle.is_dir() else Path.cwd()


def resolve_backend_dir() -> Path:
    """Locate (or clone) the backend code; never a reimplementation."""
    override = os.environ.get("ISGHAA_BACKEND_DIR", "").strip()
    if override:
        path = Path(override).expanduser()
        if not _is_backend_dir(path):
            raise RuntimeError(
                "ISGHAA_BACKEND_DIR does not contain app/main.py; "
                "point it at the repo's backend/ directory."
            )
        log("Backend code: ISGHAA_BACKEND_DIR =", path)
        return path
    # Running inside a repo checkout (local contract test): the script
    # lives in kaggle/, the backend in ../backend. In the notebook the
    # cell has no __file__ in the repo, so this simply does not match.
    try:
        sibling = Path(__file__).resolve().parent.parent / "backend"
    except NameError:
        sibling = None
    if sibling is not None and _is_backend_dir(sibling):
        log("Backend code: repo checkout at", sibling)
        return sibling
    dest = _working_dir() / "isghaa"
    backend = dest / "backend"
    if _is_backend_dir(backend) and (dest / ".git").is_dir():
        log("Backend code: existing clone at", dest, "; updating ref", REPO_REF)
        subprocess.check_call(
            ["git", "-C", str(dest), "fetch", "--depth", "1", "origin", REPO_REF]
        )
        subprocess.check_call(
            ["git", "-C", str(dest), "checkout", "--force", "FETCH_HEAD"]
        )
    else:
        if dest.exists() and any(dest.iterdir()):
            raise RuntimeError(
                f"{dest} exists but is not an isghaa clone; remove it or "
                "set ISGHAA_BACKEND_DIR."
            )
        log(f"Cloning backend code: {REPO_URL} @ {REPO_REF} -> {dest}")
        subprocess.check_call(
            ["git", "clone", "--depth", "1", "--branch", REPO_REF,
             REPO_URL, str(dest)]
        )
    if not _is_backend_dir(backend):
        raise RuntimeError(
            "cloned repo has no backend/app/main.py; wrong repo or ref?"
        )
    commit = subprocess.run(
        ["git", "-C", str(dest), "rev-parse", "HEAD"],
        capture_output=True, text=True,
    ).stdout.strip()
    log("Backend commit:", commit or "(unknown)", "ref:", REPO_REF)
    return backend


def configure_backend_env(backend_dir: Path) -> None:
    """Session-scoped backend settings. setdefault throughout: an
    operator-provided value always wins, except the device-token
    secret, which is generated fresh per session when unset and is
    never printed (it mints device identities; the printed trial key
    is a separate, lower-value gate credential)."""
    tmp_dir = _working_dir() / "isghaa-tmp"
    tmp_dir.mkdir(parents=True, exist_ok=True)
    defaults = {
        "ISGHAA_MODEL_BACKEND": "fake" if FAKE_MODEL else "muaalem",
        "ISGHAA_MODEL_PATH": MODEL_ID,
        "ISGHAA_MODEL_DEVICE": "auto",
        "ISGHAA_MODEL_DTYPE": "auto",
        "ISGHAA_MODEL_WARMUP": "1",
        # One resident model on one card: serialize analyses, the
        # backend queue holds the rest fairly instead of two forwards
        # fighting over VRAM.
        "ISGHAA_MAX_CONCURRENCY": "1",
        # No metrics/admin surface through a public tunnel.
        "ISGHAA_METRICS_ENABLED": "0",
        # cloudflared is the sole ingress and appends the real client
        # to X-Forwarded-For; the backend walks it from the right.
        "ISGHAA_TRUSTED_PROXY_IPS": "127.0.0.1",
        # Dedicated per-instance audio spool: startup sweep is exact.
        "ISGHAA_TMP_DIR": str(tmp_dir),
    }
    for name, value in defaults.items():
        os.environ.setdefault(name, value)
    if not os.environ.get("ISGHAA_DEVICE_TOKEN_SECRET"):
        os.environ["ISGHAA_DEVICE_TOKEN_SECRET"] = secrets.token_hex(32)
    # The legacy shared token must not silently become a second,
    # weaker auth path in the tunnel: device identity is the contract.
    if os.environ.get("ISGHAA_API_TOKEN"):
        log("WARNING: ISGHAA_API_TOKEN is set; the legacy shared-token "
            "path will also be accepted by the backend. Unset it for "
            "the pure device-identity contract.")
    log(
        "Backend env: model_backend=%s model=%s concurrency=%s "
        "metrics=off tmp=%s"
        % (
            os.environ["ISGHAA_MODEL_BACKEND"],
            MODEL_ID if not FAKE_MODEL else "(fake, labelled)",
            os.environ["ISGHAA_MAX_CONCURRENCY"],
            tmp_dir,
        )
    )


# ---------------------------------------------------------------- gate
class TokenBucketLimiter:
    """Per-key token bucket. Capacity = per-minute budget (burst),
    refill = budget/60 per second. State is pruned so a flood of
    distinct client keys cannot grow memory without bound."""

    def __init__(self, per_minute: int, max_keys: int = 4096):
        self.capacity = float(max(1, per_minute))
        self.refill = self.capacity / 60.0
        self.max_keys = max_keys
        self._state: dict[str, tuple[float, float]] = {}
        self._lock = threading.Lock()

    def allow(self, key: str) -> tuple[bool, float]:
        now = time.monotonic()
        with self._lock:
            tokens, last = self._state.get(key, (self.capacity, now))
            tokens = min(self.capacity, tokens + (now - last) * self.refill)
            if tokens >= 1.0:
                self._state[key] = (tokens - 1.0, now)
                allowed, retry = True, 0.0
            else:
                self._state[key] = (tokens, now)
                allowed, retry = False, (1.0 - tokens) / self.refill
            if len(self._state) > self.max_keys:
                # Drop buckets that have refilled to full (idle keys);
                # if still over, drop the oldest entries.
                self._state = {
                    k: v for k, v in self._state.items()
                    if v[0] + (now - v[1]) * self.refill < self.capacity
                }
                while len(self._state) > self.max_keys:
                    self._state.pop(next(iter(self._state)))
            return allowed, retry


def _client_id(scope) -> str:
    """Client identity for gate rate limiting. The server binds
    127.0.0.1 only, so the sole ingress is cloudflared; Cloudflare's
    edge sets CF-Connecting-IP and overwrites any client-supplied
    value, which makes it usable here. X-Forwarded-For is not trusted
    at this layer (the backend applies its own trusted-proxy walk).
    Falls back to the socket peer (local health checks, tests)."""
    for name, value in scope.get("headers", []):
        if name == b"cf-connecting-ip":
            try:
                return str(ipaddress.ip_address(value.decode("latin-1").strip()))
            except ValueError:
                break
    client = scope.get("client")
    return client[0] if client else "unknown"


async def _send_json(send, status: int, payload: dict,
                     extra_headers: list | None = None):
    body = json.dumps(payload).encode()
    headers = [(b"content-type", b"application/json"),
               (b"content-length", str(len(body)).encode())]
    headers.extend(extra_headers or [])
    await send({"type": "http.response.start", "status": status,
                "headers": headers})
    await send({"type": "http.response.body", "body": body})


def _error_envelope(code: str, message_ar: str, message_en: str) -> dict:
    """The backend's uniform error shape, so the app parses gate
    rejections exactly like backend rejections. The code is
    deliberately NOT ``UNAUTHORIZED``: that code tells the app the
    device token was rejected and triggers a re-registration, which
    cannot fix a wrong trial key."""
    return {"detail": {"code": code, "message_ar": message_ar,
                       "message_en": message_en}}


class TrialGateMiddleware:
    """X-API-Key gate in front of the whole backend, checked before
    the request body is read (the inner app never sees an ungated
    request, so no upload is spooled for a wrong key). Failed auth is
    rate limited per client and globally; the comparison is
    constant-time on bytes, so non-ASCII keys cannot raise."""

    def __init__(self, app, *, api_key: str,
                 auth_fail_per_min: int | None = None):
        self.app = app
        self._key = api_key.encode()
        per_min = (
            auth_fail_per_min
            if auth_fail_per_min is not None
            else _env_int("MUAALEM_RATE_AUTH_FAIL_PER_MIN", 10, 1, 600)
        )
        self.auth_fail_limiter = TokenBucketLimiter(per_min)
        self.auth_fail_global = TokenBucketLimiter(per_min * 30)

    def _key_ok(self, scope) -> bool:
        for name, value in scope.get("headers", []):
            if name == b"x-api-key":
                return len(value) <= 512 and secrets.compare_digest(
                    value, self._key)
        return False

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        if self._key_ok(scope):
            await self.app(scope, receive, send)
            return
        client = _client_id(scope)
        ok_client, retry_client = self.auth_fail_limiter.allow(client)
        ok_global, retry_global = self.auth_fail_global.allow("global")
        if not (ok_client and ok_global):
            retry = max(1, math.ceil(max(retry_client, retry_global)))
            await _send_json(
                send, 429,
                _error_envelope(
                    "TRIAL_RATE_LIMITED",
                    "محاولات كثيرة بمفتاح غير صحيح؛ انتظر قليلًا ثم أعد المحاولة.",
                    "Too many attempts with a wrong key; wait a little "
                    "and try again.",
                ),
                [(b"retry-after", str(retry).encode()),
                 (b"connection", b"close")],
            )
            return
        await _send_json(
            send, 401,
            _error_envelope(
                "TRIAL_KEY_REJECTED",
                "رفض خادم التجربة المفتاح. تأكد أنك نسخت مفتاح جلسة "
                "Kaggle الحالية نفسها؛ كل جلسة جديدة لها عنوان ومفتاح جديدان.",
                "The trial server rejected the key. Make sure you copied "
                "the key from the current Kaggle session; each new "
                "session has a new address and key.",
            ),
            [(b"connection", b"close")],
        )


class SecurityHeadersMiddleware:
    """Security headers on every response, including gate errors.
    The backend sets its own; this fills any gap on gate responses."""

    _HEADERS = [
        (b"x-content-type-options", b"nosniff"),
        (b"x-frame-options", b"DENY"),
        (b"referrer-policy", b"no-referrer"),
        (b"cache-control", b"no-store"),
        (b"content-security-policy",
         b"default-src 'none'; frame-ancestors 'none'"),
        (b"cross-origin-resource-policy", b"same-origin"),
        (b"permissions-policy",
         b"camera=(), microphone=(), geolocation()"),
    ]

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        async def send_with_headers(message):
            if message["type"] == "http.response.start":
                headers = [(k, v) for k, v in message.get("headers", [])
                           if k.lower() != b"server"]
                present = {k.lower() for k, _ in headers}
                headers.extend(h for h in self._HEADERS
                               if h[0] not in present)
                message = {**message, "headers": headers}
            await send(message)

        await self.app(scope, receive, send_with_headers)


def build_app(backend_dir: Path | None = None, *,
              api_key: str | None = None,
              auth_fail_per_min: int | None = None):
    """The real backend app, gated. Imported lazily: backend code and
    fastapi only exist after ensure_deps()/resolve_backend_dir()."""
    backend_dir = backend_dir or resolve_backend_dir()
    configure_backend_env(backend_dir)
    sys.path.insert(0, str(backend_dir))
    # A stale `app` package from another checkout must not shadow the
    # resolved backend (notebook re-runs in one kernel).
    for name in [n for n in sys.modules
                 if n == "app" or n.startswith("app.")]:
        module_file = getattr(sys.modules[name], "__file__", "") or ""
        if not module_file.startswith(str(backend_dir)):
            del sys.modules[name]
    from app.config import Settings
    from app.main import create_app

    backend_app = create_app(Settings.from_env())
    gated = TrialGateMiddleware(
        backend_app,
        api_key=api_key if api_key is not None else API_KEY,
        auth_fail_per_min=auth_fail_per_min,
    )
    return SecurityHeadersMiddleware(gated)


# ---------------------------------------------------------------- tunnel
def _cloudflared_ok(path: Path) -> bool:
    if not (path.is_file() and os.access(path, os.X_OK)
            and path.stat().st_size >= 1024 * 1024):
        return False
    try:
        result = subprocess.run([str(path), "--version"],
                                capture_output=True, timeout=10)
        return result.returncode == 0
    except Exception:  # noqa: BLE001
        return False


def ensure_cloudflared() -> str:
    """Download the cloudflared binary (free quick tunnel, no account).

    The download is atomic (temp file + os.replace) so an interrupted
    download can never leave a partial binary that later runs reuse,
    and the result must actually execute --version before use.
    Residual risk, documented: the binary is fetched as GitHub
    'latest' over HTTPS without a pinned checksum (Cloudflare does
    not publish per-file checksums for these assets); acceptable for
    a temporary dev tunnel, not for production."""
    arch = {"x86_64": "amd64", "aarch64": "arm64", "arm64": "arm64"}.get(
        platform.machine()
    )
    if arch is None:
        raise RuntimeError(f"unsupported architecture: {platform.machine()}")
    dest = _working_dir() / "cloudflared"
    if _cloudflared_ok(dest):
        return str(dest)
    url = (
        "https://github.com/cloudflare/cloudflared/releases/latest/"
        f"download/cloudflared-linux-{arch}"
    )
    log("Downloading cloudflared from", url)
    tmp = dest.with_name(dest.name + ".download")
    try:
        written = 0
        with urllib.request.urlopen(url, timeout=60) as resp, \
                open(tmp, "wb") as fh:
            while True:
                chunk = resp.read(1024 * 1024)
                if not chunk:
                    break
                written += len(chunk)
                if written > 128 * 1024 * 1024:
                    raise RuntimeError("cloudflared download too large")
                fh.write(chunk)
        tmp.chmod(0o700)
        os.replace(tmp, dest)
    finally:
        tmp.unlink(missing_ok=True)
    if not _cloudflared_ok(dest):
        dest.unlink(missing_ok=True)
        raise RuntimeError("downloaded cloudflared failed verification")
    return str(dest)


def start_tunnel(port: int) -> tuple[subprocess.Popen, str | None]:
    """Start Cloudflare quick tunnel; return (process, public_url)."""
    binary = ensure_cloudflared()
    proc = subprocess.Popen(
        [binary, "tunnel", "--url", f"http://127.0.0.1:{port}",
         "--no-autoupdate"],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )
    url_holder: dict[str, str] = {}

    def reader():
        assert proc.stdout is not None
        for line in proc.stdout:
            line = line.rstrip()
            if line:
                log("[cloudflared]", line)
            match = re.search(r"https://[a-z0-9-]+\.trycloudflare\.com", line)
            if match:
                url_holder["url"] = match.group(0)

    threading.Thread(target=reader, daemon=True).start()
    deadline = time.time() + 90
    while time.time() < deadline and "url" not in url_holder:
        if proc.poll() is not None:
            break
        time.sleep(0.5)
    return proc, url_holder.get("url")


def _local_get(port: int, path: str, api_key: str, timeout: float = 3):
    request = urllib.request.Request(
        f"http://127.0.0.1:{port}{path}",
        headers={"X-API-Key": api_key},
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read().decode() or "{}")
    except urllib.error.HTTPError as exc:
        # /ready answers 503 while warming/failed; the body still
        # carries warmup_state, which the watcher needs.
        try:
            return exc.code, json.loads(exc.read().decode() or "{}")
        except Exception:  # noqa: BLE001
            return exc.code, {}


def wait_for_health(port: int, api_key: str, timeout: float = 120) -> bool:
    """Liveness only: /health answers while the model still loads.
    Readiness is watched separately so the banner (URL + key) can be
    copied while weights download; the app's connection test reports
    'model still loading' honestly in the meantime."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            status, _body = _local_get(port, "/health", api_key)
            if status == 200:
                return True
        except Exception:  # noqa: BLE001
            time.sleep(1)
    return False


def watch_readiness(port: int, api_key: str, stop: threading.Event):
    """Log once when warmup finishes (or fails), so the notebook
    output says plainly when analysis will actually run."""
    while not stop.is_set():
        try:
            status, body = _local_get(port, "/ready", api_key)
            if status == 200 and body.get("model_ready"):
                compute = body.get("compute") or {}
                log(
                    "MODEL READY: backend=%s fake=%s device=%s dtype=%s. "
                    "Analysis is live through the tunnel."
                    % (
                        body.get("model_backend"),
                        body.get("is_fake_model"),
                        compute.get("device"),
                        compute.get("dtype"),
                    )
                )
                return
            if body.get("warmup_state") == "failed":
                log("MODEL WARMUP FAILED: /ready reports warmup_state="
                    "failed; analysis will refuse with MODEL_NOT_READY. "
                    "Check the log above, fix the cause, restart the "
                    "session.")
                return
        except Exception:  # noqa: BLE001
            pass
        stop.wait(5)


def print_banner(public_url: str | None, api_key: str):
    """Print the connection banner. The API key appears exactly once;
    curl examples use a placeholder so the key is not repeated into
    notebook outputs/logs."""
    print("\n" + "=" * 64, flush=True)
    if FAKE_MODEL:
        print("WARNING: FAKE MODEL MODE (MUAALEM_TUNNEL_FAKE_MODEL=1). "
              "Results are labelled is_fake=true and say nothing about "
              "recitation. Local contract test only.", flush=True)
    if public_url:
        print("PUBLIC TRIAL API URL:", public_url, flush=True)
    else:
        print("WARNING: tunnel URL not detected yet; watch "
              "[cloudflared] lines above for the trycloudflare URL.",
              flush=True)
    print("API KEY (X-API-Key header):", api_key, flush=True)
    print("In the app: drawer -> «إعدادات تجربة التحليل» -> paste the "
          "URL and key -> save -> «اختبار الاتصال», then analyze from "
          "tasmee. The model may still be loading; the connection "
          "test says so until MODEL READY appears here.", flush=True)
    print("Backend contract: GET /health, GET /ready, "
          "POST /v1/devices/register, POST /v1/analyze (202 job), "
          "GET /v1/jobs/{id}. Hafs only.", flush=True)
    if public_url:
        print(
            "Example (replace YOUR_API_KEY with the key above):\n"
            f'  curl -H "X-API-Key: YOUR_API_KEY" {public_url}/health\n'
            f'  curl -X POST -H "X-API-Key: YOUR_API_KEY" '
            f"{public_url}/v1/devices/register\n"
            "  # then POST /v1/analyze with BOTH headers:\n"
            '  #   -H "X-API-Key: YOUR_API_KEY" '
            '-H "Authorization: Bearer DEVICE_TOKEN"\n'
            "  #   -F file=@recitation.wav -F surah=1 "
            "-F ayah_start=1 -F ayah_end=7 -F riwaya=hafs",
            flush=True,
        )
    print("TEMPORARY: this URL/key die when the Kaggle session ends "
          "(max 12h, idle timeout, or GPU quota). Trial/dev only, "
          "never production. Close the session when done so the "
          "weekly GPU quota is not burned.", flush=True)
    print("=" * 64 + "\n", flush=True)


def main():
    ensure_deps()
    backend_dir = resolve_backend_dir()
    app = build_app(backend_dir, api_key=API_KEY)

    import uvicorn

    server = uvicorn.Server(
        uvicorn.Config(
            app,
            host="127.0.0.1",  # localhost only; ingress is cloudflared
            port=PORT,
            log_level="info",
            access_log=False,  # job ids/tokens stay out of access logs
            server_header=False,
            limit_concurrency=32,
            timeout_keep_alive=5,
            proxy_headers=False,  # backend does its own trusted-proxy walk
        )
    )
    thread = threading.Thread(target=server.run, daemon=True)
    thread.start()
    if not wait_for_health(PORT, API_KEY):
        raise RuntimeError("local backend did not become healthy; see log above")
    log(f"Local backend healthy on http://127.0.0.1:{PORT} "
        "(model warmup continues in the background)")

    stop = threading.Event()
    threading.Thread(
        target=watch_readiness, args=(PORT, API_KEY, stop), daemon=True
    ).start()

    tunnel_proc, public_url = start_tunnel(PORT)
    print_banner(public_url, API_KEY)

    # Keep the session alive until the user stops the cell/session.
    # Tunnel restarts use exponential backoff and never re-print the key.
    restart_delay = 15
    try:
        while True:
            if not thread.is_alive():
                raise RuntimeError("backend server thread died; see log above")
            if tunnel_proc.poll() is not None:
                log("WARNING: cloudflared exited; tunnel is down. "
                    f"Restarting in {restart_delay}s for a new URL "
                    "(API key unchanged; see banner above).")
                time.sleep(restart_delay)
                restart_delay = min(restart_delay * 2, 300)
                tunnel_proc, public_url = start_tunnel(PORT)
                if public_url:
                    log("NEW PUBLIC TRIAL API URL:", public_url)
                    restart_delay = 15
            time.sleep(15)
    except KeyboardInterrupt:
        log("Stopping trial API tunnel.")
    finally:
        stop.set()
        if tunnel_proc.poll() is None:
            tunnel_proc.terminate()
        server.should_exit = True


if __name__ == "__main__":
    main()
