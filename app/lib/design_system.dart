import 'package:material_ui/material_ui.dart';

/// نظام تصميم «إصغاء» المركزي: رموز ومكونات واحدة لكل الشاشات.
///
/// الألوان تأتي من لوحة الثيم (Palette/A11yPalette) عبر
/// [ThemeData.colorScheme]، وهنا تُضبط المسافات وأنصاف الأقطار
/// والخطوط والحركة والمكونات المشتركة حتى لا تخترع كل شاشة
/// مقاساتها. الترحيل تدريجي: الثيم العام يطبّق الرموز على
/// البطاقات والأزرار والحقول والحوارات في كل الشاشات،
/// والمكونات هنا للشاشات التي تبني عناصرها يدويًا.
abstract final class DsSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 28;

  /// حشوة الصفحة القياسية (PageShell).
  static const EdgeInsets page = EdgeInsets.fromLTRB(xl, 18, xl, xxl);

  /// حشوة داخل البطاقة القياسية.
  static const EdgeInsets card = EdgeInsets.all(18);
}

abstract final class DsRadius {
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double pill = 999;

  static BorderRadius get card => BorderRadius.circular(xl);
  static BorderRadius get input => BorderRadius.circular(md);
  static BorderRadius get button => BorderRadius.circular(pill);
  static BorderRadius get sheet =>
      const BorderRadius.vertical(top: Radius.circular(lg));
}

abstract final class DsMotion {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration standard = Duration(milliseconds: 250);
  static const Curve curve = Curves.easeOutCubic;

  /// انتقال صفحة موحّد هادئ: تلاشي مع انزلاق خفيف، ويحترم
  /// تقليل الحركة في نظام التشغيل.
  static PageTransitionsBuilder get pageTransitions =>
      const _DsPageTransitionsBuilder();
}

class _DsPageTransitionsBuilder extends PageTransitionsBuilder {
  const _DsPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final curved = CurvedAnimation(parent: animation, curve: DsMotion.curve);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.02),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

/// مقياس خطوط موحّد. خط المصحف نفسه خارج هذا المقياس.
abstract final class DsType {
  static TextTheme textTheme(Color text, Color muted) => TextTheme(
    headlineLarge: TextStyle(
      fontSize: 30,
      height: 1.35,
      fontWeight: FontWeight.w800,
      color: text,
    ),
    headlineMedium: TextStyle(
      fontSize: 24,
      height: 1.4,
      fontWeight: FontWeight.w800,
      color: text,
    ),
    titleLarge: TextStyle(
      fontSize: 20,
      height: 1.45,
      fontWeight: FontWeight.w700,
      color: text,
    ),
    titleMedium: TextStyle(
      fontSize: 17,
      height: 1.5,
      fontWeight: FontWeight.w700,
      color: text,
    ),
    bodyLarge: TextStyle(fontSize: 17, height: 1.6, color: text),
    bodyMedium: TextStyle(fontSize: 15, height: 1.6, color: text),
    bodySmall: TextStyle(fontSize: 13, height: 1.55, color: muted),
    labelLarge: TextStyle(
      fontSize: 15,
      height: 1.4,
      fontWeight: FontWeight.w700,
      color: text,
    ),
  );
}

/// بطاقة قياسية واحدة: سطح الثيم، نصف قطر موحّد، حدّ مرئي
/// لضعيف البصر، وحشوة موحّدة. بديل البطاقات اليدوية المتفاوتة.
class DsCard extends StatelessWidget {
  const DsCard({super.key, required this.child, this.onTap, this.padding});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final highContrast = scheme.surface == scheme.surfaceDim;
    final card = Material(
      color: scheme.surface,
      borderRadius: DsRadius.card,
      child: InkWell(
        onTap: onTap,
        borderRadius: DsRadius.card,
        child: Container(
          padding: padding ?? DsSpacing.card,
          decoration: BoxDecoration(
            borderRadius: DsRadius.card,
            border: Border.all(
              color: highContrast ? scheme.onSurface : scheme.outline,
              width: highContrast ? 2 : 1,
            ),
          ),
          child: child,
        ),
      ),
    );
    if (onTap == null) return card;
    return Semantics(button: true, child: MergeSemantics(child: card));
  }
}

/// عنوان قسم موحّد مع وصف اختياري وإجراء اختياري.
class DsSectionHeader extends StatelessWidget {
  const DsSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.action,
  });

  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleLarge),
              if (subtitle != null) ...[
                const SizedBox(height: DsSpacing.xs),
                Text(subtitle!, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
        ?action,
      ],
    );
  }
}

/// زر الفعل الرئيسي الواحد في الشاشة.
class DsPrimaryButton extends StatelessWidget {
  const DsPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final child = Text(label);
    return SizedBox(
      width: double.infinity,
      child: icon == null
          ? FilledButton(onPressed: onPressed, child: child)
          : FilledButton.icon(
              onPressed: onPressed,
              icon: Icon(icon),
              label: child,
            ),
    );
  }
}
