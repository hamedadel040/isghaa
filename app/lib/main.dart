import 'dart:async' show Timer, unawaited;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'design_system.dart';
import 'data_migrations.dart' show runLocalDataMigrationsAtStartup;
import 'safe_prefs.dart';

import 'about_page.dart';
import 'app_update.dart';
import 'adhkar.dart';
import 'hifz_ai_signal.dart';
import 'hifz_plan.dart';
import 'hifz_today_page.dart';
import 'kids_page.dart';
import 'location.dart';
import 'mutashabihat.dart';
import 'notifications.dart';
import 'analysis_client.dart';
import 'local_store.dart';
import 'memory_caches.dart';
import 'mushaf_pages.dart';
import 'prayer_times.dart';
import 'qibla.dart';
import 'recording.dart';
import 'quran_data.dart';
import 'tasmee_session.dart';
import 'wird.dart';
import 'hadith_page.dart';
import 'tajweed_page.dart';
import 'tafsir_page.dart';
import 'quiz_page.dart';
import 'family_page.dart' as family_ui;
import 'account_recovery_client.dart'
    show
        kPasswordResetRedirectFromEnv,
        parsePasswordResetRedirect,
        passwordResetLinkFromRouteName;
import 'password_reset_page.dart';
import 'dev_endpoint.dart';
import 'hijri_page.dart';
import 'knowledge_page.dart';
import 'zakat_page.dart';
import 'accessibility.dart';
import 'settings_page.dart';
import 'unified_search_page.dart';
import 'volunteers_page.dart';
import 'i18n.dart';
import 'language_switcher.dart';
import 'circles_page.dart';
import 'stats.dart'
    show
        StatsEvent,
        StatsKind,
        recordStatsEvent,
        removeLastStatsEvent,
        tasmeeSessionStatsEvent;
import 'stats_page.dart';
import 'riwayat_page.dart';
import 'translation_page.dart';
import 'local_player_page.dart';
import 'onboarding.dart';
import 'session_tip.dart';
import 'content_packs_page.dart';
import 'error_stats_page.dart';
import 'focus_mode.dart';
import 'settings.dart'
    show
        AppSettings,
        MushafTextSettings,
        SharedPrefsSettingsStore,
        kDrawerFavoriteSectionIds,
        kDrawerFavoritesKey,
        sanitizedDrawerFavorites;

// تطبيق حفظ قرآن مجاني بالكامل بلا إعلانات ولا اشتراكات — AGPLv3
// النسخة الأولى: الهيكل والتصميم والأقسام الخمسة، بلا حسابات، والتقدم محلي.

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // ترقية مخطط البيانات المحلية قبل أي قراءة حالة: نسخة قبل
  // الترقية، سلسلة خطوات متسلسلة، تراجع كامل عند الفشل، ولا
  // لمس لبيانات أحدث من هذا الإصدار (data_migrations.dart).
  // لا يرمي أبدًا ولا يمنع فتح التطبيق مهما كانت النتيجة؛
  // التقرير بلا قيم بيانات فيصلح لسجل تشخيصي.
  final migration = await runLocalDataMigrationsAtStartup();
  if (!migration.ok) {
    debugPrint(
      'ترقية البيانات المحلية: ${migration.outcome.name} '
      'من ${migration.fromVersion} إلى ${migration.toVersion} '
      '(${migration.errorKind})؛ التطبيق يكمل بالبيانات الحالية.',
    );
  }
  // بدء جلسة تركيز القراءة وإنهاؤها يعيدان جدولة إشعارات «إصغاء»
  // فورًا: الدخول يستبعد ما داخل نافذة الكتم، والخروج يعيد
  // الإشعارات المستقبلية (انظر focus_mode.dart لحدود الكتم).
  FocusSessionController.instance.onSessionChanged =
      _rescheduleNotificationsFromPrefs;
  runApp(const MuaalemApp());
}

enum AppThemeMode { dawn, night, paper, contrast, contrastDark }

/// مفتاح حفظ اختيار الثيم محليًا (مسجّل في سجلّ البيانات المحلية
/// في settings.dart فيدخل النسخة الاحتياطية والحذف الشامل).
const String kThemePrefsKey = 'isghaa.theme.v1';

/// منفذ ومجدول إشعارات واحد يعيش مع التطبيق: إعادة الجدولة من أي
/// قسم (العبادة/التقدم/الإعدادات) تمر بالتسلسل نفسه فلا تتداخل
/// إلغاءات وجدولات متزامنة من نسختين.
final FlutterLocalNotificationsPort _sharedNotifPort =
    FlutterLocalNotificationsPort();
final NotificationScheduler _sharedNotifications = NotificationScheduler(
  port: _sharedNotifPort,
  focusMuteUntilProvider: () => FocusSessionController.instance.muteUntil,
);

Future<WirdMushafIndex>? _mushafIndexFuture;

/// فهرس المصحف مرة واحدة لقراءة خطة الحفظ عند تقييم التذكيرات
/// الذكية؛ لا يُبنى إلا إن كانت مفعّلة ووُجدت خطة محفوظة.
Future<WirdMushafIndex> _mushafIndex() =>
    _mushafIndexFuture ??= QuranData.load().then(WirdMushafIndex.fromData);

/// سلسلة كتابة خطة الحفظ الواحدة في التطبيق: تغذية إشارة AI
/// (قراءة-تعديل-كتابة من تبويب التسميع) وحفظ قسم الحفظ
/// وإعادة قراءته عند العودة للظهور كلها على المفتاح نفسه.
/// بلا سلسلة مشتركة كان تقييم في قسم التقدم أثناء اكتمال
/// تحليل يدهس إشارة AI أو تدهسه، وإعادة قراءة أثناء تغذية
/// جارية تعرض خطة ما قبل الإشارة فيُبنى التقييم التالي عليها.
Future<void> _hifzPlanWriteChain = Future<void>.value();

Future<T> _enqueueHifzPlanWrite<T>(Future<T> Function() operation) {
  final result = _hifzPlanWriteChain.then((_) => operation());
  _hifzPlanWriteChain = result.then<void>((_) {}, onError: (_) {});
  return result;
}

/// تغذية نتيجة تسميع AI مكتملة لخطة الحفظ المتكيفة المحفوظة:
/// تُقرأ الخطة من التخزين لحظة النتيجة (لا نسخة صفحة قديمة)،
/// وتُحفظ إن سُجّلت إشارة مؤكدة. غير المؤكد والتجريبي لا يغيّران
/// شيئًا (hifz_ai_signal.dart). فشل التخزين لا يكسر التسميع:
/// النتيجة معروضة للمستخدم أصلًا، والخطة تبقى كما هي.
Future<AiPlanFeedback> feedAiResultToHifzPlan(AnalysisJob job) =>
    _enqueueHifzPlanWrite(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final plan = HifzPlan.decode(
          await _mushafIndex(),
          safePrefsString(prefs, kHifzPlanKey),
        );
        final (updated, feedback) = applyAiJobToPlan(
          plan,
          job,
          date: DateTime.now(),
        );
        if (updated != null && !identical(updated, plan)) {
          // false = لم تصل القرص: تُرمى فيرجع «لم تُسجَّل» بدل
          // إعلان «سُجّلت في خطتك» لإشارة تختفي عند إعادة الفتح.
          if (!await prefs.setString(kHifzPlanKey, updated.encode())) {
            throw StateError('hifz plan AI signal save failed');
          }
        }
        return feedback;
      } catch (_) {
        return AiPlanFeedback.notRecorded;
      }
    });

/// خطط الحفظ/الورد الحالية من التخزين المحلي لتقييم التذكيرات
/// الذكية؛ بلا تفعيلها لا تُقرأ الخطط أصلًا.
Future<(HifzPlan?, WirdPlan?)> _loadSmartPlans(
  NotificationSettings settings,
) async {
  if (!settings.smart.anyKindEnabled) return (null, null);
  final prefs = await SharedPreferences.getInstance();
  final wirdPlan = WirdPlan.decode(safePrefsString(prefs, 'isghaa_wird_plan'));
  final hifzRaw = safePrefsString(prefs, 'isghaa_hifz_plan');
  final hifzPlan = hifzRaw == null
      ? null
      : HifzPlan.decode(await _mushafIndex(), hifzRaw);
  return (hifzPlan, wirdPlan);
}

/// إعادة جدولة كل الإشعارات من الحالة المحفوظة (موقع/إعدادات/خطط):
/// تُستدعى بعد تغيير خطة الورد أو الحفظ أو إعدادات الإشعارات من
/// الإعدادات، حتى يُلغى أي تذكير ذكي زال سببه قبل إطلاقه. فشل
/// المنصة هنا لا يصعد خطأً غير ملتقط؛ ستُعاد الجدولة في الفتح
/// التالي لقسم العبادة.
Future<void> _rescheduleNotificationsFromPrefs({
  bool onlyIfNeeded = false,
}) async {
  try {
    final location =
        await const SharedPrefsLocationChoiceStore().load() ??
        LocationChoice.defaultCairo;
    final settings = await _sharedNotifications.store.load();
    // طريقة الحساب ومذهب العصر من إعدادات المستخدم المحفوظة؛ كانا
    // يُحفظان في صفحة الإعدادات ولا يصلان الحاسبة أصلًا.
    final appSettings = await const SharedPrefsSettingsStore().load();
    final (hifzPlan, wirdPlan) = await _loadSmartPlans(settings);
    // تصحيح رؤية الهلال المحفوظ يحكم تمديد عشاء أم القرى في
    // رمضان، فإشعار حدّي الشهر يتبع رمضان بلد المستخدم.
    final hijriOffsetDays = await loadSavedHijriOffsetDays();
    final calculator = PrayerCalculator(
      latitude: location.latitude,
      longitude: location.longitude,
      timezoneOffsetHours: DateTime.now().timeZoneOffset.inMinutes / 60,
      method: appSettings.calculationMethod,
      madhab: appSettings.asrMadhab,
      hijriOffsetDays: hijriOffsetDays,
    );
    // إزاحة كل يوم داخل الأفق بإزاحته هو: أيام ما بعد انتقال
    // التوقيت الصيفي لا تُحسب بإزاحة اليوم.
    final calculatorForDate = deviceCalculatorForDate(
      latitude: location.latitude,
      longitude: location.longitude,
      method: appSettings.calculationMethod,
      madhab: appSettings.asrMadhab,
      hijriOffsetDays: hijriOffsetDays,
    );
    if (onlyIfNeeded) {
      // بدء العملية/العودة من الخلفية/عبور منتصف الليل: إعادة
      // جدولة فقط إن تغيّر اليوم أو إزاحة المنطقة أو حالة الإذن
      // أو قدمت البصمة؛ عودة سريعة لا تلمس شيئًا.
      await _sharedNotifications.rescheduleIfNeeded(
        calculator: calculator,
        settings: settings,
        hifzPlan: hifzPlan,
        wirdPlan: wirdPlan,
        calculatorForDate: calculatorForDate,
      );
    } else {
      await _sharedNotifications.reschedule(
        calculator: calculator,
        settings: settings,
        hifzPlan: hifzPlan,
        wirdPlan: wirdPlan,
        calculatorForDate: calculatorForDate,
      );
    }
  } catch (e) {
    debugPrint('تعذّرت إعادة جدولة الإشعارات: $e');
  }
}

