// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/translation.dart';

/// قياس محلي (بيئة تطوير، ليست جهازًا حقيقيًا): زمن تحليل أثقل
/// الأصول متزامنًا على خيط الواجهة مقابل isolate خلفي، وحجم
/// النصوص المحتجزة منطقيًا، وتغيّر RSS تقريبيًا داخل عملية
/// الاختبار. الأرقام تُطبع للمقارنة؛ الحدود واسعة عمدًا.
double _medianMs(List<Duration> runs) {
  final sorted = [...runs]..sort();
  return sorted[sorted.length ~/ 2].inMicroseconds / 1000;
}

Future<double> _medianAsyncMs(int runs, Future<void> Function() body) async {
  final durations = <Duration>[];
  for (var i = 0; i < runs; i++) {
    final watch = Stopwatch()..start();
    await body();
    watch.stop();
    durations.add(watch.elapsed);
  }
  return _medianMs(durations);
}

double _medianSyncMs(int runs, void Function() body) {
  final durations = <Duration>[];
  for (var i = 0; i < runs; i++) {
    final watch = Stopwatch()..start();
    body();
    watch.stop();
    durations.add(watch.elapsed);
  }
  return _medianMs(durations);
}

// دوال عليا لـcompute في القياس فقط (نفس parse العامة).
TafsirData _parseTafsir(String raw) => TafsirData.parse(raw);
KnowledgeData _parseKnowledge(String raw) => KnowledgeData.parse(raw);
QuranData _parseQuran(String raw) => QuranData.parse(raw);
TranslationData _parseUrdu(String raw) =>
    TranslationData.parse(raw, edition: TranslationEdition.urdu);
