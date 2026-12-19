#!/usr/bin/env python3
"""Benchmark Quran Muaalem (obadx/muaalem-model-v3_2) on Kaggle CPU/GPU.

Timing only. The default audio is SYNTHETIC (harmonic chirp + noise),
clearly labelled in the report; it measures latency/memory, never accuracy.
Set REAL_AUDIO_PATH to a 16 kHz mono wav of real recitation to also time
a real clip. Prints one JSON report at the end and writes
/kaggle/working/muaalem_benchmark.json when that directory exists.
"""
from __future__ import annotations

import gc
import json
import os
import platform
import statistics
import subprocess
import sys
import threading
import time
import traceback

MODEL_ID = os.environ.get("MUAALEM_MODEL_ID", "obadx/muaalem-model-v3_2")
DURATIONS = [5, 10, 20]
REPEATS = int(os.environ.get("BENCH_REPEATS", "3"))
REAL_AUDIO_PATH = os.environ.get("REAL_AUDIO_PATH", "")
SR = 16000

report: dict = {
    "model": MODEL_ID,
    "audio_kind": "synthetic_timing_only_not_recitation",
    "environment": {},
    "devices": {},
    "errors": [],
}


def log(*args):
    print(*args, flush=True)


def rss_mb() -> float | None:
    try:
        with open("/proc/self/status") as fh:
            for line in fh:
                if line.startswith("VmRSS:"):
                    return round(int(line.split()[1]) / 1024, 1)
    except Exception:
        pass
    return None


# Pinned dependency sets. Why: quran-muaalem 0.4.6 declares only lower
# bounds (transformers>=4.55.0, numpy>=2.2.6, torch>=2.7.0), so pip
# resolved transformers 5.20.2 on Kaggle, whose import of
# AutoFeatureExtractor/GenerationMixin broke with the installed numpy and
# the model never loaded. The v3_2 checkpoint was trained/saved with
# transformers 4.55.0 (model card framework versions), so pin the last
# 4.55 patch. torch is NOT reinstalled: Kaggle's preinstalled CUDA build
# already satisfies >=2.7.0 and reinstalling would lose the GPU build.
PINNED_DEPS = [
    "transformers==4.55.4",
    "numpy==2.2.6",
    "tokenizers==0.22.2",
    "huggingface_hub>=0.34,<1.0",
    "quran-muaalem==0.4.6",
]
# Fallback if the primary pin set cannot resolve/install on the Kaggle
# image: last transformers 4.x release (still pre-5.0 API break) and a
# numpy range satisfying quran-muaalem's >=2.2.6 without jumping majors.
FALLBACK_DEPS = [
    "transformers==4.57.6",
    "numpy>=2.2.6,<2.4",
    "tokenizers>=0.22,<=0.23.3",
    "huggingface_hub>=0.34,<1.0",
    "quran-muaalem==0.4.6",
]
# Last resort: quran-muaalem without its heavy nemo-toolkit[asr] chain
# (only needed for the FastConformer model, not v3_2 Wav2Vec2-BERT),
# plus the light deps its inference path actually imports.
NO_DEPS_FALLBACK = [
    "transformers==4.55.4",
    "numpy==2.2.6",
    "tokenizers==0.22.2",
    "huggingface_hub>=0.34,<1.0",
    "quran-transcript>=0.11.0",
    "diff-match-patch>=20241021",
    "rich>=14.1.0",
]


def _installed_version(dist: str) -> str | None:
    from importlib import metadata

    try:
        return metadata.version(dist)
    except metadata.PackageNotFoundError:
        return None


def _deps_satisfied() -> bool:
    """Check pins via metadata only, WITHOUT importing transformers:
    importing a broken transformers first would cache it in-process and
    a later downgrade would not take effect without a kernel restart."""
    if _installed_version("transformers") not in ("4.55.4", "4.57.6"):
        return False
    if _installed_version("quran-muaalem") is None:
        return False
    numpy_v = _installed_version("numpy")
    return numpy_v is not None and numpy_v.startswith("2.")


def _pip_install(specs: list[str], extra: list[str] | None = None):
    cmd = [sys.executable, "-m", "pip", "install", "-q"] + (extra or []) + specs
    log("pip install:", " ".join(specs), extra or "")
    subprocess.check_call(cmd)


def _verify_imports() -> bool:
    """The exact imports that broke under transformers 5.20.2."""
    code = (
        "from transformers import AutoFeatureExtractor, AutoModel\n"
        "from transformers.generation import GenerationMixin\n"
        "import numpy, quran_muaalem\n"
        "print('imports OK')\n"
    )
    result = subprocess.run(
        [sys.executable, "-c", code], capture_output=True, text=True
    )
    if result.returncode != 0:
        log("Import verification failed:\n", result.stderr[-2000:])
        return False
    log(result.stdout.strip())
    return True


