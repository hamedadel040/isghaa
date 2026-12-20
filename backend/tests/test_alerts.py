# SPDX-License-Identifier: AGPL-3.0-or-later
"""Local alerting layer: evaluator, Prometheus rules, checker CLI.

The contract under test: alerts are computed from aggregate
counters over a rolling window (never lifetime totals, never
identities), unknown/warming states never read as ok, a fake
model is always a visible notice, and nothing is sent anywhere.
"""
import importlib.util
import re
from pathlib import Path

import pytest
import yaml
from fastapi.testclient import TestClient

from app.alerts import AlertEvaluator, AlertThresholds
from app.config import Settings
from app.main import create_app
from app.metrics import MetricsRegistry

BACKEND = Path(__file__).resolve().parent.parent
_spec = importlib.util.spec_from_file_location(
    "check_alerts", BACKEND / "scripts" / "check_alerts.py")
check_alerts = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check_alerts)


def snapshot(*, succeeded=0, failed=0, timeout=0, queue_full=0,
             rate_limited=0):
    return {
        "jobs": {"succeeded": succeeded, "failed": failed,
                 "timeout": timeout, "cancelled": 0},
        "requests": {"accepted": 0, "idempotent_replay": 0,
                     "queue_full": queue_full, "model_not_ready": 0},
        "errors": {"rate_limited": rate_limited},
    }


class Clock:
    def __init__(self):
        self.now = 1000.0

    def __call__(self):
        return self.now


def evaluate(evaluator, snap=None, **overrides):
    kwargs = dict(
        snapshot=snap or snapshot(),
        readiness={"warmup_state": "ready", "model_ready": True,
                   "warmup_duration_seconds": 1.0},
        queue_depth=0, running_jobs=0, store_ok=True,
        is_fake_model=False, max_concurrency=2, queue_max_size=100,
    )
    kwargs.update(overrides)
    return evaluator.evaluate(**kwargs)


def by_code(result):
    return {c["code"]: c for c in result["checks"]}


# -- thresholds validation ----------------------------------------------

@pytest.mark.parametrize("kwargs", [
    {"window_seconds": 0},
    {"min_window_span_seconds": 9999.0},
    {"queue_warning_ratio": 0.9, "queue_critical_ratio": 0.9},
    {"failure_rate_warning": 0.6, "failure_rate_critical": 0.5},
    {"failure_min_finished": 0},
    {"queue_full_warning_count": 10, "queue_full_critical_count": 10},
])
def test_thresholds_reject_nonsense(kwargs):
    with pytest.raises(ValueError):
        AlertThresholds(**kwargs)


# -- gauge alerts ---------------------------------------------------------

def test_fake_model_is_notice_never_silent_ok():
    result = evaluate(AlertEvaluator(clock=Clock()), is_fake_model=True)
    assert result["overall"] == "notice"
    assert by_code(result)["fake_model"]["status"] == "notice"


def test_store_down_and_warmup_states():
    clock = Clock()
    ev = AlertEvaluator(clock=clock)
    result = evaluate(ev, store_ok=False, queue_depth=None,
                      running_jobs=None)
    assert result["overall"] == "critical"
    assert by_code(result)["store_unavailable"]["status"] == "critical"
    assert by_code(result)["queue_saturation"]["status"] == "critical"

    failed = evaluate(ev, readiness={"warmup_state": "failed"})
    assert by_code(failed)["model_not_ready"]["status"] == "critical"
    pending = evaluate(ev, readiness={"warmup_state": "pending"})
    assert by_code(pending)["model_not_ready"]["status"] == "warning"
    disabled = evaluate(ev, readiness={"warmup_state": "disabled"})
    assert by_code(disabled)["model_not_ready"]["status"] == "notice"


