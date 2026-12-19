// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter/foundation.dart' show UniqueKey, debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/adhkar.dart' as adhkar;
import 'package:muaalem_app/hadith.dart' as hadith;
import 'package:muaalem_app/knowledge.dart' as knowledge;
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/quran_data.dart' as quran;
import 'package:muaalem_app/tafsir.dart' as tafsir;
import 'package:muaalem_app/tajweed.dart' as tajweed;
import 'package:muaalem_app/unified_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// قياس محلي لبدء التشغيل ومسارات البحث الموحّد (حرفي/جذع/
/// تقريبي) على بيئة التطوير — ليس جهازًا حقيقيًا. الأرقام تُطبع
/// للمقارنة قبل/بعد أي تحسين، وبصمة النتائج (hash) تُطبع لإثبات
/// أن التحسين لا يغيّر النتائج؛ الحدود المفروضة واسعة عمدًا.
double _medianMs(List<Duration> runs) {
  final sorted = [...runs]..sort();
  return sorted[sorted.length ~/ 2].inMicroseconds / 1000;
}

List<Duration> _bench(void Function() run, int rounds) => [
  for (var i = 0; i < rounds; i++)
    () {
      final watch = Stopwatch()..start();
      run();
      watch.stop();
      return watch.elapsed;
    }(),
];

/// بصمة FNV-1a على تسلسل النتائج الكامل (مرجع/نوع/درجة/مقتطف).
int _outcomeHash(SearchOutcome outcome) {
  var hash = 0x811c9dc5;
  void mix(String s) {
    for (final unit in s.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
  }

  mix('${outcome.totalMatches}|${outcome.isApproximate}|');
  for (final source in SearchSource.values) {
    mix('${outcome.countsBySource[source]};');
  }
  for (final hit in outcome.hits) {
    mix('${hit.ref}|${hit.kind.name}|${hit.score}|${hit.snippet}\n');
  }
  return hash;
}

const _queries = [
  'الله', // كلمة شائعة: آلاف النتائج
  'الحي القيوم', // عبارة
  'الصلاة الزكاة الصيام الحج', // متعدد الكلمات
  'كتاب', // بداية/داخل كلمات كثيرة
  'مسلمون', // صيغة كلمة (جذع)
  'القيووم', // خطأ إملائي: تصحيح تقريبي
  'الحمدلله رب العالمين', // طيّ صوتي تقريبي
  '255', // أرقام
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('startup: first frame does not wait for assets', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final runs = <Duration>[];
    for (var i = 0; i < 5; i++) {
      final watch = Stopwatch()..start();
      await tester.pumpWidget(MuaalemApp(key: UniqueKey()));
      watch.stop();
      runs.add(watch.elapsed);
      await tester.pump(const Duration(milliseconds: 50));
    }
    debugPrint(
      'PERF startup firstFrame median=${_medianMs(runs)}ms '
      'runs=${runs.map((d) => (d.inMicroseconds / 1000).toStringAsFixed(1)).join(',')}',
    );
    expect(find.text('إصغاء'), findsWidgets);
  });

  test('unified index build + search paths (cold/warm)', () {
    // تحليل المصادر مرة واحدة خارج القياس؛ المقاس هو بناء
    // المداخل والفهرس المقلوب وحده (fromData).
    final quranData = quran.QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    final tafsirData = tafsir.TafsirData.parse(
      File('assets/tafsir/tafsir_muyassar.json').readAsStringSync(),
    );
    final hadithData = hadith.HadithData.parse(
      File('assets/hadith/hadith.json').readAsStringSync(),
    );
    final adhkarData = adhkar.AdhkarData.parse(
      File('assets/adhkar/adhkar.json').readAsStringSync(),
    );
    final knowledgeData = knowledge.KnowledgeData.parse(
      File('assets/knowledge/knowledge.json').readAsStringSync(),
    );
    final tajweedData = tajweed.TajweedData.parse(
      File('assets/tajweed/tajweed.json').readAsStringSync(),
    );

    UnifiedSearchIndex build() => UnifiedSearchIndex.fromData(
      quranData: quranData,
      tafsirData: tafsirData,
      hadithData: hadithData,
      adhkarData: adhkarData,
      knowledgeData: knowledgeData,
      tajweedData: tajweedData,
    );

    late UnifiedSearchIndex index;
    final buildRuns = _bench(() => index = build(), 3);
    debugPrint(
      'PERF unified build median=${_medianMs(buildRuns)}ms '
      'entries=${index.entryCount} vocab=${index.vocabularySize} '
      'stems=${index.stemVocabularySize} postings=${index.postingCount}',
    );
    expect(index.entryCount, greaterThan(10000));

    // بارد: أول بحث لكل استعلام على فهرس جديد (كاشات فارغة).
    final coldIndex = build();
    for (final query in _queries) {
      final watch = Stopwatch()..start();
      final outcome = coldIndex.search(query, limit: 500);
      watch.stop();
      final kinds = <String, int>{};
      for (final hit in outcome.hits) {
        kinds[hit.kind.name] = (kinds[hit.kind.name] ?? 0) + 1;
      }
      debugPrint(
        'PERF search cold "$query": '
        '${(watch.elapsed.inMicroseconds / 1000).toStringAsFixed(2)}ms '
        'matches=${outcome.totalMatches} approx=${outcome.isApproximate} '
        'kinds=$kinds hash=${_outcomeHash(outcome)} '
        'head=${outcome.hits.take(3).map((h) => h.ref).join(',')}',
      );
      expect(outcome.elapsed, lessThan(const Duration(seconds: 2)));
    }

    // دافئ: تكرار الاستعلام نفسه (فلتر/حد عرض) من كاش المرشحين.
    for (final query in _queries) {
      late SearchOutcome outcome;
      final runs = _bench(() => outcome = coldIndex.search(query), 15);
      debugPrint(
        'PERF search warm "$query": median=${_medianMs(runs)}ms '
        'matches=${outcome.totalMatches}',
      );
      expect(_medianMs(runs), lessThan(1000));
    }

    // تغيير فلتر المصدر على كلمة شائعة: المسار الذي تعيد
    // الواجهة تنفيذه عند كل لمس لشريحة فلترة.
    late SearchOutcome filtered;
    final filterRuns = _bench(
      () => filtered = coldIndex.search(
        'الله',
        sources: {SearchSource.quran},
        limit: 10,
      ),
      15,
    );
    debugPrint(
      'PERF search warm filter "الله" quran-only median='
      '${_medianMs(filterRuns)}ms matches=${filtered.totalMatches} '
      'counts=${filtered.countsBySource}',
    );
  });

  _equivalenceTests();
}

