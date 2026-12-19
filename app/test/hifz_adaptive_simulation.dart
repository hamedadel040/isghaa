// SPDX-License-Identifier: AGPL-3.0-or-later
// حزمة تقييم اصطناعية لمعايرة عتبات خطة الحفظ المتكيفة.
//
// ⚠️ بيانات مولّدة بالكامل: متعلمون افتراضيون باحتمالات مخترعة
// وبذور ثابتة، ليست مستخدمين حقيقيين ولا نتائج نموذج AI حقيقي،
// ولا تثبت دقة أو أثرًا على بشر. غرضها الوحيد فحص سلوك قواعد
// التكييف (تذبذب الحمل، السقف/الأرضية، عدم نقصان المراجعة،
// أيام الراحة، شرح كل تعديل) تحت سيناريوهات ضغط متنوعة، قبل أي
// معايرة حقيقية لاحقة ببيانات بموافقة ومراجعة معلم.
//
// المحاكاة تقود HifzPlan الحقيقي يومًا بيوم (إنجاز سبق، تقييم
// سبقي/منزل، إشارة AI واحدة يوميًا كحد أقصى كما في الإنتاج)،
// فتُقاس القواعد كما هي لا نسخة معاد تنفيذها.
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/wird.dart';

/// مولّد عشوائي حتمي (LCG) حتى تكون كل النتائج قابلة لإعادة الإنتاج.
class SimRng {
  SimRng(int seed) : _state = seed & 0x7fffffff;

  int _state;

  double nextDouble() {
    _state = (_state * 1103515245 + 12345) & 0x7fffffff;
    return _state / 0x80000000;
  }
}

/// احتمالات نتائج اصطناعية ليوم واحد (مجموعها ١ تقريبًا).
class OutcomeProbabilities {
  const OutcomeProbabilities({
    required this.mastered,
    required this.passed,
    required this.struggled,
  });

  final double mastered;
  final double passed;
  final double struggled;

  ReviewOutcome sample(SimRng rng) {
    final roll = rng.nextDouble();
    if (roll < mastered) return ReviewOutcome.mastered;
    if (roll < mastered + passed) return ReviewOutcome.passed;
    return ReviewOutcome.struggled;
  }
}

/// سياق يوم المحاكاة الذي تراه احتمالات السيناريو.
class SimDayContext {
  const SimDayContext({
    required this.dayIndex,
    required this.loadFactor,
    required this.level,
  });

  final int dayIndex;
  final double loadFactor;
  final int level;
}

/// سيناريو متعلم افتراضي واحد. كل الاحتمالات مخترعة للفحص.
class SyntheticLearnerProfile {
  const SyntheticLearnerProfile({
    required this.id,
    required this.labelAr,
    required this.manual,
    this.ai,
    this.gradesReviews = true,
    this.restEveryDays,
    this.absentRanges = const [],
    this.loadFeedback = true,
  });

  final String id;
  final String labelAr;

  /// احتمالات التقييم اليدوي حسب اليوم والحمل الحالي.
  final OutcomeProbabilities Function(SimDayContext context) manual;

  /// احتمالات إشارة AI اليومية، أو null إن لم يستخدم المتعلم AI.
  /// الإشارة هنا نتيجة مؤكدة مفترضة بعد بوابات hifz_ai_signal؛
  /// «التحيز» يعني أن النتائج المؤكدة نفسها منحازة افتراضيًا.
  final OutcomeProbabilities Function(SimDayContext context)? ai;

  /// هل يقيّم المتعلم كل سبقي/منزل يوميًا، أم السبق وحده؟
  final bool gradesReviews;

  /// يوم راحة مختار كل N يوم (null = بلا راحة مجدولة).
  final int? restEveryDays;

  /// فترات انقطاع [من، إلى) بلا أي نشاط وبلا علامة راحة.
  final List<(int, int)> absentRanges;

  /// تغذية راجعة اصطناعية: الحمل الأعلى يرفع احتمال التعثر
  /// ويخفض الإتقان، والتخفيف يعكس ذلك. افتراض فحص لا قياس بشري.
  final bool loadFeedback;

  bool isAbsent(int day) => absentRanges.any((r) => day >= r.$1 && day < r.$2);

  bool isRest(int day) =>
      restEveryDays != null && day > 0 && day % restEveryDays! == 0;
}

/// تعديل حمل واحد حدث أثناء المحاكاة.
class SimAdjustment {
  const SimAdjustment({
    required this.dayIndex,
    required this.fromLevel,
    required this.toLevel,
    required this.kind,
    required this.source,
  });

  final int dayIndex;
  final int fromLevel;
  final int toLevel;
  final HifzAdjustmentKind? kind;
  final HifzAdjustmentSource? source;

