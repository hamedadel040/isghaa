# SPDX-License-Identifier: AGPL-3.0-or-later
"""Real Quran Muaalem model behind :class:`ModelPort` (Hafs only).

Model: ``obadx/muaalem-model-v3_2`` (~606M params, Wav2Vec2-BERT
multi-level CTC: phonemes + 10 sifat heads), licensed under the Quran
Muaalem License (QML) v1.0 — Apache-2.0 plus additional conditions
(mandatory AI advisory notice, no ads/tracking, free-access path).
This backend code itself stays AGPL-3.0-or-later; the model weights
are NOT redistributed here and must be downloaded separately (see
README / benchmark report) into a directory outside git.

Heavy dependencies (torch, transformers, quran-muaalem,
quran-transcript) are imported lazily inside the runner, so the API
and the test suite run without them when ``ISGHAA_MODEL_BACKEND=fake``
(the default). Install them from ``requirements-model.txt``.

Pipeline per request:
  1. Decode audio server-side with ffmpeg to 16 kHz mono float32
     (authoritative for every allowed container format).
  2. Build the Hafs reference phonetic script for the requested
     surah/ayah range with quran-transcript (Uthmani text comes from
     that library's licensed data, never from memory here). When the
     range starts at ayah 1, the library's separate
     ``bismillah_uthmani`` field is joined back onto ayah 1 exactly
     as Tanzil (the app's mushaf) merges it, so reference words and
     ``word_index`` match the ayah text the app displays; Al-Fatiha
     (bismillah IS ayah 1) and At-Tawba (none) carry no separate
     field and are untouched, as is the in-ayah bismillah of 27:30.
  3. Run the model ONCE-loaded-per-process (resident) in a worker
     thread so the event loop stays responsive.
  4. Map quran-transcript ``ReciterError`` objects to the existing
     ``RecitationError`` contract. Word positions come from
     ``app/word_alignment.py``: the library's documented
     ``uthmani_pos``/``ph_pos`` spans are aligned against word
     boundaries built from the same per-ayah Uthmani texts and
     ``mappings`` the runner fed to ``explain_error``. Nothing is
     fabricated: an error that cannot be assigned to exactly one
     word keeps ``word_index=None`` with
     ``alignment_uncertain=True`` and the limitation is stated in
     ``warnings``.

The QML-required AI advisory notice is attached to every result.
"""
from __future__ import annotations

import asyncio
import logging
import os
import select
import subprocess
import time
import threading
from dataclasses import asdict, dataclass, field, is_dataclass, replace
from pathlib import Path
from typing import Any, Callable

from .log_safety import install_log_safety
from .compute_device import (
    CudaProbe,
    ResolvedCompute,
    normalize_device_request,
    normalize_dtype_request,
    probe_torch_cuda,
    resolve_compute,
)
from .model_port import (
    AnalysisRequest,
    AnalysisResult,
    RecitationError,
    WordPosition,
)
from .word_alignment import WordBoundaries, align_errors, build_word_boundaries

MODEL_NAME = "obadx/muaalem-model-v3_2"
SAMPLE_RATE = 16000

install_log_safety()
log = logging.getLogger("isghaa.muaalem")

AI_ADVISORY_AR = (
    "هذا المعلّم القرآني نموذج ذكاء اصطناعي قد يخطئ؛ فهو للإعانة فقط "
    "ولا يُعتمد عليه، وليس بديلاً عن معلّمٍ مُتقِنٍ مُجاز؛ لأنّ القرآن "
    "لا يُؤخذ إلا بالمشافهة."
)
AI_ADVISORY_EN = (
    "This Quranic Teacher is an artificial-intelligence model that may "
    "make mistakes. It is intended for assistance only and must not be "
    "relied upon. It is not a replacement for a proficient, authorized "
    "teacher, because the Quran is only received through oral "
    "transmission (mushafahah)."
)


