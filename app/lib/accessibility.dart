/// طبقة إمكانية الوصول لتطبيق «إصغاء» (الطبقة 6).
///
/// أدوات مستقلة عن `main.dart` عمدًا حتى لا يحدث استيراد دائري عند الدمج:
/// `main.dart` يستورد هذا الملف ويمرّر ألوان `Palette` الحالية، أو يستخدم
/// [A11yPalette] الجاهزة هنا (نسخة مرآة من لوحات الثيمات الخمسة الحالية —
/// عند تغيير لون في `main.dart` حدّثه هنا أيضًا، واختبارات التباين ستلتقط
/// أي انحراف يسقط تحت الحد).
///
/// المعايير المعتمدة:
/// - تباين نص أساسي ≥ 4.5:1 (WCAG 2.1 AA)، ونص كبير/أيقونات ≥ 3:1.
/// - هدف لمس ≥ 48×48dp لكل عنصر تفاعلي (Material + WCAG 2.5.8 عمليًا).
/// - احترام تكبير خط النظام حتى 200% دون فيض؛ ما فوق ذلك يُقصّ عند 200%
///   حتى لا تنكسر التخطيطات غير المختبرة فوق هذا الحد.
/// - كل عنصر تفاعلي بلا نص ظاهر يحمل تسمية قارئ شاشة عربية صريحة،
///   ورسائل الحالة تُعلن عبر live region بدل الاعتماد على اللون وحده.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'design_system.dart';

/// ثوابت إمكانية الوصول الموحدة للتطبيق كله.
abstract final class A11y {
  /// الحد الأدنى لهدف اللمس (dp) في البعدين.
  static const double minTouchTarget = 48;

  /// حد تباين WCAG AA للنص العادي.
  static const double minTextContrast = 4.5;

  /// حد تباين WCAG AA للنص الكبير (≥18pt، أو 14pt عريض) والعناصر الرسومية.
  static const double minLargeTextContrast = 3.0;

  /// أعلى تكبير خط مدعوم ومختبَر (200%).
  static const double maxTextScale = 2.0;

  /// من هذا التكبير نفضّل تكديس الأزرار عموديًا بدل صف أفقي ضيق.
  static const double largeTextThreshold = 1.3;

  /// قيود جاهزة لأي هدف لمس.
  static const BoxConstraints touchConstraints = BoxConstraints(
    minWidth: minTouchTarget,
    minHeight: minTouchTarget,
  );

  /// من هذا العرض (dp) الشاشة «واسعة» (تابلت أفقي/نافذة كبيرة):
  /// تنقّل جانبي بدل السفلي الممتد بعرض الشاشة كله.
  static const double wideBreakpoint = 840;

  /// أقصى عرض لعمود المحتوى المقروء (dp). بلا حدّ يتمدد السطر
  /// إلى 1280dp على تابلت أفقي فيصعب تتبّع أوله، وتكبر البطاقات
  /// بلا فائدة؛ 880 يبقي السطر مقروءًا ويترك هامشًا جانبيًا.
  static const double maxContentWidth = 880;
}