def ensure_deps():
    if "transformers" in sys.modules:
        loaded = getattr(sys.modules["transformers"], "__version__", "?")
        if loaded not in ("4.55.4", "4.57.6"):
            log(
                f"WARNING: transformers {loaded} already imported in this "
                "kernel; pinned install will apply on disk but this process "
                "keeps the old module. Restart the kernel and Run All again."
            )
    if _deps_satisfied() and _verify_imports():
        log("Pinned deps already satisfied.")
        return
    try:
        _pip_install(PINNED_DEPS)
        if _verify_imports():
            return
        raise RuntimeError("primary pins installed but imports still broken")
    except Exception as exc:  # noqa: BLE001
        log("Primary pinned install failed, trying fallback set:", exc)
    try:
        _pip_install(FALLBACK_DEPS)
        if _verify_imports():
            return
        raise RuntimeError("fallback pins installed but imports still broken")
    except Exception as exc:  # noqa: BLE001
        log("Fallback install failed, trying --no-deps last resort:", exc)
    _pip_install(NO_DEPS_FALLBACK)
    _pip_install(["quran-muaalem==0.4.6"], extra=["--no-deps"])
    if not _verify_imports():
        raise RuntimeError(
            "All dependency sets failed import verification; see log above. "
            "Restart the Kaggle kernel and Run All from the install cell."
        )


def synthetic_audio(seconds: float):
    """Harmonic chirp + light noise. NOT recitation; timing only."""
    import numpy as np

    rng = np.random.default_rng(42)
    t = np.arange(int(seconds * SR), dtype=np.float64) / SR
    freq = 110 + 55 * np.sin(2 * np.pi * 0.25 * t)
    phase = 2 * np.pi * np.cumsum(freq) / SR
    wave = 0.5 * np.sin(phase) + 0.25 * np.sin(2 * phase) + 0.1 * np.sin(3 * phase)
    wave *= 0.7 + 0.3 * np.sin(2 * np.pi * 2 * t)  # syllable-like envelope
    wave += 0.01 * rng.standard_normal(len(t))
    return (wave / max(1e-9, abs(wave).max()) * 0.9).astype("float32")


def load_real_audio(path: str):
    import wave as wavemod

    import numpy as np

    with wavemod.open(path) as wf:
        assert wf.getframerate() == SR, f"need {SR} Hz, got {wf.getframerate()}"
        frames = wf.readframes(wf.getnframes())
        width, channels = wf.getsampwidth(), wf.getnchannels()
    dtype = {1: "int8", 2: "int16", 4: "int32"}[width]
    audio = np.frombuffer(frames, dtype=dtype).astype("float32")
    if channels > 1:
        audio = audio.reshape(-1, channels).mean(axis=1)
    peak = max(1.0, float(abs(audio).max()))
    return audio / peak


def pick_dtype(device: str):
    """Model dtype per device.

    CPU: float32 (unchanged; measured working).
    CUDA: float16 on pre-Ampere cards (T4 = sm_75, Kaggle's GPU) and
    bfloat16 only on Ampere+ (sm_80+). Measured failure 2026-12-18:
    loading in bfloat16 on a T4 died at warmup in LayerNorm with
    "expected scalar type Float but found BFloat16" — the checkpoint's
    norm layers stay float32 while the rest converted, and T4 has no
    native bf16 anyway. float16 is T4's native half precision.
    Override with MUAALEM_GPU_DTYPE=float16|bfloat16|float32.
    """
    import torch

    if device != "cuda":
        return torch.float32
    override = os.environ.get("MUAALEM_GPU_DTYPE", "").strip().lower()
    if override in ("float16", "fp16", "half"):
        return torch.float16
    if override in ("bfloat16", "bf16"):
        return torch.bfloat16
    if override in ("float32", "fp32"):
        return torch.float32
    major, _minor = torch.cuda.get_device_capability(0)
    return torch.bfloat16 if major >= 8 else torch.float16


def _cast_inputs(inputs: dict, device: str, dtype) -> dict:
    """Move inputs to device and cast floating tensors to model dtype,
    so LayerNorm never sees a dtype mismatch (the T4 warmup failure)."""
    import torch

    out = {}
    for k, v in inputs.items():
        if hasattr(v, "to"):
            v = v.to(device)
            if torch.is_tensor(v) and v.is_floating_point():
                v = v.to(dtype)
        out[k] = v
    return out


