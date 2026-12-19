#!/usr/bin/env python3
"""Build assets/riwayat/doori.json + doori.9.ttf from KFGQPC data.

Source: King Fahd Glorious Quran Printing Complex (KFGQPC),
"KFGQPC Doori Uthmanic Data" version 0.09 (2020-12-28) and the
KFGQPC DOORI Uthmanic Script 0.09 font, taken byte-for-byte from
the pinned mirror commit below (the Complex's developer page is
not reachable; see assets/riwayat/SOURCE.md for provenance and
the font EULA terms: free use/copy/distribution, no sale, no
modification). The ayah text is copied verbatim; this script only
restructures the container and validates counts/sequence. It
never edits, adds, or removes any character of the text.
"""

import hashlib
import json
import pathlib
import urllib.request

COMMIT = "281dbbe8eed1370daa5a023b6cd81655cbfd6473"
BASE = (
    "https://raw.githubusercontent.com/thetruetruth/quran-data-kfgqpc/"
    f"{COMMIT}/doori"
)
DATA_URL = f"{BASE}/data/DooriData_v09.json"
FONT_URL = f"{BASE}/font/doori.9.ttf"
# SHA-256 of the upstream files as downloaded 2026-12-19; the build
# refuses different bytes so a changed mirror cannot silently
# change the mushaf text.
DATA_SHA256 = "169b949d6cedd93ddb21728c16057d5ac7faf673ac10e0f213bb5dec1dc90d7d"
FONT_SHA256 = "8a3c14c522ba4ef99d2ece6711ea45c5d7994568d98cf862c448e025592bf746"
EXPECTED_AYAHS = 6217  # Madani-first count for al-Duri in KFGQPC data.

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT_JSON = ROOT / "assets/riwayat/doori.json"
OUT_FONT = ROOT / "assets/riwayat/doori.9.ttf"


def fetch(url: str, expected_sha256: str) -> bytes:
    request = urllib.request.Request(
        url, headers={"User-Agent": "IsghaaApp/1.0 (free open-source Quran app)"}
    )
    with urllib.request.urlopen(request, timeout=120) as response:
        raw = response.read()
    digest = hashlib.sha256(raw).hexdigest()
    if digest != expected_sha256:
        raise SystemExit(f"SHA-256 mismatch for {url}: {digest}")
    return raw


def main() -> None:
    rows = json.loads(fetch(DATA_URL, DATA_SHA256))
    font = fetch(FONT_URL, FONT_SHA256)

    surahs: dict[int, dict] = {}
    for row in rows:
        surah = surahs.setdefault(
            row["sura_no"],
            {
                "n": row["sura_no"],
                "nameAr": row["sura_name_ar"],
                "nameEn": row["sura_name_en"],
                "verses": [],
                "pages": [],
                "jozz": [],
            },
        )
        expected_aya = len(surah["verses"]) + 1
        if row["aya_no"] != expected_aya:
            raise SystemExit(
                f"ayah sequence break at {row['sura_no']}:{row['aya_no']}"
            )
        if not row["aya_text"].strip():
            raise SystemExit(f"empty ayah at {row['sura_no']}:{row['aya_no']}")
        surah["verses"].append(row["aya_text"])
        surah["pages"].append(row["page"])
        surah["jozz"].append(row["jozz"])

    ordered = [surahs[n] for n in sorted(surahs)]
    total = sum(len(s["verses"]) for s in ordered)
    if len(ordered) != 114 or total != EXPECTED_AYAHS:
        raise SystemExit(f"expected 114 surahs/{EXPECTED_AYAHS} ayahs, got "
                         f"{len(ordered)}/{total}")

    payload = {
        "source": {
            "title": "القرآن الكريم برواية الدوري عن أبي عمرو",
            "publisher": "مجمع الملك فهد لطباعة المصحف الشريف (KFGQPC)",
            "key": "doori",
            "version": "0.09",
            "dataDate": "2020-12-28",
            "url": "https://qurancomplex.gov.sa",
            "mirror": "https://github.com/thetruetruth/quran-data-kfgqpc",
            "mirrorCommit": COMMIT,
            "fontFamily": "KFGQPCDoori",
            "fontFile": "doori.9.ttf",
            "attribution": (
                "نص رواية الدوري عن أبي عمرو وخطها: © مجمع الملك فهد "
                "لطباعة المصحف الشريف (KFGQPC)، بيانات الإصدار 0.09، "
                "دون تعديل"
            ),
        },
        "surahs": ordered,
    }
    OUT_JSON.write_text(
        json.dumps(payload, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    OUT_FONT.write_bytes(font)
    print(f"wrote {OUT_JSON} ({OUT_JSON.stat().st_size} bytes, "
          f"sha256 {hashlib.sha256(OUT_JSON.read_bytes()).hexdigest()})")
    print(f"wrote {OUT_FONT} ({len(font)} bytes, sha256 {FONT_SHA256})")
    print(f"114 surahs, {total} ayahs")


if __name__ == "__main__":
    main()