  bool get explained => kind != null && source != null;
}

/// نتيجة محاكاة متعلم افتراضي واحد عبر الأسابيع.
class SimResult {
  SimResult(this.profileId, this.seed);

  final String profileId;
  final int seed;

  /// مستوى الحمل نهاية كل يوم.
  final List<int> dailyLevels = [];
  final List<SimAdjustment> adjustments = [];

  int restDays = 0;
  int absentDays = 0;
  int activeDays = 0;

  // عدّادات انتهاك الضمانات؛ يجب أن تبقى صفرًا كلها.
  int capFloorViolations = 0;
  int reviewDecreaseViolations = 0;
  int restDayTaskViolations = 0;
  int unexplainedAdjustments = 0;
  int cooldownViolations = 0;
  int stepViolations = 0;

  int get totalViolations =>
      capFloorViolations +
      reviewDecreaseViolations +
      restDayTaskViolations +
      unexplainedAdjustments +
      cooldownViolations +
      stepViolations;

  int get finalLevel => dailyLevels.isEmpty ? 0 : dailyLevels.last;
  int get minLevel => dailyLevels.reduce((a, b) => a < b ? a : b);
  int get maxLevel => dailyLevels.reduce((a, b) => a > b ? a : b);

  /// انعكاسات اتجاه التعديل (تخفيف بعد زيادة أو العكس): مقياس التذبذب.
  int get directionReversals {
    var reversals = 0;
    for (var i = 1; i < adjustments.length; i++) {
      final prev = adjustments[i - 1].toLevel - adjustments[i - 1].fromLevel;
      final curr = adjustments[i].toLevel - adjustments[i].fromLevel;
      if (prev != 0 && curr != 0 && (prev < 0) != (curr < 0)) reversals++;
    }
    return reversals;
  }

  int? get firstLightenDay {
    for (final a in adjustments) {
      if (a.kind == HifzAdjustmentKind.lightened) return a.dayIndex;
    }
    return null;
  }

  int? get firstIncreaseDay {
    for (final a in adjustments) {
      if (a.kind == HifzAdjustmentKind.increased) return a.dayIndex;
    }
    return null;
  }

  int daysAtLevel(int level) => dailyLevels.where((l) => l == level).length;

  double get meanLevel =>
      dailyLevels.fold(0, (s, l) => s + l) / dailyLevels.length;
}

/// تجميع نتائج سيناريو عبر بذور متعددة (متعلمون افتراضيون متماثلون
/// إحصائيًا بضجيج مختلف).
class SimAggregate {
  SimAggregate(this.profile, this.results);

  final SyntheticLearnerProfile profile;
  final List<SimResult> results;

  double _mean(num Function(SimResult r) pick) =>
      results.fold(0.0, (s, r) => s + pick(r)) / results.length;

  double get meanAdjustments => _mean((r) => r.adjustments.length);
  double get meanReversals => _mean((r) => r.directionReversals);
  double get meanFinalLevel => _mean((r) => r.finalLevel);
  double get meanLevel => _mean((r) => r.meanLevel);
  double get meanDaysAtFloor =>
      _mean((r) => r.daysAtLevel(HifzAdaptiveState.minLevel));
  double get meanDaysAtCap =>
      _mean((r) => r.daysAtLevel(HifzAdaptiveState.maxLevel));
  double get meanRestDays => _mean((r) => r.restDays);
  int get totalViolations => results.fold(0, (s, r) => s + r.totalViolations);
  int get reviewDecreaseViolations =>
      results.fold(0, (s, r) => s + r.reviewDecreaseViolations);
  int get capFloorViolations =>
      results.fold(0, (s, r) => s + r.capFloorViolations);
  int get unexplainedAdjustments =>
      results.fold(0, (s, r) => s + r.unexplainedAdjustments);

  double? get meanFirstLightenDay {
    final days = [
      for (final r in results)
        if (r.firstLightenDay != null) r.firstLightenDay!,
    ];
    if (days.isEmpty) return null;
    return days.fold(0, (s, d) => s + d) / days.length;
  }

  double? get meanFirstIncreaseDay {
    final days = [
      for (final r in results)
        if (r.firstIncreaseDay != null) r.firstIncreaseDay!,
    ];
    if (days.isEmpty) return null;
    return days.fold(0, (s, d) => s + d) / days.length;
  }

  /// توزيع المستوى النهائي: مستوى ← عدد المتعلمين الافتراضيين.
  Map<int, int> get finalLevelDistribution {
    final dist = <int, int>{};
    for (final r in results) {
      dist[r.finalLevel] = (dist[r.finalLevel] ?? 0) + 1;
    }
    return dist;
  }
}

