// SPDX-License-Identifier: AGPL-3.0-or-later
// Manual performance benchmark (bm): skipped unless BM_PERF=1.
// Measures what is measurable on this machine: startup proxy
// (surah index load), mushaf open (QuranData load + page ayahs),
// mushaf search, and unified-search index build + queries.
// Numbers are host numbers, not a phone claim.
// Run: BM_PERF=1 flutter test test/perf_bm_benchmark_test.dart
import 'dart:io' show Platform;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/adhkar.dart' as adhkar;
import 'package:muaalem_app/hadith.dart' as hadith;
import 'package:muaalem_app/knowledge.dart' as knowledge;
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tafsir.dart' as tafsir;
import 'package:muaalem_app/tajweed.dart' as tajweed;
import 'package:muaalem_app/unified_search.dart';

double _median(List<double> values) {
  final sorted = [...values]..sort();
  return sorted[sorted.length ~/ 2];
}

void _report(String name, List<double> ms) {
  // ignore: avoid_print
  print(
    'PERF $name median=${_median(ms).toStringAsFixed(2)}ms '
    'runs=${ms.map((v) => v.toStringAsFixed(1)).join(',')}',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final enabled = Platform.environment['BM_PERF'] == '1';

  test('bm performance benchmark', () async {
    // Startup proxy: compact surah index (first load includes asset).
    var watch = Stopwatch()..start();
    final index = await SurahIndex.load();
    watch.stop();
    _report('startup_surah_index_first', [watch.elapsedMicroseconds / 1000]);
    expect(index.surahs.length, 114);

    // Mushaf open: full QuranData load (asset read + parse).
    watch = Stopwatch()..start();
    final data = await QuranData.load();
    watch.stop();
    _report('mushaf_open_quran_load_first', [watch.elapsedMicroseconds / 1000]);
    expect(data.pageCount, 604);

    // Page ayahs for every page, repeated.
    final pageRuns = <double>[];
    for (var r = 0; r < 5; r++) {
      watch = Stopwatch()..start();
      var total = 0;
      for (var page = 1; page <= data.pageCount; page++) {
        total += data.pageAyahs(page).length;
      }
      watch.stop();
      expect(total, 6236);
      pageRuns.add(watch.elapsedMicroseconds / 1000);
    }
    _report('mushaf_all_pages_ayahs_x1', pageRuns);

    // Mushaf search: first call builds derived caches, then warm.
    const queries = [
      'الرحمن الرحيم',
      'الذين امنوا وعملوا الصالحات',
      'قل هو الله احد',
    ];
    watch = Stopwatch()..start();
    final first = data.search(queries.first);
    watch.stop();
    _report('mushaf_search_first', [watch.elapsedMicroseconds / 1000]);
    expect(first, isNotEmpty);
    final searchRuns = <double>[];
    for (var r = 0; r < 5; r++) {
      watch = Stopwatch()..start();
      var hits = 0;
      for (var i = 0; i < 20; i++) {
        for (final q in queries) {
          hits += data.search(q).length;
        }
      }
      watch.stop();
      expect(hits, greaterThan(0));
      searchRuns.add(watch.elapsedMicroseconds / 1000 / 60);
    }
    _report('mushaf_search_warm_per_query', searchRuns);

    // Unified search: index build (background isolate) + warm queries.
    watch = Stopwatch()..start();
    final unified = await UnifiedSearchIndex.load();
    watch.stop();
    _report('unified_index_load_first', [watch.elapsedMicroseconds / 1000]);
    _report('unified_index_build_elapsed', [
      unified.buildElapsed.inMicroseconds / 1000,
    ]);
    final unifiedRuns = <double>[];
    for (var r = 0; r < 5; r++) {
      watch = Stopwatch()..start();
      var hits = 0;
      for (var i = 0; i < 20; i++) {
        for (final q in queries) {
          hits += unified.search(q).hits.length;
        }
      }
      watch.stop();
      expect(hits, greaterThan(0));
      unifiedRuns.add(watch.elapsedMicroseconds / 1000 / 60);
    }
    _report('unified_search_warm_per_query', unifiedRuns);

    // Breakdown of the unified build on this isolate: parse each
    // source, then entries+normalization+postings via fromData.
    final raws = <String, String>{};
    for (final path in [
      quranAssetPath,
      tafsir.tafsirAssetPath,
      hadith.hadithAssetPath,
      adhkar.adhkarAssetPath,
      knowledge.knowledgeAssetPath,
      tajweed.tajweedAssetPath,
    ]) {
      raws[path] = await rootBundle.loadString(path);
      rootBundle.evict(path);
    }
    T timed<T>(String name, T Function() body) {
      final w = Stopwatch()..start();
      final result = body();
      w.stop();
      _report(name, [w.elapsedMicroseconds / 1000]);
      return result;
    }

    final q = timed(
      'parse_quran',
      () => QuranData.parse(raws[quranAssetPath]!),
    );
    final t = timed(
      'parse_tafsir',
      () => tafsir.TafsirData.parse(raws[tafsir.tafsirAssetPath]!),
    );
    final h = timed(
      'parse_hadith',
      () => hadith.HadithData.parse(raws[hadith.hadithAssetPath]!),
    );
    final a = timed(
      'parse_adhkar',
      () => adhkar.AdhkarData.parse(raws[adhkar.adhkarAssetPath]!),
    );
    final k = timed(
      'parse_knowledge',
      () => knowledge.KnowledgeData.parse(raws[knowledge.knowledgeAssetPath]!),
    );
    final j = timed(
      'parse_tajweed',
      () => tajweed.TajweedData.parse(raws[tajweed.tajweedAssetPath]!),
    );
    final built = timed(
      'unified_from_data_entries_postings',
      () => UnifiedSearchIndex.fromData(
        quranData: q,
        tafsirData: t,
        hadithData: h,
        adhkarData: a,
        knowledgeData: k,
        tajweedData: j,
      ),
    );
    expect(built.entryCount, unified.entryCount);
    // ignore: avoid_print
    print(
      'PERF unified_entries=${unified.entryCount} '
      'vocab=${unified.vocabularySize} postings=${unified.postingCount}',
    );
  }, skip: !enabled);
}
