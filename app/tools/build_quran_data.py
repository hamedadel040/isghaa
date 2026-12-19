#!/usr/bin/env python3
"""Build assets/quran/quran.json from the Tanzil Uthmani text + metadata.

Source: Tanzil Project (https://tanzil.net), Uthmani text v1.1,
Creative Commons Attribution 3.0. Ayah text is copied verbatim;
this script only restructures it into JSON. See assets/quran/SOURCE.md.

Usage:
    python3 tools/build_quran_data.py [text_file] [metadata_file]

Without arguments the two source files are downloaded from tanzil.net.
"""
import json
import sys
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

TEXT_URL = (
    "https://tanzil.net/pub/download/index.php?quranType=uthmani"
    "&outType=txt-2&marks=true&sajdah=true&alef=true&tatweel=true&agree=true"
)
META_URL = "https://tanzil.net/res/text/metadata/quran-data.xml"

APP_DIR = Path(__file__).resolve().parent.parent
OUT = APP_DIR / "assets" / "quran" / "quran.json"


def load(arg_index: int, url: str) -> bytes:
    if len(sys.argv) > arg_index:
        return Path(sys.argv[arg_index]).read_bytes()
    req = urllib.request.Request(url, headers={"User-Agent": "IsghaaApp/1.0"})
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read()


def main() -> None:
    text = load(1, TEXT_URL).decode("utf-8")
    meta = ET.fromstring(load(2, META_URL).decode("utf-8"))

    verses: dict[int, list[str]] = {}
    for line in text.splitlines():
        if not line or line.startswith("#"):
            continue
        sura, _aya, body = line.split("|", 2)
        verses.setdefault(int(sura), []).append(body)

    surahs = []
    for el in meta.iter("sura"):
        n = int(el.get("index"))
        surahs.append(
            {
                "n": n,
                "name": el.get("name"),
                "tname": el.get("tname"),
                "ename": el.get("ename"),
                "type": el.get("type"),  # Meccan / Medinan
                "order": int(el.get("order")),
                "ayas": int(el.get("ayas")),
                "verses": verses[n],
            }
        )

    def starts(tag: str) -> list[list[int]]:
        return [
            [int(el.get("sura")), int(el.get("aya"))]
            for el in sorted(meta.iter(tag), key=lambda e: int(e.get("index")))
        ]

    data = {
        "source": "Tanzil Project (tanzil.net), Uthmani text v1.1, CC BY 3.0",
        "surahs": surahs,
        "juzStarts": starts("juz"),
        "pageStarts": starts("page"),
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(
        json.dumps(data, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    total = sum(len(s["verses"]) for s in surahs)
    print(f"wrote {OUT} ({OUT.stat().st_size} bytes)")
    print(f"surahs={len(surahs)} ayahs={total} "
          f"juz={len(data['juzStarts'])} pages={len(data['pageStarts'])}")


if __name__ == "__main__":
    main()
