"""Local hardening tests for the Kaggle dev tunnel API (fake engine).

Run:  python -m pytest kaggle/tests -q
Needs fastapi/httpx/pytest/numpy; ffmpeg used if present (the WAV
fallback path is tested explicitly too).
"""
import asyncio
import io
import threading
from pathlib import Path
from types import SimpleNamespace

import httpx
import pytest
from fastapi import HTTPException

import muaalem_api_tunnel as tunnel
from conftest import TEST_KEY, make_wav, post_analyze

SECRET_PATH = "/kaggle/working/secret-internal-path/model.bin"


# --------------------------------------------------------------- health
def test_health_ok_with_security_headers(client):
    r = client.get("/health")
    assert r.status_code == 200
    body = r.json()
    assert body["ok"] is True and body["ready"] is True
    assert body["temporary"] is True
    assert r.headers["x-content-type-options"] == "nosniff"
    assert r.headers["x-frame-options"] == "DENY"
    assert r.headers["cache-control"] == "no-store"
    assert "frame-ancestors 'none'" in r.headers["content-security-policy"]
    assert "server" not in r.headers


def test_docs_and_openapi_not_exposed(client):
    for path in ("/docs", "/redoc", "/openapi.json"):
        assert client.get(path).status_code == 401  # no key
        r = client.get(path, headers={"X-API-Key": TEST_KEY})
        assert r.status_code == 404  # disabled even with key


def test_unknown_route_requires_key_then_generic_404(client):
    assert client.get("/admin").status_code == 401
    r = client.get("/admin", headers={"X-API-Key": TEST_KEY})
    assert r.status_code == 404
    assert r.json() == {"detail": "not found"}


# ----------------------------------------------------------------- auth
def test_analyze_without_key_401(client):
    assert post_analyze(client, key=None).status_code == 401


def test_analyze_wrong_key_401(client):
    assert post_analyze(client, key="wrong-key").status_code == 401


def test_analyze_non_ascii_key_401_not_500(client):
    # Raw non-ASCII bytes in the header: byte comparison must not raise
    # (str compare_digest would TypeError on non-ASCII).
    assert post_analyze(client, key=b"k\xe9y-\xff\xfe").status_code == 401


def test_analyze_success_contract(client, engine):
    r = post_analyze(client)
    assert r.status_code == 200
    body = r.json()
    assert body["ok"] is True
    assert body["surah"] == 1 and body["ayah_end"] == 7
    assert body["riwaya"] == "hafs"
    assert body["error_count"] == 0
    assert body["advisory_ar"] and body["advisory_en"]
    assert engine.calls and engine.calls[0][1:] == (1, 1, 7)


def test_filename_traversal_ignored(client):
    r = post_analyze(client, filename="../../evil.wav")
    assert r.status_code == 200
    assert not Path("evil.wav").exists()


# ------------------------------------------------------------ validation
@pytest.mark.parametrize("fields", [
    {"riwaya": "warsh"},
    {"surah": 0}, {"surah": 115},
    {"ayah_start": 0}, {"ayah_start": 5, "ayah_end": 3},
    {"ayah_end": 8},                      # Al-Fatiha has 7 ayahs
    {"surah": 2, "ayah_start": 1, "ayah_end": 287},   # Al-Baqarah: 286
    {"surah": 2, "ayah_start": 1, "ayah_end": 61},    # over range cap
])
def test_invalid_inputs_422(client, fields):
    assert post_analyze(client, **fields).status_code == 422


def test_boundary_ayah_accepted(client):
    r = post_analyze(client, surah=2, ayah_start=286, ayah_end=286)
    assert r.status_code == 200


def test_validation_error_does_not_echo_input(client):
    r = client.post(
        "/analyze",
        files={"file": ("rec.wav", make_wav(), "audio/wav")},
        data={"surah": "SECRETVALUE", "ayah_start": 1, "ayah_end": 7},
        headers={"X-API-Key": TEST_KEY},
    )
    assert r.status_code == 422
    assert "SECRETVALUE" not in r.text


@pytest.mark.parametrize("data", [
    b"",                                            # empty
    b"PK\x03\x04" + b"\x00" * 100,                  # zip
    b"\x1f\x8b" + b"\x00" * 100,                    # gzip
    b"%PDF-1.7 not audio at all",                   # pdf
    b"plain text, definitely not audio",            # text
    b"RIFF\x24\x00\x00\x00WAVEgarbagegarbage",      # wav magic, corrupt
])
def test_non_audio_or_corrupt_422_no_leak(client, data):
    r = post_analyze(client, data=data)
    assert r.status_code == 422
    assert "Traceback" not in r.text and SECRET_PATH not in r.text
    assert "ffmpeg" not in r.text.lower()


