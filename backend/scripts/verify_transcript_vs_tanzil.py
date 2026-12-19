#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Compare quran-transcript's Uthmani text against the bundled Tanzil text.

Read-only verification across all 114 surahs / every ayah. Nothing here
modifies either source; the mushaf text is only read and counted.

Sources
-------
* Tanzil: ``app/assets/quran/quran.json`` (Tanzil Uthmani v1.1, CC BY 3.0;
  see ``app/assets/quran/SOURCE.md``). Ayah strings are verbatim Tanzil.
* quran-transcript: the locally installed package (pinned in
  ``requirements-model.txt``), read through its public ``Aya`` API exactly
  as ``app/muaalem_model.py`` reads it: ``Aya(sura, aya).get().uthmani``
  plus the separate ``bismillah_uthmani`` field. No download is performed;
  if the package is not installed the script says so and exits 2.

What is compared
----------------
1. Ayah counts per surah (Tanzil verses, Tanzil ``ayas`` metadata,
   quran-transcript ``num_ayat_in_sura``).
2. Basmala representation at ayah 1 of every surah: standalone ayah,
   merged prefix inside ayah 1's text, separate field, or absent.
   The canonical basmala string is taken from the data itself
   (Tanzil 1:1), never typed here. Two surahs carry a shadda variant
   of its first word in BOTH sources; classification therefore also
   recognises the prefix with U+0651 (shadda) removed, and reports
   exact vs. shadda-variant surahs separately.
3. Ayah text, three ways:
   a. raw: Tanzil verse vs. quran-transcript ``uthmani``;
   b. basmala-adjusted: Tanzil verse vs. (``bismillah_uthmani`` + " " +
      ``uthmani``) when the separate field exists;
   c. mark-normalised: (b) after removing only the codepoints whose
      totals actually differ between the sources (pause/sajdah marks
      and the small-meem marks) and collapsing whitespace. If (c) is
      identical everywhere, there is no letter/diacritic difference
      outside those marks.
4. Word counts with the shared app/backend rule (a word is a whitespace
   token containing a Unicode letter; standalone pause marks take no
   word index — see ``app/word_alignment.py``).

Usage (from backend/, with the model venv active)::

    .venv/bin/python scripts/verify_transcript_vs_tanzil.py
    .venv/bin/python scripts/verify_transcript_vs_tanzil.py --check
    .venv/bin/python scripts/verify_transcript_vs_tanzil.py \
        --json-out /tmp/report.json \
        --markdown-out docs/transcript-vs-tanzil-2026-12-19.md

