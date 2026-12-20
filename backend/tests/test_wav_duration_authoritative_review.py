# SPDX-License-Identifier: AGPL-3.0-or-later
"""Review (2026-12-20): a .wav the stdlib cannot parse must not
fall back to the client-declared duration — quota and the
max-duration cap would be bought at a declared fraction of a
second for audio a decoder may still read as long."""
import struct


def _corrupt_wav() -> bytes:
    # RIFF/WAVE magic passes matches_magic, but the fmt chunk is
    # truncated garbage the wave module rejects.
    return (
        b"RIFF" + struct.pack("<I", 100) + b"WAVE"
        + b"fmt " + struct.pack("<I", 4) + b"\x01\x00\x01\x00"
        + b"data" + struct.pack("<I", 4) + b"\x00" * 4
    )


def test_corrupt_wav_rejected_despite_declared_duration(
    client, tmp_audio_dir
):
    r = client.post(
        "/v1/analyze",
        files={"file": ("r.wav", _corrupt_wav(), "audio/wav")},
        data={
            "surah": 1, "ayah_start": 1, "ayah_end": 7,
            "riwaya": "hafs", "duration_seconds": 0.1,
        },
        headers={"X-Client-Id": "device-1"},
    )
    assert r.status_code == 422
    assert r.json()["detail"]["code"] == "UNSUPPORTED_AUDIO_FORMAT"
    # The refused recording is deleted, never retained.
    assert list(tmp_audio_dir.iterdir()) == []
