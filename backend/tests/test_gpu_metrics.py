# SPDX-License-Identifier: AGPL-3.0-or-later
"""GPU device/dtype selection, startup warmup + readiness, metrics.

No GPU, torch, or weights anywhere here: CUDA capability is an
injected probe result and the model is a fake factory, mirroring
how the Kaggle T4 lesson (bfloat16 dies in LayerNorm on sm_75;
float16 is native) must behave on real cards.
"""
import time

import pytest
from fastapi.testclient import TestClient

from app.compute_device import CudaProbe, resolve_compute
from app.config import Settings
from app.main import create_app
from app.metrics import MetricsRegistry
from app.model_port import FakeModel
from app.muaalem_model import MuaalemModelPort, RealMuaalemRunner

from tests.conftest import post_analyze, wait_for_job

NO_GPU = CudaProbe(available=False)
T4 = CudaProbe(available=True, capabilities=((7, 5),))
AMPERE = CudaProbe(available=True, capabilities=((8, 6),))
TWO_AMPERE = CudaProbe(available=True, capabilities=((8, 0), (8, 6)))
PASCAL = CudaProbe(available=True, capabilities=((6, 1),))


# -- device / dtype resolution ----------------------------------------

@pytest.mark.parametrize(
    "device,dtype,probe,want_device,want_dtype",
    [
        ("auto", "auto", NO_GPU, "cpu", "float32"),
        ("auto", "auto", T4, "cuda", "float16"),       # Kaggle T4
        ("auto", "auto", AMPERE, "cuda", "bfloat16"),  # Ampere+
        ("cpu", "auto", T4, "cpu", "float32"),         # explicit CPU wins
        ("cuda", "auto", T4, "cuda", "float16"),
        ("cuda:1", "auto", TWO_AMPERE, "cuda:1", "bfloat16"),
        ("auto", "auto", PASCAL, "cuda", "float32"),   # pre-Volta
        ("cuda", "float32", T4, "cuda", "float32"),    # explicit fp32 kept
        ("cuda", "float16", AMPERE, "cuda", "float16"),  # safe explicit kept
        ("cuda", "bf16", AMPERE, "cuda", "bfloat16"),  # alias normalised
    ],
)
def test_resolve_compute_matrix(device, dtype, probe, want_device, want_dtype):
    resolved = resolve_compute(device, dtype, probe)
    assert resolved.device == want_device
    assert resolved.dtype == want_dtype
    assert resolved.is_cuda is want_device.startswith("cuda")


def test_bfloat16_on_t4_is_clamped_to_float16_with_warning():
    # The measured Kaggle failure must be impossible to re-request.
    resolved = resolve_compute("cuda", "bfloat16", T4)
    assert resolved.dtype == "float16"
    assert any("bfloat16 requires Ampere" in w for w in resolved.warnings)


def test_half_precision_on_cpu_is_clamped_to_float32():
    for dtype in ("float16", "bfloat16"):
        resolved = resolve_compute("cpu", dtype, T4)
        assert resolved.dtype == "float32"
        assert resolved.warnings


def test_explicit_cuda_without_gpu_fails_loudly():
    with pytest.raises(RuntimeError, match="no CUDA GPU"):
        resolve_compute("cuda", "auto", NO_GPU)
    with pytest.raises(RuntimeError, match="only 1 CUDA"):
        resolve_compute("cuda:1", "auto", T4)


@pytest.mark.parametrize("device", ["gpu", "cuda:x", "cuda:-1", "", "tpu"])
def test_invalid_device_rejected(device):
    with pytest.raises(ValueError, match="invalid model device"):
        resolve_compute(device, "auto", T4)


@pytest.mark.parametrize("dtype", ["float64", "int8", "", "bfloat32"])
def test_invalid_dtype_rejected(dtype):
    with pytest.raises(ValueError, match="invalid model dtype"):
        resolve_compute("auto", dtype, T4)


def test_settings_validate_and_normalise_compute_env(monkeypatch):
    settings = Settings(model_device=" CUDA:0 ", model_dtype="FP16")
    assert settings.model_device == "cuda:0"
    assert settings.model_dtype == "float16"
    assert settings.model_warmup is True
    assert settings.metrics_enabled is True
    with pytest.raises(ValueError, match="invalid model device"):
        Settings(model_device="gpu")
    monkeypatch.setenv("ISGHAA_MODEL_DEVICE", "cuda")
    monkeypatch.setenv("ISGHAA_MODEL_DTYPE", "auto")
    monkeypatch.setenv("ISGHAA_MODEL_WARMUP", "0")
    monkeypatch.setenv("ISGHAA_METRICS_ENABLED", "false")
    from_env = Settings.from_env()
    assert (from_env.model_device, from_env.model_dtype) == ("cuda", "auto")
    assert from_env.model_warmup is False
    assert from_env.metrics_enabled is False