@dataclass
class RawMuaalemOutput:
    """Runner output, decoupled from torch/quran-transcript types."""

    predicted_phonemes: str = ""
    reference_phonemes: str = ""
    # ReciterError objects converted to plain dicts (see explain_error).
    # Each may carry the library's documented uthmani_pos/ph_pos
    # half-open spans into the joined Uthmani text / reference
    # phonemes below.
    errors: list[dict[str, Any]] = field(default_factory=list)
    sifat_count: int = 0
    # Per-ayah Uthmani texts (range order) exactly as joined for
    # explain_error, plus quran_phonetizer's per-character mappings
    # as plain {"pos": [start, end], "deleted": bool} dicts. These
    # are the reference word boundaries for app/word_alignment.py;
    # empty means alignment cannot assign words (honest fallback).
    ayah_texts: list[tuple[int, str]] = field(default_factory=list)
    reference_mappings: list[dict[str, Any]] = field(default_factory=list)


# A runner takes (audio_path, request) and returns RawMuaalemOutput.
# Tests inject a stub; production uses RealMuaalemRunner below.
Runner = Callable[[Path, AnalysisRequest], RawMuaalemOutput]


# Library rule Arabic names (quran-transcript tajweed_rulses) that map
# unambiguously onto the app's tajweed lesson codes
# (TajweedErrorType in app/lib/tajweed.dart). Ambiguous library rules
# (e.g. "إدغام كامل", hamzat-wasl variants) are deliberately absent:
# no code is better than a lesson link that may teach the wrong rule.
_TAJWEED_CODE_BY_RULE_AR = {
    "المد الطبيعي": "madd_tabii",
    "المد اللازم": "madd_lazim",
    "مد العوض": "madd_iwad",
    "المد المنفصل": "madd_munfasil",
    "المد المتصل": "madd_muttasil",
    "المد العارض للسكون": "madd_arid",
    "مد اللين": "madd_leen",
    "الإظهار الحلقي": "nun_izhar",
    "إدغام بغنة": "nun_idgham_ghunnah",
    "إقلاب": "nun_iqlab",
    "إخفاء حقيقي": "nun_ikhfa",
    "الإظهار الشفوي": "meem_izhar_shafawi",
    "إدغام الميم الساكنة": "meem_idgham_shafawi",
    "إخفاء شفوي": "meem_ikhfa_shafawi",
    "نون مشددة": "ghunnah",
    "ميم مشددة": "ghunnah",
    "قلقلة": "sifat",
}


def _rule_names(error: dict[str, Any]) -> tuple[str, str, tuple[str, ...]]:
    """Arabic/English tajweed rule names attached to an error, if any,
    plus the app lesson codes those names map onto unambiguously."""
    ar_names: list[str] = []
    en_names: list[str] = []
    codes: list[str] = []
    for key in (
        "ref_tajweed_rules",
        "missing_tajweed_rules",
        "replaced_tajweed_rules",
        "inserted_tajweed_rules",
    ):
        for rule in error.get(key) or []:
            name = rule.get("name") or {}
            if isinstance(name, dict):
                if name.get("ar"):
                    ar_name = str(name["ar"])
                    ar_names.append(ar_name)
                    code = _TAJWEED_CODE_BY_RULE_AR.get(ar_name.strip())
                    if code is not None and code not in codes:
                        codes.append(code)
                if name.get("en"):
                    en_names.append(str(name["en"]))
    return (
        "، ".join(dict.fromkeys(ar_names)),
        ", ".join(dict.fromkeys(en_names)),
        tuple(codes),
    )


def _reported_position(
    item: dict[str, Any], request: AnalysisRequest
) -> WordPosition | None:
    """Position the library itself reported (nested ``position`` dict
    or flat keys), validated; ``None`` when it reported no usable
    ayah. A reported ayah without a word stays ayah-only. Invalid /
    out-of-range values are dropped, never repaired by guessing —
    word alignment (uthmani_pos/ph_pos) is the fallback, not a
    repaired guess."""
    nested = item.get("position")
    source: dict[str, Any] = nested if isinstance(nested, dict) else item

    def valid_int(value: Any) -> int | None:
        return value if isinstance(value, int) and not isinstance(value, bool) else None

    surah = valid_int(source.get("surah"))
    ayah = valid_int(source.get("ayah"))
    word_index = valid_int(source.get("word_index"))
    in_range = valid_int(source.get("word_index_in_range"))
    if surah is not None and surah != request.surah:
        return None
    if ayah is None or not (request.ayah_start <= ayah <= request.ayah_end):
        return None
    if word_index is not None and word_index < 0:
        word_index = None
    if in_range is not None and in_range < 0:
        in_range = None
    return WordPosition(
        surah=request.surah,
        ayah=ayah,
        word_index=word_index,
        word_index_in_range=in_range,
    )


