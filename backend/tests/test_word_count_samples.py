# SPDX-License-Identifier: AGPL-3.0-or-later
"""Cross-side word-counting samples (shared with the Flutter app).

Reads tests/fixtures/word_count_samples.json — real ayah texts copied
verbatim from the app's bundled Tanzil data by
scripts/build_word_count_samples.py — and pins the backend half of
the shared rule (app/word_alignment.py module docstring): a word is
a whitespace token containing a Unicode letter; standalone pause
marks / sajdah sign take no word_index. The Flutter half
(app/test/word_count_samples_test.dart) reads the same file, so a
drift on either side fails that side's tests.
"""
import json
from pathlib import Path

import pytest

from app.word_alignment import (
    align_errors,
    build_word_boundaries,
    is_word_token,
    word_tokens,
)

FIXTURE = Path(__file__).parent / "fixtures" / "word_count_samples.json"
SAMPLES = json.loads(FIXTURE.read_text(encoding="utf-8"))["samples"]


def test_fixture_covers_pause_sajdah_tatweel_dagger():
    features = {f for s in SAMPLES for f in s["features"]}
    assert any(f.startswith("pause_") for f in features)
    assert any(f.startswith("sajdah_") for f in features)
    assert "tatweel" in features and "dagger_alef" in features
    assert len(SAMPLES) >= 10


@pytest.mark.parametrize(
    "sample", SAMPLES, ids=[f'{s["surah"]}:{s["ayah"]}' for s in SAMPLES]
)
def test_sample_word_count_and_indices(sample):
    text = sample["text"]
    assert len(text.split()) == sample["display_token_count"]
    assert word_tokens(text) == sample["expected_words"]
    assert len(sample["expected_words"]) == sample["expected_word_count"]
    assert [t for t in text.split() if not is_word_token(t)] == (
        sample["non_word_tokens"]
    )
    # Boundaries assign exactly those words, in order, and each
    # Uthmani span slices back to the expected word text.
    boundaries = build_word_boundaries([(sample["ayah"], text)])
    assert [w.word_index for w in boundaries.words] == list(
        range(sample["expected_word_count"])
    )
    assert [w.word_index_in_range for w in boundaries.words] == list(
        range(sample["expected_word_count"])
    )
    assert [
        text[w.uthmani_start:w.uthmani_end] for w in boundaries.words
    ] == sample["expected_words"]


def test_range_index_continues_across_ayahs_with_marks():
    # 2:2 has 7 words (9 display tokens); 2:5 starts at range index 7,
    # proving pause marks do not consume range indices either.
    by_ref = {(s["surah"], s["ayah"]): s for s in SAMPLES}
    boundaries = build_word_boundaries([
        (2, by_ref[(2, 2)]["text"]),
        (5, by_ref[(2, 5)]["text"]),
    ])
    second = [w for w in boundaries.words if w.ayah == 5]
    assert second[0].word_index == 0
    assert second[0].word_index_in_range == 7
    assert len(boundaries.words) == 7 + 8


@pytest.mark.parametrize("token,is_word", [
    ("alpha", True),
    ("ۖ", False),          # standalone pause mark
    ("۩", False),          # sajdah sign
    ("ٰ", False),          # dagger alef alone
    ("٢", False),          # Arabic-Indic digit (ayah number) alone
    ("2", False),          # ASCII digit alone
    ("ـ", True),           # tatweel is a modifier letter (Lm):
                           # pinned so both sides agree; in the
                           # Tanzil data it only occurs attached.
    ("alphaۖ", True),      # attached mark never splits a word
    ("", False),
])
def test_edge_tokens(token, is_word):
    assert is_word_token(token) is is_word


def test_span_on_pause_mark_assigns_no_word():
    # An error span landing exactly on a standalone pause mark must
    # stay uncertain — the mark is not a word and no neighbour is
    # invented as the highlighted word.
    sample = next(s for s in SAMPLES if (s["surah"], s["ayah"]) == (2, 2))
    text = sample["text"]
    mark_at = text.index(sample["non_word_tokens"][0])
    boundaries = build_word_boundaries([(2, text)])
    (alignment,) = align_errors(
        [{"uthmani_pos": [mark_at, mark_at + 1]}], boundaries
    )
    assert alignment.uncertain is True
    assert alignment.word_index is None


def test_empty_and_whitespace_text_have_no_words():
    assert word_tokens("") == []
    assert word_tokens("  \t\n ") == []
    assert build_word_boundaries([(1, "  ")]).words == ()
