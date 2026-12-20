# SPDX-License-Identifier: AGPL-3.0-or-later
"""Metrics layer + local monitor dashboard.

Privacy is the point: counters are aggregate with fixed-vocabulary
labels, so identities, job ids, file names, tokens, and paths must
never appear in /metrics, /admin/monitor, or /admin/monitor.json —
even after requests that carried all of them. Access: metrics token
when configured, loopback peers only otherwise.
"""
import base64

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from app.metrics import MetricsRegistry
from app.model_port import FakeModel
from app.monitor import is_loopback_peer, metrics_access_allowed

from tests.conftest import make_wav_bytes, post_analyze, wait_for_job

METRICS_TOKEN = "metrics-token-for-tests-0123456789"


def basic(password: str) -> dict:
    raw = base64.b64encode(f"admin:{password}".encode()).decode()
    return {"Authorization": f"Basic {raw}"}


# -- registry units -----------------------------------------------------

def test_registry_quota_errors_http_and_unknown_bucketing():
    registry = MetricsRegistry()
    registry.record_quota_reservation(120.0, over_quota=False)
    registry.record_quota_reservation(60.0, over_quota=True)
    registry.record_quota_reservation(float("inf"), over_quota=False)
    registry.record_quota_refund(60.0)
    registry.record_error("auth")
    registry.record_error("user-controlled-label")
    registry.record_http("analyze", "POST", 202)
    registry.record_http("/v1/jobs/secret-job-id", "DELETE", 418)
    snap = registry.snapshot()
    assert snap["quota"]["reservations"] == {
        "within_quota": 2, "over_quota": 1}
    assert snap["quota"]["reserved_minutes"] == 3.0
    assert snap["quota"]["refunded_minutes"] == 1.0
    assert snap["quota"]["net_reserved_minutes"] == 2.0
    assert snap["errors"]["auth"] == 1
    assert snap["errors"]["other"] == 1
    text = registry.render_prometheus(
        queue_depth=3, running_jobs=1, model_ready=True)
    assert 'isghaa_errors_total{type="auth"} 1' in text
    assert 'isghaa_quota_reservations_total{over_quota="true"} 1' in text
    assert "isghaa_quota_reserved_seconds_total 180.000" in text
    assert "isghaa_quota_refunds_total 1" in text
    assert ('isghaa_http_requests_total{route="analyze",method="POST",'
            'status_class="2xx"} 1') in text
    assert "secret-job-id" not in text
    assert "user-controlled-label" not in text


def test_access_rule_token_or_loopback_only():
    assert is_loopback_peer("127.0.0.1")
    assert is_loopback_peer("::1")
    # Dual-stack stacks may report IPv4 peers in mapped form;
    # mapped loopback is local, mapped remote is not.
    assert is_loopback_peer("::ffff:127.0.0.1")
    assert not is_loopback_peer("::ffff:203.0.113.9")
    assert not is_loopback_peer("203.0.113.9")
    assert not is_loopback_peer(None)
    assert not is_loopback_peer("evil.example.com")
    # No token: loopback only, headers cannot help a remote peer.
    assert metrics_access_allowed(
        configured_token=None, authorization="Bearer whatever",
        x_metrics_token=None, peer="127.0.0.1")
    assert not metrics_access_allowed(
        configured_token=None, authorization=None,
        x_metrics_token=None, peer="203.0.113.9")
    # Token set: required even from loopback; bearer/header/basic.
    for kwargs in (
        {"authorization": f"Bearer {METRICS_TOKEN}"},
        {"x_metrics_token": METRICS_TOKEN},
        {"authorization": basic(METRICS_TOKEN)["Authorization"]},
    ):
        assert metrics_access_allowed(
            configured_token=METRICS_TOKEN, peer="203.0.113.9",
            authorization=kwargs.get("authorization"),
            x_metrics_token=kwargs.get("x_metrics_token"))
    assert not metrics_access_allowed(
        configured_token=METRICS_TOKEN, authorization=None,
        x_metrics_token=None, peer="127.0.0.1")
    assert not metrics_access_allowed(
        configured_token=METRICS_TOKEN,
        authorization="Bearer wrong-token-wrong-token",
        x_metrics_token=None, peer="127.0.0.1")


def test_metrics_token_config_validation_and_env(monkeypatch):
    with pytest.raises(ValueError, match="metrics_token"):
        Settings(metrics_token="short")
    monkeypatch.setenv("ISGHAA_METRICS_TOKEN", METRICS_TOKEN)
    assert Settings.from_env().metrics_token == METRICS_TOKEN


