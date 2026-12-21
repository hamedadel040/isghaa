/// ترحيب أول فتح + إعداد اختياري موسّع: بطاقة قصيرة في أعلى
/// الرئيسية تظهر مرة واحدة فقط، قابلة للتخطي في أي خطوة، ولا
/// تحجب التطبيق أبدًا (لا حوار ولا بوابة) — الضيف يصل للتسميع
/// مباشرة إن أراد. بلا جدار نص: سطر واحد (مجاني بلا حساب ولا
/// إعلانات، والتقدم محلي) وزر تسميع أساسي؛ شرح حفص فقط ومصير
/// التسجيل في مواضعه (خطوة الرواية، شاشة التسميع، legal.dart).
///
/// الإعداد الاختياري (هدف حفظ + مستوى + رواية + ورد) ليس زينة:
/// - الهدف/المستوى ينشئان خطة حفظ حقيقية (hifz_plan.dart) بنقطة
///   بداية واتجاه ومقدار يومي من الاختيار، مبذورة بالمحفوظ المحلي.
/// - الرواية تضبط الافتراضي في التسميع والقراءة اليدوية، ويبقى
///   التصحيح الذكي لحفص فقط (غيره تسميع يدوي).
/// - الورد ينشئ خطة ورد حقيقية (wird.dart) بصفحات يومية مختارة.
/// لا تُستبدل خطة موجودة أبدًا: إن وُجدت خطة حفظ/ورد بقيت كما
/// هي، وتبقى الاختيارات محفوظة لتُستخدم عند إنشاء خطة جديدة
/// (مثلًا بعد استعادة نسخة فيها الاختيارات بلا خطط، تُنشأ الخطط
/// عند أول فتح لقسميها في main.dart).
///
/// الحفظ محلي فقط بمفاتيح مسجّلة في سجلّ البيانات المحلية
/// (settings.dart) فتدخل النسخة الاحتياطية والحذف الشامل.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'accessibility.dart';
import 'hifz_plan.dart';
import 'i18n.dart';
import 'local_store.dart';
import 'quran_data.dart';
import 'riwayat.dart';
import 'wird.dart';
import 'design_system.dart';

/// مفتاح «رأى الترحيب» المحلي.
const String kOnboardingSeenKey = 'isghaa.onboarding.v1';

/// مفتاح اختيارات الإعداد الاختياري (JSON محلي).
const String kOnboardingProfileKey = 'isghaa.onboarding_profile.v1';

/// مفتاحا خطتي الحفظ والورد المحليتين (يستخدمهما main.dart أيضًا،
/// ومسجّلان في سجلّ البيانات في settings.dart).
const String kHifzPlanKey = 'isghaa_hifz_plan';
const String kWirdPlanKey = 'isghaa_wird_plan';

/// هدف الحفظ: يضبط نقطة بداية خطة الحفظ واتجاهها، أو لا خطة الآن.
enum OnboardingGoal {
  juzAmma,
  fullFromFatiha,
  fullFromNas,
  none;

  /// نقطة بداية السبق؛ null عند [none] (لا خطة).
  AyahPosition? get start => switch (this) {
    OnboardingGoal.juzAmma => const AyahPosition(surah: 78, ayah: 1),
    OnboardingGoal.fullFromFatiha => const AyahPosition(surah: 1, ayah: 1),
    OnboardingGoal.fullFromNas => const AyahPosition(surah: 114, ayah: 6),
    OnboardingGoal.none => null,
  };

  HifzDirection get direction => this == OnboardingGoal.fullFromNas
      ? HifzDirection.backward
      : HifzDirection.forward;
}

/// المستوى: يضبط مقدار السبق اليومي بالآيات.
enum OnboardingLevel {
  beginner(5),
  intermediate(10),
  advanced(20);

  const OnboardingLevel(this.ayahsPerDay);

  final int ayahsPerDay;
}

/// الرواية الافتراضية. التصحيح الذكي لحفص فقط؛ الباقي قراءة
/// وتسميع يدوي حتى لا يُحسب اختلاف الرواية الصحيح خطأً.
enum OnboardingRiwaya {
  hafs('حفص', 'Hafs', 'Hafs'),
  warsh('ورش', 'Warsh', 'Warsy'),
  qaloon('قالون', 'Qalun', 'Qalun'),
  doori('الدوري', 'Al-Duri', 'ad-Duri');

