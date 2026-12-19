import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/accessibility.dart';

/// اختبارات طبقة إمكانية الوصول: تباين محسوب آليًا، دلالات قارئ شاشة،
/// أهداف لمس ≥48dp، وتكبير خط حتى 200% بلا فيض.

Widget wrap(Widget child, {ThemeData? theme, double textScale = 1}) {
  return MaterialApp(
    theme: theme ?? accessibleTheme(A11yPalette.dawn),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  group('حساب التباين', () {
    test('أسود على أبيض = 21:1، ونفس اللون = 1:1، والترتيب لا يهم', () {
      expect(contrastRatio(Colors.black, Colors.white), closeTo(21, 0.01));
      expect(contrastRatio(Colors.white, Colors.black), closeTo(21, 0.01));
      expect(contrastRatio(Colors.white, Colors.white), closeTo(1, 0.001));
    });

    test(
      'كل لوحة: النص الأساسي والمخفف وprimary ≥4.5:1 على الخلفية والسطح',
      () {
        for (final entry in A11yPalette.all.entries) {
          final p = entry.value;
          for (final bg in [p.background, p.surface]) {
            for (final fg in [p.text, p.muted, p.primary]) {
              expect(
                contrastRatio(fg, bg),
                greaterThanOrEqualTo(A11y.minTextContrast),
                reason: '${entry.key}: $fg على $bg',
              );
            }
          }
          // نص الزر الممتلئ فوق primary.
          expect(
            contrastRatio(p.onPrimary, p.primary),
            greaterThanOrEqualTo(A11y.minTextContrast),
            reason: '${entry.key}: onPrimary',
          );
          // accent بعد التعديل الآمن يصلح نصًا في كل لوحة.
          expect(
            contrastRatio(p.accentTextOnSurface, p.surface),
            greaterThanOrEqualTo(A11y.minTextContrast),
            reason: '${entry.key}: accentTextOnSurface',
          );
          expect(
            contrastRatio(p.accentTextOnBackground, p.background),
            greaterThanOrEqualTo(A11y.minTextContrast),
            reason: '${entry.key}: accentTextOnBackground',
          );
        }
      },
    );

    test('accent الخام يسقط كنص في dawn/paper — لذلك لا يُستخدم خامًا', () {
      // توثيق مقصود للخلل الأصلي: إن تغيّرت الألوان ونجح الخام، حدّث
      // هذا الاختبار وملاحظات الدمج.
      expect(
        contrastRatio(A11yPalette.dawn.accent, A11yPalette.dawn.surface),
        lessThan(A11y.minTextContrast),
      );
      expect(
        contrastRatio(A11yPalette.paper.accent, A11yPalette.paper.surface),
        lessThan(A11y.minTextContrast),
      );
      // وفي night/contrast ينجح خامًا.
      expect(
        meetsWcagAa(A11yPalette.night.accent, A11yPalette.night.surface),
        isTrue,
      );
      expect(
        meetsWcagAa(
          A11yPalette.highContrast.accent,
          A11yPalette.highContrast.surface,
        ),
        isTrue,
      );
    });

    test('أبيض ثابت فوق primary يسقط في night، وonColorFor يختار الأسود', () {
      expect(
        contrastRatio(Colors.white, A11yPalette.night.primary),
        lessThan(A11y.minTextContrast),
      );
      expect(onColorFor(A11yPalette.night.primary), Colors.black);
      expect(onColorFor(A11yPalette.dawn.primary), Colors.white);
      expect(onColorFor(A11yPalette.highContrast.primary), Colors.white);
    });

    test(
      'ensureContrast يغمّق الذهبي حتى يجتاز، ويحفظ الصبغة، ولا يمس الناجح',
      () {
        final fixed = ensureContrast(
          A11yPalette.dawn.accent,
          A11yPalette.dawn.surface,
        );
        expect(
          contrastRatio(fixed, A11yPalette.dawn.surface),
          greaterThanOrEqualTo(A11y.minTextContrast),
        );
        final hueDiff =
            (HSLColor.fromColor(fixed).hue -
                    HSLColor.fromColor(A11yPalette.dawn.accent).hue)
                .abs();
        expect(hueDiff, lessThan(2));

        const passing = Color(0xFF14532D);
        expect(ensureContrast(passing, Colors.white), passing);

        // على خلفية داكنة يفتّح بدل التغميق.
        final lightened = ensureContrast(
          const Color(0xFF3E4A3D),
          A11yPalette.night.background,
        );
        expect(
          contrastRatio(lightened, A11yPalette.night.background),
          greaterThanOrEqualTo(A11y.minTextContrast),
        );
      },
    );

    test('meetsWcagAa يفرّق بين النص العادي والكبير', () {
      // ذهبي dawn على أبيض ~3.1:1: يصلح أيقونة/نصًا كبيرًا لا نصًا عاديًا.
      expect(
        meetsWcagAa(A11yPalette.dawn.accent, Colors.white, largeText: true),
        isTrue,
      );
      expect(meetsWcagAa(A11yPalette.dawn.accent, Colors.white), isFalse);
    });
  });

  group('الثيم الميسّر', () {
    test('ثيم التباين العالي: نص أسود على أبيض 21:1', () {
      final theme = highContrastTheme();
      expect(theme.scaffoldBackgroundColor, Colors.white);
      expect(
        contrastRatio(theme.colorScheme.onSurface, theme.colorScheme.surface),
        closeTo(21, 0.01),
      );
    });

    test('كل لوحة: onSurface وonPrimary في الثيم ≥4.5:1', () {
      for (final entry in A11yPalette.all.entries) {
        final scheme = accessibleTheme(entry.value).colorScheme;
        expect(
          contrastRatio(scheme.onSurface, scheme.surface),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: entry.key,
        );
        expect(
          contrastRatio(scheme.onPrimary, scheme.primary),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: entry.key,
        );
      }
    });

    testWidgets('أزرار الثيم كلها أهداف لمس ≥48dp حتى بتسمية قصيرة', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          Column(
            children: [
              FilledButton(onPressed: () {}, child: const Text('حفظ')),
              OutlinedButton(onPressed: () {}, child: const Text('حفظ')),
              TextButton(onPressed: () {}, child: const Text('حفظ')),
              IconButton(
                tooltip: 'حفظ',
                onPressed: () {},
                icon: const Icon(Icons.bookmark),
              ),
            ],
          ),
        ),
      );
      for (final type in [
        FilledButton,
        OutlinedButton,
        TextButton,
        IconButton,
      ]) {
        final size = tester.getSize(find.byType(type));
        expect(
          size.width,
          greaterThanOrEqualTo(A11y.minTouchTarget),
          reason: '$type عرض',
        );
        expect(
          size.height,
          greaterThanOrEqualTo(A11y.minTouchTarget),
          reason: '$type ارتفاع',
        );
      }
    });
  });

  group('دلالات قارئ الشاشة', () {
    testWidgets('AccessibleIconButton: تسمية وزر وفعل ضغط وحجم ≥48', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      var taps = 0;
      await tester.pumpWidget(
        wrap(
          AccessibleIconButton(
            icon: Icons.bookmark_border,
            label: 'حفظ موضع القراءة',
            onPressed: () => taps++,
          ),
        ),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('حفظ موضع القراءة')),
        matchesSemantics(
          label: 'حفظ موضع القراءة',
          tooltip: 'حفظ موضع القراءة',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      final size = tester.getSize(find.byType(AccessibleIconButton));
      expect(size.width, greaterThanOrEqualTo(A11y.minTouchTarget));
      expect(size.height, greaterThanOrEqualTo(A11y.minTouchTarget));
      await tester.tap(find.bySemanticsLabel('حفظ موضع القراءة'));
      expect(taps, 1);
      handle.dispose();
    });

    testWidgets('AccessibleTapCard: تسمية وتلميح وحالة اختيار وارتفاع ≥48', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      var taps = 0;
      await tester.pumpWidget(
        wrap(
          AccessibleTapCard(
            label: 'صفحة ٥، سورة البقرة، آية ٣٠',
            hint: 'اضغط لفتح الصفحة',
            selected: true,
            onTap: () => taps++,
            child: const Text('٥'),
          ),
        ),
      );
      expect(
        tester.getSemantics(
          find.bySemanticsLabel('صفحة ٥، سورة البقرة، آية ٣٠'),
        ),
        matchesSemantics(
          label: 'صفحة ٥، سورة البقرة، آية ٣٠',
          hint: 'اضغط لفتح الصفحة',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasSelectedState: true,
          isSelected: true,
          hasTapAction: true,
        ),
      );
      // محتوى صغير لكن هدف اللمس لا يقل عن 48 ارتفاعًا.
      expect(
        tester.getSize(find.byType(AccessibleTapCard)).height,
        greaterThanOrEqualTo(A11y.minTouchTarget),
      );
      await tester.tap(find.byType(AccessibleTapCard));
      expect(taps, 1);
      handle.dispose();
    });

    testWidgets('AccessibleTapCard معطلة تُعلن غير مفعّلة ولا تستجيب', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      var taps = 0;
      await tester.pumpWidget(
        wrap(
          AccessibleTapCard(
            label: 'تنزيل السورة',
            enabled: false,
            onTap: () => taps++,
            child: const Text('تنزيل'),
          ),
        ),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('تنزيل السورة')),
        matchesSemantics(
          label: 'تنزيل السورة',
          isButton: true,
          hasEnabledState: true,
        ),
      );
      await tester.tap(find.byType(AccessibleTapCard));
      expect(taps, 0);
      handle.dispose();
    });

    testWidgets('LiveRegionText وAccessibleHeading بدلالتيهما', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        wrap(
          const Column(
            children: [
              AccessibleHeading('نتيجة التسميع'),
              LiveRegionText('المتبقي ٧ من ٣٣'),
            ],
          ),
        ),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('نتيجة التسميع')),
        matchesSemantics(label: 'نتيجة التسميع', isHeader: true),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('المتبقي ٧ من ٣٣')),
        matchesSemantics(label: 'المتبقي ٧ من ٣٣', isLiveRegion: true),
      );
      handle.dispose();
    });

    testWidgets('MinTouchTarget يرفع عنصرًا صغيرًا إلى 48×48', (tester) async {
      await tester.pumpWidget(
        wrap(const MinTouchTarget(child: Icon(Icons.star, size: 16))),
      );
      final size = tester.getSize(find.byType(MinTouchTarget));
      expect(size.width, greaterThanOrEqualTo(A11y.minTouchTarget));
      expect(size.height, greaterThanOrEqualTo(A11y.minTouchTarget));
    });
  });

  group('تكبير خط النظام', () {
    testWidgets('يُحترم حتى 200% ويُقصّ ما فوقه، والتصغير يُحترم', (
      tester,
    ) async {
      Future<double> scaleAt(double system) async {
        late double seen;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(system)),
              child: AccessibleTextScale(
                child: Builder(
                  builder: (context) {
                    seen = MediaQuery.textScalerOf(context).scale(10);
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );
        return seen;
      }

      expect(await scaleAt(1), 10);
      expect(await scaleAt(2), 20);
      expect(await scaleAt(3), 20); // مقصوص عند الحد المختبَر
      expect(await scaleAt(0.85), closeTo(8.5, 0.001)); // تصغير المستخدم
    });

    testWidgets('شاشة نموذجية عند 200% على عرض هاتف: بلا فيض وأزرار مكدسة', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        wrap(
          SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AccessibleHeading('جلسة التسميع'),
                  const LiveRegionText('جارٍ الاستماع… اضغط للإنهاء والتحليل'),
                  const SizedBox(height: 16),
                  AccessibleTapCard(
                    label: 'سورة البقرة، الآيات من ١ إلى ٥',
                    hint: 'اضغط لبدء التسميع',
                    onTap: () {},
                    child: const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('سورة البقرة — الآيات ١ إلى ٥'),
                    ),
                  ),
                  const SizedBox(height: 16),
                  AdaptiveActions(
                    children: [
                      FilledButton(
                        onPressed: () {},
                        child: const Text('إنهاء الجلسة وحفظ التقدم'),
                      ),
                      OutlinedButton(
                        onPressed: () {},
                        child: const Text('إعادة المحاولة من جديد'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          textScale: 2,
        ),
      );

      expect(tester.takeException(), isNull);
      // عند 200% تتكدس الأزرار: الثاني أسفل الأول لا بجواره.
      final first = tester.getTopLeft(find.byType(FilledButton));
      final second = tester.getTopLeft(find.byType(OutlinedButton));
      expect(second.dy, greaterThan(first.dy));
      for (final type in [FilledButton, OutlinedButton]) {
        expect(
          tester.getSize(find.byType(type)).height,
          greaterThanOrEqualTo(A11y.minTouchTarget),
        );
      }
    });

    testWidgets('AdaptiveActions: صف بخط عادي وعرض واسع', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        wrap(
          AdaptiveActions(
            children: [
              FilledButton(onPressed: () {}, child: const Text('حفظ')),
              OutlinedButton(onPressed: () {}, child: const Text('إلغاء')),
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final first = tester.getTopLeft(find.byType(FilledButton));
      final second = tester.getTopLeft(find.byType(OutlinedButton));
      expect(second.dy, first.dy);
      expect(second.dx, isNot(first.dx));
    });
  });
}
