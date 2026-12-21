/// وضع تركيز القراءة وعدم الإزعاج داخل تطبيق «إصغاء».
///
/// ما هنا:
/// - [FocusReadingSettings]: خط أكبر قابل للضبط لوضع التركيز، يُحفظ
///   داخل `AppSettings` القائم (`settings.dart`) فيدخل النسخة
///   الاحتياطية والحذف الشامل من مفتاحه المسجّل نفسه.
/// - [DoNotDisturbSettings]: جدول عدم إزعاج يومي + كتم أثناء جلسة
///   التركيز، يُحفظ داخل `NotificationSettings` القائم
///   (`notifications.dart`) بالمفتاح المسجّل نفسه، ويطبّقه
///   `planNotifications` على إشعارات «إصغاء» وحدها.
/// - [FocusSessionController]: جلسة التركيز الحية في الذاكرة؛ بدؤها
///   وإنهاؤها يُعلمان المنسّق ليعيد جدولة الإشعارات فورًا.
/// - [FocusReadingPage]: قراءة بملء الشاشة تخفي واجهة التطبيق
///   وأشرطة النظام، ولا يبقى ظاهرًا إلا النص وشريط أدوات أدنى فيه
///   خروج واضح وضبط حجم الخط والتنقل بين الصفحات إن وُجد.
/// - [DoNotDisturbCard]: بطاقة ضبط عدم الإزعاج داخل بطاقة الإشعارات.
///
/// حدود صريحة (تظهر في الواجهة نفسها):
/// - عدم الإزعاج هنا يكتم إشعارات «إصغاء» فقط (التذكيرات الذكية
///   وتذكير الورد، وإشعارات الصلاة إن فعّل المستخدم شمولها). لا يكتم
///   إشعارات التطبيقات الأخرى ولا يفعّل وضع عدم إزعاج نظام التشغيل؛
///   ذلك من إعدادات الجهاز وحده.
/// - كتم الجلسة يعمل بإعادة الجدولة عند دخول التركيز: تُستبعد
///   إشعارات «إصغاء» الواقعة حتى [FocusSessionController.maxMute]
///   من بدء الجلسة، وعند الخروج تُعاد الجدولة فتعود الإشعارات
///   المستقبلية. إن قُتل التطبيق أثناء الجلسة بقيت إشعارات تلك
///   النافذة مستبعدة حتى فتح التطبيق التالي وإعادة جدولته، وبعد
///   النافذة تعود الإشعارات المجدولة كما هي دون فتح التطبيق.
/// - تذكير ذكي وقع وقت تسليمه داخل نافذة كتم لا يُرحَّل لما بعدها؛
///   يُقيَّم سببه من جديد في جدولة لاحقة إن بقي قائمًا.
library;

import 'package:flutter/services.dart' show SystemChrome, SystemUiMode;
import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'i18n.dart';
import 'mushaf_pages.dart' show quranFontFamily;
import 'design_system.dart';

// ---------------------------------------------------------------------------
// خط وضع التركيز
// ---------------------------------------------------------------------------

/// خط قراءة وضع التركيز: أكبر من خط المصحف العادي افتراضيًا،
/// وقابل للضبط من شريط أدوات التركيز ومن الإعدادات.
class FocusReadingSettings {
  FocusReadingSettings({
    this.fontSize = defaultFontSize,
    this.lineHeight = defaultLineHeight,
  }) {
    // isFinite أولًا: مقارنات NaN كلها false فكان يمرّ خطًّا
    // NaN إلى TextStyle فينهار العرض بدل رفض الإعداد.
    if (!fontSize.isFinite ||
        fontSize < minFontSize ||
        fontSize > maxFontSize) {
      throw ArgumentError.value(
        fontSize,
        'fontSize',
        'يجب أن يكون $minFontSize..$maxFontSize',
      );
    }
    if (!lineHeight.isFinite ||
        lineHeight < minLineHeight ||
        lineHeight > maxLineHeight) {
      throw ArgumentError.value(
        lineHeight,
        'lineHeight',
        'يجب أن يكون $minLineHeight..$maxLineHeight',
      );
    }
  }

