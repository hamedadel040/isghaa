import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/quiz_page.dart';

/// مراجعة تصميم الشاشات الأساسية (2026-12-19): تباين الحالات التي
/// كانت تسقط (أبيض ثابت فوق primary الفاتح في night، تدرج شفاف،
/// أحمر خام على سطح داكن)، دلالات الميكروفون/البث، تقليل الحركة،
/// وفيض 200% على عرض هاتف ضيق.

A11yPalette a11yOf(Palette p) => A11yPalette(
  background: p.background,
  surface: p.surface,
  primary: p.primary,
  accent: p.accent,
  text: p.text,
  muted: p.muted,
  brightness: p.brightness,
);

Widget wrap(
  Widget child,
  Palette p, {
  double scale = 1,
  bool disableAnimations = false,
  TextDirection direction = TextDirection.rtl,
}) {
  return MaterialApp(
    theme: accessibleTheme(a11yOf(p)),
    home: MediaQuery(
      data: MediaQueryData(
        textScaler: TextScaler.linear(scale),
        disableAnimations: disableAnimations,
      ),
      child: Directionality(
        textDirection: direction,
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  group('تباين حالات الشاشات الأساسية في الثيمات الأربعة', () {
    test('نص التدرج الأساسي (alpha 0.88) يجتاز 4.5:1 عند الطرفين', () {
      for (final mode in AppThemeMode.values) {
        final p = Palette.of(mode);
        final on = onColorFor(p.primary);
        final end = Color.alphaBlend(
          p.primary.withValues(alpha: 0.88),
          p.background,
        );
        for (final bg in [p.primary, end]) {
          expect(
            contrastRatio(on, bg),
            greaterThanOrEqualTo(A11y.minTextContrast),
            reason: '$mode نص كامل على $bg',
          );
          // النص الصغير بشفافية 0.85 فوق التدرج.
          final small = Color.alphaBlend(on.withValues(alpha: 0.85), bg);
          expect(
            contrastRatio(small, bg),
            greaterThanOrEqualTo(A11y.minTextContrast),
            reason: '$mode نص صغير 0.85 على $bg',
          );
        }
      }
    });

    test('أيقونة الميكروفون المعطلة والمفعلة والتسجيل تجتاز 3:1', () {
      for (final mode in AppThemeMode.values) {
        final p = Palette.of(mode);
        final disabledBg = Color.alphaBlend(
          p.muted.withValues(alpha: 0.45),
          p.surface,
        );
        for (final bg in [disabledBg, p.primary, Colors.red.shade700]) {
          expect(
            contrastRatio(onColorFor(bg), bg),
            greaterThanOrEqualTo(A11y.minTextContrast),
            reason: '$mode أيقونة على $bg',
          );
        }
      }
    });

    test('ثيم الشرائح والتقسيم والتنقل والخطأ من اللوحة ويجتاز الحد', () {
      for (final entry in A11yPalette.all.entries) {
        final p = entry.value;
        final theme = accessibleTheme(p);
        // شريحة مختارة: onPrimary على primary.
        expect(
          contrastRatio(
            theme.chipTheme.secondaryLabelStyle!.color!,
            theme.chipTheme.selectedColor!,
          ),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} chip selected',
        );
        expect(
          contrastRatio(theme.chipTheme.labelStyle!.color!, p.surface),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} chip label',
        );
        expect(
          contrastRatio(theme.chipTheme.side!.color, p.surface),
          greaterThanOrEqualTo(A11y.minLargeTextContrast),
          reason: '${entry.key} chip border',
        );
        // تنقل سفلي: مختار على مؤشر accent الشفاف، وغير مختار muted.
        final indicator = Color.alphaBlend(
          theme.navigationBarTheme.indicatorColor!,
          p.surface,
        );
        final selectedStyle = theme.navigationBarTheme.labelTextStyle!.resolve({
          WidgetState.selected,
        });
        final unselectedStyle = theme.navigationBarTheme.labelTextStyle!
            .resolve({});
        expect(
          contrastRatio(selectedStyle!.color!, indicator),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} nav selected',
        );
        expect(
          contrastRatio(unselectedStyle!.color!, p.surface),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} nav unselected',
        );
        // خطأ وتلميح حقل ومؤشر تقدم.
        expect(
          contrastRatio(theme.colorScheme.error, p.surface),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} error',
        );
        expect(
          contrastRatio(
            theme.inputDecorationTheme.hintStyle!.color!,
            p.surface,
          ),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} hint',
        );
        expect(
          contrastRatio(theme.progressIndicatorTheme.color!, p.surface),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} progress',
        );
      }
    });

    test('خط النظام العريض يرفع وزن خطوط الثيم درجة', () {
      final normal = accessibleTheme(A11yPalette.dawn);
      final bold = accessibleTheme(A11yPalette.dawn, boldText: true);
      expect(
        bold.textTheme.bodyMedium!.fontWeight!.value,
        greaterThan(
          (normal.textTheme.bodyMedium!.fontWeight ?? FontWeight.w400).value,
        ),
      );
      // الوزن فقط يتغير، لا حجم الخط.
      expect(
        bold.textTheme.bodyMedium!.fontSize,
        normal.textTheme.bodyMedium!.fontSize,
      );
    });
  });

  group('تقليل الحركة', () {
    testWidgets('motionDuration صفر عند طلب النظام، والمدة كما هي بدونه', (
      tester,
    ) async {
      late Duration reduced;
      late Duration normal;
      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) {
              reduced = motionDuration(
                context,
                const Duration(milliseconds: 280),
              );
              return const SizedBox.shrink();
            },
          ),
          Palette.dawn,
          disableAnimations: true,
        ),
      );
      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) {
              normal = motionDuration(
                context,
                const Duration(milliseconds: 280),
              );
              return const SizedBox.shrink();
            },
          ),
          Palette.dawn,
        ),
      );
      expect(reduced, Duration.zero);
      expect(normal, const Duration(milliseconds: 280));
    });
  });

  group('دلالات الشاشات الأساسية', () {
    testWidgets('عنوان التسميع heading وجلسة واحدة بمحدد رواية واحد', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        wrap(TasmeePage(palette: Palette.night), Palette.night),
      );
      // انتظار تحميل بيانات المصحف المحلية حتى تظهر الجلسة الحقيقية.
      for (
        var i = 0;
        i < 40 &&
            find.byKey(const ValueKey('tasmeeStartSession')).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      expect(
        tester.getSemantics(find.bySemanticsLabel('التسميع')),
        matchesSemantics(label: 'التسميع', isHeader: true),
      );
      // لا ميكروفون تجريبي وهمي ولا محدد رواية مكرر يربك أول مستخدم.
      expect(find.text('اضغط وابدأ التسميع'), findsNothing);
      expect(find.text('حفص'), findsOneWidget);
      expect(find.byKey(const ValueKey('tasmeeStartSession')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('رواية بلا AI: تنبيه صريح والجلسة اليدوية تبقى', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(TasmeePage(palette: Palette.dawn), Palette.dawn),
      );
      for (var i = 0; i < 40 && find.text('ورش').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      await tester.ensureVisible(find.text('ورش'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('ورش'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('التصحيح الذكي غير متاح'), findsOneWidget);
      // بدء الجلسة اليدوية ما زال ممكنًا؛ المعطّل هو التحليل وحده.
      expect(find.byKey(const ValueKey('tasmeeStartSession')), findsOneWidget);
    });

    testWidgets('أزرار البث معطّلة بصدق: لا مايك وهمي يُفتح', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        wrap(LiveRoomPage(palette: Palette.night), Palette.night),
      );
      await tester.pump();
      final mic = find.bySemanticsLabel('المايك — غير مفعّل بعد');
      expect(mic, findsOneWidget);
      expect(
        tester.getSemantics(mic),
        matchesSemantics(
          label: 'المايك — غير مفعّل بعد',
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
          hasTapAction: false,
        ),
      );
      await tester.ensureVisible(mic);
      await tester.tap(mic, warnIfMissed: false);
      await tester.pump();
      expect(find.bySemanticsLabel('المايك مفتوح'), findsNothing);
      expect(find.textContaining('لا شيخ معتمد متصل بعد'), findsWidgets);
      handle.dispose();
    });

    testWidgets('خطوة اليوم بلا نسبة جاهزية مخترعة', (tester) async {
      await tester.pumpWidget(
        wrap(HomePage(palette: Palette.dawn, onGo: (_) {}), Palette.dawn),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.scrollUntilVisible(
        find.text('خطوة اليوم'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('خطوة اليوم'), findsOneWidget);
      // لا مؤشر تقدم بنسبة ثابتة لا تصف هذا المستخدم.
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });
  });

  group('تكبير خط 200% على هاتف ضيق بلا فيض', () {
    for (final (name, page) in <(String, Widget Function(Palette))>[
      ('الرئيسية', (p) => HomePage(palette: p, onGo: (_) {})),
      ('التسميع', (p) => TasmeePage(palette: p)),
      ('التقدم', (p) => ProgressPage(palette: p)),
      ('المصحف', (p) => MushafPage(palette: p)),
      ('البث', (p) => LiveRoomPage(palette: p)),
      ('الاختبارات', (p) => const QuizPage()),
    ]) {
      testWidgets(name, (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          wrap(page(Palette.night), Palette.night, scale: 2),
        );
        await tester.pump(const Duration(milliseconds: 800));
        expect(tester.takeException(), isNull, reason: name);
      });
    }

    testWidgets('إنجليزية LTR عند 200%: رئيسية وتسميع وبث بلا فيض', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final page in <Widget>[
        HomePage(palette: Palette.paper, onGo: (_) {}),
        TasmeePage(palette: Palette.paper),
        LiveRoomPage(palette: Palette.paper),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: accessibleTheme(a11yOf(Palette.paper)),
            home: AppLanguageScope(
              language: AppLanguage.en,
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Scaffold(body: page),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 800));
        expect(tester.takeException(), isNull, reason: '$page');
      }
    });

    testWidgets('العبادة: بطاقة المواقيت لا تفيض عند 200%', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        wrap(
          WorshipPage(
            palette: Palette.night,
            mode: AppThemeMode.night,
            onThemeChanged: (_) {},
          ),
          Palette.night,
          scale: 2,
        ),
      );
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull);
    });
  });
}
