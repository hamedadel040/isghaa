# SPDX-License-Identifier: AGPL-3.0-or-later
"""Model abstraction (port) + deterministic fake implementation.

The real Quran Muaalem model (~606M params) implements
:class:`ModelPort` in ``app/muaalem_model.py`` — see the README section
"ربط موديل المعلم الحقيقي". Nothing in the API layer may depend on a
concrete model; it only talks to this port.
"""
from __future__ import annotations

import hashlib
import math
from dataclasses import dataclass, field, replace
from pathlib import Path
from typing import Protocol, runtime_checkable


@dataclass(frozen=True)
class AnalysisRequest:
    surah: int
    ayah_start: int
    ayah_end: int
    riwaya: str  # always "hafs" here; other riwayat are rejected earlier
    duration_seconds: float


@dataclass(frozen=True)
class WordPosition:
    """Optional extended word position (contract v2, additive).

    ``word_index`` is 0-based inside ``ayah``; ``word_index_in_range``
    is 0-based across every word of the requested ayah range. Either
    may be ``None`` when the model does not know it — a position must
    never be invented. Old clients ignore this object entirely and
    keep using the flat legacy fields on :class:`RecitationError`.
    """

    surah: int
    ayah: int
    word_index: int | None = None
    word_index_in_range: int | None = None


@dataclass(frozen=True)
class RecitationError:
    ayah: int
    type: str  # e.g. "makhraj", "tajweed", "missing_word" (model-defined)
    severity: str  # "low" | "medium" | "high"
    message_ar: str
    message_en: str
    word_index: int | None = None
    is_fake: bool = False
    # Additive/optional (contract v2): None for models that cannot
    # locate the word; legacy fields above are unchanged either way.
    position: WordPosition | None = None
    # Additive alignment metadata (see app/word_alignment.py):
    # how the word position was assigned. ``alignment_confidence``
    # is a heuristic tier label, NOT measured accuracy; it is None
    # when no alignment was attempted (e.g. a position reported
    # directly by the library) and 0.0 when no single word could be
    # assigned. ``alignment_uncertain=True`` means clients must not
    # highlight a word for this error. Old clients ignore all three.
    alignment_confidence: float | None = None
    alignment_uncertain: bool = False
    alignment_method: str | None = None
    # Additive tajweed-rule codes (app lesson keys, e.g. "nun_ikhfa")
    # for errors whose library rule names map unambiguously onto a
    # known rule. The legacy ``type`` stays the library category
    # ("tajweed"/"normal"/"tashkeel") for old clients and metrics;
    # without these codes the app could only show a generic note and
    # never link the matching tajweed lesson. Empty = unmapped.
    tajweed_codes: tuple[str, ...] = ()


@dataclass(frozen=True)
class AnalysisResult:
    model_name: str
    is_fake: bool
    errors: list[RecitationError] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)
    # Additive coverage facts (contract v3), all optional: how much
    # reference material the requested range contains and how much
    # speech the model actually heard, so clients can tell a complete
    # recitation from a partial one before letting a result influence
    # anything (e.g. the adaptive hifz plan). ``None`` = unknown;
    # clients must treat unknown coverage as uncertain, never as
    # complete. The fake model leaves all three ``None``.
    reference_word_count: int | None = None
    reference_phoneme_count: int | None = None
    predicted_phoneme_count: int | None = None


@runtime_checkable
class ModelPort(Protocol):
    """Contract every recitation-analysis model must satisfy.

    Implementations receive a path to a temporary audio file that the
    caller deletes as soon as ``analyze`` returns or raises. They must
    not copy or retain the audio.

    Optional members the API layer uses when present (duck-typed,
    not required by this protocol so existing adapters keep working):

    * ``async warmup()`` — load weights and run one dummy inference
      at startup; raising marks the replica not-ready (GET /ready)
      while /health stays green. Absent = nothing to warm.
    * ``compute_info`` property — a public-safe dict describing the
      resolved device/dtype (see app/compute_device.py), or None.
      Must never contain paths or secrets.
    """

    name: str
    is_fake: bool

    async def analyze(
        self, audio_path: Path, request: AnalysisRequest
    ) -> AnalysisResult:
        ...


class ModelResultError(ValueError):
    """The model returned a result that cannot be presented honestly.

    Raised at the worker boundary (see validate_analysis_result) so
    the job fails as ANALYSIS_FAILED with quota refunded, instead of
    being stored "succeeded" and then 500ing on every poll, or being
    shown to a user with invented/misattributed errors. The message
    names the field only — never model-supplied content.
    """