def test_queue_saturation_ratios_and_unknown_depth():
    ev = AlertEvaluator(clock=Clock())
    assert by_code(evaluate(ev, queue_depth=69))[
        "queue_saturation"]["status"] == "ok"
    assert by_code(evaluate(ev, queue_depth=70))[
        "queue_saturation"]["status"] == "warning"
    assert by_code(evaluate(ev, queue_depth=95))[
        "queue_saturation"]["status"] == "critical"
    # Unknown depth with a healthy store is a warning, not ok.
    assert by_code(evaluate(ev, queue_depth=None))[
        "queue_saturation"]["status"] == "warning"


def test_concurrency_saturation_needs_sustained_time():
    clock = Clock()
    ev = AlertEvaluator(
        AlertThresholds(concurrency_sustained_seconds=60.0), clock=clock)
    busy = dict(queue_depth=3, running_jobs=2)
    assert by_code(evaluate(ev, **busy))[
        "concurrency_saturated"]["status"] == "ok"
    clock.now += 59
    assert by_code(evaluate(ev, **busy))[
        "concurrency_saturated"]["status"] == "ok"
    clock.now += 2
    assert by_code(evaluate(ev, **busy))[
        "concurrency_saturated"]["status"] == "warning"
    # One idle sample resets the sustained clock.
    evaluate(ev, queue_depth=0, running_jobs=0)
    assert by_code(evaluate(ev, **busy))[
        "concurrency_saturated"]["status"] == "ok"


# -- rolling-window counter alerts ----------------------------------------

def test_counter_alerts_warm_up_then_use_window_deltas():
    clock = Clock()
    ev = AlertEvaluator(clock=clock)
    # Lifetime history at first sight must not fire anything:
    # the window has no span yet.
    first = evaluate(ev, snapshot(succeeded=0, failed=100,
                                  queue_full=50, rate_limited=100))
    assert by_code(first)["job_failure_rate"]["status"] == "warming_up"
    assert by_code(first)["queue_full_rejections"]["status"] == "warming_up"
    # 60s later, no *new* failures: deltas are zero, so ok even
    # though lifetime totals look terrible.
    clock.now += 60
    second = evaluate(ev, snapshot(succeeded=20, failed=100,
                                   queue_full=50, rate_limited=100))
    assert by_code(second)["job_failure_rate"]["status"] == "ok"
    assert by_code(second)["queue_full_rejections"]["status"] == "ok"
    assert second["overall"] == "ok"


def test_failure_rate_min_sample_and_severities():
    clock = Clock()
    ev = AlertEvaluator(clock=clock)
    evaluate(ev, snapshot())
    clock.now += 60
    # 1/1 failed is below the minimum sample: no page.
    small = evaluate(ev, snapshot(failed=1))
    assert by_code(small)["job_failure_rate"]["status"] == "ok"
    # Window still anchored at the first sample: 2 failed of 12.
    clock.now += 60
    warn = evaluate(ev, snapshot(succeeded=10, failed=2))
    assert by_code(warn)["job_failure_rate"]["status"] == "warning"
    clock.now += 60
    crit = evaluate(ev, snapshot(succeeded=10, failed=12))
    assert by_code(crit)["job_failure_rate"]["status"] == "critical"
    assert crit["overall"] == "critical"


def test_queue_full_and_rate_limited_window_counts():
    clock = Clock()
    ev = AlertEvaluator(clock=clock)
    evaluate(ev, snapshot())
    clock.now += 60
    result = evaluate(ev, snapshot(queue_full=3, rate_limited=31))
    assert by_code(result)["queue_full_rejections"]["status"] == "warning"
    assert by_code(result)["rate_limited_spike"]["status"] == "warning"
    clock.now += 60
    result = evaluate(ev, snapshot(queue_full=12, rate_limited=31))
    assert by_code(result)["queue_full_rejections"]["status"] == "critical"