class Palette {
  const Palette({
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

  static const dawn = Palette(
    background: Color(0xFFFBF6EC),
    surface: Color(0xFFFFFFFF),
    primary: Color(0xFF14532D),
    accent: Color(0xFFB08D3C),
    text: Color(0xFF1C2420),
    muted: Color(0xFF5C6B62),
    brightness: Brightness.light,
  );

  static const night = Palette(
    background: Color(0xFF0B1712),
    surface: Color(0xFF13231B),
    primary: Color(0xFF7FBF9A),
    accent: Color(0xFFC9A85C),
    text: Color(0xFFF2EBDD),
    muted: Color(0xFFA8B8AD),
    brightness: Brightness.dark,
  );

  static const paper = Palette(
    background: Color(0xFFF3EAD8),
    surface: Color(0xFFFBF4E4),
    primary: Color(0xFF3E4A3D),
    accent: Color(0xFF8A6D3B),
    text: Color(0xFF2A2418),
    muted: Color(0xFF6E6350),
    brightness: Brightness.light,
  );

  static const contrast = Palette(
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    primary: Color(0xFF003B1F),
    accent: Color(0xFF6B4E00),
    text: Color(0xFF000000),
    muted: Color(0xFF333333),
    brightness: Brightness.light,
  );

  /// تباين عالٍ داكن: أبيض على أسود خالص 21:1، وprimary/accent/muted
  /// كلها ≥12.5:1 على الخلفية والسطح (AAA). مرآتها في
  /// A11yPalette.highContrastDark واختبارات التباين تحرس النسب.
  static const contrastDark = Palette(
    background: Color(0xFF000000),
    surface: Color(0xFF000000),
    primary: Color(0xFF00E676),
    accent: Color(0xFFFFD600),
    text: Color(0xFFFFFFFF),
    muted: Color(0xFFD9D9D9),
    brightness: Brightness.dark,
  );

  static Palette of(AppThemeMode mode) => switch (mode) {
    AppThemeMode.dawn => dawn,
    AppThemeMode.night => night,
    AppThemeMode.paper => paper,
    AppThemeMode.contrast => contrast,
    AppThemeMode.contrastDark => contrastDark,
  };
}

/// Forward chevron for the current UI direction (left in RTL Arabic,
/// right in LTR English). The glyph flips itself in RTL
/// (matchTextDirection), so one value serves both directions.
IconData forwardChevron(BuildContext context) => Icons.chevron_right;

class MuaalemApp extends StatefulWidget {
  const MuaalemApp({super.key});

  @override
  State<MuaalemApp> createState() => _MuaalemAppState();
}

class _MuaalemAppState extends State<MuaalemApp> with WidgetsBindingObserver {
  AppThemeMode _mode = AppThemeMode.dawn;
  final _themeListenable = ValueNotifier<AppThemeMode>(AppThemeMode.dawn);

  /// اختيار لمسه المستخدم في هذه الجلسة يغلب المحفوظ إن وصل التحميل
  /// بعده، فلا يُستبدل اختيار جديد بقيمة قديمة.
  bool _themeChosen = false;
  final _language = LanguageController.instance;

  /// مؤقّت عبور منتصف الليل والتطبيق مفتوح: يعيد جدولة الإشعارات
  /// (تمديد الأفق وتقييم تذكيرات اليوم الجديد) ثم يعيد تسليح نفسه.
  Timer? _midnightTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _language.load();
    _loadTheme();
    // بدء عملية جديد (فتح بعد إغلاق/تحديث تطبيق/إعادة تشغيل
    // جهاز/سفر): إعادة جدولة كاملة مرة من الحالة المحفوظة، بلا
    // انتظار فتح قسم العبادة وبلا طلب أي إذن. البصمة الفارغة في
    // المجدول تجعل أول فحص ينفّذ دائمًا.
    unawaited(_rescheduleNotificationsFromPrefs(onlyIfNeeded: true));
    _armMidnightTimer();
  }

  @override
  void dispose() {
    _midnightTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// عودة من الخلفية: قد يكون اليوم أو إزاحة المنطقة أو حالة
  /// الإذن تغيّرت أثناء الغياب (سفر، توقيت صيفي، منح/سحب من
  /// إعدادات النظام)؛ الفحص بالبصمة يجعل العودة السريعة بلا عمل.
  /// المؤقّت يُعاد تسليحه لأن مؤقّتات الخلفية قد تُعلَّق.
  /// تبديل تباين/خط عريض من إعدادات نظام التشغيل والتطبيق مفتوح:
  /// الثيم يُبنى من لقطة MediaQueryData.fromView فوق MaterialApp،
  /// فبلا هذا الإشعار لا ينعكس التبديل حتى إعادة فتح التطبيق.
  @override
  void didChangeAccessibilityFeatures() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_rescheduleNotificationsFromPrefs(onlyIfNeeded: true));
      _armMidnightTimer();
    }
  }

  void _armMidnightTimer() {
    _midnightTimer?.cancel();
    _midnightTimer = Timer(
      durationUntilNextLocalMidnight(DateTime.now()) +
          const Duration(seconds: 2),
      () {
        unawaited(_rescheduleNotificationsFromPrefs(onlyIfNeeded: true));
        _armMidnightTimer();
      },
    );
  }

  /// ضغط ذاكرة النظام: إخلاء الكاشات القابلة لإعادة البناء من
  /// الـassets (بحث موحّد/تفسير/معرفة/رواية/ترجمة/مصحف...) بدل
  /// أن يقتل النظام العملية وتضيع جلسة القراءة. الصفحات
  /// المفتوحة تحتفظ بمراجعها، وإعادة الفتح تعيد التحميل كسولًا.
  /// فهرس الورد المحتجِز لبيانات المصحف يُسقط معها.
  @override
  void didHaveMemoryPressure() {
    _mushafIndexFuture = null;
    releaseReconstructibleCaches();
  }

  Future<void> _loadTheme() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = safePrefsString(prefs, kThemePrefsKey);
      final mode = AppThemeMode.values
          .where((m) => m.name == saved)
          .firstOrNull;
      if (!mounted || _themeChosen || mode == null) return;
      _themeListenable.value = mode;
      setState(() => _mode = mode);
    } catch (_) {
      // فشل قراءة المحفوظ لا يمنع فتح التطبيق بالثيم الافتراضي.
    }
  }

  void _setTheme(AppThemeMode mode) {
    _themeChosen = true;
    _themeListenable.value = mode;
    setState(() => _mode = mode);
    // الحفظ أفضل-جهد: اختيار الجلسة يعمل حتى لو فشلت الكتابة.
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setString(kThemePrefsKey, mode.name))
        .catchError((Object _) => false);
  }

  @override
  Widget build(BuildContext context) {
    // إعدادات النظام فوق اختيار الثيم: تباين عالٍ من النظام يفرض لوحة
    // تباين عالٍ، داكنة إن كان اختيار المستخدم داكنًا (night أو
    // contrastDark) وفاتحة فيما عدا ذلك، واختيار المستخدم محفوظ في
    // _mode ويعود عند إيقاف إعداد النظام.
    final system = MediaQueryData.fromView(View.of(context));
    final userPrefersDark =
        _mode == AppThemeMode.night || _mode == AppThemeMode.contrastDark;
    final effectiveMode = system.highContrast
        ? (userPrefersDark ? AppThemeMode.contrastDark : AppThemeMode.contrast)
        : _mode;
    final palette = Palette.of(effectiveMode);
    return ListenableBuilder(
      listenable: _language,
      builder: (context, _) => MaterialApp(
        title: _language.strings.appName,
        locale: _language.language.locale,
        supportedLocales: const [Locale('ar'), Locale('en'), Locale('id')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        debugShowCheckedModeBanner: false,
        theme: accessibleTheme(
          A11yPalette(
            background: palette.background,
            surface: palette.surface,
            primary: palette.primary,
            accent: palette.accent,
            text: palette.text,
            muted: palette.muted,
            brightness: palette.brightness,
          ),
          highContrast:
              effectiveMode == AppThemeMode.contrast ||
              effectiveMode == AppThemeMode.contrastDark,
          boldText: system.boldText,
        ),
        builder: (context, child) => AccessibleTextScale(
          child: AppLanguageScope(
            language: _language.language,
            child: LocalizedDirectionality(
              language: _language.language,
              child: child!,
            ),
          ),
        ),
        // رابط عودة استعادة كلمة المرور (رابط عميق موثّق):
        // مسار واحد معروف يفتح صفحة تعيين كلمة جديدة فوق
        // الرئيسية، وأي مسار آخر يعود للرئيسية كما كان. بلا
        // رابط عودة مضبوط وقت البناء لا يُفتح شيء (خامل).
        // ملاحظة تفعيل: نطاق الروابط الموثّقة وintent-filter/
        // associated-domains تُضبط مع النطاق الفعلي قبل الإطلاق
        // (docs/account-auth.md)؛ التوجيه هنا جاهز ومختبَر وهميًا.
        onGenerateRoute: (routeSettings) {
          final link = passwordResetLinkFromRouteName(
            routeSettings.name ?? '',
            parsePasswordResetRedirect(kPasswordResetRedirectFromEnv),
          );
          if (link == null) return null;
          return MaterialPageRoute<void>(
            settings: routeSettings,
            builder: (_) => PasswordResetPage(link: link),
          );
        },
        onGenerateInitialRoutes: (initialRoute) {
          final link = passwordResetLinkFromRouteName(
            initialRoute,
            parsePasswordResetRedirect(kPasswordResetRedirectFromEnv),
          );
          return [
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/'),
              builder: (_) => ValueListenableBuilder<AppThemeMode>(
                valueListenable: _themeListenable,
                builder: (_, mode, _) {
                  final dark =
                      mode == AppThemeMode.night ||
                      mode == AppThemeMode.contrastDark;
                  final effective = system.highContrast
                      ? (dark
                            ? AppThemeMode.contrastDark
                            : AppThemeMode.contrast)
                      : mode;
                  return HomeShell(
                    palette: Palette.of(effective),
                    mode: effective,
                    onThemeChanged: _setTheme,
                  );
                },
              ),
            ),
            if (link != null)
              MaterialPageRoute<void>(
                settings: RouteSettings(name: initialRoute),
                builder: (_) => PasswordResetPage(link: link),
              ),
          ];
        },
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.palette,
    required this.mode,
    required this.onThemeChanged,
  });

  final Palette palette;
  final AppThemeMode mode;
  final ValueChanged<AppThemeMode> onThemeChanged;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  /// أقسام فُتحت فعلًا: تُبنى عند أول فتح فقط (لا تحميل مصحف ولا
  /// جدولة إشعارات عند بدء التطبيق) ثم تبقى حية، فلا تضيع جلسة
  /// تسميع جارية ولا بحث مصحف ولا موضع تمرير عند تبديل التبويب
  /// والعودة — كان AnimatedSwitcher يدمّر حالة القسم كل تبديل.
  final Set<int> _visited = {0};
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  void _go(int i) => setState(() {
    _index = i;
    _visited.add(i);
  });

  @override
  void initState() {
    super.initState();
    // ضغط إشعار أذان/ورد/مراجعة ينقّل لقسمه؛ الحمولات مصممة في
    // notifications.dart ولم تكن موصولة بأي تنقّل. وإطلاق التطبيق
    // من الإغلاق بضغط إشعار لا يمر بـonTap، فيُفحص مرة هنا.
    _sharedNotifPort.onTap = _handleNotificationPayload;
    unawaited(
      _sharedNotifPort.launchPayload().then((payload) {
        if (mounted && payload != null) {
          _handleNotificationPayload(payload);
        }
      }),
    );
  }

  @override
  void dispose() {
    _sharedNotifPort.onTap = null;
    super.dispose();
  }

  void _handleNotificationPayload(String? payload) {
    final tab = switch (notificationDestinationForPayload(payload)) {
      NotificationDestination.worship => 4,
      NotificationDestination.progress => 3,
      null => null,
    };
    if (tab == null || !mounted) return;
    // صفحة مدفوعة فوق الهيكل (إعدادات/هجري...) تُغلق أولًا وإلا
    // بدّل التبويب خلفها ولم يرَ المستخدم أثر ضغطته.
    Navigator.of(context).popUntil((route) => route.isFirst);
    _go(tab);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final pages = <Widget>[
      HomePage(palette: p, onGo: _go),
      MushafPage(palette: p),
      TasmeePage(palette: p),
      ProgressPage(palette: p),
      WorshipPage(
        palette: p,
        mode: widget.mode,
        onThemeChanged: widget.onThemeChanged,
      ),
    ];

    // شاشة واسعة (تابلت أفقي/نافذة كبيرة): تنقّل جانبي عند حافة
    // البدء بدل شريط سفلي ممتد 1280dp، والمحتوى مقصوص العرض
    // وموسّط. على الهاتف لا يتغير شيء.
    final wide = isWideScreen(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final destinations = <(IconData, IconData, String)>[
      (Icons.home_outlined, Icons.home, context.strings.navHome),
      (Icons.menu_book_outlined, Icons.menu_book, context.strings.navMushaf),
      (Icons.mic_none_outlined, Icons.mic, context.strings.navTasmee),
      (Icons.insights_outlined, Icons.insights, context.strings.navProgress),
      (Icons.nightlight_outlined, Icons.nightlight, context.strings.navWorship),
    ];
    final stack = ResponsiveContent(
      child: IndexedStack(
        index: _index,
        children: [
          for (var i = 0; i < pages.length; i++)
            // TickerMode يوقف أنيميشن القسم المخفي؛ مؤقتا مواقيت
            // الصلاة والتسميع يتخطيان إعادة البناء وهما مخفيان
            // (الوقت المنقضي محسوب من الساعة فلا يضيع شيء).
            TickerMode(
              enabled: i == _index,
              // القسم المخفي يبقى حيًا في IndexedStack: بلا استبعاد
              // صريح يصل إليه تركيز لوحة المفاتيح (Tab) وقارئ
              // الشاشة رغم أنه غير مرئي، فيضيع موضع المستخدم.
              child: ExcludeFocus(
                excluding: i != _index,
                child: ExcludeSemantics(
                  excluding: i != _index,
                  child: _visited.contains(i)
                      ? pages[i]
                      : const SizedBox.shrink(),
                ),
              ),
            ),
        ],
      ),
    );

    return PopScope(
      // زر الرجوع من أي قسم غير الرئيسية يعود للرئيسية أولًا بدل
      // الخروج من التطبيق وفقدان سياق الرحلة؛ ومن الرئيسية يخرج
      // كالمعتاد. الدرج المفتوح يُغلق أولًا.
      canPop:
          _index == 0 && !(_scaffoldKey.currentState?.isDrawerOpen ?? false),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final scaffold = _scaffoldKey.currentState;
        if (scaffold?.isDrawerOpen ?? false) {
          scaffold!.closeDrawer();
        } else if (_index != 0) {
          _go(0);
        }
      },
      child: Scaffold(
        key: _scaffoldKey,
        appBar: AppBar(
          backgroundColor: p.background,
          foregroundColor: p.text,
          elevation: 0,
          title: Text(context.strings.appName),
          centerTitle: true,
        ),
        drawer: AppDrawer(
          palette: p,
          mode: widget.mode,
          onThemeChanged: widget.onThemeChanged,
        ),
        body: wide
            ? Row(
                children: [
                  NavigationRail(
                    // عرض أوسع عند خط كبير حتى لا تُقصّ التسميات
                    // («التسميع»/Recitation) عند 200%.
                    minWidth: textScale >= A11y.largeTextThreshold ? 112 : 88,
                    labelType: NavigationRailLabelType.all,
                    selectedIndex: _index,
                    onDestinationSelected: _go,
                    backgroundColor: p.surface,
                    indicatorColor: p.accent.withValues(alpha: 0.22),
                    destinations: [
                      for (final d in destinations)
                        NavigationRailDestination(
                          icon: Icon(d.$1),
                          selectedIcon: Icon(d.$2),
                          label: Text(d.$3),
                        ),
                    ],
                  ),
                  const VerticalDivider(width: 1, thickness: 1),
                  Expanded(child: stack),
                ],
              )
            : stack,
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                // ارتفاع ينمو مع تكبير الخط حتى لا تُقصّ التسميات عند 200%.
                height: navigationBarHeightFor(textScale),
                selectedIndex: _index,
                onDestinationSelected: _go,
                backgroundColor: p.surface,
                indicatorColor: p.accent.withValues(alpha: 0.22),
                destinations: [
                  for (final d in destinations)
                    NavigationDestination(
                      icon: Icon(d.$1),
                      selectedIcon: Icon(d.$2),
                      label: d.$3,
                    ),
                ],
              ),
      ),
    );
  }
}

class PageShell extends StatelessWidget {
  const PageShell({
    super.key,
    required this.palette,
    required this.title,
    this.subtitle = '',
    required this.children,
  });

  final Palette palette;
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ResponsiveContent(
        child: ListView(
          padding: DsSpacing.page,
          children: [
            // عنوان فارغ = لا ترويسة (الرئيسية أثناء ترحيب أول
            // فتح: عنوان البطاقة هو الترحيب الوحيد، بلا تكرار).
            if (title.isNotEmpty) ...[
              AccessibleHeading(
                title,
                style: Theme.of(context).textTheme.headlineLarge
                    ?.copyWith(color: palette.text),
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: DsSpacing.xs),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: palette.muted),
                ),
              ],
              const SizedBox(height: DsSpacing.lg),
            ],
            ...children,
          ],
        ),
      ),
    );
  }
}

class SoftCard extends StatelessWidget {
  const SoftCard({
    super.key,
    required this.palette,
    required this.child,
    this.onTap,
  });

  final Palette palette;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => DsCard(onTap: onTap, child: child);
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.palette, required this.onGo});

  final Palette palette;
  final ValueChanged<int> onGo;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  /// أثناء ترحيب أول فتح: لا «أهلًا بك» ثانية فوق «أهلًا بك في
  /// إصغاء»، ولا زر تسميع ثانٍ في نية اليوم — فعل رئيسي واحد
  /// هو «ابدأ أول تسميع». يعودان فور تخطي البطاقة/البدء منها.
  bool _onboardingVisible = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final s = context.strings;
    return PageShell(
      palette: p,
      title: _onboardingVisible ? '' : s.homeTitle,
      subtitle: _onboardingVisible ? '' : s.homeSubtitle,
      children: [
        // ترحيب أول فتح فقط؛ يختفي نهائيًا بعد التخطي أو البدء منه.
        OnboardingCard(
          onStartTasmee: () => widget.onGo(2),
          onVisibilityChanged: (visible) {
            if (mounted && visible != _onboardingVisible) {
              setState(() => _onboardingVisible = visible);
            }
          },
        ),
        // كارت تحديث التجربة: فحص صامت عند الفتح، لا يظهر إلا
        // إن وُجد بناء أحدث، وقابل للإغلاق نهائيًا لذلك البناء.
        const AppUpdateCard(autoCheck: true),
        // ورد اليوم هو الافتراضي كما في ختمة: بطاقة الورد أول
        // محتوى في الرئيسية، والمصحف يُفتح منها مباشرة.
        _WirdSection(palette: p),
        const SizedBox(height: DsSpacing.lg),
        // توازن الرئيسية بلا حشر: سطر واحد للصلاة القادمة وأذكار
        // اليوم بعد الورد، ينقل لتبويب العبادة.
        _TodayWorshipCard(palette: p, onGo: widget.onGo),
        const SizedBox(height: DsSpacing.lg),
        if (!_onboardingVisible) ...[
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: LinearGradient(
                // alpha لا يقل عن 0.88: عند 0.72 يهبط نص التدرج تحت
                // 4.5:1 في dawn/night/paper مهما كان لون النص.
                colors: [p.primary, p.primary.withValues(alpha: 0.88)],
                begin: AlignmentDirectional.topEnd,
                end: AlignmentDirectional.bottomStart,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.homeIntentionTitle,
                  style: TextStyle(
                    color: onColorFor(p.primary).withValues(alpha: 0.85),
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: DsSpacing.sm),
                Text(
                  s.homeIntentionBody,
                  style: TextStyle(
                    color: onColorFor(p.primary),
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: DsSpacing.lg),
                FilledButton.icon(
                  onPressed: () => widget.onGo(2),
                  icon: const Icon(Icons.mic),
                  label: Text(s.homeStartTasmee),
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: onColorFor(p.accent),
                    padding: const EdgeInsets.symmetric(
                      horizontal: DsSpacing.xl,
                      vertical: 14,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(DsRadius.pill),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: DsSpacing.lg),
        ],
        _ContinueReadingCard(palette: p),
        const SizedBox(height: DsSpacing.lg),
        SoftCard(
          palette: p,
          onTap: () => widget.onGo(3),
          child: _MiniStat(
            palette: p,
            icon: Icons.insights_outlined,
            title: s.homeHifzProgress,
            value: s.homeHifzProgressValue,
          ),
        ),
        const SizedBox(height: DsSpacing.lg),
        SoftCard(
          palette: p,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.homeReadinessTitle,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: p.text,
                ),
              ),
              const SizedBox(height: DsSpacing.sm),
              Text(
                s.homeReadinessBody,
                style: TextStyle(color: p.muted, height: 1.6),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// سطر اليوم في الرئيسية: الصلاة القادمة وأذكار اليوم، بلا حشر.
/// الحساب محلي بالموقع والإعدادات المحفوظة، والضغط ينقل للعبادة.
class _TodayWorshipCard extends StatefulWidget {
  const _TodayWorshipCard({required this.palette, required this.onGo});

  final Palette palette;
  final ValueChanged<int> onGo;

  @override
  State<_TodayWorshipCard> createState() => _TodayWorshipCardState();
}

class _TodayWorshipCardState extends State<_TodayWorshipCard> {
  late final Future<NextPrayer> _future = _load();

  Future<NextPrayer> _load() async {
    final location =
        await const SharedPrefsLocationChoiceStore().load() ??
        LocationChoice.defaultCairo;
    final settings = await const SharedPrefsSettingsStore().load();
    final now = DateTime.now();
    final calc = PrayerCalculator(
      latitude: location.latitude,
      longitude: location.longitude,
      timezoneOffsetHours: now.timeZoneOffset.inMinutes / 60,
      method: settings.calculationMethod,
      madhab: settings.asrMadhab,
    );
    return calc.nextPrayer(now);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final morning = DateTime.now().hour < 12;
    final largeText = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    return SoftCard(
      palette: p,
      onTap: () => widget.onGo(4),
      // التكديس عند خط كبير أو عرض داخلي ضيق: صفّ واحد
      // (أيقونة+صلاة+Chip أذكار) يفيض عند 280/320dp حتى
      // بخط 100% لأن الـChip وحده يأخذ أكثر من نصف العرض،
      // فلا يبقى للنص المرن ما يكفي أطول كلماته.
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stacked = largeText || constraints.maxWidth < 300;
          return stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: _children(context, p, morning, stacked: true),
                )
              : Row(children: _children(context, p, morning, stacked: false));
        },
      ),
    );
  }

  List<Widget> _children(
    BuildContext context,
    Palette p,
    bool morning, {
    required bool stacked,
  }) {
    return [
      Icon(Icons.nightlight_outlined, color: p.accent, size: 26),
      SizedBox(width: stacked ? 0 : 12, height: stacked ? 8 : 0),
      if (stacked)
        FutureBuilder<NextPrayer>(
          future: _future,
          builder: (context, snapshot) {
            final next = snapshot.data;
            final label = 'الصلاة القادمة'.tr(context.language);
            final value = next == null
                ? label
                : '$label: ${next.prayer.nameForLanguage(context.language)} '
                      '${next.time.hour.toString().padLeft(2, '0')}:'
                      '${next.time.minute.toString().padLeft(2, '0')}';
            return Text(
              value,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: p.text,
              ),
            );
          },
        )
      else
        Flexible(
          child: FutureBuilder<NextPrayer>(
            future: _future,
            builder: (context, snapshot) {
              final next = snapshot.data;
              final label = 'الصلاة القادمة'.tr(context.language);
              final value = next == null
                  ? label
                  : '$label: ${next.prayer.nameForLanguage(context.language)} '
                        '${next.time.hour.toString().padLeft(2, '0')}:'
                        '${next.time.minute.toString().padLeft(2, '0')}';
              return Text(
                value,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: p.text,
                ),
              );
            },
          ),
        ),
      SizedBox(width: stacked ? 0 : 8, height: stacked ? 8 : 0),
      Chip(
        avatar: const Icon(Icons.favorite_border, size: 16),
        label: Text(
          (morning ? 'أذكار الصباح' : 'أذكار المساء').tr(context.language),
        ),
      ),
    ];
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.palette,
    required this.icon,
    required this.title,
    required this.value,
  });

  final Palette palette;
  final IconData icon;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: palette.accent, size: 28),
        const SizedBox(height: DsSpacing.md),
        Text(title, style: TextStyle(color: palette.muted)),
        const SizedBox(height: DsSpacing.xs),
        Text(
          value,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: palette.text,
          ),
        ),
      ],
    );
  }
}

