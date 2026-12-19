# SPDX-License-Identifier: AGPL-3.0-or-later
"""Synthetic word-alignment tests (app/word_alignment.py).

All reference texts/phonemes here are invented Latin tokens — no
Quran text, no model, no labelled recitations. These tests pin the
alignment *mechanics* and the honesty rules (ambiguous evidence
assigns no word); they do not measure or claim real accuracy.
``alignment_confidence`` is asserted only as a heuristic tier.
"""
import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from app.model_port import (
    AnalysisRequest,
    AnalysisResult,
    RecitationError,
    WordPosition,
)
from app.muaalem_model import RawMuaalemOutput, map_raw_output
from app.word_alignment import align_errors, build_word_boundaries

from tests.conftest import post_analyze, wait_for_job

# Joined Uthmani stand-in: "alpha beta gamma delta epsilon" (len 30)
#   alpha 0-5 | beta 6-10 | gamma 11-16 | delta 17-22 | epsilon 23-30
AYAH_TEXTS = [(1, "alpha beta"), (2, "gamma delta epsilon")]
JOINED = "alpha beta gamma delta epsilon"
# Reference phonemes with spaces removed (len 26):
#   alpha 0-5 | beta 5-9 | gamma 9-14 | delta 14-19 | epsilon 19-26
REF_PH = "alphabetagammadeltaepsilon"


def _mappings():
    """One MappingPos-like dict per joined character: letters produce
    one phoneme each, spaces are deleted at the current cursor."""
    entries, cursor = [], 0
    for char in JOINED:
        if char == " ":
            entries.append({"pos": [cursor, cursor], "deleted": True})
        else:
            entries.append({"pos": [cursor, cursor + 1], "deleted": False})
            cursor += 1
    return entries


def _boundaries(**kwargs):
    kwargs.setdefault("mappings", _mappings())
    kwargs.setdefault("reference_phonemes", REF_PH)
    return build_word_boundaries(AYAH_TEXTS, **kwargs)


def _align(error, boundaries=None, ref_ph=REF_PH):
    return align_errors([error], boundaries or _boundaries(), ref_ph)[0]


# ------------------------------------------------------------------
# Boundaries
# ------------------------------------------------------------------

def test_boundaries_offsets_and_phoneme_spans():
    boundaries = _boundaries()
    assert boundaries.uthmani_length == len(JOINED)
    assert boundaries.ph_source == "mappings"
    words = boundaries.words
    assert [(w.ayah, w.word_index, w.word_index_in_range) for w in words] == [
        (1, 0, 0), (1, 1, 1), (2, 0, 2), (2, 1, 3), (2, 2, 4),
    ]
    assert (words[3].uthmani_start, words[3].uthmani_end) == (17, 22)
    assert (words[3].ph_start, words[3].ph_end) == (14, 19)


def test_pure_mark_token_is_not_a_word():
    boundaries = build_word_boundaries([(1, "alpha · beta")])
    assert [(w.word_index, w.uthmani_start) for w in boundaries.words] == [
        (0, 0), (1, 8),
    ]


def test_boundaries_reject_malformed_ayah_texts():
    with pytest.raises(ValueError):
        build_word_boundaries([(2, "alpha"), (1, "beta")])
    with pytest.raises(ValueError):
        build_word_boundaries([(True, "alpha")])


def test_invalid_mappings_ignored_not_repaired():
    wrong_length = _boundaries(mappings=_mappings()[:-1])
    assert wrong_length.ph_source is None
    assert all(w.ph_start is None for w in wrong_length.words)
    # Uthmani evidence still works without phoneme boundaries.
    alignment = _align({"uthmani_pos": [18, 20]}, wrong_length)
    assert (alignment.ayah, alignment.word_index) == (2, 1)

    non_monotonic = _mappings()
    non_monotonic[3] = {"pos": [0, 1], "deleted": False}
    assert _boundaries(mappings=non_monotonic).ph_source is None

    out_of_range = _mappings()
    out_of_range[-1] = {"pos": [25, 999], "deleted": False}
    assert _boundaries(mappings=out_of_range).ph_source is None