/// التنفيذ القديم للمقتطف حرفيًا (طيّ النص كله ثم تقسيمه) مرجعًا
/// لإثبات أن التنفيذ المتدفق يعيد الناتج نفسه.
String _oldSnippet(
  String original,
  List<String> terms, {
  MatchKind kind = MatchKind.exact,
  List<String>? needles,
}) {
  final flat = original.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (flat.length <= 220) return flat;
  final words = flat.split(' ');
  var matchWord = -1;
  final scanLimit = words.length < 4000 ? words.length : 4000;
  final termStems = [for (final term in terms) lightArabicStem(term)];
  if (needles != null) {
    for (var i = 0; i < scanLimit; i++) {
      final normalized = normalizeSearchText(words[i]);
      if (normalized.isNotEmpty && needles.any(normalized.contains)) {
        matchWord = i;
        break;
      }
    }
  }
  bool matches(String normalized) => switch (kind) {
    MatchKind.exact ||
    MatchKind.prefix ||
    MatchKind.partial => terms.any(normalized.contains),
    MatchKind.stem =>
      terms.any(normalized.contains) ||
          termStems.contains(lightArabicStem(normalized)),
    MatchKind.approximate => terms.any(
      (term) => isApproximateWordMatch(normalized, term),
    ),
  };
  if (matchWord < 0) {
    for (var i = 0; i < scanLimit; i++) {
      final normalized = normalizeSearchText(words[i]);
      if (normalized.isEmpty) continue;
      if (matches(normalized)) {
        matchWord = i;
        break;
      }
    }
  }
  if (matchWord < 0) {
    final cut = flat.lastIndexOf(' ', 220);
    return '${flat.substring(0, cut > 80 ? cut : 220)}…';
  }
  final start = matchWord - 8 < 0 ? 0 : matchWord - 8;
  var end = matchWord + 22;
  if (end > words.length) end = words.length;
  final window = words.sublist(start, end).join(' ');
  return '${start > 0 ? '…' : ''}$window${end < words.length ? '…' : ''}';
}

void _equivalenceTests() {
  test('streaming snippet equals old whole-text snippet', () {
    // نصوص طويلة بمسافات متنوعة (أسطر/تاب/مسافة غير منكسرة)
    // ومطابقة عميقة وأخرى غائبة، لكل طبقة بحث.
    final filler = List.filled(300, 'كلمةٌ عابرةٌ في النصّ').join(' \n\t');
    final deep = '$filler ثم جاء المسلمون\u00A0إلى المسجد $filler';
    final noMatch = List.filled(200, 'نص بلا مطابقة هنا أبدا').join('  ');
    final hugeWord = 'ا' * 500;
    final cases = <(String, String)>[
      (deep, 'المسجد'),
      (deep, 'مسلمون'),
      (deep, 'المسجد'),
      (noMatch, 'المسجد'),
      (
        '$hugeWord وبعده كلام كثير ${List.filled(50, 'حشو').join(' ')}',
        'المسجد',
      ),
      ('قصير  جدًا\nمع مسافات', 'قصير'),
      ('   ', 'قصير'),
    ];
    for (final (text, query) in cases) {
      final index = UnifiedSearchIndex.fromEntries([
        SearchEntry(
          source: SearchSource.knowledge,
          ref: 'knowledge:probe',
          title: 'عنوان',
          location: 'موضع',
          displayText: text,
          // جسم البحث يحوي كلمة الاستعلام دائمًا حتى تظهر
          // النتيجة ويُبنى مقتطفها من النص الأصلي نفسه.
          searchBody: '$query $text',
        ),
      ]);
      final outcome = index.search(query);
      expect(outcome.hits, hasLength(1), reason: query);
      final hit = outcome.hits.single;
      // طبقة المطابقة الفعلية قد تختلف عن المطلوبة في الحالة
      // المصطنعة؛ المقارنة بالمقتطف القديم بطبقة النتيجة نفسها.
      expect(
        hit.snippet,
        _oldSnippet(text, outcome.terms, kind: hit.kind),
        reason: '$query/${hit.kind}',
      );
    }
  });

  test('normalizeSearchText unchanged on edge cases', () {
    const cases = {
      'ٱلْحَمْدُ لِلَّهِ': 'الحمد لله',
      'ﷲ أكبر ﷺ': 'الله اكبر صلي الله عليه وسلم',
      'الآية ٢٥٥ و۲۵۶': 'الايه 255 و256',
      '  كتابٌ،\nمدرسةٌ؛  سؤال؟ ': 'كتاب مدرسه سوال',
      'Al-Fatiha ١': 'al fatiha 1',
      '': '',
      '   ': '',
    };
    for (final entry in cases.entries) {
      expect(normalizeSearchText(entry.key), entry.value, reason: entry.key);
    }
  });
}