def test_frequent_polling_cannot_suppress_counter_alerts():
    # Polling faster than the 1s sample gap (several dashboard
    # tabs, a tight checker loop) must not keep the window span
    # at ~0: coalescing drops the extra sample, it does not move
    # the anchor. Before the fix this stayed warming_up forever
    # while every job failed.
    clock = Clock()
    ev = AlertEvaluator(clock=clock)
    result = None
    for i in range(240):  # every 0.5s for 120s, all jobs failing
        result = evaluate(ev, snapshot(failed=i))
        clock.now += 0.5
    assert result["window_span_seconds"] > 30
    assert by_code(result)["job_failure_rate"]["status"] == "critical"
    assert result["overall"] == "critical"
    assert len(ev._samples) <= 121  # still coalesced, bounded


def test_counter_reset_reads_as_new_value_and_samples_coalesce():
    clock = Clock()
    ev = AlertEvaluator(clock=clock)
    evaluate(ev, snapshot(succeeded=100, failed=0))
    clock.now += 60
    # Restart: counters drop. Delta = current (5 finished, all
    # failed) but below min sample, so still no failure alert.
    result = evaluate(ev, snapshot(succeeded=0, failed=5))
    assert by_code(result)["job_failure_rate"]["status"] == "ok"
    # Polling burst inside one second coalesces, never grows.
    for _ in range(50):
        evaluate(ev, snapshot(succeeded=0, failed=5))
    assert len(ev._samples) <= 3


# -- metrics gauges + Prometheus rules ------------------------------------

def test_capacity_health_gauges_rendered_only_when_supplied():
    registry = MetricsRegistry()
    bare = registry.render_prometheus(
        queue_depth=0, running_jobs=0, model_ready=True)
    assert "isghaa_queue_capacity" not in bare
    assert "isghaa_model_warmup_disabled" not in bare
    full = registry.render_prometheus(
        queue_depth=5, running_jobs=2, model_ready=False,
        queue_capacity=100, max_concurrency=2,
        store_ok=False, is_fake_model=True, warmup_disabled=True)
    assert "isghaa_queue_capacity 100" in full
    assert "isghaa_max_concurrency 2" in full
    assert "isghaa_store_ok 0" in full
    assert "isghaa_fake_model 1" in full
    assert "isghaa_model_warmup_disabled 1" in full


def test_prometheus_rules_reference_real_metrics():
    rules_doc = yaml.safe_load(
        (BACKEND / "ops" / "prometheus-alerts.yml").read_text(
            encoding="utf-8"))
    rules = [rule for group in rules_doc["groups"]
             for rule in group["rules"]]
    assert len(rules) >= 10
    names = [r["alert"] for r in rules]
    assert len(names) == len(set(names))
    rendered = MetricsRegistry().render_prometheus(
        queue_depth=0, running_jobs=0, model_ready=True,
        queue_capacity=100, max_concurrency=2,
        store_ok=True, is_fake_model=False, warmup_disabled=False)
    exported = set(re.findall(r"^(isghaa_[a-z_]+)", rendered, re.M))
    for rule in rules:
        assert rule["labels"]["severity"] in ("warning", "critical")
        assert rule["annotations"]["summary"]
        assert "for" in rule
        referenced = set(re.findall(r"isghaa_[a-z_]+", rule["expr"]))
        # Histogram base name is exported as _bucket/_count/_sum.
        referenced = {
            name + "_bucket"
            if name == "isghaa_analysis_duration_seconds" else name
            for name in referenced
        }
        assert referenced <= exported, (
            rule["alert"], referenced - exported)