def test_silent_and_too_short_422(client):
    assert post_analyze(client, data=make_wav(amplitude=0.0)).status_code == 422
    assert post_analyze(client, data=make_wav(seconds=0.1)).status_code == 422


def test_too_long_422(make_client):
    client, _ = make_client(max_audio_seconds=1)
    assert post_analyze(client, data=make_wav(seconds=2.0)).status_code == 422


# ---------------------------------------------------------------- limits
def test_oversize_upload_413(make_client):
    client, _ = make_client(max_upload_bytes=10_000)
    assert post_analyze(client).status_code == 413  # 1s wav is ~32KB


def test_chunked_body_cap_413(make_client):
    """No Content-Length: the streaming byte cap must still stop the
    upload before multipart parsing spools it all to disk."""
    _, app = make_client(max_upload_bytes=10_000)
    boundary = "----testboundary"
    body = (
        f"--{boundary}\r\nContent-Disposition: form-data; "
        f'name="file"; filename="rec.wav"\r\n'
        "Content-Type: audio/wav\r\n\r\n"
    ).encode() + make_wav(seconds=6.0) + (  # > cap incl. 128KB overhead
        f"\r\n--{boundary}\r\nContent-Disposition: form-data; "
        f'name="surah"\r\n\r\n1\r\n--{boundary}--\r\n'
    ).encode()

    async def gen():
        for i in range(0, len(body), 4096):
            yield body[i:i + 4096]

    async def run():
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport,
                                     base_url="http://test") as ac:
            return await ac.post(
                "/analyze", content=gen(),
                headers={"X-API-Key": TEST_KEY,
                         "Content-Type":
                             f"multipart/form-data; boundary={boundary}"})

    r = asyncio.run(run())
    assert r.status_code == 413


def test_analyze_rate_limit_429(make_client):
    client, _ = make_client(analyze_per_min=3, analyze_global_per_min=1000)
    for _ in range(3):
        assert post_analyze(client).status_code == 200
    r = post_analyze(client)
    assert r.status_code == 429
    assert int(r.headers["retry-after"]) >= 1


def test_failed_auth_rate_limit_429_then_correct_key_works(make_client):
    client, _ = make_client(auth_fail_per_min=3)
    for _ in range(3):
        assert post_analyze(client, key="wrong").status_code == 401
    assert post_analyze(client, key="wrong").status_code == 429
    assert post_analyze(client).status_code == 200


def test_health_rate_limit_429(make_client):
    client, _ = make_client(health_per_min=2)
    assert client.get("/health").status_code == 200
    assert client.get("/health").status_code == 200
    assert client.get("/health").status_code == 429


def test_concurrency_bound_503(make_client, engine):
    entered, release = threading.Event(), threading.Event()

    def blocking_analyze(wave, surah, a, b):
        entered.set()
        release.wait(timeout=10)
        return {"latency_ms": 1, "predicted_phonemes": "x",
                "reference_phonemes": "x", "errors": [],
                "error_count": 0, "sifat_count": 0}

    engine.analyze = blocking_analyze
    client, _ = make_client(max_concurrent=1, queue_timeout=0.2)
    results = {}
    t = threading.Thread(
        target=lambda: results.setdefault("first", post_analyze(client)))
    t.start()
    assert entered.wait(timeout=10)
    r = post_analyze(client)
    assert r.status_code == 503
    assert r.headers.get("retry-after") == "5"
    release.set()
    t.join(timeout=10)
    assert results["first"].status_code == 200


# ------------------------------------------------------------- error leak
def test_model_failure_500_generic_no_traceback(make_client, engine):
    def boom(wave, surah, a, b):
        raise RuntimeError(f"CUDA error loading {SECRET_PATH}")

    engine.analyze = boom
    client, _ = make_client()
    r = post_analyze(client)
    assert r.status_code == 500
    assert "error_id=" in r.json()["detail"]
    assert "Traceback" not in r.text
    assert SECRET_PATH not in r.text
    assert "CUDA" not in r.text
    assert r.headers["x-content-type-options"] == "nosniff"


# ------------------------------------------------------------------ CORS
def test_cors_disabled_by_default(client):
    r = client.get("/health", headers={"Origin": "https://evil.example"})
    assert "access-control-allow-origin" not in r.headers