/// «أكمل من حيث وقفت»: opens the reader at the locally saved position,
/// restored across restarts with no account.
class _ContinueReadingCard extends StatefulWidget {
  const _ContinueReadingCard({required this.palette});

  final Palette palette;

  @override
  State<_ContinueReadingCard> createState() => _ContinueReadingCardState();
}

class _ContinueReadingCardState extends State<_ContinueReadingCard> {
  // بدء التشغيل يقرأ فهرس السور المضغوط (نحو 13KB) لعرض الاسم فقط؛
  // نص المصحف الكامل (1.39MB) يُحمَّل عند الضغط لفتح القارئ فعلًا.
  late Future<(SurahIndex, LocalState)> _future = _load();
  bool _opening = false;

  /// البطاقة حية في IndexedStack: استعادة نسخة أو دمج مزامنة
  /// أثناء إخفاء الرئيسية يستبدل الحالة كلها، وبقاء الموضع
  /// القديم معروضًا يعني أن ضغطه يعيد حفظه فوق المستعاد.
  /// العودة للظهور تعيد القراءة (المخزنة) كأقسام أخرى.
  bool _wasVisible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_wasVisible) _future = _load();
    _wasVisible = visible;
  }

  Future<(SurahIndex, LocalState)> _load() async {
    // بالتوازي: فهرس السور من asset وحالة المستخدم من التخزين
    // المحلي مستقلان، فلا تنتظر البطاقة مجموعهما متسلسلًا.
    final (index, state) = await (
      SurahIndex.load(),
      LocalStateController.instance.load(),
    ).wait;
    return (index, state);
  }

  Future<void> _open(AyahPosition position) async {
    if (_opening) return;
    setState(() => _opening = true);
    final QuranData data;
    try {
      data = await QuranData.load();
    } catch (_) {
      if (mounted) setState(() => _opening = false);
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        // UI follows the app language/direction; ayah text inside the
        // reader is wrapped in explicit RTL there.
        builder: (_) => SurahReaderPage(
          palette: widget.palette,
          data: data,
          surah: data.surah(position.surah),
          highlightAyah: position.ayah,
        ),
      ),
    );
    if (mounted) {
      setState(() {
        _opening = false;
        _future = _load();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return FutureBuilder<(SurahIndex, LocalState)>(
      future: _future,
      builder: (context, snapshot) {
        final loaded = snapshot.data;
        final position =
            loaded?.$2.lastPosition ?? const AyahPosition(surah: 1, ayah: 1);
        final strings = context.strings;
        final surah = loaded?.$1.surah(position.surah);
        final surahName = surah == null
            ? context.language.surahName(1, 'الفاتحة', 'Al-Fatiha')
            : context.language.surahName(
                surah.number,
                surah.name,
                surah.englishName,
              );
        final hasPosition = loaded?.$2.lastPosition != null;
        // فشل التحميل لا يترك بطاقة ميتة بنص «ابدأ من الفاتحة»
        // يوحي أن لا موضع محفوظًا: خطأ معلن وضغطه إعادة محاولة،
        // كما في شاشة المصحف.
        final loadFailed = snapshot.hasError;
        return SoftCard(
          palette: p,
          onTap: loadFailed
              ? () => setState(() {
                  _future = _load();
                })
              : loaded == null || _opening
              ? null
              : () => _open(position),
          child: Row(
            children: [
              Icon(Icons.play_circle_fill, color: p.primary, size: 40),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.homeContinueTitle,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: p.text,
                      ),
                    ),
                    const SizedBox(height: 3),
                    if (loadFailed)
                      LiveRegionText(
                        '${strings.mushafLoadError} ${strings.tasmeeTryAgain}',
                        style: TextStyle(color: p.muted),
                      )
                    else
                      Text(
                        hasPosition
                            ? strings.surahAyah(surahName, position.ayah)
                            : strings.homeContinueStart,
                        style: TextStyle(color: p.muted),
                      ),
                  ],
                ),
              ),
              Icon(forwardChevron(context), color: p.muted),
            ],
          ),
        );
      },
    );
  }
}

class MushafPage extends StatefulWidget {
  const MushafPage({super.key, required this.palette});

  final Palette palette;

  @override
  State<MushafPage> createState() => _MushafPageState();
}

class _MushafPageState extends State<MushafPage> {
  late Future<QuranData> _future = QuranData.load();
  String _query = '';

  /// 0 = surahs, 1 = ajza, 2 = bookmarks, 3 = pages.
  /// الافتراضي الصفحات (١..٦٠٤ كالمصحف الورقي)؛ الفهارس ثانوية
  /// لا تزاحمها (توجيه 2026-12-21).
  int _tab = 3;

  /// نتائج البحث محسوبة مرة لكل استعلام: إعادة البناء لسبب آخر
  /// (تبديل تبويب، عودة من القارئ) لا تعيد مسح 6236 آية ولا
  /// مطابقة أسماء السور الـ114 من جديد.
  String? _searchedQuery;
  QuranData? _searchedData;

  /// علامات محملة مرة وتُحدَّث عند العودة من القارئ/فتح التبويب:
  /// قائمة كسولة تبني المرئي فقط مهما كثرت العلامات، بدل عمود
  /// يبنيها كلها وFuture يُنشأ داخل build.
  List<AyahPosition> _bookmarks = const [];
  bool _bookmarksLoaded = false;

  /// القسم حي في IndexedStack: استعادة نسخة أو دمج مزامنة
  /// أثناء إخفائه (وتبويب العلامات مفتوح أصلًا) كان يبقي
  /// علامات ما قبل الاستعادة معروضة عند العودة. العودة
  /// للظهور تعيد القراءة كأقسام أخرى.
  bool _wasVisible = true;

