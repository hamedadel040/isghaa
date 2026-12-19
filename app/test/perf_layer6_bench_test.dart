// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/hadith.dart' as hadith;
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/quran_data.dart' as quran;

/// طبقة 6: قياسات أداء منطقية على بيئة التطوير هذه (ليست جهازًا
/// حقيقيًا) لمعاينات القوائم، وبحث الحديث، والتطبيع، والبحث
/// التقريبي في المصحف. الأرقام تُطبع للمقارنة قبل/بعد، والحدود
/// واسعة عمدًا؛ ما يُفرض فعلًا هو تطابق النتائج مع المرجع.
double _medianMs(List<Duration> runs) {
  final sorted = [...runs]..sort();
  return sorted[sorted.length ~/ 2].inMicroseconds / 1000;
}

List<Duration> _bench(void Function() run, int rounds) {
  run(); // إحماء
  return [
    for (var i = 0; i < rounds; i++)
      () {
        final watch = Stopwatch()..start();
        run();
        watch.stop();
        return watch.elapsed;
      }(),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('knowledge + hadith previews over real assets', () {
    final knowledge = KnowledgeData.parse(
      File('assets/knowledge/knowledge.json').readAsStringSync(),
    );
    final items = [
      for (final s in knowledge.sections)
        if (s.isAvailable) ...s.items,
    ];
    final totalChars = items.fold(0, (sum, i) => sum + i.text.length);
    var sink = 0;
    final runs = _bench(() {
      for (final item in items) {
        sink += item.preview.length;
      }
    }, 15);
    debugPrint(
      'BENCH6 knowledge preview items=${items.length} '
      'textChars=$totalChars roundMedian=${_medianMs(runs)}ms sink=$sink',
    );
    expect(sink, greaterThan(0));

    final hadithData = hadith.HadithData.parse(
      File('assets/hadith/hadith.json').readAsStringSync(),
    );
    final all = hadithData.all;
    var hadithSink = 0;
    final hadithRuns = _bench(() {
      for (final h in all) {
        hadithSink += h.preview.length;
      }
    }, 50);
    debugPrint(
      'BENCH6 hadith preview items=${all.length} '
      'roundMedian=${_medianMs(hadithRuns)}ms sink=$hadithSink',
    );
    expect(hadithSink, greaterThan(0));
  });

  test('hadith search repeated (per keystroke)', () {
    final data = hadith.HadithData.parse(
      File('assets/hadith/hadith.json').readAsStringSync(),
    );
    late List<hadith.Hadith> hits;
    final runs = _bench(() => hits = data.search('الصلاة'), 50);
    debugPrint(
      'BENCH6 hadith search median=${_medianMs(runs)}ms hits=${hits.length}',
    );
    expect(hits, isNotEmpty);
    // النتائج ثابتة عبر التكرار، وبنفس الترتيب.
    expect(
      data.search('الصلاة').map((h) => h.id).toList(),
      hits.map((h) => h.id).toList(),
    );
  });

  test('normalization of full mushaf + knowledge texts', () {
    final data = quran.QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    var sink = 0;
    final quranRuns = _bench(() {
      for (final surah in data.surahs) {
        for (final verse in surah.verses) {
          sink += quran.normalizeArabic(verse).length;
        }
      }
    }, 7);
    debugPrint(
      'BENCH6 quran normalizeArabic allVerses median='
      '${_medianMs(quranRuns)}ms sink=$sink',
    );

    final knowledge = KnowledgeData.parse(
      File('assets/knowledge/knowledge.json').readAsStringSync(),
    );
    final texts = [
      for (final s in knowledge.sections)
        if (s.isAvailable)
          for (final i in s.items) i.text,
    ];
    var knowledgeSink = 0;
    final knowledgeRuns = _bench(() {
      for (final text in texts) {
        knowledgeSink += normalizeKnowledgeText(text).length;
      }
    }, 5);
    debugPrint(
      'BENCH6 knowledge normalize allTexts median='
      '${_medianMs(knowledgeRuns)}ms sink=$knowledgeSink',
    );
    expect(sink + knowledgeSink, greaterThan(0));
  });

  test('mushaf approximate (dictation) search repeated', () {
    final data = quran.QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    // «الحمدلله» ملتصقة وبألف كاملة لا تطابق الرسم العثماني
    // حرفيًا فتقع على المسار التقريبي، ونتيجتها الوحيدة في أول
    // المصحف لكن المسح يكمل للنهاية (لا يبلغ حد الخمسين).
    final first = data.searchDetailed('الحمدلله رب العالمين');
    expect(first.approximate, isTrue);
    expect(first.results, isNotEmpty);
    late quran.AyahSearchOutcome outcome;
    final runs = _bench(
      () => outcome = data.searchDetailed('الحمدلله رب العالمين'),
      21,
    );
    debugPrint(
      'BENCH6 mushaf approximate search median=${_medianMs(runs)}ms '
      'hits=${outcome.results.length}',
    );
    expect(
      outcome.results.map((r) => (r.surah.number, r.ayah)).toList(),
      first.results.map((r) => (r.surah.number, r.ayah)).toList(),
    );
  });

  test('knowledge search warm (haystacks built)', () {
    final data = KnowledgeData.parse(
      File('assets/knowledge/knowledge.json').readAsStringSync(),
    );
    late List<KnowledgeItem> hits;
    final coldWatch = Stopwatch()..start();
    hits = data.search('الصلاة');
    coldWatch.stop();
    final runs = _bench(() => hits = data.search('الصلاة'), 15);
    debugPrint(
      'BENCH6 knowledge search cold='
      '${coldWatch.elapsed.inMicroseconds / 1000}ms '
      'warmMedian=${_medianMs(runs)}ms hits=${hits.length}',
    );
    expect(hits, isNotEmpty);

    late List<KnowledgeItem> multiHits;
    final multiRuns = _bench(
      () => multiHits = data.search('الصلاة الزكاة الصيام الحج'),
      15,
    );
    debugPrint(
      'BENCH6 knowledge search multiTerm warmMedian='
      '${_medianMs(multiRuns)}ms hits=${multiHits.length}',
    );
  });
}