# -- end to end -----------------------------------------------------------

class FailingModel(FakeModel):
    async def analyze(self, audio_path, request):
        raise RuntimeError("boom at /secret/model/path")


def test_counters_errors_quota_and_no_leak(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        api_token="legacy-shared-secret-value",
        device_token_secret="d" * 64,
        metrics_token=METRICS_TOKEN,
        model_path="/secret/model/path",
        daily_quota_minutes=0.01,  # 0.6s: second 2s job is over quota
    )
    auth = {"Authorization": "Bearer legacy-shared-secret-value",
            "X-Client-Id": "secret-client-xyz"}
    with TestClient(create_app(settings)) as client:
        # Auth failure (counted), riwaya rejection (counted).
        assert client.post(
            "/v1/analyze",
            files={"file": ("secret-name.wav", make_wav_bytes(2.0),
                            "audio/wav")},
            data={"surah": 1, "ayah_start": 1, "ayah_end": 7},
        ).status_code == 401
        bad = client.post(
            "/v1/analyze",
            files={"file": ("secret-name.wav", make_wav_bytes(2.0),
                            "audio/wav")},
            data={"surah": 1, "ayah_start": 1, "ayah_end": 7,
                  "riwaya": "warsh"},
            headers=auth)
        assert bad.status_code == 422
        job_ids = []
        for _ in range(2):
            response = client.post(
                "/v1/analyze",
                files={"file": ("secret-name.wav", make_wav_bytes(2.0),
                                "audio/wav")},
                data={"surah": 1, "ayah_start": 1, "ayah_end": 7,
                      "riwaya": "hafs"},
                headers=auth)
            assert response.status_code == 202
            job_ids.append(response.json()["job_id"])
            import time as _time
            deadline = _time.time() + 5
            while True:
                body = client.get(
                    f"/v1/jobs/{job_ids[-1]}", headers=auth).json()
                if body["status"] in ("succeeded", "failed"):
                    break
                assert _time.time() < deadline
                _time.sleep(0.02)
            assert body["status"] == "succeeded"
        client.get("/health")

        # Token required everywhere on the metrics surface.
        for path in ("/metrics", "/admin/monitor", "/admin/monitor.json"):
            denied = client.get(path)
            assert denied.status_code == 401, path
            assert denied.json()["detail"]["code"] == "METRICS_UNAUTHORIZED"
        assert client.get("/admin/monitor").headers[
            "www-authenticate"].startswith("Basic")

        metrics = client.get(
            "/metrics",
            headers={"Authorization": f"Bearer {METRICS_TOKEN}"}).text
        payload = client.get(
            "/admin/monitor.json",
            headers={"X-Metrics-Token": METRICS_TOKEN}).json()
        page = client.get("/admin/monitor", headers=basic(METRICS_TOKEN))

    assert 'isghaa_analysis_requests_total{outcome="accepted"} 2' in metrics
    assert 'isghaa_analysis_jobs_total{outcome="succeeded"} 2' in metrics
    assert 'isghaa_errors_total{type="auth"} 1' in metrics
    assert ('isghaa_errors_total{type="riwaya_not_supported"} 1'
            in metrics)
    assert 'isghaa_quota_reservations_total{over_quota="false"} 1' in metrics
    assert 'isghaa_quota_reservations_total{over_quota="true"} 1' in metrics
    assert "isghaa_quota_reserved_seconds_total 4.000" in metrics
    assert ('isghaa_http_requests_total{route="health",method="GET",'
            'status_class="2xx"} 1') in metrics
    assert payload["jobs"]["succeeded"] == 2
    assert payload["jobs"]["success_rate"] == 1.0
    assert payload["quota"]["reservations"] == {
        "within_quota": 1, "over_quota": 1}
    assert payload["quota"]["daily_limit_minutes"] == 0.01
    assert payload["queue"]["depth"] == 0
    assert payload["errors"]["auth"] == 1
    assert page.status_code == 200
    assert "monitor.json" in page.text
    assert "textContent" in page.text
    assert "innerHTML" not in page.text
    assert "http://" not in page.text and "https://" not in page.text
    assert "default-src 'none'" in page.headers["content-security-policy"]
    assert page.headers["x-frame-options"] == "DENY"

    for leaked in ("secret-client-xyz", "secret-name.wav",
                   "legacy-shared-secret-value", "d" * 64,
                   METRICS_TOKEN, "/secret/model/path", *job_ids):
        assert leaked not in metrics
        assert leaked not in page.text
        assert leaked not in str(payload)