def test_cors_allowlist(make_client):
    client, _ = make_client(cors_origins=["https://app.example"])
    ok = client.get("/health", headers={"Origin": "https://app.example"})
    assert ok.headers.get("access-control-allow-origin") == \
        "https://app.example"
    bad = client.get("/health", headers={"Origin": "https://evil.example"})
    assert "access-control-allow-origin" not in bad.headers
    preflight = client.options(
        "/analyze",
        headers={"Origin": "https://app.example",
                 "Access-Control-Request-Method": "POST",
                 "Access-Control-Request-Headers": "x-api-key"})
    assert preflight.status_code == 200


# ------------------------------------------------------- spool file close
def test_spool_closed_on_validation_error_and_success(make_client):
    _, app = make_client()
    endpoint = next(r.endpoint for r in app.routes
                    if getattr(r, "path", "") == "/analyze")

    class TrackingBytesIO(io.BytesIO):
        pass

    bad = TrackingBytesIO(make_wav())
    with pytest.raises(HTTPException) as exc:
        endpoint(file=SimpleNamespace(file=bad), surah=999, ayah_start=1,
                 ayah_end=1, riwaya="hafs", x_api_key=TEST_KEY)
    assert exc.value.status_code == 422
    assert bad.closed

    good = TrackingBytesIO(make_wav())
    out = endpoint(file=SimpleNamespace(file=good), surah=1, ayah_start=1,
                   ayah_end=7, riwaya="hafs", x_api_key=TEST_KEY)
    assert out["ok"] is True
    assert good.closed


# ------------------------------------------------------------ audio units
@pytest.mark.parametrize("data,expected", [
    (b"RIFF\x00\x00\x00\x00WAVE", "wav"),
    (b"ID3\x03\x00", "mp3"),
    (b"OggS\x00", "ogg"),
    (b"fLaC\x00", "flac"),
    (b"\x00\x00\x00\x18ftypM4A ", "mp4"),
    (b"\x1a\x45\xdf\xa3\x00", "webm"),
    (b"PK\x03\x04rest", None),
    (b"\x1f\x8brest", None),
    (b"MZ\x90\x00rest", None),
    (b"", None),
])
def test_sniff_audio_format(data, expected):
    assert tunnel.sniff_audio_format(data) == expected


def test_decode_caps_decoded_duration():
    wave = tunnel.decode_audio(make_wav(seconds=10.0), max_seconds=2)
    assert len(wave) <= 3 * tunnel.SR  # -t max+1 hard cap


def test_decode_wav_fallback_stereo_8k():
    data = make_wav(seconds=1.0, rate=8000, channels=2)
    wave = tunnel.decode_audio(data, ffmpeg_bin="/nonexistent/ffmpeg")
    assert abs(len(wave) - 16000) < 100
    assert float(abs(wave).max()) <= 1.0
    assert float(abs(wave).max()) > 0.1  # not peak-normalized to silence


def test_decode_wav_fallback_8bit_unsigned():
    data = make_wav(seconds=1.0, width=1, amplitude=0.9)
    wave = tunnel.decode_audio(data, ffmpeg_bin="/nonexistent/ffmpeg")
    assert abs(float(wave.mean())) < 0.05  # unsigned offset handled
    assert float(abs(wave).max()) > 0.5


def test_ayah_counts_table():
    assert len(tunnel.AYAH_COUNTS) == 114
    assert sum(tunnel.AYAH_COUNTS) == 6236
    assert tunnel.AYAH_COUNTS[0] == 7
    assert tunnel.AYAH_COUNTS[1] == 286
    assert tunnel.AYAH_COUNTS[35] == 83
    assert tunnel.AYAH_COUNTS[77] == 40
    assert tunnel.AYAH_COUNTS[113] == 6


# ------------------------------------------------------------------ misc
def test_banner_prints_key_exactly_once(capsys):
    tunnel.print_banner("https://example.trycloudflare.com", TEST_KEY)
    out = capsys.readouterr().out
    assert out.count(TEST_KEY) == 1
    assert "YOUR_API_KEY" in out


def test_key_not_reprinted_in_source_logs():
    src = Path(tunnel.__file__).read_text()
    assert "API KEY unchanged:" not in src
    assert src.count("print_banner(public_url, API_KEY)") == 1


def test_rate_limiter_prunes_keys():
    limiter = tunnel.TokenBucketLimiter(per_minute=1, max_keys=10)
    for i in range(50):
        limiter.allow(f"client-{i}")
    assert len(limiter._state) <= 11
