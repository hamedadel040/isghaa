# SPDX-License-Identifier: AGPL-3.0-or-later
"""Light tests for scripts/load_test.py (local fake-model load layer).

Deliberately tiny: two short scenarios against a loopback child
server, so CI stays fast. The full graduated run (10/50/100/250)
is the one-command script, not pytest:
``.venv/bin/python scripts/load_test.py`` ->
``docs/load-test-report.md``. Nothing here measures the real model
or production capacity.
"""
import asyncio
import importlib.util
from datetime import datetime, timezone
from pathlib import Path

import pytest

_SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "load_test.py"
_spec = importlib.util.spec_from_file_location("load_test", _SCRIPT)
load_test = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(load_test)


def test_percentile_and_latency_stats():
    assert load_test.percentile([], 50) is None
    assert load_test.percentile([2.0], 95) == 2.0
    values = [float(i) for i in range(1, 101)]
    assert load_test.percentile(values, 50) == pytest.approx(50.5)
    assert load_test.percentile(values, 95) == pytest.approx(95.05)
    stats = load_test.latency_stats(values)
    assert stats["count"] == 100
    assert stats["max_s"] == 100.0
    assert load_test.latency_stats([])["p50_s"] is None


def test_delayed_fake_model_is_labelled_fake(tmp_path):
    with pytest.raises(ValueError):
        load_test.DelayedFakeModel(-1.0)
    model = load_test.DelayedFakeModel(0.01)
    assert model.is_fake is True
    assert "fake" in model.name
    audio = tmp_path / "recitation.wav"
    audio.write_bytes(load_test.make_wav_bytes(1.0))
    from app.model_port import AnalysisRequest

    result = asyncio.run(model.analyze(
        audio,
        AnalysisRequest(surah=1, ayah_start=1, ayah_end=7,
                        riwaya="hafs", duration_seconds=1.0),
    ))
    assert result.is_fake is True
    assert all(e.is_fake for e in result.errors)


def test_tiny_quota_scenario_end_to_end():
    """6 clips, one identity, 3 s quota: 3 normal + 3 low, none
    rejected; all succeed, fake-labelled, audio deleted."""
    result = asyncio.run(load_test.run_scenario(
        name="pytest-quota", n=6, delay_seconds=0.02,
        daily_quota_minutes=0.05, single_identity=True,
    ))
    assert result["accepted"] == 6
    assert result["rejected"] == 0
    assert result["normal_priority"] == 3
    assert result["low_priority"] == 3
    assert result["over_quota"] == 3
    assert result["succeeded"] == 6
    assert result["fake_results_verified"] == 6
    assert result["audio_deleted_verified"] == 6
    assert result["leftover_audio_files"] == []
    assert result["drained"] is True
    assert result["submit_latency"]["p95_s"] is not None
    assert result["e2e_latency"]["p50_s"] is not None

    checks = load_test.check_invariants([result])
    assert all(c["ok"] for c in checks), checks
    report = load_test.render_report(
        [result], checks, command=".venv/bin/python scripts/load_test.py",
        generated_at=datetime.now(timezone.utc),
    )
    # The report must never present fake-model numbers as capacity.
    assert "ليست سعة إنتاج" in report
    assert "is_fake=true" in report


def test_tiny_queue_full_scenario():
    """Waiting capacity 3 + 1 worker + slow fake: excess is an
    explicit 503 QUEUE_FULL, accepted jobs still all succeed."""
    result = asyncio.run(load_test.run_scenario(
        name="pytest-queue-full", n=10, delay_seconds=0.2,
        max_concurrency=1, queue_max_size=3,
    ))
    assert result["accepted"] + result["rejected"] == 10
    assert result["error_code_counts"].get("QUEUE_FULL", 0) > 0
    assert result["queue_full_with_retry_after"] == \
        result["error_code_counts"]["QUEUE_FULL"]
    assert result["succeeded"] == result["accepted"]
    assert result["leftover_audio_files"] == []


def test_tiny_fairness_scenario_flooder_capped_victim_accepted():
    """Fake-delay fairness probe: flooder excess is an explicit
    IDENTITY_QUEUE_LIMIT, the last-arriving victim is accepted
    with a small fair queue position. Fake numbers only."""
    result = asyncio.run(load_test.run_scenario(
        name="fairness-flooder-victim", n=13, delay_seconds=0.2,
        max_concurrency=1, sequential=True,
        identities=["load-flooder"] * 12 + ["load-victim"],
        queue_max_waiting_per_identity=4,
    ))
    flooder = result["by_identity"]["load-flooder"]
    victim = result["by_identity"]["load-victim"]
    assert flooder["error_code_counts"].get(
        "IDENTITY_QUEUE_LIMIT", 0) > 0
    assert victim["accepted"] == 1
    assert max(victim["queue_positions"]) <= 3
    assert result["succeeded"] == result["accepted"]
    assert result["leftover_audio_files"] == []
    checks = load_test.check_invariants([result])
    assert all(c["ok"] for c in checks), checks


def test_tiny_sustained_scenario_paces_submissions():
    """12 submissions paced at 20/s against a fast fake: all
    accepted/succeeded, achieved start rate near target (a burst
    would be far above it), drift recorded."""
    result = asyncio.run(load_test.run_scenario(
        name="pytest-sustained", n=12, delay_seconds=0.01,
        sustained_rate_per_second=20.0,
    ))
    assert result["accepted"] == 12
    assert result["succeeded"] == 12
    assert result["fake_results_verified"] == 12
    assert result["leftover_audio_files"] == []
    achieved = result["sustained_achieved_rate_per_s"]
    assert achieved is not None and 10.0 <= achieved <= 30.0
    assert result["pace_drift"]["count"] == 12
    checks = load_test.check_invariants([result])
    assert all(c["ok"] for c in checks), checks
    with pytest.raises(ValueError):
        asyncio.run(load_test.run_scenario(
            name="bad", n=1, delay_seconds=0.0,
            sustained_rate_per_second=0.0))


def test_check_invariants_flags_broken_results():
    broken = {
        "name": "fast-1", "n": 2, "accepted": 2, "rejected": 0,
        "drained": True, "wall_total_s": 1.0, "succeeded": 1,
        "failed": 1, "fake_results_verified": 0,
        "audio_deleted_verified": 0,
        "leftover_audio_files": ["x.wav"],
        "error_code_counts": {"BOOM": 1},
        "health_sample_errors": 0, "health_samples": 3,
    }
    checks = load_test.check_invariants([broken])
    assert any(not c["ok"] for c in checks)
