import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// مراجعة وصولية متخصصة (2026-12-20): عيوب وُجدت وأُصلحت —
/// أحمر/accent خام كنص يسقط AA، حاويات/حوارات من seed، مؤشر
/// تركيز خافت، سلايدرات بلا اسم، تركيز يدخل أقسامًا مخفية،
/// وتبديل تباين النظام أثناء التشغيل لا ينعكس. النسب هنا محسوبة
/// آليًا من ألوان اللوحات الفعلية في الثيمات الخمسة.

void main() {
  group('تباين محسوب — الثيمات الخمسة', () {
    test('ensureContrastOnAll: accent كنص ≥4.5 على الخلفية والسطح معًا', () {
      for (final entry in A11yPalette.all.entries) {
        final p = entry.value;
        final fixed = ensureContrastOnAll(p.accent, [p.background, p.surface]);
        expect(
          contrastRatio(fixed, p.background),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} accent على الخلفية',
        );
        expect(
          contrastRatio(fixed, p.surface),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} accent على السطح',
        );
      }
      // الخام فعلًا ساقط في dawn/paper، فالإصلاح ليس تجميليًا.
      expect(
        contrastRatio(A11yPalette.dawn.accent, A11yPalette.dawn.background),
        lessThan(A11y.minLargeTextContrast),
      );
      expect(
        contrastRatio(A11yPalette.paper.accent, A11yPalette.paper.surface),
        lessThan(A11y.minTextContrast),
      );
    });

    test('حاويات وحدود وخطأ وفاصل ومؤشر تركيز من اللوحة وتجتاز الحد', () {
      for (final entry in A11yPalette.all.entries) {
        final p = entry.value;
        final theme = accessibleTheme(
          p,
          highContrast: entry.key.startsWith('contrast'),
        );
        final scheme = theme.colorScheme;
        // نص على الحاويات الملوّنة ≥4.5:1.
        for (final (fg, bg, name) in [
          (scheme.onPrimaryContainer, scheme.primaryContainer, 'primaryBox'),
          (
            scheme.onSecondaryContainer,
            scheme.secondaryContainer,
            'secondaryBox',
          ),
          (scheme.onErrorContainer, scheme.errorContainer, 'errorBox'),
          (scheme.error, p.surface, 'error'),
          (scheme.onError, scheme.error, 'onError'),
          (scheme.onInverseSurface, scheme.inverseSurface, 'inverse'),
        ]) {
          expect(
            contrastRatio(fg, bg),
            greaterThanOrEqualTo(A11y.minTextContrast),
            reason: '${entry.key} $name',
          );
        }
        // عناصر غير نصية ≥3:1: حدود، فاصل، مسار سلايدر غير مفعّل،
        // ومؤشر التركيز ممزوجًا على السطح.
        final focusBlend = Color.alphaBlend(theme.focusColor, p.surface);
        for (final (fg, bg, name) in [
          (scheme.outline, p.background, 'outline/bg'),
          (scheme.outline, p.surface, 'outline/surface'),
          (theme.dividerTheme.color!, p.background, 'divider/bg'),
          (theme.sliderTheme.inactiveTrackColor!, p.surface, 'sliderInactive'),
          (theme.sliderTheme.activeTrackColor!, p.surface, 'sliderActive'),
          (focusBlend, p.surface, 'focus'),
        ]) {
          expect(
            contrastRatio(fg, bg),
            greaterThanOrEqualTo(A11y.minLargeTextContrast),
            reason: '${entry.key} $name',
          );
        }
        // الحوارات/الأوراق/القوائم على سطح اللوحة نفسه، فتبقى
        // نسب النص والخطأ المحسوبة على السطح صحيحة داخلها.
        expect(theme.dialogTheme.backgroundColor, p.surface);
        expect(theme.bottomSheetTheme.backgroundColor, p.surface);
        expect(theme.popupMenuTheme.color, p.surface);
        expect(scheme.surfaceContainerHigh, p.surface);
        // سناك بار: نص الخلفية على لون النص ≥4.5:1.
        expect(
          contrastRatio(
            theme.snackBarTheme.contentTextStyle!.color!,
            theme.snackBarTheme.backgroundColor!,
          ),
          greaterThanOrEqualTo(A11y.minTextContrast),
          reason: '${entry.key} snackbar',
        );
      }
    });

    test('مفتاح/خانة: المفعّل primary وغير المفعّل حدّ muted واضح', () {
      for (final entry in A11yPalette.all.entries) {
        final p = entry.value;
        final theme = accessibleTheme(p);
        final selected = {WidgetState.selected};
        expect(theme.switchTheme.trackColor!.resolve(selected), p.primary);
        expect(theme.switchTheme.thumbColor!.resolve(selected), p.onPrimary);
        expect(
          theme.switchTheme.trackOutlineColor!.resolve(<WidgetState>{}),
          p.muted,
        );
        expect(theme.checkboxTheme.fillColor!.resolve(selected), p.primary);
        expect(theme.checkboxTheme.checkColor!.resolve(selected), p.onPrimary);
      }
    });
  });

  group('دلالات وتركيز', () {
    testWidgets('سلايدر مسمّى: الاسم يندمج في عقدة السلايدر', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: accessibleTheme(A11yPalette.dawn),
          home: Scaffold(
            body: Semantics(
              label: 'حجم خط المصحف',
              child: Slider(value: 0.5, label: '٢٤', onChanged: (_) {}),
            ),
          ),
        ),
      );
      final node = tester.getSemantics(find.byType(Slider));
      expect(node.label, contains('حجم خط المصحف'));
      handle.dispose();
    });

    testWidgets('أقسام مخفية مستبعدة من التركيز والدلالات', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const MuaalemApp());
      await tester.pump(const Duration(milliseconds: 600));
      // الأقسام المخفية offstage داخل IndexedStack، والباحث
      // الافتراضي يتخطاها أصلًا؛ بلا skipOffstage: false يعدّ
      // صفرًا مهما كان الاستبعاد صحيحًا. والعدّ داخل
      // IndexedStack وحده لأن الإطار يضيف ExcludeFocus خاصة
      // به خارج الأقسام (درج/تنقّل) لا علاقة لها بالعقد هنا.
      Finder inStack(Type type) => find.descendant(
        of: find.byType(IndexedStack),
        matching: find.byType(type, skipOffstage: false),
        skipOffstage: false,
      );
      final excluded = inStack(ExcludeFocus)
          .evaluate()
          .map((e) => e.widget as ExcludeFocus)
          .where((w) => w.excluding)
          .length;
      // أربعة أقسام مخفية من خمسة عند الفتح على الرئيسية،
      // وIndexedStack يضيف استبعاده الخاص فوق استبعادنا
      // الصريح، فالعقد «أربعة على الأقل» لا عدد ويدجت دقيق.
      expect(excluded, greaterThanOrEqualTo(4));
      final semanticsExcluded = inStack(ExcludeSemantics)
          .evaluate()
          .map((e) => e.widget as ExcludeSemantics)
          .where((w) => w.excluding)
          .length;
      expect(semanticsExcluded, greaterThanOrEqualTo(4));
    });

    testWidgets('تبديل تباين النظام أثناء التشغيل ينعكس فورًا', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const MuaalemApp());
      await tester.pump(const Duration(milliseconds: 600));
      Color scaffold() => tester
          .widget<MaterialApp>(find.byType(MaterialApp))
          .theme!
          .scaffoldBackgroundColor;
      expect(scaffold(), A11yPalette.dawn.background);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(highContrast: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      expect(scaffold(), A11yPalette.highContrast.background);
    });
  });
}
