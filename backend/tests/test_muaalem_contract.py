# SPDX-License-Identifier: AGPL-3.0-or-later
"""Contract tests for the real-model adapter — no heavy model needed.

A stub runner stands in for torch/quran-muaalem/quran-transcript, so
CI never downloads weights or installs requirements-model.txt. These
tests verify the mapping to the existing error contract, the QML AI
advisory, honest ayah attribution, and that importing the adapter
does not import torch.
"""
import asyncio
import subprocess
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from app.model_port import AnalysisRequest
from app.muaalem_model import (
    MuaalemModelPort,
    RawMuaalemOutput,
    map_raw_output,
)

from tests.conftest import make_wav_bytes, post_analyze, wait_for_job

REQUEST = AnalysisRequest(
    surah=1, ayah_start=1, ayah_end=1, riwaya="hafs", duration_seconds=5.0
)

STUB_ERRORS = [
    {
        "error_type": "tajweed",
        "speech_error_type": "replace",
        "expected_ph": "ۦۦۦۦ",
        "preditected_ph": "ۦۦ",
        "ref_tajweed_rules": [
            {"name": {"ar": "المد المتصل", "en": "Connected Madd"}}
        ],
    },
    {
        "error_type": "normal",
        "speech_error_type": "delete",
        "expected_ph": "ب",
        "preditected_ph": "",
    },
    {
        "error_type": "tashkeel",
        "speech_error_type": "insert",
        "expected_ph": "",
        "preditected_ph": "َ",
    },
]


def stub_runner(audio_path, request):
    assert Path(audio_path).exists()
    return RawMuaalemOutput(
        predicted_phonemes="بسم",
        reference_phonemes="بسم",
        errors=list(STUB_ERRORS),
        sifat_count=3,
    )


def test_map_raw_output_contract():
    result = map_raw_output(stub_runner(Path(__file__), REQUEST), REQUEST)
    assert result.is_fake is False
    assert result.model_name == "obadx/muaalem-model-v3_2"
    assert len(result.errors) == 3

    tajweed, deleted, tashkeel = result.errors
    assert (tajweed.type, tajweed.severity, tajweed.ayah) == ("tajweed", "low", 1)
    assert "المد المتصل" in tajweed.message_ar
    assert "Connected Madd" in tajweed.message_en
    assert (deleted.type, deleted.severity) == ("normal", "high")
    assert (tashkeel.type, tashkeel.severity) == ("tashkeel", "medium")
    # The library category alone ("tajweed") cannot link a lesson in
    # the app; the rule name maps onto the app's lesson code, while
    # non-tajweed errors carry no lesson code.
    assert tajweed.tajweed_codes == ("madd_muttasil",)
    assert deleted.tajweed_codes == ()
    assert tashkeel.tajweed_codes == ()
    assert all(e.is_fake is False and e.word_index is None for e in result.errors)

    joined = "\n".join(result.warnings)
    assert "AI_ADVISORY_AR" in joined and "AI_ADVISORY_EN" in joined
    # Raw phoneme strings never ride in warnings (stored + shown);
    # only coverage counts do.
    assert "PREDICTED_PHONEMES" not in joined
    assert "REFERENCE_PHONEMES" not in joined
    # Single-ayah request: no attribution caveat needed.
    assert "AYAH_ATTRIBUTION" not in joined


def test_map_raw_output_multi_ayah_attribution_is_honest():
    request = AnalysisRequest(1, 1, 7, "hafs", 20.0)
    raw = RawMuaalemOutput(errors=[dict(STUB_ERRORS[0])])
    result = map_raw_output(raw, request)
    assert result.errors[0].ayah == 1
    assert any("AYAH_ATTRIBUTION" in w for w in result.warnings)


def test_map_raw_output_ambiguous_rule_gets_no_lesson_code():
    # "إدغام كامل" spans several app lessons; guessing one would teach
    # the wrong rule. Known rules alongside it still map, deduped.
    raw = RawMuaalemOutput(errors=[{
        "error_type": "tajweed",
        "speech_error_type": "replace",
        "expected_ph": "ن",
        "preditected_ph": "م",
        "ref_tajweed_rules": [
            {"name": {"ar": "إدغام كامل", "en": "Full Merging"}},
            {"name": {"ar": "إخفاء حقيقي", "en": "Ikhfaa Haqiqy"}},
        ],
        "missing_tajweed_rules": [
            {"name": {"ar": "إخفاء حقيقي", "en": "Ikhfaa Haqiqy"}},
        ],
    }])
    result = map_raw_output(raw, REQUEST)
    assert result.errors[0].tajweed_codes == ("nun_ikhfa",)


def test_map_raw_output_no_errors():
    result = map_raw_output(RawMuaalemOutput(), REQUEST)
    assert result.errors == []
    assert result.is_fake is False


def test_port_with_stub_runner_end_to_end(tmp_audio_dir):
    model = MuaalemModelPort(runner=stub_runner)
    assert model.is_fake is False
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True, model_backend="muaalem")
    with TestClient(create_app(settings, model=model)) as client:
        health = client.get("/health").json()
        assert health["is_fake_model"] is False
        assert health["model_name"] == "obadx/muaalem-model-v3_2"

        response = post_analyze(client, seconds=2.0)
        assert response.status_code == 202
        job = wait_for_job(client, response.json()["job_id"])
        assert job["status"] == "succeeded", job
        assert job["audio_deleted"] is True
        assert job["result"]["is_fake"] is False
        assert len(job["result"]["errors"]) == 3
        assert all(e["is_fake"] is False for e in job["result"]["errors"])
        assert job["result"]["errors"][0]["tajweed_codes"] == ["madd_muttasil"]
        assert job["result"]["errors"][1]["tajweed_codes"] == []


def test_port_requires_model_path_without_runner():
    with pytest.raises(ValueError, match="ISGHAA_MODEL_PATH"):
        MuaalemModelPort()


def test_adapter_import_does_not_import_torch():
    code = (
        "import sys; import app.muaalem_model; "
        "assert 'torch' not in sys.modules, 'torch imported at module load'; "
        "print('ok')"
    )
    proc = subprocess.run(
        [sys.executable, "-c", code],
        cwd=Path(__file__).resolve().parent.parent,
        capture_output=True,
        text=True,
    )
    assert proc.returncode == 0, proc.stderr
    assert "ok" in proc.stdout


def test_analyze_runs_runner_off_event_loop(tmp_path):
    audio = tmp_path / "a.wav"
    audio.write_bytes(make_wav_bytes(1.0))
    model = MuaalemModelPort(runner=stub_runner)
    result = asyncio.run(model.analyze(audio, REQUEST))
    assert result.is_fake is False
    assert len(result.errors) == 3
