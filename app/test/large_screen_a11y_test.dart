import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// طبقة الوصولية/الأداء — الشاشات الكبرى (2026-12-19):
/// تابلت أفقي 1280×800 وتابلت عمودي 800×1280 وهاتف 360، بخط
/// 100%/200%، مع إرشادات Flutter الآلية (هدف لمس/تسمية/تباين).
/// هذه اختبارات ويدجت على بيئة التطوير، ليست اختبار جهاز حقيقي
/// ولا قارئ شاشة فعلي (TalkBack/VoiceOver ما زالا مطلوبين).

Future<void> pumpApp(
  WidgetTester tester, {
  required Size size,
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // ignore: deprecated_member_use
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(
    // ignore: deprecated_member_use
    tester.platformDispatcher.clearTextScaleFactorTestValue,
  );
  SharedPreferences.setMockInitialValues({});
  // تحميل المصحف بزمن حقيقي قبل الإقلاع: تحميل يبدأ داخل منطقة
  // الزمن الوهمي لاختبار سابق كان يعلق ويسمّم الاختبارات التالية.
  await tester.runAsync(() => QuranData.load());
  await tester.pumpWidget(const MuaalemApp());
  await tester.pump(const Duration(milliseconds: 600));
}

/// بيانات المصحف تُحمَّل كسولًا من asset حقيقي؛ الانتظار بزمن
/// وهمي وحده لا يكفي، فنبدّل بين pump وrunAsync حتى تظهر.
Future<void> waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
  expect(finder, findsWidgets);
}

/// لمس وجهة التنقّل نفسها (جانبي واسعًا، سفلي دون ذلك) لا أي
/// نص مشابه داخل محتوى الصفحة.
Future<void> tapTab(WidgetTester tester, String label) async {
  final nav = find.byType(NavigationRail).evaluate().isNotEmpty
      ? find.byType(NavigationRail)
      : find.byType(NavigationBar);
  await tester.tap(find.descendant(of: nav, matching: find.text(label)));
  await tester.pump(const Duration(milliseconds: 900));
}