  @override
  void initState() {
    super.initState();
    _refreshBookmarks();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_wasVisible) _refreshBookmarks();
    _wasVisible = visible;
  }

  void _refreshBookmarks() {
    LocalStateController.instance
        .load()
        .then((state) {
          if (!mounted) return;
          setState(() {
            _bookmarks = state.sortedBookmarks;
            _bookmarksLoaded = true;
          });
        })
        .catchError((Object _) {
          if (mounted) setState(() => _bookmarksLoaded = true);
        });
  }

  Future<void> _removeBookmark(AyahPosition position) async {
    try {
      // إزالة صريحة لا تبديل: قائمة قديمة أزالها سطح آخر لا
      // تعيد إضافتها بضغطة «إزالة».
      await LocalStateController.instance.removeBookmark(position);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(context.language),
            ),
          ),
        );
      }
    }
    _refreshBookmarks();
  }

  List<Surah> _searchedSurahs = const [];
  AyahSearchOutcome _searchedAyahs = AyahSearchOutcome.empty;

  /// هل الاستعلام مما يُبحث في نص الآيات أصلًا؟ اسم سورة لاتيني/
  /// إندونيسي («The Cow»/«Asy-Syams») لا يرد في نص عربي، فعرض
  /// «نتائج الآيات (٠) — لا نتائج» فوق بطاقة السورة الموجودة
  /// يكذب على المستخدم. المرجع الصريح «2:255» يُبحث آيةً رغم
  /// غياب الحرف العربي.
  bool get _ayahSearching {
    final normalized = normalizeArabic(_query);
    if (normalized.length < 2) return false;
    if (normalized.codeUnits.any((u) => u >= 0x0621 && u <= 0x064A)) {
      return true;
    }
    return RegExp(r'^[0-9٠-٩۰-۹]+\s*[:/]\s*[0-9٠-٩۰-۹]+$')
        .hasMatch(_query.trim());
  }

  void _ensureSearch(QuranData data) {
    if (_searchedQuery == _query && identical(_searchedData, data)) return;
    _searchedQuery = _query;
    _searchedData = data;
    // الأسماء الإندونيسية المعروضة (Asy-Syams…) تُبحث كما يراها
    // المستخدم، لا بالنقحرة العلمية وحدها.
    _searchedSurahs = data.searchSurahs(
      _query,
      alsoMatchNames: kIndonesianSurahNames,
    );
    _searchedAyahs = _ayahSearching
        ? data.searchDetailed(_query)
        : AyahSearchOutcome.empty;
  }

  /// ضغطة مزدوجة سريعة على بطاقة لا تفتح قارئين متراكبين
  /// يعود منهما المستخدم مرتين.
  bool _openingSurah = false;

  Future<void> _openSurah(
    QuranData data,
    Surah surah, {
    int? highlightAyah,
  }) async {
    if (_openingSurah) return;
    _openingSurah = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SurahReaderPage(
            palette: widget.palette,
            data: data,
            surah: surah,
            highlightAyah: highlightAyah,
          ),
        ),
      );
    } finally {
      _openingSurah = false;
    }
    if (mounted) {
      setState(() {});
      _refreshBookmarks();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return FutureBuilder<QuranData>(
      future: _future,
      builder: (context, snapshot) {
        final s = context.strings;
        if (snapshot.hasError) {
          return PageShell(
            palette: p,
            title: s.mushafTitle,
            subtitle: s.mushafSubtitle,
            children: [
              SoftCard(
                palette: p,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.error_outline,
                      color: ensureContrast(Colors.red.shade700, p.surface),
                      size: 36,
                    ),
                    const SizedBox(height: DsSpacing.md),
                    LiveRegionText(
                      s.mushafLoadError,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: p.text, height: 1.6),
                    ),
                    const SizedBox(height: DsSpacing.lg),
                    DsPrimaryButton(
                      label: s.tasmeeTryAgain,
                      icon: Icons.refresh,
                      onPressed: () => setState(() {
                        _future = QuranData.load();
                      }),
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        final data = snapshot.data;
        if (data == null) {
          return PageShell(
            palette: p,
            title: s.mushafTitle,
            subtitle: s.mushafLoading,
            children: [
              Center(child: CircularProgressIndicator(color: p.primary)),
            ],
          );
        }

        _ensureSearch(data);
        final searching = _ayahSearching;
        final surahs = _searchedSurahs;
        final ayahSearch = _searchedAyahs;
        final ayahResults = ayahSearch.results;

        // تمرير واحد بسلايفرات كسولة بدل PageShell/ListView
        // بأطفال جاهزين: فهرس السور (114) والأجزاء ونتائج البحث
        // وشبكة الصفحات (604) تبني المرئي فقط، فلا تُنشأ مئات
        // البطاقات/البلاطات عند كل إعادة بناء (ضغطة بحث، تبديل
        // تبويب، عودة من قارئ). المظهر والمسافات كما كانت.
        return SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: DsSpacing.page,
                sliver: SliverMainAxisGroup(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AccessibleHeading(
                            s.mushafTitle,
                            style: Theme.of(context).textTheme.headlineLarge
                                ?.copyWith(color: p.text),
                          ),
                          const SizedBox(height: DsSpacing.xs),
                          Text(
                            s.mushafSubtitle,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: p.muted),
                          ),
                          const SizedBox(height: DsSpacing.xl),
                          TextField(
                            onChanged: (value) => setState(() {
                              _query = value;
                              // البحث يخص فهرس السور والآيات:
                              // الكتابة وأنت على العلامات/الأجزاء/
                              // الصفحات كانت تخفي نتائج السور خلف
                              // تبويب لا يفلتره البحث أصلًا.
                              if (value.trim().isNotEmpty) _tab = 0;
                            }),
                            // حقل نصي عادي: إملاء لوحة مفاتيح النظام (زر
                            // الميكروفون فيها إن وُجد) يعمل فيه كما في أي حقل؛
                            // التطبيق نفسه لا يسجّل ولا يتعرّف على الصوت
                            // (docs/voice-search.md).
                            keyboardType: TextInputType.text,
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              // hint وحده ليس تسمية لقارئ الشاشة، وحدّ none يجعل
                              // موضع الإدخال شبه غير مرئي على الخلفية.
                              // التسمية قصيرة («بحث») حتى لا تُقصّ في
                              // الحقل الضيق، والتعليمة الكاملة hint يلفّ
                              // حتى 3 أسطر. لا helper شرح إملاء ثابت
                              // تحت الحقل (زائد بصريًا)؛ إفصاح إملاء
                              // لوحة المفاتيح في الخصوصية والبحث
                              // الموحد (كارت جلسة) وlegal.dart.
                              labelText: s.commonSearch,
                              hintText: s.mushafSearchHint,
                              hintMaxLines: 3,
                              prefixIcon: const Icon(Icons.search),
                              filled: true,
                              fillColor: p.surface,
                              border: OutlineInputBorder(
                                borderRadius: DsRadius.button,
                                borderSide: BorderSide(color: p.muted),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: DsRadius.button,
                                borderSide: BorderSide(color: p.muted),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: DsRadius.button,
                                borderSide: BorderSide(
                                  color: p.primary,
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: DsSpacing.lg),
                          if (searching) ...[
                            Text(
                              s.ayahResults(ayahResults.length),
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(color: p.text),
                            ),
                            const SizedBox(height: DsSpacing.md),
                            if (ayahSearch.truncated) ...[
                              LiveRegionText(
                                'تظهر أول {0} نتيجة فقط؛ أضف كلمات لتضييق البحث.'
                                    .trf(context.language, [
                                      ayahResults.length,
                                    ]),
                                style: TextStyle(color: p.muted, height: 1.6),
                              ),
                              const SizedBox(height: DsSpacing.md),
                            ],
                            if (ayahSearch.approximate &&
                                ayahResults.isNotEmpty) ...[
                              LiveRegionText(
                                'لا مطابقة حرفية؛ هذه نتائج تقريبية لما يشبه نطق ما كتبته أو أمليته، فتحقق من النص قبل الاعتماد عليه.'
                                    .tr(context.language),
                                style: TextStyle(color: p.muted, height: 1.6),
                              ),
                              const SizedBox(height: DsSpacing.md),
                            ],
                            if (ayahResults.isEmpty)
                              LiveRegionText(
                                s.mushafNoResults,
                                style: TextStyle(color: p.muted, height: 1.6),
                              ),
                          ],
                        ],
                      ),
                    ),
                    if (searching)
                      SliverList.builder(
                        itemCount: ayahResults.length,
                        itemBuilder: (context, index) {
                          final ref = ayahResults[index];
                          return Padding(
                            padding: const EdgeInsets.only(
                              bottom: DsSpacing.md,
                            ),
                            child: SoftCard(
                              palette: p,
                              onTap: () => _openSurah(
                                data,
                                ref.surah,
                                highlightAyah: ref.ayah,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Directionality(
                                    textDirection: TextDirection.rtl,
                                    child: Text(
                                      ref.text,
                                      style: TextStyle(
                                        fontFamily: quranFontFamily,
                                        fontSize: 21,
                                        height: 1.8,
                                        color: p.text,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: DsSpacing.xs),
                                  Text(
                                    s.refMeta(
                                      context.language.surahName(
                                        ref.surah.number,
                                        ref.surah.name,
                                        ref.surah.englishName,
                                      ),
                                      ref.ayah,
                                      data.juzOf(ref.surah.number, ref.ayah),
                                      data.pageOf(ref.surah.number, ref.ayah),
                                    ),
                                    style: TextStyle(color: p.muted),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (searching) const SizedBox(height: DsSpacing.sm),
                          SegmentedButton<int>(
                            // بلا أيقونة اختيار تزاحم النص فتكسر
                            // «الصفحات» سطرين في مقطع ضيق؛ التسمية
                            // سطر واحد يُصغَّر عند الحاجة (كنمط
                            // محدد اللغة)، والاختيار بلون المقطع.
                            showSelectedIcon: false,
                            segments: [
                              for (final (value, label) in [
                                (3, s.mushafTabPages),
                                (0, s.mushafTabSurahs),
                                (1, s.mushafTabJuz),
                                (2, s.mushafTabBookmarks),
                              ])
                                ButtonSegment(
                                  value: value,
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(label, maxLines: 1),
                                  ),
                                ),
                            ],
                            selected: {_tab},
                            onSelectionChanged: (s) {
                              setState(() => _tab = s.first);
                              if (s.first == 2) _refreshBookmarks();
                            },
                          ),
                          const SizedBox(height: DsSpacing.lg),
                          if (_tab == 0) ...[
                            Text(
                              s.mushafIndex,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(color: p.text),
                            ),
                            const SizedBox(height: DsSpacing.md),
                          ],
                        ],
                      ),
                    ),
                    if (_tab == 1)
                      SliverList.builder(
                        itemCount: data.juzCount,
                        itemBuilder: (context, index) {
                          final juz = index + 1;
                          final (surahNumber, ayah) = data.juzStart(juz);
                          final surah = data.surah(surahNumber);
                          return Padding(
                            padding: const EdgeInsets.only(
                              bottom: DsSpacing.md,
                            ),
                            child: SoftCard(
                              palette: p,
                              onTap: () =>
                                  _openSurah(data, surah, highlightAyah: ayah),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    backgroundColor: p.accent.withValues(
                                      alpha: 0.18,
                                    ),
                                    foregroundColor: p.primary,
                                    child: Text(
                                      context.digits(juz),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: DsSpacing.md),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          s.juzLabel(juz),
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(color: p.text),
                                        ),
                                        Text(
                                          s.juzStarts(
                                            context.language.surahName(
                                              surah.number,
                                              surah.name,
                                              surah.englishName,
                                            ),
                                            ayah,
                                            data.pageOf(surahNumber, ayah),
                                          ),
                                          style: TextStyle(color: p.muted),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(forwardChevron(context), color: p.muted),
                                ],
                              ),
                            ),
                          );
                        },
                      )
                    else if (_tab == 3)
                      MushafPagesSliver(
                        data: data,
                        palette: MushafPagesPalette(
                          background: p.background,
                          surface: p.surface,
                          primary: p.primary,
                          accent: p.accent,
                          text: p.text,
                          muted: p.muted,
                        ),
                        onPosition: (surah, ayah) => unawaited(
                          LocalStateController.instance
                              .setLastPosition(
                                AyahPosition(surah: surah, ayah: ayah),
                              )
                              .catchError((Object _) {}),
                        ),
                        onTasmeeAyah: (surah, ayah) =>
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => TasmeePage(
                                  palette: p,
                                  initialSurahNumber: surah,
                                  initialFromAyah: ayah,
                                ),
                              ),
                            ),
                      )
                    else if (_tab == 2)
                      if (!_bookmarksLoaded)
                        const SliverToBoxAdapter(
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else if (_bookmarks.isEmpty)
                        SliverToBoxAdapter(
                          child: LiveRegionText(
                            s.mushafNoBookmarks,
                            style: TextStyle(color: p.muted, height: 1.6),
                          ),
                        )
                      else
                        SliverList.builder(
                          itemCount: _bookmarks.length,
                          itemBuilder: (context, index) {
                            final b = _bookmarks[index];
                            // علامة لا تقابل آية في البيانات الحالية
                            // لا تُعرض ولا تنهار الشاشة بها.
                            if (b.surah < 1 ||
                                b.ayah < 1 ||
                                b.surah > data.surahs.length ||
                                b.ayah > data.surah(b.surah).ayahCount) {
                              return const SizedBox.shrink();
                            }
                            final surah = data.surah(b.surah);
                            return Padding(
                              padding: const EdgeInsets.only(
                                bottom: DsSpacing.md,
                              ),
                              // بلا onTap على البطاقة كلها: SoftCard
                              // القابلة للضغط تدمج دلالات أبنائها
                              // في عقدة زر واحدة، فكان زر إزالة
                              // العلامة يذوب في عقدة فتح السورة
                              // ولا يصل إليه قارئ الشاشة مستقلًا.
                              // الفتح على منطقة النص وحدها، والإزالة
                              // زر شقيق بعقدته الخاصة.
                              child: SoftCard(
                                palette: p,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Semantics(
                                        button: true,
                                        child: MergeSemantics(
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(
                                              DsRadius.sm,
                                            ),
                                            onTap: () => _openSurah(
                                              data,
                                              surah,
                                              highlightAyah: b.ayah,
                                            ),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.bookmark,
                                                  color: p.accent,
                                                ),
                                                const SizedBox(
                                                  width: DsSpacing.md,
                                                ),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        s.surahAyah(
                                                          context.language
                                                              .surahName(
                                                                b.surah,
                                                                surah.name,
                                                                surah
                                                                    .englishName,
                                                              ),
                                                          b.ayah,
                                                        ),
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .titleMedium
                                                            ?.copyWith(
                                                              color: p.text,
                                                            ),
                                                      ),
                                                      Directionality(
                                                        textDirection:
                                                            TextDirection.rtl,
                                                        child: Text(
                                                          surah.verses[b.ayah -
                                                              1],
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontFamily:
                                                                quranFontFamily,
                                                            fontSize: 16,
                                                            color: p.muted,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    AccessibleIconButton(
                                      // تسمية مميزة لكل علامة: «إزالة»
                                      // وحدها تتكرر في القائمة كلها.
                                      label:
                                          '${'إزالة العلامة المرجعية'.tr(context.language)} — '
                                          '${s.surahAyah(context.language.surahName(b.surah, surah.name, surah.englishName), b.ayah)}',
                                      icon: Icons.bookmark_remove_outlined,
                                      color: ensureContrast(
                                        p.accent,
                                        p.surface,
                                      ),
                                      onPressed: () => _removeBookmark(b),
                                    ),
                                    Icon(
                                      forwardChevron(context),
                                      color: p.muted,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        )
                    else
                      SliverList.builder(
                        itemCount: surahs.length,
                        itemBuilder: (context, index) {
                          final surah = surahs[index];
                          return Padding(
                            padding: const EdgeInsets.only(
                              bottom: DsSpacing.md,
                            ),
                            child: SoftCard(
                              palette: p,
                              onTap: () => _openSurah(data, surah),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    backgroundColor: p.accent.withValues(
                                      alpha: 0.18,
                                    ),
                                    foregroundColor: p.primary,
                                    child: Text(
                                      context.digits(surah.number),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: DsSpacing.md),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          context.language.surahName(
                                            surah.number,
                                            surah.name,
                                            surah.englishName,
                                          ),
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(color: p.text),
                                        ),
                                        Text(
                                          s.surahMeta(
                                            surah.isMeccan
                                                ? s.mushafMeccan
                                                : s.mushafMedinan,
                                            data.juzOf(surah.number, 1),
                                            data.pageOf(surah.number, 1),
                                          ),
                                          style: TextStyle(color: p.muted),
                                        ),
                                        // عدد الآيات داخل العمود المرن لا
                                        // نصًا جانبيًا غير قابل للكسر يفيض
                                        // بالصف عند خط كبير/عرض ضيق.
                                        Text(
                                          s.ayahCount(surah.ayahCount),
                                          style: TextStyle(color: p.muted),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: DsSpacing.sm),
                                  Icon(forwardChevron(context), color: p.muted),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: DsSpacing.xs),
                          Text(
                            s.mushafSourceNote,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: p.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class SurahReaderPage extends StatefulWidget {
  const SurahReaderPage({
    super.key,
    required this.palette,
    required this.data,
    required this.surah,
    this.highlightAyah,
  });

  final Palette palette;
  final QuranData data;
  final Surah surah;
  final int? highlightAyah;

  @override
  State<SurahReaderPage> createState() => _SurahReaderPageState();
}

class _SurahReaderPageState extends State<SurahReaderPage> {
  /// السورة المعروضة حاليًا: التنقل للتالية/السابقة يبدّلها في
  /// مكانها بلا عودة لفهرس السور وإعادة بنائه والتمرير فيه.
  late Surah _surah = widget.surah;

  /// آية تمييز خارج نطاق السورة (رابط/بيانات تالفة) تُتجاهل
  /// بدل حفظ موضع مستحيل أو قفزة لا تصل.
  late int? _highlight = _validHighlight(widget.surah, widget.highlightAyah);

  static int? _validHighlight(Surah surah, int? ayah) =>
      (ayah != null && ayah >= 1 && ayah <= surah.ayahCount) ? ayah : null;

  void _savePosition(AyahPosition position) {
    unawaited(_local.setLastPosition(position).catchError((Object _) {}));
  }

  Future<void> _toggleWithFeedback(Future<bool> Function() toggle) async {
    try {
      await toggle();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(context.language),
            ),
          ),
        );
      }
    }
    if (mounted) setState(() {});
  }

  final _scrollController = ScrollController();
  final _local = LocalStateController.instance;

  /// خط المصحف وخط التركيز وعدم الإزعاج من الإعدادات المحفوظة؛
  /// الافتراضيات تعمل فورًا وتُستبدل عند وصول المحفوظ.
  MushafTextSettings _text = MushafTextSettings();
  FocusReadingSettings _focus = FocusReadingSettings();
  DoNotDisturbSettings _dnd = DoNotDisturbSettings();

  /// لمس المستخدم خط التركيز قبل وصول الإعداد المحفوظ؛ وصوله
  /// المتأخر لا يدهس اختياره الأحدث، وحفظات التركيز متسلسلة.
  bool _focusTouched = false;
  Future<void> _focusSaveChain = Future.value();

  Future<void> _loadSettings() async {
    try {
      final settings = await const SharedPrefsSettingsStore().load();
      final notif = await SharedPrefsNotificationSettingsStore().load();
      if (!mounted) return;
      setState(() {
        _text = settings.mushafText;
        if (!_focusTouched) _focus = settings.focusReading;
        _dnd = notif.doNotDisturb;
      });
    } catch (_) {
      // تعذّر قراءة الإعدادات لا يمنع القراءة بالافتراضيات.
    }
  }

  Future<void> _saveFocusSettings(FocusReadingSettings focus) {
    _focus = focus;
    _focusTouched = true;
    _focusSaveChain = _focusSaveChain.then((_) async {
      try {
        const store = SharedPrefsSettingsStore();
        final current = await store.load();
        await store.save(current.copyWith(focusReading: focus));
      } catch (_) {
        // فشل الحفظ لا يقطع جلسة القراءة؛ يبقى الاختيار لهذه الجلسة.
      }
    });
    return _focusSaveChain;
  }

  /// ضغطة مزدوجة على زر التركيز لا تكدّس صفحتي تركيز:
  /// إغلاق إحداهما كان ينهي جلسة الكتم والأخرى ما تزال مفتوحة.
  bool _openingFocus = false;

  Future<void> _openFocus(BuildContext context) async {
    if (_openingFocus) return;
    _openingFocus = true;
    final p = widget.palette;
    final surah = _surah;
    final s = context.strings;
    final language = context.language;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FocusReadingPage(
            content: FocusContent(
              title: s.surahLabel(
                language.surahName(surah.number, surah.name, surah.englishName),
              ),
              ayahs: [
                for (var i = 0; i < surah.verses.length; i++)
                  FocusAyah(text: surah.verses[i], number: i + 1),
              ],
            ),
            palette: FocusPalette(
              background: p.background,
              surface: p.surface,
              primary: p.primary,
              accent: p.accent,
              text: p.text,
              muted: p.muted,
            ),
            settings: _focus,
            onSettingsChanged: _saveFocusSettings,
            mutedNote: _dnd.muteDuringFocus
                ? (_dnd.includePrayerNotifications
                          ? 'إشعارات إصغاء مكتومة أثناء التركيز، بما فيها إشعارات الصلاة.'
                          : 'إشعارات إصغاء مكتومة أثناء التركيز، عدا إشعارات الصلاة.')
                      .tr(language)
                : null,
          ),
        ),
      );
    } finally {
      _openingFocus = false;
    }
  }

  AyahPosition _position(int ayah) =>
      AyahPosition(surah: _surah.number, ayah: ayah);

  @override
  void initState() {
    super.initState();
    // Opening a surah/ayah is the new «where I stopped», saved locally.
    _savePosition(_position(_highlight ?? 1));
    _local
        .load()
        .then((_) {
          if (mounted) setState(() {});
        })
        .catchError((Object _) {});
    _loadSettings();
    if (_highlight != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToHighlight(0));
    }
  }

  @override
  void didUpdateWidget(SurahReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // الأب غيّر السورة صراحة: تُعتمد ولو كنا تنقلنا داخليًا
    // قبلها؛ التنقل الداخلي وحده لا يغيّر widget.surah.
    if (widget.surah.number != oldWidget.surah.number ||
        widget.highlightAyah != oldWidget.highlightAyah) {
      _surah = widget.surah;
      _highlight = _validHighlight(widget.surah, widget.highlightAyah);
      _savePosition(_position(_highlight ?? 1));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        if (_highlight != null) {
          _jumpToHighlight(0);
        } else {
          _scrollController.jumpTo(0);
        }
      });
    }
  }

  /// سورة تالية/سابقة في المكان نفسه: تمرير للأعلى، تمييز
  /// سابق يُلغى، وموضع أخير جديد عند أول آية من السورة.
  void _goToSurah(int number) {
    if (number < 1 || number > widget.data.surahs.length) return;
    if (number == _surah.number) return;
    setState(() {
      _surah = widget.data.surah(number);
      _highlight = null;
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _savePosition(_position(1));
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// القائمة كسولة (SliverList.builder) فآية التمييز البعيدة
  /// غير مبنية عند الفتح: قفزة أولى بتقدير نسبة حروف ما قبلها
  /// من مجموع السورة (ارتفاع الآية يتناسب تقريبًا مع طولها)،
  /// ثم تصحيح باتجاه الصفوف المبنية فعلًا حتى تُبنى الآية
  /// فيُمرَّر إليها بدقة. قبل الكسل كانت البقرة وحدها تبني
  /// 286 صفًا بنحو 41 ألف عنصر دفعة واحدة (قياس منطقي في
  /// بيئة الاختبار)؛ الآن يُبنى المرئي ومحيطه فقط.
  void _jumpToHighlight(int attempt) {
    if (!mounted || !_scrollController.hasClients) return;
    final highlight = _highlight;
    if (highlight == null) return;
    // النص فقرة واحدة: قفزة بتقدير نسبة حروف ما قبل الآية.
    final verses = _surah.verses;
    var before = 0;
    var total = 0;
    for (var i = 0; i < verses.length; i++) {
      total += verses[i].length;
      if (i + 1 < highlight) before += verses[i].length;
    }
    final fraction = total == 0 ? 0.0 : before / total;
    final position = _scrollController.position;
    _scrollController.jumpTo(
      (fraction * position.maxScrollExtent).clamp(
        0.0,
        position.maxScrollExtent,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final surah = _surah;
    final s = context.strings;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        title: Text(
          s.surahLabel(
            context.language.surahName(
              surah.number,
              surah.name,
              surah.englishName,
            ),
          ),
        ),
        centerTitle: true,
        actions: [
          AccessibleIconButton(
            key: const ValueKey('surah-previous'),
            label: 'السورة السابقة'.tr(context.language),
            icon: context.language.backChevron,
            color: ensureContrast(p.primary, p.background),
            onPressed: surah.number > 1
                ? () => _goToSurah(surah.number - 1)
                : null,
          ),
          AccessibleIconButton(
            key: const ValueKey('surah-next'),
            label: 'السورة التالية'.tr(context.language),
            icon: context.language.forwardChevron,
            color: ensureContrast(p.primary, p.background),
            onPressed: surah.number < widget.data.surahs.length
                ? () => _goToSurah(surah.number + 1)
                : null,
          ),
          AccessibleIconButton(
            key: const ValueKey('surah-open-focus'),
            label: 'وضع تركيز القراءة'.tr(context.language),
            icon: Icons.fullscreen,
            color: ensureContrast(p.primary, p.background),
            onPressed: () => _openFocus(context),
          ),
        ],
      ),
      // قائمة كسولة: يُبنى المرئي من الآيات فقط مهما طالت
      // السورة؛ مظهر البطاقة الواحدة محفوظ بقطع متصلة
      // (سطح وحدود جانبية وزوايا عند الطرفين فقط). العرض
      // مقصوص على الشاشات الواسعة حتى لا يطول سطر الآية.
      body: ResponsiveContent(
        child: CustomScrollView(
          controller: _scrollController,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                DsSpacing.xl,
                DsSpacing.md,
                DsSpacing.xl,
                DsSpacing.lg,
              ),
              sliver: SliverToBoxAdapter(
                child: Text(
                  s.readerMeta(
                    surah.isMeccan ? s.mushafMeccan : s.mushafMedinan,
                    surah.ayahCount,
                    widget.data.juzOf(surah.number, 1),
                    widget.data.pageOf(surah.number, 1),
                  ),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.muted),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                DsSpacing.xl,
                0,
                DsSpacing.xl,
                DsSpacing.lg,
              ),
              sliver: SliverToBoxAdapter(
                child: Container(
                  key: const ValueKey('surahContinuousText'),
                  padding: DsSpacing.card,
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: DsRadius.card,
                    border: Border.all(
                      color: p.background == p.surface
                          ? p.text
                          : p.accent.withValues(alpha: 0.18),
                      width: p.background == p.surface ? 2.0 : 1.0,
                    ),
                  ),
                  // نص متدفق في فقرة واحدة كصفحة المصحف: بلا
                  // بطاقة لكل آية وبلا أيقونات إشارة/صح بجانبها؛
                  // الضغط على آية يفتح إجراءاتها سفليًا.
                  child: ContinuousAyahText(
                    ayahs: [
                      for (var i = 0; i < surah.verses.length; i++)
                        (
                          surah: surah.number,
                          ayah: i + 1,
                          text: surah.verses[i],
                          surahName: context.language.surahName(
                            surah.number,
                            surah.name,
                            surah.englishName,
                          ),
                        ),
                    ],
                    style: _text.ayahTextStyle(color: p.text),
                    markerColor: ensureContrast(p.primary, p.surface),
                    highlight: _highlight == null
                        ? null
                        : (surah.number, _highlight!),
                    highlightColor: p.accent.withValues(alpha: 0.18),
                    onTapAyah: (ayah) {
                      _savePosition(_position(ayah.ayah));
                      showAyahActionsSheet(
                        context,
                        ayah: ayah,
                        isBookmarked: _local.isBookmarked(_position(ayah.ayah)),
                        onToggleBookmark: () => _toggleWithFeedback(
                          () => _local.toggleBookmark(_position(ayah.ayah)),
                        ),
                        isMemorized: _local.isMemorized(_position(ayah.ayah)),
                        onToggleMemorized: () => _toggleWithFeedback(
                          () => _local.toggleMemorized(_position(ayah.ayah)),
                        ),
                        onTasmee: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => TasmeePage(
                              palette: p,
                              initialSurahNumber: ayah.surah,
                              initialFromAyah: ayah.ayah,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            // نهاية السورة تقود للتالية مباشرة (والسابقة تحتها)
            // بدل الرجوع للفهرس؛ الأسماء ظاهرة حتى يعرف القارئ
            // وجهته قبل الضغط، وعند الطرفين تُحذف غير الموجودة.
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                DsSpacing.xl,
                0,
                DsSpacing.xl,
                DsSpacing.xxl,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (surah.number < widget.data.surahs.length)
                      FilledButton.icon(
                        key: const ValueKey('surah-footer-next'),
                        onPressed: () => _goToSurah(surah.number + 1),
                        icon: Icon(context.language.forwardChevron),
                        label: Text(
                          '${'السورة التالية'.tr(context.language)}: '
                          '${s.surahLabel(context.language.surahName(surah.number + 1, widget.data.surah(surah.number + 1).name, widget.data.surah(surah.number + 1).englishName))}',
                          // بلا قصّ: اسم السورة يلفّ عند خط كبير/عرض ضيق.
                          textAlign: TextAlign.center,
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: p.primary,
                          foregroundColor: p.background,
                          padding: const EdgeInsets.symmetric(
                            vertical: DsSpacing.md,
                          ),
                        ),
                      ),
                    if (surah.number > 1) ...[
                      const SizedBox(height: DsSpacing.md),
                      OutlinedButton.icon(
                        key: const ValueKey('surah-footer-previous'),
                        onPressed: () => _goToSurah(surah.number - 1),
                        icon: Icon(context.language.backChevron),
                        label: Text(
                          '${'السورة السابقة'.tr(context.language)}: '
                          '${s.surahLabel(context.language.surahName(surah.number - 1, widget.data.surah(surah.number - 1).name, widget.data.surah(surah.number - 1).englishName))}',
                          // بلا قصّ: اسم السورة يلفّ عند خط كبير/عرض ضيق.
                          textAlign: TextAlign.center,
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.primary,
                          padding: const EdgeInsets.symmetric(
                            vertical: DsSpacing.md,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// قسم التسميع: جلسة حقيقية واحدة فقط (اختيار سورة/نطاق/رواية،
/// آيات مخفية، تسجيل، تحليل، تقرير). كانت تحته بطاقة تجريبية
/// بميكروفون وهمي وآية ثابتة ومحدد رواية ثانٍ يربك أول مستخدم
/// ويخفي الجلسة كلها عند اختيار رواية بلا AI؛ حُذفت، ومحدد
/// الرواية داخل الجلسة نفسها يبقي التسميع اليدوي متاحًا لغير حفص
/// مع تعطيل التحليل وحده.
class TasmeePage extends StatefulWidget {
  const TasmeePage({
    super.key,
    required this.palette,
    this.initialSurahNumber = 1,
    this.initialFromAyah = 1,
  });

  final Palette palette;
  final int initialSurahNumber;
  final int initialFromAyah;

  @override
  State<TasmeePage> createState() => _TasmeePageState();
}

class _TasmeePageState extends State<TasmeePage> {
  final _recordingController = RecordingController(
    recorder: DeviceRecorder(),
    playback: AudioPlayback(),
  );
  final _analysisController = AnalysisController(
    AnalysisClient.fromEnvironment(),
  );

  // Future ثابت لا يُنشأ في build حتى لا يعيد FutureBuilder
  // الاشتراك (ووميض مؤشر التحميل) عند كل إعادة بناء.
  late Future<QuranData> _quranFuture = QuranData.load();

  /// الرواية الافتراضية من الإعداد الاختياري إن اختارها المستخدم؛
  /// التصحيح الذكي يبقى لحفص فقط داخل الجلسة نفسها.
  TasmeeRiwaya _initialRiwaya = TasmeeRiwaya.hafs;

  @override
  void initState() {
    super.initState();
    const SharedPrefsOnboardingStore()
        .loadProfile()
        .then((profile) {
          if (!mounted || profile == null) return;
          setState(() => _initialRiwaya = profile.riwaya.tasmeeRiwaya);
        })
        .catchError((Object _) {});
  }

  @override
  void dispose() {
    _recordingController.dispose();
    _analysisController.dispose();
    super.dispose();
  }

  /// إنهاء جلسة تسميع يُسجَّل مرة واحدة في إحصاءات اليوم
  /// (onFinished لا يُستدعى إلا عند الإنهاء الفعلي، والجلسة
  /// الفارغة بلا تقييم ولا دقيقة لا تُسجَّل). فشل التسجيل لا
  /// يعطّل شاشة الملخص.
  void _recordTasmeeSession(TasmeeSummary summary) {
    final event = tasmeeSessionStatsEvent(
      date: DateTime.now(),
      markedAyahs: summary.completedCount + summary.stumbledCount,
      elapsed: summary.elapsed,
    );
    if (event == null) return;
    unawaited(recordStatsEvent(event).catchError((Object _) {}));
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final s = context.strings;
    return PageShell(
      palette: p,
      title: s.tasmeeTitle,
      children: [
        SessionTipCard(id: 'tasmee', text: s.tasmeeDisclaimer),
        FutureBuilder<QuranData>(
          future: _quranFuture,
          builder: (context, snap) {
            if (snap.hasError) {
              // بلا هذا الفرع يدور مؤشر التحميل للأبد عند فشل التحميل.
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LiveRegionText(
                    s.mushafLoadError,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.text, height: 1.6),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  DsPrimaryButton(
                    label: s.tasmeeTryAgain,
                    icon: Icons.refresh,
                    onPressed: () => setState(() {
                      _quranFuture = QuranData.load();
                    }),
                  ),
                ],
              );
            }
            return snap.hasData
                ? TasmeeSessionView(
                    data: snap.data!,
                    recordingController: _recordingController,
                    analysisController: _analysisController,
                    sessionStore: const SharedPrefsTasmeeSessionStore(),
                    onFinished: _recordTasmeeSession,
                    onAiAnalysisResult: feedAiResultToHifzPlan,
                    initialRiwaya: _initialRiwaya,
                    initialSurahNumber: widget.initialSurahNumber,
                    initialFromAyah: widget.initialFromAyah,
                  )
                : Semantics(
                    label: s.mushafLoading,
                    child: const Center(child: CircularProgressIndicator()),
                  );
          },
        ),
      ],
    );
  }
}

class ProgressPage extends StatelessWidget {
  const ProgressPage({super.key, required this.palette});

  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final s = context.strings;
    return PageShell(
      palette: p,
      title: s.progressTitle,
      children: [
        // مهام اليوم أولًا كما في تطبيقات الحفظ الناجحة؛ النسبة
        // ملخص ثانوي مضغوط بعدها لا بطاقة عملاقة قبل الفعل.
        const _HifzSection(),
        const SizedBox(height: DsSpacing.lg),
        FutureBuilder<LocalState>(
          future: LocalStateController.instance.load(),
          builder: (context, snap) {
            final state = snap.data;
            final fraction = state?.memorizedFraction ?? 0;
            final count = state?.memorized.length ?? 0;
            return SoftCard(
              palette: p,
              child: Column(
                children: [
                  // رقم كبير غير قابل للكسر: يُصغَّر ليناسب البطاقة
                  // الضيقة بدل أن يفيض عنها عند خط 200%.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      s.percentLabel((fraction * 100).toStringAsFixed(1)),
                      style: TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w900,
                        color: p.primary,
                      ),
                    ),
                  ),
                  Text(
                    s.memorizedOfTotal(count, 6236),
                    style: TextStyle(color: p.muted),
                  ),
                  const SizedBox(height: DsSpacing.lg),
                  Semantics(
                    container: true,
                    label: s.progressTitle,
                    value: s.percentLabel((fraction * 100).toStringAsFixed(1)),
                    child: ExcludeSemantics(
                      child: LinearProgressIndicator(
                        value: fraction,
                        minHeight: 12,
                        borderRadius: DsRadius.button,
                        color: ensureContrast(p.accent, p.surface),
                        backgroundColor: p.accent.withValues(alpha: 0.16),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: DsSpacing.lg),
        _MutashabihatSection(palette: p),
        const SizedBox(height: DsSpacing.lg),
        for (final item in [
          (
            s.progressFocusTitle,
            s.progressFocusBody,
            Icons.fact_check_outlined,
          ),
        ]) ...[
          SoftCard(
            palette: p,
            // كانت بطاقة بسهم بلا وجهة ونص ثابت يدّعي أخطاء
            // المستخدم؛ الآن تفتح إحصاءات ملحوظاته المحلية
            // الحقيقية (والفراغ يُعرض فراغًا هناك).
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ErrorStatsPage()),
            ),
            child: Row(
              children: [
                Icon(item.$3, color: p.accent, size: 28),
                const SizedBox(width: DsSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.$1,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: p.text),
                      ),
                      const SizedBox(height: DsSpacing.xs),
                      Text(item.$2, style: TextStyle(color: p.muted)),
                    ],
                  ),
                ),
                Icon(forwardChevron(context), color: p.muted),
              ],
            ),
          ),
          const SizedBox(height: DsSpacing.md),
        ],
      ],
    );
  }
}

class WorshipPage extends StatefulWidget {
  const WorshipPage({
    super.key,
    required this.palette,
    required this.mode,
    required this.onThemeChanged,
  });

  final Palette palette;
  final AppThemeMode mode;
  final ValueChanged<AppThemeMode> onThemeChanged;

  @override
  State<WorshipPage> createState() => _WorshipPageState();
}

class _WorshipPageState extends State<WorshipPage> {
  LocationChoice _location = LocationChoice.defaultCairo;
  AppSettings _appSettings = AppSettings();

  /// تصحيح رؤية الهلال المحفوظ: يصل لبطاقة المواقيت والإشعارات
  /// حتى يتبع تمديد عشاء أم القرى رمضانَ بلد المستخدم.
  int _hijriOffsetDays = 0;
  bool _wasVisible = false;
  final _notifPort = _sharedNotifPort;
  final _notifications = _sharedNotifications;
  NotificationSettings _notifSettings = NotificationSettings();

  /// تطبيق إعدادات إشعارات جارٍ من بطاقة هذا القسم (طلب إذن ثم
  /// حفظ وجدولة): إعادة القراءة عند عودة القسم تنتظره حتى لا تقرأ
  /// المخزن قبل حفظه فتردّ المفاتيح لقيمتها السابقة.
  Future<void>? _notifApplyFuture;

  /// يزيد مع كل تبديل: تطبيق تأخر في طلب الإذن لا يدهس تبديلًا
  /// أحدث اكتمل قبله (إطفاء الكل مثلًا) بإعداداته الأقدم.
  int _notifApplyGeneration = 0;

  /// حالة إذن إشعارات النظام لتنبيه الرفض في البطاقة؛ null حتى
  /// يكتمل الفحص أو إن تعذّر معرفتها.
  bool? _notifPermission;

  PrayerCalculator _calc() => PrayerCalculator(
    latitude: _location.latitude,
    longitude: _location.longitude,
    timezoneOffsetHours: DateTime.now().timeZoneOffset.inMinutes / 60,
    method: _appSettings.calculationMethod,
    madhab: _appSettings.asrMadhab,
    hijriOffsetDays: _hijriOffsetDays,
  );

  PrayerCalculatorForDate _calcForDate() => deviceCalculatorForDate(
    latitude: _location.latitude,
    longitude: _location.longitude,
    method: _appSettings.calculationMethod,
    madhab: _appSettings.asrMadhab,
    hijriOffsetDays: _hijriOffsetDays,
  );

  Future<void> _refreshNotifPermission() async {
    try {
      final granted = await _notifPort.checkPermissions();
      if (mounted) setState(() => _notifPermission = granted);
    } catch (_) {
      // تعذّر الفحص: لا تنبيه رفض بلا يقين.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // عودة القسم للظهور (تبديل تبويب/رجوع من الإعدادات/سفر غيّر
    // منطقة الجهاز): أعد قراءة الموقع وطريقة الحساب المحفوظة حتى
    // لا تبقى مواقيت مدينة أو طريقة قديمة معروضة. قراءة محلية فقط،
    // بلا طلب إذن موقع.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_wasVisible) {
      _reloadLocationAndSettings();
      _refreshNotifPermission();
    }
    _wasVisible = visible;
  }

  Future<void> _reloadLocationAndSettings() async {
    // تطبيق جارٍ من بطاقة هذا القسم يكتب المخزن؛ انتظر اكتماله
    // حتى لا تقرأ إعادة القراءة ما قبله وتردّ المفاتيح.
    await _notifApplyFuture;
    final saved = await const SharedPrefsLocationChoiceStore().load();
    final appSettings = await const SharedPrefsSettingsStore().load();
    // إعدادات الإشعارات تُقرأ أيضًا: تغييرها من صفحة الإعدادات أو
    // استعادة نسخة أو حذف البيانات كان يترك مفاتيح هذا القسم على
    // قيمها القديمة، وأول تبديل بعدها يدهس المحفوظ الجديد بها.
    final notifSettings = await _notifications.store.load();
    // تغيير تصحيح الرؤية في صفحة الهجري ثم الرجوع: عشاء أم القرى
    // عند حدّي رمضان والإشعارات يجب أن يتبعاه فورًا.
    final hijriOffsetDays = await loadSavedHijriOffsetDays();
    if (!mounted) return;
    // لا موقع محفوظ (حذف بيانات مثلًا) يعني الافتراضي، لا بقاء
    // مدينة سابقة معروضة بينما الإشعارات تُجدول بالافتراضي.
    final effectiveLocation = saved ?? LocationChoice.defaultCairo;
    final locationOrMethodChanged =
        effectiveLocation != _location ||
        appSettings.calculationMethod != _appSettings.calculationMethod ||
        appSettings.asrMadhab != _appSettings.asrMadhab ||
        hijriOffsetDays != _hijriOffsetDays;
    if (locationOrMethodChanged || notifSettings != _notifSettings) {
      setState(() {
        _location = effectiveLocation;
        _appSettings = appSettings;
        _notifSettings = notifSettings;
        _hijriOffsetDays = hijriOffsetDays;
      });
    } else {
      _appSettings = appSettings;
    }
    if (locationOrMethodChanged) await _rescheduleNotifications();
  }

  @override
  void initState() {
    super.initState();
    _initLocationAndNotifications();
  }

  Future<void> _initLocationAndNotifications() async {
    final saved = await const SharedPrefsLocationChoiceStore().load();
    _appSettings = await const SharedPrefsSettingsStore().load();
    _hijriOffsetDays = await loadSavedHijriOffsetDays();
    if (!mounted) return;
    if (saved != null) setState(() => _location = saved);
    _notifSettings = await _notifications.store.load();
    if (!mounted) return;
    setState(() {});
    await _refreshNotifPermission();
    // تمديد أفق الإشعارات عند كل فتح، بلا طلب أي إذن هنا.
    await _rescheduleNotifications();
  }

  /// إعادة جدولة الإشعارات عمل خلفي: فشل المنصة فيه (إذن، قناة،
  /// منبه دقيق) لا يجوز أن يصعد خطأً غير ملتقط عند فتح القسم أو
  /// تغيير الموقع؛ الإعدادات محفوظة وستُعاد الجدولة في الفتح التالي.
  Future<void> _rescheduleNotifications() async {
    try {
      final settings = await _notifications.store.load();
      final (hifzPlan, wirdPlan) = await _loadSmartPlans(settings);
      await _notifications.reschedule(
        calculator: _calc(),
        settings: settings,
        hifzPlan: hifzPlan,
        wirdPlan: wirdPlan,
        calculatorForDate: _calcForDate(),
      );
    } catch (e) {
      debugPrint('تعذّرت إعادة جدولة الإشعارات: $e');
    }
  }

  /// حفظ إعدادات إشعارات جديدة من بطاقة القسم وجدولتها، مع طلب
  /// الإذن عند التفعيل. لا يرمي: رفض الإذن أو فشل المنصة لا يمنع
  /// حفظ اختيار المستخدم ولا يصعد خطأً غير ملتقط.
  Future<void> _applyNotifSettings(
    NotificationSettings settings,
    int generation,
  ) async {
    if (settings.anyEnabled) {
      try {
        await _notifPort.requestPermissions(exactAlarm: true);
      } catch (e) {
        debugPrint('تعذّر طلب إذن الإشعارات: $e');
      }
      await _refreshNotifPermission();
    }
    // تبديل أحدث بدأ أثناء طلب الإذن: هو من يحفظ ويجدول، وهذا
    // الأقدم لا يدهسه ولو وصل إلى الحفظ بعده.
    if (generation != _notifApplyGeneration) return;
    try {
      final (hifzPlan, wirdPlan) = await _loadSmartPlans(settings);
      if (generation != _notifApplyGeneration) return;
      await _notifications.applySettings(
        calculator: _calc(),
        settings: settings,
        hifzPlan: hifzPlan,
        wirdPlan: wirdPlan,
        calculatorForDate: _calcForDate(),
      );
    } catch (e) {
      debugPrint('تعذّرت جدولة الإشعارات بالإعدادات الجديدة: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final s = context.strings;
    return PageShell(
      palette: p,
      title: s.worshipTitle,
      children: [
        PrayerTimesCard(
          latitude: _location.latitude,
          longitude: _location.longitude,
          method: _appSettings.calculationMethod,
          madhab: _appSettings.asrMadhab,
          hijriOffsetDays: _hijriOffsetDays,
          locationName: _location.displayLabelForLanguage(context.language),
          bellEnabled: _notifSettings.prayerEnabled,
          onBellChanged: (prayer, enabled) {
            final settings = _notifSettings.withPrayer(prayer, enabled);
            setState(() => _notifSettings = settings);
            _notifApplyFuture = _applyNotifSettings(
              settings,
              ++_notifApplyGeneration,
            );
          },
          palette: PrayerTimesPalette(
            surface: p.surface,
            primary: p.primary,
            accent: p.accent,
            text: p.text,
            muted: p.muted,
          ),
        ),
        const SizedBox(height: DsSpacing.lg),
        const AdhkarView(),
        const SizedBox(height: DsSpacing.lg),
        // عمود واحد عند عرض ضيق أو خط كبير: خليتان ضيقتان تجعلان
        // العنوان يلتف لأسطر كثيرة فيفيض أسفل الخلية مهما طالت،
        // وارتفاع الخلية ينمو مع مقياس الخط لا نسبة عرض ثابتة.
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final singleColumn = constraints.maxWidth < 340 || scale >= 1.3;
            return GridView.count(
              // واسعًا ثلاث خلايا بدل خليتين عملاقتين؛ الخط الكبير
              // يبقى عمودًا واحدًا كما كان.
              crossAxisCount: singleColumn
                  ? 1
                  : (constraints.maxWidth >= 700 ? 3 : 2),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: singleColumn ? 128 + 110 * scale : 152,
              children: [
                // بطاقات بوجهات حقيقية فقط: الأذكار والمواقيت
                // معروضة أصلًا أعلى هذه الصفحة، ولا محتوى «سنن»
                // في التطبيق بعد — بطاقة بلا فعل أو بلا محتوى
                // وعد كاذب في رحلة المستخدم.
                for (final item in [
                  ('qibla', s.worshipQibla, Icons.explore_outlined),
                  ('teacher', s.worshipLiveTeacher, Icons.school_outlined),
                  (
                    'tajweed',
                    s.worshipTajweedLessons,
                    Icons.record_voice_over_outlined,
                  ),
                ])
                  SoftCard(
                    palette: p,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => switch (item.$1) {
                          'teacher' => VolunteerHubPage(palette: p),
                          'tajweed' => const TajweedPage(),
                          _ => QiblaPage(
                            latitude: _location.latitude,
                            longitude: _location.longitude,
                            locationName: _location.displayLabelForLanguage(
                              context.language,
                            ),
                          ),
                        },
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(item.$3, color: p.accent, size: 30),
                        const SizedBox(height: DsSpacing.md),
                        Text(
                          item.$2,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: p.text,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: DsSpacing.lg),
        HijriCard(
          palette: HijriPalette(
            surface: p.surface,
            primary: p.primary,
            accent: p.accent,
            text: p.text,
            muted: p.muted,
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => HijriPage(
                palette: HijriPalette(
                  surface: p.surface,
                  primary: p.primary,
                  accent: p.accent,
                  text: p.text,
                  muted: p.muted,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: DsSpacing.lg),
        // الموقع والتنبيهات إعداد لا فعل يومي: مطوية كما في
        // ختمة، تُفتح عند الحاجة ولا تزاحم الصلاة والأذكار.
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(
            s.worshipLocation,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: p.text,
            ),
          ),
          children: [
            LocationPickerCard(
              initialChoice: _location,
              store: const SharedPrefsLocationChoiceStore(),
              palette: LocationPalette(
                surface: p.surface,
                primary: p.primary,
                accent: p.accent,
                text: p.text,
                muted: p.muted,
              ),
              onChanged: (choice) async {
                setState(() => _location = choice);
                await _rescheduleNotifications();
              },
            ),
            const SizedBox(height: DsSpacing.lg),
            NotificationSettingsCard(
              settings: _notifSettings,
              permissionGranted: _notifPermission,
              onRequestPermission: () async {
                try {
                  // زر صريح: force حتى بعد رفض سابق في الجلسة.
                  await _notifPort.requestPermissions(
                    exactAlarm: true,
                    force: true,
                  );
                } catch (e) {
                  debugPrint('تعذّر طلب إذن الإشعارات: $e');
                }
                await _refreshNotifPermission();
                await _rescheduleNotifications();
              },
              onChanged: (settings) {
                setState(() => _notifSettings = settings);
                _notifApplyFuture = _applyNotifSettings(
                  settings,
                  ++_notifApplyGeneration,
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

/// قسم الورد/الختمة في الرئيسية (الافتراضي): يحمّل المصحف والخطة المحفوظة محليًا.
class _WirdSection extends StatefulWidget {
  const _WirdSection({required this.palette});

  final Palette palette;

  @override
  State<_WirdSection> createState() => _WirdSectionState();
}

class _WirdSectionState extends State<_WirdSection> {
  static const _key = kWirdPlanKey;
  QuranData? _data;
  WirdPlan? _plan;
  bool _loaded = false;
  bool _wasVisible = false;

  /// نص الخطة المحفوظة كما قُرئ/كُتب آخر مرة: عودة القسم للظهور
  /// تقارن النص أولًا، فلا يُفكّ ترميز خطة ضخمة (آية/يوم) في كل
  /// تبديل تبويب ما لم تتغير فعلًا (استعادة/حذف من الإعدادات).
  String? _planRaw;

  /// حفظ خطة جارٍ من هذا القسم: إعادة القراءة تنتظره حتى لا
  /// تقرأ ما قبل كتابته وتردّ التقدم المعروض.
  Future<void>? _saveFuture;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // القسم حيّ في IndexedStack: استعادة نسخة أو حذف البيانات من
    // الإعدادات يغيّران الخطة المحفوظة خلفه، فبلا إعادة قراءة عند
    // العودة يبقى يعرض الخطة القديمة وإنجاز يوم منها يبعثها فوق
    // المستعادة/المحذوفة.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_wasVisible && _loaded) _reloadPlan();
    _wasVisible = visible;
  }

  Future<void> _reloadPlan() async {
    await _saveFuture;
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      // فشل قراءة التخزين لا يهدم القسم ولا يمحو الخطة المعروضة.
      return;
    }
    final raw = safePrefsString(prefs, _key);
    if (!mounted || raw == _planRaw) return;
    if (raw == null) {
      // اختفت الخطة (حذف/استعادة بلا خطة): مسار التحميل الكامل
      // ينشئها من اختيارات الإعداد إن وُجدت كما عند أول فتح.
      await _load();
      return;
    }
    _planRaw = raw;
    // بفهرس المصحف تُصلح صفحات أيام مزاحة في نسخة مستعادة
    // بدل عرضها كما هي؛ بلا بيانات بعدُ يبقى الفك الشكلي.
    final data = _data;
    setState(
      () => _plan = WirdPlan.decode(
        raw,
        index: data == null ? null : WirdMushafIndex.fromData(data),
      ),
    );
  }

  Future<void> _load() async {
    final QuranData data;
    final SharedPreferences prefs;
    try {
      data = await QuranData.load();
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      // فشل التخزين/البيانات لا يصعد استثناءً غير ملتقط يهدم
      // الرئيسية؛ القسم يظهر بلا خطة قابلة لإعادة المحاولة
      // بإعادة الفتح، وبقية الشاشة تعمل.
      if (mounted) setState(() => _loaded = true);
      return;
    }
    _planRaw = safePrefsString(prefs, _key);
    var plan = WirdPlan.decode(_planRaw, index: WirdMushafIndex.fromData(data));
    if (plan == null) {
      // اختيارات إعداد محفوظة بلا خطة ورد (مثلًا بعد استعادة
      // نسخة): تُنشأ الخطة منها هنا، ولا تُستبدل خطة موجودة.
      final profile = await const SharedPrefsOnboardingStore()
          .loadProfile()
          .catchError((Object _) => null);
      if (profile != null) {
        plan = onboardingWirdPlan(
          profile: profile,
          index: WirdMushafIndex.fromData(data),
        );
        if (plan != null) {
          // false = لم تصل القرص: لا يُدَّعى في _planRaw أنها
          // محفوظة، وإلا قارنت إعادة القراءة نصًّا وهميًا فأعادت
          // إنشاء الخطة كل عودة أو أخفت اختلاف القرص. الخطة
          // المعروضة في الجلسة تبقى، وأول حفظ تالٍ يكتبها.
          final encoded = plan.encode();
          if (await prefs.setString(_key, encoded)) _planRaw = encoded;
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _data = data;
      _plan = plan;
      _loaded = true;
    });
  }

  Future<void> _save(WirdPlan plan) {
    final future = _saveNow(plan);
    // إعادة القراءة تنتظر الحفظ ولا ترث خطأه: فشلُه يصل
    // WirdPage فيُعلن ولا يُسجَّل إحصاء، وانتظارُه هنا بخطأ
    // غير ملتقط كان يصعد عند كل عودة للظهور بعد فشل واحد.
    _saveFuture = future.catchError((Object _) {});
    return future;
  }

  Future<void> _saveNow(WirdPlan plan) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = plan.encode();
    // false = لم تصل القرص: تُرمى كبقية مخازن الطبقة، وإلا
    // أعلنت الواجهة إنجازًا وسجّلت إحصاءه ثم عاد التقدم عند
    // الفتح التالي، وأُعيدت جدولة التذكيرات بخطة غير محفوظة.
    if (!await prefs.setString(_key, encoded)) {
      throw StateError('wird plan save failed');
    }
    _planRaw = encoded;
    if (mounted) setState(() => _plan = plan);
    // إنجاز الورد يزيل سبب تذكير التأخر؛ إعادة الجدولة تلغيه قبل
    // إطلاقه (والعكس: خطة جديدة متأخرة تُقيَّم فورًا). لا تنتظرها
    // كتابةُ التقدم ولا تسجيلُ الإحصاء بعدها.
    unawaited(_rescheduleNotificationsFromPrefs());
  }

  /// إنجاز يوم ورد يُسجَّل مؤرخًا في سجل الإحصاء اليومي بآيات
  /// اليوم المنجز (بعد حفظ الخطة، بترتيب WirdPage). فشل التسجيل
  /// لا يلغي الإنجاز المحفوظ ولا يعطّل الشاشة.
  Future<void> _recordCompletion(WirdPlan plan) async {
    final done = plan.previousDay;
    if (done == null) return;
    try {
      await recordStatsEvent(
        StatsEvent(
          date: DateTime.now(),
          kind: StatsKind.wird,
          ayahs: done.ayahCount,
        ),
      );
    } catch (_) {
      // الإحصاء تابع للتقدم لا شرط له.
    }
  }

  /// التراجع عن آخر إنجاز يحذف أحدث تسجيل ورد مطابق لآياته.
  Future<void> _recordUndo(WirdPlan plan) async {
    final undone = plan.currentDay;
    if (undone == null) return;
    try {
      await removeLastStatsEvent(kind: StatsKind.wird, ayahs: undone.ayahCount);
    } catch (_) {
      // كما في التسجيل: لا يعطّل التراجع المحفوظ.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded || _data == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return WirdPage(
      data: _data!,
      plan: _plan,
      onPlanChanged: _save,
      onCompleteToday: _recordCompletion,
      onUndoCompletion: _recordUndo,
      // «اقرأ الورد» يفتح المصحف عند بداية ورد اليوم مباشرة.
      onReadWird: (day) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SurahReaderPage(
            palette: widget.palette,
            data: _data!,
            surah: _data!.surah(day.start.surah),
            highlightAyah: day.start.ayah,
          ),
        ),
      ),
    );
  }
}

/// خطة الحفظ في التقدم: سبق/سبقي/منزل ومراجعة متباعدة من المحفوظ المحلي.
class _HifzSection extends StatefulWidget {
  const _HifzSection();

  @override
  State<_HifzSection> createState() => _HifzSectionState();
}

class _HifzSectionState extends State<_HifzSection> {
  static const _key = kHifzPlanKey;
  QuranData? _data;
  HifzPlan? _plan;
  Set<AyahPosition> _memorized = {};
  bool _loaded = false;
  bool _loadFailed = false;
  bool _wasVisible = false;

  /// نص الخطة المحفوظة كما قُرئ/كُتب آخر مرة، كما في قسم
  /// الورد: العودة للظهور تقارن النص أولًا فلا يُفكّ ترميز
  /// الخطة في كل تبديل تبويب ما لم تتغير فعلًا.
  String? _planRaw;

  // الحفظ وإعادة القراءة على سلسلة كتابة الخطة المشتركة
  // (_enqueueHifzPlanWrite) مع تغذية إشارة AI: تقييمات سريعة
  // لا تهبط بترتيب معكوس، وإعادة القراءة لا تقرأ ما قبل
  // كتابة جارية (تقييمًا كانت أو إشارة) فتردّ التقدم المعروض.

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // القسم حيّ في IndexedStack، والخطة المحفوظة تتغير خلفه:
    // إشارة AI من تبويب التسميع تُكتب على القرص مباشرة،
    // واستعادة/حذف من الإعدادات يستبدلانها، وتعليم آية محفوظة
    // في القارئ يغيّر المحفوظ. بلا إعادة قراءة عند العودة كان
    // أول تقييم هنا يدهس إشارة AI/المستعادة بالخطة القديمة
    // في الذاكرة، وزر ضمّ المحفوظ لا يرى الجديد.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_wasVisible && _loaded) _reload();
    _wasVisible = visible;
  }

  void _reload() {
    unawaited(_enqueueHifzPlanWrite(_reloadNow).catchError((Object _) {}));
  }

  Future<void> _reloadNow() async {
    final data = _data;
    if (data == null) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = safePrefsString(prefs, _key);
    final local = await LocalStateController.instance.load();
    if (!mounted) return;
    if (raw == null && _planRaw != null) {
      // اختفت الخطة (حذف/استعادة بلا خطة): مسار التحميل
      // الكامل ينشئها من اختيارات الإعداد إن وُجدت كما عند
      // أول فتح، بدل إبقاء المحذوفة معروضة قابلة للبعث.
      _planRaw = null;
      await _load();
      return;
    }
    final planChanged = raw != _planRaw;
    final memorizedChanged =
        local.memorized.length != _memorized.length ||
        !local.memorized.containsAll(_memorized);
    if (!planChanged && !memorizedChanged) return;
    _planRaw = raw;
    setState(() {
      if (planChanged) {
        _plan = HifzPlan.decode(WirdMushafIndex.fromData(data), raw);
      }
      // نسخة جديدة دائمًا: HifzTodayPage يقارن بالهوية ليعرف
      // أن المحفوظ تغيّر فيعيد حساب زر الضمّ.
      _memorized = {...local.memorized};
    });
  }

  Future<void> _load() async {
    try {
      final data = await QuranData.load();
      final prefs = await SharedPreferences.getInstance();
      final local = await LocalStateController.instance.load();
      final index = WirdMushafIndex.fromData(data);
      _planRaw = safePrefsString(prefs, _key);
      var plan = HifzPlan.decode(index, _planRaw);
      if (plan == null) {
        // اختيارات إعداد محفوظة بلا خطة حفظ: تُنشأ الخطة من الهدف
        // والمستوى مبذورة بالمحفوظ، ولا تُستبدل خطة موجودة.
        final profile = await const SharedPrefsOnboardingStore()
            .loadProfile()
            .catchError((Object _) => null);
        if (profile != null) {
          plan = onboardingHifzPlan(
            profile: profile,
            index: index,
            memorized: local.memorized,
          );
          if (plan != null) {
            _planRaw = plan.encode();
            try {
              // false = لم تصل القرص: لا ندّعي خطة محفوظة؛
              // تبقى معروضة (أول تقييم يحفظها كاملة) مع إعلان
              // الفشل، و_planRaw فارغ فلا تُقارن إعادة القراءة
              // بنص لم يُكتب أصلًا.
              if (!await prefs.setString(_key, _planRaw!)) {
                throw StateError('hifz plan create save failed');
              }
            } catch (_) {
              _planRaw = null;
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(
                        context.language,
                      ),
                    ),
                  ),
                );
              }
            }
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _data = data;
        _plan = plan;
        _memorized = {...local.memorized};
        _loaded = true;
        _loadFailed = false;
      });
    } catch (_) {
      // فشل التحميل لا يترك مؤشرًا يدور للأبد بلا مخرج.
      if (mounted) {
        setState(() {
          _loaded = true;
          _loadFailed = true;
        });
      }
    }
  }

  /// أحدث خطة طُلب حفظها: صدى حفظ أقدم اكتمل أثناء انتظار
  /// الأحدث لا يُعاد للواجهة، وإلا دهس خطة التقييم الأحدث
  /// المعروضة وتراجع بها التقييم التالي.
  HifzPlan? _latestSave;

  void _save(HifzPlan plan) {
    _latestSave = plan;
    // إعادة جدولة الإشعارات بعد الحفظ خارج سلسلة الكتابة:
    // حسابها لا يجب أن يحبس إشارة AI أو حفظًا تاليًا خلفه،
    // وهي تقرأ الخطة من القرص فترى الأحدث على أي حال.
    unawaited(
      _enqueueHifzPlanWrite(() => _saveNow(plan))
          .then((saved) async {
            if (saved) await _rescheduleNotificationsFromPrefs();
          })
          .catchError((Object _) {}),
    );
  }

  Future<bool> _saveNow(HifzPlan plan) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _planRaw = plan.encode();
      // false = لم تصل القرص: تُرمى فيعلن مسار الفشل أدناه
      // ويُصفَّر _planRaw، بدل عرض تقييم محفوظ وإعادة جدولة
      // التذكيرات بخطة ليست على القرص ثم عودتها عند الفتح.
      if (!await prefs.setString(_key, _planRaw!)) {
        throw StateError('hifz plan save failed');
      }
    } catch (_) {
      // لا ندّعي حفظ تقدم لم يصل القرص: إعلان صريح، وإعادة
      // القراءة عند العودة التالية تردّ المعروض لما هو محفوظ.
      _planRaw = null;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(context.language),
            ),
          ),
        );
      }
      return false;
    }
    if (mounted && identical(plan, _latestSave)) {
      setState(() => _plan = plan);
    }
    // تقييم مراجعة يزيل استحقاقها؛ إعادة الجدولة في _save
    // تلغي تذكيرها قبل إطلاقه بدل تذكير بسبب أُنجز.
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadFailed || _data == null) {
      final s = context.strings;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LiveRegionText(
            s.mushafLoadError,
            textAlign: TextAlign.center,
            style: const TextStyle(height: 1.6),
          ),
          const SizedBox(height: DsSpacing.md),
          DsPrimaryButton(
            label: s.tasmeeTryAgain,
            icon: Icons.refresh,
            onPressed: () {
              setState(() {
                _loaded = false;
                _loadFailed = false;
              });
              _load();
            },
          ),
        ],
      );
    }
    return HifzTodayPage(
      data: _data!,
      plan: _plan,
      memorized: _memorized,
      onPlanChanged: _save,
    );
  }
}

/// متشابهات آخر آية وقفت عندها، مستخرجة آليًا من نص المصحف المحلي.
class _MutashabihatSection extends StatefulWidget {
  const _MutashabihatSection({required this.palette});

  final Palette palette;

  @override
  State<_MutashabihatSection> createState() => _MutashabihatSectionState();
}

class _MutashabihatSectionState extends State<_MutashabihatSection> {
  List<MutashabihMatch>? _matches;
  AyahPosition? _position;
  bool _loading = false;
  bool _loadFailed = false;
  bool _wasVisible = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // القسم حيّ في IndexedStack: قراءة آية أخرى في المصحف ثم
    // العودة كانت تبقي متشابهات الموضع القديم معروضة كأنها
    // لآخر موضع، بلا زر تحديث. تغيّر الموضع يصفّر النتائج
    // فيعود زر العرض ليحسبها للموضع الحالي.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_wasVisible && _matches != null) {
      final controller = LocalStateController.instance;
      if (controller.loaded) {
        final current =
            controller.state.lastPosition ??
            const AyahPosition(surah: 1, ayah: 1);
        if (current != _position) {
          setState(() {
            _matches = null;
            _position = null;
            _loadFailed = false;
          });
        }
      }
    }
    _wasVisible = visible;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final local = await LocalStateController.instance.load();
      final position =
          local.lastPosition ?? const AyahPosition(surah: 1, ayah: 1);
      final index = await MutashabihatIndex.loadInBackground();
      if (!mounted) return;
      setState(() {
        _position = position;
        _matches = index.similarTo(position.surah, position.ayah);
        _loading = false;
      });
    } catch (_) {
      // فشل تحميل المصحف/الفهرس لا يعلّق الزر على «جارٍ البحث»
      // للأبد؛ رسالة وزر إعادة محاولة.
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final s = context.strings;
    return SoftCard(
      palette: p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            s.progressMutashabihat,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: p.text,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _position == null
                ? s.progressMutashabihatHint
                : s.mutashabihatFor(_position!.surah, _position!.ayah),
            style: TextStyle(color: p.muted, height: 1.6),
          ),
          const SizedBox(height: DsSpacing.md),
          if (_matches == null) ...[
            if (_loadFailed) ...[
              LiveRegionText(
                s.mushafLoadError,
                style: TextStyle(color: p.muted, height: 1.6),
              ),
              const SizedBox(height: DsSpacing.sm),
            ],
            FilledButton(
              onPressed: _loading ? null : _load,
              child: Text(
                _loading
                    ? s.progressSearching
                    : _loadFailed
                    ? s.tasmeeTryAgain
                    : s.progressShowMutashabihat,
              ),
            ),
          ] else
            MutashabihatList(matches: _matches!),
        ],
      ),
    );
  }
}

/// درج «المجمع»: أقسام مجمّعة تحت أربعة عناوين واضحة في صفوف
/// مدمجة (~64dp) بدل بطاقات عملاقة، وبلا مداخل مكررة أو ميتة
/// (التجميع والحذف موثقان في i18n.dart عند drawerSectionsFor).
class AppDrawer extends StatefulWidget {
  const AppDrawer({
    super.key,
    required this.palette,
    this.mode,
    this.onThemeChanged,
  });

  final Palette palette;

  /// اختيار الثيم الحالي و callback تغييره، ليصل قسم الثيم في صفحة
  /// الإعدادات؛ غيابهما يخفي القسم هناك.
  final AppThemeMode? mode;
  final ValueChanged<AppThemeMode>? onThemeChanged;

  @override
  State<AppDrawer> createState() => _AppDrawerState();
}

class _AppDrawerState extends State<AppDrawer> {
  String _query = '';
  Set<String> _favorites = {};

  /// تحميل المفضلة المحفوظة؛ التبديل ينتظره حتى لا تكتب نجمة
  /// سريعة قبل وصول المحفوظ فوق مفضلة المستخدم فتفقدها.
  late final Future<void> _favoritesLoad;

  Palette get palette => widget.palette;
  AppThemeMode? get mode => widget.mode;
  ValueChanged<AppThemeMode>? get onThemeChanged => widget.onThemeChanged;

  @override
  void initState() {
    super.initState();
    _favoritesLoad = _loadFavorites();
  }

  Future<void> _loadFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      // قراءة متسامحة منقّاة: نوع تالف أو معرف قسم مزال لا
      // ينهار بالدرج ولا يُفقد بقية المفضلة (settings.dart).
      setState(
        () => _favorites = sanitizedDrawerFavorites(
          prefs.get(kDrawerFavoritesKey),
        ).toSet(),
      );
    } catch (_) {
      // تعذّر قراءة التفضيلات لا يمنع الدرج؛ المفضلة فارغة
      // لهذه الجلسة ولا يُكتب شيء فوق المحفوظ إلا بتبديل صريح.
    }
  }

  Future<void> _toggleFavorite(String id) async {
    if (!kDrawerFavoriteSectionIds.contains(id)) return;
    await _favoritesLoad;
    if (!mounted) return;
    setState(() {
      _favorites = {..._favorites};
      _favorites.contains(id) ? _favorites.remove(id) : _favorites.add(id);
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      kDrawerFavoritesKey,
      sanitizedDrawerFavorites(_favorites.toList()),
    );
  }

  Widget _pageFor(
    BuildContext context,
    String id,
    String title,
    String subtitle,
  ) {
    final p = palette;
    return switch (id) {
      'unifiedSearch' => const UnifiedSearchPage(),
      'volunteers' => const VolunteersPage(),
      // النسخة الاحتياطية داخل الإعدادات؛ عنوان المدخل يقول ذلك
      // صراحة («الإعدادات والنسخة الاحتياطية») فلا مدخلان لصفحة
      // واحدة.
      'settings' => SettingsPage(
        notificationPort: _sharedNotifPort,
        onNotificationSettingsChanged: (_) =>
            _rescheduleNotificationsFromPrefs(),
        // تغيير طريقة الحساب/المذهب أو الموقع من الإعدادات يعيد
        // جدولة الإشعارات فورًا بالحساب الجديد، لا عند فتح
        // العبادة فقط.
        onSettingsChanged: (_) => _rescheduleNotificationsFromPrefs(),
        onLocationChanged: (_) => _rescheduleNotificationsFromPrefs(),
        // الاستعادة تستبدل الإعدادات والخطط والسجلّ والموقع: بلا
        // إعادة جدولة تبقى إشعارات الحالة السابقة (منها ذكية
        // أطفأتها النسخة) مجدولة وتُطلق.
        onRestored: () => _rescheduleNotificationsFromPrefs(),
        themeModeName: mode?.name,
        onThemeModeNameChanged: onThemeChanged == null
            ? null
            : (name) => onThemeChanged!(AppThemeMode.values.byName(name)),
      ),
      'hadith' => const HadithPage(),
      'tajweed' => const TajweedPage(),
      'exams' => const QuizPage(),
      // التفسير من المجمع يفتح عند آخر موضع قراءة لا الفاتحة
      // دائمًا؛ بلا موضع محفوظ يبدأ من الفاتحة.
      'tafsir' => () {
        final controller = LocalStateController.instance;
        final position = controller.loaded
            ? controller.state.lastPosition
            : null;
        return TafsirPage(
          surah: position?.surah ?? 1,
          ayah: position?.ayah ?? 1,
          surahName: position == null || position.surah == 1
              ? context.language.surahName(1, 'الفاتحة', 'Al-Fatiha')
              : null,
        );
      }(),
      'family' => const family_ui.FamilyPage(),
      'localPlayer' => const LocalPlayerPage(),
      'kids' => KidsPage(
        palette: KidsPalette(
          background: p.background,
          surface: p.surface,
          primary: p.primary,
          accent: p.accent,
          text: p.text,
          muted: p.muted,
        ),
      ),
      'knowledge' => KnowledgePage(
        palette: KnowledgePalette(
          surface: p.surface,
          primary: p.primary,
          accent: p.accent,
          text: p.text,
          muted: p.muted,
        ),
      ),
      'hijri' => HijriPage(
        palette: HijriPalette(
          surface: p.surface,
          primary: p.primary,
          accent: p.accent,
          text: p.text,
          muted: p.muted,
        ),
      ),
      'zakat' => ZakatPage(
        palette: ZakatPalette(
          background: p.background,
          surface: p.surface,
          primary: p.primary,
          accent: p.accent,
          text: p.text,
          muted: p.muted,
        ),
      ),
      // Trial-server settings: debug or explicit trial builds only
      // (trial_gate.dart). The drawer omits the section otherwise;
      // this route gate is belt-and-braces so the screen is
      // unreachable (and tree-shaken) in ordinary release builds.
      'devSettings' when kDevTunnelEnabled => Scaffold(
        backgroundColor: p.background,
        appBar: AppBar(
          backgroundColor: p.background,
          foregroundColor: p.text,
          elevation: 0,
          title: Text(context.strings.drawerDevSettingsTitle),
        ),
        body: const SingleChildScrollView(
          padding: EdgeInsets.all(DsSpacing.lg),
          child: DevEndpointSettingsView(),
        ),
      ),
      'riwayat' => const RiwayatPage(),
      'translation' => TranslationPage(
        initialSurah: LocalStateController.instance.loaded
            ? (LocalStateController.instance.state.lastPosition?.surah ?? 1)
            : 1,
      ),
      'contentPacks' => const ContentPacksRoutePage(),
      'circles' => const CirclesPage(),
      'stats' => const StatsPage(),
      'about' => const AboutPage(),
      _ => SectionPage(
        palette: p,
        title: title,
        subtitle: subtitle,
        sectionId: id,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = palette;
    // Titles/subtitles/groups come from i18n; routing keys on the
    // stable section id, never on the translated title.
    final allSections = context.strings.drawerSections;
    final query = _query.trim().toLowerCase();
    final sections = query.isEmpty
        ? allSections
        : allSections
              .where(
                (s) =>
                    s.title.toLowerCase().contains(query) ||
                    s.subtitle.toLowerCase().contains(query) ||
                    s.group.toLowerCase().contains(query),
              )
              .toList();
    const icons = <String, IconData>{
      'unifiedSearch': Icons.search_outlined,
      'tafsir': Icons.subject_outlined,
      'translation': Icons.translate_outlined,
      'riwayat': Icons.menu_book_outlined,
      'tajweed': Icons.record_voice_over_outlined,
      'hadith': Icons.auto_stories_outlined,
      'knowledge': Icons.library_books_outlined,
      'exams': Icons.quiz_outlined,
      'localPlayer': Icons.library_music_outlined,
      'hijri': Icons.nightlight_round,
      'zakat': Icons.savings_outlined,
      'stats': Icons.insights_outlined,
      'kids': Icons.child_care_outlined,
      'family': Icons.family_restroom_outlined,
      'circles': Icons.groups_outlined,
      'volunteers': Icons.event_available_outlined,
      'contentPacks': Icons.inventory_2_outlined,
      'settings': Icons.tune_outlined,
      'devSettings': Icons.settings_outlined,
      'about': Icons.volunteer_activism_outlined,
    };
    // تُبنى القائمة أمريًا حتى يظهر عنوان كل مجموعة مرة واحدة
    // قبل أول قسم فيها.
    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: DsSpacing.xs),
        child: AccessibleHeading(
          context.strings.drawerTitle,
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w900,
            color: p.text,
          ),
        ),
      ),
      const SizedBox(height: DsSpacing.xs),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: DsSpacing.xs),
        child: Text(
          context.strings.drawerSubtitle,
          style: TextStyle(color: p.muted),
        ),
      ),
      const SizedBox(height: DsSpacing.sm),
      const LanguageSwitcherTile(),
      const SizedBox(height: DsSpacing.sm),
      TextField(
        key: const ValueKey('drawerSearch'),
        onChanged: (value) => setState(() => _query = value),
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search_outlined),
          hintText: 'بحث في أقسام المجمع'.tr(context.language),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(DsRadius.md),
          ),
          isDense: true,
        ),
      ),
      if (_favorites.isNotEmpty && query.isEmpty) ...[
        const SizedBox(height: DsSpacing.md),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            'المفضلة'.tr(context.language),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: p.muted,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: DsSpacing.sm,
          runSpacing: DsSpacing.sm,
          children: [
            for (final section in allSections.where(
              (s) => _favorites.contains(s.id),
            ))
              ActionChip(
                key: ValueKey('drawerQuick-${section.id}'),
                avatar: Icon(
                  icons[section.id] ?? Icons.circle_outlined,
                  size: 18,
                ),
                label: Text(section.title),
                onPressed: () {
                  Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _pageFor(
                        context,
                        section.id,
                        section.title,
                        section.subtitle,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ],
      if (sections.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text(
            'لا أقسام مطابقة لبحثك'.tr(context.language),
            style: TextStyle(color: p.muted),
          ),
        ),
    ];
    String? lastGroup;
    for (final section in sections) {
      if (section.group != lastGroup) {
        children.add(
          Padding(
            key: ValueKey('drawerGroup-${section.group}'),
            padding: EdgeInsets.fromLTRB(4, lastGroup == null ? 14 : 20, 4, 6),
            child: AccessibleHeading(
              section.group,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: p.muted,
              ),
            ),
          ),
        );
        lastGroup = section.group;
      }
      children.add(
        Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('drawerRow-${section.id}'),
            borderRadius: BorderRadius.circular(DsRadius.md),
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _pageFor(
                    context,
                    section.id,
                    section.title,
                    section.subtitle,
                  ),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.sm,
                vertical: 10,
              ),
              child: Row(
                children: [
                  Icon(
                    icons[section.id] ?? Icons.circle_outlined,
                    color: p.accent,
                    size: 24,
                  ),
                  const SizedBox(width: DsSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // بلا maxLines/ellipsis: عند خط 200% وعرض
                        // ضيق كان العنوان والوصف يُقصّان صامتًا
                        // فيفقد المستخدم اسم القسم؛ الصف ينمو
                        // عموديًا ويلفّ النص بدل قصّه.
                        Text(
                          section.title,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: p.text,
                          ),
                        ),
                        Text(
                          section.subtitle,
                          style: TextStyle(fontSize: 13, color: p.muted),
                        ),
                      ],
                    ),
                  ),
                  // قيمة واحدة للاتجاهين: الأيقونة تنقلب ذاتيًا في
                  // RTL (matchTextDirection) — اختيار chevron_left
                  // للعربية كان يقلبها مرتين (بقية إصلاح الأسهم في
                  // التقييم).
                  IconButton(
                    key: ValueKey('drawerFav-${section.id}'),
                    icon: Icon(
                      _favorites.contains(section.id)
                          ? Icons.star
                          : Icons.star_border,
                      color: _favorites.contains(section.id)
                          ? p.accent
                          : p.muted,
                      size: 22,
                    ),
                    tooltip: 'المفضلة'.tr(context.language),
                    onPressed: () => _toggleFavorite(section.id),
                  ),
                  Icon(forwardChevron(context), color: p.muted, size: 20),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Drawer(
      backgroundColor: p.background,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 18, 12, 24),
          children: children,
        ),
      ),
    );
  }
}

class SectionPage extends StatelessWidget {
  const SectionPage({
    super.key,
    required this.palette,
    required this.title,
    required this.subtitle,
    this.sectionId = '',
  });

  final Palette palette;
  final String title;
  final String subtitle;

  /// Stable drawer section id; behavior keys on this, never on the
  /// translated [title].
  final String sectionId;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        title: Text(title),
      ),
      body: PageShell(
        palette: p,
        title: title,
        subtitle: subtitle,
        children: [
          SoftCard(
            palette: p,
            child: Text(
              sectionId == 'fatwa'
                  ? 'قسم الفتاوى مؤجل حتى اكتمال بناء التطبيق، ثم بحث تكامل رسمي مع إسلام ويب وأخذ إذن قبل أي استخدام لمحتواهم. لا محتوى منسوخ هنا.'
                        .tr(context.language)
                  : 'هذا القسم ضمن خطة المجمع، وسيبنى بمحتوى مرخص ومراجع قبل الإطلاق.'
                        .tr(context.language),
              style: TextStyle(color: p.muted, height: 1.7),
            ),
          ),
        ],
      ),
    );
  }
}