def _boundaries(raw: RawMuaalemOutput) -> WordBoundaries:
    """Reference word boundaries from the runner's own texts; empty
    (alignment assigns nothing) when they are absent or malformed."""
    if not raw.ayah_texts:
        return WordBoundaries()
    try:
        return build_word_boundaries(
            raw.ayah_texts,
            mappings=raw.reference_mappings or None,
            reference_phonemes=raw.reference_phonemes,
        )
    except (ValueError, TypeError):
        return WordBoundaries()


def map_raw_output(raw: RawMuaalemOutput, request: AnalysisRequest) -> AnalysisResult:
    """Map raw model/library output to the existing error contract.

    Word position per error, in order: a position the library itself
    reported (validated) wins; otherwise ``app/word_alignment.py``
    aligns the documented uthmani_pos/ph_pos spans (or, failing
    those, a unique sequential expected_ph match) against the
    runner's reference word boundaries. An error that cannot be
    assigned to exactly one word keeps ``word_index=None`` and
    ``alignment_uncertain=True`` — never an invented word.
    """
    alignments = align_errors(
        raw.errors, _boundaries(raw), raw.reference_phonemes
    )
    errors: list[RecitationError] = []
    ayah_unknown: list[bool] = []
    for item, alignment in zip(raw.errors, alignments):
        error_type = str(item.get("error_type") or "normal")
        speech_type = str(item.get("speech_error_type") or "")
        expected = str(item.get("expected_ph") or "")
        predicted = str(item.get("preditected_ph") or item.get("predicted_ph") or "")
        rules_ar, rules_en, rule_codes = _rule_names(item)

        # Severity heuristic (documented, not a model confidence):
        # a deleted/replaced letter or tashkeel change is more serious
        # than a tajweed-length/quality deviation.
        if error_type in ("normal", "tashkeel") and speech_type in ("delete", "replace"):
            severity = "high"
        elif error_type == "tajweed":
            severity = "low"
        else:
            severity = "medium"

        detail_ar = rules_ar or error_type
        detail_en = rules_en or error_type
        message_ar = f"ملاحظة ({detail_ar}): المتوقع «{expected}» والمسموع «{predicted}»."
        message_en = (
            f"Note ({detail_en}): expected '{expected}', heard '{predicted}'."
        )
        reported = _reported_position(item, request)
        if reported is not None and reported.word_index is not None:
            position = reported
            confidence, uncertain, method = None, False, "reported_position"
            ayah_unknown.append(False)
        elif not alignment.uncertain:
            # Alignment assigned exactly one word (ayah included).
            position = WordPosition(
                surah=request.surah,
                ayah=alignment.ayah,  # type: ignore[arg-type]
                word_index=alignment.word_index,
                word_index_in_range=alignment.word_index_in_range,
            )
            confidence = alignment.confidence
            uncertain, method = False, alignment.method
            ayah_unknown.append(False)
        else:
            # No single word: keep the best honest ayah (reported, or
            # the alignment's candidate ayah, or — legacy field only
            # — the range start) and no word at all.
            ayah = (
                reported.ayah
                if reported is not None
                else alignment.ayah
                if alignment.ayah is not None
                else request.ayah_start
            )
            position = WordPosition(surah=request.surah, ayah=ayah)
            confidence = alignment.confidence
            uncertain = True
            method = (
                "reported_ayah_only"
                if reported is not None
                and alignment.method == "none_no_reference_boundaries"
                else alignment.method
            )
            ayah_unknown.append(
                reported is None and alignment.ayah is None
            )
        errors.append(
            RecitationError(
                ayah=position.ayah,
                type=error_type,
                severity=severity,
                message_ar=message_ar,
                message_en=message_en,
                word_index=position.word_index,
                is_fake=False,
                position=position,
                alignment_confidence=confidence,
                alignment_uncertain=uncertain,
                alignment_method=method,
                # Lesson codes only for a tajweed deviation: a plain
                # letter/tashkeel error at a rule-bearing phoneme is
                # not evidence the rule itself was violated.
                tajweed_codes=rule_codes if error_type == "tajweed" else (),
            )
        )

    warnings = [
        f"AI_ADVISORY_AR: {AI_ADVISORY_AR}",
        f"AI_ADVISORY_EN: {AI_ADVISORY_EN}",
    ]
    if request.ayah_end > request.ayah_start and any(ayah_unknown):
        warnings.append(
            "AYAH_ATTRIBUTION: errors whose ayah could not be "
            "determined are attributed to the first ayah of the "
            "requested range in the legacy ayah field; do not "
            "highlight a word for them (alignment_uncertain=true)."
        )
    uncertain_count = sum(1 for e in errors if e.alignment_uncertain)
    if uncertain_count:
        warnings.append(
            f"WORD_POSITION_UNCERTAIN: {uncertain_count} error(s) "
            "could not be assigned to exactly one word; word_index "
            "is null for them and no word should be highlighted. "
            "alignment_confidence is a heuristic tier label, not "
            "measured accuracy."
        )
    # Raw predicted/reference phoneme strings are NOT put in
    # warnings: warnings are stored with the job record and shown
    # in the app report, and the predicted string is effectively a
    # transcript of the user's recitation. Only the counts below
    # (contract v3 coverage) leave this function.
    # Coverage facts for contract v3: reference words from the same
    # per-ayah texts fed to explain_error, and phoneme counts from
    # the runner's own strings. Absent reference material stays
    # honestly unknown (None) instead of a fabricated denominator.
    reference_words = (
        sum(len(text.split()) for _, text in raw.ayah_texts)
        if raw.ayah_texts
        else None
    )
    return AnalysisResult(
        model_name=MODEL_NAME,
        is_fake=False,
        errors=errors,
        warnings=warnings,
        reference_word_count=reference_words or None,
        reference_phoneme_count=len(raw.reference_phonemes) or None,
        predicted_phoneme_count=(
            len(raw.predicted_phonemes)
            if raw.reference_phonemes
            else None
        ),
    )


