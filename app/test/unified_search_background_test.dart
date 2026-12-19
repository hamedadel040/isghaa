// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart' as adhkar;
import 'package:muaalem_app/hadith.dart' as hadith;
import 'package:muaalem_app/knowledge.dart' as knowledge;
import 'package:muaalem_app/quran_data.dart' as quran;
import 'package:muaalem_app/tafsir.dart' as tafsir;
import 'package:muaalem_app/tajweed.dart' as tajweed;
import 'package:muaalem_app/unified_search.dart';
import 'package:muaalem_app/unified_search_page.dart';

/// طبقة بناء فهرس البحث الموحّد في isolate خلفي: تكافؤ حرفي مع
/// البناء المتزامن، فشل جزئي معزول لكل مصدر، رجوع آمن عند تعذّر
/// الـisolate، عدم تجميد حلقة الأحداث أثناء أول تحميل، وحالة
/// تحميل واضحة في الواجهة مع كتابة أثناء التجهيز.

List<String> _rawSources() => [
  File('assets/quran/quran.json').readAsStringSync(),
  File('assets/tafsir/tafsir_muyassar.json').readAsStringSync(),
  File('assets/hadith/hadith.json').readAsStringSync(),
  File('assets/adhkar/adhkar.json').readAsStringSync(),
  File('assets/knowledge/knowledge.json').readAsStringSync(),
  File('assets/tajweed/tajweed.json').readAsStringSync(),
];