/// هل عرض النافذة الحالي واسع (تابلت/عرض كبير)؟
bool isWideScreen(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= A11y.wideBreakpoint;

/// يوسّط [child] ويقصّ عرضه عند [A11y.maxContentWidth] على الشاشات
/// الواسعة، ولا يغيّر شيئًا على الهاتف (العرض أقل من الحد أصلًا).
/// يُستخدم حول قوائم الصفحات وقارئ السورة حتى لا يتمدد طول السطر
/// وهدف اللمس بلا حدّ على التابلت.
class ResponsiveContent extends StatelessWidget {
  const ResponsiveContent({
    super.key,
    required this.child,
    this.maxWidth = A11y.maxContentWidth,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// التباين
// ---------------------------------------------------------------------------

/// نسبة تباين WCAG بين لونين (1:1 إلى 21:1)، بترتيب غير مهم.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

/// هل يجتاز زوج الألوان حد WCAG AA؟ [largeText] للنص الكبير/الأيقونات.
bool meetsWcagAa(Color foreground, Color background, {bool largeText = false}) {
  final limit = largeText ? A11y.minLargeTextContrast : A11y.minTextContrast;
  return contrastRatio(foreground, background) >= limit;
}

/// أفضل لون نص فوق [background] من الأسود/الأبيض (الأعلى تباينًا).
///
/// هذا هو الإصلاح لمواضع «أبيض ثابت فوق primary»: في ثيم night لون primary
/// فاتح، والأبيض فوقه تباينه ~2.1:1 فقط، بينما الأسود ~9.8:1.
Color onColorFor(Color background) =>
    contrastRatio(Colors.black, background) >=
        contrastRatio(Colors.white, background)
    ? Colors.black
    : Colors.white;

/// يعدّل [foreground] تدريجيًا (تغميقًا أو تفتيحًا بحسب الخلفية) حتى يبلغ
/// [target] من التباين فوق [background]، محافظًا على الصبغة قدر الإمكان.
///
/// مفيد للون accent الذهبي حين يُستخدم نصًا: في dawn تباينه ~2.9:1 على
/// الأبيض، فيُغمَّق تلقائيًا إلى أول درجة تجتاز 4.5:1 دون تغيير الهوية.
/// إن تعذّر بلوغ الهدف (هدف مستحيل) يُرجع أفضل ما وصل إليه.
Color ensureContrast(
  Color foreground,
  Color background, {
  double target = A11y.minTextContrast,
}) {
  if (contrastRatio(foreground, background) >= target) return foreground;
  final hsl = HSLColor.fromColor(foreground);
  // خلفية فاتحة -> غمّق النص؛ خلفية داكنة -> فتّحه.
  final darken = background.computeLuminance() > 0.18;
  var best = foreground;
  var bestRatio = contrastRatio(foreground, background);
  for (var i = 1; i <= 50; i++) {
    final delta = i * 0.02;
    final lightness = darken
        ? (hsl.lightness - delta).clamp(0.0, 1.0)
        : (hsl.lightness + delta).clamp(0.0, 1.0);
    final candidate = hsl.withLightness(lightness).toColor();
    final ratio = contrastRatio(candidate, background);
    if (ratio > bestRatio) {
      best = candidate;
      bestRatio = ratio;
    }
    if (ratio >= target) return candidate;
    if (lightness == 0.0 || lightness == 1.0) break;
  }
  return best;
}

/// مثل [ensureContrast] لكن ضد عدة خلفيات معًا (خلفية الصفحة وسطح
/// البطاقة): نص قد يقع على أيٍّ منهما بحسب موضعه، وضمان واحدة لا
/// يضمن الأخرى — accent في paper مثلًا 4.42:1 على السطح و4.06:1
/// على الخلفية، وكلاهما تحت حد النص. التعديلات في اتجاه واحد
/// (تغميق للفاتح/تفتيح للداكن) فتكرار الضمان على كل خلفية يتراكم
/// ولا يلغي بعضه.
Color ensureContrastOnAll(
  Color foreground,
  Iterable<Color> backgrounds, {
  double target = A11y.minTextContrast,
}) {
  var result = foreground;
  for (final background in backgrounds) {
    result = ensureContrast(result, background, target: target);
  }
  return result;
}

// ---------------------------------------------------------------------------
// اللوحات والثيم
// ---------------------------------------------------------------------------

/// لوحة ألوان بلا اعتماد على `main.dart`، بنفس حقول `Palette` هناك.
///
/// القيم الافتراضية أدناه مرآة للوحات الحالية (dawn/night/paper/contrast)
/// حتى تعمل اختبارات التباين على الألوان الفعلية قبل الدمج وبعده.
class A11yPalette {
  const A11yPalette({
    required this.background,
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
    required this.brightness,
  });

  final Color background;
  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;
  final Brightness brightness;

  /// لون accent آمن كنص فوق [surface] (معدَّل تلقائيًا عند الحاجة).
  Color get accentTextOnSurface => ensureContrast(accent, surface);

  /// لون accent آمن كنص فوق [background].
  Color get accentTextOnBackground => ensureContrast(accent, background);

  /// لون النص/الأيقونة فوق زر ممتلئ بلون [primary].
  Color get onPrimary => onColorFor(primary);

  /// لون النص/الأيقونة فوق زر ممتلئ بلون [accent].
  Color get onAccent => onColorFor(accent);

  static const dawn = A11yPalette(
    background: Color(0xFFFBF6EC),
    surface: Color(0xFFFFFFFF),
    primary: Color(0xFF14532D),
    accent: Color(0xFFB08D3C),
    text: Color(0xFF1C2420),
    muted: Color(0xFF5C6B62),
    brightness: Brightness.light,
  );

  static const night = A11yPalette(
    background: Color(0xFF0B1712),
    surface: Color(0xFF13231B),
    primary: Color(0xFF7FBF9A),
    accent: Color(0xFFC9A85C),
    text: Color(0xFFF2EBDD),
    muted: Color(0xFFA8B8AD),
    brightness: Brightness.dark,
  );

  static const paper = A11yPalette(
    background: Color(0xFFF3EAD8),
    surface: Color(0xFFFBF4E4),
    primary: Color(0xFF3E4A3D),
    accent: Color(0xFF8A6D3B),
    text: Color(0xFF2A2418),
    muted: Color(0xFF6E6350),
    brightness: Brightness.light,
  );

  /// ثيم التباين العالي: أسود على أبيض (21:1) وprimary داكن جدًا.
  static const highContrast = A11yPalette(
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    primary: Color(0xFF003B1F),
    accent: Color(0xFF6B4E00),
    text: Color(0xFF000000),
    muted: Color(0xFF333333),
    brightness: Brightness.light,
  );

  /// ثيم تباين عالٍ داكن حقيقي: أبيض على أسود خالص (21:1)، وكل
  /// لون نص/أيقونة فوق الخلفية والسطح ≥12.5:1 (AAA)، لا مجرد night
  /// أغمق. النسب المحسوبة موثقة في اختبارات التباين.
  static const highContrastDark = A11yPalette(
    background: Color(0xFF000000),
    surface: Color(0xFF000000),
    primary: Color(0xFF00E676),
    accent: Color(0xFFFFD600),
    text: Color(0xFFFFFFFF),
    muted: Color(0xFFD9D9D9),
    brightness: Brightness.dark,
  );

  /// كل اللوحات، لاختبارات التباين الشاملة.
  static const all = <String, A11yPalette>{
    'dawn': dawn,
    'night': night,
    'paper': paper,
    'contrast': highContrast,
    'contrastDark': highContrastDark,
  };
}

/// يبني [ThemeData] ميسّرًا من لوحة: ألوان نص صريحة من اللوحة (لا توليد
/// seed قد يخفّض التباين)، أهداف لمس ≥48 لكل الأزرار وأيقوناتها، ومؤشر
/// تركيز واضح. [highContrast] يضيف حدودًا أسمك للبطاقات والحقول،
/// و[boldText] (من إعداد خط النظام العريض) يرفع وزن خطوط الثيم درجة.
ThemeData accessibleTheme(
  A11yPalette palette, {
  bool highContrast = false,
  bool boldText = false,
}) {
  final errorColor = ensureContrast(Colors.red.shade700, palette.surface);
  // حاويات ملوّنة خفيفة من اللوحة نفسها لا من seed: نص اللوحة فوقها
  // يبقى ≥4.5:1 حسابيًا في الثيمات الخمسة، بينما حاويات seed قد
  // تنحرف عن هوية اللوحة (وخصوصًا في التباين العالي حيث يجب أن
  // تبقى الخلفية نقية أبيض/أسود لا درجة مولّدة).
  final primaryContainer = Color.alphaBlend(
    palette.primary.withValues(alpha: 0.16),
    palette.surface,
  );
  final secondaryContainer = Color.alphaBlend(
    palette.accent.withValues(alpha: 0.16),
    palette.surface,
  );
  final errorContainer = Color.alphaBlend(
    errorColor.withValues(alpha: 0.14),
    palette.surface,
  );
  final scheme =
      ColorScheme.fromSeed(
        seedColor: palette.primary,
        brightness: palette.brightness,
      ).copyWith(
        primary: palette.primary,
        onPrimary: palette.onPrimary,
        primaryContainer: primaryContainer,
        onPrimaryContainer: palette.text,
        secondary: palette.accentTextOnSurface,
        onSecondary: onColorFor(palette.accentTextOnSurface),
        secondaryContainer: secondaryContainer,
        onSecondaryContainer: palette.text,
        tertiary: palette.accentTextOnSurface,
        onTertiary: onColorFor(palette.accentTextOnSurface),
        tertiaryContainer: secondaryContainer,
        onTertiaryContainer: palette.text,
        surface: palette.surface,
        onSurface: palette.text,
        onSurfaceVariant: palette.muted,
        surfaceDim: palette.background,
        surfaceBright: palette.surface,
        surfaceContainerLowest: palette.surface,
        surfaceContainerLow: palette.surface,
        surfaceContainer: palette.surface,
        surfaceContainerHigh: palette.surface,
        surfaceContainerHighest: palette.surface,
        // حدود الحقول/البطاقات الافتراضية من seed قد تهبط تحت 3:1
        // كعنصر غير نصي؛ muted يجتازها على الخلفية والسطح في الكل.
        outline: palette.muted,
        outlineVariant: palette.muted,
        inverseSurface: palette.text,
        onInverseSurface: palette.background,
        inversePrimary: ensureContrast(palette.primary, palette.text),
        // أحمر الخطأ الخام يسقط كنص على سطح night (~2.9:1)؛ يُعدَّل
        // حتى يجتاز 4.5:1 على سطح كل لوحة مع الحفاظ على صبغته.
        error: errorColor,
        onError: onColorFor(errorColor),
        errorContainer: errorContainer,
        onErrorContainer: ensureContrast(errorColor, errorContainer),
      );

  const minButton = Size(A11y.minTouchTarget, A11y.minTouchTarget);
  final borderSide = BorderSide(
    color: palette.text,
    width: highContrast ? 2 : 1,
  );

  final theme = ThemeData(
    brightness: palette.brightness,
    scaffoldBackgroundColor: palette.background,
    colorScheme: scheme,
    useMaterial3: true,
    textTheme: DsType.textTheme(palette.text, palette.muted),
    iconTheme: IconThemeData(color: palette.muted, size: 24),
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final platform in TargetPlatform.values)
          platform: DsMotion.pageTransitions,
      },
    ),
    fontFamilyFallback: const ['Noto Naskh Arabic', 'Segoe UI', 'Roboto'],
    // أهداف لمس: لا زر ولا أيقونة-زر أصغر من 48dp مهما صغُر محتواه.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: DsRadius.button),
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.xl,
          vertical: DsSpacing.md,
        ),
        minimumSize: minButton,
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: DsRadius.button),
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.xl,
          vertical: DsSpacing.md,
        ),
        minimumSize: minButton,
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: DsRadius.button),
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.xl,
          vertical: DsSpacing.md,
        ),
        minimumSize: minButton,
        tapTargetSize: MaterialTapTargetSize.padded,
        side: highContrast ? borderSide : null,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: DsRadius.button),
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.xl,
          vertical: DsSpacing.md,
        ),
        minimumSize: minButton,
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: minButton,
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    ),
    // الشرائح التفاعلية: لا visualDensity.compact عليها في الشاشات،
    // حتى لا يصغر هدف لمسها عن 48dp (الافتراضي padded). ألوانها من
    // اللوحة صراحة لا من seed: المختارة primary بنص onPrimary، وغير
    // المختارة سطح بنص اللوحة وحدّ muted (يجتاز 3:1 للحدود في الكل).
    chipTheme: ChipThemeData(
      backgroundColor: palette.surface,
      selectedColor: palette.primary,
      secondarySelectedColor: palette.primary,
      checkmarkColor: palette.onPrimary,
      side: BorderSide(color: palette.muted, width: highContrast ? 2 : 1),
      // fontSize صريح: labelStyle يستبدل افتراضي M3 لا يندمج معه،
      // وبدونه تصغر الشريحة بصريًا.
      labelStyle: TextStyle(
        color: palette.text,
        fontSize: 14,
        height: 1.43,
        fontWeight: FontWeight.w500,
      ),
      secondaryLabelStyle: TextStyle(
        color: palette.onPrimary,
        fontSize: 14,
        height: 1.43,
        fontWeight: FontWeight.w500,
      ),
      brightness: palette.brightness,
    ),
    // أزرار التقسيم (تبويبات المصحف): نفس منطق الشرائح وارتفاع ≥48.
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        minimumSize: minButton,
        tapTargetSize: MaterialTapTargetSize.padded,
        foregroundColor: palette.text,
        selectedForegroundColor: palette.onPrimary,
        selectedBackgroundColor: palette.primary,
        side: BorderSide(color: palette.muted, width: highContrast ? 2 : 1),
      ),
    ),
    // التنقل السفلي: تسمية المختار بنص اللوحة عريضًا، وغير المختار
    // muted (≥4.5:1 على السطح في الثيمات الخمسة)، ومؤشر accent خفيف
    // لا يهبط بنص المختار تحت الحد (مختبَر حسابيًا).
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: palette.surface,
      // في التباين العالي سطح الشريط = الخلفية؛ ظل بلون النص يرسم
      // خط فصل مرئيًا بدل ذوبان الشريط في الشاشة.
      elevation: highContrast ? 4 : null,
      shadowColor: highContrast ? palette.text : null,
      indicatorColor: palette.accent.withValues(alpha: 0.22),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          height: 1.33,
          color: states.contains(WidgetState.selected)
              ? palette.text
              : palette.muted,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? palette.primary
              : palette.muted,
        ),
      ),
    ),
    // التنقل الجانبي على الشاشات الواسعة: نفس ألوان الشريط السفلي
    // ونسبها المختبرة (مختار text عريض على مؤشر accent الشفاف،
    // وغير مختار muted)، حتى لا يولّد seed ألوانًا أضعف على التابلت.
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: palette.surface,
      elevation: highContrast ? 4 : null,
      indicatorColor: palette.accent.withValues(alpha: 0.22),
      selectedLabelTextStyle: TextStyle(
        fontSize: 12,
        height: 1.33,
        color: palette.text,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontSize: 12,
        height: 1.33,
        color: palette.muted,
        fontWeight: FontWeight.w500,
      ),
      selectedIconTheme: IconThemeData(color: palette.primary),
      unselectedIconTheme: IconThemeData(color: palette.muted),
    ),
    // مؤشرات التقدم الافتراضية بلون accent آمن كنص/رسم فوق السطح،
    // لا accent الخام الذي يهبط في dawn إلى ~3.1:1.
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: palette.accentTextOnSurface,
      linearTrackColor: palette.accent.withValues(alpha: 0.18),
      circularTrackColor: palette.accent.withValues(alpha: 0.18),
    ),
    cardTheme: CardThemeData(
      color: palette.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: DsRadius.card,
        side: highContrast ? borderSide : BorderSide(color: palette.muted),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      // تلميح/تسمية/أيقونة الحقل من اللوحة: hint الافتراضي من seed
      // قد يهبط تحت 4.5:1، وحدّ الحقل muted يجتاز 3:1 كعنصر غير نصي
      // حتى يبقى موضع الإدخال مرئيًا على الخلفية لا على السطح فقط.
      hintStyle: TextStyle(color: palette.muted),
      labelStyle: TextStyle(color: palette.text),
      floatingLabelStyle: TextStyle(color: palette.primary),
      prefixIconColor: palette.muted,
      suffixIconColor: palette.muted,
      filled: true,
      fillColor: palette.surface,
      border: OutlineInputBorder(
        borderRadius: DsRadius.input,
        borderSide: highContrast
            ? borderSide
            : BorderSide(color: palette.muted),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: DsRadius.input,
        borderSide: highContrast
            ? borderSide
            : BorderSide(color: palette.muted),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: DsRadius.input,
        borderSide: BorderSide(color: palette.primary, width: 2),
      ),
    ),
    dividerTheme: DividerThemeData(
      // alpha 0.45 كان يهبط بالفاصل إلى 1.9–2.7:1 فيختفي عمليًا
      // لضعيف البصر؛ muted الكامل ≥4.9:1 على الخلفية والسطح.
      color: palette.muted,
    ),
    listTileTheme: ListTileThemeData(
      minTileHeight: A11y.minTouchTarget,
      textColor: palette.text,
      iconColor: palette.muted,
    ),
    // مفاتيح وخانات وسلايدرات من اللوحة لا من seed: الحالة المفعّلة
    // primary (≥7.6:1 على السطح في الكل عدا dawn 9.1) وغير المفعّلة
    // muted بحدّ واضح، فلا تعتمد الحالة على درجة لون خافتة.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? palette.onPrimary
            : palette.muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? palette.primary
            : palette.surface,
      ),
      trackOutlineColor: WidgetStatePropertyAll(palette.muted),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? palette.primary
            : palette.surface,
      ),
      checkColor: WidgetStatePropertyAll(palette.onPrimary),
      side: BorderSide(color: palette.muted, width: highContrast ? 2 : 1.5),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? palette.primary
            : palette.muted,
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: palette.primary,
      inactiveTrackColor: palette.muted,
      thumbColor: palette.primary,
      overlayColor: palette.primary.withValues(alpha: 0.16),
      valueIndicatorColor: palette.primary,
      valueIndicatorTextStyle: TextStyle(color: palette.onPrimary),
    ),
    // الحوارات والأوراق السفلية والقوائم على سطح اللوحة نفسه حتى
    // تبقى نسب النص/الخطأ المحسوبة على السطح صحيحة داخلها أيضًا
    // (افتراضي M3 درجة مولّدة من seed تختلف عن السطح).
    dialogTheme: DialogThemeData(
      backgroundColor: palette.surface,
      titleTextStyle: TextStyle(
        color: palette.text,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: TextStyle(color: palette.text, height: 1.6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DsRadius.lg),
        side: highContrast ? borderSide : BorderSide.none,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: DsRadius.sheet,
        side: highContrast ? borderSide : BorderSide.none,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.surface,
      textStyle: TextStyle(color: palette.text),
    ),
    drawerTheme: DrawerThemeData(backgroundColor: palette.surface),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.background,
      foregroundColor: palette.text,
      elevation: 0,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: palette.text,
      unselectedLabelColor: palette.muted,
      indicatorColor: palette.primary,
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: palette.primary,
      foregroundColor: palette.onPrimary,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: palette.text,
      contentTextStyle: TextStyle(color: palette.background),
      actionTextColor: ensureContrast(palette.accent, palette.text),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: palette.text,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: TextStyle(color: palette.background),
    ),
    // مؤشر تركيز لوحة المفاتيح: alpha 0.24 كان 1.5–1.6:1 فقط
    // فيكاد لا يُرى؛ 0.6 يبلغ ≥3:1 على السطح في الثيمات الخمسة.
    focusColor: palette.primary.withValues(alpha: 0.6),
  );
  if (!boldText) return theme;
  return theme.copyWith(
    textTheme: _bolden(theme.textTheme),
    primaryTextTheme: _bolden(theme.primaryTextTheme),
  );
}

