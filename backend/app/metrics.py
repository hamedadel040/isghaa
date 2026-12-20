# SPDX-License-Identifier: AGPL-3.0-or-later
"""Basic operational metrics + model readiness state.

Deliberately dependency-free (no prometheus_client): a small
thread-safe registry rendered as Prometheus text exposition, which
any scraper (Prometheus, Grafana Alloy, a curl in a health check)
already understands.

Safety contract: label values come only from fixed outcome enums
in this module — never from user input, identities, job ids, file
paths, or configuration values — so /metrics cannot leak secrets
or personal data and cannot be cardinality-bombed by clients.
Counters are per-process and reset on restart (standard Prometheus
counter semantics; use rate()/increase() across restarts). With
multiple replicas each process exposes its own /metrics; aggregate
in the scraper, not here.
"""
from __future__ import annotations

import math
import threading
import time

# Fixed label vocabularies. Anything outside these is a bug in the
# caller and is bucketed as "other" rather than rendered verbatim.
REQUEST_OUTCOMES = (
    "accepted", "idempotent_replay", "queue_full",
    "identity_queue_limit", "model_not_ready",
)
JOB_OUTCOMES = ("succeeded", "failed", "timeout", "cancelled")
WARMUP_OUTCOMES = ("succeeded", "failed")
# Error *types*, never error messages/codes from clients: the API
# layer maps its fixed error codes onto this vocabulary.
ERROR_TYPES = (
    "auth", "rate_limited", "validation", "riwaya_not_supported",
    "audio", "not_found", "method_not_allowed", "disabled",
    "queue_full", "identity_queue_limit", "model_not_ready",
    "store_unavailable",
    "idempotency_conflict", "idempotency_in_progress",
    "analysis_failed", "analysis_timeout", "analysis_cancelled",
    "request_timeout", "queue_wait_timeout",
    "warmup_failed", "server",
)
# HTTP counters are keyed by fixed route group (never the raw path,
# which can carry job ids), method, and status class.
HTTP_ROUTES = (
    "health", "ready", "metrics", "monitor", "register", "analyze",
    "job",
)
HTTP_METHODS = ("GET", "POST")
HTTP_STATUS_CLASSES = ("2xx", "3xx", "4xx", "5xx")

# Analysis-duration histogram buckets (seconds). The Kaggle T4
# measurement was ~0.12s per 10s segment in float16 and ~4.9s on
# 4-core CPU, so buckets span sub-second GPU work through the
# 600s analysis timeout ceiling.
_DURATION_BUCKETS = (
    0.1, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0, 30.0, 60.0, 120.0, 300.0,
    600.0,
)


def _bucketed(value: str, allowed: tuple[str, ...]) -> str:
    return value if value in allowed else "other"


