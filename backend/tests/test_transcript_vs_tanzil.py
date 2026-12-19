# SPDX-License-Identifier: AGPL-3.0-or-later
"""quran-transcript vs bundled Tanzil text: full-mushaf regression check.

Wraps scripts/verify_transcript_vs_tanzil.py (read-only; see
docs/transcript-vs-tanzil-2026-12-19.md for the measured report).
Skipped when quran-transcript is not installed — it is a model-only
dependency (requirements-model.txt), not needed by the fake backend —
so the default test environment stays green without it. When it IS
installed, this pins: identical ayah counts in all 114 surahs, the
basmala representation in each source, equal word totals once the
separate basmala field is joined, and zero substantive (letter /
diacritic) differences after removing only the known differing
pause/sajdah/small-meem marks.
"""
import importlib.util
from pathlib import Path

import pytest

BACKEND = Path(__file__).resolve().parent.parent
SCRIPT = BACKEND / "scripts" / "verify_transcript_vs_tanzil.py"
TANZIL = BACKEND.parent / "app" / "assets" / "quran" / "quran.json"


def _load_script():
    spec = importlib.util.spec_from_file_location(
        "verify_transcript_vs_tanzil", SCRIPT
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


tool = _load_script()


def test_basmala_classification_synthetic():
    canonical = "a b c d"
    assert tool.classify_tanzil_basmala("a b c d", canonical) == (
        "standalone_ayah1"
    )
    assert tool.classify_tanzil_basmala("a b c d e", canonical) == (
        "merged_prefix_exact"
    )
    assert tool.classify_tanzil_basmala("x y", canonical) == "absent"
    # Shadda variant of the first word is recognised, not "absent".
    assert tool.classify_tanzil_basmala(
        "a\u0651 b c d e", canonical
    ) == "merged_prefix_shadda_variant"
    assert tool.classify_transcript_basmala("e", "a b c d", canonical) == (
        "separate_field_exact"
    )
    assert tool.classify_transcript_basmala(
        "e", "a\u0651 b c d", canonical
    ) == "separate_field_shadda_variant"
    assert tool.classify_transcript_basmala("a b c d", None, canonical) == (
        "standalone_ayah1"
    )
    assert tool.classify_transcript_basmala("e", None, canonical) == "absent"


def test_normalise_marks_only_removes_listed_codepoints():
    assert tool.normalise_marks("a \u06da b\u06ed", {0x06DA, 0x06ED}) == "a b"
    # A letter difference is never normalised away.
    assert tool.normalise_marks("a c", {0x06DA}) != tool.normalise_marks(
        "a b", {0x06DA}
    )


@pytest.fixture(scope="module")
def report():
    pytest.importorskip(
        "quran_transcript",
        reason="model-only dependency (requirements-model.txt)",
    )
    if not TANZIL.exists():
        pytest.skip("bundled Tanzil quran.json not present")
    return tool.compare(TANZIL)


def test_ayah_counts_identical_everywhere(report):
    assert report["surahs"] == 114
    assert report["ayahs_compared"] == 6236
    assert report["tanzil_total_ayahs"] == 6236
    assert report["ayah_count_diffs"] == []


def test_basmala_representation(report):
    tanzil = report["basmala"]["tanzil"]
    transcript = report["basmala"]["transcript"]
    # Standalone numbered ayah only in Al-Fatiha, absent only in
    # At-Tawba, in both sources: numbering is identical.
    assert tanzil["standalone_ayah1"] == [1]
    assert transcript["standalone_ayah1"] == [1]
    assert tanzil["absent"] == [9]
    assert transcript["absent"] == [9]
    # The other 112: merged into ayah 1 by Tanzil, separate field in
    # quran-transcript; shadda variant in 95 and 97 in both.
    assert len(tanzil["merged_prefix_exact"]) == 110
    assert tanzil["merged_prefix_shadda_variant"] == [95, 97]
    assert len(transcript["separate_field_exact"]) == 110
    assert transcript["separate_field_shadda_variant"] == [95, 97]
    assert report["text"]["ayah_27_30_raw_exact"] is True


def test_reference_ayah_text_joins_bismillah_only_at_ayah1():
    """Pure join rule (synthetic strings; no mushaf text from memory):
    the separate field joins ayah 1 verbatim — shadda spelling and
    all — and nothing else is touched or doubled."""
    from app.muaalem_model import reference_ayah_text

    # Ordinary surah opening: field prepended, one space.
    assert reference_ayah_text(1, "e f", "a b c d") == "a b c d e f"
    # Shadda variant (95/97 in the real data) is kept as supplied,
    # never normalised to the Al-Fatiha spelling.
    assert reference_ayah_text(1, "e f", "a\u0651 b c d") == "a\u0651 b c d e f"
    # No separate field: Al-Fatiha (bismillah IS ayah 1) and
    # At-Tawba (none) pass through unchanged.
    assert reference_ayah_text(1, "a b c d", None) == "a b c d"
    assert reference_ayah_text(1, "e f", None) == "e f"
    assert reference_ayah_text(1, "e f", "") == "e f"
    # Never joined onto a later ayah (27:30's in-ayah bismillah is
    # part of its uthmani already and stays exactly as supplied).
    assert reference_ayah_text(30, "x a b c d", "a b c d") == "x a b c d"
    assert reference_ayah_text(2, "e f", "a b c d") == "e f"
    # Already-merged text is not doubled if the library changes.
    assert reference_ayah_text(1, "a b c d e f", "a b c d") == "a b c d e f"
    assert reference_ayah_text(1, "a b c d", "a b c d") == "a b c d"


def test_runner_reference_matches_tanzil_word_counts():
    """With the real library: a range starting at ayah 1 now carries
    the bismillah, so its word count equals Tanzil's ayah 1 (the
    app's display) for a plain surah, the shadda surahs, Al-Fatiha,
    At-Tawba, and 27:30; a range starting later gains nothing."""
    pytest.importorskip(
        "quran_transcript",
        reason="model-only dependency (requirements-model.txt)",
    )
    if not TANZIL.exists():
        pytest.skip("bundled Tanzil quran.json not present")
    import json

    from app.muaalem_model import RealMuaalemRunner
    from app.word_alignment import build_word_boundaries, word_tokens

    tanzil = {
        s["n"]: s["verses"]
        for s in json.loads(TANZIL.read_text(encoding="utf-8"))["surahs"]
    }
    runner = RealMuaalemRunner("/nonexistent-weights")

    for surah in (1, 2, 9, 95, 97, 112):
        ayah_texts, joined, reference = runner._reference(surah, 1, 1)
        assert len(word_tokens(ayah_texts[0][1])) == len(
            word_tokens(tanzil[surah][0])
        ), surah
        # Phoneme mappings line up with the joined reference text,
        # so word alignment sees the bismillah words too.
        boundaries = build_word_boundaries(
            ayah_texts,
            mappings=[
                {"pos": list(m.pos), "deleted": m.deleted}
                for m in reference.mappings
            ],
            reference_phonemes=reference.phonemes,
        )
        assert boundaries.ph_source == "mappings", surah
        assert len(boundaries.words) == len(word_tokens(tanzil[surah][0]))

    # Shadda spelling comes from the library field verbatim: ayah 1
    # of 95/97 starts with the same first token Tanzil shows.
    for surah in (95, 97):
        ayah_texts, _joined, _ref = runner._reference(surah, 1, 1)
        assert ayah_texts[0][1].split()[0] == tanzil[surah][0].split()[0]
        assert ayah_texts[0][1].split()[0] != tanzil[1][0].split()[0]

    # Al-Fatiha is not doubled; At-Tawba gains no bismillah.
    ayah_texts, _j, _r = runner._reference(1, 1, 1)
    assert ayah_texts[0][1] == tanzil[1][0]
    ayah_texts, _j, _r = runner._reference(9, 1, 1)
    assert len(word_tokens(ayah_texts[0][1])) == len(word_tokens(tanzil[9][0]))

    # 27:30: in-ayah bismillah untouched, word count as displayed.
    ayah_texts, _j, _r = runner._reference(27, 30, 30)
    assert len(word_tokens(ayah_texts[0][1])) == len(
        word_tokens(tanzil[27][29])
    )

    # Range starting at ayah 2: no bismillah is invented.
    ayah_texts, _j, _r = runner._reference(112, 2, 4)
    assert [a for a, _t in ayah_texts] == [2, 3, 4]
    assert sum(len(word_tokens(t)) for _a, t in ayah_texts) == sum(
        len(word_tokens(tanzil[112][i])) for i in (1, 2, 3)
    )

    # The first word after the bismillah is word_index 4, matching
    # the app — the exact shift this fix removes.
    ayah_texts, joined, _r = runner._reference(112, 1, 1)
    boundaries = build_word_boundaries(ayah_texts)
    assert [w.word_index for w in boundaries.words] == list(range(8))
    assert joined.split()[4] == tanzil[112][0].split()[4]


def test_no_substantive_text_differences(report):
    text = report["text"]
    assert text["substantive_diff_refs"] == []
    assert text["unexpected_differing_codepoints"] == []
    assert text["mark_normalised_exact_ayahs"] == 6236
    # Representation differences are real and must stay visible:
    # joining the separate basmala field fixes exactly the 112
    # surah-opening ayahs' word counts, nothing else.
    words = report["words"]
    assert words["raw_word_count_diff_ayahs"] == 112
    assert words["adjusted_word_count_diff_ayahs"] == 0
    assert words["tanzil_total"] == words["transcript_adjusted_total"]
    assert words["tanzil_total"] - words["transcript_raw_total"] == 112 * 4