/// يرفع وزن كل نمط في [theme] درجة واحدة (حتى w900) احترامًا لإعداد
/// خط النظام العريض؛ الأنماط بلا وزن صريح تُعامل كـ w400.
TextTheme _bolden(TextTheme theme) {
  TextStyle? bump(TextStyle? style) {
    if (style == null) return null;
    final value = (style.fontWeight ?? FontWeight.w400).value;
    final next = FontWeight.values[((value + 100).clamp(100, 900) ~/ 100) - 1];
    return style.copyWith(fontWeight: next);
  }

  return theme.copyWith(
    displayLarge: bump(theme.displayLarge),
    displayMedium: bump(theme.displayMedium),
    displaySmall: bump(theme.displaySmall),
    headlineLarge: bump(theme.headlineLarge),
    headlineMedium: bump(theme.headlineMedium),
    headlineSmall: bump(theme.headlineSmall),
    titleLarge: bump(theme.titleLarge),
    titleMedium: bump(theme.titleMedium),
    titleSmall: bump(theme.titleSmall),
    bodyLarge: bump(theme.bodyLarge),
    bodyMedium: bump(theme.bodyMedium),
    bodySmall: bump(theme.bodySmall),
    labelLarge: bump(theme.labelLarge),
    labelMedium: bump(theme.labelMedium),
    labelSmall: bump(theme.labelSmall),
  );
}