class MetricsRegistry:
    """Thread-safe counters + one duration histogram.

    Job handlers run on the event loop, but the registry is also
    read from request handlers; a plain lock keeps every update
    atomic without depending on that detail.
    """

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._started_monotonic = time.monotonic()
        self._requests: dict[str, int] = {o: 0 for o in REQUEST_OUTCOMES}
        self._jobs: dict[str, int] = {o: 0 for o in JOB_OUTCOMES}
        self._warmups: dict[str, int] = {o: 0 for o in WARMUP_OUTCOMES}
        self._duration_buckets: dict[float, int] = {
            b: 0 for b in _DURATION_BUCKETS
        }
        self._duration_count = 0
        self._duration_sum = 0.0
        self._duration_max = 0.0
        self._errors: dict[str, int] = {t: 0 for t in ERROR_TYPES}
        self._http: dict[tuple[str, str, str], int] = {}
        self._quota_reservations = {"within_quota": 0, "over_quota": 0}
        self._quota_reserved_seconds = 0.0
        self._quota_refunds = 0
        self._quota_refunded_seconds = 0.0

    # -- recording ---------------------------------------------------
    def record_request(self, outcome: str) -> None:
        """One POST /v1/analyze submission outcome (accepted into
        the queue, queue full, or rejected because the model failed
        warmup). Auth/rate-limit rejections are not counted here;
        they never reach the analysis pipeline."""
        with self._lock:
            key = _bucketed(outcome, REQUEST_OUTCOMES)
            self._requests[key] = self._requests.get(key, 0) + 1

    def record_job(self, outcome: str, duration_seconds: float) -> None:
        """One finished analysis job and its wall-clock duration
        (queue wait excluded; measured around model.analyze)."""
        duration = float(duration_seconds)
        if not math.isfinite(duration) or duration < 0.0:
            # A non-finite duration would poison sum/max/mean for
            # the process lifetime (rendered as inf/nan forever);
            # durations come from a monotonic clock, so this is a
            # caller bug — bucket it as 0 rather than corrupting
            # every later scrape.
            duration = 0.0
        with self._lock:
            key = _bucketed(outcome, JOB_OUTCOMES)
            self._jobs[key] = self._jobs.get(key, 0) + 1
            self._duration_count += 1
            self._duration_sum += duration
            self._duration_max = max(self._duration_max, duration)
            for bucket in _DURATION_BUCKETS:
                if duration <= bucket:
                    self._duration_buckets[bucket] += 1

    def record_warmup(self, outcome: str) -> None:
        with self._lock:
            key = _bucketed(outcome, WARMUP_OUTCOMES)
            self._warmups[key] = self._warmups.get(key, 0) + 1

    def record_error(self, error_type: str) -> None:
        with self._lock:
            key = _bucketed(error_type, ERROR_TYPES)
            self._errors[key] = self._errors.get(key, 0) + 1

    def record_http(self, route: str, method: str, status: int) -> None:
        route_key = _bucketed(route, HTTP_ROUTES)
        method_key = _bucketed(method.upper(), HTTP_METHODS)
        status_class = f"{status // 100}xx"
        if status_class not in HTTP_STATUS_CLASSES:
            status_class = "other"
        with self._lock:
            key = (route_key, method_key, status_class)
            self._http[key] = self._http.get(key, 0) + 1

    @staticmethod
    def _clean_seconds(value: float) -> float:
        seconds = float(value)
        return seconds if math.isfinite(seconds) and seconds > 0 else 0.0

    def record_quota_reservation(
        self, duration_seconds: float, *, over_quota: bool
    ) -> None:
        """Aggregate quota use only: counts + total seconds, never
        which identity reserved them."""
        with self._lock:
            key = "over_quota" if over_quota else "within_quota"
            self._quota_reservations[key] += 1
            self._quota_reserved_seconds += self._clean_seconds(
                duration_seconds
            )

    def record_quota_refund(self, duration_seconds: float) -> None:
        with self._lock:
            self._quota_refunds += 1
            self._quota_refunded_seconds += self._clean_seconds(
                duration_seconds
            )

    # -- reading -------------------------------------------------------
    def snapshot(self) -> dict:
        """Plain-dict copy for tests and debugging (not the wire
        format; /metrics renders Prometheus text)."""
        with self._lock:
            return {
                "requests": dict(self._requests),
                "jobs": dict(self._jobs),
                "warmups": dict(self._warmups),
                "analysis_duration_seconds": {
                    "count": self._duration_count,
                    "sum": self._duration_sum,
                    "max": self._duration_max,
                    "mean": (
                        self._duration_sum / self._duration_count
                        if self._duration_count
                        else None
                    ),
                },
                "errors": dict(self._errors),
                "http_requests": [
                    {"route": route, "method": method,
                     "status_class": status_class, "count": count}
                    for (route, method, status_class), count
                    in sorted(self._http.items())
                ],
                "quota": {
                    "reservations": dict(self._quota_reservations),
                    "reserved_seconds": round(
                        self._quota_reserved_seconds, 3),
                    "reserved_minutes": round(
                        self._quota_reserved_seconds / 60.0, 4),
                    "refunds": self._quota_refunds,
                    "refunded_seconds": round(
                        self._quota_refunded_seconds, 3),
                    "refunded_minutes": round(
                        self._quota_refunded_seconds / 60.0, 4),
                    "net_reserved_minutes": round(
                        max(0.0, self._quota_reserved_seconds
                            - self._quota_refunded_seconds) / 60.0, 4),
                },
                "uptime_seconds": round(
                    time.monotonic() - self._started_monotonic, 3),
            }

    def render_prometheus(
        self,
        *,
        queue_depth: int | None,
        running_jobs: int | None,
        model_ready: bool,
        queue_capacity: int | None = None,
        max_concurrency: int | None = None,
        store_ok: bool | None = None,
        is_fake_model: bool | None = None,
        warmup_disabled: bool | None = None,
    ) -> str:
        """Prometheus text exposition. Gauges whose source is
        unavailable (durable store unreachable) are omitted rather
        than rendered as a fabricated number."""
        with self._lock:
            requests = dict(self._requests)
            jobs = dict(self._jobs)
            warmups = dict(self._warmups)
            buckets = dict(self._duration_buckets)
            count = self._duration_count
            total = self._duration_sum
            maximum = self._duration_max
            uptime = time.monotonic() - self._started_monotonic
            errors = dict(self._errors)
            http = dict(self._http)
            quota_reservations = dict(self._quota_reservations)
            quota_reserved = self._quota_reserved_seconds
            quota_refunds = self._quota_refunds
            quota_refunded = self._quota_refunded_seconds

        lines: list[str] = []

        def counter(name: str, help_text: str, series: dict) -> None:
            lines.append(f"# HELP {name} {help_text}")
            lines.append(f"# TYPE {name} counter")
            for outcome in sorted(series):
                lines.append(
                    f'{name}{{outcome="{outcome}"}} {series[outcome]}'
                )

        counter(
            "isghaa_analysis_requests_total",
            "Analyze submissions by outcome (accepted, "
            "idempotent_replay, queue_full, identity_queue_limit, "
             "model_not_ready).",
            requests,
        )
        counter(
            "isghaa_analysis_jobs_total",
            "Finished analysis jobs by outcome (succeeded, failed, "
            "timeout, cancelled).",
            jobs,
        )
        counter(
            "isghaa_model_warmups_total",
            "Startup model warmups by outcome.",
            warmups,
        )

        lines.append(
            "# HELP isghaa_errors_total Errors by fixed type "
            "(never messages, identities, or client input)."
        )
        lines.append("# TYPE isghaa_errors_total counter")
        for error_type in sorted(errors):
            lines.append(
                f'isghaa_errors_total{{type="{error_type}"}} '
                f"{errors[error_type]}"
            )
        lines.append(
            "# HELP isghaa_http_requests_total HTTP requests by "
            "fixed route group, method, and status class."
        )
        lines.append("# TYPE isghaa_http_requests_total counter")
        for (route, method, status_class), count in sorted(http.items()):
            lines.append(
                "isghaa_http_requests_total"
                f'{{route="{route}",method="{method}",'
                f'status_class="{status_class}"}} {count}'
            )
        lines.append(
            "# HELP isghaa_quota_reservations_total Quota "
            "reservations by whether the identity was already over "
            "its daily quota (aggregate only)."
        )
        lines.append("# TYPE isghaa_quota_reservations_total counter")
        for key in sorted(quota_reservations):
            lines.append(
                "isghaa_quota_reservations_total"
                f'{{over_quota="{"true" if key == "over_quota" else "false"}"}} '
                f"{quota_reservations[key]}"
            )
        for name, help_text, value in (
            ("isghaa_quota_reserved_seconds_total",
             "Audio seconds reserved against quota since start.",
             quota_reserved),
            ("isghaa_quota_refunded_seconds_total",
             "Audio seconds refunded to quota since start.",
             quota_refunded),
        ):
            lines.append(f"# HELP {name} {help_text}")
            lines.append(f"# TYPE {name} counter")
            lines.append(f"{name} {value:.3f}")
        lines.append(
            "# HELP isghaa_quota_refunds_total Quota refunds "
            "(failed/timed-out/cancelled/dropped jobs)."
        )
        lines.append("# TYPE isghaa_quota_refunds_total counter")
        lines.append(f"isghaa_quota_refunds_total {quota_refunds}")

        lines.append(
            "# HELP isghaa_analysis_duration_seconds "
            "Wall-clock analysis time per finished job, queue wait "
            "excluded."
        )
        lines.append("# TYPE isghaa_analysis_duration_seconds histogram")
        for bucket in _DURATION_BUCKETS:
            lines.append(
                "isghaa_analysis_duration_seconds_bucket"
                f'{{le="{bucket:g}"}} {buckets[bucket]}'
            )
        lines.append(
            'isghaa_analysis_duration_seconds_bucket{le="+Inf"} '
            f"{count}"
        )
        lines.append(f"isghaa_analysis_duration_seconds_sum {total:.6f}")
        lines.append(f"isghaa_analysis_duration_seconds_count {count}")
        lines.append(
            "# HELP isghaa_analysis_duration_max_seconds "
            "Slowest finished analysis since process start."
        )
        lines.append("# TYPE isghaa_analysis_duration_max_seconds gauge")
        lines.append(
            f"isghaa_analysis_duration_max_seconds {maximum:.6f}"
        )

        if queue_depth is not None:
            lines.append(
                "# HELP isghaa_queue_depth Jobs waiting in the "
                "analysis queue."
            )
            lines.append("# TYPE isghaa_queue_depth gauge")
            lines.append(f"isghaa_queue_depth {queue_depth}")
        if running_jobs is not None:
            lines.append(
                "# HELP isghaa_running_jobs Analyses running now."
            )
            lines.append("# TYPE isghaa_running_jobs gauge")
            lines.append(f"isghaa_running_jobs {running_jobs}")

        # Capacity/health gauges the alert rules divide by or fire
        # on (ops/prometheus-alerts.yml). Config *sizes* only —
        # never paths, names, or secret-bearing values. Omitted
        # when the caller does not supply them, like the queue
        # gauges above, rather than rendered as a fabricated 0.
        for name, help_text, value in (
            ("isghaa_queue_capacity",
             "Waiting-job capacity of the analysis queue "
             "(ISGHAA_QUEUE_MAX_SIZE).", queue_capacity),
            ("isghaa_max_concurrency",
             "Concurrent analyses this process runs "
             "(ISGHAA_MAX_CONCURRENCY).", max_concurrency),
            ("isghaa_store_ok",
             "1 when the job/quota store answered, else 0.",
             None if store_ok is None else (1 if store_ok else 0)),
            ("isghaa_fake_model",
             "1 when the labelled fake model is serving (dev/tests "
             "only; must be 0 in production).",
             None if is_fake_model is None
             else (1 if is_fake_model else 0)),
            # model_ready reads 1 when warmup is disabled (the
            # model loads lazily), so without this gauge a
            # Prometheus-only operator cannot tell proven-ready
            # from never-proven — the local evaluator's notice
            # for this state had no continuous-path mirror.
            ("isghaa_model_warmup_disabled",
             "1 when model warmup is disabled by the operator "
             "(readiness does not prove the weights load).",
             None if warmup_disabled is None
             else (1 if warmup_disabled else 0)),
        ):
            if value is None:
                continue
            lines.append(f"# HELP {name} {help_text}")
            lines.append(f"# TYPE {name} gauge")
            lines.append(f"{name} {value}")

        lines.append(
            "# HELP isghaa_model_ready 1 when model warmup succeeded "
            "(or was disabled by the operator), else 0."
        )
        lines.append("# TYPE isghaa_model_ready gauge")
        lines.append(f"isghaa_model_ready {1 if model_ready else 0}")
        lines.append(
            "# HELP isghaa_process_uptime_seconds Seconds since this "
            "process created its metrics registry."
        )
        lines.append("# TYPE isghaa_process_uptime_seconds gauge")
        lines.append(f"isghaa_process_uptime_seconds {uptime:.3f}")
        return "\n".join(lines) + "\n"