# Container/demuxer allowlist matching app/audio.py suffixes
# (.wav/.mp3/.m4a/.ogg/.webm/.aac/.flac). Without it ffmpeg probes
# the format from content, so a polyglot file that passes the magic
# check could still reach a playlist/concat/dash demuxer that
# follows external references.
_FFMPEG_FORMAT_WHITELIST = "wav,mp3,mov,ogg,matroska,aac,flac"
# Container/recorder slop allowed beyond the duration the quota was
# charged for (encoder priming, start/stop latency): 10% of the
# declared duration, at least 20ms (priming) and at most 1s. A flat
# 1s grace let a 0.001s declaration buy ~1s of analysis — a 1000x
# quota discount for anyone splitting recitation into 1s segments
# and declaring ~0; proportional grace keeps charge and work equal
# at every segment size while still absorbing honest slop.
_DECLARED_DURATION_GRACE_FRACTION = 0.10
_DECLARED_DURATION_GRACE_MIN_SECONDS = 0.02
_DECLARED_DURATION_GRACE_MAX_SECONDS = 1.0


def decode_limit_seconds(
    max_seconds: float, declared_seconds: float | None
) -> float:
    """PCM decode cap: the paid duration plus proportional grace,
    never above the global maximum. No declaration = global cap."""
    if declared_seconds is None or declared_seconds <= 0:
        return max_seconds
    grace = min(
        _DECLARED_DURATION_GRACE_MAX_SECONDS,
        max(
            _DECLARED_DURATION_GRACE_MIN_SECONDS,
            declared_seconds * _DECLARED_DURATION_GRACE_FRACTION,
        ),
    )
    return min(max_seconds, declared_seconds + grace)