/// ثيم التباين العالي الجاهز (لوحة contrast + حدود سميكة).
ThemeData highContrastTheme() =>
    accessibleTheme(A11yPalette.highContrast, highContrast: true);

/// ثيم التباين العالي الداكن الجاهز (لوحة contrastDark + حدود سميكة
/// بيضاء تفصل البطاقات عن الخلفية السوداء الخالصة).
ThemeData darkHighContrastTheme() =>
    accessibleTheme(A11yPalette.highContrastDark, highContrast: true);

/// ارتفاع شريط التنقل السفلي عند مقياس خط [textScale].
///
/// الارتفاع الافتراضي 80dp يقصّ التسميات عند تكبير الخط: عند 200%
/// تصل التسمية إلى سطرين/ثلاثة (مثل Recitation) فتتجاوز حد الشريط
/// السفلي وتُقصّ بصريًا رغم غياب أي overflow برمجي. لذا ينمو
/// الارتفاع خطيًا مع المقياس حتى 144dp عند 200%، ويبقى 80dp عند
/// الخط العادي أو المصغّر.
double navigationBarHeightFor(double textScale) {
  if (textScale <= 1) return 80;
  final capped = textScale > A11y.maxTextScale ? A11y.maxTextScale : textScale;
  return 80 + 64 * (capped - 1);
}

