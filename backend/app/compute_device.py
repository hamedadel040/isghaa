# SPDX-License-Identifier: AGPL-3.0-or-later
"""Compute-device and dtype selection for the Muaalem model.

Pure, torch-free logic: the caller injects a :class:`CudaProbe`
result (production probes torch lazily in :func:`probe_torch_cuda`),
so every rule here is unit-testable on a machine with no GPU.

Rules (the Kaggle lesson, measured 2026-12-18): the checkpoint's
norm layers stay float32 while the rest converts, and loading in
bfloat16 on a T4 (sm_75, no native bf16) died at warmup in
LayerNorm with "expected scalar type Float but found BFloat16".
float16 is the T4's native half precision and ran fine. So:

* CPU            -> float32 (quran-muaalem forces this anyway;
                    resident weights ~2.4 GiB).
* CUDA sm_80+    -> bfloat16 (Ampere and newer: native bf16, the
                    dtype the model was trained in).
* CUDA sm_70-79  -> float16 (Volta/Turing, incl. T4 sm_75).
* CUDA < sm_70   -> float32 (Pascal and older have no usable
                    half-precision throughput for this model).

An explicitly requested dtype is honoured only when it is safe on
the resolved device; an unsafe request (bfloat16 on a T4, any half
precision on CPU) is clamped to the safe dtype and the clamp is
reported in ``warnings`` — never silently, never a crash loop.
float32 is always honoured.

Device requests: ``auto`` (CUDA when available, else CPU), ``cpu``,
``cuda`` (first visible card), or ``cuda:N`` (pin one replica to one
card; combine with ``CUDA_VISIBLE_DEVICES`` per process for the
multi-replica layout). An explicit ``cuda`` request on a machine
without a usable GPU raises instead of silently falling back to
CPU: an operator who asked for a GPU must not get 40x-slower CPU
inference unnoticed in production.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

_DEVICE_RE = re.compile(r"^(auto|cpu|cuda(?::(\d+))?)$")

_DTYPE_ALIASES = {
    "auto": "auto",
    "float32": "float32",
    "fp32": "float32",
    "float16": "float16",
    "fp16": "float16",
    "half": "float16",
    "bfloat16": "bfloat16",
    "bf16": "bfloat16",
}


def normalize_device_request(raw: str) -> str:
    """Canonical ``auto`` | ``cpu`` | ``cuda`` | ``cuda:N`` or raise."""
    value = (raw or "").strip().lower()
    match = _DEVICE_RE.match(value)
    if match is None:
        raise ValueError(
            f"invalid model device: {raw!r} "
            "(expected 'auto', 'cpu', 'cuda' or 'cuda:N')"
        )
    if match.group(2) is not None:
        return f"cuda:{int(match.group(2))}"
    return value


def normalize_dtype_request(raw: str) -> str:
    """Canonical ``auto`` | ``float32`` | ``float16`` | ``bfloat16``."""
    value = _DTYPE_ALIASES.get((raw or "").strip().lower())
    if value is None:
        raise ValueError(
            f"invalid model dtype: {raw!r} "
            "(expected 'auto', 'float32', 'float16' or 'bfloat16')"
        )
    return value


@dataclass(frozen=True)
class CudaProbe:
    """What the runtime reports about CUDA, without importing torch
    in this module. ``capabilities`` is per visible device index,
    e.g. ``((7, 5),)`` for one T4, ``((8, 6), (8, 6))`` for two
    Ampere cards. Empty when CUDA is unavailable."""

    available: bool
    capabilities: tuple[tuple[int, int], ...] = ()

    @property
    def device_count(self) -> int:
        return len(self.capabilities)


def probe_torch_cuda() -> CudaProbe:
    """Probe CUDA through torch (imported lazily; model extra only).

    A torch build without CUDA, or a driver/runtime mismatch that
    makes ``torch.cuda.is_available()`` false, reports unavailable —
    ``auto`` then resolves to CPU and an explicit ``cuda`` request
    fails loudly in :func:`resolve_compute`.
    """
    import torch

    if not torch.cuda.is_available():
        return CudaProbe(available=False)
    capabilities = tuple(
        tuple(torch.cuda.get_device_capability(index))
        for index in range(torch.cuda.device_count())
    )
    return CudaProbe(available=True, capabilities=capabilities)


@dataclass(frozen=True)
class ResolvedCompute:
    """The device/dtype the model will actually load with."""

    device: str  # "cpu" | "cuda" | "cuda:N"
    dtype: str  # "float32" | "float16" | "bfloat16"
    requested_device: str
    requested_dtype: str
    cuda_capability: tuple[int, int] | None = None
    warnings: tuple[str, ...] = field(default_factory=tuple)

    @property
    def is_cuda(self) -> bool:
        return self.device.startswith("cuda")

    @property
    def cuda_index(self) -> int | None:
        if not self.is_cuda:
            return None
        _, _, index = self.device.partition(":")
        return int(index) if index else 0

    def as_public_dict(self) -> dict:
        """Safe for /ready and logs: no paths, no GPU model name,
        no secrets — only what an operator needs to verify the
        replica landed on the intended card class and dtype."""
        return {
            "requested_device": self.requested_device,
            "device": self.device,
            "requested_dtype": self.requested_dtype,
            "dtype": self.dtype,
            "cuda_capability": (
                f"{self.cuda_capability[0]}.{self.cuda_capability[1]}"
                if self.cuda_capability is not None
                else None
            ),
            "warnings": list(self.warnings),
        }


def _safe_dtype(
    device: str,
    capability: tuple[int, int] | None,
    requested_dtype: str,
) -> tuple[str, tuple[str, ...]]:
    """Pick the dtype for a resolved device (see module docstring)."""
    if device == "cpu":
        if requested_dtype in ("auto", "float32"):
            return "float32", ()
        return "float32", (
            f"dtype {requested_dtype} is not usable on CPU for this "
            "model; clamped to float32",
        )
    assert capability is not None  # CUDA resolution guarantees it
    major = capability[0]
    if major >= 8:
        auto_dtype = "bfloat16"
    elif major == 7:
        auto_dtype = "float16"
    else:
        auto_dtype = "float32"
    if requested_dtype == "auto":
        warnings = ()
        if major < 7:
            warnings = (
                f"CUDA capability {major}.{capability[1]} predates "
                "usable half precision; using float32",
            )
        return auto_dtype, warnings
    if requested_dtype == "float32":
        return "float32", ()
    if requested_dtype == "bfloat16" and major < 8:
        # The measured T4 failure: no native bf16, LayerNorm dtype
        # mismatch at warmup. Clamp to the card's native half.
        return auto_dtype, (
            f"bfloat16 requires Ampere (sm_80+); this card is "
            f"sm_{major}{capability[1]}, clamped to {auto_dtype}",
        )
    if requested_dtype == "float16" and major < 7:
        return "float32", (
            f"float16 has no usable throughput on "
            f"sm_{major}{capability[1]}; clamped to float32",
        )
    if requested_dtype == "float16" and major >= 8:
        # Honoured (it runs), but never silently: float16's narrow
        # exponent range can overflow activations to inf where the
        # bfloat16 this card supports natively (and the model was
        # trained in) would not. The warning surfaces on /ready.
        return "float16", (
            "float16 requested on an Ampere+ card (sm_80+): "
            "bfloat16 is the native/training dtype and has far "
            "wider dynamic range; float16 can overflow to inf",
        )
    return requested_dtype, ()


def resolve_compute(
    requested_device: str,
    requested_dtype: str,
    probe: CudaProbe,
) -> ResolvedCompute:
    """Resolve an operator request against the probed hardware.

    Raises ``ValueError`` for a malformed request and
    ``RuntimeError`` when an explicit CUDA request cannot be met
    (no GPU, or ``cuda:N`` beyond the visible cards) — fail closed,
    never a silent CPU fallback for an explicit GPU request.
    """
    device_request = normalize_device_request(requested_device)
    dtype_request = normalize_dtype_request(requested_dtype)

    if device_request == "cpu":
        device, capability = "cpu", None
    elif device_request == "auto":
        if probe.available and probe.device_count > 0:
            device, capability = "cuda", probe.capabilities[0]
        else:
            device, capability = "cpu", None
    else:  # explicit cuda / cuda:N
        index = 0
        if ":" in device_request:
            index = int(device_request.split(":", 1)[1])
        if not probe.available or probe.device_count == 0:
            raise RuntimeError(
                f"ISGHAA_MODEL_DEVICE={device_request} requested but "
                "no CUDA GPU is available to this process (check the "
                "CUDA torch build, driver, and CUDA_VISIBLE_DEVICES); "
                "refusing to fall back to CPU silently"
            )
        if index >= probe.device_count:
            raise RuntimeError(
                f"ISGHAA_MODEL_DEVICE={device_request} requested but "
                f"only {probe.device_count} CUDA device(s) are "
                "visible to this process"
            )
        device = device_request
        capability = probe.capabilities[index]

    dtype, warnings = _safe_dtype(device, capability, dtype_request)
    return ResolvedCompute(
        device=device,
        dtype=dtype,
        requested_device=device_request,
        requested_dtype=dtype_request,
        cuda_capability=capability,
        warnings=warnings,
    )