  const OnboardingRiwaya(this.label, this.englishLabel, this.indonesianLabel);

  final String label;
  final String englishLabel;
  final String indonesianLabel;

  String labelFor({required bool english}) => english ? englishLabel : label;

  String labelForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => label,
    AppLanguage.en => englishLabel,
    AppLanguage.id => indonesianLabel,
  };

  bool get aiCorrectionAvailable => this == OnboardingRiwaya.hafs;

  /// مقابلها في صفحة القراءة اليدوية؛ null لحفص (لا صفحة يدوية
  /// له، فتبقى الصفحة على افتراضيها). مقابلها في التسميع
  /// extension في tasmee_session.dart حتى لا يقترن هذا الملف به.
  Riwaya? get manualRiwaya => switch (this) {
    OnboardingRiwaya.hafs => null,
    OnboardingRiwaya.warsh => Riwaya.warsh,
    OnboardingRiwaya.qaloon => Riwaya.qaloon,
    OnboardingRiwaya.doori => Riwaya.doori,
  };
}

/// الورد اليومي بالصفحات، أو لا ورد الآن.
enum OnboardingWird {
  none(0),
  onePage(1),
  twoPages(2),
  fivePages(5);

  const OnboardingWird(this.pagesPerDay);

  final int pagesPerDay;
}

/// اختيارات الإعداد الاختياري كما حفظها المستخدم محليًا.
class OnboardingProfile {
  const OnboardingProfile({
    required this.goal,
    required this.level,
    required this.riwaya,
    required this.wird,
  });

  final OnboardingGoal goal;
  final OnboardingLevel level;
  final OnboardingRiwaya riwaya;
  final OnboardingWird wird;

  /// إعدادات خطة الحفظ المشتقة من الهدف والمستوى؛ null إن اختار
  /// المستخدم «بلا خطة حفظ الآن».
  HifzSettings? get hifzSettings {
    final start = goal.start;
    if (start == null) return null;
    return HifzSettings(
      mode: HifzAmountMode.ayahs,
      amountPerDay: level.ayahsPerDay,
      sabqiDays: 7,
      manzilCycleDays: 7,
      start: start,
      direction: goal.direction,
    );
  }

  Map<String, dynamic> toJson() => {
    'v': 1,
    'goal': goal.name,
    'level': level.name,
    'riwaya': riwaya.name,
    'wird': wird.name,
  };

  String encode() => jsonEncode(toJson());

  /// يرجع null عند أي بيانات تالفة/مجهولة، فلا تعيق فتح التطبيق.
  static OnboardingProfile? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final goal = OnboardingGoal.values.asNameMap()[json['goal']];
    final level = OnboardingLevel.values.asNameMap()[json['level']];
    final riwaya = OnboardingRiwaya.values.asNameMap()[json['riwaya']];
    final wird = OnboardingWird.values.asNameMap()[json['wird']];
    if (goal == null || level == null || riwaya == null || wird == null) {
      return null;
    }
    return OnboardingProfile(
      goal: goal,
      level: level,
      riwaya: riwaya,
      wird: wird,
    );
  }

  static OnboardingProfile? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is OnboardingProfile &&
      other.goal == goal &&
      other.level == level &&
      other.riwaya == riwaya &&
      other.wird == wird;

  @override
  int get hashCode => Object.hash(goal, level, riwaya, wird);
}

/// خطة الحفظ الناتجة عن الاختيارات: الموجودة كما هي إن وُجدت
/// (لا استبدال أبدًا)، وإلا خطة جديدة من الهدف/المستوى مبذورة
/// بالمحفوظ المحلي، أو null إن اختار «بلا خطة الآن».
HifzPlan? onboardingHifzPlan({
  required OnboardingProfile profile,
  required WirdMushafIndex index,
  HifzPlan? existing,
  Set<AyahPosition> memorized = const {},
  DateTime? today,
}) {
  if (existing != null) return existing;
  final settings = profile.hifzSettings;
  if (settings == null) return null;
  return HifzPlan.create(
    index: index,
    settings: settings,
    startDate: today ?? DateTime.now(),
    memorized: memorized,
  );
}