// ---------------------------------------------------------------------------
// تكبير الخط وإعدادات النظام
// ---------------------------------------------------------------------------

/// مقياس خط النظام مقصوصًا عند [A11y.maxTextScale] من الأعلى فقط؛
/// التصغير الذي اختاره المستخدم (أقل من 100%) يُحترم كما هو.
TextScaler clampedTextScaler(BuildContext context) =>
    MediaQuery.textScalerOf(context).clamp(maxScaleFactor: A11y.maxTextScale);

/// هل تكبير الخط الحالي كبير بما يستدعي تكديس العناصر عموديًا؟
bool isLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) >= A11y.largeTextThreshold;

/// هل فعّل المستخدم تباينًا عاليًا في نظام التشغيل؟
bool systemHighContrast(BuildContext context) =>
    MediaQuery.highContrastOf(context);

/// هل طلب المستخدم تقليل الحركة؟ (لإيقاف الأنيميشن غير الضروري)
bool systemDisableAnimations(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context);

/// مدة حركة تحترم تقليل حركة النظام: صفر عند طلبه، فتتبدل الشاشات
/// والحالات فورًا بلا انزلاق/تلاشٍ. استخدمها لكل AnimatedSwitcher/
/// AnimatedContainer وتمرير Scrollable.ensureVisible في الشاشات.
Duration motionDuration(BuildContext context, Duration duration) =>
    systemDisableAnimations(context) ? Duration.zero : duration;

