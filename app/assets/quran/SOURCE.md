# Quran text source

- Text: Tanzil Quran Text, Uthmani type, version 1.1 — the Madina Mushaf
  script (Hafs), downloaded 2026-12-18 from the Tanzil Project:
  https://tanzil.net/download/
  (options: uthmani, txt with aya numbers, pause marks, sajdah signs,
  superscript alef, tatweel)
- Metadata (surah names, ayah counts, Meccan/Medinan, revelation order,
  juz and page starts): Tanzil quran-data.xml v1.0,
  https://tanzil.net/res/text/metadata/quran-data.xml
- License: Creative Commons Attribution 3.0 (CC BY 3.0), per the Tanzil
  copyright block. Terms: verbatim copies may be distributed; the text
  must not be changed; the source (Tanzil Project) must be clearly
  indicated with a link to https://tanzil.net so users can track updates;
  the copyright notice must be reproduced in files containing a
  substantial portion of the text.

> Tanzil Quran Text (Uthmani, Version 1.1)
> Copyright (C) 2007-2026 Tanzil Project
> License: Creative Commons Attribution 3.0

`quran.json` in this folder is a verbatim restructuring of that text into
JSON (ayah strings unchanged) produced by `tools/build_quran_data.py`.
Integrity is checked by `tools/verify_quran_data.py`
(114 surahs, 6236 ayahs, 30 juz starts, 604 page starts, sample ayahs).

`surah_index.json` in this folder is a compact metadata-only extract
(surah number, names, type, revelation order, ayah count — no ayah
text, 12,651 bytes) derived mechanically from `quran.json` by
`tools/build_surah_index.py` so startup need not parse the full
mushaf to show a surah name. Same Tanzil source and CC BY 3.0 terms;
the script asserts the metadata counts match the bundled verses.