def test_sparse_polling_anchor_keeps_counter_alerts_alive():
    # A checker polling every ~5 minutes (the window) plus jitter
    # used to prune its only previous sample as just-past-cutoff
    # and stay warming_up forever: counter alerts could never
    # fire. The newest pre-window sample is kept as anchor (up to
    # twice the window old), so a 302s cadence still evaluates.
    clock = Clock()
    ev = AlertEvaluator(clock=clock)
    failed = 0
    result = None
    for _ in range(4):
        failed += 20
        result = evaluate(ev, snapshot(failed=failed))
        clock.now += 302
    assert by_code(result)["job_failure_rate"]["status"] == "critical"
    assert result["overall"] == "critical"
    assert result["window_span_seconds"] >= 300
    # But an anchor far older than the window is dropped, not
    # stretched: an hourly poller gets warming_up (unknown),
    # never a day-old delta firing as if it were current.
    clock = Clock()
    ev = AlertEvaluator(clock=clock)
    evaluate(ev, snapshot())
    clock.now += 3600
    stale = evaluate(ev, snapshot(failed=100))
    assert by_code(stale)["job_failure_rate"]["status"] == "warming_up"
    assert stale["overall"] == "warming_up"


def test_overall_warming_up_never_reads_ok():
    # Real model, everything else green, counter window too
    # short: overall must say warming_up, not ok — ok would claim
    # checks passed that could not have fired yet.
    clock = Clock()
    ev = AlertEvaluator(clock=clock)
    first = evaluate(ev, snapshot(failed=100))
    assert first["overall"] == "warming_up"
    clock.now += 60
    second = evaluate(ev, snapshot(succeeded=20, failed=100))
    assert second["overall"] == "ok"


def test_threshold_boundaries_fire_at_exact_value():
    # Local evaluator and Prometheus rules agree at the boundary:
    # exactly 70% queue / 10% / 50% failure rate fires (>=).
    ev = AlertEvaluator(clock=Clock())
    result = evaluate(ev, queue_depth=70, queue_max_size=100)
    assert by_code(result)["queue_saturation"]["status"] == "warning"
    clock = Clock()
    ev = AlertEvaluator(clock=clock)
    evaluate(ev, snapshot())
    clock.now += 60
    warn = evaluate(ev, snapshot(succeeded=9, failed=1))
    assert by_code(warn)["job_failure_rate"]["status"] == "warning"
    clock.now += 60
    crit = evaluate(ev, snapshot(succeeded=9, failed=9))
    # Window delta: 18 finished, 9 failed = exactly 50%.
    assert by_code(crit)["job_failure_rate"]["status"] == "critical"
    rules_text = (BACKEND / "ops" / "prometheus-alerts.yml").read_text(
        encoding="utf-8")
    for expr in (">= 0.70", ">= 0.90", ">= 0.10", ">= 0.50"):
        assert expr in rules_text


# -- checker CLI ------------------------------------------------------------

def test_checker_url_validation():
    assert check_alerts.validate_url(
        "http://127.0.0.1:8000", allow_remote=False
    ) == "http://127.0.0.1:8000/admin/monitor.json"
    assert check_alerts.validate_url(
        "http://localhost:8000/admin/monitor.json", allow_remote=False
    ).endswith("/admin/monitor.json")
    with pytest.raises(ValueError):
        check_alerts.validate_url(
            "http://203.0.113.9:8000", allow_remote=False)
    with pytest.raises(ValueError):  # remote must be https
        check_alerts.validate_url(
            "http://example.com", allow_remote=True)
    assert check_alerts.validate_url(
        "https://example.com", allow_remote=True
    ) == "https://example.com/admin/monitor.json"
    with pytest.raises(ValueError):  # no embedded credentials
        check_alerts.validate_url(
            "http://user:pass@127.0.0.1:8000", allow_remote=False)
    # Trailing-dot localhost is still this box.
    assert check_alerts.validate_url(
        "http://localhost.:8000", allow_remote=False
    ) == "http://localhost.:8000/admin/monitor.json"
    # IPv4-mapped loopback is loopback, matching the server-side
    # gate in app/monitor.py (is_loopback is False for the mapped
    # form without normalisation).
    assert check_alerts.validate_url(
        "http://[::ffff:127.0.0.1]:8000", allow_remote=False
    ).endswith("/admin/monitor.json")