/// يغلّف [child] بمقياس خط مقصوص عند 200% — يوضع في `MaterialApp.builder`
/// مع الاتجاه RTL الحالي، فيحترم تكبير النظام حتى الحد المختبَر.
class AccessibleTextScale extends StatelessWidget {
  const AccessibleTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(textScaler: clampedTextScaler(context)),
      child: child,
    );
  }
}

/// صف إجراءات يتكدّس عموديًا عند تكبير الخط أو ضيق العرض، بدل أن يفيض.
///
/// كل زر يأخذ العرض الكامل عند التكديس، فيبقى هدف اللمس واسعًا.
class AdaptiveActions extends StatelessWidget {
  const AdaptiveActions({
    super.key,
    required this.children,
    this.spacing = 12,
    this.stackBelowWidth = 360,
  });

  final List<Widget> children;
  final double spacing;

  /// تحت هذا العرض (dp) تُكدَّس الأزرار حتى بخط عادي.
  final double stackBelowWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack =
            isLargeText(context) || constraints.maxWidth < stackBelowWidth;
        if (!stack) {
          return Row(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(width: spacing),
                Expanded(child: children[i]),
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(height: spacing),
              children[i],
            ],
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// ويدجتات ميسّرة جاهزة
// ---------------------------------------------------------------------------

/// يضمن أن [child] لا يقل عن 48×48dp كهدف لمس، موسّطًا داخله.
class MinTouchTarget extends StatelessWidget {
  const MinTouchTarget({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: A11y.touchConstraints,
      child: Center(widthFactor: 1, heightFactor: 1, child: child),
    );
  }
}

/// زر أيقونة بتسمية قارئ شاشة إلزامية وهدف لمس ≥48dp.
///
/// [label] يظهر tooltip ويُقرأ لقارئ الشاشة؛ لا زر أيقونة بلا تسمية بعد الآن.
class AccessibleIconButton extends StatelessWidget {
  const AccessibleIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected,
    this.color,
    this.tooltip,
  });