def test_failed_job_counts_error_and_refund(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, model=FailingModel())) as client:
        response = post_analyze(client)
        assert response.status_code == 202
        assert wait_for_job(
            client, response.json()["job_id"])["status"] == "failed"
        payload = client.get("/admin/monitor.json").json()  # loopback
        metrics = client.get("/metrics").text
    assert payload["jobs"]["failed"] == 1
    assert payload["jobs"]["success_rate"] == 0.0
    assert payload["errors"]["analysis_failed"] == 1
    assert payload["quota"]["refunds"] == 1
    assert payload["quota"]["refunded_seconds"] == 2.0
    assert payload["quota"]["net_reserved_minutes"] == 0.0
    assert 'isghaa_errors_total{type="analysis_failed"} 1' in metrics
    assert "/secret/model/path" not in metrics


def test_no_token_remote_peer_denied_loopback_allowed(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings),
                    client=("203.0.113.9", 1234)) as remote:
        for path in ("/metrics", "/admin/monitor", "/admin/monitor.json"):
            assert remote.get(path).status_code == 401, path
        # Spoofed forwarding header must not grant access.
        assert remote.get(
            "/metrics",
            headers={"X-Forwarded-For": "127.0.0.1"}).status_code == 401
        assert remote.get("/health").status_code == 200
    with TestClient(create_app(settings),
                    client=("127.0.0.1", 1234)) as local:
        assert local.get("/metrics").status_code == 200
        assert local.get("/admin/monitor").status_code == 200
        assert local.get("/admin/monitor.json").status_code == 200


class CountingQueue:
    """Queue stub whose depth read is a (counted) store round-trip.

    Each read returns a different depth, so a cached snapshot is
    visible as the same value on every surface."""

    def __init__(self, *, fail=False):
        self.reads = 0
        self.fail = fail

    @property
    def depth(self):
        self.reads += 1
        if self.fail:
            raise RuntimeError("store unreachable")
        return self.reads

    @property
    def running(self):
        return 0

    async def start(self):
        pass

    async def stop(self):
        return []

    def prune_finished(self, retention_seconds):
        return 0

    def get(self, job_id):
        return None


def test_queue_snapshot_cached_across_ops_surfaces(tmp_audio_dir):
    # /health + /ready are unauthenticated and /metrics +
    # monitor are scraped/polled: together they must cost at
    # most one store read per TTL, not one per request (a
    # polling flood must not pin the durable store / event
    # loop). Labelled fake model; aggregate values only.
    queue = CountingQueue()
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, queue=queue)) as client:
        assert client.get("/health").json()["queue_depth"] == 1
        assert client.get("/ready").json()["queue_depth"] == 1
        assert "isghaa_queue_depth 1" in client.get("/metrics").text
        payload = client.get("/admin/monitor.json").json()
        assert payload["queue"]["depth"] == 1
    assert queue.reads == 1


def test_queue_snapshot_failure_cached_and_ready_503(tmp_audio_dir):
    # A down store: health stays 200 (liveness), ready goes 503,
    # metrics say store_ok 0 — and the failure is cached too, so
    # scrapes during an outage do not each pay the store timeout.
    queue = CountingQueue(fail=True)
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, queue=queue)) as client:
        health = client.get("/health")
        assert health.status_code == 200
        assert health.json()["store_ok"] is False
        assert health.json()["queue_depth"] is None
        ready = client.get("/ready")
        assert ready.status_code == 503
        assert ready.json()["store_ok"] is False
        assert "isghaa_store_ok 0" in client.get("/metrics").text
        payload = client.get("/admin/monitor.json").json()
        assert payload["status"] == "store_unavailable"
        assert payload["alerts"]["overall"] == "critical"
    assert queue.reads == 1


def test_metrics_disabled_disables_monitor_too(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
                        metrics_enabled=False, metrics_token=METRICS_TOKEN)
    with TestClient(create_app(settings)) as client:
        for path in ("/metrics", "/admin/monitor", "/admin/monitor.json"):
            response = client.get(
                path,
                headers={"Authorization": f"Bearer {METRICS_TOKEN}"})
            assert response.status_code == 404, path
            assert response.json()["detail"]["code"] == "METRICS_DISABLED"
        assert client.get("/health").status_code == 200
