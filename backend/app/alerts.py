# SPDX-License-Identifier: AGPL-3.0-or-later
"""Local alert evaluation over aggregate metrics (no sending).

This is the in-process half of alerting: it turns the same
aggregate snapshot behind ``/admin/monitor.json`` into a fixed
vocabulary of alert states (``ok`` / ``notice`` / ``warning`` /
``critical`` / ``warming_up``) that the local dashboard shows and
``scripts/check_alerts.py`` can turn into an exit code for a
local cron/systemd timer. It deliberately sends nothing anywhere:
no webhook, email, or external service is contacted, so using it
cannot leak operational data off the box. Continuous alerting in
production is the Prometheus rules in ``ops/prometheus-alerts.yml``
(scraping ``/metrics``), which mirror these thresholds; this
evaluator exists so a single free/local deployment still gets an
honest, testable alert state without running Prometheus.

Design points a reviewer should check:

* Counter-based checks (job failure rate, queue-full and
  rate-limited rejections) are computed as *deltas over a rolling
  window* of samples, never from lifetime totals — a failure an
  hour ago must not keep an alert firing forever, and a fresh
  process must not fire on history it never saw. Until the window
  spans ``min_window_span_seconds`` those checks report
  ``warming_up`` instead of guessing.
* A minimum finished-job sample guards the failure *rate*: 1
  failure out of 1 job is noise, not a 100% outage.
* Samples are coalesced (at most one per second, capped count),
  so polling the dashboard in a tight loop cannot grow memory.
* Counter resets (process restart between samples) are treated
  as "delta = current value", the standard Prometheus reading.
* Everything emitted is a fixed code + numbers. No identities,
  job ids, paths, error messages, or configuration values.
* A fake model is a permanent ``notice`` (never silently "ok"):
  local numbers from it are not production capacity, and a fake
  model reaching production is exactly what an operator must see.
"""
from __future__ import annotations

import math
import threading
import time
from collections import deque
from dataclasses import dataclass

SEVERITIES = ("ok", "notice", "warning", "critical")
_RANK = {name: rank for rank, name in enumerate(SEVERITIES)}


@dataclass(frozen=True)
class AlertThresholds:
    """Operator thresholds; defaults mirror docs/production-runbook.md §8.

    Ratios are fractions in (0, 1]. Counts are per rolling window.
    Tune from the first real production baseline — these defaults
    are starting points, not measured production truth.
    """

    window_seconds: float = 300.0
    min_window_span_seconds: float = 30.0
    queue_warning_ratio: float = 0.70
    queue_critical_ratio: float = 0.90
    # All workers busy with work waiting, sustained this long.
    concurrency_sustained_seconds: float = 60.0
    failure_rate_warning: float = 0.10
    failure_rate_critical: float = 0.50
    failure_min_finished: int = 10
    queue_full_warning_count: int = 1
    queue_full_critical_count: int = 10
    rate_limited_warning_count: int = 30

    def __post_init__(self) -> None:
        for name in ("window_seconds", "min_window_span_seconds",
                     "concurrency_sustained_seconds"):
            value = getattr(self, name)
            if not math.isfinite(value) or value <= 0:
                raise ValueError(f"{name} must be positive and finite")
        if self.min_window_span_seconds > self.window_seconds:
            raise ValueError(
                "min_window_span_seconds must not exceed window_seconds")
        for warn, crit in (
            ("queue_warning_ratio", "queue_critical_ratio"),
            ("failure_rate_warning", "failure_rate_critical"),
        ):
            w, c = getattr(self, warn), getattr(self, crit)
            if not (0 < w < c <= 1):
                raise ValueError(f"need 0 < {warn} < {crit} <= 1")
        for name in ("failure_min_finished", "queue_full_warning_count",
                     "queue_full_critical_count",
                     "rate_limited_warning_count"):
            if getattr(self, name) <= 0:
                raise ValueError(f"{name} must be positive")
        if self.queue_full_warning_count >= self.queue_full_critical_count:
            raise ValueError(
                "queue_full_warning_count must be below "
                "queue_full_critical_count")


