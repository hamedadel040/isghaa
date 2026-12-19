# SPDX-License-Identifier: AGPL-3.0-or-later
"""Pure word-position alignment for recitation errors.

This module maps one error reported by quran-transcript's
``explain_error`` (or a compatible dict) to a single word of the
requested ayah range, or honestly reports that it cannot.

Documented inputs (quran-transcript, see its PyPI README,
"Error Analysis Dataclasses" / "Position Mappings"):

* ``ReciterError.uthmani_pos`` / ``ph_pos`` are ``(start, end)``
  half-open slice spans into the Uthmani text / reference phoneme
  string that were passed to ``explain_error``. An insertion is an
  empty span such as ``(0, 0)``.
* ``quran_phonetizer(...).mappings`` is a list with one ``MappingPos``
  per Uthmani character; ``mapping.pos`` is the half-open phoneme
  slice that character produced and ``mapping.deleted`` marks
  characters that produced no phoneme.

Alignment strategy, in order:

1. ``uthmani_pos`` against word boundaries derived from the per-ayah
   Uthmani texts the caller itself supplied, using the shared
   app/backend word-counting rule below.
2. ``ph_pos`` against per-word phoneme spans derived from
   ``mappings`` — or, when the caller passes a reference phoneme
   string whose whitespace tokens match the word count exactly,
   from those tokens. The phoneme string and ``ph_pos`` must be in
   the same coordinate space.
3. A conservative sequential fallback: an error with no span is
   matched by its ``expected_ph`` only when that exact phoneme
   sequence occurs exactly once at/after the cursor left by earlier
   errors. Zero or multiple occurrences stay uncertain and do not
   move the cursor.

Anything ambiguous — a span covering several words, an insertion
point on a word boundary, an invalid/out-of-range span, missing
boundaries — returns ``uncertain=True`` with ``word_index=None``.
A position is never invented.

``confidence`` is a heuristic tier label for *how* the word was
assigned (documented Uthmani span > phoneme span > sequential
unique match), **not** a measured or calibrated accuracy. It is
``0.0`` whenever no single word is assigned. Real accuracy can only
come from evaluation against labelled recitations, which this
module does not claim.

No Quran text lives here: callers pass the reference texts they
obtained from quran-transcript's licensed data.

Shared word-counting rule (the single definition of ``word_index``,
0-based inside the ayah, mirrored in the app's
``lib/quran_data.dart``: ``ayahWordTokens`` / ``isAyahWordToken``):

    A word is a whitespace-separated token containing at least one
    Unicode letter (``str.isalpha`` here, ``\\p{L}`` in Dart).

Consequences, identical on both sides: standalone pause marks
(U+06D6..U+06DC) and the sajdah sign (U+06E9) are display-only
tokens and take no word index, so highlighting after them does not
shift; dagger alef (U+0670), tatweel (U+0640) and marks attached
to a word never split it or add a word; a clitic-attached token is
one word as written; a digits-only token (e.g. an ayah number) is
not a word. Indices are comparable across the two sides only when
both count the same ayah text. Cross-side samples live in
``backend/tests/fixtures/word_count_samples.json`` and are read by
both the pytest and Flutter test suites.
"""
from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Any, Mapping, Sequence

# Heuristic tiers only — see module docstring. Not measured accuracy.
CONFIDENCE_UTHMANI_SPAN = 0.9
CONFIDENCE_PHONEME_SPAN = 0.75
CONFIDENCE_SEQUENTIAL_UNIQUE = 0.6
CONFIDENCE_UNCERTAIN = 0.0

_TOKEN_RE = re.compile(r"\S+")


def is_word_token(token: str) -> bool:
    """Shared rule: a token is a word iff it contains a letter."""
    return any(ch.isalpha() for ch in token)


def word_tokens(text: str) -> list[str]:
    """The ayah's words in ``word_index`` order (shared rule)."""
    return [t for t in _TOKEN_RE.findall(text) if is_word_token(t)]


