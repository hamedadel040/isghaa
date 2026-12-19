#!/usr/bin/env python3
"""Build assets/quran/surah_index.json from assets/quran/quran.json.

The index carries only the Tanzil surah metadata already bundled in
quran.json (number, names, type, revelation order, ayah count) — no
ayah text — so the home screen can show the last-read surah name
without parsing the full 1.39 MB mushaf at startup. Derived
mechanically, nothing hand-written; same Tanzil CC BY 3.0 terms as
quran.json (see assets/quran/SOURCE.md). Re-run after regenerating
quran.json; the output is deterministic.
"""
import json
from pathlib import Path

APP_DIR = Path(__file__).resolve().parent.parent
SRC = APP_DIR / "assets" / "quran" / "quran.json"
OUT = APP_DIR / "assets" / "quran" / "surah_index.json"
FIELDS = ("n", "name", "tname", "ename", "type", "order", "ayas")


def main() -> None:
    doc = json.loads(SRC.read_text(encoding="utf-8"))
    surahs = []
    for s in doc["surahs"]:
        entry = {k: s[k] for k in FIELDS}
        # Cross-check the metadata count against the actual verses so
        # the index can never silently disagree with the mushaf.
        assert entry["ayas"] == len(s["verses"]), s["n"]
        surahs.append(entry)
    assert [s["n"] for s in surahs] == list(range(1, 115))
    out = {"source": doc["source"], "surahs": surahs}
    OUT.write_text(
        json.dumps(out, ensure_ascii=False, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(f"{OUT}: {OUT.stat().st_size} bytes, {len(surahs)} surahs")


if __name__ == "__main__":
    main()
