# SPDX-License-Identifier: AGPL-3.0-or-later
"""CPU/GPU benchmark for the real Quran Muaalem model (timing only).

Generates deterministic synthetic audio (modulated tone, NOT Quranic
recitation) at 5/10/20 s and measures, through the same
RealMuaalemRunner the backend uses:
  - cold model load time,
  - per-segment inference time (2 repeats each),
  - peak RSS of this process,
  - concurrency 1 vs 2 (total wall time for two 10 s segments).

This measures latency/memory only. It says NOTHING about correction
accuracy — that needs real, licensed recitation samples with known
references, which this script deliberately does not fabricate.

Usage:
  .venv/bin/python scripts/benchmark_muaalem.py \
      --model-path ../models/muaalem-model-v3_2 --device auto --dtype auto

--device auto|cpu|cuda|cuda:N and --dtype auto pick the safe dtype
for the card (T4-class float16, Ampere+ bfloat16, CPU float32;
app/compute_device.py). GPU runs need a CUDA torch build instead
of the CPU wheel pinned in requirements-model.txt.
"""
from __future__ import annotations

import argparse
import json
import math
import resource
import struct
import threading
import time
import wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app.model_port import AnalysisRequest  # noqa: E402
from app.muaalem_model import RealMuaalemRunner  # noqa: E402

SAMPLE_RATE = 16000


def make_tone_wav(path: Path, seconds: float) -> None:
    """Speech-like modulated tone; timing load is value-independent."""
    frames = int(seconds * SAMPLE_RATE)
    with wave.open(str(path), "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(SAMPLE_RATE)
        buf = bytearray()
        for i in range(frames):
            t = i / SAMPLE_RATE
            envelope = 0.5 + 0.5 * math.sin(2 * math.pi * 3 * t)
            value = envelope * (
                0.6 * math.sin(2 * math.pi * 140 * t)
                + 0.3 * math.sin(2 * math.pi * 280 * t)
                + 0.1 * math.sin(2 * math.pi * 420 * t)
            )
            buf += struct.pack("<h", int(max(-1.0, min(1.0, value)) * 12000))
        wav.writeframes(bytes(buf))


def rss_mib() -> float:
    with open("/proc/self/status", encoding="utf-8") as fh:
        for line in fh:
            if line.startswith("VmRSS:"):
                return int(line.split()[1]) / 1024.0
    return -1.0


class RssSampler(threading.Thread):
    def __init__(self) -> None:
        super().__init__(daemon=True)
        self.peak = 0.0
        # Not ``_stop``: that shadows threading.Thread._stop() and
        # breaks join() (hit on the first real run, 2026-12-18).
        self._stop_event = threading.Event()

    def run(self) -> None:
        while not self._stop_event.is_set():
            self.peak = max(self.peak, rss_mib())
            time.sleep(0.05)

    def stop(self) -> float:
        self._stop_event.set()
        self.join(timeout=2)
        return max(self.peak, rss_mib())


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--model-path", required=True)
    parser.add_argument("--device", default="auto",
                        help="auto|cpu|cuda|cuda:N")
    parser.add_argument("--dtype", default="auto",
                        help="auto|float32|float16|bfloat16 (clamped to safe)")
    parser.add_argument("--threads", type=int, default=None)
    parser.add_argument("--workdir", default="/tmp/isghaa-bench")
    args = parser.parse_args()

    workdir = Path(args.workdir)
    workdir.mkdir(parents=True, exist_ok=True)
    segments = {}
    for seconds in (5, 10, 20):
        path = workdir / f"tone-{seconds}s.wav"
        make_tone_wav(path, seconds)
        segments[seconds] = path

    sampler = RssSampler()
    sampler.start()
    results: dict = {
        "model_path": args.model_path,
        "device": args.device,
        "dtype": args.dtype,
        "threads": args.threads,
        "rss_before_load_mib": round(rss_mib(), 1),
    }

    runner = RealMuaalemRunner(
        args.model_path, args.dtype, args.threads, device=args.device
    )
    request = AnalysisRequest(1, 1, 1, "hafs", 5.0)

    # Cold load + first inference are separated: load via private hook
    # so load time is not hidden inside the first segment.
    t0 = time.perf_counter()
    runner._load()
    results["cold_load_seconds"] = round(time.perf_counter() - t0, 3)
    # Warmup (dummy silence inference + CUDA sync) excluded from
    # segment timings, exactly like production startup.
    t0 = time.perf_counter()
    runner.warmup()
    results["warmup_seconds"] = round(time.perf_counter() - t0, 3)
    results["compute"] = runner.compute_info
    results["rss_after_load_mib"] = round(rss_mib(), 1)
    # quran-muaalem forces float32 on CPU; record what actually ran.
    results["effective_dtype"] = str(runner._model.dtype)
    print(f"[bench] cold_load={results['cold_load_seconds']}s "
          f"rss_after_load={results['rss_after_load_mib']}MiB "
          f"effective_dtype={results['effective_dtype']}",
          file=sys.stderr, flush=True)

    import torch

    results["torch_version"] = torch.__version__
    results["torch_threads"] = torch.get_num_threads()

    timings: dict[str, list[float]] = {}
    for seconds, path in segments.items():
        req = AnalysisRequest(1, 1, 1, "hafs", float(seconds))
        runs = []
        for _ in range(2):
            t0 = time.perf_counter()
            out = runner(path, req)
            runs.append(round(time.perf_counter() - t0, 3))
            results[f"predicted_phonemes_{seconds}s"] = out.predicted_phonemes[:120]
            results[f"errors_{seconds}s"] = len(out.errors)
            print(f"[bench] segment {seconds}s run={runs[-1]}s "
                  f"errors={len(out.errors)} rss={rss_mib():.0f}MiB",
                  file=sys.stderr, flush=True)
        timings[str(seconds)] = runs
    results["segment_seconds"] = timings

    # Concurrency: two 10 s segments, sequential vs 2 threads.
    req10 = AnalysisRequest(1, 1, 1, "hafs", 10.0)
    t0 = time.perf_counter()
    runner(segments[10], req10)
    runner(segments[10], req10)
    results["two_10s_sequential_seconds"] = round(time.perf_counter() - t0, 3)

    t0 = time.perf_counter()
    with ThreadPoolExecutor(max_workers=2) as pool:
        list(pool.map(lambda _: runner(segments[10], req10), range(2)))
    results["two_10s_concurrent2_seconds"] = round(time.perf_counter() - t0, 3)

    results["peak_rss_mib_sampled"] = round(sampler.stop(), 1)
    results["peak_rss_mib_ru_maxrss"] = round(
        resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1024.0, 1
    )
    print(json.dumps(results, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