OutcomeProbabilities _withLoadFeedback(
  OutcomeProbabilities base,
  double loadFactor,
) {
  final struggled = (base.struggled * loadFactor).clamp(0.0, 0.95);
  final mastered = (base.mastered / loadFactor).clamp(0.0, 0.98);
  final passed = (1 - struggled - mastered).clamp(0.0, 1.0);
  final total = struggled + mastered + passed;
  return OutcomeProbabilities(
    mastered: mastered / total,
    passed: passed / total,
    struggled: struggled / total,
  );
}

/// تشغيل محاكاة واحدة: [days] يومًا من خطة حقيقية بإعدادات ثابتة
/// (١٠ آيات/يوم، سبقي ٧، دورة منزل ٧ — اختيار مستخدم افتراضي).
SimResult runSimulation({
  required WirdMushafIndex index,
  required SyntheticLearnerProfile profile,
  required int seed,
  int days = 84,
}) {
  final rng = SimRng(seed);
  final day0 = DateTime(2026, 1, 1);
  final settings = HifzSettings(amountPerDay: 10);
  var plan = HifzPlan.create(index: index, settings: settings, startDate: day0);
  final result = SimResult(profile.id, seed);
  var lastAdjustmentDay = -1 << 30;

  void checkInvariants(DateTime date, {required bool rest}) {
    final factor = plan.sabaqLoadFactor;
    if (factor < 0.4 - 1e-9 || factor > 1.4 + 1e-9) {
      result.capFloorViolations++;
    }
    if (plan.adaptive.level < HifzAdaptiveState.minLevel ||
        plan.adaptive.level > HifzAdaptiveState.maxLevel) {
      result.capFloorViolations++;
    }
    // المراجعة لا تنقص أبدًا عن اختيار المستخدم.
    if (plan.effectiveSabqiDays < settings.sabqiDays ||
        plan.effectiveManzilCycleDays > settings.manzilCycleDays) {
      result.reviewDecreaseViolations++;
    }
    if (rest && plan.tasksFor(date).all.isNotEmpty) {
      result.restDayTaskViolations++;
    }
  }

  void observe(int day, int levelBefore) {
    final levelAfter = plan.adaptive.level;
    if (levelAfter == levelBefore) return;
    final adjustment = SimAdjustment(
      dayIndex: day,
      fromLevel: levelBefore,
      toLevel: levelAfter,
      kind: plan.adaptive.lastAdjustmentKind,
      source: plan.adaptive.lastAdjustmentSource,
    );
    result.adjustments.add(adjustment);
    if (!adjustment.explained) result.unexplainedAdjustments++;
    if ((levelAfter - levelBefore).abs() != 1) result.stepViolations++;
    final cooldown = adjustment.kind == HifzAdjustmentKind.lightened ? 3 : 7;
    if (day - lastAdjustmentDay < cooldown) result.cooldownViolations++;
    lastAdjustmentDay = day;
  }

  for (var day = 0; day < days; day++) {
    final date = day0.add(Duration(days: day));
    if (profile.isRest(day)) {
      plan = plan.withRestDay(date, rest: true);
      result.restDays++;
      checkInvariants(date, rest: true);
      result.dailyLevels.add(plan.adaptive.level);
      continue;
    }
    if (profile.isAbsent(day)) {
      result.absentDays++;
      checkInvariants(date, rest: false);
      result.dailyLevels.add(plan.adaptive.level);
      continue;
    }
    result.activeDays++;
    final context = SimDayContext(
      dayIndex: day,
      loadFactor: plan.sabaqLoadFactor,
      level: plan.adaptive.level,
    );
    var manualProbs = profile.manual(context);
    if (profile.loadFeedback) {
      manualProbs = _withLoadFeedback(manualProbs, context.loadFactor);
    }

    var before = plan.adaptive.level;
    plan = plan.completeSabaq(date, manualProbs.sample(rng));
    observe(day, before);

    if (profile.gradesReviews) {
      final tasks = plan.tasksFor(date);
      for (final range in [...tasks.sabqi, ...tasks.manzil]) {
        if (range.done) continue;
        before = plan.adaptive.level;
        plan = plan.gradeChunk(
          range.startGlobal,
          manualProbs.sample(rng),
          date,
        );
        observe(day, before);
      }
    }

    final aiProbs = profile.ai?.call(context);
    if (aiProbs != null) {
      before = plan.adaptive.level;
      plan = plan.recordAiSignal(
        HifzAiSignal(
          date: date,
          outcome: aiProbs.sample(rng),
          jobId: 'sim-${profile.id}-$seed-$day',
        ),
      );
      observe(day, before);
    }

    checkInvariants(date, rest: false);
    result.dailyLevels.add(plan.adaptive.level);
  }
  return result;
}

