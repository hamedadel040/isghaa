import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/mushaf_pages.dart';
import 'package:muaalem_app/quran_data.dart';

/// قياسات تنقّل قارئ المصحف (منطقية في بيئة الاختبار، ليست جهازًا
/// حقيقيًا): فتح سورة طويلة/صفحة، صفحة تالية/سابقة، عناصر مبنية
/// في فهرس السور وشبكة الصفحات، وموضع التمرير بعد التنقل.
/// الأرقام تُطبع قبل/بعد؛ الحدود واسعة عمدًا، وما يُفرض هو
/// الكسل: لا تُبنى 604 بلاطة ولا 114 بطاقة دفعة واحدة.
int _countElements(WidgetTester tester) {
  var count = 0;
  void visit(Element element) {
    count++;
    element.visitChildren(visit);
  }

  tester.binding.rootElement!.visitChildren(visit);
  return count;
}

Widget _scoped(Widget child) => MaterialApp(
  locale: const Locale('ar'),
  supportedLocales: const [Locale('ar'), Locale('en')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: AppLanguageScope(
    language: AppLanguage.ar,
    child: LocalizedDirectionality(language: AppLanguage.ar, child: child),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pageAyahs allocation cost across all 604 pages', () async {
    final data = await QuranData.load();
    var refs = 0;
    final watch = Stopwatch()..start();
    for (var round = 0; round < 20; round++) {
      for (var page = 1; page <= data.pageCount; page++) {
        refs += data.pageAyahs(page).length;
      }
    }
    watch.stop();
    debugPrint(
      'BENCH pageAyahs 20x604 pages: ${watch.elapsedMilliseconds}ms '
      'refs=$refs perCall=${watch.elapsedMicroseconds / (20 * 604)}us',
    );
    expect(refs, 20 * 6236);
  });

  testWidgets('mushaf index (surahs tab) built elements', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(QuranData.load);
    final watch = Stopwatch()..start();
    await tester.pumpWidget(
      _scoped(const Scaffold(body: MushafPage(palette: Palette.dawn))),
    );
    await tester.pump();
    await tester.pump();
    watch.stop();
    debugPrint(
      'BENCH mushaf index surahs: firstFrame=${watch.elapsedMilliseconds}ms '
      'elements=${_countElements(tester)} '
      'texts=${find.byType(Text).evaluate().length}',
    );
    expect(find.byType(TextField), findsOneWidget);
    expect(_countElements(tester), lessThan(4000));
    // آخر سورة غير مبنية قبل التمرير إليها (فهرس كسول).
    expect(find.text('الناس'), findsNothing);
    // تبديل لتبويب الصفحات داخل الشاشة نفسها: شبكة كسولة أيضًا.
    final tabWatch = Stopwatch()..start();
    await tester.tap(find.text('الصفحات'));
    await tester.pump();
    tabWatch.stop();
    debugPrint(
      'BENCH mushaf index switch to pages tab: '
      '${tabWatch.elapsedMilliseconds}ms '
      'elements=${_countElements(tester)}',
    );
    expect(find.text('١'), findsWidgets);
    expect(_countElements(tester), lessThan(4000));
    await tester.tap(find.text('السور'));
    await tester.pump();
    // ضغطة بحث: مسح واحد لكل استعلام، وبناء المرئي فقط.
    final typeWatch = Stopwatch()..start();
    await tester.enterText(find.byType(TextField), 'الحي القيوم');
    await tester.pump();
    typeWatch.stop();
    debugPrint(
      'BENCH mushaf index search keystroke rebuild: '
      '${typeWatch.elapsedMilliseconds}ms '
      'elements=${_countElements(tester)}',
    );
  });

  testWidgets('pages tab grid built elements', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final data = (await tester.runAsync(QuranData.load))!;
    final watch = Stopwatch()..start();
    await tester.pumpWidget(
      _scoped(Scaffold(body: MushafPagesTab(data: data))),
    );
    await tester.pump();
    watch.stop();
    debugPrint(
      'BENCH pages tab: firstFrame=${watch.elapsedMilliseconds}ms '
      'elements=${_countElements(tester)} '
      'texts=${find.byType(Text).evaluate().length}',
    );
    expect(find.text('١'), findsOneWidget);
  });

  testWidgets('page reader next/prev: time, elements, scroll offset', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final data = (await tester.runAsync(QuranData.load))!;
    final positions = <(int, int)>[];
    final watch = Stopwatch()..start();
    await tester.pumpWidget(
      _scoped(
        MushafPageReaderPage(
          data: data,
          initialPage: 50,
          onPosition: (s, a) => positions.add((s, a)),
        ),
      ),
    );
    await tester.pump();
    watch.stop();
    debugPrint(
      'BENCH page reader open p50: firstFrame=${watch.elapsedMilliseconds}ms '
      'elements=${_countElements(tester)}',
    );

    ScrollPosition scrollPosition() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;

    // المستخدم يمرّر لأسفل الصفحة ثم يضغط «التالي»: أين يهبط؟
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
    final beforeTap = scrollPosition().pixels;
    final navWatch = Stopwatch()..start();
    await tester.tap(find.text('التالي'));
    await tester.pump();
    navWatch.stop();
    debugPrint(
      'BENCH page next: ${navWatch.elapsedMilliseconds}ms '
      'offsetBefore=$beforeTap offsetAfter=${scrollPosition().pixels} '
      'elements=${_countElements(tester)} positions=$positions',
    );
    // عنوان الترويسة «صفحة ٥١ من ٦٠٤ · الجزء …» نص واحد بلاحقة
    // الجزء، فالمطابقة جزئية كما في mushaf_pages_test؛ التنقل
    // نفسه مثبت بموضع أول آية في الصفحة الجديدة (٣:١٠).
    expect(find.textContaining('صفحة ٥١ من ٦٠٤'), findsOneWidget);
    expect(positions.last, (3, 10));
    // الهبوط في أعلى الصفحة الجديدة، لا في أسفلها.
    expect(scrollPosition().pixels, 0);
    expect(_countElements(tester), lessThan(1000));

    // تنقلات متعددة متتابعة: لا نمو عناصر محتجزة.
    for (var i = 0; i < 5; i++) {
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
      await tester.tap(find.text('التالي'));
      await tester.pump();
    }
    debugPrint(
      'BENCH page reader after 6 nexts: page=56 '
      'elements=${_countElements(tester)}',
    );
    expect(find.textContaining('صفحة ٥٦ من ٦٠٤'), findsOneWidget);
    // ستة تنقلات متتابعة ولا نمو عناصر محتجزة بلا حدّ.
    expect(positions, hasLength(7));
    expect(scrollPosition().pixels, 0);
    expect(_countElements(tester), lessThan(1000));
  });

  testWidgets('surah reader: next/prev surah in place', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final data = (await tester.runAsync(QuranData.load))!;
    final watch = Stopwatch()..start();
    await tester.pumpWidget(
      _scoped(
        SurahReaderPage(
          palette: Palette.dawn,
          data: data,
          surah: data.surah(2),
        ),
      ),
    );
    await tester.pump();
    watch.stop();
    debugPrint(
      'BENCH surah reader open Baqarah: '
      'firstFrame=${watch.elapsedMilliseconds}ms '
      'elements=${_countElements(tester)}',
    );
    expect(find.textContaining('سورة البقرة'), findsWidgets);

    // التالية في المكان نفسه: بلا رجوع للفهرس، والعنوان والآيات
    // والموضع يتبدلون، والعناصر تبقى بحدود المرئي.
    final navWatch = Stopwatch()..start();
    await tester.tap(find.byKey(const ValueKey('surah-next')));
    await tester.pump();
    navWatch.stop();
    debugPrint(
      'BENCH surah next Baqarah->AalImran: '
      '${navWatch.elapsedMilliseconds}ms '
      'elements=${_countElements(tester)}',
    );
    expect(find.textContaining('سورة آل عمران'), findsWidgets);
    expect(find.textContaining('سورة البقرة'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('surah-previous')));
    await tester.pump();
    expect(find.textContaining('سورة البقرة'), findsWidgets);
  });

  testWidgets('surah reader bounds: first/last disable outward nav', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final data = (await tester.runAsync(QuranData.load))!;
    bool enabled(String key) =>
        tester
            .widget<IconButton>(
              find.descendant(
                of: find.byKey(ValueKey(key)),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed !=
        null;

    await tester.pumpWidget(
      _scoped(
        SurahReaderPage(
          palette: Palette.dawn,
          data: data,
          surah: data.surah(1),
        ),
      ),
    );
    await tester.pump();
    expect(enabled('surah-previous'), isFalse);
    expect(enabled('surah-next'), isTrue);
    // زر نهاية السورة يقود للتالية باسمها (يُبنى عند التمرير إليه).
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('surah-footer-next')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.byKey(const ValueKey('surah-footer-next')), findsOneWidget);
    expect(find.textContaining('السورة التالية'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('surah-footer-next')));
    await tester.pump();
    expect(find.textContaining('سورة البقرة'), findsWidgets);

    await tester.pumpWidget(
      _scoped(
        SurahReaderPage(
          palette: Palette.dawn,
          data: data,
          surah: data.surah(114),
        ),
      ),
    );
    await tester.pump();
    expect(enabled('surah-next'), isFalse);
    expect(enabled('surah-previous'), isTrue);
    expect(find.byKey(const ValueKey('surah-footer-next')), findsNothing);
  });

  testWidgets('pages grid is lazy: last tile built only after scroll', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final data = (await tester.runAsync(QuranData.load))!;
    await tester.pumpWidget(
      _scoped(Scaffold(body: MushafPagesTab(data: data))),
    );
    await tester.pump();
    // قبل الكسل: 604 بلاطة و26917 عنصرًا دفعة واحدة.
    expect(_countElements(tester), lessThan(4000));
    expect(find.text('٦٠٤'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('٦٠٤'),
      800,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 60,
    );
    expect(find.text('٦٠٤'), findsOneWidget);
    debugPrint(
      'BENCH pages tab scrolled to end: elements=${_countElements(tester)}',
    );
    expect(_countElements(tester), lessThan(4000));
  });
}