@dataclass(frozen=True)
class ReferenceWord:
    """One word of the requested range with its reference spans.

    ``uthmani_start``/``uthmani_end`` are half-open offsets into the
    ayah texts joined with single spaces (the exact string the
    runner passes to ``explain_error``). ``ph_start``/``ph_end`` are
    half-open offsets into the reference phoneme string, or ``None``
    when the word produced no phonemes / no phoneme boundaries are
    available.
    """

    ayah: int
    word_index: int  # 0-based inside the ayah
    word_index_in_range: int  # 0-based across the requested range
    uthmani_start: int
    uthmani_end: int
    ph_start: int | None = None
    ph_end: int | None = None


@dataclass(frozen=True)
class WordBoundaries:
    words: tuple[ReferenceWord, ...] = ()
    uthmani_length: int = 0
    # "mappings" | "spaced_reference" | None (no phoneme boundaries)
    ph_source: str | None = None
    # Length of the reference phoneme coordinate space, when known.
    reference_phonemes_length: int | None = None


@dataclass(frozen=True)
class WordAlignment:
    """Result for one error. ``word_index`` is set only when a single
    word was assigned; then ``uncertain`` is False. ``ayah`` may be
    known even when the word is not (all candidates in one ayah)."""

    ayah: int | None
    word_index: int | None
    word_index_in_range: int | None
    confidence: float
    uncertain: bool
    method: str
    reason: str
    candidate_word_indices_in_range: tuple[int, ...] = ()
    # Reference-phoneme span this error resolved to, when known;
    # used only to advance the sequential cursor.
    ph_span: tuple[int, int] | None = None

    @property
    def ayah_known(self) -> bool:
        return self.ayah is not None


def _is_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _parse_span(raw: Any) -> tuple[int, int] | None:
    """Parse a half-open ``(start, end)`` span; None when malformed."""
    if isinstance(raw, Mapping):
        raw = (raw.get("start"), raw.get("end"))
    if not isinstance(raw, (list, tuple)) or len(raw) != 2:
        return None
    start, end = raw
    if not _is_int(start) or not _is_int(end) or start < 0 or end < start:
        return None
    return start, end


def _mapping_entry(raw: Any) -> tuple[tuple[int, int], bool] | None:
    """Normalise one MappingPos-like entry to ``(pos, deleted)``."""
    if isinstance(raw, Mapping):
        pos, deleted = raw.get("pos"), raw.get("deleted", False)
    elif hasattr(raw, "pos"):
        pos, deleted = raw.pos, getattr(raw, "deleted", False)
    elif isinstance(raw, (list, tuple)) and len(raw) == 2 and isinstance(
        raw[0], (list, tuple)
    ):
        pos, deleted = raw[0], raw[1]
    else:
        pos, deleted = raw, False
    span = _parse_span(pos)
    if span is None or not isinstance(deleted, bool):
        return None
    return span, deleted


def _phoneme_spans_from_mappings(
    words: list[ReferenceWord],
    mappings: Sequence[Any],
    uthmani_length: int,
    reference_phonemes_length: int | None,
) -> list[tuple[int, int] | None] | None:
    """Per-word phoneme spans from character mappings, or None when
    the mappings do not line up with the Uthmani text (wrong length,
    malformed, non-monotonic, or outside the phoneme string) — in
    that case they are ignored rather than repaired by guessing."""
    if len(mappings) != uthmani_length:
        return None
    entries: list[tuple[tuple[int, int], bool]] = []
    prev_start = prev_end = 0
    for raw in mappings:
        entry = _mapping_entry(raw)
        if entry is None:
            return None
        (start, end), _deleted = entry
        if start < prev_start or end < prev_end:
            return None
        if (
            reference_phonemes_length is not None
            and end > reference_phonemes_length
        ):
            return None
        prev_start, prev_end = start, end
        entries.append(entry)
    spans: list[tuple[int, int] | None] = []
    for word in words:
        produced = [
            pos
            for pos, deleted in entries[word.uthmani_start : word.uthmani_end]
            if not deleted and pos[1] > pos[0]
        ]
        spans.append(
            (min(p[0] for p in produced), max(p[1] for p in produced))
            if produced
            else None
        )
    return spans


