import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/mushaf_pages.dart';
import 'package:muaalem_app/quran_data.dart';

// Page boundaries are asserted against the bundled Tanzil metadata
// itself (assets/quran/quran.json pageStarts), not from memory:
// page 1 starts 1:1, page 2 starts 2:1, page 100 starts 4:135 and
// page 101 starts 4:141, page 604 starts 112:1.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('page data', () {
    test('604 pages, first/middle/last boundaries', () async {
      final data = await QuranData.load();
      expect(data.pageCount, 604);

      final page1 = data.pageAyahs(1);
      expect(page1.length, 7);
      expect((page1.first.surah.number, page1.first.ayah), (1, 1));
      expect((page1.last.surah.number, page1.last.ayah), (1, 7));
      expect(page1.first.text, data.surah(1).verses.first);

      final page100 = data.pageAyahs(100);
      expect((page100.first.surah.number, page100.first.ayah), (4, 135));
      expect((page100.last.surah.number, page100.last.ayah), (4, 140));
      expect(page100.length, 6);

      final page604 = data.pageAyahs(604);
      expect((page604.first.surah.number, page604.first.ayah), (112, 1));
      expect((page604.last.surah.number, page604.last.ayah), (114, 6));
      // Al-Ikhlas (4) + Al-Falaq (5) + An-Nas (6), complete.
      expect(page604.length, 15);

      expect(data.pageStart(1), (1, 1));
      expect(data.pageStart(604), (112, 1));
    });

    test('pages partition the whole mushaf, no ayah split or lost', () async {
      final data = await QuranData.load();
      var total = 0;
      (int, int)? previousLast;
      for (var page = 1; page <= data.pageCount; page++) {
        final ayahs = data.pageAyahs(page);
        expect(ayahs, isNotEmpty, reason: 'page $page empty');
        expect(data.pageOf(ayahs.first.surah.number, ayahs.first.ayah), page);
        if (previousLast != null) {
          final (prevSurah, prevAyah) = previousLast;
          final expectedNext = prevAyah < data.surah(prevSurah).ayahCount
              ? (prevSurah, prevAyah + 1)
              : (prevSurah + 1, 1);
          expect(
            (ayahs.first.surah.number, ayahs.first.ayah),
            expectedNext,
            reason: 'gap/overlap before page $page',
          );
        }
        previousLast = (ayahs.last.surah.number, ayahs.last.ayah);
        total += ayahs.length;
      }
      expect(total, data.totalAyahs);
      expect(total, 6236);
    });

    test('out-of-range pages throw', () async {
      final data = await QuranData.load();
      expect(() => data.pageAyahs(0), throwsArgumentError);
      expect(() => data.pageAyahs(605), throwsArgumentError);
      expect(() => data.pageStart(605), throwsArgumentError);
    });

    test('parsePageNumber accepts Arabic-Indic digits, rejects junk', () {
      expect(parsePageNumber('604', 604), 604);
      expect(parsePageNumber('٦٠٤', 604), 604);
      expect(parsePageNumber(' 100 ', 604), 100);
      expect(parsePageNumber('605', 604), isNull);
      expect(parsePageNumber('0', 604), isNull);
      expect(parsePageNumber('', 604), isNull);
      expect(parsePageNumber('صفحة', 604), isNull);
    });
  });

  group('page reader widget', () {
    Future<QuranData> pumpReader(
      WidgetTester tester, {
      required int page,
      List<(int, int)>? positions,
    }) async {
      final data = (await tester.runAsync(QuranData.load))!;
      await tester.pumpWidget(
        MaterialApp(
          home: MushafPageReaderPage(
            data: data,
            initialPage: page,
            onPosition: (s, a) => positions?.add((s, a)),
          ),
        ),
      );
      await tester.pump();
      return data;
    }

    testWidgets('page 1 shows Al-Fatiha complete, prev disabled, '
        'next goes to page 2', (tester) async {
      final positions = <(int, int)>[];
      final data = await pumpReader(tester, page: 1, positions: positions);

      expect(find.textContaining('صفحة ١ من ٦٠٤'), findsOneWidget);
      expect(find.textContaining(data.surah(1).verses.first), findsOneWidget);
      expect(find.textContaining(data.surah(1).verses.last), findsOneWidget);
      // Opening the page reports its first ayah as reading position.
      expect(positions, [(1, 1)]);

      await tester.scrollUntilVisible(
        find.text('السابق'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final prev = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('السابق'),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(prev.onPressed, isNull);

      await tester.tap(find.text('التالي'));
      await tester.pump();
      expect(find.textContaining('صفحة ٢ من ٦٠٤'), findsOneWidget);
      expect(positions.last, (2, 1));

      await tester.scrollUntilVisible(
        find.text('السابق'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('السابق'));
      await tester.pump();
      expect(find.textContaining('صفحة ١ من ٦٠٤'), findsOneWidget);
    });

    testWidgets('jump to 604 (Arabic digits), next disabled, '
        'invalid jump rejected', (tester) async {
      final positions = <(int, int)>[];
      final data = await pumpReader(tester, page: 100, positions: positions);
      expect(find.textContaining('صفحة ١٠٠ من ٦٠٤'), findsOneWidget);
      expect(positions, [(4, 135)]);

      await tester.tap(find.byKey(const ValueKey('mushaf-jump-page')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '٦٠٤');
      await tester.tap(find.text('افتح'));
      await tester.pumpAndSettle();
      expect(find.textContaining('صفحة ٦٠٤ من ٦٠٤'), findsOneWidget);
      expect(find.textContaining(data.surah(112).verses.first), findsOneWidget);
      expect(positions.last, (112, 1));

      await tester.scrollUntilVisible(
        find.text('التالي'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final next = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('التالي'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(next.onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('mushaf-jump-page')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '605');
      await tester.tap(find.text('افتح'));
      await tester.pump();
      expect(find.textContaining('أدخل رقم صفحة بين'), findsOneWidget);
      expect(find.textContaining('صفحة ٦٠٤ من ٦٠٤'), findsOneWidget);
    });

    testWidgets('continuous page: no per-ayah icons, tap opens actions', (
      tester,
    ) async {
      final positions = <(int, int)>[];
      await pumpReader(tester, page: 1, positions: positions);
      // صفحة متصلة واحدة: لا أيقونة إشارة/صح بجانب كل آية.
      expect(
        find.byKey(const ValueKey('mushafContinuousPage')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.bookmark_border), findsNothing);
      expect(find.byIcon(Icons.check_circle_outline), findsNothing);
      final rect = tester.getRect(
        find.byKey(const ValueKey('mushafContinuousPage')),
      );
      // أول آية في أعلى يمين النص العربي.
      await tester.tapAt(Offset(rect.right - 40, rect.top + 90));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('ayah-action-bookmark')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('ayah-action-tafsir')), findsOneWidget);
      expect(positions.last.$1, 1);
    });

    testWidgets('ayah actions sheet names the surah and ayah', (tester) async {
      await pumpReader(tester, page: 604);
      final rect = tester.getRect(
        find.byKey(const ValueKey('mushafContinuousPage')),
      );
      await tester.tapAt(Offset(rect.right - 40, rect.top + 90));
      await tester.pumpAndSettle();
      expect(find.textContaining('الإخلاص'), findsWidgets);
      expect(
        find.byKey(const ValueKey('ayah-action-bookmark')),
        findsOneWidget,
      );
    });

    testWidgets('invalid page jump error is announced as a live region', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpReader(tester, page: 1);
      await tester.tap(find.byKey(const ValueKey('mushaf-jump-page')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '605');
      await tester.tap(find.text('افتح'));
      await tester.pump();
      // الرفض كان نصًا بصريًا فقط: قارئ الشاشة لا يسمع أن
      // القفزة رُفضت ولا لماذا.
      expect(
        tester.getSemantics(find.bySemanticsLabel('أدخل رقم صفحة بين ١ و٦٠٤.')),
        matchesSemantics(
          label: 'أدخل رقم صفحة بين ١ و٦٠٤.',
          isLiveRegion: true,
        ),
      );
      semantics.dispose();
    });
  });

  testWidgets('pages tab: continue button + grid opens the reader', (
    tester,
  ) async {
    final data = (await tester.runAsync(QuranData.load))!;
    final positions = <(int, int)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          // التبويب تمريره الخاص الآن (شبكة كسولة)، لا يُلفّ بتمرير آخر.
          body: MushafPagesTab(
            data: data,
            onPosition: (s, a) => positions.add((s, a)),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('١'), findsOneWidget);
    // فعل رئيسي واحد: إكمال/بدء القراءة؛ لا نص مقدمة ولا حقل قفز
    // هنا (القفز داخل القارئ) — تبسيط 2026-12-21.
    expect(find.byKey(const ValueKey('mushafContinuePage')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.byKey(const ValueKey('mushafContinuePage')));
    await tester.pumpAndSettle();
    expect(find.textContaining('صفحة ١ من ٦٠٤'), findsOneWidget);
    expect(positions, [(1, 1)]);
  });
}