def load_model(device: str, dtype=None):
    """Return (run_fn, load_seconds, backend_name, dtype_name).

    run_fn(list_of_waveforms) -> None, raises on failure.
    Tries the official quran-muaalem Muaalem class first, then plain
    transformers AutoModel with trust_remote_code.
    """
    import torch

    if dtype is None:
        dtype = pick_dtype(device)
    dtype_name = str(dtype).replace("torch.", "")
    t0 = time.perf_counter()
    errors = []

    # Path 1: official package.
    try:
        from quran_muaalem import Muaalem

        try:
            engine = Muaalem(model_name_or_path=MODEL_ID)
        except TypeError:
            engine = Muaalem(MODEL_ID)
        model = getattr(engine, "model", None)
        extractor = getattr(engine, "feature_extractor", None) or getattr(
            engine, "processor", None
        )
        if model is None:
            raise RuntimeError("Muaalem object exposes no .model")
        model.to(device=device, dtype=dtype).eval()

        def run_official(waves):
            if extractor is not None:
                inputs = extractor(
                    waves, sampling_rate=SR, return_tensors="pt", padding=True
                )
                inputs = _cast_inputs(inputs, device, dtype)
                with torch.no_grad():
                    model(**inputs)
            else:
                for w in waves:
                    engine(w)  # last-resort callable API

        return (
            run_official,
            time.perf_counter() - t0,
            "quran_muaalem.Muaalem",
            dtype_name,
        )
    except Exception as exc:  # noqa: BLE001
        errors.append(f"quran_muaalem: {exc!r}")
        log("Official package path failed, falling back:", exc)

    # Path 2: transformers with remote code (custom multilevel CTC arch).
    from transformers import AutoFeatureExtractor, AutoModel

    extractor = AutoFeatureExtractor.from_pretrained(MODEL_ID)
    model = AutoModel.from_pretrained(
        MODEL_ID, trust_remote_code=True, torch_dtype=dtype
    ).to(device).eval()

    def run_hf(waves):
        inputs = extractor(
            waves, sampling_rate=SR, return_tensors="pt", padding=True
        )
        inputs = _cast_inputs(inputs, device, dtype)
        with torch.no_grad():
            model(**inputs)

    return (
        run_hf,
        time.perf_counter() - t0,
        "transformers.AutoModel(trust_remote_code)",
        dtype_name,
    )


def sync(device: str):
    if device == "cuda":
        import torch

        torch.cuda.synchronize()


def time_runs(run_fn, waves, device: str, repeats: int) -> dict:
    times = []
    for _ in range(repeats):
        sync(device)
        t0 = time.perf_counter()
        run_fn(waves)
        sync(device)
        times.append(time.perf_counter() - t0)
    return {
        "runs_s": [round(x, 3) for x in times],
        "median_s": round(statistics.median(times), 3),
        "min_s": round(min(times), 3),
    }


