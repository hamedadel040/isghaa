# SPDX-License-Identifier: AGPL-3.0-or-later
"""Regenerate tests/fixtures/word_count_samples.json.

Samples are copied verbatim from the app's bundled Tanzil Uthmani
text (app/assets/quran/quran.json, CC BY 3.0, see
app/assets/quran/SOURCE.md) — never typed from memory. Expected
words are computed with the shared rule in app/word_alignment.py
(``word_tokens``), the same rule the Flutter side implements in
lib/quran_data.dart. Both test suites read the generated fixture,
so a counting drift on either side fails its own tests.

Run from backend/:  python3 scripts/build_word_count_samples.py
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

BACKEND = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND))

from app.word_alignment import is_word_token, word_tokens  # noqa: E402

QURAN_JSON = BACKEND.parent / "app" / "assets" / "quran" / "quran.json"
FIXTURE = BACKEND / "tests" / "fixtures" / "word_count_samples.json"

# (surah, ayah, features) — chosen for mark coverage, verified below
# against the actual text so a stale label fails regeneration.
SAMPLES = [
    (1, 1, ["tatweel", "dagger_alef", "no_standalone_marks"]),
    (2, 2, ["pause_three_dots_U+06DB", "tatweel", "dagger_alef"]),
    (2, 5, ["pause_U+06D6", "attached_mark", "tatweel", "dagger_alef"]),
    (15, 60, ["pause_U+06D9"]),
    (54, 6, ["pause_U+06D8"]),
    (16, 16, ["pause_U+06DA"]),
    (37, 138, ["pause_U+06D7"]),
    (7, 206, ["sajdah_U+06E9_at_end"]),
    (96, 19, ["sajdah_U+06E9_at_end", "short"]),
    (18, 1, ["pause_U+06DC_at_end", "basmala_merged_in_ayah_text",
             "tatweel", "dagger_alef"]),
    (2, 282, ["longest_ayah", "many_pause_marks", "tatweel",
              "dagger_alef"]),
]


def main() -> None:
    data = json.loads(QURAN_JSON.read_text(encoding="utf-8"))
    surahs = {s["n"]: s for s in data["surahs"]}
    samples = []
    for surah, ayah, features in SAMPLES:
        text = surahs[surah]["verses"][ayah - 1]
        tokens = text.split()
        words = word_tokens(text)
        non_words = [t for t in tokens if not is_word_token(t)]
        # Feature labels must match the copied text.
        if "tatweel" in features:
            assert "\u0640" in text, (surah, ayah)
        if "dagger_alef" in features:
            assert "\u0670" in text, (surah, ayah)
        if any(f.startswith("sajdah") for f in features):
            assert "\u06e9" in non_words, (surah, ayah)
        if any(f.startswith("pause") for f in features):
            assert non_words, (surah, ayah)
        samples.append({
            "surah": surah,
            "ayah": ayah,
            "features": features,
            "text": text,
            "display_token_count": len(tokens),
            "expected_word_count": len(words),
            "expected_words": words,
            "non_word_tokens": non_words,
        })
    fixture = {
        "_comment": (
            "Shared Flutter/backend word-counting samples. Ayah texts "
            "copied verbatim from app/assets/quran/quran.json (Tanzil "
            "Uthmani v1.1, CC BY 3.0, https://tanzil.net; see "
            "app/assets/quran/SOURCE.md) by "
            "backend/scripts/build_word_count_samples.py. Rule: a word "
            "is a whitespace token containing a Unicode letter "
            "(backend str.isalpha / Dart \\p{L}); standalone pause "
            "marks and the sajdah sign are display-only and take no "
            "word_index. Read by backend/tests/"
            "test_word_count_samples.py and app/test/"
            "word_count_samples_test.dart. Note: Tanzil merges the "
            "basmala into ayah 1 text of most surahs (sample 18:1); "
            "indices match the backend only if its reference text "
            "counts the same ayah text."
        ),
        "source": data["source"],
        "samples": samples,
    }
    FIXTURE.parent.mkdir(parents=True, exist_ok=True)
    FIXTURE.write_text(
        json.dumps(fixture, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    for s in samples:
        print(s["surah"], s["ayah"], "tokens", s["display_token_count"],
              "words", s["expected_word_count"],
              "non-words", len(s["non_word_tokens"]))
    print("wrote", FIXTURE)


if __name__ == "__main__":
    main()
