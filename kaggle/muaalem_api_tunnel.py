#!/usr/bin/env python3
"""Temporary dev API for Quran Muaalem inside a Kaggle session.

Loads obadx/muaalem-model-v3_2 on GPU (float16 on T4) and serves a small
FastAPI app:

    GET  /health    -> status, device, dtype (no auth, rate-limited)
    POST /analyze   -> multipart: file=<audio>, surah, ayah_start,
                       ayah_end, riwaya=hafs; header X-API-Key required.
                       Returns model errors as JSON.

Every other route (including FastAPI docs/OpenAPI, which are disabled)
requires the API key. Then opens a free Cloudflare quick tunnel
(cloudflared, no account), prints the public URL and the API key
(exactly once), and keeps the session alive.

TEMPORARY BY DESIGN: the tunnel URL is random per run and dies the
moment the Kaggle session ends (12 h max, idle timeout, or quota).
This is a development bridge only, never production hosting, and using
Kaggle as a permanent server would violate its terms. Audio is decoded
in memory and never stored; the multipart spool file is closed (and so
deleted) in a finally block on every path.

Hardening (dev tunnel is still a public URL while it lives):
  - auth checked in ASGI middleware before the request body is read,
    constant-time byte comparison, failed-auth rate limiting;
  - token-bucket rate limits per client and globally (429);
  - request-body byte cap enforced while streaming, before multipart
    parsing can spool an unbounded upload to disk (413);
  - strict input validation: surah/ayah against the real ayah counts,
    capped ayah range, Hafs only, audio magic-byte sniffing (zip and
    other non-audio containers rejected before ffmpeg runs);
  - decoded-audio caps: ffmpeg -t + output bound, duration/silence/
    finiteness checks, bounded inference concurrency with queue
    timeout (503 when busy instead of unbounded queueing);
  - generic client errors with an error id; tracebacks and internal
    details stay in the server log only;
  - security headers on every response, no CORS unless an explicit
    origin allowlist is configured, docs/OpenAPI disabled;
  - the API key is printed exactly once (banner), never in the curl
    example or tunnel-restart logs.
"""
# NOTE: no `from __future__ import annotations` here. FastAPI/pydantic
# must resolve the endpoint annotations (UploadFile etc., imported
# locally in build_app after ensure_deps installs fastapi) at runtime;
# stringified annotations cannot see those locals and every /analyze
# request fails with a pydantic "not fully defined" error.
import io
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
import traceback
import urllib.request
import wave as wavemod
from dataclasses import asdict, is_dataclass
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


def _load_api_key() -> str:
    env_key = os.environ.get("MUAALEM_API_KEY", "")
    if env_key and len(env_key) >= 16:
        return env_key
    if env_key:
        log("WARNING: MUAALEM_API_KEY is too short (<16 chars); "
            "generating a random key instead.")
    return secrets.token_urlsafe(32)


API_KEY = _load_api_key()
SR = 16000
MAX_UPLOAD_BYTES = 25 * 1024 * 1024
MAX_AUDIO_SECONDS = 180
MIN_AUDIO_SECONDS = 0.3
MAX_AYAHS_PER_REQUEST = _env_int("MUAALEM_MAX_AYAHS", 60, 1, 286)
MAX_CONCURRENT_ANALYZE = _env_int("MUAALEM_MAX_CONCURRENT", 2, 1, 8)
QUEUE_TIMEOUT_SECONDS = _env_int("MUAALEM_QUEUE_TIMEOUT", 10, 1, 120)
FFMPEG_TIMEOUT_SECONDS = 30
MAX_ERRORS_RETURNED = 1000
# Multipart framing overhead allowed on top of the file cap.
BODY_OVERHEAD_BYTES = 128 * 1024

