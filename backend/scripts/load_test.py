# SPDX-License-Identifier: AGPL-3.0-or-later
"""Local load test for the Isghaa backend queue/quota/API layer.

What this measures (and only this):
  - FastAPI + uvicorn on loopback, in-memory store, single process,
    with an explicitly FAKE model (``is_fake=true``): either the
    deterministic ``FakeModel`` as-is (fast) or the same model behind
    a controlled ``asyncio.sleep`` (slow). The sleep stands in for
    inference *duration* so queueing behaviour can be observed; it
    burns no CPU/GPU and says nothing about real Muaalem throughput,
    memory, or production capacity. Real-model numbers must come
    from ``scripts/benchmark_muaalem.py`` on the target hardware.
  - Submission latency (POST /v1/analyze -> 202/rejection),
    end-to-end job latency and queue wait (from server timestamps),
    sampled queue depth / running jobs (GET /health), quota
    classification (normal vs low priority — quota never rejects),
    capacity rejection (503 QUEUE_FULL), rate limiting (429),
    error mix, and approximate RSS of this process. Besides
    one-shot bursts there are short sustained-rate scenarios
    (open-loop pacing at a target submissions/second, under and
    over the fake workers' drain rate) — still seconds long on
    one box, not a soak test and not production capacity.

Honest limits, by construction:
  - Client and server are separate processes on one box /
    127.0.0.1, so they still contend for cores; RSS is the
    server child's alone. There
    is no network, TLS, reverse proxy, Redis/Postgres, or device
    token verification in the path (local unauthenticated dev mode
    with per-request X-Client-Id identities).
  - Audio is a 1 s silent WAV (~32 KiB); real uploads can be up to
    the configured size/duration limits and non-WAV formats pay an
    ffmpeg decode this test never triggers.

Usage (one command, from backend/):
  .venv/bin/python scripts/load_test.py
      # sizes 10/50/100/250, fast + slow fake, quota/queue/rate
      # scenarios; writes docs/load-test-report.md
  .venv/bin/python scripts/load_test.py --quick
      # small sizes, for a smoke check; does not overwrite the
      # full report unless --out says so
  .venv/bin/python scripts/load_test.py --json-out /tmp/load.json

Exit code is non-zero if any invariant check fails (unexpected
errors, failed jobs, non-fake results, leftover audio files, ...);
the report is still written so the failure is inspectable.
"""
from __future__ import annotations

import argparse
import asyncio
import io
import json
import math
import os
import platform
import statistics
import sys
import tempfile
import time
import wave
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import httpx  # noqa: E402
import uvicorn  # noqa: E402

from app.config import Settings  # noqa: E402
from app.main import create_app  # noqa: E402
from app.model_port import AnalysisRequest, AnalysisResult, FakeModel  # noqa: E402

BACKEND_DIR = Path(__file__).resolve().parent.parent
DEFAULT_REPORT = BACKEND_DIR / "docs" / "load-test-report.md"
SAMPLE_RATE = 16000


class DelayedFakeModel:
    """FakeModel behind a fixed sleep: controlled inference duration.

    Labelled fake in its name and every result (delegates to
    FakeModel, whose results carry ``is_fake=true``). The sleep is
    not compute: it models a worker being *busy*, nothing more.
    """

    is_fake = True
    compute_info = None

    def __init__(self, delay_seconds: float) -> None:
        if not math.isfinite(delay_seconds) or delay_seconds < 0:
            raise ValueError("delay_seconds must be finite and >= 0")
        self.delay_seconds = delay_seconds
        self.name = f"fake-delayed-{round(delay_seconds * 1000)}ms-v1"
        self._inner = FakeModel()

    async def warmup(self) -> None:
        return None

    async def analyze(
        self, audio_path: Path, request: AnalysisRequest
    ) -> AnalysisResult:
        if self.delay_seconds:
            await asyncio.sleep(self.delay_seconds)
        return await self._inner.analyze(audio_path, request)


def make_wav_bytes(seconds: float = 1.0) -> bytes:
    """Silent mono 16-bit WAV (synthetic; not recitation)."""
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(SAMPLE_RATE)
        wav.writeframes(b"\x00\x00" * int(seconds * SAMPLE_RATE))
    return buf.getvalue()


def percentile(values: list[float], q: float) -> float | None:
    """Linear-interpolation percentile (q in [0, 100]); None if empty."""
    if not values:
        return None
    ordered = sorted(values)
    if len(ordered) == 1:
        return ordered[0]
    rank = (q / 100.0) * (len(ordered) - 1)
    low = math.floor(rank)
    high = math.ceil(rank)
    if low == high:
        return ordered[int(rank)]
    frac = rank - low
    return ordered[low] * (1 - frac) + ordered[high] * frac


def latency_stats(values: list[float]) -> dict:
    return {
        "count": len(values),
        "p50_s": percentile(values, 50),
        "p95_s": percentile(values, 95),
        "max_s": max(values) if values else None,
        "mean_s": statistics.fmean(values) if values else None,
    }


def rss_mib(pid: int | None = None) -> float | None:
    """Current RSS of a process (server child by pid), approximate."""
    try:
        with open(f"/proc/{pid or 'self'}/status", encoding="utf-8") as fh:
            for line in fh:
                if line.startswith("VmRSS:"):
                    return int(line.split()[1]) / 1024.0
    except OSError:
        pass
    if pid is not None:
        return None  # no portable way to read another process
    try:
        import resource

        # ru_maxrss is KiB on Linux; peak, not current — still a
        # usable approximation when /proc is unavailable.
        return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1024.0
    except Exception:
        return None


def _parse_ts(raw: str | None) -> datetime | None:
    if not raw:
        return None
    try:
        return datetime.fromisoformat(raw)
    except ValueError:
        return None