/// بصمة نتائج كاملة لمقارنة فهرسين دون الاعتماد على زمن البحث.
String _outcomeFingerprint(SearchOutcome outcome) {
  final buffer = StringBuffer(
    '${outcome.totalMatches}|${outcome.isApproximate}|'
    '${[for (final s in SearchSource.values) outcome.countsBySource[s]].join(',')}',
  );
  for (final hit in outcome.hits) {
    buffer.write('\n${hit.ref}|${hit.kind.name}|${hit.score}|${hit.snippet}');
  }
  return buffer.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('background index build', () {
    test('matches the synchronous build exactly on real data', () async {
      final raw = _rawSources();
      final syncIndex = UnifiedSearchIndex.fromData(
        quranData: quran.QuranData.parse(raw[0]),
        tafsirData: tafsir.TafsirData.parse(raw[1]),
        hadithData: hadith.HadithData.parse(raw[2]),
        adhkarData: adhkar.AdhkarData.parse(raw[3]),
        knowledgeData: knowledge.KnowledgeData.parse(raw[4]),
        tajweedData: tajweed.TajweedData.parse(raw[5]),
      );

      final watch = Stopwatch()..start();
      final backgroundIndex =
          await UnifiedSearchIndex.buildFromRawInBackgroundForTesting(raw);
      watch.stop();
      debugPrint(
        'PERF background build wall='
        '${(watch.elapsed.inMicroseconds / 1000).toStringAsFixed(1)}ms '
        'buildElapsed='
        '${(backgroundIndex.buildElapsed.inMicroseconds / 1000).toStringAsFixed(1)}ms '
        'entries=${backgroundIndex.entryCount}',
      );

      expect(backgroundIndex.failedSources, isEmpty);
      expect(backgroundIndex.entryCount, syncIndex.entryCount);
      expect(backgroundIndex.vocabularySize, syncIndex.vocabularySize);
      expect(backgroundIndex.stemVocabularySize, syncIndex.stemVocabularySize);
      expect(backgroundIndex.postingCount, syncIndex.postingCount);
      expect(
        backgroundIndex.entryCountsBySource,
        syncIndex.entryCountsBySource,
      );
      // حرفي وجذع وتصحيح إملائي وطيّ صوتي: النتائج نفسها حرفيًا.
      for (final query in [
        'الحي القيوم',
        'مسلمون',
        'القيووم',
        'الحمدلله رب العالمين',
        'الله',
      ]) {
        expect(
          _outcomeFingerprint(backgroundIndex.search(query, limit: 500)),
          _outcomeFingerprint(syncIndex.search(query, limit: 500)),
          reason: query,
        );
      }
    });

    test('a corrupt or unread source fails alone, in source order', () async {
      final raw = _rawSources();
      final index = await UnifiedSearchIndex.buildFromRawInBackgroundForTesting(
        [
          raw[0],
          raw[1],
          '{not json', // حديث تالف: يفشل تحليله وحده
          null, // أذكار تعذّرت قراءتها
          raw[4],
          raw[5],
        ],
        alreadyFailed: const [SearchSource.adhkar],
      );

      expect(index.failedSources, [SearchSource.hadith, SearchSource.adhkar]);
      expect(index.entryCountsBySource[SearchSource.hadith], 0);
      expect(index.entryCountsBySource[SearchSource.adhkar], 0);
      expect(index.entryCountsBySource[SearchSource.quran], greaterThan(6000));
      final outcome = index.search('الحي القيوم');
      expect(outcome.hits.first.ref, 'quran:2:255');
      expect(outcome.countsBySource[SearchSource.hadith], 0);
    });

    test('all sources missing yields an empty, searchable index', () async {
      final index = await UnifiedSearchIndex.buildFromRawInBackgroundForTesting(
        List<String?>.filled(SearchSource.values.length, null),
      );
      expect(index.failedSources, SearchSource.values);
      expect(index.entryCount, 0);
      expect(index.search('الحي القيوم').totalMatches, 0);
    });

    test('falls back to a synchronous build if the isolate fails', () async {
      final raw = _rawSources();
      final index = await UnifiedSearchIndex.buildFromRawInBackgroundForTesting(
        [raw[0], null, null, null, null, null],
        simulateBackgroundFailure: true,
      );
      expect(index.failedSources, [
        SearchSource.tafsir,
        SearchSource.hadith,
        SearchSource.adhkar,
        SearchSource.knowledge,
        SearchSource.tajweed,
      ]);
      expect(index.search('الحي القيوم').hits.first.ref, 'quran:2:255');
    });

    test('rejects a raw list that is not one entry per source', () {
      expect(
        () => UnifiedSearchIndex.buildFromRawInBackgroundForTesting(['x']),
        throwsArgumentError,
      );
    });

    test('first load does not block the event loop', () async {
      UnifiedSearchIndex.releaseCache();
      var ticks = 0;
      var maxGap = Duration.zero;
      var lastTick = DateTime.now();
      final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
        final now = DateTime.now();
        final gap = now.difference(lastTick);
        if (gap > maxGap) maxGap = gap;
        lastTick = now;
        ticks++;
      });
      final watch = Stopwatch()..start();
      try {
        final index = await UnifiedSearchIndex.load();
        watch.stop();
        expect(index.failedSources, isEmpty);
        expect(index.entryCount, greaterThan(10000));
        // إعادة الفتح من الكاش نفسه بلا بناء جديد.
        expect(identical(await UnifiedSearchIndex.load(), index), isTrue);
      } finally {
        timer.cancel();
      }
      debugPrint(
        'PERF background first load wall='
        '${(watch.elapsed.inMicroseconds / 1000).toStringAsFixed(1)}ms '
        'timerTicks=$ticks maxTimerGap=${maxGap.inMilliseconds}ms',
      );
      // البناء المتزامن القديم (~نصف ثانية) كان يوقف المؤقّت
      // طوال مدته: نبضات قليلة وفجوة واحدة بطول البناء كله.
      // الحدود واسعة عمدًا لآلة تطوير محمّلة، لكنها تفصل
      // الحالتين بوضوح.
      expect(ticks, greaterThan(5));
      expect(maxGap, lessThan(const Duration(milliseconds: 600)));
    });
  });

  group('UnifiedSearchPage loading state', () {
    UnifiedSearchIndex smallIndex() => UnifiedSearchIndex.fromEntries([
      SearchEntry(
        source: SearchSource.knowledge,
        ref: 'knowledge:probe',
        title: 'عنوان تجريبي',
        location: 'موضع تجريبي',
        displayText: 'نص فيه كلمة الصبر مكررة الصبر',
      ),
    ]);

    testWidgets('shows a clear loading state and searches what was '
        'typed while preparing', (tester) async {
      final completer = Completer<UnifiedSearchIndex>();
      await tester.pumpWidget(
        MaterialApp(
          home: UnifiedSearchPage(indexLoader: () => completer.future),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('جارٍ تجهيز فهرس البحث…'), findsOneWidget);
      // الحقل ظاهر ومفعّل أثناء التجهيز، لا شاشة مجمّدة فارغة.
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.enabled, isNot(false));

      await tester.enterText(find.byType(TextField), 'الصبر');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('جارٍ تجهيز فهرس البحث…'), findsOneWidget);

      completer.complete(smallIndex());
      await tester.pumpAndSettle();

      expect(find.text('جارٍ تجهيز فهرس البحث…'), findsNothing);
      // ما كُتب أثناء التجهيز بُحث فور جهوزية الفهرس.
      expect(find.text('عنوان تجريبي'), findsOneWidget);
    });

    testWidgets('load failure keeps the query and retry recovers', (
      tester,
    ) async {
      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: UnifiedSearchPage(
            indexLoader: () async {
              attempts++;
              if (attempts == 1) throw StateError('boom');
              return smallIndex();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('تعذّر تحميل مصادر البحث المحلية'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'الصبر');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('إعادة المحاولة'));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(find.text('عنوان تجريبي'), findsOneWidget);
    });
  });
}