# Bounds mirror app/job_record.py (the durable-record reader): a
# result accepted here must survive a Redis/Postgres round trip and
# still be readable, never turn into "not found" on read-back.
_MAX_RESULT_ERRORS = 10_000
_MAX_RESULT_WARNINGS = 100
_MAX_RESULT_STRING = 10_000
_MAX_WORD_INDEX = 100_000
_MAX_WORD_INDEX_IN_RANGE = 1_000_000
_MAX_COUNT = 10_000_000
_SEVERITIES = {"low", "medium", "high"}
FAKE_RESULT_WARNING = (
    "FAKE_RESULT: produced by a fake/test model, not by Quran "
    "Muaalem. Do not present as real correction."
)


def _is_int(value: object) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _bounded_str(value: object, field_name: str, limit: int,
                 *, allow_empty: bool = False) -> str:
    if (
        not isinstance(value, str)
        or len(value) > limit
        or (not allow_empty and not value)
    ):
        raise ModelResultError(f"invalid model result: {field_name}")
    return value


_TAJWEED_CODE_CHARS = frozenset("abcdefghijklmnopqrstuvwxyz0123456789_")


def clean_tajweed_codes(value: object) -> tuple[str, ...]:
    """Sanitise additive tajweed codes: bounded, code-shaped, deduped.

    Malformed entries are dropped (unknown rule), never a failed job
    and never passed through as display text.
    """
    if not isinstance(value, (list, tuple)):
        return ()
    codes: list[str] = []
    for item in value:
        if (
            isinstance(item, str)
            and 0 < len(item) <= 64
            and item[0].islower()
            and all(ch in _TAJWEED_CODE_CHARS for ch in item)
            and item not in codes
        ):
            codes.append(item)
        if len(codes) >= 8:
            break
    return tuple(codes)


def _optional_count(value: object) -> int | None:
    # Coverage counts are additive: malformed means "unknown"
    # (None), never a failed job and never an invented number —
    # same rule the summary has always applied.
    if _is_int(value) and 0 <= value <= _MAX_COUNT:
        return value
    return None


def _clean_position(error: RecitationError,
                    request: AnalysisRequest) -> WordPosition | None:
    """Keep only a position consistent with the request and the
    legacy fields; anything else becomes None (no highlight) rather
    than pointing at the wrong word. Mirrors the payload rule in
    app/main.py, applied once at the boundary so the stored record
    and the served payload can never disagree."""
    position = error.position
    if not isinstance(position, WordPosition):
        return None
    if not (
        _is_int(position.surah) and position.surah == request.surah
        and _is_int(position.ayah) and position.ayah == error.ayah
        and request.ayah_start <= position.ayah <= request.ayah_end
        and (
            position.word_index is None
            or (_is_int(position.word_index)
                and 0 <= position.word_index <= _MAX_WORD_INDEX
                and position.word_index == error.word_index)
        )
        and (
            position.word_index_in_range is None
            or (_is_int(position.word_index_in_range)
                and 0 <= position.word_index_in_range
                <= _MAX_WORD_INDEX_IN_RANGE)
        )
        and not (error.alignment_uncertain is True
                 and position.word_index is not None)
    ):
        return None
    return position


