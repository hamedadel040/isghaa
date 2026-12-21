"""Contract tests for the Kaggle trial tunnel launcher.

The tunnel now runs the project's real backend (contract v3) behind a
per-session X-API-Key gate. These tests pin: the gate on EVERY route
(including /health and device registration), the backend contract
end-to-end with the labelled fake model (register -> 202 -> poll ->
contract_version 3 result, is_fake=true), Hafs-only rejection, the
legacy synchronous /analyze being gone, metrics/docs staying closed,
failed-auth rate limiting, banner key-once, and notebook/script parity.

Run: python -m pytest kaggle/tests -q
"""
import json
import os
from pathlib import Path

import muaalem_api_tunnel as tunnel
from conftest import (
    BACKEND_DIR,
    TEST_KEY,
    gate_headers,
    post_analyze,
    register_device,
    wait_for_job,
)

KAGGLE_DIR = Path(__file__).resolve().parent.parent


# ------------------------------------------------------------------ gate
def test_health_requires_gate_key_with_backend_envelope(client):
    for headers in ({}, gate_headers("wrong-key")):
        r = client.get("/health", headers=headers)
        assert r.status_code == 401
        detail = r.json()["detail"]
        # Not UNAUTHORIZED: that code makes the app re-register its
        # device identity, which cannot fix a wrong trial key.
        assert detail["code"] == "TRIAL_KEY_REJECTED"
        assert detail["message_ar"] and detail["message_en"]
        assert r.headers["x-content-type-options"] == "nosniff"
        assert r.headers["cache-control"] == "no-store"
        assert "server" not in r.headers


def test_non_ascii_gate_key_401_not_500(client):
    r = client.get("/health", headers={b"X-API-Key": b"k\xe9y-\xff\xfe"})
    assert r.status_code == 401


def test_register_requires_gate_key(client):
    # Anonymous registration is exactly what the gate protects:
    # without it anyone with the URL could mint identities.
    assert client.post("/v1/devices/register").status_code == 401


def test_failed_auth_rate_limit_429_then_correct_key_works(make_client):
    test_client, _app = make_client(auth_fail_per_min=2)
    with test_client as client:
        assert client.get("/health").status_code == 401
        assert client.get("/health").status_code == 401
        limited = client.get("/health")
        assert limited.status_code == 429
        assert limited.json()["detail"]["code"] == "TRIAL_RATE_LIMITED"
        assert int(limited.headers["retry-after"]) >= 1
        # The correct key is never locked out by failed attempts.
        ok = client.get("/health", headers=gate_headers())
        assert ok.status_code == 200


# ------------------------------------------------------- backend contract
def test_health_and_ready_are_backend_shaped(client):
    health = client.get("/health", headers=gate_headers())
    assert health.status_code == 200
    body = health.json()
    assert body["status"] == "ok"
    assert body["model_backend"] == "fake"
    assert body["is_fake_model"] is True  # labelled, never disguised
    assert body["device_auth_enabled"] is True
    assert body["idempotency_supported"] is True
    assert body["model_ready"] is True
    assert body["warmup_state"] == "ready"
    assert body["max_concurrency"] == 1  # one model, one card

    ready = client.get("/ready", headers=gate_headers())
    assert ready.status_code == 200
    assert ready.json()["status"] == "ready"


def test_full_contract_register_analyze_poll(client):
    device = register_device(client)
    assert device["token_type"] == "device"
    token = device["device_token"]

    accepted = post_analyze(client, token)
    assert accepted.status_code == 202, accepted.text
    body = accepted.json()
    assert body["status"] == "queued"
    assert body["poll_url"] == f"/v1/jobs/{body['job_id']}"
    assert body["quota"]["daily_limit_minutes"] == 30.0
    assert body["idempotent_replay"] is False

    job = wait_for_job(client, body["poll_url"], token)
    assert job["status"] == "succeeded"
    assert job["audio_deleted"] is True
    assert job["request"]["riwaya"] == "hafs"
    result = job["result"]
    assert result["contract_version"] == 3
    assert result["is_fake"] is True  # fake model, always labelled
    assert result["summary"]["range_ayah_count"] == 7


