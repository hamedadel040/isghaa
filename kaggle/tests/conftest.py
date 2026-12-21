"""Fixtures for the Kaggle trial tunnel: the REAL backend app behind
the trial-key gate, with the backend's labelled fake model (never a
recitation judgement). The backend code is the repo's own ../backend,
resolved by the launcher exactly as a local run would."""
import io
import math
import os
import struct
import sys
import wave
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import muaalem_api_tunnel as tunnel  # noqa: E402

TEST_KEY = "test-key-0123456789abcdef"
BACKEND_DIR = Path(__file__).resolve().parents[2] / "backend"


def make_wav(seconds=1.0, rate=16000, amplitude=0.5):
    frames = int(seconds * rate)
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(rate)
        wf.writeframes(b"".join(
            struct.pack(
                "<h",
                int(amplitude * math.sin(2 * math.pi * 440 * i / rate)
                    * 32767),
            )
            for i in range(frames)
        ))
    return buf.getvalue()


@pytest.fixture
def make_client(tmp_path, monkeypatch):
    """Build the gated backend (fake model) with isolated env/tmp."""
    def _make(**overrides):
        monkeypatch.setattr(tunnel, "FAKE_MODEL", True)
        env = {
            "ISGHAA_MODEL_BACKEND": "fake",
            "ISGHAA_TMP_DIR": str(tmp_path / "audio-tmp"),
            "ISGHAA_DEVICE_TOKEN_SECRET": "test-device-secret-" + "x" * 32,
        }
        env.update(overrides.pop("env", {}))
        for name, value in env.items():
            if value is None:
                monkeypatch.delenv(name, raising=False)
            else:
                monkeypatch.setenv(name, value)
        # Anything the launcher would setdefault must not leak in from
        # the developer's shell and change the contract under test.
        for name in list(os.environ):
            if name.startswith("ISGHAA_") and name not in env:
                monkeypatch.delenv(name, raising=False)
        app = tunnel.build_app(
            BACKEND_DIR, api_key=TEST_KEY,
            auth_fail_per_min=overrides.pop("auth_fail_per_min", 1000),
        )
        return TestClient(app), app

    return _make


@pytest.fixture
def client(make_client):
    test_client, _app = make_client()
    with test_client as entered:
        yield entered


def gate_headers(key=TEST_KEY):
    return {"X-API-Key": key} if key is not None else {}


def register_device(client, key=TEST_KEY):
    response = client.post("/v1/devices/register", headers=gate_headers(key))
    assert response.status_code == 201, response.text
    return response.json()


def post_analyze(client, token, *, key=TEST_KEY, data=None, **fields):
    payload = {"surah": 1, "ayah_start": 1, "ayah_end": 7,
               "riwaya": "hafs"}
    payload.update(fields)
    headers = gate_headers(key)
    if token is not None:
        headers["Authorization"] = f"Bearer {token}"
    return client.post(
        "/v1/analyze",
        files={"file": ("recitation.wav",
                        data if data is not None else make_wav(),
                        "audio/wav")},
        data=payload,
        headers=headers,
    )


def wait_for_job(client, poll_url, token, key=TEST_KEY):
    headers = {**gate_headers(key), "Authorization": f"Bearer {token}"}
    job = None
    for _ in range(250):
        response = client.get(poll_url, headers=headers)
        assert response.status_code == 200, response.text
        job = response.json()
        if job["status"] in ("succeeded", "failed"):
            break
    return job