  static const double defaultFontSize = 34;
  static const double minFontSize = 24;
  static const double maxFontSize = 56;

  static const double defaultLineHeight = 2.0;
  static const double minLineHeight = 1.6;
  static const double maxLineHeight = 2.6;

  final double fontSize;
  final double lineHeight;

  TextStyle ayahTextStyle({Color? color}) => TextStyle(
    fontFamily: quranFontFamily,
    fontSize: fontSize,
    height: lineHeight,
    color: color,
  );

  FocusReadingSettings copyWith({
    double? fontSize,
    double? lineHeight,
  }) => FocusReadingSettings(
    // clamp(NaN) يعيد الحد الأقصى في Dart: قيمة تالفة كانت
    // تقفز بالخط لأكبر حجم صامتة؛ تبقى القيمة الحالية.
    fontSize: (fontSize == null || fontSize.isNaN ? this.fontSize : fontSize)
        .clamp(minFontSize, maxFontSize)
        .toDouble(),
    lineHeight:
        (lineHeight == null || lineHeight.isNaN ? this.lineHeight : lineHeight)
            .clamp(minLineHeight, maxLineHeight)
            .toDouble(),
  );

  Map<String, dynamic> toJson() => {
    'fontSize': fontSize,
    'lineHeight': lineHeight,
  };

  /// قراءة متسامحة كبقية مخازن التطبيق: التالف يرجع لافتراضيه،
  /// وخارج النطاق يُقصّ لحدّه.
  static FocusReadingSettings fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return FocusReadingSettings();
    double read(String key, double fallback, double min, double max) {
      final value = json[key];
      if (value is! num || value.isNaN || value.isInfinite) return fallback;
      return value.toDouble().clamp(min, max).toDouble();
    }

