# SPDX-License-Identifier: AGPL-3.0-or-later
"""Minimal Quran metadata needed to validate surah/ayah ranges.

Ayah counts per surah (Hafs numbering), index 0 = surah 1.
Sum is 6236. Source: Tanzil Project Uthmani text v1.1 (CC BY 3.0),
same data bundled in the app (app/assets/quran/quran.json).
Full mushaf text/metadata stays in the app/data layer;
the backend only needs range validation.
"""
from __future__ import annotations

AYAH_COUNTS: tuple[int, ...] = (
    7, 286, 200, 176, 120, 165, 206, 75, 129, 109,  # 1-10
    123, 111, 43, 52, 99, 128, 111, 110, 98, 135,  # 11-20
    112, 78, 118, 64, 77, 227, 93, 88, 69, 60,  # 21-30
    34, 30, 73, 54, 45, 83, 182, 88, 75, 85,  # 31-40
    54, 53, 89, 59, 37, 35, 38, 29, 18, 45,  # 41-50
    60, 49, 62, 55, 78, 96, 29, 22, 24, 13,  # 51-60
    14, 11, 11, 18, 12, 12, 30, 52, 52, 44,  # 61-70
    28, 28, 20, 56, 40, 31, 50, 40, 46, 42,  # 71-80
    29, 19, 36, 25, 22, 17, 19, 26, 30, 20,  # 81-90
    15, 21, 11, 8, 8, 19, 5, 8, 8, 11,  # 91-100
    11, 8, 3, 9, 5, 4, 7, 3, 6, 3,  # 101-110
    5, 4, 5, 6,  # 111-114
)

assert len(AYAH_COUNTS) == 114
assert sum(AYAH_COUNTS) == 6236

# AI correction is Hafs-only for now. Other riwayat get mushaf /
# listening / manual memorisation in the app, never AI correction, so a
# correct riwaya difference is never marked wrong.
HAFS_ALIASES = {"hafs", "hafs_an_asim", "hafs-an-asim", "حفص", "حفص عن عاصم"}


def normalize_riwaya(raw: str) -> str | None:
    """Return "hafs" if the riwaya is supported for AI correction."""
    return "hafs" if raw.strip().lower() in HAFS_ALIASES else None


def validate_range(surah: int, ayah_start: int, ayah_end: int) -> str | None:
    """Return an error code if the range is invalid, else None."""
    if not 1 <= surah <= 114:
        return "INVALID_SURAH"
    if ayah_start < 1 or ayah_end < ayah_start:
        return "INVALID_AYAH_RANGE"
    if ayah_end > AYAH_COUNTS[surah - 1]:
        return "AYAH_OUT_OF_RANGE"
    return None