def test_checker_exit_codes_never_green_on_garbage():
    assert check_alerts.evaluate_payload(None)[0] == 3
    assert check_alerts.evaluate_payload({})[0] == 3
    assert check_alerts.evaluate_payload(
        {"alerts": {"overall": "banana", "active": []}})[0] == 3
    # warming_up is unknown-yet, not ok: exit 3, never green.
    assert check_alerts.evaluate_payload(
        {"alerts": {"overall": "warming_up", "active": [],
                    "checks": [{"code": "job_failure_rate",
                                "status": "warming_up"}],
                    "window_span_seconds": 0}})[0] == 3
    for overall, code in (("ok", 0), ("notice", 0),
                          ("warning", 1), ("critical", 2)):
        payload = {"model": {"is_fake": True},
                   "alerts": {"overall": overall, "active": [],
                              "checks": [], "window_span_seconds": 60}}
        assert check_alerts.evaluate_payload(payload)[0] == code
    # Garbage shapes are exit 3, never a traceback (which cron
    # reads as exit 1 = warning) and never green: non-string
    # status/code, non-dict model, an "active" entry that is not
    # an alert severity, and an overall that hides a worse
    # active alert.
    for payload in (
        {"alerts": {"overall": "ok",
                    "active": [{"code": "x", "status": 123}]}},
        {"alerts": {"overall": "ok",
                    "active": [{"code": 7, "status": "critical"}]}},
        {"model": ["x"], "alerts": {"overall": "ok", "active": []}},
        {"alerts": {"overall": "ok",
                    "active": [{"code": "x", "status": "ok"}]}},
        {"alerts": {"overall": "ok",
                    "active": [{"code": "x", "status": "critical"}]}},
        {"alerts": {"overall": "notice",
                    "active": [{"code": "x", "status": "warning"}]}},
    ):
        assert check_alerts.evaluate_payload(payload)[0] == 3, payload


# -- end to end through the monitor payload ---------------------------------

def test_monitor_payload_carries_alerts_and_fake_notice(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir,
                        allow_unauthenticated=True)
    with TestClient(create_app(settings)) as client:
        payload = client.get("/admin/monitor.json").json()
        metrics = client.get("/metrics").text
        page = client.get("/admin/monitor").text
    # Default model is the labelled fake: notice, never silent ok.
    assert payload["alerts"]["overall"] == "notice"
    codes = {c["code"]: c["status"]
             for c in payload["alerts"]["checks"]}
    assert codes["fake_model"] == "notice"
    assert codes["store_unavailable"] == "ok"
    assert codes["job_failure_rate"] == "warming_up"
    assert "isghaa_fake_model 1" in metrics
    assert "isghaa_store_ok 1" in metrics
    assert "isghaa_model_warmup_disabled 0" in metrics
    assert "isghaa_queue_capacity" in metrics
    assert 'id="alerts"' in page
    assert "innerHTML" not in page


def test_warmup_disabled_is_visible_in_metrics_and_alerts(tmp_audio_dir):
    # model_ready reads 1 with warmup disabled (lazy load), so
    # the disabled state needs its own gauge for the Prometheus
    # path, mirroring the local evaluator's notice. Labelled
    # fake model only; this proves visibility, not capacity.
    settings = Settings(tmp_dir=tmp_audio_dir,
                        allow_unauthenticated=True, model_warmup=False)
    with TestClient(create_app(settings)) as client:
        ready = client.get("/ready")
        metrics = client.get("/metrics").text
        payload = client.get("/admin/monitor.json").json()
    assert ready.status_code == 200
    assert ready.json()["warmup_state"] == "disabled"
    assert "isghaa_model_ready 1" in metrics
    assert "isghaa_model_warmup_disabled 1" in metrics
    codes = {c["code"]: c["status"]
             for c in payload["alerts"]["checks"]}
    assert codes["model_not_ready"] == "notice"
