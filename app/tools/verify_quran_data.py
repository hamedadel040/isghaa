#!/usr/bin/env python3
"""Verify assets/quran/quran.json integrity.

Checks: 114 surahs, 6236 ayahs, per-surah ayah counts match metadata,
30 juz starts, 604 page starts, and known sample ayahs
(Al-Fatiha 1, Al-Baqara 255, Al-Ikhlas 1-4) after stripping diacritics.
Exits non-zero on any failure.
"""
import json
import re
import sys
import unicodedata
from pathlib import Path

PATH = Path(__file__).resolve().parent.parent / "assets" / "quran" / "quran.json"


def plain(s: str) -> str:
    """Strip diacritics/marks and unify alef forms for sample comparison."""
    s = s.replace("ٰ", "").replace("ـ", "")  # dagger alef, tatweel
    s = "".join(c for c in s if unicodedata.category(c) != "Mn")
    s = re.sub(r"[ٱآأإ]", "ا", s)
    s = s.replace("ى", "ي").replace("ۥ", "").replace("ۦ", "")
    return re.sub(r"\s+", " ", s).strip()


def main() -> int:
    data = json.loads(PATH.read_text(encoding="utf-8"))
    surahs = data["surahs"]
    errors = []

    if len(surahs) != 114:
        errors.append(f"surah count {len(surahs)} != 114")
    total = sum(len(s["verses"]) for s in surahs)
    if total != 6236:
        errors.append(f"ayah count {total} != 6236")
    for s in surahs:
        if len(s["verses"]) != s["ayas"]:
            errors.append(
                f"surah {s['n']}: {len(s['verses'])} verses != ayas {s['ayas']}"
            )
        if any(not v.strip() for v in s["verses"]):
            errors.append(f"surah {s['n']}: empty verse")
    if [s["n"] for s in surahs] != list(range(1, 115)):
        errors.append("surah numbering is not 1..114 in order")
    if len(data["juzStarts"]) != 30:
        errors.append(f"juz starts {len(data['juzStarts'])} != 30")
    if len(data["pageStarts"]) != 604:
        errors.append(f"page starts {len(data['pageStarts'])} != 604")

    def verse(sura: int, aya: int) -> str:
        return plain(surahs[sura - 1]["verses"][aya - 1])

    samples = [
        ((1, 1), "بسم الله الرحمن الرحيم"),
        ((1, 2), "الحمد لله رب العلمين"),  # Uthmani spelling
        ((2, 255), "الحي القيوم"),
        ((112, 1), "قل هو الله احد"),
        ((112, 4), "ولم يكن له كفوا احد"),
        ((114, 6), "من الجنة والناس"),
    ]
    for (sura, aya), expected in samples:
        got = verse(sura, aya)
        if expected not in got:
            errors.append(f"sample {sura}:{aya}: {got!r} lacks {expected!r}")

    if errors:
        print("FAILED:")
        for e in errors:
            print(" -", e)
        return 1
    print(f"OK: 114 surahs, {total} ayahs, 30 juz, 604 pages, "
          f"{len(samples)} sample ayahs verified, "
          f"file {PATH.stat().st_size} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