  final IconData icon;

  /// تسمية عربية صريحة، مثل «حفظ موضع القراءة».
  final String label;
  final VoidCallback? onPressed;

  /// حالة اختيار اختيارية (مفعّل/غير مفعّل) تُعلن لقارئ الشاشة.
  final bool? selected;
  final Color? color;

  /// نص التلميح المرئي إن اختلف عن [label]؛ التسمية الدلالية تبقى
  /// الأكمل سياقًا (مثل «علامة مرجعية — الآية ٢») والتلميح أقصر.
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    // tooltip وحده يصل لشجرة الدلالات كخاصية tooltip لا كتسمية،
    // وبعض قارئات الشاشة لا تعلنه؛ لذا label صريح مدمج مع دلالات الزر.
    return MergeSemantics(
      child: Semantics(
        label: label,
        selected: selected,
        child: IconButton(
          tooltip: tooltip ?? label,
          isSelected: selected,
          constraints: A11y.touchConstraints,
          style: IconButton.styleFrom(
            minimumSize: const Size(A11y.minTouchTarget, A11y.minTouchTarget),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          icon: Icon(icon, color: color),
          onPressed: onPressed,
        ),
      ),
    );
  }
}

/// بطاقة/صف قابل للضغط بتسمية قارئ شاشة واحدة واضحة وهدف لمس ≥48dp.
///
/// [label] هو ما يُقرأ (بدل قراءة كل نصوص البطاقة متفرقة)، و[hint] يشرح
/// نتيجة الضغط. محتوى [child] البصري يُستبعد من شجرة الدلالات حتى لا
/// يتكرر النطق — فاجعل [label] ملخصًا كاملًا لما يراه المبصر.
class AccessibleTapCard extends StatelessWidget {
  const AccessibleTapCard({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.hint,
    this.selected,
    this.enabled = true,
    this.borderRadius = 16,
  });