# Ayah counts per surah (standard Kufan counting, basmala excluded).
AYAH_COUNTS = (
    7, 286, 200, 176, 120, 165, 206, 75, 129, 109,
    123, 111, 43, 52, 99, 128, 111, 110, 98, 135,
    112, 78, 118, 64, 77, 227, 93, 88, 69, 60,
    34, 30, 73, 54, 45, 83, 182, 88, 75, 85,
    54, 53, 89, 59, 37, 35, 38, 29, 18, 45,
    60, 49, 62, 55, 78, 96, 29, 22, 24, 13,
    14, 11, 11, 18, 12, 12, 30, 52, 52, 44,
    28, 28, 20, 56, 40, 31, 50, 40, 46, 42,
    29, 19, 36, 25, 22, 17, 19, 26, 30, 20,
    15, 21, 11, 8, 8, 19, 5, 8, 8, 11,
    11, 8, 3, 9, 5, 4, 7, 3, 6, 3,
    5, 4, 5, 6,
)
assert len(AYAH_COUNTS) == 114 and sum(AYAH_COUNTS) == 6236

AI_ADVISORY_AR = (
    "هذا المعلّم القرآني نموذج ذكاء اصطناعي قد يخطئ؛ فهو للإعانة فقط "
    "ولا يُعتمد عليه، وليس بديلاً عن معلّمٍ مُتقِنٍ مُجاز؛ لأنّ القرآن "
    "لا يُؤخذ إلا بالمشافهة."
)
AI_ADVISORY_EN = (
    "This Quranic Teacher is an artificial-intelligence model that may "
    "make mistakes. It is intended for assistance only and must not be "
    "relied upon. It is not a replacement for a proficient, authorized "
    "teacher, because the Quran is only received through oral "
    "transmission (mushafahah)."
)


# ---------------------------------------------------------------- deps
# Same pinned sets as benchmark_muaalem.py (measured on Kaggle
# 2026-12-18): quran-muaalem declares only lower bounds, so unpinned
# pip pulled transformers 5.20.2, which broke AutoFeatureExtractor /
# GenerationMixin imports and the model never loaded. torch is NOT
# reinstalled: Kaggle's CUDA build already satisfies >=2.7.0.
API_DEPS = ["fastapi>=0.110,<1.0", "uvicorn>=0.29,<1.0",
            "python-multipart>=0.0.9"]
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
    if "transformers" in sys.modules:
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


# ---------------------------------------------------------------- model
def pick_device_dtype():
    """GPU float16 on pre-Ampere (T4, Kaggle), bfloat16 on Ampere+,
    float32 on CPU. Measured 2026-12-18: bfloat16 on T4 died in
    LayerNorm ('expected scalar type Float but found BFloat16')."""
    import torch

    if not torch.cuda.is_available():
        log("WARNING: no GPU visible; falling back to CPU (slow). "
            "Enable Settings > Accelerator > GPU T4 x2 and Internet.")
        return "cpu", torch.float32
    override = os.environ.get("MUAALEM_GPU_DTYPE", "").strip().lower()
    if override in ("float16", "fp16", "half"):
        return "cuda", torch.float16
    if override in ("bfloat16", "bf16"):
        return "cuda", torch.bfloat16
    if override in ("float32", "fp32"):
        return "cuda", torch.float32
    major, _minor = torch.cuda.get_device_capability(0)
    return "cuda", (torch.bfloat16 if major >= 8 else torch.float16)


