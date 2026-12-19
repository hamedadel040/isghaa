# SPDX-License-Identifier: AGPL-3.0-or-later
import io
import time
import wave

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app


def make_wav_bytes(seconds: float = 2.0, rate: int = 16000) -> bytes:
    """Silent mono 16-bit WAV of the given duration."""
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(rate)
        wav.writeframes(b"\x00\x00" * int(seconds * rate))
    return buf.getvalue()


def post_analyze(client, *, seconds=2.0, client_id="device-1", **form):
    data = {"surah": 1, "ayah_start": 1, "ayah_end": 7, "riwaya": "hafs"}
    data.update(form)
    return client.post(
        "/v1/analyze",
        files={"file": ("recitation.wav", make_wav_bytes(seconds), "audio/wav")},
        data=data,
        headers={"X-Client-Id": client_id},
    )


def wait_for_job(client, job_id, timeout=5.0, client_id="device-1"):
    deadline = time.time() + timeout
    while time.time() < deadline:
        body = client.get(f"/v1/jobs/{job_id}", headers={"X-Client-Id": client_id}).json()
        if body["status"] in ("succeeded", "failed"):
            return body
        time.sleep(0.02)
    raise AssertionError(f"job {job_id} did not finish: {body}")


@pytest.fixture()
def tmp_audio_dir(tmp_path):
    return tmp_path / "audio-tmp"


@pytest.fixture()
def client(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings)) as test_client:
        yield test_client