# -- runner warmup with fakes -------------------------------------------

class FakeEngine:
    """Stands in for quran_muaalem.Muaalem: records calls, can be
    told to fail (e.g. the half-precision LayerNorm mismatch)."""

    def __init__(self, resolved, fail=False):
        self.resolved = resolved
        self.fail = fail
        self.calls = []

    def __call__(self, waves, references, sampling_rate):
        self.calls.append((waves, references, sampling_rate))
        if self.fail:
            raise RuntimeError("expected scalar type Float but found Half")
        return [object()]


def make_runner(probe, engines, *, device="auto", dtype="auto", syncs=None):
    def factory(resolved):
        engine = FakeEngine(resolved, fail=engines.pop(0) if engines else False)
        engines_created.append(engine)
        return engine

    engines_created = []
    runner = RealMuaalemRunner(
        "/models/secret-path/muaalem",
        dtype,
        device=device,
        probe=lambda: probe,
        model_factory=factory,
        reference_factory=lambda surah, start, end: (
            [(1, "uthmani-from-library")], "uthmani-from-library", object()
        ),
        sync=(lambda resolved: syncs.append(resolved.device))
        if syncs is not None
        else None,
    )
    return runner, engines_created


def test_runner_warmup_loads_once_on_t4_float16_and_syncs():
    syncs = []
    runner, created = make_runner(T4, [False], syncs=syncs)
    assert runner.compute_info["device"] is None  # unresolved pre-load
    runner.warmup()
    runner.warmup()  # resident: no second load
    assert len(created) == 1
    assert created[0].resolved.device == "cuda"
    assert created[0].resolved.dtype == "float16"
    waves, _refs, rate = created[0].calls[0]
    assert rate == 16000
    assert len(waves[0]) == 2 * 16000
    assert set(waves[0]) == {0.0}  # silence, not fabricated recitation
    assert syncs == ["cuda", "cuda"]
    info = runner.compute_info
    assert info["cuda_capability"] == "7.5"
    assert info["dtype_fallback_from"] is None
    assert "secret-path" not in str(info)  # model path never exposed


def test_runner_warmup_half_precision_failure_falls_back_to_float32():
    runner, created = make_runner(AMPERE, [True, False])
    runner.warmup()
    assert [e.resolved.dtype for e in created] == ["bfloat16", "float32"]
    info = runner.compute_info
    assert info["dtype"] == "float32"
    assert info["dtype_fallback_from"] == "bfloat16"
    assert any("fell back to float32" in w for w in info["warnings"])


def test_runner_warmup_float32_failure_raises():
    runner, created = make_runner(T4, [True], dtype="float32")
    with pytest.raises(RuntimeError, match="expected scalar type"):
        runner.warmup()
    assert len(created) == 1  # no pointless retry in the same dtype


def test_runner_explicit_cuda_without_gpu_raises_at_warmup():
    runner, created = make_runner(NO_GPU, [], device="cuda")
    with pytest.raises(RuntimeError, match="no CUDA GPU"):
        runner.warmup()
    assert created == []


def test_port_warmup_delegates_and_stub_runner_is_ready():
    runner, _created = make_runner(T4, [False])
    port = MuaalemModelPort(runner=runner)
    import asyncio

    asyncio.run(port.warmup())
    assert port.compute_info["device"] == "cuda"
    stub_port = MuaalemModelPort(runner=lambda path, req: None)
    asyncio.run(stub_port.warmup())  # no hook: nothing to load
    assert stub_port.compute_info is None


# -- readiness vs health --------------------------------------------------

class WarmupModel(FakeModel):
    def __init__(self, fail=False, delay=0.0):
        self.fail = fail
        self.delay = delay
        self.warmups = 0

    async def warmup(self):
        self.warmups += 1
        if self.delay:
            import asyncio

            await asyncio.sleep(self.delay)
        if self.fail:
            raise RuntimeError("weights at /secret/path are corrupt")


def wait_ready(client, timeout=5.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        response = client.get("/ready")
        if response.status_code == 200:
            return response
        time.sleep(0.02)
    raise AssertionError(f"never ready: {response.status_code} {response.text}")


def test_ready_turns_green_after_warmup_health_always_green(tmp_audio_dir):
    model = WarmupModel(delay=0.3)
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, model=model)) as client:
        health = client.get("/health")
        assert health.status_code == 200  # liveness during warmup
        ready = wait_ready(client)
        body = ready.json()
        assert body["status"] == "ready"
        assert body["warmup_state"] == "ready"
        assert body["model_ready"] is True
        assert body["warmup_duration_seconds"] is not None
        assert body["compute"] is None  # fake model: no torch device
        assert client.get("/health").json()["model_ready"] is True
    assert model.warmups == 1


