# Mushaf font source

- Font: **Amiri Quran** (Regular), version **1.003** — the Quranic
  companion face of the Amiri typeface by Khaled Hosny / Alif Type,
  designed for typesetting Quranic verses.
- Official source: the Amiri project's own GitHub release,
  https://github.com/aliftype/amiri/releases/download/1.003/Amiri-1.003.zip
  (project: https://github.com/aliftype/amiri), downloaded 2026-12-18.
- Files taken verbatim from that release archive, unmodified:
  - `AmiriQuran.ttf` (136,920 bytes,
    SHA-256 `e2a47644762d16bdfb6d33e0d8db8c6ff30beae84150ef5a705316bbd829455c`)
  - `OFL.txt`, the license file shipped in the same archive
    (SHA-256 `72de68e5954f4fdd24702292ef5a32f003ca960ec9330dc86e5eefb5dffb9b22`)
  - Release archive SHA-256:
    `81af0aff7d2086d8af24cea7202f7546130997982534691373485cd96744d05e`
- License: **SIL Open Font License 1.1** (OFL-1.1), per the `OFL.txt`
  in the release: "Copyright 2010-2022 The Amiri Project Authors
  (https://github.com/aliftype/amiri). This Font Software is licensed
  under the SIL Open Font License, Version 1.1." The full license text
  is kept beside the font in `OFL.txt` in this folder and bundled with
  the app. The font may be bundled/embedded and redistributed with
  software under the OFL; it is not covered by the app's AGPLv3 code
  license and must not be sold by itself.
- Use in the app: registered in `pubspec.yaml` as family `AmiriQuran`
  and applied to Quran ayah text only (mushaf page reader, surah
  reader, ayah search results) — not to the general UI.

# Urdu Nastaliq font source

- Font: **Noto Nastaliq Urdu** (Regular), version **3.009** — the
  Noto Project's Nastaliq face for Urdu, so the Urdu translation is
  typeset in Nastaliq rather than a Naskh fallback.
- Official source: the Noto Project's own GitHub release,
  https://github.com/notofonts/nastaliq/releases/download/NotoNastaliqUrdu-v3.009/NotoNastaliqUrdu-v3.009.zip
  (project: https://github.com/notofonts/nastaliq), downloaded
  2026-12-19.
- Files taken verbatim from that release archive, unmodified:
  - `NotoNastaliqUrdu-Regular.ttf` (628,356 bytes, SHA-256
    `f03bb573bb876913dcfdcaf2e2e7ddac0e5baf47c32521d5fd5d450080343754`),
    from `NotoNastaliqUrdu/googlefonts/ttf/` inside the archive.
  - `OFL-NotoNastaliqUrdu.txt` (4,384 bytes, SHA-256
    `e90279e3fb2003c4d54f8685e25274bd7838b1b21c891520d71dbdb1d4a98907`),
    the archive's own `OFL.txt`, renamed only to sit beside Amiri's
    `OFL.txt` without colliding; contents byte-identical.
  - Release archive SHA-256:
    `b73809e595d61c37a3b5db1e40e63b856f447bcb94e501dc2442310844263275`
- License: **SIL Open Font License 1.1** (OFL-1.1), per the license
  file in the release: "Copyright 2022 The Noto Project Authors
  (https://github.com/notofonts/nastaliq). This Font Software is
  licensed under the SIL Open Font License, Version 1.1." The full
  license text is kept beside the font in
  `OFL-NotoNastaliqUrdu.txt` in this folder and bundled with the
  app. The font may be bundled/embedded and redistributed with
  software under the OFL; it is not covered by the app's AGPLv3
  code license and must not be sold by itself.
- Use in the app: registered in `pubspec.yaml` as family
  `NotoNastaliqUrdu` and applied to Urdu translation text only
  (verse text, its footnotes, and the «اردو» edition label in
  `lib/translation_page.dart`, via `TranslationEdition.fontFamily`)
  with a widened line height for Nastaliq's vertical stacking —
  not to the general UI, other editions, or the Latin attribution
  line.

# Bengali font source

- Font: **Noto Sans Bengali** (Regular), version **3.011** — the
  Noto Project's Bengali face, so the Bengali translation is
  typeset in a bundled Bengali font on every platform instead of
  depending on a system Bengali font being installed.
- Official source: the Noto Project's own GitHub release,
  https://github.com/notofonts/bengali/releases/download/NotoSansBengali-v3.011/NotoSansBengali-v3.011.zip
  (project: https://github.com/notofonts/bengali), downloaded
  2026-12-19.
- Files taken verbatim from that release archive, unmodified:
  - `NotoSansBengali-Regular.ttf` (143,072 bytes, SHA-256
    `b55c62ee531e3214da6c0701daecea89a52ba42db7d8206b92e6b51f397a3193`),
    from `NotoSansBengali/hinted/ttf/` inside the archive (the
    release ships no static `googlefonts/ttf` build).
  - `OFL-NotoSansBengali.txt` (4,383 bytes, SHA-256
    `754f0e221aa7d5a915489f3bf1f20fe53ddc35ab2834a4d91656d78f9622de70`),
    the archive's own `OFL.txt`, renamed only to sit beside the
    other fonts' license files without colliding; contents
    byte-identical.
  - Release archive SHA-256:
    `2aca24bf71665e66c32e14862ee58857dd8b8b07b6321ec7c96f3121ad6683b1`
- License: **SIL Open Font License 1.1** (OFL-1.1), per the license
  file in the release: "Copyright 2022 The Noto Project Authors
  (https://github.com/notofonts/bengali). This Font Software is
  licensed under the SIL Open Font License, Version 1.1." The full
  license text is kept beside the font in
  `OFL-NotoSansBengali.txt` in this folder and bundled with the
  app. The font may be bundled/embedded and redistributed with
  software under the OFL; it is not covered by the app's AGPLv3
  code license and must not be sold by itself.
- Coverage note: this build carries the Bengali block plus a few
  punctuation marks only (no Latin letters, comma, parentheses, or
  Arabic), so `TranslationEdition.bengali` keeps a fallback chain
  (system Bengali faces, then Noto Naskh Arabic for Arabic
  snippets in footnotes, then Roboto) for glyphs outside it.
- Use in the app: registered in `pubspec.yaml` as family
  `NotoSansBengali` and applied to Bengali translation text only
  (verse text, its footnotes, and the «বাংলা» edition label in
  `lib/translation_page.dart`, via `TranslationEdition.fontFamily`)
  — not to the general UI, other editions, or the Latin
  attribution line.