# ------------------------------------------------------------------
# uthmani_pos (documented library span)
# ------------------------------------------------------------------

def test_uthmani_pos_inside_one_word_assigns_it():
    alignment = _align({"uthmani_pos": [18, 20]})  # inside delta
    assert not alignment.uncertain
    assert (alignment.ayah, alignment.word_index,
            alignment.word_index_in_range) == (2, 1, 3)
    assert alignment.method == "uthmani_pos"
    assert alignment.confidence == pytest.approx(0.9)


def test_uthmani_pos_spanning_words_is_uncertain():
    same_ayah = _align({"uthmani_pos": [4, 7]})  # alpha + beta
    assert same_ayah.uncertain and same_ayah.word_index is None
    assert same_ayah.ayah == 1  # candidates share an ayah
    assert same_ayah.candidate_word_indices_in_range == (0, 1)
    assert same_ayah.confidence == 0.0

    across_ayahs = _align({"uthmani_pos": [9, 12]})  # beta + gamma
    assert across_ayahs.uncertain and across_ayahs.word_index is None
    assert across_ayahs.ayah is None  # ayah itself unknown


def test_insertion_point_inside_word_vs_on_boundary():
    inside = _align({"uthmani_pos": [7, 7],
                     "speech_error_type": "insert"})
    assert not inside.uncertain
    assert (inside.ayah, inside.word_index) == (1, 1)  # beta

    for point in ([5, 5], [0, 0], [30, 30]):  # boundary / edges
        alignment = _align({"uthmani_pos": point,
                            "speech_error_type": "insert"})
        assert alignment.uncertain and alignment.word_index is None


@pytest.mark.parametrize("span", [
    [-1, 2], [3, 2], [0, 999], ["1", 2], [True, 2], "x", [1],
])
def test_invalid_uthmani_pos_never_invents_a_word(span):
    alignment = _align({"uthmani_pos": span, "ph_pos": [10, 12]})
    assert alignment.uncertain and alignment.word_index is None
    # Present-but-invalid Uthmani evidence does not fall through to
    # weaker phoneme evidence.
    assert alignment.method == "uthmani_pos_invalid"


# ------------------------------------------------------------------
# ph_pos (documented library span + mappings)
# ------------------------------------------------------------------

def test_ph_pos_inside_one_word_assigns_it():
    alignment = _align({"ph_pos": [10, 12]})  # inside gamma phonemes
    assert not alignment.uncertain
    assert (alignment.ayah, alignment.word_index,
            alignment.word_index_in_range) == (2, 0, 2)
    assert alignment.method == "ph_pos"
    assert alignment.confidence == pytest.approx(0.75)


def test_ph_pos_on_word_boundary_is_uncertain():
    alignment = _align({"ph_pos": [9, 9]})  # beta end == gamma start
    assert alignment.uncertain and alignment.word_index is None
    assert alignment.candidate_word_indices_in_range == (1, 2)


def test_ph_pos_without_word_boundaries_is_uncertain():
    boundaries = build_word_boundaries(AYAH_TEXTS)  # no mappings/ref
    alignment = _align({"ph_pos": [10, 12]}, boundaries, ref_ph="")
    assert alignment.uncertain and alignment.word_index is None
    assert alignment.method == "ph_pos_no_word_boundaries"


def test_ph_pos_with_spaced_reference_boundaries():
    spaced = JOINED  # tokens match the word count exactly
    boundaries = build_word_boundaries(
        AYAH_TEXTS, reference_phonemes=spaced)
    assert boundaries.ph_source == "spaced_reference"
    alignment = _align({"ph_pos": [18, 20]}, boundaries, ref_ph=spaced)
    assert (alignment.ayah, alignment.word_index) == (2, 1)  # delta


# ------------------------------------------------------------------
# Sequential fallback (no spans at all)
# ------------------------------------------------------------------

def test_sequential_unique_expected_assigns_word():
    alignment = _align({"expected_ph": "delta"})
    assert not alignment.uncertain
    assert (alignment.ayah, alignment.word_index) == (2, 1)
    assert alignment.method == "sequential_unique_expected"
    assert alignment.confidence == pytest.approx(0.6)


