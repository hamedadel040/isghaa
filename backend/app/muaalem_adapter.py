# SPDX-License-Identifier: AGPL-3.0-or-later
"""Backward-compatible shim.

The real Quran Muaalem integration lives in ``app/muaalem_model.py``
(benchmarked on CPU 2026-12-18; see
``files/muaalem-cpu-benchmark-2026-12-18.md`` in the project root).
This module only re-exports it so older imports keep working.
"""
from __future__ import annotations

from .muaalem_model import MuaalemModelPort, RawMuaalemOutput, map_raw_output

__all__ = ["MuaalemModelPort", "RawMuaalemOutput", "map_raw_output"]