class Engine:
    """Resident model + Hafs reference phonetizer. One inference at a
    time (single GPU); extra requests queue on the lock. The API layer
    additionally bounds how many requests may wait (see build_app)."""

    def __init__(self):
        self.device = "cpu"
        self.dtype_name = "float32"
        self.model = None
        self.load_seconds = None
        self.lock = threading.Lock()

    def load(self):
        import torch
        from quran_muaalem import Muaalem

        self.device, dtype = pick_device_dtype()
        self.dtype_name = str(dtype).replace("torch.", "")
        log(f"Loading {MODEL_ID} on {self.device} ({self.dtype_name}) ...")
        t0 = time.perf_counter()
        try:
            self.model = Muaalem(
                model_name_or_path=MODEL_ID, device=self.device, dtype=dtype
            )
        except Exception as exc:  # noqa: BLE001
            if self.device != "cuda" or dtype == torch.float32:
                raise
            log(f"GPU load failed in {self.dtype_name} ({exc!r}); "
                "retrying float32.")
            self.dtype_name = "float32"
            self.model = Muaalem(
                model_name_or_path=MODEL_ID, device=self.device,
                dtype=torch.float32,
            )
        self.load_seconds = round(time.perf_counter() - t0, 2)
        log(f"Model loaded in {self.load_seconds}s "
            f"({self.device}, {self.dtype_name}).")

    def analyze(self, wave, surah: int, ayah_start: int, ayah_end: int) -> dict:
        from quran_transcript import (
            Aya,
            MoshafAttributes,
            explain_error,
            quran_phonetizer,
        )

        uthmani = " ".join(
            Aya(sura_idx=surah, aya_idx=ayah).get().uthmani
            for ayah in range(ayah_start, ayah_end + 1)
        )
        moshaf = MoshafAttributes(
            rewaya="hafs",
            madd_monfasel_len=2,
            madd_mottasel_len=4,
            madd_mottasel_waqf=4,
            madd_aared_len=2,
        )
        reference = quran_phonetizer(
            uthmani, moshaf, remove_spaces=True, sura_idx=surah
        )
        with self.lock:
            t0 = time.perf_counter()
            outs = self.model([wave], [reference], sampling_rate=SR)
            latency_ms = round((time.perf_counter() - t0) * 1000)
        if not outs:
            raise RuntimeError("model returned no output")
        out = outs[0]
        errors = explain_error(
            uthmani, reference.phonemes, out.phonemes.text, reference.mappings
        )
        error_dicts = [
            json_safe(asdict(e) if is_dataclass(e) else dict(e))
            for e in (errors or [])
        ]
        result = {
            "latency_ms": latency_ms,
            "predicted_phonemes": out.phonemes.text,
            "reference_phonemes": reference.phonemes,
            "errors": error_dicts[:MAX_ERRORS_RETURNED],
            "error_count": len(error_dicts),
            "sifat_count": len(out.sifat or []),
        }
        if len(error_dicts) > MAX_ERRORS_RETURNED:
            result["errors_truncated"] = True
        return result