/// خطة الورد الناتجة عن الاختيارات: الموجودة كما هي إن وُجدت،
/// وإلا خطة صفحات يومية جديدة، أو null إن اختار «بلا ورد الآن».
WirdPlan? onboardingWirdPlan({
  required OnboardingProfile profile,
  required WirdMushafIndex index,
  WirdPlan? existing,
  DateTime? today,
}) {
  if (existing != null) return existing;
  if (profile.wird.pagesPerDay < 1) return null;
  return WirdPlan.byPagesPerDay(
    index: index,
    pagesPerDay: profile.wird.pagesPerDay,
    startDate: today,
  );
}

/// نتيجة تطبيق الاختيارات على الخطط المحلية.
class OnboardingApplyResult {
  const OnboardingApplyResult({
    required this.hifzCreated,
    required this.hifzKeptExisting,
    required this.wirdCreated,
    required this.wirdKeptExisting,
  });

  final bool hifzCreated;

  /// وُجدت خطة حفظ سابقة فبقيت كما هي دون استبدال.
  final bool hifzKeptExisting;
  final bool wirdCreated;
  final bool wirdKeptExisting;

  bool get keptAnyExisting => hifzKeptExisting || wirdKeptExisting;
}

/// يطبّق الاختيارات فعليًا: ينشئ ويحفظ محليًا خطة الحفظ و/أو
/// خطة الورد إن لم توجدا، ولا يمسّ خطة موجودة. يُستدعى عند
/// إنهاء الإعداد؛ وإن فشل (مثلًا تعذّر تحميل بيانات المصحف)
/// تبقى الاختيارات محفوظة وتُنشأ الخطط عند فتح قسميها.
Future<OnboardingApplyResult> applyOnboardingProfile(
  OnboardingProfile profile, {
  DateTime? today,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final data = await QuranData.load();
  final index = WirdMushafIndex.fromData(data);
  final existingHifz = HifzPlan.decode(
    index,
    safePrefsString(prefs, kHifzPlanKey),
  );
  final existingWird = WirdPlan.decode(
    safePrefsString(prefs, kWirdPlanKey),
    index: index,
  );
  final memorized = (await LocalStateController.instance.load()).memorized;

  final hifz = onboardingHifzPlan(
    profile: profile,
    index: index,
    existing: existingHifz,
    memorized: memorized,
    today: today,
  );
  final wird = onboardingWirdPlan(
    profile: profile,
    index: index,
    existing: existingWird,
    today: today,
  );
  var hifzCreated = false;
  var wirdCreated = false;
  if (hifz != null && existingHifz == null) {
    // نتيجة false = لم تُحفظ: تُرمى فيعلن ملخص الإنهاء فشل
    // الإنشاء بدل «خطتك جاهزة» لخطة ليست على القرص.
    if (!await prefs.setString(kHifzPlanKey, hifz.encode())) {
      throw StateError('hifz plan save failed');
    }
    hifzCreated = true;
  }
  if (wird != null && existingWird == null) {
    if (!await prefs.setString(kWirdPlanKey, wird.encode())) {
      throw StateError('wird plan save failed');
    }
    wirdCreated = true;
  }
  return OnboardingApplyResult(
    hifzCreated: hifzCreated,
    hifzKeptExisting: existingHifz != null && profile.goal.start != null,
    wirdCreated: wirdCreated,
    wirdKeptExisting: existingWird != null && profile.wird.pagesPerDay > 0,
  );
}

/// تخزين حالة الترحيب والاختيارات خلف واجهة، كنمط LanguageStore،
/// حتى تُختبر الرحلة (أول مرة/مرة لاحقة/حفظ الاختيارات) بلا منصة.
abstract interface class OnboardingStore {
  Future<bool> hasSeen();
  Future<void> markSeen();
  Future<OnboardingProfile?> loadProfile();
  Future<void> saveProfile(OnboardingProfile profile);
}

class SharedPrefsOnboardingStore implements OnboardingStore {
  const SharedPrefsOnboardingStore();

  @override
  Future<bool> hasSeen() async {
    final prefs = await SharedPreferences.getInstance();
    return safePrefsString(prefs, kOnboardingSeenKey) == 'seen';
  }

  @override
  Future<void> markSeen() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(kOnboardingSeenKey, 'seen')) {
      throw StateError('onboarding seen save failed');
    }
  }

  @override
  Future<OnboardingProfile?> loadProfile() async {
    final prefs = await SharedPreferences.getInstance();
    return OnboardingProfile.decode(
      safePrefsString(prefs, kOnboardingProfileKey),
    );
  }

  @override
  Future<void> saveProfile(OnboardingProfile profile) async {
    final prefs = await SharedPreferences.getInstance();
    // فشل الحفظ يُرمى فيعلنه ملخص الإنهاء صراحة (مسار
    // _saveFailed القائم) بدل ادعاء اختيارات محفوظة.
    if (!await prefs.setString(kOnboardingProfileKey, profile.encode())) {
      throw StateError('onboarding profile save failed');
    }
  }
}