void main() {
  group('شاشة واسعة ≥840dp', () {
    testWidgets('تنقّل جانبي بدل السفلي والمحتوى ≤880 موسّطًا', (tester) async {
      await pumpApp(tester, size: const Size(1280, 800));
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      final list = find.byType(ListView).first;
      expect(tester.getSize(list).width, lessThanOrEqualTo(880));
      // موسّط: هامشا اليمين واليسار حول المحتوى متقاربان
      // (الجانبي عند حافة البدء يزيح المركز قليلًا فقط).
      final rect = tester.getRect(list);
      expect(rect.left, greaterThan(88));
      expect(1280 - rect.right, greaterThan(88));
      expect(tester.takeException(), isNull);
    });

    testWidgets('وجهات الجانبي مسماة ومختارها معلن ويبدّل القسم', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, size: const Size(1280, 800));
      final tasmee = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('التسميع'),
      );
      expect(tasmee, findsOneWidget);
      await tester.tap(tasmee);
      // أكمل تحميل المصحف الذي تبدأه جلسة التسميع بزمن حقيقي،
      // وإلا علق في الزمن الوهمي وسمّم تحميل الاختبارات التالية.
      await waitFor(tester, find.text('حفص'));
      await tester.pump(const Duration(milliseconds: 900));
      // عقدة دلالات الوجهة: تسميتها تحمل الاسم وموضعها، ومختارة
      // بعد اللمس، وقابلة للتنفيذ بقارئ الشاشة.
      final node = tester.getSemantics(tasmee);
      expect(node.label, contains('التسميع'));
      expect(
        node,
        matchesSemantics(
          isSelected: true,
          hasSelectedState: true,
          hasTapAction: true,
          hasFocusAction: true,
          isFocusable: true,
        ),
      );
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    testWidgets('خط 200% واسعًا: التبويبات الخمسة بلا فيض', (tester) async {
      await pumpApp(tester, size: const Size(1280, 800), textScale: 2);
      for (final label in ['المصحف', 'التسميع', 'التقدم', 'العبادة']) {
        await tapTab(tester, label);
        // أكمل تحميل asset المصحف بزمن حقيقي عند أول زيارة،
        // وإلا علق التحميل في منطقة الزمن الوهمي وسمّم ما بعده.
        if (label == 'المصحف') {
          await waitFor(tester, find.byType(TextField));
        }
        await tester.pump(const Duration(milliseconds: 900));
        expect(tester.takeException(), isNull, reason: label);
      }
    });

    testWidgets('إرشادات لمس/تسمية/تباين: التبويبات الخمسة عند 200%', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, size: const Size(1280, 800), textScale: 2);
      for (final label in [null, 'المصحف', 'التسميع', 'التقدم', 'العبادة']) {
        if (label != null) {
          await tapTab(tester, label);
          await tester.pump(const Duration(milliseconds: 900));
        }
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      }
      handle.dispose();
    });

    testWidgets('شبكة صفحات المصحف: بلاطات بحد عرض لا 300dp، وبلا فيض 200%', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, size: const Size(1280, 800), textScale: 2);
      await tapTab(tester, 'المصحف');
      await waitFor(tester, find.byType(TextField));
      // عند خط 200% أزرار التقسيم تحت الطية في القائمة الكسولة.
      await tester.scrollUntilVisible(
        find.text('الصفحات'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 300));
      final pages = find.text('الصفحات');
      await tester.tap(pages.first);
      await tester.pump(const Duration(milliseconds: 900));
      expect(tester.takeException(), isNull);
      // بلاطة صفحة واحدة على الأقل مبنية ومسماة لقارئ الشاشة،
      // وعرضها بحدّ البلاطة لا ربع الشاشة.
      final tile = find.bySemanticsLabel(RegExp(r'^صفحة [1١]،'));
      expect(tile, findsOneWidget);
      expect(tester.getSize(tile).width, lessThan(220));
      // تمرير عميق: بلاطات لاحقة (أسماء/أرقام آيات أطول) بلا فيض.
      for (var i = 0; i < 6; i++) {
        await tester.drag(
          find.byType(CustomScrollView).first,
          const Offset(0, -500),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    testWidgets('قارئ السورة واسعًا: سطر الآية ≤880 وبلا فيض', (tester) async {
      await pumpApp(tester, size: const Size(1280, 800), textScale: 2);
      await tapTab(tester, 'المصحف');
      await waitFor(tester, find.byType(TextField));
      await tester.scrollUntilVisible(
        find.textContaining('الفاتحة'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 300));
      final fatiha = find.textContaining('الفاتحة').first;
      await tester.tap(fatiha);
      await tester.pump(const Duration(milliseconds: 900));
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(CustomScrollView).last).width,
        lessThanOrEqualTo(880),
      );
    });
  });

  group('دون نقطة الكسر', () {
    testWidgets('تابلت عمودي 800×1280 بخط 200%: سفلي وبلا فيض', (tester) async {
      await pumpApp(tester, size: const Size(800, 1280), textScale: 2);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      for (final label in ['المصحف', 'التسميع', 'التقدم', 'العبادة']) {
        await tapTab(tester, label);
        await tester.pump(const Duration(milliseconds: 900));
        expect(tester.takeException(), isNull, reason: label);
      }
    });

    testWidgets('هاتف 360 بخط 200%: بلاطات الصفحات بلا فيض', (tester) async {
      await pumpApp(tester, size: const Size(360, 740), textScale: 2);
      await tapTab(tester, 'المصحف');
      await waitFor(tester, find.byType(TextField));
      await tester.scrollUntilVisible(
        find.text('الصفحات'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('الصفحات').first);
      await tester.pump(const Duration(milliseconds: 900));
      expect(tester.takeException(), isNull);
    });

    testWidgets('هاتف 360: سفلي كما كان والمحتوى بعرض الشاشة', (tester) async {
      await pumpApp(tester, size: const Size(360, 740));
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(tester.getSize(find.byType(ListView).first).width, 360);
      expect(tester.takeException(), isNull);
    });
  });

  group('تباين التنقل الجانبي في الثيمات الخمسة', () {
    test('تسمية المختار وغير المختار ≥4.5:1', () {
      for (final entry in A11yPalette.all.entries) {
        final p = entry.value;
        final rail = accessibleTheme(p).navigationRailTheme;
        final indicator = Color.alphaBlend(rail.indicatorColor!, p.surface);
        expect(
          contrastRatio(rail.selectedLabelTextStyle!.color!, indicator),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} rail selected',
        );
        expect(
          contrastRatio(rail.unselectedLabelTextStyle!.color!, p.surface),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} rail unselected',
        );
        expect(
          contrastRatio(rail.selectedIconTheme!.color!, indicator),
          greaterThanOrEqualTo(A11y.minLargeTextContrast),
          reason: '${entry.key} rail icon',
        );
      }
    });
  });

  group('ResponsiveContent', () {
    testWidgets('يقصّ عند 880 واسعًا ولا يغيّر الضيق', (tester) async {
      for (final (width, expected) in [(1280.0, 880.0), (360.0, 360.0)]) {
        tester.view.physicalSize = Size(width, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          const MaterialApp(
            home: ResponsiveContent(
              child: SizedBox(key: ValueKey('c'), width: 2000, height: 10),
            ),
          ),
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('c'))).width,
          expected,
          reason: 'width $width',
        );
      }
    });
  });
}