class VolunteerHubPage extends StatelessWidget {
  const VolunteerHubPage({super.key, required this.palette});

  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final entries = <(String, String, IconData, Widget)>[
      (
        'جدولة وحجز جلسات محلية'.tr(context.language),
        'مواعيد وحجوزات وغرف انتظار على هذا الجهاز — لا بث بعد'.tr(
          context.language,
        ),
        Icons.event_available_outlined,
        const VolunteersPage(),
      ),
      (
        'غرفة البث (قيد البناء)'.tr(context.language),
        'قيد البناء: لا بث مباشر ولا شيخ متصل بعد'.tr(context.language),
        Icons.live_tv_outlined,
        LiveRoomPage(palette: p),
      ),
      (
        'دروس مسجلة'.tr(context.language),
        'قيد البناء: لا دروس منشورة بعد'.tr(context.language),
        Icons.play_lesson_outlined,
        RecordedLessonsPage(palette: p),
      ),
      (
        'تقديم متطوع'.tr(context.language),
        'خطة الاعتماد: هوية وإجازة واختبار حي — التقديم غير مفعّل بعد'.tr(
          context.language,
        ),
        Icons.verified_user_outlined,
        VolunteerApplyPage(palette: p),
      ),
      (
        'مراجعة الاعتماد'.tr(context.language),
        'مستويات الاعتماد المخططة وشروطها — لا اعتماد فعلي بعد'.tr(
          context.language,
        ),
        Icons.fact_check_outlined,
        VolunteerReviewPage(palette: p),
      ),
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        title: Text('المعلم والمتطوعون'.tr(context.language)),
      ),
      body: PageShell(
        palette: p,
        title: 'المعلم والمتطوعون'.tr(context.language),
        subtitle: 'لا لقب بلا إثبات، ولا جلسة بلا إشراف.'.tr(context.language),
        children: [
          for (final entry in entries) ...[
            SoftCard(
              palette: p,
              onTap: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => entry.$4)),
              child: Row(
                children: [
                  Icon(entry.$3, color: p.accent, size: 30),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.$1,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: p.text,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(entry.$2, style: TextStyle(color: p.muted)),
                      ],
                    ),
                  ),
                  Icon(context.language.forwardChevron, color: p.muted),
                ],
              ),
            ),
            const SizedBox(height: DsSpacing.md),
          ],
        ],
      ),
    );
  }
}