    return FocusReadingSettings(
      fontSize: read('fontSize', defaultFontSize, minFontSize, maxFontSize),
      lineHeight: read(
        'lineHeight',
        defaultLineHeight,
        minLineHeight,
        maxLineHeight,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FocusReadingSettings &&
      other.fontSize == fontSize &&
      other.lineHeight == lineHeight;

  @override
  int get hashCode => Object.hash(fontSize, lineHeight);
}

// ---------------------------------------------------------------------------
// عدم الإزعاج داخل التطبيق
// ---------------------------------------------------------------------------

/// إعدادات عدم الإزعاج داخل «إصغاء»: جدول يومي اختياري، وكتم أثناء
/// جلسة تركيز القراءة، وشمول اختياري لإشعارات الصلاة.
///
/// الافتراضي: الجدول مطفأ، والكتم أثناء التركيز مفعّل (هو مقصد وضع
/// التركيز)، وإشعارات الصلاة غير مشمولة حتى يفعّل شمولها المستخدم
/// صراحة فلا يفوته أذان بلا قرار منه.
class DoNotDisturbSettings {
  DoNotDisturbSettings({
    this.scheduleEnabled = false,
    this.startMinuteOfDay = 22 * 60,
    this.endMinuteOfDay = 7 * 60,
    this.muteDuringFocus = true,
    this.includePrayerNotifications = false,
  }) {
    for (final (value, name) in [
      (startMinuteOfDay, 'startMinuteOfDay'),
      (endMinuteOfDay, 'endMinuteOfDay'),
    ]) {
      if (value < 0 || value > 1439) {
        throw ArgumentError.value(value, name, 'يجب أن يكون 0..1439');
      }
    }
  }

  /// جدول يومي مفعّل؟ تساوي البداية والنهاية يعني نافذة فارغة
  /// (لا كتم بالجدول) حتى لو كان المفتاح مفعّلًا.
  final bool scheduleEnabled;

  /// بداية/نهاية الجدول كدقائق من منتصف الليل (0..1439)؛ قد تعبر
  /// النافذة منتصف الليل (٢٢:٠٠–٠٧:٠٠) أو لا تعبره.
  final int startMinuteOfDay;
  final int endMinuteOfDay;

  /// كتم إشعارات «إصغاء» أثناء جلسة تركيز القراءة.
  final bool muteDuringFocus;

  /// شمول إشعارات الصلاة في الكتم (جدولًا وجلسة)؛ مطفأ افتراضيًا.
  final bool includePrayerNotifications;

  bool get scheduleWindowValid => startMinuteOfDay != endMinuteOfDay;

  /// هل يقع [time] داخل نافذة الجدول؟ البداية داخلة والنهاية خارجة.
  bool isScheduledAt(DateTime time) {
    if (!scheduleEnabled || !scheduleWindowValid) return false;
    final minute = time.hour * 60 + time.minute;
    return startMinuteOfDay < endMinuteOfDay
        ? minute >= startMinuteOfDay && minute < endMinuteOfDay
        : minute >= startMinuteOfDay || minute < endMinuteOfDay;
  }

  /// هل يُكتم إشعار «إصغاء» وقتُه [at]؟ [focusMuteUntil] نهاية نافذة
  /// كتم جلسة تركيز حية إن وُجدت (انظر [FocusSessionController]).
  /// إشعارات الصلاة لا تُكتم إلا بـ[includePrayerNotifications].
  bool isMutedAt(
    DateTime at, {
    required bool isPrayer,
    DateTime? focusMuteUntil,
  }) {
    if (isPrayer && !includePrayerNotifications) return false;
    if (isScheduledAt(at)) return true;
    return muteDuringFocus &&
        focusMuteUntil != null &&
        at.isBefore(focusMuteUntil);
  }

  DoNotDisturbSettings copyWith({
    bool? scheduleEnabled,
    int? startMinuteOfDay,
    int? endMinuteOfDay,
    bool? muteDuringFocus,
    bool? includePrayerNotifications,
  }) => DoNotDisturbSettings(
    scheduleEnabled: scheduleEnabled ?? this.scheduleEnabled,
    startMinuteOfDay: startMinuteOfDay ?? this.startMinuteOfDay,
    endMinuteOfDay: endMinuteOfDay ?? this.endMinuteOfDay,
    muteDuringFocus: muteDuringFocus ?? this.muteDuringFocus,
    includePrayerNotifications:
        includePrayerNotifications ?? this.includePrayerNotifications,
  );

  Map<String, dynamic> toJson() => {
    'scheduleEnabled': scheduleEnabled,
    'startMinuteOfDay': startMinuteOfDay,
    'endMinuteOfDay': endMinuteOfDay,
    'muteDuringFocus': muteDuringFocus,
    'includePrayerNotifications': includePrayerNotifications,
  };

  /// قراءة متسامحة: إعدادات قديمة بلا قسم عدم إزعاج ترجع للافتراضي
  /// (جدول مطفأ، كتم تركيز مفعّل، صلاة غير مشمولة).
  static DoNotDisturbSettings fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return DoNotDisturbSettings();
    int intIn(Object? value, int fallback) =>
        value is int && value >= 0 && value <= 1439 ? value : fallback;
    return DoNotDisturbSettings(
      scheduleEnabled: json['scheduleEnabled'] == true,
      startMinuteOfDay: intIn(json['startMinuteOfDay'], 22 * 60),
      endMinuteOfDay: intIn(json['endMinuteOfDay'], 7 * 60),
      muteDuringFocus: json['muteDuringFocus'] != false,
      includePrayerNotifications: json['includePrayerNotifications'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DoNotDisturbSettings &&
      other.scheduleEnabled == scheduleEnabled &&
      other.startMinuteOfDay == startMinuteOfDay &&
      other.endMinuteOfDay == endMinuteOfDay &&
      other.muteDuringFocus == muteDuringFocus &&
      other.includePrayerNotifications == includePrayerNotifications;

  @override
  int get hashCode => Object.hash(
    scheduleEnabled,
    startMinuteOfDay,
    endMinuteOfDay,
    muteDuringFocus,
    includePrayerNotifications,
  );
}

// ---------------------------------------------------------------------------
// جلسة التركيز الحية
// ---------------------------------------------------------------------------

/// جلسة تركيز القراءة الحية (في الذاكرة فقط؛ لا تُحفظ ولا تدخل
/// النسخة الاحتياطية — المحفوظ هو التفضيلات لا الجلسة).
///
/// عند البدء تُحسب نهاية نافذة الكتم [muteUntil] = البدء +
/// [maxMute]، ويُعلَم المنسّق عبر [onSessionChanged] ليعيد جدولة
/// إشعارات «إصغاء» مستبعدًا ما داخل النافذة؛ وعند الإنهاء يعيد
/// الجدولة فتعود الإشعارات المستقبلية. النافذة المحدودة مقصودة:
/// جلسة تُركت مفتوحة أو قُتل التطبيق أثناءها لا تكتم إشعارات
/// أيام قادمة كلها.
class FocusSessionController extends ChangeNotifier {
  FocusSessionController({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static final FocusSessionController instance = FocusSessionController();

  /// أقصى نافذة كتم لجلسة واحدة من بدئها.
  static const Duration maxMute = Duration(hours: 12);

  final DateTime Function() _clock;

  /// يُستدعى بعد بدء الجلسة وإنهائها؛ المنسّق في main يربطه بإعادة
  /// جدولة الإشعارات من الحالة المحفوظة.
  void Function()? onSessionChanged;

  DateTime? _startedAt;

  bool get active => _startedAt != null;
  DateTime? get startedAt => _startedAt;

  /// نهاية نافذة كتم الجلسة الحية، أو null بلا جلسة.
  DateTime? get muteUntil => _startedAt?.add(maxMute);

  void start() {
    if (active) return;
    _startedAt = _clock();
    notifyListeners();
    onSessionChanged?.call();
  }

  void end() {
    if (!active) return;
    _startedAt = null;
    notifyListeners();
    onSessionChanged?.call();
  }
}

// ---------------------------------------------------------------------------
// محتوى صفحة التركيز
// ---------------------------------------------------------------------------

/// آية واحدة في عرض التركيز، مع عنوان سورة اختياري يسبقها.
class FocusAyah {
  const FocusAyah({required this.text, required this.number, this.heading});

  final String text;
  final int number;
  final String? heading;
}

/// محتوى معروض في التركيز: عنوان (سورة/صفحة) وآياته. التنقل بين
/// الصفحات يعيد محتوى جديدًا من القارئ المضيف.
class FocusContent {
  const FocusContent({
    required this.title,
    required this.ayahs,
    this.hasPrevious = true,
    this.hasNext = true,
  });

  final String title;
  final List<FocusAyah> ayahs;

  /// هل توجد صفحة سابقة/تالية فعلًا؟ عند أول/آخر صفحة يُعطَّل
  /// الزر بدل زر حيّ يضغطه المستخدم فلا يحدث شيء ولا يُعلَن سبب.
  final bool hasPrevious;
  final bool hasNext;
}

/// ألوان عرض التركيز، تُبنى من لوحة التطبيق عند الربط.
class FocusPalette {
  const FocusPalette({
    required this.background,
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
  });

  final Color background;
  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;

  static FocusPalette of(BuildContext context, FocusPalette? p) {
    if (p != null) return p;
    final scheme = Theme.of(context).colorScheme;
    return FocusPalette(
      background: scheme.surface,
      surface: scheme.surfaceContainerLow,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }
}

/// قراءة تركيز بملء الشاشة: لا شريط تطبيق ولا تنقل سفلي، وأشرطة
/// النظام مخفية (immersive) ما دامت الصفحة مفتوحة، وتُستعاد عند
/// الخروج. الظاهر: النص، وعنوان صغير، وشريط أدوات أدنى واحد فيه
/// خروج واضح بأيقونة ونص، وإنقاص/زيادة خط التركيز، والسابق/التالي
/// إن مرّرهما المضيف. دخول الصفحة يبدأ جلسة [FocusSessionController]
/// وخروجها ينهيها، فيُكتم ما ضبطه المستخدم في عدم الإزعاج.
///
/// [onSettingsChanged] يحفظ تفضيل الخط محليًا عند المضيف؛ الصفحة
/// نفسها لا تملك تخزينًا.
class FocusReadingPage extends StatefulWidget {
  const FocusReadingPage({
    super.key,
    required this.content,
    this.palette,
    this.settings,
    this.onSettingsChanged,
    this.onPrevious,
    this.onNext,
    this.sessionController,
    this.mutedNote,
  });

  final FocusContent content;
  final FocusPalette? palette;
  final FocusReadingSettings? settings;
  final ValueChanged<FocusReadingSettings>? onSettingsChanged;

  /// محتوى الصفحة السابقة/التالية، أو null عند أول/آخر صفحة.
  /// إعادة null تعني لا تنقل في هذا الاتجاه.
  final FocusContent? Function()? onPrevious;
  final FocusContent? Function()? onNext;

  /// جلسة التركيز؛ الافتراضي المفردة المشتركة مع المنسّق.
  final FocusSessionController? sessionController;

  /// ملحوظة كتم صادقة يعرضها المضيف إن كان الكتم مفعّلًا فعلًا
  /// (مثلًا «إشعارات إصغاء مكتومة أثناء التركيز»)؛ null تخفيها.
  final String? mutedNote;

  @override
  State<FocusReadingPage> createState() => _FocusReadingPageState();
}

class _FocusReadingPageState extends State<FocusReadingPage> {
  late FocusContent _content = widget.content;
  late FocusReadingSettings _settings =
      widget.settings ?? FocusReadingSettings();
  final _scrollController = ScrollController();

  FocusSessionController get _session =>
      widget.sessionController ?? FocusSessionController.instance;

  @override
  void initState() {
    super.initState();
    _session.start();
    // ملء شاشة حقيقي: إخفاء شريطي الحالة والتنقل في النظام.
    // السحب من الحافة يظهرهما مؤقتًا (immersiveSticky) فلا يُحبس
    // المستخدم، وزر الخروج الظاهر هو طريق الخروج الأساسي.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _session.end();
    _scrollController.dispose();
    super.dispose();
  }

  void _exit() => Navigator.of(context).pop();

  void _changeFont(double delta) {
    final next = _settings.copyWith(fontSize: _settings.fontSize + delta);
    if (next == _settings) return;
    setState(() => _settings = next);
    widget.onSettingsChanged?.call(next);
  }

  void _go(FocusContent? Function()? load) {
    final next = load?.call();
    if (next == null) return;
    setState(() => _content = next);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final p = FocusPalette.of(context, widget.palette);
    final language = context.language;
    // نص الآية بخط كبير أصلًا؛ تباينه لون النص الأساسي على الخلفية
    // في كل الثيمات (مختبَر في اختبارات التباين القائمة).
    return Directionality(
      textDirection: language.textDirection,
      child: Scaffold(
        backgroundColor: p.background,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // العنوان والملحوظة والآيات في تمرير واحد: عند تكبير
              // خط النظام ٢٠٠٪ على شاشة ضيقة لا يفيض التخطيط،
              // وشريط الأدوات وحده ثابت أسفل الشاشة.
              Expanded(
                child: ListView(
                  key: const ValueKey('focus-ayahs'),
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        _content.title,
                        key: const ValueKey('focus-title'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: ensureContrast(p.primary, p.background),
                        ),
                      ),
                    ),
                    if (widget.mutedNote != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: LiveRegionText(
                          widget.mutedNote!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.6,
                            color: ensureContrast(p.muted, p.background),
                          ),
                        ),
                      ),
                    const SizedBox(height: DsSpacing.md),
                    for (final ayah in _content.ayahs) ...[
                      if (ayah.heading != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 16, bottom: 8),
                          child: Semantics(
                            header: true,
                            child: Text(
                              ayah.heading!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: ensureContrast(p.primary, p.background),
                              ),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Directionality(
                          textDirection: TextDirection.rtl,
                          child: Text(
                            // رقم الآية بأرقام لغة الواجهة كبقية
                            // قارئ المصحف، لا غربية دائمًا.
                            '${ayah.text}  ۝${language.digits(ayah.number)}',
                            style: _settings.ayahTextStyle(color: p.text),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              // شريط الأدوات الأدنى الوحيد: خروج واضح أولًا، ثم الخط
              // والتنقل. يلتف عند تكبير خط النظام حتى ٢٠٠٪ بدل الفيض.
              Container(
                decoration: BoxDecoration(
                  color: p.surface,
                  border: Border(
                    top: BorderSide(color: p.accent.withValues(alpha: 0.25)),
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: DsSpacing.sm,
                  runSpacing: DsSpacing.sm,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('focus-exit'),
                      onPressed: _exit,
                      icon: const Icon(Icons.fullscreen_exit),
                      label: Text('خروج من وضع التركيز'.tr(language)),
                      style: FilledButton.styleFrom(
                        backgroundColor: p.primary,
                        foregroundColor: onColorFor(p.primary),
                        minimumSize: const Size(0, A11y.minTouchTarget),
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                      ),
                    ),
                    AccessibleIconButton(
                      label: 'إنقاص خط التركيز'.tr(language),
                      icon: Icons.text_decrease,
                      color: ensureContrast(p.primary, p.surface),
                      onPressed:
                          _settings.fontSize > FocusReadingSettings.minFontSize
                          ? () => _changeFont(-2)
                          : null,
                    ),
                    Semantics(
                      label: 'حجم خط التركيز {0}'.trf(language, [
                        language.digits(_settings.fontSize.round()),
                      ]),
                      child: ExcludeSemantics(
                        child: Text(
                          language.digits(_settings.fontSize.round()),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: p.text,
                          ),
                        ),
                      ),
                    ),
                    AccessibleIconButton(
                      label: 'زيادة خط التركيز'.tr(language),
                      icon: Icons.text_increase,
                      color: ensureContrast(p.primary, p.surface),
                      onPressed:
                          _settings.fontSize < FocusReadingSettings.maxFontSize
                          ? () => _changeFont(2)
                          : null,
                    ),
                    if (widget.onPrevious != null)
                      AccessibleIconButton(
                        key: const ValueKey('focus-previous'),
                        label: context.strings.commonPrevious,
                        icon: language.backChevron,
                        color: ensureContrast(p.primary, p.surface),
                        onPressed: _content.hasPrevious
                            ? () => _go(widget.onPrevious)
                            : null,
                      ),
                    if (widget.onNext != null)
                      AccessibleIconButton(
                        key: const ValueKey('focus-next'),
                        label: context.strings.commonNext,
                        icon: language.forwardChevron,
                        color: ensureContrast(p.primary, p.surface),
                        onPressed: _content.hasNext
                            ? () => _go(widget.onNext)
                            : null,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// بطاقة عدم الإزعاج
// ---------------------------------------------------------------------------

String _formatMinuteOfDay(int minuteOfDay, AppLanguage language) {
  final hour24 = minuteOfDay ~/ 60;
  final minute = (minuteOfDay % 60).toString().padLeft(2, '0');
  // Indonesian: 24-hour with dot separator, no suffix.
  if (language == AppLanguage.id) {
    return '${hour24.toString().padLeft(2, '0')}.$minute';
  }
  var hour = hour24 % 12;
  if (hour == 0) hour = 12;
  final suffix = language == AppLanguage.en
      ? (hour24 < 12 ? 'AM' : 'PM')
      : (hour24 < 12 ? 'ص' : 'م');
  return language.digits('$hour:$minute $suffix');
}

/// بطاقة ضبط عدم الإزعاج داخل التطبيق، تُوضع داخل بطاقة الإشعارات.
/// النص يصرّح بالحد: إشعارات «إصغاء» وحدها، لا تطبيقات أخرى ولا
/// وضع عدم إزعاج نظام التشغيل.
class DoNotDisturbCard extends StatelessWidget {
  const DoNotDisturbCard({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  final DoNotDisturbSettings settings;
  final ValueChanged<DoNotDisturbSettings> onChanged;

  Future<void> _pickTime(
    BuildContext context, {
    required int initialMinuteOfDay,
    required ValueChanged<int> onPicked,
  }) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: initialMinuteOfDay ~/ 60,
        minute: initialMinuteOfDay % 60,
      ),
    );
    if (picked != null) onPicked(picked.hour * 60 + picked.minute);
  }

  @override
  Widget build(BuildContext context) {
    final language = context.language;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'عدم الإزعاج داخل إصغاء'.tr(language),
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: DsSpacing.xs),
        Text(
          'يكتم إشعارات إصغاء وحدها: التذكيرات الهادئة الذكية وتذكير الورد. لا يكتم إشعارات التطبيقات الأخرى ولا يفعّل وضع عدم إزعاج نظام التشغيل؛ ذلك من إعدادات جهازك.'
              .tr(language),
          style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
        ),
        SwitchListTile(
          key: const ValueKey('dnd-during-focus'),
          contentPadding: EdgeInsets.zero,
          title: Text('الكتم أثناء وضع تركيز القراءة'.tr(language)),
          subtitle: Text(
            'عند دخول التركيز تُستبعد إشعارات إصغاء القادمة، وتعود عند الخروج منه.'
                .tr(language),
          ),
          value: settings.muteDuringFocus,
          onChanged: (enabled) =>
              onChanged(settings.copyWith(muteDuringFocus: enabled)),
        ),
        SwitchListTile(
          key: const ValueKey('dnd-schedule'),
          contentPadding: EdgeInsets.zero,
          title: Text('جدول عدم إزعاج يومي'.tr(language)),
          subtitle: Text(
            settings.scheduleEnabled
                ? 'من {0} إلى {1} كل يوم'.trf(language, [
                    _formatMinuteOfDay(settings.startMinuteOfDay, language),
                    _formatMinuteOfDay(settings.endMinuteOfDay, language),
                  ])
                : 'كتم إشعارات إصغاء في ساعات تختارها كل يوم.'.tr(language),
          ),
          value: settings.scheduleEnabled,
          onChanged: (enabled) =>
              onChanged(settings.copyWith(scheduleEnabled: enabled)),
        ),
        if (settings.scheduleEnabled) ...[
          if (!settings.scheduleWindowValid)
            LiveRegionText(
              'بداية الجدول ونهايته متساويتان، فلن يُكتم شيء بالجدول. اختر وقتين مختلفين.'
                  .tr(language),
              style: theme.textTheme.bodySmall?.copyWith(
                height: 1.6,
                color: ensureContrast(
                  theme.colorScheme.error,
                  theme.colorScheme.surface,
                ),
              ),
            ),
          Wrap(
            spacing: DsSpacing.sm,
            children: [
              TextButton.icon(
                key: const ValueKey('dnd-pick-start'),
                icon: const Icon(Icons.nightlight_outlined),
                label: Text('اختر بداية الجدول'.tr(language)),
                onPressed: () => _pickTime(
                  context,
                  initialMinuteOfDay: settings.startMinuteOfDay,
                  onPicked: (minute) =>
                      onChanged(settings.copyWith(startMinuteOfDay: minute)),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('dnd-pick-end'),
                icon: const Icon(Icons.wb_sunny_outlined),
                label: Text('اختر نهاية الجدول'.tr(language)),
                onPressed: () => _pickTime(
                  context,
                  initialMinuteOfDay: settings.endMinuteOfDay,
                  onPicked: (minute) =>
                      onChanged(settings.copyWith(endMinuteOfDay: minute)),
                ),
              ),
            ],
          ),
        ],
        SwitchListTile(
          key: const ValueKey('dnd-include-prayer'),
          contentPadding: EdgeInsets.zero,
          title: Text('شمول إشعارات الصلاة في الكتم'.tr(language)),
          subtitle: Text(
            'مطفأ افتراضيًا حتى لا يفوتك أذان. فعّله فقط إن أردت كتم إشعارات الصلاة أيضًا أثناء الجدول والتركيز.'
                .tr(language),
          ),
          value: settings.includePrayerNotifications,
          onChanged: (enabled) =>
              onChanged(settings.copyWith(includePrayerNotifications: enabled)),
        ),
      ],
    );
  }
}