def test_failed_warmup_ready_503_health_200_analyze_fails_fast(tmp_audio_dir):
    model = WarmupModel(fail=True)
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, model=model)) as client:
        deadline = time.time() + 5
        while client.get("/ready").json()["warmup_state"] != "failed":
            assert time.time() < deadline
            time.sleep(0.02)
        ready = client.get("/ready")
        assert ready.status_code == 503
        assert ready.json()["status"] == "not_ready"
        assert "secret/path" not in ready.text  # no exception text leaked
        assert client.get("/health").status_code == 200
        response = post_analyze(client)
        assert response.status_code == 503
        assert response.json()["detail"]["code"] == "MODEL_NOT_READY"
        metrics = client.get("/metrics").text
        assert 'isghaa_model_warmups_total{outcome="failed"} 1' in metrics
        assert 'isghaa_analysis_requests_total{outcome="model_not_ready"} 1' in metrics
        assert "isghaa_model_ready 0" in metrics


def test_warmup_disabled_ready_reports_disabled_honestly(tmp_audio_dir):
    model = WarmupModel(fail=True)  # would fail, but never runs
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True, model_warmup=False
    )
    with TestClient(create_app(settings, model=model)) as client:
        body = client.get("/ready").json()
        assert body["warmup_state"] == "disabled"
        assert body["model_ready"] is True
        response = post_analyze(client)
        assert response.status_code == 202
        assert wait_for_job(client, response.json()["job_id"])["status"] == "succeeded"
    assert model.warmups == 0


# -- metrics ---------------------------------------------------------------

def test_metrics_count_requests_jobs_duration_and_queue(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings)) as client:
        wait_ready(client)
        response = post_analyze(client)
        assert response.status_code == 202
        job = wait_for_job(client, response.json()["job_id"])
        assert job["status"] == "succeeded"
        metrics = client.get("/metrics")
        assert metrics.status_code == 200
        assert metrics.headers["content-type"].startswith("text/plain")
        text = metrics.text
        assert 'isghaa_analysis_requests_total{outcome="accepted"} 1' in text
        assert 'isghaa_analysis_jobs_total{outcome="succeeded"} 1' in text
        assert 'isghaa_analysis_jobs_total{outcome="failed"} 0' in text
        assert "isghaa_analysis_duration_seconds_count 1" in text
        assert 'isghaa_analysis_duration_seconds_bucket{le="+Inf"} 1' in text
        assert "isghaa_queue_depth 0" in text
        assert "isghaa_running_jobs 0" in text
        assert "isghaa_model_ready 1" in text
        assert 'isghaa_model_warmups_total{outcome="succeeded"} 1' in text


def test_metrics_never_leak_secrets_or_identities(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        api_token="super-secret-token-value",
        device_token_secret="d" * 64,
        model_path="/secret/model/path",
    )
    with TestClient(create_app(settings)) as client:
        wait_ready(client)
        text = client.get("/metrics").text
        ready_text = client.get("/ready").text
    for leaked in ("super-secret-token-value", "d" * 64, "/secret/model/path"):
        assert leaked not in text
        assert leaked not in ready_text


def test_metrics_can_be_disabled(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True, metrics_enabled=False
    )
    with TestClient(create_app(settings)) as client:
        response = client.get("/metrics")
        assert response.status_code == 404
        assert response.json()["detail"]["code"] == "METRICS_DISABLED"
        assert client.get("/health").status_code == 200


def test_registry_buckets_unknown_outcomes_and_histogram_is_cumulative():
    registry = MetricsRegistry()
    registry.record_request("accepted")
    registry.record_request("evil-label-from-user")
    registry.record_job("succeeded", 0.05)
    registry.record_job("timeout", 700.0)
    snapshot = registry.snapshot()
    assert snapshot["requests"] == {
        "accepted": 1, "idempotent_replay": 0, "queue_full": 0,
        "identity_queue_limit": 0,
        "model_not_ready": 0, "other": 1,
    }
    assert snapshot["analysis_duration_seconds"]["count"] == 2
    assert snapshot["analysis_duration_seconds"]["max"] == 700.0
    text = registry.render_prometheus(
        queue_depth=None, running_jobs=None, model_ready=False
    )
    assert "evil-label-from-user" not in text
    assert 'isghaa_analysis_duration_seconds_bucket{le="0.1"} 1' in text
    assert 'isghaa_analysis_duration_seconds_bucket{le="+Inf"} 2' in text
    assert "isghaa_queue_depth" not in text  # omitted, not fabricated
    assert "isghaa_model_ready 0" in text