async def _spawn_server(*, delay_seconds: float, max_concurrency: int,
                        queue_max_size: int, daily_quota_minutes: float,
                        rate_limit_per_minute: int,
                        tmp_dir: Path,
                        queue_max_waiting_per_identity: int = 16,
                        ) -> tuple[asyncio.subprocess.Process, int]:
    """Start this same script as a loopback fake-model server child.

    A separate process (not a thread) so client encoding never
    blocks the server loop via the GIL, and server RSS is readable
    on its own. The child prints ``PORT <n>`` once listening.
    """
    # stderr to a file, not a pipe: a chatty child must never block
    # on a full pipe buffer that the parent only drains at the end.
    stderr_file = open(tmp_dir / "server-stderr.log", "wb")
    proc = await asyncio.create_subprocess_exec(
        sys.executable, str(Path(__file__).resolve()), "--serve",
        "--delay", str(delay_seconds),
        "--max-concurrency", str(max_concurrency),
        "--queue-max-size", str(queue_max_size),
        "--daily-quota-minutes", str(daily_quota_minutes),
        "--rate-limit-per-minute", str(rate_limit_per_minute),
        "--queue-max-waiting-per-identity",
        str(queue_max_waiting_per_identity),
        "--tmp-dir", str(tmp_dir),
        cwd=str(BACKEND_DIR),
        stdout=asyncio.subprocess.PIPE,
        stderr=stderr_file,
    )
    proc._stderr_file = stderr_file  # closed in _stop_server
    assert proc.stdout is not None
    try:
        line = await asyncio.wait_for(proc.stdout.readline(), timeout=20)
    except (asyncio.TimeoutError, TimeoutError):
        proc.kill()
        raise RuntimeError("load server child did not report a port")
    text = line.decode(errors="replace").strip()
    if not text.startswith("PORT "):
        proc.kill()
        raise RuntimeError(f"load server child failed to start: {text!r}")
    return proc, int(text.split()[1])


async def _stop_server(proc: asyncio.subprocess.Process,
                       tmp_dir: Path) -> str:
    """Terminate the child; return its stderr tail for diagnostics."""
    if proc.returncode is None:
        proc.terminate()
        try:
            await asyncio.wait_for(proc.wait(), timeout=10)
        except (asyncio.TimeoutError, TimeoutError):
            proc.kill()
            await proc.wait()
    stderr_file = getattr(proc, "_stderr_file", None)
    if stderr_file is not None:
        stderr_file.close()
    try:
        return (tmp_dir / "server-stderr.log").read_text(
            encoding="utf-8", errors="replace"
        )[-2000:]
    except OSError:
        return ""


