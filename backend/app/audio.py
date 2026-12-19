# SPDX-License-Identifier: AGPL-3.0-or-later
"""Audio upload helpers: allowlist + duration detection.

Duration is authoritative for WAV (parsed server-side with the stdlib).
For other formats the client-declared ``duration_seconds`` is used until
the real model adapter adds server-side decoding (ffmpeg/torchaudio),
at which point duration becomes authoritative for every format.
"""
from __future__ import annotations

import wave
from pathlib import Path

ALLOWED_SUFFIXES = {".wav", ".mp3", ".m4a", ".ogg", ".webm", ".aac", ".flac"}


def wav_duration_seconds(path: Path) -> float | None:
    """Return WAV duration, or None if the file is not a readable WAV."""
    try:
        with wave.open(str(path), "rb") as wav:
            frames = wav.getnframes()
            rate = wav.getframerate()
            if rate <= 0:
                return None
            return frames / float(rate)
    except (wave.Error, EOFError, OSError):
        return None


def matches_magic(suffix: str, head: bytes) -> bool:
    """True if the file header matches the claimed container format.

    The suffix alone is attacker-controlled; without this a renamed
    playlist/script reaches ffmpeg, whose demuxers can follow external
    references (SSRF / local-file reads). Header check + ffmpeg
    protocol whitelist (muaalem_model) close that path.
    """
    if suffix == ".wav":
        return len(head) >= 12 and head[:4] == b"RIFF" and head[8:12] == b"WAVE"
    if suffix == ".flac":
        return head[:4] == b"fLaC"
    if suffix == ".ogg":
        return head[:4] == b"OggS"
    if suffix == ".webm":
        return head[:4] == b"\x1a\x45\xdf\xa3"  # EBML
    if suffix == ".m4a":
        return len(head) >= 12 and head[4:8] == b"ftyp"
    if suffix == ".mp3":
        return head[:3] == b"ID3" or (
            len(head) >= 2 and head[0] == 0xFF and head[1] & 0xE0 == 0xE0
        )
    if suffix == ".aac":  # ADTS sync or ID3-tagged
        return head[:3] == b"ID3" or (
            len(head) >= 2 and head[0] == 0xFF and head[1] & 0xF6 == 0xF0
        )
    return False