def bench_device(device: str) -> dict:
    import torch

    out: dict = {"device": device}
    rss_before = rss_mb()
    try:
        run_fn, load_s, backend, dtype_name = load_model(device)
    except Exception as exc:  # noqa: BLE001
        out["error"] = f"model load failed: {exc!r}"
        out["traceback"] = traceback.format_exc()[-3000:]
        return out
    out["backend"] = backend
    out["dtype"] = dtype_name
    out["load_s"] = round(load_s, 2)
    out["rss_mb_before"] = rss_before
    out["rss_mb_after_load"] = rss_mb()
    if device == "cuda":
        out["gpu_name"] = torch.cuda.get_device_name(0)
        out["gpu_mem_mb_after_load"] = round(
            torch.cuda.memory_allocated() / 1e6, 1
        )

    clips = {d: synthetic_audio(d) for d in DURATIONS}
    if REAL_AUDIO_PATH and os.path.exists(REAL_AUDIO_PATH):
        try:
            real = load_real_audio(REAL_AUDIO_PATH)
            clips["real"] = real
            out["real_audio_seconds"] = round(len(real) / SR, 2)
            report["audio_kind"] = "synthetic_plus_real_clip_timing_only"
        except Exception as exc:  # noqa: BLE001
            out["real_audio_error"] = repr(exc)

    # Warmup (excluded from timings). On CUDA, a warmup failure in a
    # half-precision dtype (the measured T4 bfloat16 LayerNorm error)
    # reloads the model in float32 and retries once, so the GPU path
    # still produces numbers instead of dying. CPU is unchanged.
    try:
        run_fn([clips[5]])
        sync(device)
    except Exception as exc:  # noqa: BLE001
        if device != "cuda" or out.get("dtype") == "float32":
            out["error"] = f"warmup inference failed: {exc!r}"
            out["traceback"] = traceback.format_exc()[-3000:]
            return out
        log(
            f"CUDA warmup failed in {out.get('dtype')} ({exc!r}); "
            "reloading in float32 as fallback."
        )
        out["dtype_fallback_from"] = out["dtype"]
        out["dtype_fallback_error"] = repr(exc)
        try:
            run_fn, load_s, backend, dtype_name = load_model(
                device, dtype=torch.float32
            )
            out["backend"] = backend
            out["dtype"] = dtype_name
            out["load_s_fallback"] = round(load_s, 2)
            run_fn([clips[5]])
            sync(device)
        except Exception as exc2:  # noqa: BLE001
            out["error"] = f"warmup failed in half precision and float32: {exc2!r}"
            out["traceback"] = traceback.format_exc()[-3000:]
            return out

    out["single"] = {}
    for key, wave in clips.items():
        try:
            stats = time_runs(run_fn, [wave], device, REPEATS)
            secs = key if isinstance(key, int) else out.get("real_audio_seconds")
            if secs:
                stats["rtf_median"] = round(stats["median_s"] / secs, 4)
                stats["segments_per_s"] = round(1 / stats["median_s"], 3)
            out["single"][str(key)] = stats
        except Exception as exc:  # noqa: BLE001
            out["single"][str(key)] = {"error": repr(exc)}

    # Batch: 4 x 10 s in one forward pass, if padding path supports it.
    try:
        stats = time_runs(run_fn, [clips[10]] * 4, device, max(1, REPEATS - 1))
        stats["per_segment_s"] = round(stats["median_s"] / 4, 3)
        stats["segments_per_s"] = round(4 / stats["median_s"], 3)
        out["batch_4x10s"] = stats
    except Exception as exc:  # noqa: BLE001
        out["batch_4x10s"] = {"error": f"batch unsupported/failed: {exc!r}"}

    # Concurrency: N threads, each one 10 s segment, shared model.
    out["concurrency_10s"] = {}
    for workers in (1, 2, 4):
        errors: list[str] = []

        def job():
            try:
                run_fn([clips[10]])
                sync(device)
            except Exception as exc:  # noqa: BLE001
                errors.append(repr(exc))

        threads = [threading.Thread(target=job) for _ in range(workers)]
        t0 = time.perf_counter()
        for th in threads:
            th.start()
        for th in threads:
            th.join()
        wall = time.perf_counter() - t0
        out["concurrency_10s"][str(workers)] = {
            "wall_s": round(wall, 3),
            "segments_per_s": round(workers / wall, 3) if wall else None,
            "errors": errors,
        }

    out["rss_mb_after_bench"] = rss_mb()
    if device == "cuda":
        out["gpu_mem_peak_mb"] = round(torch.cuda.max_memory_allocated() / 1e6, 1)
    return out


def main():
    ensure_deps()
    import torch

    report["environment"] = {
        "python": sys.version.split()[0],
        "platform": platform.platform(),
        "cpu_count": os.cpu_count(),
        "torch": torch.__version__,
        "cuda_available": torch.cuda.is_available(),
        "gpu_count": torch.cuda.device_count(),
        "rss_mb_start": rss_mb(),
    }
    for dist in ("transformers", "numpy", "quran-muaalem", "huggingface_hub"):
        report["environment"][dist] = _installed_version(dist)
    log("Environment:", json.dumps(report["environment"], indent=2))
    if not torch.cuda.is_available():
        log("WARNING: no GPU visible. Enable Kaggle GPU accelerator "
            "(Settings > Accelerator > GPU T4 x2) for GPU numbers; "
            "CPU benchmark will still run.")

    devices = ["cpu"] + (["cuda"] if torch.cuda.is_available() else [])
    for device in devices:
        log(f"\n=== Benchmarking on {device} ===")
        report["devices"][device] = bench_device(device)
        gc.collect()
        if device == "cuda":
            torch.cuda.empty_cache()

    print("\n===== MUAALEM BENCHMARK REPORT (JSON) =====")
    text = json.dumps(report, indent=2, ensure_ascii=False)
    print(text)
    for out_dir in ("/kaggle/working", "."):
        if os.path.isdir(out_dir):
            path = os.path.join(out_dir, "muaalem_benchmark.json")
            with open(path, "w", encoding="utf-8") as fh:
                fh.write(text)
            log("Wrote", path)
            break


if __name__ == "__main__":
    main()