def json_safe(value):
    """Recursively convert dataclasses/dicts/lists/objects to JSON-safe.
    Unknown objects become a type name only, never a repr (a repr could
    carry memory addresses or filesystem paths into the response)."""
    if value is None or isinstance(value, (str, int, float, bool)):
        return value
    if is_dataclass(value):
        return json_safe(asdict(value))
    if isinstance(value, dict):
        return {str(k): json_safe(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [json_safe(v) for v in value]
    return type(value).__name__


# ---------------------------------------------------------------- audio
_ASF_GUID = bytes.fromhex("3026b2758e66cf11a6d900aa0062ce6c")


def sniff_audio_format(data: bytes) -> str | None:
    """Identify audio containers by magic bytes. Anything else (zip,
    gzip, PDF, executables, plain text, ...) returns None and is
    rejected before ffmpeg ever sees it, so archive/decompression
    payloads cannot reach the decoder. The client-supplied filename
    and Content-Type are never trusted."""
    if len(data) < 4:
        return None
    head = data[:16]
    if head[:4] == b"RIFF" and head[8:12] == b"WAVE":
        return "wav"
    if head[:3] == b"ID3" or head[:2] in (b"\xff\xfb", b"\xff\xf3", b"\xff\xf2"):
        return "mp3"
    if head[:2] in (b"\xff\xf1", b"\xff\xf9"):
        return "aac-adts"
    if head[:4] == b"OggS":
        return "ogg"
    if head[:4] == b"fLaC":
        return "flac"
    if head[4:8] == b"ftyp":
        return "mp4"  # m4a / mp4 / 3gp audio
    if head[:4] == b"\x1a\x45\xdf\xa3":
        return "webm"
    if head[:4] == b"FORM" and head[8:12] in (b"AIFF", b"AIFC"):
        return "aiff"
    if head[:4] == b"caff":
        return "caf"
    if head[:5] == b"#!AMR":
        return "amr"
    if head[:16] == _ASF_GUID:
        return "wma"
    return None


def decode_audio(data: bytes, max_seconds: int = MAX_AUDIO_SECONDS,
                 ffmpeg_bin: str = "ffmpeg"):
    """Decode uploaded audio to 16 kHz mono float32 numpy array.

    ffmpeg first (authoritative for wav/mp3/m4a/opus/...), with the
    decoded output hard-capped by -t so a small, highly compressed
    file cannot expand into unbounded PCM in memory; stdlib WAV
    fallback with linear resampling if ffmpeg is unavailable.
    Raises ValueError with a generic message on undecodable input;
    decoder diagnostics go to the server log only."""
    import numpy as np

    max_samples = (max_seconds + 1) * SR
    if shutil.which(ffmpeg_bin) or os.path.sep in ffmpeg_bin:
        try:
            proc = subprocess.Popen(
                [ffmpeg_bin, "-nostdin", "-v", "error", "-threads", "1",
                 "-i", "pipe:0", "-map", "0:a:0", "-vn", "-sn", "-dn",
                 "-ac", "1", "-ar", str(SR), "-t", str(max_seconds + 1),
                 "-f", "f32le", "pipe:1"],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            try:
                stdout, stderr = proc.communicate(
                    input=data, timeout=FFMPEG_TIMEOUT_SECONDS
                )
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.communicate()
                raise ValueError("audio decoding timed out") from None
            if proc.returncode == 0 and stdout:
                wave = np.frombuffer(stdout, dtype=np.float32).copy()
                return wave[:max_samples]
            log("ffmpeg decode failed:",
                stderr.decode("utf-8", "replace")[:300])
        except ValueError:
            raise
        except Exception as exc:  # noqa: BLE001
            # ffmpeg missing/unrunnable: fall through to the WAV path.
            log("ffmpeg unavailable, trying wav fallback:", repr(exc))

    if sniff_audio_format(data) != "wav":
        raise ValueError("could not decode audio")
    try:
        with wavemod.open(io.BytesIO(data)) as wf:
            rate, channels, width = (
                wf.getframerate(), wf.getnchannels(), wf.getsampwidth()
            )
            if not (4000 <= rate <= 192000) or not (1 <= channels <= 8):
                raise ValueError("unsupported wav parameters")
            # Read at most max_seconds+1 of audio, however long the
            # header claims the file is.
            frames = wf.readframes(min(wf.getnframes(), (max_seconds + 1) * rate))
        if width == 1:  # 8-bit WAV is unsigned
            audio = (np.frombuffer(frames, dtype=np.uint8).astype("float32")
                     - 128.0) / 128.0
        elif width == 2:
            audio = (np.frombuffer(frames, dtype="<i2").astype("float32")
                     / 32768.0)
        elif width == 3:  # 24-bit little-endian
            raw = np.frombuffer(frames, dtype=np.uint8).reshape(-1, 3)
            vals = (raw[:, 0].astype("int32") | (raw[:, 1].astype("int32") << 8)
                    | (raw[:, 2].astype("int32") << 16))
            vals = np.where(vals >= 1 << 23, vals - (1 << 24), vals)
            audio = vals.astype("float32") / float(1 << 23)
        elif width == 4:
            audio = (np.frombuffer(frames, dtype="<i4").astype("float32")
                     / float(1 << 31))
        else:
            raise ValueError("unsupported wav sample width")
        if channels > 1:
            usable = (len(audio) // channels) * channels
            audio = audio[:usable].reshape(-1, channels).mean(axis=1)
        if rate != SR and len(audio):
            n_out = int(round(len(audio) * SR / rate))
            audio = np.interp(
                np.linspace(0, len(audio) - 1, n_out),
                np.arange(len(audio)), audio,
            ).astype("float32")
        return audio[:max_samples]
    except ValueError:
        raise
    except Exception as exc:  # noqa: BLE001
        log("wav fallback decode error:", repr(exc))
        raise ValueError("could not decode audio") from None


# ---------------------------------------------------------------- guard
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
    """Client identity for rate limiting. The server binds 127.0.0.1
    only, so the sole ingress is cloudflared; Cloudflare's edge sets
    CF-Connecting-IP and overwrites any client-supplied value, which
    makes it usable here. X-Forwarded-For is not trusted. Falls back
    to the socket peer (local health checks, tests)."""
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


class _BodyTooLarge(Exception):
    pass


class GuardMiddleware:
    """Auth + rate limiting + streaming body cap, enforced before the
    app (and its multipart parser) sees the request:

    - GET/HEAD /health: no auth, generous per-client rate limit.
    - Everything else: X-API-Key required (constant-time compare on
      bytes, so non-ASCII keys cannot raise). Failures are rate
      limited per client and globally (429), otherwise 401.
    - POST /analyze: per-client and global rate limits, Content-Length
      pre-check, and a byte-counting receive wrapper so chunked or
      lying clients still cannot spool more than the cap to disk.
    """

    def __init__(self, app, *, api_key: str, max_body_bytes: int,
                 analyze_per_min: int, analyze_global_per_min: int,
                 auth_fail_per_min: int, health_per_min: int):
        self.app = app
        self._key = api_key.encode()
        self.max_body_bytes = max_body_bytes
        self.analyze_limiter = TokenBucketLimiter(analyze_per_min)
        self.analyze_global = TokenBucketLimiter(analyze_global_per_min)
        self.auth_fail_limiter = TokenBucketLimiter(auth_fail_per_min)
        self.auth_fail_global = TokenBucketLimiter(auth_fail_per_min * 30)
        self.health_limiter = TokenBucketLimiter(health_per_min)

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
        path, method = scope.get("path", ""), scope.get("method", "")
        client = _client_id(scope)

        if path == "/health" and method in ("GET", "HEAD"):
            ok, retry = self.health_limiter.allow(client)
            if not ok:
                await self._too_many(send, retry)
                return
            await self.app(scope, receive, send)
            return

        if not self._key_ok(scope):
            ok_client, retry_client = self.auth_fail_limiter.allow(client)
            ok_global, retry_global = self.auth_fail_global.allow("global")
            if not (ok_client and ok_global):
                await self._too_many(send, max(retry_client, retry_global))
            else:
                await _send_json(send, 401, {"detail": "invalid API key"},
                                 [(b"connection", b"close")])
            return

        if path == "/analyze" and method == "POST":
            for name, value in scope.get("headers", []):
                if name == b"content-length":
                    try:
                        declared = int(value)
                    except ValueError:
                        await _send_json(send, 400,
                                         {"detail": "invalid Content-Length"})
                        return
                    if declared > self.max_body_bytes:
                        await _send_json(
                            send, 413,
                            {"detail": "audio too large (25MB max)"},
                            [(b"connection", b"close")])
                        return
                    break
            ok_client, retry_client = self.analyze_limiter.allow(client)
            ok_global, retry_global = self.analyze_global.allow("global")
            if not (ok_client and ok_global):
                await self._too_many(send, max(retry_client, retry_global))
                return
            state = {"too_large": False}
            receive = self._capped_receive(receive, state)
            response_started = False
            swallowing = False

            async def tracking_send(message):
                nonlocal response_started, swallowing
                if swallowing:
                    return  # drop the app's parse-error response
                if (state["too_large"]
                        and message["type"] == "http.response.start"):
                    # Starlette's multipart parser converts a receive
                    # failure into a generic 400; the real cause is the
                    # body cap, so answer 413 instead.
                    swallowing = True
                    response_started = True
                    await _send_json(
                        send, 413,
                        {"detail": "audio too large (25MB max)"},
                        [(b"connection", b"close")])
                    return
                if message["type"] == "http.response.start":
                    response_started = True
                await send(message)

            try:
                await self.app(scope, receive, tracking_send)
            except _BodyTooLarge:
                if response_started:
                    raise
                await _send_json(send, 413,
                                 {"detail": "audio too large (25MB max)"},
                                 [(b"connection", b"close")])
            return

        await self.app(scope, receive, send)

    async def _too_many(self, send, retry_after: float):
        await _send_json(
            send, 429, {"detail": "rate limit exceeded; retry later"},
            [(b"retry-after", str(max(1, math.ceil(retry_after))).encode()),
             (b"connection", b"close")])

    def _capped_receive(self, receive, state: dict):
        seen = 0

        async def capped():
            nonlocal seen
            message = await receive()
            if message["type"] == "http.request":
                seen += len(message.get("body", b""))
                if seen > self.max_body_bytes:
                    state["too_large"] = True
                    raise _BodyTooLarge
            return message

        return capped


class SecurityHeadersMiddleware:
    """Security headers on every response, including guard errors."""

    _HEADERS = [
        (b"x-content-type-options", b"nosniff"),
        (b"x-frame-options", b"DENY"),
        (b"referrer-policy", b"no-referrer"),
        (b"cache-control", b"no-store"),
        (b"content-security-policy",
         b"default-src 'none'; frame-ancestors 'none'"),
        (b"cross-origin-resource-policy", b"same-origin"),
        (b"permissions-policy",
         b"camera=(), microphone=(), geolocation=()"),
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


# ---------------------------------------------------------------- API
def _cors_origins_from_env() -> list[str]:
    raw = os.environ.get("MUAALEM_CORS_ORIGINS", "").strip()
    if not raw:
        return []
    origins = [o.strip() for o in raw.split(",") if o.strip()]
    if "*" in origins or any(
            not o.startswith(("http://", "https://")) for o in origins):
        log("WARNING: ignoring MUAALEM_CORS_ORIGINS (wildcard or "
            "malformed origin); CORS stays disabled.")
        return []
    return origins


def build_app(engine, *, api_key: str | None = None,
              max_upload_bytes: int = MAX_UPLOAD_BYTES,
              max_audio_seconds: int = MAX_AUDIO_SECONDS,
              max_ayahs: int = MAX_AYAHS_PER_REQUEST,
              max_concurrent: int = MAX_CONCURRENT_ANALYZE,
              queue_timeout: float = QUEUE_TIMEOUT_SECONDS,
              analyze_per_min: int | None = None,
              analyze_global_per_min: int | None = None,
              auth_fail_per_min: int | None = None,
              health_per_min: int | None = None,
              cors_origins: list[str] | None = None):
    from fastapi import (FastAPI, File, Form, Header, HTTPException,
                         Request, UploadFile)
    from fastapi.exceptions import RequestValidationError
    from fastapi.middleware.cors import CORSMiddleware
    from fastapi.responses import JSONResponse
    from starlette.exceptions import HTTPException as StarletteHTTPException

    key = api_key if api_key is not None else API_KEY
    # Docs/OpenAPI disabled: no unauthenticated route inventory.
    app = FastAPI(title="Isghaa Muaalem dev API (temporary Kaggle tunnel)",
                  docs_url=None, redoc_url=None, openapi_url=None)
    slots = threading.BoundedSemaphore(max_concurrent)

    @app.exception_handler(RequestValidationError)
    async def _validation_handler(_request: Request, _exc):
        # Never echo submitted values back (FastAPI's default includes
        # the offending input in the response body).
        return JSONResponse(status_code=422,
                            content={"detail": "invalid request parameters"})

    @app.exception_handler(StarletteHTTPException)
    async def _http_handler(_request: Request, exc):
        detail = exc.detail if isinstance(exc.detail, str) else "error"
        if exc.status_code == 404:
            detail = "not found"
        elif exc.status_code == 405:
            detail = "method not allowed"
        return JSONResponse(status_code=exc.status_code,
                            content={"detail": detail},
                            headers=getattr(exc, "headers", None))

    @app.get("/health")
    def health():
        return {
            "ok": True,
            "ready": getattr(engine, "model", None) is not None,
            "model": MODEL_ID,
            "device": engine.device,
            "dtype": engine.dtype_name,
            "load_seconds": engine.load_seconds,
            "temporary": True,
            "note": "Dev tunnel inside a Kaggle session; dies with it.",
        }

    @app.post("/analyze")
    def analyze(
        file: UploadFile = File(...),
        surah: int = Form(...),
        ayah_start: int = Form(...),
        ayah_end: int = Form(...),
        riwaya: str = Form("hafs"),
        x_api_key: str | None = Header(default=None),
    ):
        try:
            return _analyze(file, surah, ayah_start, ayah_end, riwaya,
                            x_api_key)
        finally:
            # Close the multipart spool file on every path (success,
            # validation error, auth failure) so any on-disk temp copy
            # of the audio is deleted immediately, never left to GC.
            try:
                file.file.close()
            except Exception:  # noqa: BLE001
                pass

    def _analyze(file, surah, ayah_start, ayah_end, riwaya, x_api_key):
        # Defense in depth: the guard middleware already authenticated
        # before the body was read; re-check here in case the app is
        # ever mounted without it.
        if (not x_api_key
                or not secrets.compare_digest(x_api_key.encode(),
                                              key.encode())):
            raise HTTPException(status_code=401, detail="invalid API key")
        if riwaya.strip().lower() != "hafs":
            raise HTTPException(
                status_code=422,
                detail="AI correction supports Hafs only for now",
            )
        if not 1 <= surah <= 114:
            raise HTTPException(status_code=422, detail="invalid surah")
        if not 1 <= ayah_start <= ayah_end <= AYAH_COUNTS[surah - 1]:
            raise HTTPException(
                status_code=422,
                detail=f"invalid ayah range for surah {surah} "
                       f"(1..{AYAH_COUNTS[surah - 1]})",
            )
        if ayah_end - ayah_start + 1 > max_ayahs:
            raise HTTPException(
                status_code=422,
                detail=f"too many ayahs in one request (max {max_ayahs}); "
                       "split the recitation into shorter segments",
            )
        try:
            # Chunked read with a hard cap; the filename and declared
            # content type are ignored entirely.
            chunks, total = [], 0
            while True:
                chunk = file.file.read(1024 * 1024)
                if not chunk:
                    break
                total += len(chunk)
                if total > max_upload_bytes:
                    raise HTTPException(
                        status_code=413,
                        detail="audio too large (25MB max)")
                chunks.append(chunk)
            data = b"".join(chunks)
            if not data:
                raise HTTPException(status_code=422,
                                    detail="empty audio upload")
            if sniff_audio_format(data) is None:
                raise HTTPException(
                    status_code=422,
                    detail="unsupported or invalid audio format")
            try:
                wave = decode_audio(data, max_seconds=max_audio_seconds)
            except ValueError as exc:
                raise HTTPException(status_code=422, detail=str(exc)) from None
            finally:
                data = b""  # drop the upload; nothing is stored
            seconds = len(wave) / SR
            if seconds < MIN_AUDIO_SECONDS:
                raise HTTPException(status_code=422, detail="audio too short")
            if seconds > max_audio_seconds:
                raise HTTPException(
                    status_code=422,
                    detail=f"audio too long (max {max_audio_seconds}s); "
                           "send shorter segments split at pauses",
                )
            import numpy as np

            if not np.isfinite(wave).all():
                raise HTTPException(status_code=422,
                                    detail="invalid audio samples")
            if float(abs(wave).max(initial=0.0)) < 1e-4:
                raise HTTPException(status_code=422,
                                    detail="audio is silent")
            wave = np.clip(wave, -1.0, 1.0)
            if not slots.acquire(timeout=queue_timeout):
                raise HTTPException(
                    status_code=503,
                    detail="analysis busy; retry shortly",
                    headers={"Retry-After": "5"},
                )
            try:
                result = engine.analyze(wave, surah, ayah_start, ayah_end)
            finally:
                slots.release()
        except HTTPException:
            raise
        except Exception:  # noqa: BLE001
            # Full traceback to the server log only; the client gets a
            # generic message plus an id to quote when reporting.
            error_id = secrets.token_hex(4)
            log(f"analyze failed (error_id={error_id}):")
            traceback.print_exc()
            raise HTTPException(
                status_code=500,
                detail=f"model analysis failed (error_id={error_id})",
            ) from None
        return {
            "ok": True,
            "model": MODEL_ID,
            "device": engine.device,
            "dtype": engine.dtype_name,
            "surah": surah,
            "ayah_start": ayah_start,
            "ayah_end": ayah_end,
            "riwaya": "hafs",
            "audio_seconds": round(seconds, 2),
            **result,
            "advisory_ar": AI_ADVISORY_AR,
            "advisory_en": AI_ADVISORY_EN,
        }

    # Middleware order: last added is outermost. Guard first (innermost
    # of the three), then security headers wrap its error responses,
    # then CORS (only if an explicit allowlist is configured) so
    # preflight requests are answered before auth.
    app.add_middleware(
        GuardMiddleware,
        api_key=key,
        max_body_bytes=max_upload_bytes + BODY_OVERHEAD_BYTES,
        analyze_per_min=(analyze_per_min if analyze_per_min is not None
                         else _env_int("MUAALEM_RATE_ANALYZE_PER_MIN",
                                       20, 1, 600)),
        analyze_global_per_min=(
            analyze_global_per_min if analyze_global_per_min is not None
            else _env_int("MUAALEM_RATE_ANALYZE_GLOBAL_PER_MIN", 60, 1, 3600)),
        auth_fail_per_min=(auth_fail_per_min if auth_fail_per_min is not None
                           else _env_int("MUAALEM_RATE_AUTH_FAIL_PER_MIN",
                                         10, 1, 600)),
        health_per_min=(health_per_min if health_per_min is not None
                        else _env_int("MUAALEM_RATE_HEALTH_PER_MIN",
                                      120, 1, 3600)),
    )
    app.add_middleware(SecurityHeadersMiddleware)
    origins = cors_origins if cors_origins is not None else _cors_origins_from_env()
    if origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=origins,
            allow_credentials=False,
            allow_methods=["GET", "POST"],
            allow_headers=["X-API-Key", "Content-Type"],
        )
    return app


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
    dest = Path("/kaggle/working/cloudflared")
    if not dest.parent.is_dir():
        dest = Path("cloudflared")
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


def wait_for_health(port: int, timeout: float = 60) -> bool:
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(
                f"http://127.0.0.1:{port}/health", timeout=3
            ) as resp:
                if resp.status == 200:
                    return True
        except Exception:  # noqa: BLE001
            time.sleep(1)
    return False


def print_banner(public_url: str | None, api_key: str):
    """Print the connection banner. The API key appears exactly once;
    the curl example uses a placeholder so the key is not repeated
    into notebook outputs/logs."""
    print("\n" + "=" * 64, flush=True)
    if public_url:
        print("PUBLIC DEV API URL:", public_url, flush=True)
    else:
        print("WARNING: tunnel URL not detected yet; watch "
              "[cloudflared] lines above for the trycloudflare URL.",
              flush=True)
    print("API KEY (X-API-Key header):", api_key, flush=True)
    print("Health:  GET  /health", flush=True)
    print("Analyze: POST /analyze  multipart file + surah + ayah_start "
          "+ ayah_end", flush=True)
    if public_url:
        print(
            "Example (replace YOUR_API_KEY with the key above):\n"
            f'  curl {public_url}/health\n'
            '  curl -H "X-API-Key: YOUR_API_KEY" '
            "-F file=@recitation.wav -F surah=1 -F ayah_start=1 "
            f"-F ayah_end=7 {public_url}/analyze",
            flush=True,
        )
    print("TEMPORARY: this URL/key die when the Kaggle session ends "
          "(max 12h, idle timeout, or GPU quota). Dev only.",
          flush=True)
    print("=" * 64 + "\n", flush=True)


def main():
    ensure_deps()
    engine = Engine()
    engine.load()

    import uvicorn

    app = build_app(engine, api_key=API_KEY)
    server = uvicorn.Server(
        uvicorn.Config(
            app,
            host="127.0.0.1",  # localhost only; ingress is cloudflared
            port=PORT,
            log_level="info",
            access_log=False,
            server_header=False,
            limit_concurrency=32,
            timeout_keep_alive=5,
            proxy_headers=False,  # do not trust X-Forwarded-* headers
        )
    )
    thread = threading.Thread(target=server.run, daemon=True)
    thread.start()
    if not wait_for_health(PORT):
        raise RuntimeError("local API did not become healthy; see log above")
    log(f"Local API healthy on http://127.0.0.1:{PORT}")

    tunnel_proc, public_url = start_tunnel(PORT)
    print_banner(public_url, API_KEY)

    # Keep the session alive until the user stops the cell/session.
    # Tunnel restarts use exponential backoff and never re-print the key.
    restart_delay = 15
    try:
        while True:
            if not thread.is_alive():
                raise RuntimeError("API server thread died; see log above")
            if tunnel_proc.poll() is not None:
                log("WARNING: cloudflared exited; tunnel is down. "
                    f"Restarting in {restart_delay}s for a new URL "
                    "(API key unchanged; see banner above).")
                time.sleep(restart_delay)
                restart_delay = min(restart_delay * 2, 300)
                tunnel_proc, public_url = start_tunnel(PORT)
                if public_url:
                    log("NEW PUBLIC DEV API URL:", public_url)
                    restart_delay = 15
            time.sleep(15)
    except KeyboardInterrupt:
        log("Stopping dev API tunnel.")
    finally:
        if tunnel_proc.poll() is None:
            tunnel_proc.terminate()
        server.should_exit = True


if __name__ == "__main__":
    main()
