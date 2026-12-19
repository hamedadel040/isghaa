# SPDX-License-Identifier: AGPL-3.0-or-later
"""Model abstraction (port) + deterministic fake implementation.

The real Quran Muaalem model (~606M params) implements
:class:`ModelPort` in ``app/muaalem_model.py`` — see the README section
"ربط موديل المعلم الحقيقي". Nothing in the API layer may depend on a
concrete model; it only talks to this port.
"""
from __future__ import annotations

import hashlib
from dataclasses import dataclass, field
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
