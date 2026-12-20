import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/settings_page.dart';

/// بند 2 (2026-12-19): ثيم تباين عالٍ داكن حقيقي بنسب محسوبة،
/// قابل للاختيار من الإعدادات ومحفوظ، وإصلاح قصّ شريط التنقل
/// السفلي عند خط 200% (كان الارتفاع الثابت 80dp يقصّ التسميات
/// متعددة الأسطر بصريًا دون أي overflow برمجي).

Widget wrapShell(AppLanguage lang, {double scale = 2, Palette? palette}) {
  final p = palette ?? Palette.contrastDark;
  return MaterialApp(
    theme: accessibleTheme(
      A11yPalette(
        background: p.background,
        surface: p.surface,
        primary: p.primary,
        accent: p.accent,
        text: p.text,
        muted: p.muted,
        brightness: p.brightness,
      ),
      highContrast: true,
    ),
    home: AppLanguageScope(
      language: lang,
      child: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Directionality(
          textDirection: lang.textDirection,
          child: HomeShell(
            palette: p,
            mode: AppThemeMode.contrastDark,
            onThemeChanged: (_) {},
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('تباين الثيم الداكن عالي التباين (نسب محسوبة)', () {
    const p = A11yPalette.highContrastDark;

    test('مرآة Palette.contrastDark في main مطابقة وداكنة', () {
      const m = Palette.contrastDark;
      expect(m.background, p.background);
      expect(m.surface, p.surface);
      expect(m.primary, p.primary);
      expect(m.accent, p.accent);
      expect(m.text, p.text);
      expect(m.muted, p.muted);
      expect(m.brightness, Brightness.dark);
      expect(p.brightness, Brightness.dark);
      expect(Palette.of(AppThemeMode.contrastDark), m);
    });

    test('النص الأساسي 21:1 وبقية الألوان AAA (≥7:1) لا AA فقط', () {
      // أرقام موثقة محسوبة بصيغة WCAG من الألوان نفسها.
      expect(contrastRatio(p.text, p.background), closeTo(21.0, 0.01));
      expect(contrastRatio(p.text, p.surface), closeTo(21.0, 0.01));
      expect(contrastRatio(p.muted, p.background), closeTo(14.88, 0.01));
      expect(contrastRatio(p.primary, p.background), closeTo(12.58, 0.01));
      expect(contrastRatio(p.accent, p.background), closeTo(14.87, 0.01));
      // نص الأزرار الممتلئة أسود فوق primary/accent الساطعين.
      expect(p.onPrimary, Colors.black);
      expect(contrastRatio(p.onPrimary, p.primary), closeTo(12.58, 0.01));
      expect(p.onAccent, Colors.black);
      expect(contrastRatio(p.onAccent, p.accent), closeTo(14.87, 0.01));
      for (final bg in [p.background, p.surface]) {
        for (final fg in [p.text, p.muted, p.primary, p.accent]) {
          expect(
            contrastRatio(fg, bg),
            greaterThanOrEqualTo(7.0),
            reason: '$fg على $bg',
          );
        }
      }
    });

    test('حالات مشتقة: مؤشر التنقل وتدرج البطاقة والخطأ ≥4.5:1', () {
      final theme = darkHighContrastTheme();
      expect(theme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, Colors.black);
      expect(
        contrastRatio(theme.colorScheme.onSurface, theme.colorScheme.surface),
        closeTo(21.0, 0.01),
      );
      // تسمية التنقل المختارة فوق مؤشر accent الشفاف، وأيقونتها.
      final indicator = Color.alphaBlend(
        theme.navigationBarTheme.indicatorColor!,
        p.surface,
      );
      expect(contrastRatio(p.text, indicator), closeTo(13.34, 0.05));
      expect(contrastRatio(p.primary, indicator), closeTo(7.99, 0.05));
      expect(contrastRatio(p.muted, p.surface), greaterThanOrEqualTo(7.0));
      // تدرج بطاقة الرئيسية (alpha 0.88 فوق الأسود) ونصه الصغير 0.85.
      final end = Color.alphaBlend(
        p.primary.withValues(alpha: 0.88),
        p.background,
      );
      expect(contrastRatio(p.onPrimary, end), closeTo(9.65, 0.05));
      final small = Color.alphaBlend(p.onPrimary.withValues(alpha: 0.85), end);
      expect(contrastRatio(small, end), greaterThanOrEqualTo(7.0));
      // لون الخطأ في الثيم معدَّل حتى يجتاز على السطح الأسود.
      expect(
        contrastRatio(theme.colorScheme.error, p.surface),
        greaterThanOrEqualTo(A11y.minTextContrast),
      );
      // حدود البطاقات بيضاء سميكة تفصلها عن الخلفية السوداء.
      final shape = theme.cardTheme.shape! as RoundedRectangleBorder;
      expect(shape.side.color, Colors.white);
      expect(shape.side.width, 2);
    });
  });

  group('اختيار الثيم وحفظه', () {
    test('مفتاح الثيم مسجّل في سجلّ البيانات المحلية ويدخل النسخة', () {
      final item = localDataItemForKey(kThemePrefsKey);
      expect(item, isNotNull);
      expect(item!.inBackup, isTrue);
      expect(item.valueKind, LocalDataValueKind.plainString);
    });

    testWidgets('محفوظ contrastDark يُستعاد عند فتح التطبيق', (tester) async {
      SharedPreferences.setMockInitialValues({kThemePrefsKey: 'contrastDark'});
      await tester.pumpWidget(const MuaalemApp());
      await tester.pump(const Duration(milliseconds: 300));
      final shell = tester.widget<HomeShell>(find.byType(HomeShell));
      expect(shell.mode, AppThemeMode.contrastDark);
      expect(shell.palette.background, Colors.black);
      expect(tester.takeException(), isNull);
    });

    testWidgets('قيمة محفوظة تالفة لا تكسر الفتح وتبقى على الافتراضي', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({kThemePrefsKey: 'bogus'});
      await tester.pumpWidget(const MuaalemApp());
      await tester.pump(const Duration(milliseconds: 300));
      final shell = tester.widget<HomeShell>(find.byType(HomeShell));
      expect(shell.mode, AppThemeMode.dawn);
      expect(tester.takeException(), isNull);
    });

    testWidgets('الاختيار من قسم الثيم في العبادة يُطبَّق ويُحفظ', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      // عرض واسع: غرض الاختبار الاختيار والحفظ، لا تخطيط العبادة
      // (فيه فيض سابق في بطاقة الموقع على عرض هاتف، خارج هذا البند).
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MuaalemApp());
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('العبادة'));
      await tester.pump(const Duration(milliseconds: 800));
      final chip = find.widgetWithText(ChoiceChip, 'تباين عالٍ داكن');
      // تمرير يدوي محدود: scrollUntilVisible قد لا ينتهي مع محتوى
      // العبادة الطويل المتحرك.
      for (var i = 0; i < 30 && chip.evaluate().isEmpty; i++) {
        await tester.drag(
          find.byType(ListView).first,
          const Offset(0, -500),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(chip, findsOneWidget);
      // الشريحة عند حافة الشاشة في قائمة العبادة الطويلة؛ نفعّل
      // رد ندائها مباشرة (الغرض الاختيار والحفظ لا التمرير).
      tester.widget<ChoiceChip>(chip).onSelected?.call(true);
      await tester.pump(const Duration(milliseconds: 300));
      final shell = tester.widget<HomeShell>(find.byType(HomeShell));
      expect(shell.mode, AppThemeMode.contrastDark);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kThemePrefsKey), 'contrastDark');
      expect(tester.takeException(), isNull);
    });

    testWidgets('قسم الثيم في صفحة الإعدادات يختار contrastDark', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsPage(
            themeModeName: 'dawn',
            onThemeModeNameChanged: (name) => chosen = name,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('المظهر'), findsOneWidget);
      final chip = find.widgetWithText(ChoiceChip, 'تباين عالٍ داكن');
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pump();
      expect(chosen, 'contrastDark');
      expect(tester.takeException(), isNull);
    });

    testWidgets('بلا ربط من المنسّق لا يظهر قسم الثيم في الإعدادات', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ChoiceChip, 'تباين عالٍ داكن'), findsNothing);
    });
  });

  group('تنقل عند خط 200% بلا قصّ ولا فيض', () {
    test('ارتفاع الشريط ينمو مع المقياس ويُقصّ عند الحد المختبَر', () {
      expect(navigationBarHeightFor(0.85), 80);
      expect(navigationBarHeightFor(1), 80);
      expect(navigationBarHeightFor(1.5), 112);
      expect(navigationBarHeightFor(2), 144);
      expect(navigationBarHeightFor(3), 144);
    });

    for (final lang in AppLanguage.values) {
      testWidgets('شريط سفلي $lang على 320dp: تسميات كاملة داخل الشريط', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(wrapShell(lang));
        await tester.pump(const Duration(milliseconds: 800));
        expect(tester.takeException(), isNull);
        final barRect = tester.getRect(find.byType(NavigationBar));
        expect(barRect.height, 144);
        for (final label in [
          lang.strings.navHome,
          lang.strings.navMushaf,
          lang.strings.navTasmee,
          lang.strings.navProgress,
          lang.strings.navWorship,
        ]) {
          final rect = tester.getRect(find.text(label).last);
          expect(
            rect.top,
            greaterThanOrEqualTo(barRect.top),
            reason: '$label أعلى الشريط',
          );
          expect(
            rect.bottom,
            lessThanOrEqualTo(barRect.bottom),
            reason: '$label مقصوصة أسفل الشريط',
          );
          expect(rect.left, greaterThanOrEqualTo(barRect.left), reason: label);
          expect(rect.right, lessThanOrEqualTo(barRect.right), reason: label);
        }
        // التنقل الفعلي بين الأقسام الخمسة عند هذا المقياس بلا فيض.
        for (final label in [
          lang.strings.navMushaf,
          lang.strings.navTasmee,
          lang.strings.navProgress,
          lang.strings.navWorship,
          lang.strings.navHome,
        ]) {
          await tester.tap(find.text(label).last, warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 800));
          expect(tester.takeException(), isNull, reason: label);
        }
      });
    }

    testWidgets('درج المجمع عند 200% يفتح ويتمرر بلا فيض', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrapShell(AppLanguage.ar));
      await tester.pump(const Duration(milliseconds: 800));
      tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull);
      expect(find.byType(Drawer), findsOneWidget);
      await tester.dragFrom(const Offset(160, 500), const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull);
    });

    testWidgets('خط عادي: ارتفاع الشريط يبقى 80 كما كان', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrapShell(AppLanguage.ar, scale: 1));
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.getSize(find.byType(NavigationBar)).height, 80);
      expect(tester.takeException(), isNull);
    });
  });
}