def decode_audio_ffmpeg(
    audio_path: Path,
    max_seconds: float = 180.0,
    declared_seconds: float | None = None,
) -> Any:
    """Decode any allowed container to 16 kHz mono float32 numpy array.

    Hardened against hostile uploads: only the local file protocol
    and the allowed audio demuxers may run (a crafted
    playlist/container must not make ffmpeg fetch URLs or read
    other files — SSRF/LFI), decoding is time-capped so a small
    compressed file cannot expand into unbounded PCM in RAM, one
    decoder thread bounds CPU per job, and the subprocess runs
    with a scrubbed environment (the parent's env carries the
    device-token secret and store DSNs) under a timeout.

    The decode cap is the duration quota was charged for
    (``declared_seconds`` + a small grace), not just the global
    maximum: non-WAV duration is client-declared, so without this
    a 180s recording declared as 1s was analysed in full for 1s of
    quota. Truncating at the paid duration (rather than failing
    the job) keeps the charge and the work equal and gives the
    honest client the analysis it paid for.
    """
    import numpy as np  # lazy: only needed with the real model

    limit = decode_limit_seconds(max_seconds, declared_seconds)
    # Bounded streaming read: capture_output would buffer however
    # much a crafted file makes ffmpeg emit (stdout PCM and stderr
    # alike) before any cap ran. stderr goes to DEVNULL (its text
    # can carry paths/container metadata and is never needed: the
    # error is fixed), stdout is capped at the PCM size the
    # duration limit implies, and the whole decode has a deadline.
    timeout = min(120.0, 30.0 + limit)
    max_pcm_bytes = int((limit + 0.5) * SAMPLE_RATE) * 4 + 64 * 1024
    proc = subprocess.Popen(
        [
            "ffmpeg", "-nostdin", "-v", "error",
            "-max_alloc", str(64 * 1024 * 1024),
            "-protocol_whitelist", "file",
            "-format_whitelist", _FFMPEG_FORMAT_WHITELIST,
            "-threads", "1",
            "-i", str(audio_path),
            "-map", "0:a:0",
            "-t", str(limit),
            "-ac", "1", "-ar", str(SAMPLE_RATE), "-f", "f32le", "-",
        ],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env={
            "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
            "LC_ALL": "C",
        },
    )
    assert proc.stdout is not None
    chunks: list[bytes] = []
    seen = 0
    deadline = time.monotonic() + timeout
    try:
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                proc.kill()
                raise RuntimeError("ffmpeg decode timed out")
            ready, _, _ = select.select(
                [proc.stdout], [], [], remaining)
            if not ready:
                proc.kill()
                raise RuntimeError("ffmpeg decode timed out")
            chunk = os.read(proc.stdout.fileno(), 64 * 1024)
            if not chunk:
                break
            seen += len(chunk)
            if seen > max_pcm_bytes:
                proc.kill()
                raise RuntimeError(
                    "decoded audio exceeds the duration limit")
            chunks.append(chunk)
        remaining = deadline - time.monotonic()
        try:
            returncode = proc.wait(timeout=max(remaining, 0.0))
        except subprocess.TimeoutExpired:
            proc.kill()
            raise RuntimeError("ffmpeg decode timed out") from None
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()
        proc.stdout.close()
    stdout = b"".join(chunks)
    if returncode != 0 or not stdout:
        raise RuntimeError("ffmpeg could not decode the uploaded audio")
    wave = np.frombuffer(stdout, dtype=np.float32).copy()
    if len(wave) > (limit + 0.5) * SAMPLE_RATE:
        raise RuntimeError("decoded audio exceeds the duration limit")
    return wave


def reference_ayah_text(
    ayah: int, uthmani: str, bismillah_uthmani: str | None = None
) -> str:
    """One ayah's reference text as the app displays it (Tanzil).

    quran-transcript keeps the surah-opening bismillah in a separate
    ``bismillah_uthmani`` field beside ayah 1 and leaves ``uthmani``
    starting after it, while Tanzil merges it into ayah 1's text.
    Joining the field back (only for ayah 1, only when present)
    makes the reference, its phonemes, and every ``word_index``
    agree with the displayed ayah: without it a range starting at
    ayah 1 of any surah except Al-Fatiha/At-Tawba was 4 words short
    and its word indices shifted by 4. The field's own spelling is
    used verbatim, including the shadda form in surahs 95 and 97.
    Al-Fatiha (the bismillah is ayah 1 itself, no separate field)
    and At-Tawba (no bismillah) pass through unchanged, and an
    in-ayah bismillah such as 27:30 is never touched because only
    ayah 1 joins. If a future library version already merges the
    field into ``uthmani``, it is not prepended twice.
    """
    if ayah != 1 or not bismillah_uthmani:
        return uthmani
    bismillah = bismillah_uthmani.strip()
    if not bismillah:
        return uthmani
    if uthmani == bismillah or uthmani.startswith(bismillah + " "):
        return uthmani
    return f"{bismillah} {uthmani}" if uthmani else bismillah


