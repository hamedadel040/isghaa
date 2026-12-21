// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/hadith.dart' as hadith;
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/quran_data.dart' as quran;
import 'package:muaalem_app/text_preview.dart';

/// طبقة 6: إثبات أن تحسينات الأداء لا تغيّر أي سلوك. كل مرجع
/// أدناه هو التنفيذ القديم حرفيًا، والمقارنة على البيانات
/// الحقيقية كاملة وحالات حدّية مصطنعة.

String _oldFlat(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

String _oldKnowledgePreview(String text) {
  final flat = _oldFlat(text);
  if (flat.length <= 140) return flat;
  var cut = flat.lastIndexOf(' ', 140);
  if (cut <= 60) cut = 140;
  final unit = flat.codeUnitAt(cut - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) cut--;
  return '${flat.substring(0, cut)}…';
}

String _oldHadithPreview(String text) {
  final flat = _oldFlat(text);
  if (flat.length <= 140) return flat;
  final cut = flat.lastIndexOf(' ', 140);
  return '${flat.substring(0, cut > 60 ? cut : 140)}…';
}

String _oldQuranNormalize(String input) {
  // مرجع محدّث: تطبيع المصحف صار يحذف المدّة/الهمزات العالية
  // (U+0653..U+0655, U+0674) ويطوي صور ألف/ياء/هاء/واو إضافية
  // قصدًا حتى يطابق الاستعلام العادي الرسم العثماني (انظر
  // normalizeArabic في quran_data.dart).
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if ((rune >= 0x064B && rune <= 0x0655) ||
        rune == 0x0670 ||
        rune == 0x0674 ||
        rune == 0x0640 ||
        (rune >= 0x06D6 && rune <= 0x06ED)) {
      continue;
    }
    buffer.writeCharCode(switch (rune) {
      0x0671 ||
      0x0622 ||
      0x0623 ||
      0x0625 ||
      0x0672 ||
      0x0673 ||
      0x0675 => 0x0627,
      0x0649 || 0x0626 || 0x06CC || 0x06D2 || 0x0677 => 0x064A,
      0x0629 || 0x06BE || 0x06C1 => 0x0647,
      0x0624 || 0x0676 => 0x0648,
      0x06A9 => 0x0643,
      _ => rune,
    });
  }
  return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _oldHadithNormalize(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if ((rune >= 0x064B && rune <= 0x065F) ||
        rune == 0x0670 ||
        rune == 0x0640) {
      continue;
    }
    // مرجع محدّث: تطبيع الحديث صار يحوّل الأرقام المشرقية/الفارسية
    // لغربية قصدًا (بحث «٢» برقم الحديث)، كبحث المعرفة والموحد.
    if (rune >= 0x0660 && rune <= 0x0669) {
      buffer.writeCharCode(0x30 + rune - 0x0660);
      continue;
    }
    if (rune >= 0x06F0 && rune <= 0x06F9) {
      buffer.writeCharCode(0x30 + rune - 0x06F0);
      continue;
    }
    buffer.writeCharCode(switch (rune) {
      0x0622 || 0x0623 || 0x0625 || 0x0671 => 0x0627,
      0x0649 || 0x0626 => 0x064A,
      0x0629 => 0x0647,
      0x0624 => 0x0648,
      _ => rune,
    });
  }
  return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _oldKnowledgeNormalize(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if ((rune >= 0x064B && rune <= 0x065F) ||
        rune == 0x0670 ||
        rune == 0x0640 ||
        (rune >= 0x0610 && rune <= 0x061A) ||
        (rune >= 0x06D6 && rune <= 0x06DC) ||
        (rune >= 0x06DF && rune <= 0x06E4) ||
        rune == 0x06E7 ||
        rune == 0x06E8 ||
        (rune >= 0x06EA && rune <= 0x06ED)) {
      continue;
    }
    if (rune >= 0x0660 && rune <= 0x0669) {
      buffer.writeCharCode(0x30 + rune - 0x0660);
      continue;
    }
    if (rune >= 0x06F0 && rune <= 0x06F9) {
      buffer.writeCharCode(0x30 + rune - 0x06F0);
      continue;
    }
    buffer.writeCharCode(switch (rune) {
      0x0622 || 0x0623 || 0x0625 || 0x0671 => 0x0627,
      0x0649 || 0x0626 => 0x064A,
      0x0629 => 0x0647,
      0x0624 => 0x0648,
      _ => rune,
    });
  }
  return buffer.toString().toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

const _edgeStrings = <String>[
  '',
  ' ',
  '  \t\n\r\v\f  ',
  'أ',
  '  الحمد   لله  ',
  'الحمد\u00A0لله',
  'الحمد\u2003\u2028لله\u3000رب',
  '\uFEFFالحمد لله\uFEFF',
  'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
  'a \u064B b',
  'a\u064B b',
  ' \u064B a ',
  '١٢٣ و ۴۵۶ و 789',
  'İSTANBUL ΟΣ ΑΣ ΟΣ\u00A0Α K',
  'emoji 😀 و𝄞 نص',
  'سورة الفاتحة ١',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('isWhitespaceCodeUnit matches RegExp \\s over all of BMP', () {
    final pattern = RegExp(r'^\s$');
    final mismatches = <int>[];
    for (var unit = 0; unit <= 0xFFFF; unit++) {
      final expected = pattern.hasMatch(String.fromCharCode(unit));
      if (isWhitespaceCodeUnit(unit) != expected) mismatches.add(unit);
    }
    expect(mismatches, isEmpty);
  });

  test('flattenedPreviewPrefix equals old flatten prefix', () {
    final random = Random(42);
    const alphabet = 'اب ت\n\u00A0\u2003x😀';
    for (var trial = 0; trial < 300; trial++) {
      final length = random.nextInt(400);
      final text = [
        for (var i = 0; i < length; i++)
          alphabet[random.nextInt(alphabet.length)],
      ].join();
      final flat = _oldFlat(text);
      for (final limit in [0, 1, 10, 140]) {
        final expected = flat.length <= limit
            ? flat
            : flat.substring(0, limit + 1);
        expect(
          flattenedPreviewPrefix(text, limit),
          expected,
          reason: 'limit=$limit text=${text.codeUnits}',
        );
      }
    }
    for (final text in _edgeStrings) {
      final flat = _oldFlat(text);
      expect(
        flattenedPreviewPrefix(text, 140),
        flat.length <= 140 ? flat : flat.substring(0, 141),
      );
    }
  });

  test('previews unchanged on real knowledge + hadith assets', () {
    final knowledge = KnowledgeData.parse(
      File('assets/knowledge/knowledge.json').readAsStringSync(),
    );
    var checked = 0;
    for (final section in knowledge.sections) {
      for (final item in section.items) {
        expect(item.preview, _oldKnowledgePreview(item.text), reason: item.id);
        checked++;
      }
    }
    expect(checked, greaterThan(400));

    final hadithData = hadith.HadithData.parse(
      File('assets/hadith/hadith.json').readAsStringSync(),
    );
    for (final h in hadithData.all) {
      // المعاينة من displayText قصدًا: وسم `<br>` في المصدر ترميز
      // عرض لا يُطبع وسط النص (انظر hadith.dart)؛ المرجع القديم
      // يطبّق على النص المعروض لا الخام.
      expect(h.preview, _oldHadithPreview(h.displayText), reason: h.id);
    }
    // حدّيات: قطع داخل زوج سوروجيت، ومسافة عند حد القطع تمامًا.
    final surrogate = '${'ا' * 139}😀${'ب' * 50}';
    final item = KnowledgeItem(
      id: 'x',
      title: 'x',
      text: surrogate,
      sectionId: 'x',
      sectionTitle: 'x',
    );
    expect(item.preview, _oldKnowledgePreview(surrogate));
    final spaced = '${'ا' * 140} ${'ب' * 50}';
    final item2 = KnowledgeItem(
      id: 'y',
      title: 'y',
      text: spaced,
      sectionId: 'y',
      sectionTitle: 'y',
    );
    expect(item2.preview, _oldKnowledgePreview(spaced));
  });

  test('normalizers unchanged on real data + edges', () {
    final mushaf = quran.QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    for (final surah in mushaf.surahs) {
      expect(quran.normalizeArabic(surah.name), _oldQuranNormalize(surah.name));
      for (final verse in surah.verses) {
        expect(quran.normalizeArabic(verse), _oldQuranNormalize(verse));
      }
    }
    final knowledge = KnowledgeData.parse(
      File('assets/knowledge/knowledge.json').readAsStringSync(),
    );
    for (final section in knowledge.sections) {
      for (final item in section.items) {
        expect(
          normalizeKnowledgeText(item.text),
          _oldKnowledgeNormalize(item.text),
          reason: item.id,
        );
        expect(
          normalizeKnowledgeText(item.title),
          _oldKnowledgeNormalize(item.title),
        );
      }
    }
    final hadithData = hadith.HadithData.parse(
      File('assets/hadith/hadith.json').readAsStringSync(),
    );
    for (final h in hadithData.all) {
      expect(
        hadith.normalizeArabic(h.text),
        _oldHadithNormalize(h.text),
        reason: h.id,
      );
    }
    for (final text in _edgeStrings) {
      expect(
        quran.normalizeArabic(text),
        _oldQuranNormalize(text),
        reason: text,
      );
      expect(
        hadith.normalizeArabic(text),
        _oldHadithNormalize(text),
        reason: text,
      );
      expect(
        normalizeKnowledgeText(text),
        _oldKnowledgeNormalize(text),
        reason: text,
      );
    }
    // سوروجيت وحيد لا ينكسر بمرور وحدات الترميز.
    final lone = String.fromCharCodes([0x627, 0xD83D, 0x20, 0x628]);
    expect(quran.normalizeArabic(lone), _oldQuranNormalize(lone));
    expect(normalizeKnowledgeText(lone), _oldKnowledgeNormalize(lone));
  });

  test('approximate mushaf search unchanged vs replaceAll reference', () {
    final data = quran.QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    // مرجع بالتنفيذ القديم: نسخ كل آية بلا مسافات.
    List<(int, int)> reference(String query, {int limit = 50}) {
      final needle = _oldQuranNormalize(query);
      if (needle.length < 2) return const [];
      final normalized = [
        for (final s in data.surahs)
          for (final v in s.verses) _oldQuranNormalize(v),
      ];
      final exact = <(int, int)>[];
      var global = 0;
      for (final s in data.surahs) {
        for (var i = 0; i < s.verses.length; i++, global++) {
          if (normalized[global].contains(needle)) {
            exact.add((s.number, i + 1));
            if (exact.length >= limit) return exact;
          }
        }
      }
      if (exact.isNotEmpty) return exact;
      final foldedNeedle = quran.foldNormalizedArabicForDictation(needle);
      final joinedNeedle = foldedNeedle.replaceAll(' ', '');
      if (joinedNeedle.length < 3) return const [];
      if (!needle.contains(' ') && foldedNeedle == needle) return const [];
      final results = <(int, int)>[];
      global = 0;
      for (final s in data.surahs) {
        for (var i = 0; i < s.verses.length; i++, global++) {
          final verse = quran.foldNormalizedArabicForDictation(
            normalized[global],
          );
          if (verse.contains(foldedNeedle) ||
              verse.replaceAll(' ', '').contains(joinedNeedle)) {
            results.add((s.number, i + 1));
            if (results.length >= limit) return results;
          }
        }
      }
      return results;
    }

    for (final query in [
      'الحمدلله رب العالمين',
      'الرحمان الرحيم',
      'ان شاء الله',
      'انشاء الله',
      'الحي القيوم',
      'قل هو الله احد',
      'ازيك يا رب', // لا نتائج متوقعة غالبًا؛ التطابق هو المطلوب
      'الصلاه والزكاه',
      'اهدنا الصراط المستقيم',
      'مالك يوم الدين',
      'اللهالله', // نمط متداخل ذاتيًا يختبر تراجع KMP
      'ربالعالمين', // ملتصقة كليًا
      'اناللهوانااليهراجعون',
    ]) {
      final outcome = data.searchDetailed(query);
      expect(
        outcome.results.map((r) => (r.surah.number, r.ayah)).toList(),
        reference(query),
        reason: query,
      );
    }
  });

  test(
    'hadith search cache: same results, released on memory pressure',
    () async {
      final data = await hadith.HadithData.load();
      final first = data.search('الصلاة').map((h) => h.id).toList();
      expect(first, isNotEmpty);
      // بحث ثانٍ من الكاش بنتائج مطابقة، وكل الكلمات/الأقسام.
      expect(data.search('الصلاة').map((h) => h.id).toList(), first);
      expect(
        data.search('النية').map((h) => h.id).toList(),
        data.search('النية').map((h) => h.id).toList(),
      );
      final category = data.categories.first;
      expect(
        data.search('الصلاة', categoryId: category.id).length,
        lessThanOrEqualTo(first.length),
      );
      // الإخلاء يسقط الكاش الثابت والنسخ المطبّعة؛ إعادة التحميل
      // تعطي النتائج نفسها من نسخة جديدة.
      hadith.HadithData.releaseCache();
      final reloaded = await hadith.HadithData.load();
      expect(identical(reloaded, data), isFalse);
      expect(reloaded.search('الصلاة').map((h) => h.id).toList(), first);
      hadith.HadithData.releaseCache();
    },
  );
}
