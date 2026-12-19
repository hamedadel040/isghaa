# SPDX-License-Identifier: AGPL-3.0-or-later
"""Regression tests from the backend/security review of the GPU
device/dtype/warmup/readiness/metrics layer, per-device revocation,
and the per-IP limit behind a proxy. Each test names the defect it
pins; all were reproduced against the pre-fix code.
"""
import asyncio
import logging
import subprocess
import sys
import threading
import time
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.client_ip import parse_trusted_proxies, resolve_client_ip
from app.compute_device import CudaProbe, resolve_compute
from app.config import Settings
from app.device_revocation import DeviceRevocationRegistry
from app.main import create_app
from app.metrics import MetricsRegistry, ReadinessState
from app.model_port import FakeModel
from app.muaalem_model import RealMuaalemRunner

SECRET = "test-device-secret-" + "x" * 32
BACKEND = Path(__file__).resolve().parent.parent
AMPERE = CudaProbe(available=True, capabilities=((8, 6),))


# -- trusted proxy: wildcard by union -----------------------------------

def test_trusted_proxy_union_of_halves_is_still_a_wildcard():
    # Each entry alone passes the prefixlen!=0 check, together they
    # trust every peer and X-Forwarded-For becomes fully spoofable.
    for entries in (
        ("0.0.0.0/1", "128.0.0.0/1"),
        ("::/1", "8000::/1"),
        ("0.0.0.0/2", "64.0.0.0/2", "128.0.0.0/2", "192.0.0.0/2"),
    ):
        with pytest.raises(ValueError, match="trust every"):
            parse_trusted_proxies(entries)
    # A single broad-but-not-total entry stays an explicit operator
    # choice (documented), and normal narrow entries still parse.
    assert parse_trusted_proxies(("10.0.0.0/8", "::1", "127.0.0.1"))


def test_duplicate_xff_header_lines_cannot_spoof_past_proxy(tmp_audio_dir):
    # A proxy that appends the real client as a SECOND
    # X-Forwarded-For line: reading only the first line (Starlette
    # headers.get) would key the limit on the client's spoof, and
    # rotating the spoof would bypass the per-IP register limit.
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        device_token_secret=SECRET,
        trusted_proxy_ips=("127.0.0.1",),
        device_register_rate_limit_per_minute=1,
    )
    with TestClient(
        create_app(settings), client=("127.0.0.1", 12345)
    ) as client:
        def register(spoof):
            return client.post(
                "/v1/devices/register",
                headers=[
                    ("X-Forwarded-For", spoof),
                    ("X-Forwarded-For", "198.51.100.7"),
                ],
            )

        assert register("1.1.1.1").status_code == 201
        # Same real client (rightmost line), rotated spoof: same bucket.
        assert register("2.2.2.2").status_code == 429
        assert register("3.3.3.3").status_code == 429
        # A different real client behind the same proxy still works.
        other = client.post(
            "/v1/devices/register",
            headers=[
                ("X-Forwarded-For", "1.1.1.1"),
                ("X-Forwarded-For", "198.51.100.8"),
            ],
        )
        assert other.status_code == 201


# -- revocation file races ------------------------------------------------

def test_concurrent_writers_do_not_lose_each_others_revocation(tmp_path):
    # Two registries (two processes' stand-ins) revoking at the same
    # time: the read-modify-write must serialize and re-read under
    # the writer lock, or one revocation silently overwrites the
    # other. Many rounds/threads make the pre-fix race near-certain.
    path = tmp_path / "revoked.txt"
    path.write_text("", encoding="ascii")
    registries = [DeviceRevocationRegistry(path=path) for _ in range(4)]
    device_ids = [f"{i:032x}" for i in range(40)]

    def revoke_batch(registry, ids):
        for device_id in ids:
            registry.revoke(device_id)

    threads = [
        threading.Thread(
            target=revoke_batch,
            args=(registries[i], device_ids[i::4]),
        )
        for i in range(4)
    ]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(timeout=30)
    assert not any(thread.is_alive() for thread in threads)
    fresh = DeviceRevocationRegistry(path=path)
    assert len(fresh) == len(device_ids)
    assert all(fresh.is_revoked(d) for d in device_ids)