async def run_scenario(
    *,
    name: str,
    n: int,
    delay_seconds: float,
    max_concurrency: int = 2,
    queue_max_size: int = 1000,
    # Effectively-unlimited for these scenarios, at the
    # Settings ceilings (config rejects bound-disabling values).
    daily_quota_minutes: float = 1440.0,
    rate_limit_per_minute: int = 10_000,
    single_identity: bool = False,
    identities: list[str] | None = None,
    queue_max_waiting_per_identity: int = 16,
    sequential: bool = False,
    sustained_rate_per_second: float | None = None,
    audio_seconds: float = 1.0,
    drain_timeout_seconds: float | None = None,
) -> dict:
    """One burst (or paced sustained run) against a fresh app.

    Fresh app per scenario: quota, queue, metrics, and job store all
    start empty, so scenarios never contaminate each other.
    ``sustained_rate_per_second`` paces submission *starts*
    open-loop (submission i is scheduled at i/rate seconds,
    regardless of earlier responses); pacing drift and the
    achieved start rate are reported so a client that cannot
    keep up is visible instead of masquerading as server latency.
    """
    if n <= 0:
        raise ValueError("n must be positive")
    if identities is not None and len(identities) != n:
        raise ValueError("identities must have exactly n entries")
    if queue_max_waiting_per_identity <= 0:
        raise ValueError("queue_max_waiting_per_identity must be positive")
    if sustained_rate_per_second is not None and (
        not math.isfinite(sustained_rate_per_second)
        or sustained_rate_per_second <= 0
    ):
        raise ValueError("sustained_rate_per_second must be positive")
    if sequential and sustained_rate_per_second is not None:
        raise ValueError("sequential and sustained pacing conflict")
    if drain_timeout_seconds is None:
        # Generous ceiling: serial drain at the configured delay,
        # plus slack for the fast path and slow CI machines.
        drain_timeout_seconds = max(
            30.0, n * max(delay_seconds, 0.01) / max_concurrency * 3 + 15
        )
    wav = make_wav_bytes(audio_seconds)
    model = DelayedFakeModel(delay_seconds)  # name/labelling only;
    # the serving copy lives in the child process (same class).
    rss_before: float | None = None
    server_stderr = ""

    with tempfile.TemporaryDirectory(prefix="isghaa-load-") as tmp:
        proc, port = await _spawn_server(
            delay_seconds=delay_seconds,
            max_concurrency=max_concurrency,
            queue_max_size=queue_max_size,
            daily_quota_minutes=daily_quota_minutes,
            rate_limit_per_minute=rate_limit_per_minute,
            tmp_dir=Path(tmp),
            queue_max_waiting_per_identity=queue_max_waiting_per_identity,
        )
        samples = {"max_queue_depth": 0, "max_running": 0, "count": 0,
                   "errors": 0, "rss_peak_mib": None}
        try:
            limits = httpx.Limits(
                # Default httpx pool (100) would throttle the client
                # itself at n=250 and masquerade as server latency.
                max_connections=n + 16,
                max_keepalive_connections=n + 16,
            )
            async with httpx.AsyncClient(
                base_url=f"http://127.0.0.1:{port}",
                timeout=httpx.Timeout(30.0),
                limits=limits,
                # Loopback load must never route through a proxy
                # from the environment (also breaks on odd values).
                trust_env=False,
            ) as client:
                health = (await client.get("/health")).json()
                if not health.get("is_fake_model"):
                    raise RuntimeError(
                        "refusing to load-test a non-fake model: "
                        f"{health.get('model_name')!r}"
                    )

                sampler_stop = asyncio.Event()

                async def sampler() -> None:
                    while not sampler_stop.is_set():
                        try:
                            body = (await client.get("/health")).json()
                            samples["count"] += 1
                            samples["max_queue_depth"] = max(
                                samples["max_queue_depth"],
                                body.get("queue_depth") or 0,
                            )
                            samples["max_running"] = max(
                                samples["max_running"],
                                body.get("running_jobs") or 0,
                            )
                        except Exception:
                            samples["errors"] += 1
                        rss = rss_mib(proc.pid)
                        if rss is not None:
                            peak = samples["rss_peak_mib"]
                            samples["rss_peak_mib"] = (
                                rss if peak is None else max(peak, rss)
                            )
                        try:
                            await asyncio.wait_for(
                                sampler_stop.wait(), timeout=0.02
                            )
                        except (asyncio.TimeoutError, TimeoutError):
                            pass

                sampler_task = asyncio.create_task(sampler())

                pace_started_at: float | None = None

                async def submit(i: int) -> dict:
                    identity = (
                        identities[i] if identities is not None
                        else "load-single" if single_identity
                        else f"load-{name}-{i}"
                    )
                    scheduled_offset = (
                        i / sustained_rate_per_second
                        if sustained_rate_per_second else None
                    )
                    if scheduled_offset is not None:
                        assert pace_started_at is not None
                        wait = (pace_started_at + scheduled_offset
                                - time.perf_counter())
                        if wait > 0:
                            await asyncio.sleep(wait)
                    started = time.perf_counter()
                    pace_drift = (
                        started - pace_started_at - scheduled_offset
                        if scheduled_offset is not None
                        and pace_started_at is not None else None
                    )
                    try:
                        resp = await client.post(
                            "/v1/analyze",
                            files={"file": ("recitation.wav", wav,
                                            "audio/wav")},
                            data={"surah": 1, "ayah_start": 1,
                                  "ayah_end": 7, "riwaya": "hafs"},
                            headers={"X-Client-Id": identity},
                        )
                    except Exception as exc:  # transport-level failure
                        return {
                            "identity": identity, "status_code": None,
                            "error_code": f"TRANSPORT:{type(exc).__name__}",
                            "latency_s": time.perf_counter() - started,
                            "pace_drift_s": pace_drift,
                            "started_offset_s": (
                                started - pace_started_at
                                if pace_started_at is not None else None
                            ),
                        }
                    latency = time.perf_counter() - started
                    try:
                        body = resp.json()
                    except ValueError:
                        body = {}
                    detail = body.get("detail") if isinstance(body, dict) else None
                    return {
                        "identity": identity,
                        "status_code": resp.status_code,
                        "latency_s": latency,
                        "job_id": body.get("job_id"),
                        "priority": body.get("priority"),
                        "over_quota": body.get("over_quota"),
                        "queue_position": body.get("queue_position"),
                        "error_code": (
                            detail.get("code")
                            if isinstance(detail, dict) else None
                        ),
                        "retry_after": resp.headers.get("retry-after"),
                        "pace_drift_s": pace_drift,
                        "started_offset_s": (
                            started - pace_started_at
                            if pace_started_at is not None else None
                        ),
                    }

                # One warmup job (distinct identity, excluded from
                # every statistic) so first-request code paths and
                # connection setup do not pollute the burst; drained
                # before timing starts.
                warm = await client.post(
                    "/v1/analyze",
                    files={"file": ("recitation.wav", wav, "audio/wav")},
                    data={"surah": 1, "ayah_start": 1, "ayah_end": 7,
                          "riwaya": "hafs"},
                    headers={"X-Client-Id": f"load-{name}-warmup"},
                )
                if warm.status_code != 202:
                    raise RuntimeError(
                        f"warmup submission failed: {warm.status_code}"
                    )
                # Poll the warmup job itself, not /health depth:
                # the queue snapshot behind /health is cached up
                # to 1s, so depth==0 can be a stale pre-submit
                # reading and must not declare the queue drained.
                warm_job_id = warm.json().get("job_id")
                warm_deadline = time.monotonic() + 30
                while time.monotonic() < warm_deadline:
                    resp = await client.get(
                        f"/v1/jobs/{warm_job_id}",
                        headers={"X-Client-Id": f"load-{name}-warmup"},
                    )
                    if resp.status_code == 200 and resp.json().get(
                        "status"
                    ) in ("succeeded", "failed"):
                        break
                    await asyncio.sleep(0.01)

                rss_before = rss_mib(proc.pid)
                samples["rss_peak_mib"] = rss_before
                wall_started = time.perf_counter()
                pace_started_at = wall_started
                if sequential:
                    # Baseline: per-request cost with no concurrency,
                    # to separate API cost from burst queueing.
                    submissions = [await submit(i) for i in range(n)]
                else:
                    submissions = await asyncio.gather(
                        *(submit(i) for i in range(n))
                    )
                submit_wall = time.perf_counter() - wall_started

                accepted = [s for s in submissions
                            if s["status_code"] == 202 and s["job_id"]]

                # Drain by polling accepted jobs to a terminal
                # state. /health queue depth is a <=1s-cached
                # snapshot: depth==0 right after the burst can be
                # the stale pre-burst reading, which previously
                # declared drained with every job still queued.
                drain_deadline = time.monotonic() + drain_timeout_seconds
                drained = not accepted
                pending = {s["job_id"]: s["identity"] for s in accepted}
                while pending and time.monotonic() < drain_deadline:
                    for job_id, identity in list(pending.items()):
                        resp = await client.get(
                            f"/v1/jobs/{job_id}",
                            headers={"X-Client-Id": identity},
                        )
                        if resp.status_code == 200 and resp.json().get(
                            "status"
                        ) in ("succeeded", "failed"):
                            del pending[job_id]
                    if pending:
                        await asyncio.sleep(0.02)
                drained = not pending
                wall_total = time.perf_counter() - wall_started

                # One fetch per accepted job (bounded fan-out) to
                # verify terminal state, fake labelling, audio
                # deletion, and server-side timestamps.
                fetch_sem = asyncio.Semaphore(50)

                async def fetch(sub: dict) -> dict:
                    async with fetch_sem:
                        try:
                            resp = await client.get(
                                f"/v1/jobs/{sub['job_id']}",
                                headers={"X-Client-Id": sub["identity"]},
                            )
                        except Exception as exc:
                            # A transport failure here (server child
                            # died/reset under load) must fail the
                            # invariants and still produce the
                            # report — not crash the whole run and
                            # lose every other scenario's evidence.
                            return {
                                "http_status": None,
                                "transport_error": type(exc).__name__,
                            }
                        body = resp.json() if resp.status_code == 200 else {}
                        return {"http_status": resp.status_code, **body}

                jobs = await asyncio.gather(*(fetch(s) for s in accepted))

                metrics_text = ""
                try:
                    metrics_text = (await client.get("/metrics")).text
                except Exception:
                    pass
                # Stop the sampler while the client is still open;
                # sampling a closed client would count fake errors.
                sampler_stop.set()
                await sampler_task
        finally:
            server_stderr = await _stop_server(proc, Path(tmp))
        leftover = sorted(
            p.name for p in Path(tmp).rglob("*")
            if p.is_file() and p.name != "server-stderr.log"
        )

    status_counts = Counter(
        str(s["status_code"]) for s in submissions
    )
    error_counts = Counter(
        s["error_code"] for s in submissions if s["error_code"]
    )
    job_status = Counter(j.get("status") or f"http{j['http_status']}"
                         for j in jobs)
    e2e, queue_wait, analysis, perceived = [], [], [], []
    for sub, job in zip(accepted, jobs):
        created = _parse_ts(job.get("created_at"))
        started_ts = _parse_ts(job.get("started_at"))
        finished = _parse_ts(job.get("finished_at"))
        if created and finished:
            job_e2e = (finished - created).total_seconds()
            e2e.append(job_e2e)
            # Approximate user-perceived total: client-measured
            # submission (upload+accept) + server-side e2e. Slight
            # overlap (created_at is stamped during submission), so
            # treat as an upper-bound estimate, not an exact sum.
            perceived.append(sub["latency_s"] + job_e2e)
        if created and started_ts:
            queue_wait.append((started_ts - created).total_seconds())
        if started_ts and finished:
            analysis.append((finished - started_ts).total_seconds())
    succeeded = job_status.get("succeeded", 0)
    metrics_counters = {}
    for line in metrics_text.splitlines():
        if line.startswith("isghaa_analysis_requests_total{"):
            label = line.split('outcome="', 1)[-1].split('"', 1)[0]
            metrics_counters[label] = float(line.rsplit(" ", 1)[-1])

    return {
        "name": name,
        "n": n,
        "model_name": model.name,
        "delay_seconds": delay_seconds,
        "max_concurrency": max_concurrency,
        "queue_max_size": queue_max_size,
        "daily_quota_minutes": daily_quota_minutes,
        "rate_limit_per_minute": rate_limit_per_minute,
        "single_identity": single_identity,
        "queue_max_waiting_per_identity": queue_max_waiting_per_identity,
        "by_identity": {
            identity: {
                "accepted": sum(
                    1 for sub in submissions
                    if sub["identity"] == identity
                    and sub["status_code"] == 202),
                "rejected": sum(
                    1 for sub in submissions
                    if sub["identity"] == identity
                    and sub["status_code"] != 202),
                "error_code_counts": dict(sorted(Counter(
                    sub["error_code"] for sub in submissions
                    if sub["identity"] == identity
                    and sub["error_code"]).items())),
                "queue_positions": [
                    sub["queue_position"] for sub in submissions
                    if sub["identity"] == identity
                    and sub["queue_position"] is not None
                ],
            }
            for identity in sorted({sub["identity"]
                                    for sub in submissions})
        },
        "sequential": sequential,
        "sustained_target_rate_per_s": sustained_rate_per_second,
        "sustained_achieved_rate_per_s": (
            (len(submissions) - 1)
            / (max(s["started_offset_s"] for s in submissions)
               - min(s["started_offset_s"] for s in submissions))
            if sustained_rate_per_second and len(submissions) > 1
            and max(s["started_offset_s"] for s in submissions)
            > min(s["started_offset_s"] for s in submissions)
            else None
        ),
        "pace_drift": latency_stats(
            [s["pace_drift_s"] for s in submissions
             if s.get("pace_drift_s") is not None]
        ),
        "audio_seconds": audio_seconds,
        "audio_bytes": len(wav),
        "submit_wall_s": submit_wall,
        "wall_total_s": wall_total,
        "drained": drained,
        "throughput_succeeded_per_s": (
            succeeded / wall_total if wall_total > 0 else None
        ),
        "submit_latency": latency_stats([s["latency_s"] for s in submissions]),
        "e2e_latency": latency_stats(e2e),
        "perceived_latency_approx": latency_stats(perceived),
        "queue_wait": latency_stats(queue_wait),
        "analysis_time": latency_stats(analysis),
        "status_counts": dict(sorted(status_counts.items())),
        "error_code_counts": dict(sorted(error_counts.items())),
        "accepted": len(accepted),
        "rejected": n - len(accepted),
        "normal_priority": sum(1 for s in accepted
                               if s["priority"] == "normal"),
        "low_priority": sum(1 for s in accepted
                            if s["priority"] == "low"),
        "over_quota": sum(1 for s in accepted if s["over_quota"]),
        "queue_full_with_retry_after": sum(
            1 for s in submissions
            if s["error_code"] == "QUEUE_FULL" and s["retry_after"]
        ),
        "max_queue_position_reported": max(
            (s["queue_position"] or 0 for s in accepted), default=0
        ),
        "job_status_counts": dict(sorted(job_status.items())),
        "job_fetch_transport_errors": sum(
            1 for j in jobs if j.get("transport_error")
        ),
        "succeeded": succeeded,
        "failed": job_status.get("failed", 0),
        "fake_results_verified": sum(
            1 for j in jobs
            if (j.get("result") or {}).get("is_fake") is True
        ),
        "audio_deleted_verified": sum(
            1 for j in jobs if j.get("audio_deleted") is True
        ),
        "leftover_audio_files": leftover,
        "max_queue_depth_sampled": samples["max_queue_depth"],
        "max_running_sampled": samples["max_running"],
        "health_samples": samples["count"],
        "health_sample_errors": samples["errors"],
        "rss_before_mib": rss_before,
        "rss_peak_mib": samples["rss_peak_mib"],
        "server_stderr_tail": server_stderr.strip()[-500:],
        "metrics_request_counters": metrics_counters,
    }