  final String label;
  final String? hint;
  final VoidCallback? onTap;
  final Widget child;

  /// حالة اختيار اختيارية تُعلن لقارئ الشاشة (مثل صفحة/رواية مختارة).
  final bool? selected;
  final bool enabled;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final effectiveOnTap = enabled ? onTap : null;
    return Semantics(
      // container: بدونه تندمج التسمية في عقدة الجدّ مع نصوص مجاورة
      // فيُقرأ الزر ضمن فقرة كاملة بدل عنصر مستقل.
      container: true,
      button: true,
      enabled: enabled,
      selected: selected,
      label: label,
      hint: hint,
      onTap: effectiveOnTap,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: effectiveOnTap,
            borderRadius: BorderRadius.circular(borderRadius),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: A11y.minTouchTarget),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// نص حالة يُعلن فور تغيّره لقارئ الشاشة (نتيجة تحليل، عدّاد متبقٍّ، خطأ).
///
/// استخدمه لرسائل الحالة بدل نص عادي لا ينتبه له مستخدم قارئ الشاشة.
class LiveRegionText extends StatelessWidget {
  const LiveRegionText(this.text, {super.key, this.style, this.textAlign});

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      // container حتى يُعلن نص الحالة وحده لا البطاقة المحيطة كلها.
      container: true,
      liveRegion: true,
      child: Text(text, style: style, textAlign: textAlign),
    );
  }
}

/// عنوان قسم يُقرأ كعنوان (heading) في تنقّل قارئ الشاشة بالعناوين.
class AccessibleHeading extends StatelessWidget {
  const AccessibleHeading(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Text(text, style: style ?? Theme.of(context).textTheme.titleLarge),
    );
  }
}