/// معاينة شكل غرفة التسميع فقط: لا مايك ولا كاميرا ولا رفع يد فعلي،
/// فالأزرار معطّلة صراحة بدل تبديل وهمي يدّعي أنها فُتحت.
class LiveRoomPage extends StatelessWidget {
  const LiveRoomPage({super.key, required this.palette});

  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        title: Text('غرفة البث (قيد البناء)'.tr(context.language)),
      ),
      body: PageShell(
        palette: p,
        title: 'غرفة تسميع (قيد البناء)'.tr(context.language),
        subtitle: 'غرفة تجريبية محلية: لا بث مباشر ولا شيخ متصل بعد؛ وعند التفعيل تكون المشاركة بإذن وإشراف.'
            .tr(context.language),
        children: [
          Container(
            // حد أدنى لا ارتفاع ثابت: عند 200% كان المحتوى يفيض عموديًا.
            constraints: const BoxConstraints(minHeight: 260),
            padding: const EdgeInsets.symmetric(
              vertical: 24,
              horizontal: DsSpacing.lg,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: LinearGradient(
                colors: [p.primary, p.primary.withValues(alpha: 0.88)],
                begin: AlignmentDirectional.topEnd,
                end: AlignmentDirectional.bottomStart,
              ),
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 42,
                    backgroundColor: onColorFor(p.primary)
                        .withValues(alpha: 0.16),
                    child: Icon(
                      Icons.person,
                      size: 46,
                      color: onColorFor(p.primary),
                    ),
                  ),
                  SizedBox(height: 14),
                  Text(
                    'مكان الشيخ (قيد البناء)'.tr(context.language),
                    style: TextStyle(
                      color: onColorFor(p.primary),
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: DsSpacing.xs),
                  Text(
                    'لا شيخ معتمد متصل بعد'.tr(context.language),
                    style: TextStyle(
                      color: onColorFor(p.primary).withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _LiveControl(
                  palette: p,
                  icon: Icons.mic_off_outlined,
                  label: 'المايك — غير مفعّل بعد'.tr(context.language),
                ),
              ),
              Expanded(
                child: _LiveControl(
                  palette: p,
                  icon: Icons.videocam_off_outlined,
                  label: 'الكاميرا — غير مفعّلة بعد'.tr(context.language),
                ),
              ),
              Expanded(
                child: _LiveControl(
                  palette: p,
                  icon: Icons.back_hand_outlined,
                  label: 'رفع اليد — غير مفعّل بعد'.tr(context.language),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SoftCard(
            palette: p,
            child: Text(
              'التسجيل لا يبدأ إلا بموافقة واضحة. للمشرف كتم أو إخراج أو حظر أي مسيء، والقاصرون بحضور ولي الأمر فقط.'
                  .tr(context.language),
              style: TextStyle(color: p.muted, height: 1.7),
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveControl extends StatelessWidget {
  const _LiveControl({
    required this.palette,
    required this.icon,
    required this.label,
  });

  final Palette palette;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    // زر واحد لقارئ الشاشة: التسمية وحالة التفعيل معًا، لا أيقونة
    // قابلة للضغط ونص منفصل أسفلها.
    return Semantics(
      container: true,
      button: true,
      enabled: false,
      label: label,
      child: ExcludeSemantics(
        child: Column(
          children: [
            Material(
              color: palette.surface,
              shape: const CircleBorder(),
              child: SizedBox(
                width: 72,
                height: 72,
                child: Icon(icon, size: 32, color: palette.muted),
              ),
            ),
            const SizedBox(height: DsSpacing.sm),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.muted, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

class RecordedLessonsPage extends StatelessWidget {
  const RecordedLessonsPage({super.key, required this.palette});

  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        title: Text('دروس مسجلة'.tr(context.language)),
      ),
      body: PageShell(
        palette: p,
        title: 'دروس مسجلة'.tr(context.language),
        subtitle: 'قيد البناء: لا دروس منشورة بعد؛ العناوين أدناه أمثلة مخططة، وأي درس مستقبلي يُراجع قبل النشر.'
            .tr(context.language),
        children: [
          for (final lesson in [
            (
              'مخارج الحروف من الأساس'.tr(context.language),
              'تجويد · مثال مخطط غير متاح بعد'.tr(context.language),
            ),
            (
              'أحكام النون الساكنة'.tr(context.language),
              'تجويد · مثال مخطط غير متاح بعد'.tr(context.language),
            ),
            (
              'كيف تثبت الحفظ'.tr(context.language),
              'حفظ ومراجعة · مثال مخطط غير متاح بعد'.tr(context.language),
            ),
          ]) ...[
            SoftCard(
              palette: p,
              child: Row(
                children: [
                  Icon(Icons.play_circle_fill, color: p.primary, size: 42),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          lesson.$1,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: p.text,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(lesson.$2, style: TextStyle(color: p.muted)),
                      ],
                    ),
                  ),
                  Icon(Icons.lock_outline, color: p.muted),
                ],
              ),
            ),
            const SizedBox(height: DsSpacing.md),
          ],
          FilledButton.icon(
            onPressed: null, // غير مفعّل بعد: لا فعل حقيقي خلف هذا الزر
            icon: const Icon(Icons.video_call_outlined),
            label: Text(
              'تسجيل الدروس للشيوخ المعتمدين — غير مفعّل بعد'.tr(
                context.language,
              ),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: p.primary,
              foregroundColor: onColorFor(p.primary),
              padding: const EdgeInsets.symmetric(vertical: DsSpacing.lg),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(DsRadius.pill),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class VolunteerApplyPage extends StatefulWidget {
  const VolunteerApplyPage({super.key, required this.palette});

  final Palette palette;

  @override
  State<VolunteerApplyPage> createState() => _VolunteerApplyPageState();
}

class _VolunteerApplyPageState extends State<VolunteerApplyPage> {
  final Set<int> _done = {};

  static const _steps = [
    ('الهوية الرسمية', 'تحقق هوية، خصوصًا لتعليم الأطفال والنساء'),
    ('الإجازة والسند', 'وثائق يتحقق منها مع جهة الإصدار أو المجيز'),
    ('تسجيل تلاوة', 'مقطع واضح بمستواك الحقيقي'),
    ('اختبار حي', 'تلاوة وتسميع وتصحيح أمام لجنة'),
    ('مراجع', 'جهات أو شيوخ معروفون يعرفونك'),
    ('فترة تجربة', 'جلسات محدودة مشرفة قبل الاعتماد الكامل'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        title: Text('تقديم متطوع'.tr(context.language)),
      ),
      body: PageShell(
        palette: p,
        title: 'تقديم متطوع'.tr(context.language),
        subtitle: 'قائمة تحضيرية محلية فقط: التعليم ذاتي ولا يُحفظ ولا يعني تحققًا، ولا يُرسل طلب ولا اعتماد فعلي بعد. لا لقب بلا إثبات.'
            .tr(context.language),
        children: [
          Semantics(
            container: true,
            label: 'تقديم متطوع'.tr(context.language),
            value: '${_done.length}/${_steps.length}',
            child: ExcludeSemantics(
              child: LinearProgressIndicator(
                value: _done.length / _steps.length,
                minHeight: 10,
                borderRadius: BorderRadius.circular(DsRadius.pill),
                color: ensureContrast(p.accent, p.surface),
                backgroundColor: p.accent.withValues(alpha: 0.16),
              ),
            ),
          ),
          const SizedBox(height: 18),
          for (var i = 0; i < _steps.length; i++) ...[
            SoftCard(
              palette: p,
              onTap: () => setState(
                () => _done.contains(i) ? _done.remove(i) : _done.add(i),
              ),
              child: Row(
                children: [
                  Icon(
                    _done.contains(i)
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: _done.contains(i) ? p.primary : p.muted,
                    size: 30,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _steps[i].$1.tr(context.language),
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: p.text,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _steps[i].$2.tr(context.language),
                          style: TextStyle(color: p.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: DsSpacing.sm),
          FilledButton(
            onPressed: null, // غير مفعّل بعد: القائمة محلية ولا يُرسل طلب
            style: FilledButton.styleFrom(
              backgroundColor: p.primary,
              foregroundColor: onColorFor(p.primary),
              padding: const EdgeInsets.symmetric(vertical: DsSpacing.lg),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(DsRadius.pill),
              ),
            ),
            child: Text('إرسال الطلب غير مفعّل بعد'.tr(context.language)),
          ),
        ],
      ),
    );
  }
}

class VolunteerReviewPage extends StatelessWidget {
  const VolunteerReviewPage({super.key, required this.palette});

  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        title: Text('مراجعة الاعتماد'.tr(context.language)),
      ),
      body: PageShell(
        palette: p,
        title: 'مراجعة الاعتماد'.tr(context.language),
        subtitle: 'مستويات مخططة وشروطها: لا اعتماد فعلي ولا شارات ممنوحة بعد.'
            .tr(context.language),
        children: [
          for (final level in [
            (
              'معلم مساعد'.tr(context.language),
              'مخطط أن يساعد في المراجعة تحت إشراف'.tr(context.language),
            ),
            (
              'معلم مجاز'.tr(context.language),
              'يشترط إجازة موثقة واختبارًا حيًا ناجحًا'.tr(context.language),
            ),
            (
              'شيخ مقرئ'.tr(context.language),
              'يشترط سندًا موثقًا وخبرة إقراء مثبتة'.tr(context.language),
            ),
          ]) ...[
            SoftCard(
              palette: p,
              child: Row(
                children: [
                  Icon(Icons.fact_check_outlined, color: p.accent, size: 32),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          level.$1,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: p.text,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(level.$2, style: TextStyle(color: p.muted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: DsSpacing.md),
          ],
          SoftCard(
            palette: p,
            child: Text(
              'عند التفعيل: الأطفال والنساء للموثقين كاملًا فقط، وأي تزوير أو مخالفة يعني سحب الاعتماد والتحقيق.'
                  .tr(context.language),
              style: TextStyle(color: p.muted, height: 1.7),
            ),
          ),
        ],
      ),
    );
  }
}

class FamilyPage extends StatelessWidget {
  const FamilyPage({super.key, required this.palette});

  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        title: Text('الحساب والعائلة'.tr(context.language)),
      ),
      body: PageShell(
        palette: p,
        title: 'الحساب والعائلة'.tr(context.language),
        subtitle: 'الحساب اختياري للمزامنة، والتطبيق كامل من غيره.'.tr(
          context.language,
        ),
        children: [
          SoftCard(
            palette: p,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'وضع الضيف يعمل الآن'.tr(context.language),
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: DsSpacing.sm),
                Text(
                  'تقدمك محفوظ على جهازك. أنشئ حسابًا فقط إن أردت مزامنة بين أجهزتك ومتابعة عائلتك.'
                      .tr(context.language),
                  style: TextStyle(color: p.muted, height: 1.7),
                ),
                const SizedBox(height: DsSpacing.lg),
                FilledButton(
                  onPressed: null, // غير مفعّل بعد: لا فعل حقيقي خلف هذا الزر
                  style: FilledButton.styleFrom(
                    backgroundColor: p.primary,
                    foregroundColor: onColorFor(p.primary),
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(DsRadius.pill),
                    ),
                  ),
                  child: Text(
                    'إنشاء الحساب غير مفعّل في هذه الشاشة التجريبية بعد'.tr(
                      context.language,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'أفراد العائلة'.tr(context.language),
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: p.text,
            ),
          ),
          const SizedBox(height: 10),
          for (final member in [
            (
              'ولي الأمر'.tr(context.language),
              'متابعة وإشراف'.tr(context.language),
              Icons.shield_outlined,
            ),
            (
              'ابن ١'.tr(context.language),
              'مثال مخطط — لا بيانات حقيقية بعد'.tr(context.language),
              Icons.child_care_outlined,
            ),
            (
              'ابنة ١'.tr(context.language),
              'مثال مخطط — لا بيانات حقيقية بعد'.tr(context.language),
              Icons.child_care_outlined,
            ),
          ]) ...[
            SoftCard(
              palette: p,
              child: Row(
                children: [
                  Icon(member.$3, color: p.accent, size: 30),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          member.$1,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: p.text,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(member.$2, style: TextStyle(color: p.muted)),
                      ],
                    ),
                  ),
                  Icon(context.language.forwardChevron, color: p.muted),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          SoftCard(
            palette: p,
            child: Text(
              'حسابات الأطفال يديرها ولي الأمر، بلا محادثات مفتوحة وبلا إعلانات، ومع حذف كامل للبيانات بطلب ولي الأمر.'
                  .tr(context.language),
              style: TextStyle(color: p.muted, height: 1.7),
            ),
          ),
        ],
      ),
    );
  }
}