def test_sequential_ambiguous_or_missing_stays_uncertain():
    ambiguous = _align({"expected_ph": "a"})  # occurs many times
    assert ambiguous.uncertain and ambiguous.word_index is None
    assert ambiguous.method == "sequential_ambiguous"

    missing = _align({"expected_ph": "zzz"})
    assert missing.uncertain and missing.method == "sequential_not_found"

    insert = _align({"expected_ph": "", "speech_error_type": "insert"})
    assert insert.uncertain and insert.word_index is None


def test_sequential_match_spanning_words_is_uncertain():
    alignment = _align({"expected_ph": "ag"})  # beta|gamma seam, unique
    assert alignment.uncertain and alignment.word_index is None
    assert alignment.candidate_word_indices_in_range == (1, 2)


def test_sequential_cursor_order_and_ambiguity():
    boundaries = _boundaries()
    first, second = align_errors(
        [{"expected_ph": "beta"}, {"expected_ph": "alpha"}],
        boundaries, REF_PH)
    assert (first.ayah, first.word_index) == (1, 1)
    # "alpha" only occurs before the cursor: not matched backwards.
    assert second.uncertain and second.method == "sequential_not_found"

    ambiguous, resolved = align_errors(
        [{"expected_ph": "a"}, {"expected_ph": "gamma"}],
        boundaries, REF_PH)
    assert ambiguous.uncertain
    # Ambiguous evidence did not move the cursor.
    assert (resolved.ayah, resolved.word_index) == (2, 0)


def test_no_position_data_is_uncertain():
    alignment = _align({"error_type": "tajweed"})
    assert alignment.uncertain and alignment.word_index is None
    assert alignment.method == "none_no_position_data"


# ------------------------------------------------------------------
# Integration: map_raw_output
# ------------------------------------------------------------------

REQUEST = AnalysisRequest(1, 1, 2, "hafs", 10.0)


def _raw(errors, **kwargs):
    kwargs.setdefault("reference_phonemes", REF_PH)
    kwargs.setdefault("ayah_texts", AYAH_TEXTS)
    kwargs.setdefault("reference_mappings", _mappings())
    return RawMuaalemOutput(errors=errors, **kwargs)


def test_map_raw_output_aligns_real_word_position():
    raw = _raw([{
        "error_type": "normal", "speech_error_type": "delete",
        "expected_ph": "l", "preditected_ph": "",
        "uthmani_pos": [18, 20], "ph_pos": [15, 16],
    }])
    result = map_raw_output(raw, REQUEST)
    (error,) = result.errors
    assert (error.ayah, error.word_index) == (2, 1)
    assert error.position == WordPosition(
        surah=1, ayah=2, word_index=1, word_index_in_range=3)
    assert error.alignment_uncertain is False
    assert error.alignment_method == "uthmani_pos"
    assert error.alignment_confidence == pytest.approx(0.9)
    joined = "\n".join(result.warnings)
    assert "AYAH_ATTRIBUTION" not in joined
    assert "WORD_POSITION_UNCERTAIN" not in joined


def test_map_raw_output_uncertain_keeps_no_word():
    raw = _raw([{
        "error_type": "normal", "speech_error_type": "replace",
        "expected_ph": "x", "preditected_ph": "y",
        "uthmani_pos": [9, 12],  # beta + gamma, across ayahs
    }])
    result = map_raw_output(raw, REQUEST)
    (error,) = result.errors
    assert error.word_index is None
    assert error.position.word_index is None
    assert error.alignment_uncertain is True
    assert error.alignment_confidence == 0.0
    joined = "\n".join(result.warnings)
    assert "AYAH_ATTRIBUTION" in joined
    assert "WORD_POSITION_UNCERTAIN" in joined


