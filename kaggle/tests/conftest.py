import io
import math
import struct
import sys
import wave
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import muaalem_api_tunnel as tunnel  # noqa: E402

TEST_KEY = "test-key-0123456789abcdef"


class FakeEngine:
    device = "cpu"
    dtype_name = "float32"
    load_seconds = 0.1
    model = object()

    def __init__(self):
        self.calls = []

    def analyze(self, wave, surah, ayah_start, ayah_end):
        self.calls.append((len(wave), surah, ayah_start, ayah_end))
        return {
            "latency_ms": 5,
            "predicted_phonemes": "abc",
            "reference_phonemes": "abc",
            "errors": [],
            "error_count": 0,
            "sifat_count": 0,
        }


def make_wav(seconds=1.0, rate=16000, amplitude=0.5, channels=1, width=2):
    frames = int(seconds * rate)
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(channels)
        wf.setsampwidth(width)
        wf.setframerate(rate)
        samples = []
        for i in range(frames):
            v = amplitude * math.sin(2 * math.pi * 440 * i / rate)
            for _ in range(channels):
                if width == 2:
                    samples.append(struct.pack("<h", int(v * 32767)))
                elif width == 1:
                    samples.append(bytes([int(128 + v * 127)]))
        wf.writeframes(b"".join(samples))
    return buf.getvalue()


@pytest.fixture
def engine():
    return FakeEngine()


@pytest.fixture
def make_client(engine):
    def _make(**overrides):
        kwargs = dict(
            api_key=TEST_KEY,
            analyze_per_min=1000,
            analyze_global_per_min=1000,
            auth_fail_per_min=1000,
            health_per_min=1000,
            cors_origins=[],
        )
        kwargs.update(overrides)
        app = tunnel.build_app(engine, **kwargs)
        return TestClient(app), app

    return _make


@pytest.fixture
def client(make_client):
    return make_client()[0]


def post_analyze(client, data=None, key=TEST_KEY, filename="rec.wav",
                 **fields):
    payload = {"surah": 1, "ayah_start": 1, "ayah_end": 7, "riwaya": "hafs"}
    payload.update(fields)
    headers = {"X-API-Key": key} if key is not None else {}
    return client.post(
        "/analyze",
        files={"file": (filename, data if data is not None else make_wav(),
                        "audio/wav")},
        data=payload,
        headers=headers,
    )