async def run_suite(
    sizes: list[int],
    slow_delay: float,
    max_concurrency: int = 2,
    quick: bool = False,
) -> list[dict]:
    """Graduated bursts + sustained-rate + quota/queue/rate probes."""
    results: list[dict] = []
    results.append(await run_scenario(
        name="sequential-baseline", n=20, delay_seconds=0.0,
        max_concurrency=max_concurrency, sequential=True,
    ))
    for size in sizes:
        results.append(await run_scenario(
            name=f"fast-{size}", n=size, delay_seconds=0.0,
            max_concurrency=max_concurrency,
        ))
        results.append(await run_scenario(
            name=f"slow-{size}", n=size, delay_seconds=slow_delay,
            max_concurrency=max_concurrency,
        ))
    # Quota probe: one identity, 3 s of daily quota, 1 s clips ->
    # first 3 normal, the rest low priority, none rejected for quota.
    results.append(await run_scenario(
        name="quota-single-identity", n=30, delay_seconds=0.1,
        max_concurrency=max_concurrency,
        daily_quota_minutes=0.05, single_identity=True,
        # Raised explicitly: this probe measures quota priority,
        # not the per-identity waiting cap (fairness probe below).
        queue_max_waiting_per_identity=1000,
    ))
    # Fairness probe (fake delay only): one flooder identity submits
    # sequentially against a slow fake so its backlog builds, then a
    # victim identity arrives last. The per-identity waiting cap
    # must refuse the flooder's excess explicitly while the victim
    # is accepted with a small fair queue position — not behind the
    # flooder's whole backlog.
    results.append(await run_scenario(
        name="fairness-flooder-victim", n=25, delay_seconds=0.2,
        max_concurrency=1, sequential=True,
        identities=["load-flooder"] * 24 + ["load-victim"],
        queue_max_waiting_per_identity=8,
    ))
    # Capacity probe: tiny waiting queue + slow model -> QUEUE_FULL.
    # queue_max_size bounds *waiting* jobs; running ones are extra.
    results.append(await run_scenario(
        name="queue-full", n=60, delay_seconds=0.3,
        max_concurrency=max_concurrency, queue_max_size=10,
    ))
    # Rate-limit probe: one identity, 5 submissions/minute allowed.
    results.append(await run_scenario(
        name="rate-limit", n=12, delay_seconds=0.0,
        max_concurrency=max_concurrency,
        rate_limit_per_minute=5, single_identity=True,
    ))
    # Sustained-rate probes (open-loop pacing). Fake drain rate is
    # max_concurrency/delay jobs/s (sleep only, no compute): the
    # under-capacity run arrives at half that rate and must be
    # accepted whole with a shallow queue; the over-capacity run
    # arrives at twice that rate against a small waiting queue and
    # must shed load explicitly (QUEUE_FULL + Retry-After) while
    # every accepted job still succeeds. Seconds-long, one box:
    # this proves pacing/backpressure behaviour, not capacity.
    if quick:
        results.append(await run_scenario(
            name="sustained-under-capacity", n=20, delay_seconds=0.05,
            max_concurrency=max_concurrency,
            sustained_rate_per_second=10.0,
        ))
        results.append(await run_scenario(
            name="sustained-over-capacity", n=30, delay_seconds=0.1,
            max_concurrency=max_concurrency, queue_max_size=5,
            sustained_rate_per_second=30.0,
        ))
    else:
        results.append(await run_scenario(
            name="sustained-under-capacity", n=50, delay_seconds=0.2,
            max_concurrency=max_concurrency,
            sustained_rate_per_second=5.0,
        ))
        results.append(await run_scenario(
            name="sustained-over-capacity", n=60, delay_seconds=0.2,
            max_concurrency=max_concurrency, queue_max_size=10,
            sustained_rate_per_second=20.0,
        ))
    return results