def test_map_raw_output_reported_position_wins_over_alignment():
    raw = _raw([{
        "error_type": "tajweed",
        "uthmani_pos": [18, 20],  # would align to delta
        "position": {"surah": 1, "ayah": 1, "word_index": 0,
                     "word_index_in_range": 0},
    }])
    (error,) = map_raw_output(raw, REQUEST).errors
    assert (error.ayah, error.word_index) == (1, 0)
    assert error.alignment_method == "reported_position"
    assert error.alignment_confidence is None
    assert error.alignment_uncertain is False


def test_map_raw_output_without_reference_is_honest_fallback():
    raw = RawMuaalemOutput(errors=[{"error_type": "tajweed"}])
    (error,) = map_raw_output(raw, REQUEST).errors
    assert error.position == WordPosition(surah=1, ayah=1)
    assert error.word_index is None
    assert error.alignment_uncertain is True
    assert error.alignment_method == "none_no_reference_boundaries"


def test_map_raw_output_sequential_fallback():
    raw = _raw([{
        "error_type": "normal", "speech_error_type": "delete",
        "expected_ph": "delta", "preditected_ph": "",
    }])
    (error,) = map_raw_output(raw, REQUEST).errors
    assert (error.ayah, error.word_index) == (2, 1)
    assert error.alignment_method == "sequential_unique_expected"


# ------------------------------------------------------------------
# API payload + durable record
# ------------------------------------------------------------------

class _Model:
    name = "alignment-test-model"
    is_fake = True

    def __init__(self, errors):
        self._errors = errors

    async def analyze(self, audio_path, request):
        return AnalysisResult(
            model_name=self.name, is_fake=True, errors=self._errors)


def _run(tmp_audio_dir, errors):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, model=_Model(errors))) as client:
        job = wait_for_job(client, post_analyze(client).json()["job_id"])
    assert job["status"] == "succeeded", job
    return job["result"]["errors"]


def _error(**overrides):
    base = dict(
        ayah=2, type="normal", severity="high",
        message_ar="ملحوظة للمراجعة.", message_en="A note to review.",
        word_index=1, is_fake=True,
        position=WordPosition(surah=1, ayah=2, word_index=1,
                              word_index_in_range=3),
        alignment_confidence=0.9, alignment_uncertain=False,
        alignment_method="uthmani_pos",
    )
    base.update(overrides)
    return RecitationError(**base)


def test_api_payload_carries_alignment_fields(tmp_audio_dir):
    (error,) = _run(tmp_audio_dir, [_error()])
    assert error["alignment_confidence"] == pytest.approx(0.9)
    assert error["alignment_uncertain"] is False
    assert error["alignment_method"] == "uthmani_pos"
    assert error["position"]["word_index"] == 1


def test_api_payload_sanitises_bad_alignment_metadata(tmp_audio_dir):
    bad = _error(
        alignment_confidence=2.5,          # out of range
        alignment_uncertain=True,          # but a word is set: conflict
        alignment_method="x" * 100,        # too long
    )
    (error,) = _run(tmp_audio_dir, [bad])
    assert error["alignment_confidence"] is None
    assert error["alignment_uncertain"] is True
    assert error["alignment_method"] is None
    # Uncertain alignment must never highlight a word.
    assert error["position"] is None


def test_alignment_fields_survive_durable_record_round_trip():
    from pathlib import Path

    from app.job_record import record_to_job
    from app.jobs import Job

    job = Job(
        request=AnalysisRequest(1, 1, 2, "hafs", 5.0),
        audio_path=Path("/tmp/x.wav"),
        identity="device:test", priority="normal", over_quota=False,
        status="succeeded",
        result=AnalysisResult(
            model_name="m", is_fake=True, errors=[_error()]),
    )
    restored = record_to_job(job.to_record()).result.errors[0]
    assert restored.alignment_confidence == pytest.approx(0.9)
    assert restored.alignment_uncertain is False
    assert restored.alignment_method == "uthmani_pos"
    # An old record without the alignment keys still rebuilds.
    record = job.to_record()
    for key in ("alignment_confidence", "alignment_uncertain",
                "alignment_method"):
        del record["result"]["errors"][0][key]
    old = record_to_job(record).result.errors[0]
    assert old.alignment_confidence is None
    assert old.alignment_uncertain is False
    assert old.alignment_method is None
