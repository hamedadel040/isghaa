import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/unified_search.dart';

/// قياسات أداء منطقية على هذا الجهاز (ليست قياس جهاز حقيقي):
/// تحليل بيانات المصحف، بحث المصحف، وبناء فهرس البحث الموحّد
/// وإعادة تحميله. الأرقام تُطبع للمقارنة قبل/بعد، والحدود المعلنة
/// واسعة عمدًا حتى لا تفشل على أجهزة بطيئة؛ ما يُفرض فعلًا هو
/// التخزين المؤقت: إعادة الفتح لا تعيد التحليل والبناء.
double _medianMs(List<Duration> runs) {
  final sorted = [...runs]..sort();
  return sorted[sorted.length ~/ 2].inMicroseconds / 1000;
}

Future<(T, Duration)> _timed<T>(Future<T> Function() run) async {
  final watch = Stopwatch()..start();
  final value = await run();
  watch.stop();
  return (value, watch.elapsed);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('quran parse + mushaf search timings', () async {
    final raw = File('assets/quran/quran.json').readAsStringSync();
    final parseRuns = <Duration>[];
    late QuranData data;
    for (var i = 0; i < 7; i++) {
      final watch = Stopwatch()..start();
      data = QuranData.parse(raw);
      watch.stop();
      parseRuns.add(watch.elapsed);
    }
    debugPrint(
      'BENCH quran.json bytes=${raw.length} '
      'parse median=${_medianMs(parseRuns)}ms',
    );
    expect(data.totalAyahs, 6236);

    // عبارة نادرة تفرض مسح المصحف كله؛ الأولى باردة (تبني أي
    // فهرس كسول) والباقي دافئة كما في الكتابة المتتابعة.
    final coldWatch = Stopwatch()..start();
    final cold = data.search('الحي القيوم');
    coldWatch.stop();
    final warmRuns = <Duration>[];
    for (var i = 0; i < 7; i++) {
      final watch = Stopwatch()..start();
      final hits = data.search('الحي القيوم');
      watch.stop();
      expect(hits.length, cold.length);
      warmRuns.add(watch.elapsed);
    }
    debugPrint(
      'BENCH mushaf search rare: cold='
      '${coldWatch.elapsed.inMicroseconds / 1000}ms '
      'warm median=${_medianMs(warmRuns)}ms hits=${cold.length}',
    );
    expect(_medianMs(warmRuns), lessThan(1000));
  });

  test('surah index (startup) is tiny vs full mushaf', () async {
    final indexFile = File('assets/quran/surah_index.json');
    final fullBytes = File('assets/quran/quran.json').lengthSync();
    final parseRuns = <Duration>[];
    late SurahIndex index;
    final raw = indexFile.readAsStringSync();
    for (var i = 0; i < 15; i++) {
      final watch = Stopwatch()..start();
      index = SurahIndex.parse(raw);
      watch.stop();
      parseRuns.add(watch.elapsed);
    }
    debugPrint(
      'BENCH surah_index bytes=${indexFile.lengthSync()} '
      'vs quran.json bytes=$fullBytes '
      'parse median=${_medianMs(parseRuns)}ms',
    );
    expect(index.surahs.length, 114);
    expect(index.surah(2).ayahCount, 286);
    expect(indexFile.lengthSync(), lessThan(fullBytes ~/ 20));
    final again = await SurahIndex.load();
    expect(identical(again, await SurahIndex.load()), isTrue);
  });

  test('data loads are cached after first parse', () async {
    final uncached = <String>[];
    for (final (name, load) in <(String, Future<Object> Function())>[
      ('adhkar', AdhkarData.load),
      ('hadith', HadithData.load),
      ('knowledge', KnowledgeData.load),
      ('tajweed', TajweedData.load),
    ]) {
      final (first, firstElapsed) = await _timed(load);
      final (second, secondElapsed) = await _timed(load);
      debugPrint(
        'BENCH $name load: first=${firstElapsed.inMicroseconds / 1000}ms '
        'second=${secondElapsed.inMicroseconds / 1000}ms',
      );
      if (!identical(first, second)) uncached.add(name);
    }
    expect(uncached, isEmpty, reason: 'loads must cache: $uncached');
  });

  test('unified search index builds once and is reused', () async {
    final (index, firstElapsed) = await _timed(UnifiedSearchIndex.load);
    final (again, secondElapsed) = await _timed(UnifiedSearchIndex.load);
    debugPrint(
      'BENCH unified index: entries=${index.entryCount} '
      'vocab=${index.vocabularySize} postings=${index.postingCount} '
      'buildElapsed=${index.buildElapsed.inMicroseconds / 1000}ms '
      'load1=${firstElapsed.inMicroseconds / 1000}ms '
      'load2=${secondElapsed.inMicroseconds / 1000}ms '
      'failed=${index.failedSources}',
    );
    expect(index.failedSources, isEmpty);
    expect(index.entryCount, greaterThan(10000));
    expect(identical(index, again), isTrue);
    expect(secondElapsed, lessThan(const Duration(milliseconds: 100)));

    for (final query in ['الله', 'الحي القيوم', 'الصلاة الزكاة الصيام الحج']) {
      final outcome = index.search(query);
      // إعادة البحث نفسه (فلتر/حد عرض جديد في الواجهة) من كاش
      // المرشحين، بنتائج مطابقة حرفيًا.
      final repeat = index.search(query, limit: 10);
      debugPrint(
        'BENCH unified search "$query": '
        '${outcome.elapsed.inMicroseconds / 1000}ms '
        'repeat=${repeat.elapsed.inMicroseconds / 1000}ms '
        'matches=${outcome.totalMatches}',
      );
      expect(outcome.elapsed, lessThan(const Duration(seconds: 1)));
      expect(repeat.totalMatches, outcome.totalMatches);
      expect(
        repeat.hits.map((h) => h.ref).toList(),
        outcome.hits.take(10).map((h) => h.ref).toList(),
      );
    }
  });
}