class ReadinessState:
    """Model warmup state behind GET /ready.

    Separate from /health (liveness) on purpose: a process whose
    model failed to load is alive — /health stays green so an
    orchestrator does not restart-loop it — but not ready, so load
    balancers keep traffic away and /v1/analyze fails fast with
    503 instead of spending quota on jobs that cannot run.

    States: ``pending`` (warmup running), ``ready`` (warmup
    inference succeeded), ``failed`` (warmup raised; restart to
    retry), ``disabled`` (operator turned warmup off; the model
    loads lazily on the first job and readiness does not prove
    the weights are good — the state name says so honestly).
    """

    def __init__(self, *, warmup_enabled: bool) -> None:
        self._lock = threading.Lock()
        self._state = "pending" if warmup_enabled else "disabled"
        self._started_monotonic = time.monotonic()
        self._duration_seconds: float | None = None

    @property
    def state(self) -> str:
        with self._lock:
            return self._state

    @property
    def model_ready(self) -> bool:
        return self.state in ("ready", "disabled")

    @property
    def warmup_failed(self) -> bool:
        return self.state == "failed"

    def mark_ready(self) -> None:
        with self._lock:
            if self._state != "pending":
                # Terminal states are terminal: a late/duplicate
                # mark must not resurrect a failed replica (or
                # rewrite "disabled" into a proven-ready claim).
                return
            self._state = "ready"
            self._duration_seconds = (
                time.monotonic() - self._started_monotonic
            )

    def mark_failed(self) -> None:
        # The exception itself is logged by the caller; only the
        # fixed state is exposed, never exception text (paths,
        # driver messages) to unauthenticated callers.
        with self._lock:
            if self._state != "pending":
                return
            self._state = "failed"
            self._duration_seconds = (
                time.monotonic() - self._started_monotonic
            )

    def snapshot(self) -> dict:
        with self._lock:
            return {
                "warmup_state": self._state,
                "model_ready": self._state in ("ready", "disabled"),
                "warmup_duration_seconds": (
                    round(self._duration_seconds, 3)
                    if self._duration_seconds is not None
                    else None
                ),
            }