def _plain_mappings(mappings: Any) -> list[dict[str, Any]]:
    """quran_phonetizer mappings as plain dicts for word alignment.

    Documented shape: one ``MappingPos`` per Uthmani character with
    ``pos`` (half-open phoneme slice) and ``deleted``. Any drift in
    that shape yields ``[]`` — alignment then relies on uthmani_pos
    alone instead of crashing the analysis.
    """
    try:
        plain: list[dict[str, Any]] = []
        for entry in mappings or []:
            if isinstance(entry, dict):
                pos, deleted = entry.get("pos"), entry.get("deleted", False)
            else:
                pos = getattr(entry, "pos", None)
                deleted = getattr(entry, "deleted", False)
            start, end = pos  # type: ignore[misc]
            plain.append(
                {"pos": [int(start), int(end)], "deleted": bool(deleted)}
            )
        return plain
    except (TypeError, ValueError):
        return []


class RealMuaalemRunner:
    """Loads the model once (resident) and runs inference per request.

    Device/dtype are resolved by app/compute_device.py at first
    load: ``device="auto"`` uses CUDA when a GPU is visible, else
    CPU; ``dtype="auto"`` picks float32 on CPU, float16 on
    T4-class cards (sm_70-79), bfloat16 on Ampere+ (sm_80+) — the
    Kaggle lesson (bfloat16 on a T4 died in LayerNorm at warmup).
    An explicit ``cuda`` request with no usable GPU raises instead
    of silently falling back to CPU.

    Thread-safe lazy load; inference itself may run concurrently up
    to the queue's ``max_concurrency`` — size that from measurement
    on the target card (one replica per card, pinned with
    ``cuda:N`` / ``CUDA_VISIBLE_DEVICES``), not by guesswork.

    ``warmup()`` loads the weights and runs one dummy inference on
    silence against a library-built Hafs reference, so CUDA kernel
    setup and any dtype mismatch surface at startup (readiness),
    not on the first user's recitation. If that warmup fails in a
    half-precision dtype on CUDA, the model is reloaded once in
    float32 and warmup retried (the Kaggle tunnel fallback); the
    fallback is reported in ``compute_info``. With warmup disabled
    there is no fallback — the first job pays load and any failure.
    Warmup attempts are serialized against each other, but not
    against inference: a job that started on the half-precision
    model while warmup falls back may fail (quota refunded by the
    API layer) and briefly holds the old weights alongside the
    float32 copy — one more reason to gate traffic on /ready.

    ``probe`` / ``model_factory`` / ``reference_factory`` / ``sync``
    are injectable so tests exercise every branch with fakes and no
    GPU, torch, or weights.
    """

    def __init__(
        self,
        model_path: str | Path,
        dtype: str = "auto",
        torch_threads: int | None = None,
        max_audio_seconds: float = 180.0,
        device: str = "auto",
        *,
        probe: Callable[[], CudaProbe] | None = None,
        model_factory: Callable[[ResolvedCompute], Any] | None = None,
        reference_factory: Callable[..., Any] | None = None,
        sync: Callable[[ResolvedCompute], None] | None = None,
    ) -> None:
        self._model_path = str(model_path)
        self._requested_device = normalize_device_request(device)
        self._requested_dtype = normalize_dtype_request(dtype)
        self._torch_threads = torch_threads
        self._max_audio_seconds = max_audio_seconds
        self._probe = probe or probe_torch_cuda
        self._model_factory = model_factory
        self._reference_factory = reference_factory
        self._sync = sync
        self._model: Any = None
        self._resolved: ResolvedCompute | None = None
        self._dtype_fallback_from: str | None = None
        self._lock = threading.Lock()
        # Serializes whole warmup attempts (incl. the float32
        # fallback reload): two concurrent warmups must not both
        # fall back and load a second float32 copy over the first
        # (VRAM churn/OOM), nor have one raise the half-precision
        # error after the other already recovered in float32.
        self._warmup_lock = threading.Lock()

    # -- device / load -------------------------------------------------
    @property
    def compute_info(self) -> dict:
        """Public-safe resolved device/dtype for /ready (no model
        path, no GPU name). ``device``/``dtype`` are None until the
        first load resolves them against the actual hardware."""
        if self._resolved is None:
            info: dict[str, Any] = {
                "requested_device": self._requested_device,
                "device": None,
                "requested_dtype": self._requested_dtype,
                "dtype": None,
                "cuda_capability": None,
                "warnings": [],
            }
        else:
            info = self._resolved.as_public_dict()
        info["dtype_fallback_from"] = self._dtype_fallback_from
        return info

    def _resolve(self) -> ResolvedCompute:
        if self._resolved is None:
            # An explicit CPU request never probes CUDA (and never
            # imports torch just to decide).
            probe = (
                CudaProbe(available=False)
                if self._requested_device == "cpu"
                else self._probe()
            )
            self._resolved = resolve_compute(
                self._requested_device, self._requested_dtype, probe
            )
            for warning in self._resolved.warnings:
                log.warning("model compute: %s", warning)
            log.info(
                "model compute resolved: device=%s dtype=%s "
                "(requested device=%s dtype=%s)",
                self._resolved.device,
                self._resolved.dtype,
                self._requested_device,
                self._requested_dtype,
            )
        return self._resolved

    def _default_factory(self, resolved: ResolvedCompute) -> Any:
        import torch
        from quran_muaalem import Muaalem

        if self._torch_threads:
            torch.set_num_threads(self._torch_threads)
        return Muaalem(
            model_name_or_path=self._model_path,
            device=resolved.device,
            dtype=getattr(torch, resolved.dtype),
        )

    def _load(self) -> Any:
        if self._model is not None:
            return self._model
        with self._lock:
            if self._model is None:
                resolved = self._resolve()
                factory = self._model_factory or self._default_factory
                self._model = factory(resolved)
        return self._model

    def _synchronize(self) -> None:
        """Wait for queued CUDA work so warmup really proves the
        kernels ran (CUDA launches are asynchronous; without this a
        dtype mismatch could surface after readiness turns green)."""
        resolved = self._resolved
        if resolved is None or not resolved.is_cuda:
            return
        if self._sync is not None:
            self._sync(resolved)
        elif self._model_factory is None:
            import torch

            torch.cuda.synchronize(resolved.cuda_index)

    # -- reference -------------------------------------------------------
    def _reference(self, surah: int, ayah_start: int, ayah_end: int):
        """(ayah_texts, joined_uthmani, phonetic_reference) for a
        Hafs range. Uthmani text comes from quran-transcript's
        licensed data, never from memory here; madd lengths are the
        library example defaults and should become user settings
        later. Per-ayah texts are kept (not just the joined string)
        so word alignment knows each ayah's word boundaries; the
        join is the exact string explain_error sees. Ayah 1 carries
        its bismillah merged back in (reference_ayah_text), matching
        the Tanzil text and word indices the app displays."""
        if self._reference_factory is not None:
            return self._reference_factory(surah, ayah_start, ayah_end)
        from quran_transcript import Aya, MoshafAttributes, quran_phonetizer

        ayah_texts = []
        for ayah in range(ayah_start, ayah_end + 1):
            data = Aya(sura_idx=surah, aya_idx=ayah).get()
            ayah_texts.append(
                (
                    ayah,
                    reference_ayah_text(
                        ayah,
                        data.uthmani,
                        getattr(data, "bismillah_uthmani", None),
                    ),
                )
            )
        uthmani = " ".join(text for _ayah, text in ayah_texts)
        moshaf = MoshafAttributes(
            rewaya="hafs",
            madd_monfasel_len=2,
            madd_mottasel_len=4,
            madd_mottasel_waqf=4,
            madd_aared_len=2,
        )
        reference = quran_phonetizer(
            uthmani, moshaf, remove_spaces=True, sura_idx=surah
        )
        return ayah_texts, uthmani, reference

    # -- warmup ------------------------------------------------------------
    def _warmup_once(self) -> None:
        model = self._load()
        _ayah_texts, _uthmani, reference = self._reference(1, 1, 1)
        # Two seconds of silence: synthetic timing audio only, not
        # recitation; the result is discarded. It exists to force
        # weight load, CUDA kernel setup, and dtype checking.
        silence = [0.0] * (2 * SAMPLE_RATE)
        model([silence], [reference], sampling_rate=SAMPLE_RATE)
        self._synchronize()

    def warmup(self) -> None:
        """Load + one dummy inference; raise if the model cannot
        run on the resolved device/dtype (after the one float32
        fallback on CUDA half precision). Serialized: a concurrent
        caller waits, then re-checks against the (possibly fallen
        back) resident model instead of racing the reload."""
        with self._warmup_lock:
            self._warmup_serialized()

    def _warmup_serialized(self) -> None:
        try:
            self._warmup_once()
        except Exception:
            resolved = self._resolved
            if (
                resolved is None
                or not resolved.is_cuda
                or resolved.dtype == "float32"
            ):
                raise
            log.exception(
                "model warmup failed on %s in %s; reloading in "
                "float32 and retrying once",
                resolved.device,
                resolved.dtype,
            )
            with self._lock:
                self._model = None
                self._dtype_fallback_from = resolved.dtype
                self._resolved = replace(
                    resolved,
                    dtype="float32",
                    warnings=resolved.warnings
                    + (
                        f"warmup failed in {resolved.dtype} on "
                        f"{resolved.device}; fell back to float32",
                    ),
                )
            self._warmup_once()

    # -- inference ---------------------------------------------------------
    def __call__(self, audio_path: Path, request: AnalysisRequest) -> RawMuaalemOutput:
        from quran_transcript import explain_error

        wave = decode_audio_ffmpeg(
            audio_path,
            self._max_audio_seconds,
            declared_seconds=request.duration_seconds,
        )
        ayah_texts, uthmani, reference = self._reference(
            request.surah, request.ayah_start, request.ayah_end
        )

        model = self._load()
        outs = model([wave], [reference], sampling_rate=SAMPLE_RATE)
        out = outs[0]

        # quran-transcript 0.11 explain_error(uthmani, ref_ph, pred_ph,
        # mappings); the sifat heads are not consumed by this API yet.
        errors = explain_error(
            uthmani,
            reference.phonemes,
            out.phonemes.text,
            reference.mappings,
        )
        error_dicts = [
            asdict(e) if is_dataclass(e) else dict(e) for e in (errors or [])
        ]
        return RawMuaalemOutput(
            predicted_phonemes=out.phonemes.text,
            reference_phonemes=reference.phonemes,
            errors=error_dicts,
            sifat_count=len(out.sifat or []),
            ayah_texts=ayah_texts,
            reference_mappings=_plain_mappings(reference.mappings),
        )