def test_analyze_without_device_token_is_backend_401(client):
    # Gate key alone is not backend auth.
    r = post_analyze(client, token=None)
    assert r.status_code == 401
    assert r.json()["detail"]["code"] != "TRIAL_KEY_REJECTED"


def test_non_hafs_rejected_422(client):
    token = register_device(client)["device_token"]
    r = post_analyze(client, token, riwaya="warsh")
    assert r.status_code == 422
    assert r.json()["detail"]["code"] == "RIWAYA_NOT_SUPPORTED_FOR_AI"


def test_legacy_synchronous_analyze_is_gone(client):
    # The pre-2026-12-21 tunnel contract must not silently live on.
    assert client.post("/analyze", headers=gate_headers()).status_code == 404
    assert client.post("/analyze").status_code == 401  # gate first


def test_docs_and_metrics_closed_even_with_key(client):
    for path in ("/docs", "/redoc", "/openapi.json", "/metrics",
                 "/admin/monitor", "/admin/monitor.json"):
        r = client.get(path, headers=gate_headers())
        assert r.status_code == 404, path


# ---------------------------------------------------------------- launcher
def test_resolve_backend_dir_finds_repo_checkout(monkeypatch):
    monkeypatch.delenv("ISGHAA_BACKEND_DIR", raising=False)
    assert tunnel.resolve_backend_dir() == BACKEND_DIR


def test_configure_env_generates_unprinted_device_secret(
        tmp_path, monkeypatch, capsys):
    monkeypatch.setattr(tunnel, "FAKE_MODEL", False)
    for name in list(os.environ):
        if name.startswith("ISGHAA_"):
            monkeypatch.delenv(name, raising=False)
    monkeypatch.chdir(tmp_path)
    tunnel.configure_backend_env(BACKEND_DIR)
    secret = os.environ["ISGHAA_DEVICE_TOKEN_SECRET"]
    assert len(secret) >= 32
    assert secret not in capsys.readouterr().out
    assert os.environ["ISGHAA_MODEL_BACKEND"] == "muaalem"
    assert os.environ["ISGHAA_MODEL_PATH"] == "obadx/muaalem-model-v3_2"
    assert os.environ["ISGHAA_METRICS_ENABLED"] == "0"
    assert os.environ["ISGHAA_MAX_CONCURRENCY"] == "1"
    assert os.environ["ISGHAA_TRUSTED_PROXY_IPS"] == "127.0.0.1"


def test_banner_prints_key_exactly_once(capsys, monkeypatch):
    monkeypatch.setattr(tunnel, "FAKE_MODEL", False)
    tunnel.print_banner("https://example.trycloudflare.com", TEST_KEY)
    out = capsys.readouterr().out
    assert out.count(TEST_KEY) == 1
    assert "إعدادات تجربة التحليل" in out
    assert "Close the session" in out


def test_banner_warns_loudly_in_fake_mode(capsys, monkeypatch):
    monkeypatch.setattr(tunnel, "FAKE_MODEL", True)
    tunnel.print_banner("https://example.trycloudflare.com", TEST_KEY)
    assert "FAKE MODEL" in capsys.readouterr().out


def test_notebook_script_cell_is_the_py_file_verbatim():
    notebook = json.loads(
        (KAGGLE_DIR / "muaalem-api-tunnel.ipynb").read_text(encoding="utf-8"))
    script = (KAGGLE_DIR / "muaalem_api_tunnel.py").read_text(
        encoding="utf-8")
    cells = ["".join(c["source"]) for c in notebook["cells"]]
    assert script in cells, (
        "notebook drifted from muaalem_api_tunnel.py; "
        "run python3 kaggle/build_notebook.py")
    # The deps fast-path cell carries the backend's multipart floor.
    assert "python-multipart>=0.0.18" in cells[1]


def test_rate_limiter_prunes_keys():
    limiter = tunnel.TokenBucketLimiter(1, max_keys=4)
    for i in range(20):
        limiter.allow(f"client-{i}")
    assert len(limiter._state) <= 4
