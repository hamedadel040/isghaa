# SPDX-License-Identifier: AGPL-3.0-or-later
"""Orphan temp-audio sweep in the shared system temp (review
2026-12-21): without ISGHAA_TMP_DIR the startup sweep never ran,
so a crash orphan recording lingered in the system temp until OS
cleanup. The age-bounded sweep removes only files older than
any live job can be, so a sibling instance's queued audio in
the same shared directory is never deleted under it."""
from __future__ import annotations

import os
import time

from fastapi.testclient import TestClient

from app import main as main_module
from app.config import Settings
from app.main import (
    _orphan_audio_min_age_seconds,
    _sweep_orphan_audio,
    create_app,
)


def _age(path, seconds: float) -> None:
    stamp = time.time() - seconds
    os.utime(path, (stamp, stamp))


def test_age_bounded_sweep_keeps_young_and_unrelated(tmp_path):
    old = tmp_path / "isghaa-deadbeef.wav"
    old.write_bytes(b"old recording")
    _age(old, 10_000)
    young = tmp_path / "isghaa-cafef00d.wav"
    young.write_bytes(b"possibly live recording")
    unrelated = tmp_path / "unrelated.txt"
    unrelated.write_bytes(b"keep")
    _age(unrelated, 10_000)
    directory = tmp_path / "isghaa-planted-dir"
    directory.mkdir()
    _age(directory, 10_000)

    swept = _sweep_orphan_audio(tmp_path, min_age_seconds=3600)

    assert swept == 1
    assert not old.exists()
    assert young.exists()
    assert unrelated.exists()
    assert directory.is_dir()


def test_min_age_covers_spool_queue_and_analysis_ceilings():
    settings = Settings(allow_unauthenticated=True)
    assert _orphan_audio_min_age_seconds(settings) == (
        settings.request_body_timeout_seconds
        + settings.queue_max_wait_seconds
        + settings.analysis_timeout_seconds
        + 300.0
    )


def test_startup_sweeps_old_orphans_in_system_temp_default(
        tmp_path, monkeypatch):
    monkeypatch.setattr(
        main_module.tempfile, "gettempdir", lambda: str(tmp_path))
    old = tmp_path / "isghaa-spool-deadbeef"
    old.write_bytes(b"crashed upload")
    _age(old, 10_000_000)
    young = tmp_path / "isghaa-1234abcd.wav"
    young.write_bytes(b"sibling instance recording")

    settings = Settings(
        allow_unauthenticated=True,
        tmp_dir=None,
        model_warmup=False,
    )
    with TestClient(create_app(settings)) as client:
        assert client.get("/health").status_code == 200
        assert not old.exists()
        assert young.exists()