def check_invariants(results: list[dict]) -> list[dict]:
    """Pass/fail checks over measured results; never silently green."""
    checks: list[dict] = []

    def add(name: str, ok: bool, detail: str) -> None:
        checks.append({"name": name, "ok": bool(ok), "detail": detail})

    for r in results:
        add(f"{r['name']}: accepted+rejected == n",
            r["accepted"] + r["rejected"] == r["n"],
            f"{r['accepted']}+{r['rejected']} vs {r['n']}")
        add(f"{r['name']}: drained before timeout", r["drained"],
            f"wall_total={r['wall_total_s']:.2f}s")
        add(f"{r['name']}: every accepted job succeeded",
            r["succeeded"] == r["accepted"] and r["failed"] == 0,
            f"succeeded={r['succeeded']} accepted={r['accepted']} "
            f"failed={r['failed']}")
        add(f"{r['name']}: all results labelled fake",
            r["fake_results_verified"] == r["succeeded"],
            f"{r['fake_results_verified']}/{r['succeeded']}")
        add(f"{r['name']}: audio deleted, none left on disk",
            r["audio_deleted_verified"] == r["succeeded"]
            and not r["leftover_audio_files"],
            f"deleted={r['audio_deleted_verified']}/{r['succeeded']} "
            f"leftover={r['leftover_audio_files']}")
        unexpected = {
            code: count for code, count in r["error_code_counts"].items()
            if code not in ("QUEUE_FULL", "RATE_LIMITED",
                            "IDENTITY_QUEUE_LIMIT")
        }
        add(f"{r['name']}: no unexpected error codes", not unexpected,
            f"unexpected={unexpected}")
        add(f"{r['name']}: health sampler saw no errors",
            r["health_sample_errors"] == 0,
            f"errors={r['health_sample_errors']} "
            f"samples={r['health_samples']}")
        add(f"{r['name']}: job fetches had no transport errors",
            r.get("job_fetch_transport_errors", 0) == 0,
            f"errors={r.get('job_fetch_transport_errors', 0)}")

    by_name = {r["name"]: r for r in results}
    quota = by_name.get("quota-single-identity")
    if quota:
        add("quota: over-quota jobs are low priority, never rejected",
            quota["rejected"] == 0 and quota["low_priority"] > 0
            and quota["normal_priority"] > 0
            and quota["over_quota"] == quota["low_priority"],
            f"normal={quota['normal_priority']} "
            f"low={quota['low_priority']} rejected={quota['rejected']}")
    queue_full = by_name.get("queue-full")
    if queue_full:
        add("queue-full: excess rejected 503 QUEUE_FULL + Retry-After",
            queue_full["error_code_counts"].get("QUEUE_FULL", 0) > 0
            and queue_full["queue_full_with_retry_after"]
            == queue_full["error_code_counts"].get("QUEUE_FULL", 0),
            f"errors={queue_full['error_code_counts']} "
            f"accepted={queue_full['accepted']}")
    fairness = by_name.get("fairness-flooder-victim")
    if fairness:
        flooder = fairness["by_identity"].get("load-flooder", {})
        victim = fairness["by_identity"].get("load-victim", {})
        add("fairness: flooder excess refused IDENTITY_QUEUE_LIMIT, "
            "victim accepted with small fair position",
            flooder.get("error_code_counts", {}).get(
                "IDENTITY_QUEUE_LIMIT", 0) > 0
            and victim.get("accepted") == 1
            and victim.get("queue_positions")
            and max(victim["queue_positions"]) <= 3,
            f"flooder={flooder} victim={victim}")
    rate = by_name.get("rate-limit")
    if rate:
        add("rate-limit: excess rejected 429 RATE_LIMITED",
            rate["error_code_counts"].get("RATE_LIMITED", 0) > 0,
            f"errors={rate['error_code_counts']} "
            f"accepted={rate['accepted']}")
    for r in results:
        target = r.get("sustained_target_rate_per_s")
        if not target:
            continue
        achieved = r.get("sustained_achieved_rate_per_s")
        # Generous band: a loaded shared box drifts, but a broken
        # pacer (burst instead of pacing) lands far outside it.
        add(f"{r['name']}: pacing achieved ~target rate",
            achieved is not None
            and 0.5 * target <= achieved <= 1.5 * target,
            f"target={target}/s achieved={achieved}/s "
            f"drift_p95={r['pace_drift']['p95_s']}s")
    under = by_name.get("sustained-under-capacity")
    if under:
        add("sustained-under: nothing rejected below drain rate",
            under["rejected"] == 0
            and under["succeeded"] == under["n"],
            f"accepted={under['accepted']} rejected={under['rejected']} "
            f"max_queue_sampled={under['max_queue_depth_sampled']}")
    over = by_name.get("sustained-over-capacity")
    if over:
        add("sustained-over: excess shed as QUEUE_FULL + Retry-After",
            over["error_code_counts"].get("QUEUE_FULL", 0) > 0
            and over["queue_full_with_retry_after"]
            == over["error_code_counts"].get("QUEUE_FULL", 0)
            and over["succeeded"] == over["accepted"],
            f"errors={over['error_code_counts']} "
            f"accepted={over['accepted']} succeeded={over['succeeded']}")
    return checks