def test_concurrent_cli_writers_do_not_lose_revocations(tmp_path):
    # Same race through the real admin CLI in separate processes.
    path = tmp_path / "revoked.txt"
    device_ids = [f"{i:032x}" for i in range(8)]
    procs = [
        subprocess.Popen(
            [
                sys.executable, "scripts/revoke_device.py",
                "--file", str(path), "revoke", device_id,
            ],
            cwd=BACKEND,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        for device_id in device_ids
    ]
    for proc in procs:
        _out, err = proc.communicate(timeout=60)
        assert proc.returncode == 0, err
    fresh = DeviceRevocationRegistry(path=path)
    assert len(fresh) == len(device_ids)
    assert all(fresh.is_revoked(d) for d in device_ids)


def test_mutate_on_corrupt_file_fails_loudly_without_overwriting(tmp_path):
    path = tmp_path / "revoked.txt"
    path.write_text("", encoding="ascii")
    registry = DeviceRevocationRegistry(path=path)
    registry.revoke("a" * 32)
    path.write_text("garbage\n", encoding="ascii")
    with pytest.raises(ValueError, match="line 1"):
        registry.revoke("b" * 32)
    # The corrupt edit is left for the operator; last-good stays live.
    assert path.read_text(encoding="ascii") == "garbage\n"
    assert registry.is_revoked("a" * 32)


# -- warmup races / failure ----------------------------------------------

class _Engine:
    def __init__(self, resolved, fail):
        self.resolved = resolved
        self.fail = fail

    def __call__(self, waves, references, sampling_rate):
        time.sleep(0.05)  # widen the race window
        if self.fail:
            raise RuntimeError("expected scalar type Float but found Half")
        return [object()]


def test_concurrent_warmup_falls_back_once_not_twice():
    # Pre-fix: both warmups saw the half-precision failure, both
    # reloaded float32 (one copy overwriting the other — VRAM churn
    # / OOM risk), and in other interleavings one raised the dtype
    # error after the other had already recovered.
    created = []
    fails = [True, False]

    def factory(resolved):
        engine = _Engine(resolved, fails.pop(0) if fails else False)
        created.append(engine)
        return engine

    runner = RealMuaalemRunner(
        "/models/muaalem",
        probe=lambda: AMPERE,
        model_factory=factory,
        reference_factory=lambda surah, start, end: (
            [(1, "uthmani")], "uthmani", object()
        ),
        sync=lambda resolved: None,
    )
    errors = []

    def warm():
        try:
            runner.warmup()
        except Exception as exc:  # noqa: BLE001 - collected for assert
            errors.append(exc)

    threads = [threading.Thread(target=warm) for _ in range(3)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(timeout=30)
    assert errors == []
    assert [e.resolved.dtype for e in created] == ["bfloat16", "float32"]
    assert runner.compute_info["dtype"] == "float32"
    assert runner.compute_info["dtype_fallback_from"] == "bfloat16"


class _SpontaneousCancelModel(FakeModel):
    async def warmup(self):
        raise asyncio.CancelledError()


def test_spontaneous_cancelled_error_warmup_marks_failed(tmp_audio_dir):
    # A model raising CancelledError itself (not shutdown) must not
    # leave readiness "pending" forever with analyze still accepting.
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(
        create_app(settings, model=_SpontaneousCancelModel())
    ) as client:
        deadline = time.time() + 5
        while client.get("/ready").json()["warmup_state"] == "pending":
            assert time.time() < deadline, "warmup state stuck pending"
            time.sleep(0.02)
        ready = client.get("/ready")
        assert ready.status_code == 503
        assert ready.json()["warmup_state"] == "failed"
        assert 'isghaa_model_warmups_total{outcome="failed"} 1' in (
            client.get("/metrics").text
        )
        assert client.get("/health").status_code == 200


def test_readiness_terminal_states_are_terminal():
    state = ReadinessState(warmup_enabled=True)
    state.mark_failed()
    state.mark_ready()  # must not resurrect a failed replica
    assert state.state == "failed"
    assert state.model_ready is False

    disabled = ReadinessState(warmup_enabled=False)
    disabled.mark_ready()  # must not rewrite disabled into proven
    assert disabled.state == "disabled"
    disabled.mark_failed()
    assert disabled.state == "disabled"


# -- dtype precision / config ---------------------------------------------

def test_float16_on_ampere_warns_about_dynamic_range():
    resolved = resolve_compute("cuda", "float16", AMPERE)
    assert resolved.dtype == "float16"  # honoured, it runs
    assert any("dynamic range" in w for w in resolved.warnings)
    # The native dtype choice stays warning-free.
    assert resolve_compute("cuda", "auto", AMPERE).warnings == ()


def test_model_threads_must_be_positive():
    with pytest.raises(ValueError, match="model_threads"):
        Settings(model_threads=0)
    with pytest.raises(ValueError, match="model_threads"):
        Settings(model_threads=-2)
    assert Settings(model_threads=2).model_threads == 2


# -- metrics robustness -----------------------------------------------------

def test_metrics_non_finite_duration_does_not_poison_registry():
    registry = MetricsRegistry()
    registry.record_job("succeeded", float("inf"))
    registry.record_job("succeeded", float("nan"))
    registry.record_job("succeeded", 0.5)
    snapshot = registry.snapshot()["analysis_duration_seconds"]
    assert snapshot["count"] == 3
    assert snapshot["sum"] == 0.5
    assert snapshot["max"] == 0.5
    text = registry.render_prometheus(
        queue_depth=None, running_jobs=None, model_ready=True
    )
    assert "inf" not in text and "nan" not in text


class _BrokenQueue:
    """Queue whose depth read always fails (durable store down)."""

    @property
    def depth(self):
        raise RuntimeError("store unreachable")

    @property
    def running(self):
        raise RuntimeError("store unreachable")

    async def start(self):
        pass

    async def stop(self):
        return []

    def prune_finished(self, retention_seconds):
        return 0

    def get(self, job_id):
        return None


def test_queue_snapshot_failure_log_is_throttled(tmp_audio_dir, caplog):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    app = create_app(settings, queue=_BrokenQueue())
    with caplog.at_level(logging.ERROR, logger="isghaa.api"):
        with TestClient(app) as client:
            for _ in range(5):
                health = client.get("/health")
                assert health.status_code == 200
                assert health.json()["store_ok"] is False
                assert health.json()["queue_depth"] is None
    failures = [
        r for r in caplog.records if "queue depth read failed" in r.message
    ]
    assert len(failures) == 1  # not one traceback per scrape


def test_resolve_client_ip_still_rightmost_untrusted():
    # Guard the duplicate-header fix did not change chain semantics.
    trusted = parse_trusted_proxies(("127.0.0.1",))
    assert (
        resolve_client_ip("127.0.0.1", "1.1.1.1, 198.51.100.7", trusted)
        == "198.51.100.7"
    )