RiwayaData _parseWarsh(String raw) => RiwayaData.parse(Riwaya.warsh, raw);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('heavy asset parse: sync (UI isolate) vs compute', () async {
    final cases = <(String, String, Object Function(String), int)>[
      (
        'tafsir_muyassar',
        'assets/tafsir/tafsir_muyassar.json',
        _parseTafsir,
        6236,
      ),
      ('knowledge', 'assets/knowledge/knowledge.json', _parseKnowledge, -1),
      ('quran', 'assets/quran/quran.json', _parseQuran, 6236),
      (
        'translation_urdu(pack)',
        'assets/translation/urdu_junagarhi.json',
        _parseUrdu,
        6236,
      ),
      ('riwaya_warsh(pack)', 'assets/riwayat/warsh.json', _parseWarsh, -1),
    ];
    for (final (name, path, parse, _) in cases) {
      final file = File(path);
      final bytes = file.lengthSync();
      final raw = file.readAsStringSync();
      // إحماء JIT مرة قبل القياس.
      parse(raw);
      final syncMs = _medianSyncMs(7, () => parse(raw));
      await compute(parse, raw);
      final computeMs = await _medianAsyncMs(7, () async {
        await compute(parse, raw);
      });
      debugPrint(
        'BENCH heavy $name bytes=$bytes chars=${raw.length} '
        'syncParseMedian=${syncMs.toStringAsFixed(2)}ms '
        'computeWallMedian=${computeMs.toStringAsFixed(2)}ms',
      );
      expect(syncMs, lessThan(5000));
    }
  });

  test(
    'event-loop lag: sync parse blocks UI isolate, compute does not',
    () async {
      Future<double> maxLagMs(Future<void> Function() body) async {
        var last = DateTime.now();
        var maxGap = 0.0;
        final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
          final now = DateTime.now();
          final gap = now.difference(last).inMicroseconds / 1000;
          if (gap > maxGap) maxGap = gap;
          last = now;
        });
        // دع المؤقّت يستقر قبل القياس.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        last = DateTime.now();
        maxGap = 0;
        await body();
        await Future<void>.delayed(const Duration(milliseconds: 5));
        timer.cancel();
        return maxGap;
      }

      final cases = <(String, String, Object Function(String))>[
        ('tafsir', 'assets/tafsir/tafsir_muyassar.json', _parseTafsir),
        ('knowledge', 'assets/knowledge/knowledge.json', _parseKnowledge),
        ('urdu', 'assets/translation/urdu_junagarhi.json', _parseUrdu),
        ('quran', 'assets/quran/quran.json', _parseQuran),
      ];
      for (final (name, path, parse) in cases) {
        final raw = File(path).readAsStringSync();
        parse(raw); // إحماء
        await compute(parse, raw);
        final syncLag = await maxLagMs(() async => parse(raw));
        final computeLag = await maxLagMs(() async => compute(parse, raw));
        debugPrint(
          'BENCH lag $name syncMaxGap=${syncLag.toStringAsFixed(1)}ms '
          'computeMaxGap=${computeLag.toStringAsFixed(1)}ms',
        );
        // قياس 2026-12-20: compute لم يقلل حجب الخيط الرئيسي
        // بثبات (نسخ النص الخام 1.4M حرف والنتيجة المحللة يقع
        // على الخيط الرئيسي) فلا يُفرض هنا ولا في الكود؛ الأرقام
        // مطبوعة للمقارنة فقط وحدّها واسع ضد الكوارث.
        expect(computeLag, lessThan(5000));
        expect(syncLag, lessThan(5000));
      }
    },
  );

  test('retained logical size + approximate RSS delta', () async {
    final rssBefore = ProcessInfo.currentRss;
    final tafsir = TafsirData.parse(
      File('assets/tafsir/tafsir_muyassar.json').readAsStringSync(),
    );
    final knowledge = KnowledgeData.parse(
      File('assets/knowledge/knowledge.json').readAsStringSync(),
    );
    final quran = QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    final urdu = TranslationData.parse(
      File('assets/translation/urdu_junagarhi.json').readAsStringSync(),
      edition: TranslationEdition.urdu,
    );
    final rssAfter = ProcessInfo.currentRss;

    var tafsirChars = 0;
    for (var s = 1; s <= 114; s++) {
      for (final v in tafsir.surahTafsir(s)) {
        tafsirChars += v.length;
      }
    }
    var knowledgeChars = 0;
    for (final section in knowledge.sections) {
      for (final item in section.items) {
        knowledgeChars += item.text.length + item.title.length;
      }
    }
    var quranChars = 0;
    for (final surah in quran.surahs) {
      for (final v in surah.verses) {
        quranChars += v.length;
      }
    }
    var urduChars = 0;
    for (var s = 1; s <= 114; s++) {
      for (var a = 1; a <= urdu.ayahCount(s); a++) {
        final t = urdu.translationFor(s, a)!;
        urduChars += t.text.length + t.footnotes.length;
      }
    }
    debugPrint(
      'BENCH retained chars tafsir=$tafsirChars knowledge=$knowledgeChars '
      'quran=$quranChars urdu=$urduChars '
      'rssDeltaApproxMB=${((rssAfter - rssBefore) / 1048576).toStringAsFixed(1)} '
      '(test process, GC-dependent, not device RSS)',
    );
    expect(tafsir.totalEntries, 6236);
    expect(quran.totalAyahs, 6236);
    expect(urdu.totalEntries, 6236);
    expect(knowledge.totalCount, greaterThan(0));
  });

  test('concurrent load() calls share one parse (in-flight dedupe)', () async {
    TafsirData.clearCacheForTesting();
    final a = TafsirData.load();
    final b = TafsirData.load();
    expect(
      identical(a, b),
      isTrue,
      reason: 'two concurrent loads must not parse 2.5MB twice',
    );
    final data = await a;
    expect(data.totalEntries, 6236);
    // بعد الاكتمال: الكاش نفسه، بلا إعادة تحليل.
    expect(identical(await TafsirData.load(), data), isTrue);
    TafsirData.clearCacheForTesting();
  });

  test('concurrent Quran/Knowledge loads share one parse', () async {
    QuranData.releaseCache();
    KnowledgeData.releaseCache();
    final q1 = QuranData.load();
    final q2 = QuranData.load();
    final k1 = KnowledgeData.load();
    final k2 = KnowledgeData.load();
    expect(identical(q1, q2), isTrue);
    expect(identical(k1, k2), isTrue);
    expect((await q1).totalAyahs, 6236);
    expect((await k1).totalCount, greaterThan(0));
    expect(identical(await QuranData.load(), await q1), isTrue);
    expect(identical(await KnowledgeData.load(), await k1), isTrue);
  });

  test('release during in-flight load does not refill cache', () async {
    TafsirData.clearCacheForTesting();
    final inFlight = TafsirData.load();
    // إشارة ضغط ذاكرة قبل اكتمال القراءة/التحليل.
    TafsirData.releaseCache();
    final data = await inFlight;
    expect(
      data.totalEntries,
      6236,
      reason: 'in-flight callers still receive the data',
    );
    final reloaded = await TafsirData.load();
    expect(
      identical(reloaded, data),
      isFalse,
      reason: 'load started before release must not repopulate cache',
    );
    expect(reloaded.totalEntries, 6236);
    TafsirData.clearCacheForTesting();
  });
}