def _counter_delta(current: float, previous: float) -> float:
    """Delta of a monotonic counter; a reset reads as the new value."""
    return current - previous if current >= previous else current


class AlertEvaluator:
    """Stateful rolling-window evaluator; one per app process.

    ``clock`` is injectable for tests. Evaluation happens when the
    monitor payload is built (dashboard poll / local checker), so
    between polls no alert state changes — the Prometheus rules
    are the continuous path, this is the local one. That limit is
    stated in the payload (``window_span_seconds``) rather than
    hidden.
    """

    _MAX_SAMPLES = 1000
    _MIN_SAMPLE_GAP_SECONDS = 1.0

    def __init__(
        self,
        thresholds: AlertThresholds | None = None,
        *,
        clock=time.monotonic,
    ) -> None:
        self._thresholds = thresholds or AlertThresholds()
        self._clock = clock
        self._lock = threading.Lock()
        # (timestamp, finished, failed_or_timeout, queue_full, rate_limited)
        self._samples: deque[tuple[float, float, float, float, float]] = deque()
        self._saturated_since: float | None = None

    def evaluate(
        self,
        *,
        snapshot: dict,
        readiness: dict,
        queue_depth: int | None,
        running_jobs: int | None,
        store_ok: bool,
        is_fake_model: bool,
        max_concurrency: int,
        queue_max_size: int,
    ) -> dict:
        t = self._thresholds
        now = self._clock()
        jobs = snapshot.get("jobs", {})
        requests = snapshot.get("requests", {})
        errors = snapshot.get("errors", {})
        finished = float(sum(jobs.values()))
        failed = float(jobs.get("failed", 0) + jobs.get("timeout", 0))
        queue_full = float(requests.get("queue_full", 0))
        rate_limited = float(errors.get("rate_limited", 0))

        with self._lock:
            sample = (now, finished, failed, queue_full, rate_limited)
            if (not self._samples
                    or now - self._samples[-1][0]
                    >= self._MIN_SAMPLE_GAP_SECONDS):
                self._samples.append(sample)
            # Else: coalesce by *dropping* the sample, never by
            # replacing the previous one. Replacing moved the
            # window anchor forward on every poll, so polling
            # faster than the gap (several dashboard tabs, a tight
            # checker loop) kept the span at ~0 and the counter
            # checks in warming_up forever, however long it ran.
            # Nothing is lost by dropping: this evaluation's
            # deltas use the current counters, not the sample.
            cutoff = now - t.window_seconds
            # Keep the newest pre-window sample as the delta anchor
            # (up to twice the window old). Pruning every sample
            # older than the window broke the documented cron use:
            # a checker polling every ~5 minutes (the window) plus
            # a second of jitter found its only previous sample
            # just past the cutoff, pruned it, and stayed in
            # warming_up forever — counter alerts could never fire,
            # however bad things were. The anchor's real age is
            # reported as window_span_seconds, and an anchor older
            # than twice the window is dropped rather than letting
            # a day-old delta fire today's alert.
            while (len(self._samples) > 1
                    and self._samples[0][0] < cutoff
                    and self._samples[1][0] < cutoff):
                self._samples.popleft()
            if (len(self._samples) > 1
                    and now - self._samples[0][0]
                    > 2 * t.window_seconds):
                self._samples.popleft()
            while len(self._samples) > self._MAX_SAMPLES:
                self._samples.popleft()
            oldest = self._samples[0]
            span = max(0.0, now - oldest[0])

            saturated = (
                running_jobs is not None
                and queue_depth is not None
                and max_concurrency > 0
                and running_jobs >= max_concurrency
                and queue_depth > 0
            )
            if saturated:
                if self._saturated_since is None:
                    self._saturated_since = now
                saturated_for = now - self._saturated_since
            else:
                self._saturated_since = None
                saturated_for = 0.0

        checks: list[dict] = []

        def add(code: str, status: str, value, threshold) -> None:
            checks.append({
                "code": code,
                "status": status,
                "value": value,
                "threshold": threshold,
            })

        # -- gauges: immediate, no window needed -------------------
        add("store_unavailable",
            "critical" if not store_ok else "ok",
            0 if store_ok else 1, 0)
        warmup_state = readiness.get("warmup_state")
        if warmup_state == "failed":
            add("model_not_ready", "critical", warmup_state, "ready")
        elif warmup_state == "pending":
            add("model_not_ready", "warning", warmup_state, "ready")
        elif warmup_state == "disabled":
            # Readiness does not prove the weights; say so, quietly.
            add("model_not_ready", "notice", warmup_state, "ready")
        else:
            add("model_not_ready", "ok", warmup_state, "ready")
        add("fake_model",
            "notice" if is_fake_model else "ok",
            1 if is_fake_model else 0, 0)

        if queue_depth is None:
            # Unknown is not ok: depth unreadable while the store
            # claims health is its own warning (store_unavailable
            # already covers the store-down case as critical).
            add("queue_saturation",
                "critical" if not store_ok else "warning",
                None, t.queue_warning_ratio)
        elif queue_max_size > 0:
            ratio = queue_depth / queue_max_size
            status = (
                "critical" if ratio >= t.queue_critical_ratio
                else "warning" if ratio >= t.queue_warning_ratio
                else "ok"
            )
            add("queue_saturation", status, round(ratio, 4),
                t.queue_warning_ratio)
        else:
            add("queue_saturation", "warning", None,
                t.queue_warning_ratio)

        add("concurrency_saturated",
            "warning"
            if saturated_for >= t.concurrency_sustained_seconds
            else "ok",
            round(saturated_for, 1), t.concurrency_sustained_seconds)

        # -- counter deltas over the rolling window ----------------
        if span < t.min_window_span_seconds:
            for code, threshold in (
                ("job_failure_rate", t.failure_rate_warning),
                ("queue_full_rejections", t.queue_full_warning_count),
                ("rate_limited_spike", t.rate_limited_warning_count),
            ):
                add(code, "warming_up", None, threshold)
        else:
            d_finished = _counter_delta(finished, oldest[1])
            d_failed = _counter_delta(failed, oldest[2])
            if d_finished < t.failure_min_finished:
                add("job_failure_rate", "ok", None,
                    t.failure_rate_warning)
            else:
                rate = d_failed / d_finished
                status = (
                    "critical" if rate >= t.failure_rate_critical
                    else "warning" if rate >= t.failure_rate_warning
                    else "ok"
                )
                add("job_failure_rate", status, round(rate, 4),
                    t.failure_rate_warning)

            d_queue_full = _counter_delta(queue_full, oldest[3])
            status = (
                "critical"
                if d_queue_full >= t.queue_full_critical_count
                else "warning"
                if d_queue_full >= t.queue_full_warning_count
                else "ok"
            )
            add("queue_full_rejections", status, int(d_queue_full),
                t.queue_full_warning_count)

            d_rate_limited = _counter_delta(rate_limited, oldest[4])
            add("rate_limited_spike",
                "warning"
                if d_rate_limited >= t.rate_limited_warning_count
                else "ok",
                int(d_rate_limited), t.rate_limited_warning_count)

        active = [c for c in checks
                  if c["status"] in ("notice", "warning", "critical")]
        overall = "ok"
        for check in active:
            if _RANK[check["status"]] > _RANK[overall]:
                overall = check["status"]
        if overall == "ok" and any(
                c["status"] == "warming_up" for c in checks):
            # Unknown must not read as ok: with a real model (no
            # fake-model notice to mask it) the first polls after
            # startup — or a checker whose poll gap is too long —
            # reported overall "ok" while every counter check was
            # still warming_up and could not have fired.
            overall = "warming_up"
        return {
            "overall": overall,
            "window_seconds": t.window_seconds,
            "window_span_seconds": round(span, 1),
            "active": active,
            "checks": checks,
        }