class MemoryOnboardingStore implements OnboardingStore {
  MemoryOnboardingStore({this.seen = false, this.profile});

  bool seen;
  OnboardingProfile? profile;

  @override
  Future<bool> hasSeen() async => seen;

  @override
  Future<void> markSeen() async => seen = true;

  @override
  Future<OnboardingProfile?> loadProfile() async => profile;

  @override
  Future<void> saveProfile(OnboardingProfile profile) async =>
      this.profile = profile;
}

/// بطاقة الترحيب والإعداد الاختياري؛ تختفي نهائيًا بعد التخطي أو
/// إنهاء الإعداد وإغلاق ملخصه. أثناء قراءة الحالة المحفوظة لا
/// تعرض شيئًا حتى لا تومض للمستخدم العائد، وفشل القراءة يعامل
/// كـ«رآها» حتى لا تعلق في وجه أحد. كل خطوة قابلة للتخطي،
/// وبقية التطبيق حاضرة وقابلة للاستخدام أثناء عرضها.
class OnboardingCard extends StatefulWidget {
  const OnboardingCard({
    super.key,
    required this.onStartTasmee,
    this.store = const SharedPrefsOnboardingStore(),
    this.applyProfile = applyOnboardingProfile,
    this.onVisibilityChanged,
  });

  /// ينقل المستخدم لقسم التسميع (يُستدعى بعد حفظ «رآها»).
  final VoidCallback onStartTasmee;
  final OnboardingStore store;

  /// يُبلَّغ عند ظهور البطاقة واختفائها حتى تخفي الرئيسية
  /// ترحيبها وزر تسميعها المكررين أثناء أول فتح (فعل رئيسي
  /// واحد)، ويعودا بعد التخطي/البدء/إنهاء الإعداد.
  final ValueChanged<bool>? onVisibilityChanged;

  /// تطبيق الاختيارات على الخطط؛ قابل للاستبدال في الاختبارات.
  final Future<OnboardingApplyResult> Function(OnboardingProfile profile)
  applyProfile;

  @override
  State<OnboardingCard> createState() => _OnboardingCardState();
}

class _OnboardingCardState extends State<OnboardingCard> {
  bool _visible = false;

  /// 0 ترحيب، 1 هدف، 2 مستوى، 3 رواية، 4 ورد، 5 ملخص الإنهاء.
  /// سؤال واحد في كل خطوة (مرجع Duolingo) بلا ضغط: التخطي
  /// ظاهر دائمًا، و«بلا خطة حفظ» يتجاوز سؤال المستوى.
  int _step = 0;
  bool _busy = false;
  OnboardingApplyResult? _result;

  /// فشل حفظ الاختيارات/إنشاء الخطط عند الإنهاء: ملخص الإنهاء
  /// يقوله صراحة بدل ادعاء «خطتك جاهزة» وحفظ لم يحدث.
  bool _saveFailed = false;
  bool _applyFailed = false;