def _phoneme_spans_from_spaced_reference(
    word_count: int, reference_phonemes: str
) -> list[tuple[int, int] | None] | None:
    """Per-word phoneme spans from a whitespace-separated reference,
    only when its token count matches the word count exactly."""
    tokens = [(m.start(), m.end()) for m in _TOKEN_RE.finditer(reference_phonemes)]
    if not tokens or len(tokens) != word_count:
        return None
    return list(tokens)


def build_word_boundaries(
    ayah_texts: Sequence[tuple[int, str]] | Mapping[int, str],
    mappings: Sequence[Any] | None = None,
    reference_phonemes: str = "",
) -> WordBoundaries:
    """Build word boundaries for a requested ayah range.

    ``ayah_texts`` is the per-ayah Uthmani text in range order; the
    joined string is ``" ".join(texts)`` and all Uthmani offsets are
    into that string, matching what the runner passes to
    ``explain_error``. ``mappings``/``reference_phonemes`` are the
    matching ``quran_phonetizer`` outputs when available.

    Raises ``ValueError`` on malformed ``ayah_texts`` (a caller bug);
    malformed ``mappings`` are ignored, not raised, because they come
    from a library whose shape may drift.
    """
    items = (
        list(ayah_texts.items())
        if isinstance(ayah_texts, Mapping)
        else list(ayah_texts)
    )
    words: list[ReferenceWord] = []
    offset = 0
    previous_ayah: int | None = None
    for ayah, text in items:
        if not _is_int(ayah) or ayah < 1 or not isinstance(text, str):
            raise ValueError("ayah_texts must be (ayah:int>=1, text:str) pairs")
        if previous_ayah is not None and ayah <= previous_ayah:
            raise ValueError("ayah_texts must be in increasing ayah order")
        previous_ayah = ayah
        word_index = 0
        for match in _TOKEN_RE.finditer(text):
            if not is_word_token(match.group()):
                # Pure pause-mark / sajdah / digits-only token: not a
                # word under the shared rule (module docstring).
                continue
            words.append(
                ReferenceWord(
                    ayah=ayah,
                    word_index=word_index,
                    word_index_in_range=len(words),
                    uthmani_start=offset + match.start(),
                    uthmani_end=offset + match.end(),
                )
            )
            word_index += 1
        offset += len(text) + 1  # single-space join separator
    uthmani_length = offset - 1 if items else 0

    reference_length = len(reference_phonemes) if reference_phonemes else None
    ph_spans: list[tuple[int, int] | None] | None = None
    ph_source: str | None = None
    if mappings:
        ph_spans = _phoneme_spans_from_mappings(
            words, mappings, uthmani_length, reference_length
        )
        if ph_spans is not None:
            ph_source = "mappings"
    if ph_spans is None and reference_phonemes:
        ph_spans = _phoneme_spans_from_spaced_reference(
            len(words), reference_phonemes
        )
        if ph_spans is not None:
            ph_source = "spaced_reference"
    if ph_spans is not None:
        words = [
            ReferenceWord(
                ayah=w.ayah,
                word_index=w.word_index,
                word_index_in_range=w.word_index_in_range,
                uthmani_start=w.uthmani_start,
                uthmani_end=w.uthmani_end,
                ph_start=span[0] if span else None,
                ph_end=span[1] if span else None,
            )
            for w, span in zip(words, ph_spans)
        ]
        if reference_length is None:
            ends = [s[1] for s in ph_spans if s]
            reference_length = max(ends) if ends else None
    return WordBoundaries(
        words=tuple(words),
        uthmani_length=uthmani_length,
        ph_source=ph_source,
        reference_phonemes_length=reference_length,
    )