class MuaalemModelPort:
    """ModelPort implementation backed by the real Muaalem model."""

    name = MODEL_NAME
    is_fake = False

    def __init__(
        self,
        model_path: str | Path | None = None,
        dtype: str = "auto",
        torch_threads: int | None = None,
        runner: Runner | None = None,
        max_audio_seconds: float = 180.0,
        device: str = "auto",
    ) -> None:
        if runner is not None:
            self._runner: Runner = runner
        else:
            if not model_path:
                raise ValueError(
                    "ISGHAA_MODEL_PATH must point to the downloaded "
                    "obadx/muaalem-model-v3_2 directory when "
                    "ISGHAA_MODEL_BACKEND=muaalem"
                )
            self._runner = RealMuaalemRunner(
                model_path,
                dtype,
                torch_threads,
                max_audio_seconds,
                device=device,
            )

    @property
    def compute_info(self) -> dict | None:
        """Resolved device/dtype from the real runner; None for an
        injected stub runner (tests), which has no torch device."""
        return getattr(self._runner, "compute_info", None)

    async def warmup(self) -> None:
        """Startup warmup off the event loop. A stub runner without
        a warmup hook has nothing to load and is ready at once."""
        warmup = getattr(self._runner, "warmup", None)
        if warmup is not None:
            await asyncio.to_thread(warmup)

    async def analyze(
        self, audio_path: Path, request: AnalysisRequest
    ) -> AnalysisResult:
        # Inference is CPU/GPU-bound: keep it off the event loop.
        # Mapping too: word alignment scans the reference words
        # per error, so a large ayah range with many errors
        # blocked the loop (health, auth, every other request)
        # for the whole mapping when it ran inline here.
        def run_and_map() -> AnalysisResult:
            raw = self._runner(audio_path, request)
            return map_raw_output(raw, request)

        return await asyncio.to_thread(run_and_map)