  OnboardingGoal _goal = OnboardingGoal.juzAmma;
  OnboardingLevel _level = OnboardingLevel.beginner;
  OnboardingRiwaya _riwaya = OnboardingRiwaya.hafs;
  OnboardingWird _wird = OnboardingWird.onePage;

  @override
  void initState() {
    super.initState();
    widget.store
        .hasSeen()
        .then((seen) {
          if (mounted && !seen) {
            setState(() => _visible = true);
            widget.onVisibilityChanged?.call(true);
          }
        })
        .catchError((Object _) {
          // فشل القراءة: لا بطاقة، حتى لا تعلق في وجه أحد.
        });
  }

  void _dismiss() {
    final wasVisible = _visible;
    setState(() => _visible = false);
    if (wasVisible) widget.onVisibilityChanged?.call(false);
    // الحفظ أفضل-جهد: فشله لا يعيد البطاقة في هذه الجلسة.
    widget.store.markSeen().catchError((Object _) {});
  }

  Future<void> _finish() async {
    if (_busy) return;
    setState(() => _busy = true);
    final profile = OnboardingProfile(
      goal: _goal,
      level: _level,
      riwaya: _riwaya,
      wird: _wird,
    );
    OnboardingApplyResult? result;
    // كل خطوة مستقلة: فشل حفظ الاختيارات لا يمنع إنشاء الخطط،
    // وفشل إنشاء الخطط لا يمنع حفظ الاختيارات (تُنشأ عند فتح
    // قسميها)، ولا نعلق المستخدم في البطاقة بسبب خطأ محلي.
    var saveFailed = false;
    try {
      await widget.store.saveProfile(profile);
    } catch (_) {
      saveFailed = true;
    }
    try {
      await widget.store.markSeen();
    } catch (_) {}
    var applyFailed = false;
    try {
      result = await widget.applyProfile(profile);
    } catch (_) {
      result = null;
      applyFailed = true;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
      _saveFailed = saveFailed;
      _applyFailed = applyFailed;
      _step = 5;
    });
  }

  String _goalLabel(AppStrings s, OnboardingGoal goal) => switch (goal) {
    OnboardingGoal.juzAmma => s.hifzPresetJuzAmma,
    OnboardingGoal.fullFromFatiha => s.hifzPresetFatiha,
    OnboardingGoal.fullFromNas => s.hifzPresetNasBackward,
    OnboardingGoal.none => s.onboardingGoalNone,
  };

  String _levelLabel(AppStrings s, OnboardingLevel level) => switch (level) {
    OnboardingLevel.beginner => s.onboardingLevelBeginner,
    OnboardingLevel.intermediate => s.onboardingLevelIntermediate,
    OnboardingLevel.advanced => s.onboardingLevelAdvanced,
  };

  String _wirdLabel(BuildContext context, OnboardingWird wird) {
    final s = context.strings;
    if (wird == OnboardingWird.none) return s.onboardingWirdNone;
    return s.fmt(s.onboardingWirdPagesTemplate, {
      'count': context.digits(wird.pagesPerDay),
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final s = context.strings;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        key: const ValueKey('onboardingCard'),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: switch (_step) {
            0 => _buildWelcome(context, s, scheme),
            5 => _buildDone(context, s, scheme),
            _ => _buildStep(context, s, scheme),
          },
        ),
      ),
    );
  }

  /// أول شاشة بلا جدار نص (تقييم 2026-12-21): عنوان + سطر واحد
  /// (مجاني/بلا حساب/بلا إعلانات) + فعل أساسي واحد مملوء هو
  /// التسميع، والإعداد الاختياري والتخطي ثانويان. شرح حفص فقط
  /// ومصير التسجيل مكانه حيث يلزم: خطوة الرواية هنا، وشاشة
  /// التسميع، و«عن المشروع»/الخصوصية — لا بوابة الدخول.
  Widget _buildWelcome(BuildContext context, AppStrings s, ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AccessibleHeading(
          s.onboardingTitle,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: scheme.onSurface,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          s.onboardingFreeGuest,
          style: TextStyle(color: scheme.onSurfaceVariant, height: 1.5),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const ValueKey('onboardingStart'),
            onPressed: () {
              _dismiss();
              widget.onStartTasmee();
            },
            icon: const Icon(Icons.mic),
            label: Text(s.onboardingStart),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: DsSpacing.sm,
          children: [
            TextButton.icon(
              key: const ValueKey('onboardingSetup'),
              onPressed: () => setState(() => _step = 1),
              icon: const Icon(Icons.tune_outlined, size: 18),
              label: Text(s.onboardingSetup),
            ),
            TextButton(
              key: const ValueKey('onboardingSkip'),
              onPressed: _dismiss,
              child: Text(s.onboardingSkip),
            ),
          ],
        ),
      ],
    );
  }

  /// عدد الأسئلة المعروضة فعلًا: «بلا خطة حفظ» يلغي سؤال
  /// المستوى فلا يظهر في العدّاد ولا في شريط التقدم.
  int get _totalSteps => _goal == OnboardingGoal.none ? 3 : 4;

  int get _displayStep =>
      _goal == OnboardingGoal.none && _step > 2 ? _step - 1 : _step;

  void _nextStep() {
    if (_step == 1 && _goal == OnboardingGoal.none) {
      setState(() => _step = 3);
    } else if (_step < 4) {
      setState(() => _step++);
    } else {
      _finish();
    }
  }

  void _backStep() {
    setState(() {
      if (_step == 3 && _goal == OnboardingGoal.none) {
        _step = 1;
      } else if (_step > 1) {
        _step--;
      } else {
        _step = 0;
      }
    });
  }

  /// خيار واحد كبير بعرض البطاقة: هدف لمس واسع وحالة اختيار
  /// واضحة بحدّ ولون وعلامة، لا رقائق صغيرة مزدحمة.
  Widget _option({
    required String keyName,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required ColorScheme scheme,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.sm),
      child: Material(
        color: selected ? scheme.primaryContainer : scheme.surface,
        borderRadius: DsRadius.card,
        child: InkWell(
          key: ValueKey(keyName),
          onTap: _busy ? null : onTap,
          borderRadius: DsRadius.card,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.lg,
              vertical: DsSpacing.md,
            ),
            decoration: BoxDecoration(
              borderRadius: DsRadius.card,
              border: Border.all(
                color: selected ? scheme.primary : scheme.outline,
                width: selected ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: DsSpacing.md),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: scheme.onSurface,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStep(BuildContext context, AppStrings s, ColorScheme scheme) {
    final question = switch (_step) {
      1 => s.onboardingGoalTitle,
      2 => s.onboardingLevelTitle,
      3 => s.tasmeeRiwaya,
      _ => s.onboardingWirdTitle,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: LiveRegionText(
                s.fmt(s.onboardingStepTemplate, {
                  'step': context.digits(_displayStep),
                  'total': context.digits(_totalSteps),
                }),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
            Flexible(
              child: TextButton(
                key: const ValueKey('onboardingSkipSetup'),
                onPressed: _busy ? null : _dismiss,
                child: Text(
                  s.onboardingSkipSetup,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpacing.sm),
        ClipRRect(
          borderRadius: DsRadius.button,
          child: LinearProgressIndicator(
            key: const ValueKey('onboardingProgress'),
            value: _displayStep / _totalSteps,
            minHeight: 8,
            backgroundColor: scheme.surfaceContainerHighest,
          ),
        ),
        const SizedBox(height: DsSpacing.xl),
        AccessibleHeading(
          question,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: scheme.onSurface,
            height: 1.45,
          ),
        ),
        if (_step == 1) ...[
          const SizedBox(height: DsSpacing.sm),
          Text(
            s.onboardingSetupIntro,
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.55),
          ),
        ],
        const SizedBox(height: DsSpacing.lg),
        if (_step == 1)
          for (final goal in OnboardingGoal.values)
            _option(
              keyName: 'onboardingGoal-${goal.name}',
              label: _goalLabel(s, goal),
              selected: _goal == goal,
              onTap: () => setState(() => _goal = goal),
              scheme: scheme,
            ),
        if (_step == 2)
          for (final level in OnboardingLevel.values)
            _option(
              keyName: 'onboardingLevel-${level.name}',
              label:
                  '${_levelLabel(s, level)} · '
                  '${s.fmt(s.onboardingLevelAmountTemplate, {'count': context.digits(level.ayahsPerDay)})}',
              selected: _level == level,
              onTap: () => setState(() => _level = level),
              scheme: scheme,
            ),
        if (_step == 3) ...[
          for (final riwaya in OnboardingRiwaya.values)
            _option(
              keyName: 'onboardingRiwaya-${riwaya.name}',
              label: riwaya.labelForLanguage(context.language),
              selected: _riwaya == riwaya,
              onTap: () => setState(() => _riwaya = riwaya),
              scheme: scheme,
            ),
          const SizedBox(height: DsSpacing.sm),
          Text(
            s.onboardingRiwayaNote,
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.55),
          ),
        ],
        if (_step == 4)
          for (final wird in OnboardingWird.values)
            _option(
              keyName: 'onboardingWird-${wird.name}',
              label: _wirdLabel(context, wird),
              selected: _wird == wird,
              onTap: () => setState(() => _wird = wird),
              scheme: scheme,
            ),
        const SizedBox(height: DsSpacing.md),
        DsPrimaryButton(
          key: const ValueKey('onboardingNext'),
          label: _step < 4 ? s.commonNext : s.onboardingFinish,
          onPressed: _busy ? null : _nextStep,
        ),
        const SizedBox(height: DsSpacing.sm),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('onboardingBack'),
            onPressed: _busy ? null : _backStep,
            icon: Icon(context.language.backArrow, size: 18),
            label: Text(s.commonBack),
          ),
        ),
      ],
    );
  }

  Widget _buildDone(BuildContext context, AppStrings s, ColorScheme scheme) {
    final summary = <String>[
      _goalLabel(s, _goal),
      if (_goal != OnboardingGoal.none)
        '${_levelLabel(s, _level)} · '
            '${s.fmt(s.onboardingLevelAmountTemplate, {'count': context.digits(_level.ayahsPerDay)})}',
      '${s.tasmeeRiwaya}: ${_riwaya.labelForLanguage(context.language)}',
      '${s.onboardingWirdTitle}: ${_wirdLabel(context, _wird)}',
    ];
    // «خطتك جاهزة» فقط إن طُلبت خطة فعلًا ونجح الحفظ والإنشاء؛
    // بلا خطط أو عند فشل أيٍّ منهما العنوان والنص يقولان ما حدث.
    final planRequested =
        _goal != OnboardingGoal.none || _wird != OnboardingWird.none;
    final allApplied = !_saveFailed && !_applyFailed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AccessibleHeading(
          _saveFailed
              ? s.commonError
              : planRequested && allApplied
              ? s.onboardingDoneTitle
              : s.onboardingDoneSavedTitle,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: scheme.onSurface,
          ),
        ),
        const SizedBox(height: DsSpacing.sm),
        if (allApplied)
          Text(
            s.onboardingDoneBody,
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.55),
          )
        else
          Text(
            _saveFailed
                ? s.onboardingSaveFailedNote
                : s.onboardingApplyFailedNote,
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.55),
          ),
        const SizedBox(height: DsSpacing.md),
        for (final line in summary)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 20,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(line)),
              ],
            ),
          ),
        if (_result?.keptAnyExisting ?? false) ...[
          const SizedBox(height: 6),
          Text(
            s.onboardingExistingPlanNote,
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.55),
          ),
        ],
        const SizedBox(height: DsSpacing.md),
        Wrap(
          spacing: DsSpacing.sm,
          runSpacing: DsSpacing.sm,
          children: [
            FilledButton.icon(
              key: const ValueKey('onboardingDoneStart'),
              onPressed: () {
                _dismiss();
                widget.onStartTasmee();
              },
              icon: const Icon(Icons.mic),
              label: Text(s.onboardingStart),
            ),
            TextButton(
              key: const ValueKey('onboardingDoneClose'),
              onPressed: _dismiss,
              child: Text(s.commonDone),
            ),
          ],
        ),
      ],
    );
  }
}