def _uncertain(
    method: str,
    reason: str,
    candidates: Sequence[ReferenceWord] = (),
    ph_span: tuple[int, int] | None = None,
) -> WordAlignment:
    ayahs = {w.ayah for w in candidates}
    return WordAlignment(
        ayah=ayahs.pop() if len(ayahs) == 1 else None,
        word_index=None,
        word_index_in_range=None,
        confidence=CONFIDENCE_UNCERTAIN,
        uncertain=True,
        method=method,
        reason=reason,
        candidate_word_indices_in_range=tuple(
            w.word_index_in_range for w in candidates
        ),
        ph_span=ph_span,
    )


def _resolved(
    word: ReferenceWord,
    confidence: float,
    method: str,
    ph_span: tuple[int, int] | None = None,
) -> WordAlignment:
    return WordAlignment(
        ayah=word.ayah,
        word_index=word.word_index,
        word_index_in_range=word.word_index_in_range,
        confidence=confidence,
        uncertain=False,
        method=method,
        reason="single word assigned",
        candidate_word_indices_in_range=(word.word_index_in_range,),
        ph_span=ph_span
        or (
            (word.ph_start, word.ph_end)
            if word.ph_start is not None and word.ph_end is not None
            else None
        ),
    )


def _words_for_span(
    span: tuple[int, int],
    spans: Sequence[tuple[int, int] | None],
    words: Sequence[ReferenceWord],
) -> tuple[list[ReferenceWord], str]:
    """Words a half-open span belongs to, plus how it matched.

    A non-empty span matches every word it overlaps. An empty span
    (insertion point) matches only a word it lies strictly inside;
    on a boundary or in a gap it matches nothing and the neighbouring
    words are returned as candidates instead.
    """
    start, end = span
    if end > start:
        hits = [
            word
            for word, word_span in zip(words, spans)
            if word_span is not None
            and word_span[0] < end
            and start < word_span[1]
        ]
        if hits:
            return hits, "overlap"
    else:
        inside = [
            word
            for word, word_span in zip(words, spans)
            if word_span is not None and word_span[0] < start < word_span[1]
        ]
        if len(inside) == 1:
            return inside, "insertion_inside_word"
        if inside:
            return inside, "overlap"
    neighbours: list[ReferenceWord] = []
    before = [
        (word_span[1], word)
        for word, word_span in zip(words, spans)
        if word_span is not None and word_span[1] <= start
    ]
    after = [
        (word_span[0], word)
        for word, word_span in zip(words, spans)
        if word_span is not None and word_span[0] >= end
    ]
    if before:
        neighbours.append(max(before, key=lambda item: item[0])[1])
    if after:
        neighbours.append(min(after, key=lambda item: item[0])[1])
    return neighbours, "boundary_or_gap"


def _align_span(
    span: tuple[int, int],
    spans: Sequence[tuple[int, int] | None],
    boundaries: WordBoundaries,
    confidence: float,
    method: str,
    ph_span: tuple[int, int] | None,
) -> WordAlignment:
    hits, how = _words_for_span(span, spans, boundaries.words)
    if how in ("overlap", "insertion_inside_word") and len(hits) == 1:
        return _resolved(hits[0], confidence, method, ph_span=ph_span)
    if how == "overlap":
        return _uncertain(
            method,
            "span covers more than one word; no single word assigned",
            hits,
            ph_span=ph_span,
        )
    return _uncertain(
        method,
        "span falls on a word boundary or gap; no single word assigned",
        hits,
        ph_span=ph_span,
    )