def validate_analysis_result(
    result: object,
    request: AnalysisRequest,
    *,
    model_is_fake: object,
) -> AnalysisResult:
    """Validate + normalise one model result before it is stored.

    Structural violations (wrong types, an ayah outside the
    requested range, an unknown severity, unbounded lists/strings)
    raise ModelResultError: presenting a partial or misattributed
    correction as complete would be worse than failing the job.
    Additive metadata (coverage counts, alignment fields, position)
    is sanitised to its honest unknown instead, as before.

    Fake labelling is enforced here, not trusted: if the serving
    model is fake, the result and every error are labelled fake and
    carry the FAKE_RESULT warning even if the adapter forgot (or
    claimed otherwise). A result that labels itself fake stays
    labelled fake even from a real model — the safe direction.
    """
    if not isinstance(result, AnalysisResult):
        raise ModelResultError("invalid model result: result")
    model_name = _bounded_str(result.model_name, "model_name", 256)
    if not isinstance(result.errors, (list, tuple)) or (
        len(result.errors) > _MAX_RESULT_ERRORS
    ):
        raise ModelResultError("invalid model result: errors")
    if not isinstance(result.warnings, (list, tuple)) or (
        len(result.warnings) > _MAX_RESULT_WARNINGS
    ):
        raise ModelResultError("invalid model result: warnings")
    warnings = [
        _bounded_str(w, "warnings[]", _MAX_RESULT_STRING,
                     allow_empty=True)
        for w in result.warnings
    ]
    # bool(...) on purpose: a truthy non-bool is_fake ("false", 1)
    # must label fake, never slip through as real.
    is_fake = bool(model_is_fake) or bool(result.is_fake)

    errors: list[RecitationError] = []
    for error in result.errors:
        if not isinstance(error, RecitationError):
            raise ModelResultError("invalid model result: errors[]")
        if not _is_int(error.ayah) or not (
            request.ayah_start <= error.ayah <= request.ayah_end
        ):
            raise ModelResultError("invalid model result: error.ayah")
        if error.severity not in _SEVERITIES:
            raise ModelResultError(
                "invalid model result: error.severity")
        if error.word_index is not None and not (
            _is_int(error.word_index)
            and 0 <= error.word_index <= _MAX_WORD_INDEX
        ):
            raise ModelResultError(
                "invalid model result: error.word_index")
        confidence = error.alignment_confidence
        errors.append(replace(
            error,
            type=_bounded_str(error.type, "error.type", 256),
            message_ar=_bounded_str(
                error.message_ar, "error.message_ar",
                _MAX_RESULT_STRING, allow_empty=True),
            message_en=_bounded_str(
                error.message_en, "error.message_en",
                _MAX_RESULT_STRING, allow_empty=True),
            is_fake=is_fake or bool(error.is_fake),
            position=_clean_position(error, request),
            alignment_confidence=(
                float(confidence)
                if isinstance(confidence, (int, float))
                and not isinstance(confidence, bool)
                and math.isfinite(confidence)
                and 0.0 <= confidence <= 1.0
                else None
            ),
            alignment_uncertain=error.alignment_uncertain is True,
            alignment_method=(
                error.alignment_method
                if isinstance(error.alignment_method, str)
                and 0 < len(error.alignment_method) <= 64
                else None
            ),
            tajweed_codes=clean_tajweed_codes(error.tajweed_codes),
        ))

    if is_fake and not any("FAKE_RESULT" in w for w in warnings):
        if len(warnings) >= _MAX_RESULT_WARNINGS:
            warnings = warnings[: _MAX_RESULT_WARNINGS - 1]
        warnings.append(FAKE_RESULT_WARNING)
    return AnalysisResult(
        model_name=model_name,
        is_fake=is_fake,
        errors=errors,
        warnings=warnings,
        reference_word_count=_optional_count(result.reference_word_count),
        reference_phoneme_count=_optional_count(
            result.reference_phoneme_count),
        predicted_phoneme_count=_optional_count(
            result.predicted_phoneme_count),
    )


class FakeModel:
    """Deterministic stand-in for tests and local development.

    The output is derived only from a hash of the audio bytes and the
    requested range, so the same input always yields the same result.
    Every result is explicitly labelled fake — it must never be shown
    to users as real correction.
    """

    name = "fake-deterministic-v1"
    is_fake = True
    compute_info = None  # no torch device behind the fake model

    async def warmup(self) -> None:
        """Nothing to load; readiness may turn green immediately."""
        return None

    async def analyze(
        self, audio_path: Path, request: AnalysisRequest
    ) -> AnalysisResult:
        digest = hashlib.sha256(audio_path.read_bytes()).digest()
        span = request.ayah_end - request.ayah_start + 1
        ayah = request.ayah_start + (digest[0] % span)
        word_index = int(digest[1] % 10)
        error = RecitationError(
            ayah=ayah,
            type="tajweed",
            severity="low",
            message_ar="نتيجة وهمية للاختبار فقط — ليست تصحيحًا حقيقيًا.",
            message_en="Fake test result only — not real correction.",
            word_index=word_index,
            is_fake=True,
            # Demonstrates the extended position; word_index_in_range
            # stays None — the fake model does not know the word
            # counts of earlier ayahs and must not fabricate one.
            position=WordPosition(
                surah=request.surah, ayah=ayah, word_index=word_index
            ),
            alignment_method="fake_deterministic",
        )
        return AnalysisResult(
            model_name=self.name,
            is_fake=True,
            errors=[error],
            warnings=[
                "FAKE_RESULT: produced by the deterministic fake model, "
                "not by Quran Muaalem. Do not present as real correction."
            ],
        )