/// السيناريوهات الاصطناعية الموسومة. الاحتمالات مخترعة لفحص
/// القواعد، لا وصف لمتعلمين أو نموذج حقيقيين.
List<SyntheticLearnerProfile> syntheticProfiles() {
  OutcomeProbabilities fixed(double m, double p, double s) =>
      OutcomeProbabilities(mastered: m, passed: p, struggled: s);

  return [
    SyntheticLearnerProfile(
      id: 'stable',
      labelAr: 'مستقر (تقييم كامل + راحة أسبوعية)',
      manual: (_) => fixed(0.45, 0.50, 0.05),
      restEveryDays: 7,
    ),
    SyntheticLearnerProfile(
      id: 'passed-only',
      labelAr: 'ناجح دائمًا بلا إتقان ولا تعثر',
      manual: (_) => fixed(0, 1, 0),
    ),
    SyntheticLearnerProfile(
      id: 'excellent',
      labelAr: 'متقن غالبًا (تقييم كامل)',
      manual: (_) => fixed(0.85, 0.14, 0.01),
    ),
    SyntheticLearnerProfile(
      id: 'excellent-sabaq-only',
      labelAr: 'متقن غالبًا (سبق فقط)',
      manual: (_) => fixed(0.85, 0.14, 0.01),
      gradesReviews: false,
    ),
    SyntheticLearnerProfile(
      id: 'struggling',
      labelAr: 'متعثر غالبًا (تقييم كامل)',
      manual: (_) => fixed(0.05, 0.40, 0.55),
    ),
    SyntheticLearnerProfile(
      id: 'struggling-sabaq-only',
      labelAr: 'متعثر غالبًا (سبق فقط)',
      manual: (_) => fixed(0.05, 0.40, 0.55),
      gradesReviews: false,
    ),
    SyntheticLearnerProfile(
      id: 'volatile',
      labelAr: 'متقلب: أسبوع جيد وأسبوع صعب بالتناوب',
      manual: (c) => (c.dayIndex ~/ 7).isEven
          ? fixed(0.70, 0.28, 0.02)
          : fixed(0.05, 0.35, 0.60),
    ),
    SyntheticLearnerProfile(
      id: 'return-after-break',
      labelAr: 'عودة بعد انقطاع ٣ أسابيع بتعثر مؤقت',
      manual: (c) {
        if (c.dayIndex < 42) return fixed(0.40, 0.55, 0.05);
        if (c.dayIndex < 56) return fixed(0.10, 0.45, 0.45);
        return fixed(0.40, 0.55, 0.05);
      },
      absentRanges: const [(21, 42)],
    ),
    SyntheticLearnerProfile(
      id: 'recovery',
      labelAr: 'تعثر ٤ أسابيع ثم إتقان مستقر (سرعة الصعود)',
      manual: (c) =>
          c.dayIndex < 28 ? fixed(0.05, 0.35, 0.60) : fixed(0.85, 0.14, 0.01),
    ),
    SyntheticLearnerProfile(
      id: 'ai-biased-struggled-sabaq-only',
      labelAr: 'AI منحاز للتعثر + يدوي ناجح (سبق فقط)',
      manual: (_) => fixed(0.10, 0.90, 0),
      ai: (_) => fixed(0, 0.10, 0.90),
      gradesReviews: false,
      loadFeedback: false,
    ),
    SyntheticLearnerProfile(
      id: 'ai-biased-struggled-full',
      labelAr: 'AI منحاز للتعثر + يدوي ناجح (تقييم كامل)',
      manual: (_) => fixed(0.10, 0.90, 0),
      ai: (_) => fixed(0, 0.10, 0.90),
      loadFeedback: false,
    ),
    SyntheticLearnerProfile(
      id: 'ai-biased-mastered-sabaq-only',
      labelAr: 'AI منحاز للإتقان + يدوي ناجح (سبق فقط)',
      manual: (_) => fixed(0.10, 0.90, 0),
      ai: (_) => fixed(0.95, 0.05, 0),
      gradesReviews: false,
      loadFeedback: false,
    ),
    SyntheticLearnerProfile(
      id: 'ai-noisy',
      labelAr: 'AI صاخب عشوائي + يدوي مستقر (تقييم كامل)',
      manual: (_) => fixed(0.45, 0.50, 0.05),
      ai: (_) => fixed(0.33, 0.34, 0.33),
    ),
    SyntheticLearnerProfile(
      id: 'ai-only-struggled',
      labelAr: 'بلا تقييم يدوي للمراجعة وسبق ناجح، AI متعثر دائمًا',
      manual: (_) => fixed(0, 1, 0),
      ai: (_) => fixed(0, 0, 1),
      gradesReviews: false,
      loadFeedback: false,
    ),
  ];
}