def _align_one(
    error: Mapping[str, Any],
    boundaries: WordBoundaries,
    reference_phonemes: str,
    cursor: int,
) -> tuple[WordAlignment, int]:
    if not boundaries.words:
        return (
            _uncertain(
                "none_no_reference_boundaries",
                "no reference word boundaries available",
            ),
            cursor,
        )

    # 1. Documented Uthmani span. Present-but-invalid does not fall
    # through to weaker evidence: the inputs disagree with the
    # reference, so no position is invented from them.
    if error.get("uthmani_pos") is not None:
        span = _parse_span(error.get("uthmani_pos"))
        if span is None or span[1] > boundaries.uthmani_length:
            return (
                _uncertain(
                    "uthmani_pos_invalid",
                    "uthmani_pos is malformed or outside the reference text",
                ),
                cursor,
            )
        alignment = _align_span(
            span,
            [(w.uthmani_start, w.uthmani_end) for w in boundaries.words],
            boundaries,
            CONFIDENCE_UTHMANI_SPAN,
            "uthmani_pos",
            ph_span=None,
        )
        # The phoneme cursor is not advanced from Uthmani evidence:
        # its phoneme end is only word-granular here.
        return alignment, cursor

    # 2. Documented reference-phoneme span + word phoneme boundaries.
    if error.get("ph_pos") is not None:
        span = _parse_span(error.get("ph_pos"))
        limit = boundaries.reference_phonemes_length
        if span is None or (limit is not None and span[1] > limit):
            return (
                _uncertain(
                    "ph_pos_invalid",
                    "ph_pos is malformed or outside the reference phonemes",
                ),
                cursor,
            )
        if boundaries.ph_source is None:
            return (
                _uncertain(
                    "ph_pos_no_word_boundaries",
                    "ph_pos given but no per-word phoneme boundaries",
                    ph_span=span,
                ),
                max(cursor, span[1]),
            )
        alignment = _align_span(
            span,
            [
                (w.ph_start, w.ph_end)
                if w.ph_start is not None and w.ph_end is not None
                else None
                for w in boundaries.words
            ],
            boundaries,
            CONFIDENCE_PHONEME_SPAN,
            "ph_pos",
            ph_span=span,
        )
        return alignment, max(cursor, span[1])

    # 3. Conservative sequential fallback on the expected phonemes.
    expected = error.get("expected_ph")
    if not isinstance(expected, str) or not expected or not reference_phonemes:
        return (
            _uncertain(
                "none_no_position_data",
                "error carries no uthmani_pos/ph_pos and no usable "
                "expected_ph for sequential matching",
            ),
            cursor,
        )
    occurrences: list[int] = []
    start = reference_phonemes.find(expected, cursor)
    while start != -1:
        occurrences.append(start)
        start = reference_phonemes.find(expected, start + 1)
    if len(occurrences) != 1:
        return (
            _uncertain(
                "sequential_ambiguous"
                if occurrences
                else "sequential_not_found",
                "expected_ph occurs "
                f"{len(occurrences)} times at/after the sequential "
                "cursor; exactly one occurrence is required",
            ),
            cursor,  # ambiguous evidence never moves the cursor
        )
    span = (occurrences[0], occurrences[0] + len(expected))
    if boundaries.ph_source is None:
        return (
            _uncertain(
                "sequential_no_word_boundaries",
                "expected_ph matched uniquely but no per-word phoneme "
                "boundaries are available",
                ph_span=span,
            ),
            span[1],
        )
    alignment = _align_span(
        span,
        [
            (w.ph_start, w.ph_end)
            if w.ph_start is not None and w.ph_end is not None
            else None
            for w in boundaries.words
        ],
        boundaries,
        CONFIDENCE_SEQUENTIAL_UNIQUE,
        "sequential_unique_expected",
        ph_span=span,
    )
    return alignment, span[1]


def align_errors(
    errors: Sequence[Mapping[str, Any]],
    boundaries: WordBoundaries,
    reference_phonemes: str = "",
) -> list[WordAlignment]:
    """Align every error dict, in order, to a word of the range.

    ``reference_phonemes`` must be the exact string the errors'
    ``ph_pos``/``expected_ph`` refer to. The sequential cursor only
    moves on phoneme-coordinate evidence (``ph_pos`` spans and
    unique sequential matches), never on ambiguous errors.
    """
    alignments: list[WordAlignment] = []
    cursor = 0
    for error in errors:
        alignment, cursor = _align_one(
            error if isinstance(error, Mapping) else {},
            boundaries,
            reference_phonemes,
            cursor,
        )
        alignments.append(alignment)
    return alignments