def _fmt(value: float | None, digits: int = 3) -> str:
    if value is None:
        return "—"
    if digits == 3 and 0 <= value < 0.0005:
        return "<0.001"  # sub-millisecond, not literally zero
    return f"{value:.{digits}f}"


def _lat(stats: dict) -> str:
    """p50 / p95 (max lives in the JSON output)."""
    return f"{_fmt(stats['p50_s'])} / {_fmt(stats['p95_s'])}"


def render_report(results: list[dict], checks: list[dict],
                  *, command: str, generated_at: datetime,
                  loadavg_start: float | None = None) -> str:
    import fastapi

    bursts = [r for r in results
              if r["name"].startswith(("fast-", "slow-"))]
    probes = [r for r in results
              if not r["name"].startswith(("fast-", "slow-"))]
    failed_checks = [c for c in checks if not c["ok"]]

    lines: list[str] = []
    lines.append("# تقرير اختبار حمل محلي — باك إند إصغاء "
                 "(موديل وهمي) / Local load-test report (fake model)")
    lines.append("")
    lines.append(
        "> **تحذير صريح:** كل الأرقام هنا من موديل وهمي موسوم "
        "`is_fake=true` (سريع، أو نوم مضبوط بدل الاستدلال) على "
        "جهاز واحد وloopback. هي تقيس طبقة الـAPI/الطابور/الحصة "
        "فقط، و**ليست سعة إنتاج** ولا تقول شيئًا عن زمن أو ذاكرة "
        "موديل Quran Muaalem الحقيقي — ذلك يُقاس بـ"
        "`scripts/benchmark_muaalem.py` على العتاد المستهدف."
    )
    lines.append("")
    lines.append(f"- توليد التقرير: {generated_at.isoformat()}")
    lines.append(f"- أمر إعادة التشغيل: `{command}`")
    lines.append(
        f"- البيئة: Python {platform.python_version()}، "
        f"{platform.system()} {platform.machine()}، "
        f"أنوية منطقية={os.cpu_count()}، "
        f"fastapi={fastapi.__version__}، httpx={httpx.__version__}، "
        f"uvicorn={uvicorn.__version__}، "
        f"loadavg بداية/نهاية التشغيلة="
        f"{_fmt(loadavg_start, 2)}/"
        f"{_fmt(os.getloadavg()[0], 2) if hasattr(os, 'getloadavg') else '—'}"
        " (جهاز مشترك؛ أزمنة الإرسال متذبذبة مع حمل آخر على الجهاز)"
    )
    lines.append(
        "- الإعداد المشترك: عملية خادم واحدة، مخزن ذاكرة، "
        f"`max_concurrency={bursts[0]['max_concurrency'] if bursts else '—'}`، "
        "صوت WAV صامت 1 ثانية (~32KiB) لكل طلب، هويات "
        "X-Client-Id اصطناعية في وضع تطوير محلي بلا مصادقة "
        "(loopback فقط، بلا أسرار)."
    )
    lines.append("")
    lines.append("## المنهج / Method")
    lines.append("")
    lines.append(
        "كل سيناريو تطبيق جديد نظيف (حصة/طابور/مقاييس فارغة) خلف "
        "uvicorn حقيقي على `127.0.0.1` بمنفذ مؤقت في عملية "
        "منفصلة عن العميل، يسبقه طلب إحماء واحد مستبعد من "
        "الإحصاء، ثم دفعة طلبات "
        "متزامنة واحدة (`POST /v1/analyze`) — أو إرسال مُيقَّع "
        "بمعدل مستدام مستهدف في سيناريوهي sustained (بدايات "
        "مجدولة open-loop، ويُقاس الانحراف والمعدل المحقق) — "
        "بهويات متميزة وحصة "
        "واسعة ما لم يُذكر غير ذلك. زمن الإرسال مقاس عند العميل؛ "
        "زمن الانتظار/التحليل/النهاية-لنهاية من طوابع الخادم "
        "(`created_at/started_at/finished_at`) في سجل المهمة. "
        "`created_at` يُختم أثناء معالجة الإرسال، فزمن نهاية-لنهاية "
        "لا يشمل الرفع؛ «المدرك تقريبي» = زمن إرسال العميل + "
        "نهاية-لنهاية (حد أعلى تقريبي لتداخل بسيط). عمق "
        "الطابور والجاري عيّنات من `GET /health` كل 20ms أثناء "
        "الدفعة (أقصى عيّنة، قد يفوت الذروة الحقيقية بين عيّنتين)؛ "
        "الذاكرة RSS تقريبية لعملية الخادم من `/proc/<pid>/status`. "
        "النسب المئوية باستيفاء خطي. بعد "
        "التصريف يُجلب كل مهمة مقبولة مرة للتحقق من الحالة ووسم "
        "`is_fake` وحذف الصوت، ويُفحص مجلد الصوت المؤقت عن بقايا."
    )
    lines.append("")
    lines.append("## دفعات متدرجة / Graduated bursts")
    lines.append("")
    lines.append(
        "| سيناريو | n | تأخير وهمي (s) | قبول/رفض | إرسال "
        "p50/p95 (s) | انتظار طابور p50/p95 (s) | تحليل "
        "p50/p95 (s) | نهاية-لنهاية p50/p95 (s) | مدرك تقريبي "
        "p95 (s) | أقصى عمق طابور (عيّنة) | أقصى جارٍ (عيّنة) | "
        "زمن كلي (s) | مهام ناجحة/ث | RSS ذروة (Δ عن قبل) MiB | "
        "أخطاء |"
    )
    lines.append("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
    for r in bursts:
        errors = ", ".join(
            f"{code}×{count}"
            for code, count in r["error_code_counts"].items()
        ) or "—"
        rss_delta = (
            None if r["rss_peak_mib"] is None or r["rss_before_mib"] is None
            else r["rss_peak_mib"] - r["rss_before_mib"]
        )
        lines.append(
            f"| {r['name']} | {r['n']} | {r['delay_seconds']:.2f} | "
            f"{r['accepted']}/{r['rejected']} | "
            f"{_lat(r['submit_latency'])} | {_lat(r['queue_wait'])} | "
            f"{_lat(r['analysis_time'])} | {_lat(r['e2e_latency'])} | "
            f"{_fmt(r['perceived_latency_approx']['p95_s'])} | "
            f"{r['max_queue_depth_sampled']} | "
            f"{r['max_running_sampled']} | {r['wall_total_s']:.2f} | "
            f"{_fmt(r['throughput_succeeded_per_s'], 2)} | "
            f"{_fmt(r['rss_peak_mib'], 1)} (+{_fmt(rss_delta, 1)}) | "
            f"{errors} |"
        )
    lines.append("")
    lines.append(
        "قراءة الجدول: مع الموديل السريع يهيمن زمن الإرسال/المعالجة "
        "على الـAPI نفسه؛ مع النوم المضبوط يهيمن انتظار الطابور "
        "لأن العمال (`max_concurrency`) مشغولون مدة النوم لكل مهمة "
        "— هذا سلوك طابور متوقع، لا قياس استدلال. «مهام ناجحة/ث» "
        "مشتقة من زمن تصريف الدفعة كلها، وليست معدلًا مستدامًا "
        "مقاسًا بحمل ثابت طويل. قارن زمن الإرسال بخط الأساس "
        "التسلسلي أدناه: الفارق الكبير بينهما عند الدفعات هو "
        "تنافس/تسلسل معالجة الإرسال نفسه (multipart+كتابة ملف+"
        "تحقق) على حلقة خادم واحدة وعميل على الجهاز نفسه، لا "
        "انتظار طابور التحليل."
    )
    lines.append("")
    lines.append("## الحصة والسعة وحد المعدل والحمل المستدام / "
                 "Quota, capacity, rate limit, sustained rate")
    lines.append("")
    for r in probes:
        sustained = (
            f"، معدل مستدام مستهدف "
            f"{r['sustained_target_rate_per_s']}/s ومحقق "
            f"{_fmt(r.get('sustained_achieved_rate_per_s'), 2)}/s "
            f"(انحراف إيقاع p95 "
            f"{_fmt(r['pace_drift']['p95_s'])}s؛ معدل تصريف الوهمي "
            f"النائم = التزامن/التأخير، بلا حساب)"
            if r.get("sustained_target_rate_per_s") else ""
        )
        lines.append(
            f"- **{r['name']}** (n={r['n']}"
            f"{'، تسلسلي واحدًا تلو الآخر' if r.get('sequential') else '، إرسال مُيقَّع' if r.get('sustained_target_rate_per_s') else '، دفعة متزامنة'}"
            f"{sustained}"
            f"، تأخير وهمي "
            f"{r['delay_seconds']:.2f}s، هوية "
            f"{'واحدة' if r['single_identity'] else 'متميزة'}، "
            f"حصة يومية {r['daily_quota_minutes']} دقيقة، "
            f"`queue_max_size={r['queue_max_size']}`، "
            f"حد معدل {r['rate_limit_per_minute']}/دقيقة): "
            f"قبول {r['accepted']} (عادية {r['normal_priority']}، "
            f"منخفضة {r['low_priority']}، فوق الحصة "
            f"{r['over_quota']})، رفض {r['rejected']} "
            f"{r['error_code_counts'] or ''}، حالات HTTP "
            f"{r['status_counts']}، أقصى عمق طابور معيّن "
            f"{r['max_queue_depth_sampled']}، إرسال "
            f"p50/p95 {_lat(r['submit_latency'])}s، "
            f"نهاية-لنهاية p50/p95 {_lat(r['e2e_latency'])}s، "
            f"زمن كلي {r['wall_total_s']:.2f}s، "
            f"RSS ذروة {_fmt(r['rss_peak_mib'], 1)}MiB."
        )
    lines.append("")
    lines.append(
        "الحصة بالتصميم **لا ترفض أبدًا**: فوق الحصة يعني أولوية "
        "منخفضة في طابور متدرج. الرفض الصريح يأتي من امتلاء سعة "
        "الطابور (`503 QUEUE_FULL` مع `Retry-After`؛ السعة للمنتظرين "
        "فقط والجاري فوقها) أو سقف منتظري هوية واحدة "
        "(`429 IDENTITY_QUEUE_LIMIT`، سيناريو fairness: مغمّر واحد "
        "يُرفض فائضه بينما تُقبل ضحية أخيرة بموضع عادل صغير) أو "
        "حد المعدل (`429 RATE_LIMITED`). كلها أرقام موديل وهمي "
        "موسوم، ليست سعة إنتاج."
    )
    lines.append("")
    lines.append("## فحوص الثوابت / Invariant checks")
    lines.append("")
    lines.append(
        f"{len(checks) - len(failed_checks)}/{len(checks)} ناجحة."
    )
    if failed_checks:
        for c in failed_checks:
            lines.append(f"- ❌ {c['name']}: {c['detail']}")
    else:
        lines.append(
            "- كلها ناجحة: قبول+رفض=n، تصريف كامل، كل مقبول نجح، "
            "كل نتيجة موسومة وهمية، الصوت محذوف ولا بقايا على "
            "القرص، لا أكواد خطأ غير متوقعة، وسلوك الحصة/السعة/"
            "المعدل كما هو مصمم."
        )
    lines.append("")
    lines.append("## حدود صريحة / Explicit limits")
    lines.append("")
    lines.append(
        "- **موديل وهمي:** النوم المضبوط يحجز عاملًا دون أي حساب؛ "
        "الموديل الحقيقي يستهلك CPU/GPU وذاكرة أوزان ويفكّ الصوت "
        "بـffmpeg لغير WAV. لا رقم هنا يتنبأ بسعة إنتاج أو بعدد "
        "كروت أو مستخدمين متزامنين."
    )
    lines.append(
        "- **عميل وخادم عمليتان على جهاز واحد** وloopback: تنافس "
        "CPU على الأنوية نفسها (أرقام الإرسال حد أعلى)، وRSS "
        "لعملية الخادم وحدها، ولا شبكة/TLS/proxy، ولا تحقق "
        "توكن جهاز (وضع تطوير محلي)، ولا Redis/Postgres — المخزن "
        "ذاكرة عملية واحدة كما في الإعداد الافتراضي."
    )
    lines.append(
        "- **حمل قصير** (دفعات + معدل مستدام لثوانٍ) بصوت 1s "
        "صامت، لا soak طويل ولا "
        "مزيج واقعي (مدد/صيغ/أحجام مختلفة، إعادة محاولات، "
        "polling من التطبيق لكل مهمة أثناء الانتظار). أزمنة "
        "الإرسال عند n الكبير تشمل تنافس العميل نفسه."
    )
    lines.append(
        "- عمق الطابور أقصى **عيّنة** كل 20ms وقد يفوت الذروة؛ "
        "`queue_position` في الردود تقريبي بالتصميم. أعد التشغيل "
        "على عتاد هادئ وقارن الاتجاه لا الرقم الواحد؛ الأرقام "
        "تتغير مع حمل الجهاز وقت القياس."
    )
    lines.append(
        "- ما يثبته هذا الاختبار فعلًا: طبقة الـAPI/الطابور/الحصة "
        "تتحمل دفعات بهذه الأحجام محليًا دون أخطاء غير متوقعة أو "
        "تسرب صوت أو كسر أولويات، وأن الرفض عند السعة/المعدل "
        "صريح وموسوم. ما لا يثبته: أي شيء عن الموديل الحقيقي أو "
        "النشر أو تعدد النسخ."
    )
    lines.append("")
    return "\n".join(lines)



def _serve_child(argv: list[str]) -> int:
    """Hidden mode: serve the fake-model app on loopback for a parent
    load run. Fake model only — there is deliberately no flag here
    that could point this at the real model or a public interface.
    Prints ``PORT <n>`` on stdout once listening."""
    parser = argparse.ArgumentParser()
    parser.add_argument("--serve", action="store_true")
    parser.add_argument("--delay", type=float, required=True)
    parser.add_argument("--max-concurrency", type=int, default=2)
    parser.add_argument("--queue-max-size", type=int, default=1000)
    parser.add_argument("--daily-quota-minutes", type=float, default=1440.0)
    parser.add_argument("--rate-limit-per-minute", type=int, default=10_000)
    parser.add_argument("--queue-max-waiting-per-identity", type=int,
                        default=16)
    parser.add_argument("--tmp-dir", type=Path, required=True)
    args = parser.parse_args(argv)

    settings = Settings(
        allow_unauthenticated=True,  # loopback-only child, no secrets
        tmp_dir=args.tmp_dir,
        model_backend="fake",
        store_backend="memory",
        max_concurrency=args.max_concurrency,
        queue_max_size=args.queue_max_size,
        queue_max_waiting_per_identity=(
            args.queue_max_waiting_per_identity),
        daily_quota_minutes=args.daily_quota_minutes,
        rate_limit_per_minute=args.rate_limit_per_minute,
        analysis_timeout_seconds=max(60.0, args.delay * 10),
        job_retention_seconds=3600.0,
    )
    app = create_app(settings, model=DelayedFakeModel(args.delay))
    server = uvicorn.Server(uvicorn.Config(
        app, host="127.0.0.1", port=0, log_level="warning",
        access_log=False, lifespan="on",
    ))

    async def run() -> None:
        task = asyncio.create_task(server.serve())
        while not server.started:
            if task.done():
                raise RuntimeError(f"uvicorn failed: {task.exception()!r}")
            await asyncio.sleep(0.01)
        port = server.servers[0].sockets[0].getsockname()[1]
        print(f"PORT {port}", flush=True)
        await task

    asyncio.run(run())
    return 0


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    if "--serve" in argv:
        return _serve_child(argv)
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--sizes", default="10,50,100,250",
        help="comma-separated concurrent burst sizes",
    )
    parser.add_argument(
        "--slow-delay", type=float, default=0.2,
        help="controlled fake-model sleep for slow scenarios (s)",
    )
    parser.add_argument("--max-concurrency", type=int, default=2)
    parser.add_argument(
        "--quick", action="store_true",
        help="small smoke run (sizes 10,25; slow delay 0.05); "
             "writes to stdout only unless --out is given",
    )
    parser.add_argument("--out", type=Path, default=None,
                        help=f"report path (default {DEFAULT_REPORT})")
    parser.add_argument("--json-out", type=Path, default=None,
                        help="also write raw results+checks as JSON")
    args = parser.parse_args(argv)

    if args.quick:
        sizes, slow_delay = [10, 25], 0.05
        out = args.out  # None -> stdout only, keep full report intact
        command = ".venv/bin/python scripts/load_test.py --quick"
    else:
        sizes = [int(s) for s in args.sizes.split(",") if s.strip()]
        slow_delay = args.slow_delay
        out = args.out or DEFAULT_REPORT
        command = ".venv/bin/python scripts/load_test.py"
        if args.sizes != "10,50,100,250" or slow_delay != 0.2 \
                or args.max_concurrency != 2:
            command += (
                f" --sizes {args.sizes} --slow-delay {slow_delay} "
                f"--max-concurrency {args.max_concurrency}"
            )
    if not sizes or any(s <= 0 for s in sizes):
        parser.error("--sizes must be positive integers")
    if slow_delay < 0 or not math.isfinite(slow_delay):
        parser.error("--slow-delay must be finite and >= 0")
    if args.max_concurrency <= 0:
        parser.error("--max-concurrency must be positive")

    loadavg_start = os.getloadavg()[0] if hasattr(os, "getloadavg") else None
    results = asyncio.run(run_suite(sizes, slow_delay,
                                    args.max_concurrency,
                                    quick=args.quick))
    checks = check_invariants(results)
    report = render_report(
        results, checks, command=command,
        generated_at=datetime.now(timezone.utc),
        loadavg_start=loadavg_start,
    )
    if out is not None:
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(report, encoding="utf-8")
        print(f"report written: {out}")
    else:
        print(report)
    if args.json_out is not None:
        args.json_out.write_text(
            json.dumps({"results": results, "checks": checks},
                       ensure_ascii=False, indent=2),
            encoding="utf-8",
        )
        print(f"json written: {args.json_out}")

    for r in results:
        print(
            f"{r['name']}: n={r['n']} accepted={r['accepted']} "
            f"rejected={r['rejected']} succeeded={r['succeeded']} "
            f"submit_p95={_fmt(r['submit_latency']['p95_s'])}s "
            f"e2e_p95={_fmt(r['e2e_latency']['p95_s'])}s "
            f"max_queue_sampled={r['max_queue_depth_sampled']} "
            f"wall={r['wall_total_s']:.2f}s "
            f"errors={r['error_code_counts'] or '-'}"
        )
    failed = [c for c in checks if not c["ok"]]
    print(f"invariant checks: {len(checks) - len(failed)}/{len(checks)} passed")
    for c in failed:
        print(f"  FAILED: {c['name']}: {c['detail']}")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
