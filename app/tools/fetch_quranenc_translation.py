#!/usr/bin/env python3
"""Fetch a QuranEnc translation into assets/translation/<key>.json.

Uses the official QuranEnc.com API (documented at
https://quranenc.com/en): the translation list for title,
publisher description, version and direction, then
GET /api/v1/translation/sura/{key}/{sura} for surahs 1..114.

QuranEnc republication terms (see assets/translation/SOURCE.md):
no modification/addition/deletion, credit publisher and
QuranEnc.com, mention the version, notify notes, update to the
latest version, no inappropriate ads. This script therefore
copies `translation` and `footnotes` verbatim, records the
attribution in the file, and validates 114 surahs / 6236 entries
aligned surah-by-surah with assets/quran/quran.json (Hafs
numbering) before writing anything. Re-run it before each app
release to honour the update-to-latest-version term.

Usage: python3 tools/fetch_quranenc_translation.py indonesian_affairs
"""

import json
import pathlib
import sys
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
API = "https://quranenc.com/api/v1"
USER_AGENT = (
    "IsghaaApp/1.0 (free open-source Quran app; "
    "fetch per QuranEnc republication terms)"
)

# Metadata for editions the official site publishes and the sura
# API serves, but which /translations/list omits (checked
# 2026-12-19: the list held 78 editions, neither Russian one).
# Values copied verbatim from the edition's official browse page
# (title, description, version; language shown as "Ru" there,
# direction ltr as Russian is written left-to-right). The list
# wins whenever it does carry the key, so re-running before a
# release still picks up the latest version metadata.
FALLBACK_METADATA = {
    "russian_rwwad": {
        "title": "Russian Translation - Rowwad Translation Center",
        "description": (
            "Translated by the team of the Rowwad Translation "
            "Center, in cooperation with the Rabwah Dawah "
            "Association, the Islamic Content Service Association "
            "in Languages, and the IslamHouse.com website."
        ),
        "language_iso_code": "ru",
        "direction": "ltr",
        "version": "1.0.1",
    },
}


def get_json(url: str):
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=120) as response:
        return json.loads(response.read())


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    key = sys.argv[1]

    listing = get_json(f"{API}/translations/list")["translations"]
    meta = next((item for item in listing if item["key"] == key), None)
    if meta is None:
        meta = FALLBACK_METADATA.get(key)
        if meta is not None:
            # The fallback version is only as fresh as its last
            # manual check against the browse page; a newer
            # source version would otherwise be misattributed.
            print(
                f"warning: {key} absent from /translations/list; "
                "using fallback metadata — verify title/version "
                f"on https://quranenc.com/en/browse/{key} first"
            )
    if meta is None:
        raise SystemExit(f"translation key not found at QuranEnc: {key}")

    quran = json.loads(
        (ROOT / "assets/quran/quran.json").read_text(encoding="utf-8")
    )
    expected_counts = [len(surah["verses"]) for surah in quran["surahs"]]

    surahs = []
    total = 0
    with_footnotes = 0
    for number in range(1, 115):
        rows = get_json(f"{API}/translation/sura/{key}/{number}")["result"]
        if len(rows) != expected_counts[number - 1]:
            raise SystemExit(
                f"surah {number}: {len(rows)} entries, "
                f"expected {expected_counts[number - 1]}"
            )
        verses = []
        for index, row in enumerate(rows, start=1):
            if int(row["sura"]) != number or int(row["aya"]) != index:
                raise SystemExit(f"sequence break at {number}:{index}")
            if not row["translation"].strip():
                raise SystemExit(f"empty translation at {number}:{index}")
            if row["footnotes"].strip():
                with_footnotes += 1
            verses.append({"t": row["translation"], "f": row["footnotes"]})
        total += len(verses)
        surahs.append({"n": number, "verses": verses})
        time.sleep(0.05)  # be gentle with the free API

    if total != 6236:
        raise SystemExit(f"expected 6236 entries, got {total}")

    payload = {
        "source": {
            "title": meta["title"],
            "publisher": meta["description"],
            "source": "QuranEnc.com",
            "key": key,
            "languageCode": meta["language_iso_code"],
            "direction": meta["direction"],
            "version": meta["version"],
            "url": f"https://quranenc.com/en/browse/{key}",
            "attribution": (
                f"{meta['title']} — Source: QuranEnc.com — "
                f"Version {meta['version']}"
            ),
        },
        "surahs": surahs,
    }
    out = ROOT / f"assets/translation/{key}.json"
    out.write_text(
        json.dumps(payload, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"wrote {out} ({out.stat().st_size} bytes)")
    print(f"114 surahs, {total} entries, {with_footnotes} with footnotes, "
          f"version {meta['version']}")


if __name__ == "__main__":
    main()