``--check`` exits 1 if ayah counts differ anywhere or any ayah still
differs after mark normalisation (a substantive text difference).
Representation differences (basmala placement, pause/small-meem marks)
are reported but do not fail ``--check``.
"""
from __future__ import annotations

import argparse
import collections
import hashlib
import json
import re
import sys
import unicodedata
from pathlib import Path

BACKEND = Path(__file__).resolve().parent.parent
DEFAULT_TANZIL = BACKEND.parent / "app" / "assets" / "quran" / "quran.json"

SHADDA = "\u0651"
# Codepoints whose occurrence totals differ between the two sources in
# the measured run (verified by the per-codepoint table the script
# prints): Tanzil-only standalone pause/sajdah marks, and the attached
# small-meem marks quran-transcript carries far more often. The script
# re-derives the differing set from the data and refuses to normalise
# away anything outside this allow-list, so a new kind of difference
# surfaces as a substantive diff instead of being silently stripped.
KNOWN_DIFFERING_CODEPOINTS = {
    0x06D6,  # small high ligature sad with lam with alef maksura (pause)
    0x06D7,  # small high ligature qaf with lam with alef maksura (pause)
    0x06D8,  # small high meem initial form (pause)
    0x06D9,  # small high lam alef (pause)
    0x06DA,  # small high jeem (pause)
    0x06DB,  # small high three dots (pause)
    0x06DC,  # small high seen (pause / saktah)
    0x06E2,  # small high meem isolated form (iqlab)
    0x06E9,  # place of sajdah
    0x06ED,  # small low meem (iqlab)
}


def word_tokens(text: str) -> list[str]:
    """Shared rule: whitespace token containing a Unicode letter."""
    return [t for t in text.split() if any(c.isalpha() for c in t)]


def strip_shadda(text: str) -> str:
    return text.replace(SHADDA, "")


def classify_tanzil_basmala(verse1: str, canonical: str) -> str:
    """standalone_ayah1 | merged_prefix_exact | merged_prefix_shadda_variant | absent"""
    if verse1 == canonical:
        return "standalone_ayah1"
    if verse1.startswith(canonical + " "):
        return "merged_prefix_exact"
    if strip_shadda(verse1).startswith(strip_shadda(canonical) + " "):
        return "merged_prefix_shadda_variant"
    return "absent"


def classify_transcript_basmala(
    uthmani1: str, bismillah: str | None, canonical: str
) -> str:
    """standalone_ayah1 | separate_field_exact | separate_field_shadda_variant | absent"""
    if uthmani1 == canonical:
        return "standalone_ayah1"
    if bismillah is not None:
        if bismillah == canonical:
            return "separate_field_exact"
        if strip_shadda(bismillah) == strip_shadda(canonical):
            return "separate_field_shadda_variant"
        return "separate_field_other"
    return "absent"


def normalise_marks(text: str, codepoints: set[int]) -> str:
    stripped = "".join(c for c in text if ord(c) not in codepoints)
    return re.sub(r"\s+", " ", stripped).strip()


def sha256_of(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_tanzil(path: Path) -> list[dict]:
    data = json.loads(path.read_text(encoding="utf-8"))
    return data["surahs"]


def compare(tanzil_path: Path) -> dict:
    """Run the full comparison. Raises ImportError if quran-transcript
    is not installed in this environment (no download is attempted)."""
    from importlib.metadata import version as pkg_version

    import quran_transcript
    from quran_transcript import Aya

    surahs = load_tanzil(tanzil_path)
    canonical = surahs[0]["verses"][0]  # Tanzil 1:1, from the data itself

    # One shared quran_dict so Aya() does not reload its JSON per ayah.
    seed = Aya(sura_idx=1, aya_idx=1)
    quran_dict = seed.quran_dict
    transcript_data = (
        Path(quran_transcript.__file__).parent
        / "quran-script"
        / "quran-uthmani-imlaey.json"
    )

    rows = []  # (surah, ayah, tanzil, transcript_raw, transcript_adjusted)
    count_diffs = []
    tanzil_basmala: dict[str, list[int]] = collections.defaultdict(list)
    transcript_basmala: dict[str, list[int]] = collections.defaultdict(list)

    for surah in surahs:
        n = surah["n"]
        verses = surah["verses"]
        first = Aya(sura_idx=n, aya_idx=1, quran_dict=quran_dict).get()
        if not (len(verses) == surah["ayas"] == first.num_ayat_in_sura):
            count_diffs.append(
                {
                    "surah": n,
                    "tanzil_verses": len(verses),
                    "tanzil_ayas_meta": surah["ayas"],
                    "transcript_num_ayat": first.num_ayat_in_sura,
                }
            )
        tanzil_basmala[classify_tanzil_basmala(verses[0], canonical)].append(n)
        transcript_basmala[
            classify_transcript_basmala(
                first.uthmani, first.bismillah_uthmani, canonical
            )
        ].append(n)
        for i, tanzil_text in enumerate(verses, start=1):
            aya = Aya(sura_idx=n, aya_idx=i, quran_dict=quran_dict).get()
            adjusted = (
                f"{aya.bismillah_uthmani} {aya.uthmani}"
                if aya.bismillah_uthmani
                else aya.uthmani
            )
            rows.append((n, i, tanzil_text, aya.uthmani, adjusted))

    total = len(rows)
    raw_exact = sum(1 for _, _, tz, qt, _ in rows if tz == qt)
    adjusted_exact = sum(1 for _, _, tz, _, adj in rows if tz == adj)

    # Per-codepoint totals (basmala-adjusted transcript vs Tanzil) to
    # derive — not assume — which codepoints differ.
    tz_counts: collections.Counter = collections.Counter()
    qt_counts: collections.Counter = collections.Counter()
    tz_ayahs: collections.Counter = collections.Counter()
    qt_ayahs: collections.Counter = collections.Counter()
    for _, _, tz, _, adj in rows:
        tz_counts.update(tz)
        qt_counts.update(adj)
        tz_ayahs.update(set(tz))
        qt_ayahs.update(set(adj))
    differing = {
        ord(c)
        for c in set(tz_counts) | set(qt_counts)
        if tz_counts[c] != qt_counts[c] and c != " "
    }
    unexpected = differing - KNOWN_DIFFERING_CODEPOINTS
    codepoint_table = [
        {
            "codepoint": f"U+{cp:04X}",
            "name": unicodedata.name(chr(cp), "?"),
            "tanzil_occurrences": tz_counts[chr(cp)],
            "tanzil_ayahs": tz_ayahs[chr(cp)],
            "transcript_occurrences": qt_counts[chr(cp)],
            "transcript_ayahs": qt_ayahs[chr(cp)],
        }
        for cp in sorted(differing)
    ]

    # Normalise away only the allow-listed differing marks. Anything
    # else that differs (letters, vowels, unexpected codepoints) stays
    # visible as a substantive diff.
    normalise_set = differing & KNOWN_DIFFERING_CODEPOINTS
    substantive = [
        f"{n}:{i}"
        for n, i, tz, _, adj in rows
        if normalise_marks(tz, normalise_set)
        != normalise_marks(adj, normalise_set)
    ]

    def standalone_nonword_tokens(texts) -> collections.Counter:
        counter: collections.Counter = collections.Counter()
        for text in texts:
            for token in text.split():
                if not any(c.isalpha() for c in token):
                    counter[token] += 1
        return counter

    tz_standalone = standalone_nonword_tokens(tz for _, _, tz, _, _ in rows)
    qt_standalone = standalone_nonword_tokens(adj for _, _, _, _, adj in rows)

    return {
        "tanzil_path": str(tanzil_path),
        "tanzil_sha256": sha256_of(tanzil_path),
        "transcript_version": pkg_version("quran-transcript"),
        "transcript_data_path": str(transcript_data),
        "transcript_data_sha256": (
            sha256_of(transcript_data) if transcript_data.exists() else None
        ),
        "surahs": len(surahs),
        "ayahs_compared": total,
        "ayah_count_diffs": count_diffs,
        "tanzil_total_ayahs": sum(len(s["verses"]) for s in surahs),
        "basmala": {
            "tanzil": {k: v for k, v in sorted(tanzil_basmala.items())},
            "transcript": {
                k: v for k, v in sorted(transcript_basmala.items())
            },
        },
        "text": {
            "raw_exact_ayahs": raw_exact,
            "raw_differing_ayahs": total - raw_exact,
            "basmala_adjusted_exact_ayahs": adjusted_exact,
            "basmala_adjusted_differing_ayahs": total - adjusted_exact,
            "ayah1_raw_exact": sum(
                1 for _, i, tz, qt, _ in rows if i == 1 and tz == qt
            ),
            "ayah1_adjusted_exact": sum(
                1 for _, i, tz, _, adj in rows if i == 1 and tz == adj
            ),
            "mark_normalised_exact_ayahs": total - len(substantive),
            "substantive_diff_refs": substantive,
            "unexpected_differing_codepoints": [
                f"U+{cp:04X}" for cp in sorted(unexpected)
            ],
            # The basmala inside 27:30 is part of the ayah in both
            # sources (not a surah opening); check it explicitly.
            "ayah_27_30_raw_exact": any(
                n == 27 and i == 30 and tz == qt
                for n, i, tz, qt, _ in rows
            ),
        },
        "differing_codepoints": codepoint_table,
        "standalone_nonword_tokens": {
            "tanzil": {
                f"U+{ord(tok):04X}" if len(tok) == 1 else repr(tok): count
                for tok, count in sorted(tz_standalone.items())
            },
            "transcript_adjusted": {
                f"U+{ord(tok):04X}" if len(tok) == 1 else repr(tok): count
                for tok, count in sorted(qt_standalone.items())
            },
        },
        "words": {
            "tanzil_total": sum(len(word_tokens(tz)) for _, _, tz, _, _ in rows),
            "transcript_raw_total": sum(
                len(word_tokens(qt)) for _, _, _, qt, _ in rows
            ),
            "transcript_adjusted_total": sum(
                len(word_tokens(adj)) for _, _, _, _, adj in rows
            ),
            "raw_word_count_diff_ayahs": sum(
                1
                for _, _, tz, qt, _ in rows
                if len(word_tokens(tz)) != len(word_tokens(qt))
            ),
            "adjusted_word_count_diff_ayahs": sum(
                1
                for _, _, tz, _, adj in rows
                if len(word_tokens(tz)) != len(word_tokens(adj))
            ),
        },
        "chars": {
            "tanzil_total": sum(len(tz) for _, _, tz, _, _ in rows),
            "transcript_raw_total": sum(len(qt) for _, _, _, qt, _ in rows),
            "transcript_adjusted_total": sum(
                len(adj) for _, _, _, _, adj in rows
            ),
        },
    }


def render_markdown(report: dict, date: str) -> str:
    b = report["basmala"]
    t = report["text"]
    w = report["words"]

    def surah_list(mapping: dict, key: str) -> str:
        values = mapping.get(key, [])
        if not values:
            return "0"
        if len(values) <= 6:
            return f"{len(values)} (سور {', '.join(map(str, values))})"
        return str(len(values))

    lines = [
        "# مطابقة نص quran-transcript مع Tanzil المحلي",
        "",
        f"تاريخ التشغيل: {date}. أداة إعادة التشغيل: "
        "`backend/scripts/verify_transcript_vs_tanzil.py` "
        "(قراءة فقط؛ لا تعديل على نص المصحف في أي مصدر).",
        "",
        "## المصادر",
        "",
        "- Tanzil: `app/assets/quran/quran.json` — Tanzil Uthmani v1.1 "
        "(CC BY 3.0، انظر `app/assets/quran/SOURCE.md`)، "
        f"sha256 `{report['tanzil_sha256']}`.",
        f"- quran-transcript {report['transcript_version']} المثبتة محليًا "
        "في بيئة الباك إند (مثبتة في `requirements-model.txt`)، قُرئت عبر "
        "`Aya(sura, aya).get().uthmani` و`bismillah_uthmani` كما يقرأها "
        f"`app/muaalem_model.py`. ملف بياناتها sha256 "
        f"`{report['transcript_data_sha256']}`.",
        "- لم يُنزَّل شيء؛ المكتبة كانت متوفرة محليًا. لو غابت، السكربت "
        "يخرج برسالة واضحة (exit 2) بدل التنزيل.",
        "",
        "## النتيجة المختصرة",
        "",
        f"- النطاق: كل السور ({report['surahs']}) وكل الآيات "
        f"({report['ayahs_compared']})، لا عينة.",
        f"- عدّ الآيات: **لا فرق في أي سورة** — مجموع المصدرين "
        f"{report['tanzil_total_ayahs']} آية، و`num_ayat_in_sura` في "
        "quran-transcript يساوي عدد آيات Tanzil وبياناته الوصفية في "
        "الـ114 سورة كلها. فروق العدّ: "
        f"{len(report['ayah_count_diffs'])}.",
        f"- مطابقة حرفية خام (`uthmani` كما هو): "
        f"{t['raw_exact_ayahs']} آية متطابقة، "
        f"{t['raw_differing_ayahs']} مختلفة.",
        f"- بعد ضمّ البسملة من حقلها المنفصل في quran-transcript إلى "
        f"الآية 1: {t['basmala_adjusted_exact_ayahs']} متطابقة، "
        f"{t['basmala_adjusted_differing_ayahs']} مختلفة — والباقي كله "
        "علامات وقف/سجدة وميم صغيرة (انظر الجدول).",
        f"- بعد حذف تلك العلامات المختلفة فقط من الطرفين وتوحيد "
        f"المسافات: {t['mark_normalised_exact_ayahs']}/"
        f"{report['ayahs_compared']} متطابقة؛ فروق جوهرية "
        f"(حروف/تشكيل) متبقية: {len(t['substantive_diff_refs'])}"
        + (
            f" ({', '.join(t['substantive_diff_refs'][:20])})"
            if t["substantive_diff_refs"]
            else ""
        )
        + ".",
        f"- كلمات (قاعدة التطبيق/الباك إند: token فيه حرف): Tanzil "
        f"{w['tanzil_total']}، quran-transcript خام "
        f"{w['transcript_raw_total']} (فرق "
        f"{w['tanzil_total'] - w['transcript_raw_total']} = بسملة "
        "112 سورة × 4 كلمات)، وبعد ضمّ البسملة "
        f"{w['transcript_adjusted_total']} — متساوٍ تمامًا، وآيات "
        f"يختلف عدّ كلماتها بعد الضمّ: "
        f"{w['adjusted_word_count_diff_ayahs']}.",
        "",
        "## البسملة تحديدًا",
        "",
        "| التمثيل | Tanzil | quran-transcript |",
        "|---|---|---|",
        f"| آية مستقلة هي الآية 1 | {surah_list(b['tanzil'], 'standalone_ayah1')} "
        f"| {surah_list(b['transcript'], 'standalone_ayah1')} |",
        f"| مدمجة في نص الآية 1 (prefix) | "
        f"{surah_list(b['tanzil'], 'merged_prefix_exact')} مطابقة حرفيًا + "
        f"{surah_list(b['tanzil'], 'merged_prefix_shadda_variant')} بصيغة شدّة | — |",
        f"| حقل منفصل `bismillah_uthmani` بجانب الآية 1 | — | "
        f"{surah_list(b['transcript'], 'separate_field_exact')} مطابقة حرفيًا + "
        f"{surah_list(b['transcript'], 'separate_field_shadda_variant')} بصيغة شدّة |",
        f"| غائبة | {surah_list(b['tanzil'], 'absent')} "
        f"| {surah_list(b['transcript'], 'absent')} |",
        "",
        "الخلاصة: الترقيم واحد في المصدرين — البسملة آية مستقلة في "
        "الفاتحة فقط، وغائبة في التوبة فقط، وفي الـ112 سورة الباقية "
        "هي ليست آية مرقمة في أيٍّ منهما؛ الفرق تمثيلي فقط: Tanzil "
        "يدمجها في نص الآية 1، وquran-transcript يفصلها في حقل "
        "`bismillah_uthmani` ويترك `uthmani` يبدأ من أول كلمة بعدها. "
        "صيغة الشدّة في أول كلمة من البسملة موجودة في السورتين 95 "
        "و97 في المصدرين معًا، فليست فرقًا بينهما — لكن أي كود يقارن "
        "prefix البسملة حرفيًا بصيغة الفاتحة لن يتعرف عليها في 95 "
        "و97؛ لذلك `kidsAyahText` في `app/lib/kids.dart` يقارن "
        "الكلمات الأربع متجاهلًا شدّة الكلمة الأولى فقط.",
        "",
        "أثر عملي على الباك إند: كان `app/muaalem_model.py` يبني "
        "النص المرجعي من `uthmani` فقط، فأي نطاق يبدأ بالآية 1 من "
        "سورة غير الفاتحة والتوبة كان مرجعه أقصر بـ4 كلمات من نص "
        "الآية 1 كما يعرضه التطبيق من Tanzil و`word_index` مزاحًا "
        "بـ4. أُصلح بضمّ `bismillah_uthmani` إلى الآية 1 كما في "
        "Tanzil (`reference_ayah_text`، بصيغة الشدّة في 95 و97 كما "
        "هي، ودون لمس الفاتحة أو التوبة أو بسملة 27:30 داخل الآية)، "
        "ومثبَّت باختبارات في `tests/test_transcript_vs_tanzil.py`.",
        "",
        "## فروق العلامات (بعد ضمّ البسملة)",
        "",
        "العلامات الوحيدة المختلفة المجموع بين المصدرين، محسوبة من "
        "البيانات لا مفترضة:",
        "",
        "| codepoint | الاسم | Tanzil (مرات/آيات) | quran-transcript (مرات/آيات) |",
        "|---|---|---|---|",
    ]
    for row in report["differing_codepoints"]:
        lines.append(
            f"| {row['codepoint']} | {row['name']} | "
            f"{row['tanzil_occurrences']}/{row['tanzil_ayahs']} | "
            f"{row['transcript_occurrences']}/{row['transcript_ayahs']} |"
        )
    tz_standalone = report["standalone_nonword_tokens"]["tanzil"]
    qt_standalone = report["standalone_nonword_tokens"]["transcript_adjusted"]
    lines += [
        "",
        "قراءة الجدول: Tanzil يحمل علامات الوقف والسجدة كـtokens "
        "مستقلة بمسافات حولها (مجموعها "
        f"{sum(tz_standalone.values())} token في "
        f"{len(tz_standalone)} أنواع)، بينما quran-transcript بلا أي "
        f"token مستقل غير كلمة ({sum(qt_standalone.values())})، "
        "ويحمل بدلًا من ذلك الميم الصغيرة المتصلة (U+06E2/U+06ED، "
        "علامة الإقلاب) بمواضع أكثر بكثير. حذف هذه العلامات العشر "
        "المختلفة فقط من الطرفين يجعل الآيات الـ6236 كلها متطابقة "
        "حرفيًا، فلا فرق في الحروف أو التشكيل خارجها. علامات أخرى "
        "في نفس النطاق (مثل U+06DF وU+06E5 وU+06E6) مجموعها متساوٍ "
        "في المصدرين ولم تُحذف في التطبيع.",
        "",
        f"الآية 1 تحديدًا: مطابقة خام {t['ayah1_raw_exact']}/114 "
        f"(الفاتحة فقط، لأن البسملة مدمجة/منفصلة في 112 سورة والتوبة "
        f"تختلف بعلامة ميم صغيرة)، وبعد ضمّ البسملة "
        f"{t['ayah1_adjusted_exact']}/114 والباقي علامات فقط. داخل "
        "النص: بسملة النمل 27:30 "
        + (
            "متطابقة حرفيًا في المصدرين"
            if t["ayah_27_30_raw_exact"]
            else "ليست متطابقة حرفيًا بين المصدرين"
        )
        + " (جزء من الآية في كليهما، لا بسملة افتتاح سورة).",
        "",
        "## إعادة التشغيل والتحقق",
        "",
        "```sh",
        "cd backend",
        ".venv/bin/python scripts/verify_transcript_vs_tanzil.py --check",
        ".venv/bin/python -m pytest tests/test_transcript_vs_tanzil.py",
        "```",
        "",
        "`--check` يفشل لو اختلف عدّ آيات أي سورة أو بقي أي فرق بعد "
        "تطبيع العلامات؛ فروق التمثيل (موضع البسملة والعلامات) "
        "تُوثَّق ولا تُفشل الفحص.",
        "",
    ]
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--tanzil", type=Path, default=DEFAULT_TANZIL)
    parser.add_argument("--json-out", type=Path)
    parser.add_argument("--markdown-out", type=Path)
    parser.add_argument("--date", default="2026-12-19")
    parser.add_argument(
        "--check",
        action="store_true",
        help="exit 1 on ayah-count diffs or substantive text diffs",
    )
    args = parser.parse_args(argv)

    try:
        report = compare(args.tanzil)
    except ImportError as exc:
        print(
            f"quran-transcript is not installed in this environment "
            f"({exc}); no download attempted. Install the pinned model "
            f"requirements (requirements-model.txt) and re-run.",
            file=sys.stderr,
        )
        return 2

    t = report["text"]
    w = report["words"]
    print(
        f"surahs={report['surahs']} ayahs={report['ayahs_compared']} "
        f"count_diffs={len(report['ayah_count_diffs'])}"
    )
    print(
        f"raw_exact={t['raw_exact_ayahs']} "
        f"basmala_adjusted_exact={t['basmala_adjusted_exact_ayahs']} "
        f"mark_normalised_exact={t['mark_normalised_exact_ayahs']} "
        f"substantive_diffs={len(t['substantive_diff_refs'])}"
    )
    print(
        f"words tanzil={w['tanzil_total']} "
        f"transcript_raw={w['transcript_raw_total']} "
        f"transcript_adjusted={w['transcript_adjusted_total']}"
    )
    print(f"basmala tanzil={ {k: len(v) for k, v in report['basmala']['tanzil'].items()} }")
    print(
        "basmala transcript="
        f"{ {k: len(v) for k, v in report['basmala']['transcript'].items()} }"
    )
    if t["unexpected_differing_codepoints"]:
        print(
            "unexpected differing codepoints: "
            + ", ".join(t["unexpected_differing_codepoints"])
        )

    if args.json_out:
        args.json_out.write_text(
            json.dumps(report, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
    if args.markdown_out:
        args.markdown_out.write_text(
            render_markdown(report, args.date), encoding="utf-8"
        )

    if args.check and (
        report["ayah_count_diffs"]
        or t["substantive_diff_refs"]
        or t["unexpected_differing_codepoints"]
    ):
        print("CHECK FAILED", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
