// SPDX-License-Identifier: AGPL-3.0-or-later
// حزمة تقييم اصطناعية لمعايرة التكرار المتباعد (SRS) في خطة الحفظ:
// فواصل المراجعة، تراكم المستحق المتأخر، والنسيان بعد فجوات.
//
// ⚠️ بيانات مولّدة بالكامل: متعلمون افتراضيون بنموذج نسيان مخترع
// (احتمال تذكّر يتناقص أسيًا مع الفجوة نسبة لثبات افتراضي لكل نطاق)
// وبذور ثابتة. ليست مستخدمين حقيقيين ولا نتائج نموذج AI حقيقي،
// ولا تثبت دقة أو أثرًا على بشر. غرضها الوحيد فحص سلوك قواعد
// الجدولة (انحراف الفاصل عن الفجوة الفعلية، جدار التراكم بعد غياب،
// حمل المراجعة اليومي، موعد ما بعد التعثر) تحت سيناريوهات ضغط،
// قبل أي معايرة حقيقية لاحقة ببيانات بموافقة ومراجعة معلم.
//
// المحاكاة تقود HifzPlan الحقيقي يومًا بيوم كما في الإنتاج
// (سبق، تقييم سبقي/منزل بامتثال جزئي محتمل، بلا إشارة AI هنا:
// إشارة AI صفر حتى باك إند حقيقي ولا تمسّ الفواصل أصلًا).
import 'dart:math' as math;

import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/wird.dart';

import 'hifz_adaptive_simulation.dart' show SimRng;

/// سيناريو SRS اصطناعي واحد. كل الاحتمالات مخترعة للفحص.
class SrsProfile {
  const SrsProfile({
    required this.id,
    required this.labelAr,
    this.days = 180,
    this.amountPerDay = 10,
    this.sabqiDays = 7,
    this.manzilCycleDays = 7,
    this.preMemorizedAyahs = 0,
    this.gradeProbability = 1,
    this.dailyReviewCap,
    this.absentRanges = const [],
    this.initialStabilityDays = 6,
    this.stabilityGrowth = 1.9,
    this.stabilityLapseFactor = 0.35,
    this.masteredShareOfPass = 0.35,
  });

  final String id;
  final String labelAr;
  final int days;
  final int amountPerDay;
  final int sabqiDays;
  final int manzilCycleDays;

  /// آيات محفوظة قبل الخطة تُبذر عند الإنشاء (تدخل المنزل مباشرة).
  final int preMemorizedAyahs;

  /// احتمال تقييم كل نطاق مراجعة معروض في يومه (امتثال جزئي).
  final double gradeProbability;

  /// سقف نطاقات مراجعة يقيّمها المتعلم الافتراضي يوميًا (طاقة يومية)،
  /// بالأولوية لترتيب العرض: سبقي ثم منزل كما في الواجهة.
  final int? dailyReviewCap;

  /// فترات انقطاع [من، إلى) بلا أي نشاط.
  final List<(int, int)> absentRanges;

  /// نموذج النسيان الاصطناعي: ثبات ابتدائي بالأيام لكل نطاق جديد،
  /// يطول بمعامل عند النجاح ويقصر عند التعثر. أرقام مخترعة.
  final double initialStabilityDays;
  final double stabilityGrowth;
  final double stabilityLapseFactor;

  /// من النجاحات، نسبة تُسجَّل «إتقان» والباقي «نجاح».
  final double masteredShareOfPass;

  bool isAbsent(int day) => absentRanges.any((r) => day >= r.$1 && day < r.$2);
}

/// نتيجة محاكاة SRS لمتعلم افتراضي واحد.
class SrsResult {
  SrsResult(this.profileId, this.seed);

  final String profileId;
  final int seed;

  /// نطاقات/آيات منزل معروضة كل يوم نشط (الحمل المرئي).
  final List<int> dailyManzilRanges = [];
  final List<int> dailyManzilAyahs = [];
  final List<int> dailyReviewRanges = [];

  /// مستحق متأخر معروض كل يوم، ومؤجل غير معروض إن وُجد سقف.
  final List<int> dailyOverdueShown = [];
  final List<int> dailyOverdueDeferred = [];

  /// فجوات فعلية بين مراجعات النطاق نفسه، وفاصله المعلن عند المراجعة.
  final List<int> reviewGaps = [];
  final List<double> intervalToGapRatios = [];

  /// فاصل ما بعد التعثر (موعد المراجعة التالية المجدول).
  final List<int> lapseIntervals = [];

  int gradedReviews = 0;
  int struggledReviews = 0;
  int maxBacklogDay = -1;
  int finalChunks = 0;
  int finalOverdueChunks = 0;
  int finalOverdueOver30 = 0;
  double finalMeanInterval = 0;
  int finalMaxInterval = 0;
  int finalLevel = 0;

  /// أكبر فجوة مراجعة لنطاق قديم (بعد خروجه من السبقي).
  int maxOldGap = 0;

  double get struggledRate =>
      gradedReviews == 0 ? 0 : struggledReviews / gradedReviews;

  int get maxManzilRanges =>
      dailyManzilRanges.isEmpty ? 0 : dailyManzilRanges.reduce(math.max);
  int get maxOverdueShown =>
      dailyOverdueShown.isEmpty ? 0 : dailyOverdueShown.reduce(math.max);
  int get maxDeferred =>
      dailyOverdueDeferred.isEmpty ? 0 : dailyOverdueDeferred.reduce(math.max);

  double meanOf(List<num> values) =>
      values.isEmpty ? 0 : values.fold(0.0, (s, v) => s + v) / values.length;

  double percentileOf(List<num> values, double q) {
    if (values.isEmpty) return 0;
    final sorted = [...values]..sort();
    final i = ((sorted.length - 1) * q).round();
    return sorted[i].toDouble();
  }
}

/// تجميع نتائج سيناريو SRS عبر بذور.
class SrsAggregate {
  SrsAggregate(this.profile, this.results);

  final SrsProfile profile;
  final List<SrsResult> results;

  double _mean(num Function(SrsResult r) pick) =>
      results.fold(0.0, (s, r) => s + pick(r)) / results.length;

  double get meanMaxManzilRanges => _mean((r) => r.maxManzilRanges);
  double get meanP95ManzilRanges =>
      _mean((r) => r.percentileOf(r.dailyManzilRanges, 0.95));
  double get meanDailyReviewRanges =>
      _mean((r) => r.meanOf(r.dailyReviewRanges));
  double get meanMaxOverdueShown => _mean((r) => r.maxOverdueShown);
  double get meanMaxDeferred => _mean((r) => r.maxDeferred);
  double get meanStruggledRate => _mean((r) => r.struggledRate);
  double get meanMaxOldGap => _mean((r) => r.maxOldGap);
  double get meanFinalInterval => _mean((r) => r.finalMeanInterval);
  double get meanFinalMaxInterval => _mean((r) => r.finalMaxInterval);
  double get meanFinalOverdue => _mean((r) => r.finalOverdueChunks);
  double get meanFinalOverdueOver30 => _mean((r) => r.finalOverdueOver30);
  double get meanLapseInterval => _mean((r) => r.meanOf(r.lapseIntervals));
  double get meanP95LapseInterval =>
      _mean((r) => r.percentileOf(r.lapseIntervals, 0.95));
  double get meanIntervalToGapRatio =>
      _mean((r) => r.meanOf(r.intervalToGapRatios));
  double get meanP95IntervalToGapRatio =>
      _mean((r) => r.percentileOf(r.intervalToGapRatios, 0.95));
}

/// تشغيل محاكاة SRS واحدة تقود HifzPlan الحقيقي.
SrsResult runSrsSimulation({
  required WirdMushafIndex index,
  required SrsProfile profile,
  required int seed,
}) {
  final rng = SimRng(seed);
  final day0 = DateTime(2026, 1, 1);
  DateTime day(int n) => day0.add(Duration(days: n));
  final settings = HifzSettings(
    amountPerDay: profile.amountPerDay,
    sabqiDays: profile.sabqiDays,
    manzilCycleDays: profile.manzilCycleDays,
  );
  final memorized = <AyahPosition>{
    for (var g = 0; g < profile.preMemorizedAyahs; g++) index.positionAt(g),
  };
  var plan = HifzPlan.create(
    index: index,
    settings: settings,
    startDate: day0,
    memorized: memorized,
  );
  final result = SrsResult(profile.id, seed);

  // حالة ذاكرة اصطناعية لكل نطاق: ثبات + آخر مراجعة فعلية.
  final stability = <int, double>{};
  final lastReviewDay = <int, int>{};
  for (final chunk in plan.chunks) {
    stability[chunk.startGlobal] = profile.initialStabilityDays * 3;
    lastReviewDay[chunk.startGlobal] = -profile.manzilCycleDays;
  }

  ReviewOutcome sampleOutcome(int chunkStart, int today) {
    final gap = math.max(1, today - (lastReviewDay[chunkStart] ?? today - 1));
    final s = stability[chunkStart] ?? profile.initialStabilityDays;
    // احتمال تذكّر اصطناعي: تناقص أسي مع الفجوة نسبة للثبات.
    final recall = math.exp(-gap / s);
    if (rng.nextDouble() > recall) {
      stability[chunkStart] = math.max(0.8, s * profile.stabilityLapseFactor);
      return ReviewOutcome.struggled;
    }
    stability[chunkStart] = s * profile.stabilityGrowth;
    return rng.nextDouble() < profile.masteredShareOfPass
        ? ReviewOutcome.mastered
        : ReviewOutcome.passed;
  }

  for (var d = 0; d < profile.days; d++) {
    if (profile.isAbsent(d)) continue;
    final date = day(d);

    // السبق أولًا كما يعرضه اليوم، ثم المراجعة بترتيب العرض.
    final before = plan.tasksFor(date);
    if (before.sabaq != null && !before.sabaq!.done) {
      final start = before.sabaq!.startGlobal;
      stability[start] = profile.initialStabilityDays;
      lastReviewDay[start] = d;
      plan = plan.completeSabaq(date, sampleOutcome(start, d));
    }

    final tasks = plan.tasksFor(date);
    result.dailyManzilRanges.add(tasks.manzil.length);
    result.dailyManzilAyahs.add(
      tasks.manzil.fold(0, (sum, r) => sum + r.ayahCount),
    );
    result.dailyReviewRanges.add(tasks.sabqi.length + tasks.manzil.length);
    result.dailyOverdueShown.add(tasks.manzil.where((r) => r.overdue).length);
    result.dailyOverdueDeferred.add(tasks.deferredOverdueCount);
    if (tasks.manzil.length >= result.maxManzilRanges) {
      result.maxBacklogDay = d;
    }

    var gradedToday = 0;
    for (final range in [...tasks.sabqi, ...tasks.manzil]) {
      if (range.done) continue;
      final cap = profile.dailyReviewCap;
      if (cap != null && gradedToday >= cap) break;
      if (rng.nextDouble() > profile.gradeProbability) continue;
      final chunk = range.chunk!;
      final last = lastReviewDay[range.startGlobal];
      if (last != null && d > last) {
        final gap = d - last;
        result.reviewGaps.add(gap);
        result.intervalToGapRatios.add(chunk.intervalDays / gap);
        final age = d - chunk.learnedOn.difference(day0).inDays;
        if (age > profile.sabqiDays && gap > result.maxOldGap) {
          result.maxOldGap = gap;
        }
      }
      final outcome = sampleOutcome(range.startGlobal, d);
      lastReviewDay[range.startGlobal] = d;
      plan = plan.gradeChunk(range.startGlobal, outcome, date);
      gradedToday++;
      result.gradedReviews++;
      if (outcome == ReviewOutcome.struggled) {
        result.struggledReviews++;
        final graded = plan.chunks.firstWhere(
          (c) => c.startGlobal == range.startGlobal,
        );
        result.lapseIntervals.add(graded.intervalDays);
      }
    }
  }

  final end = day(profile.days);
  result.finalChunks = plan.chunks.length;
  result.finalLevel = plan.adaptive.level;
  if (plan.chunks.isNotEmpty) {
    result.finalMeanInterval =
        plan.chunks.fold(0, (s, c) => s + c.intervalDays) / plan.chunks.length;
    result.finalMaxInterval = plan.chunks
        .map((c) => c.intervalDays)
        .reduce(math.max);
  }
  for (final chunk in plan.chunks) {
    final overdueDays = end.difference(chunk.dueOn).inDays;
    if (overdueDays > 0) result.finalOverdueChunks++;
    if (overdueDays > 30) result.finalOverdueOver30++;
  }
  return result;
}

/// سيناريوهات SRS الاصطناعية الموسومة. الاحتمالات والثبات مخترعة
/// لفحص الجدولة، لا وصف لمتعلمين أو نموذج حقيقيين.
List<SrsProfile> srsProfiles() => const [
  SrsProfile(id: 'diligent-180', labelAr: 'مجتهد يقيّم كل شيء ١٨٠ يومًا'),
  SrsProfile(
    id: 'diligent-364',
    labelAr: 'مجتهد يقيّم كل شيء سنة اصطناعية',
    days: 364,
  ),
  SrsProfile(
    id: 'partial-half',
    labelAr: 'امتثال جزئي: يقيّم نصف المراجعة عشوائيًا',
    gradeProbability: 0.5,
  ),
  SrsProfile(
    id: 'daily-cap-8',
    labelAr: 'طاقة يومية: ٨ نطاقات مراجعة كحد أقصى',
    dailyReviewCap: 8,
  ),
  SrsProfile(
    id: 'sabaq-only-180',
    labelAr: 'سبق فقط بلا تقييم مراجعة أبدًا',
    gradeProbability: 0,
  ),
  SrsProfile(
    id: 'return-after-60d',
    labelAr: 'مجتهد ثم غياب ٦٠ يومًا ثم عودة مجتهدة',
    days: 300,
    absentRanges: [(180, 240)],
  ),
  SrsProfile(
    id: 'large-memorized-3000',
    labelAr: 'محفوظ سابق ٣٠٠٠ آية + مجتهد',
    preMemorizedAyahs: 3000,
  ),
  SrsProfile(
    id: 'cycle-30',
    labelAr: 'دورة منزل ٣٠ يومًا مجتهد',
    manzilCycleDays: 30,
  ),
  SrsProfile(
    id: 'fragile-memory',
    labelAr: 'ذاكرة هشة اصطناعيًا (ثبات قصير ونمو بطيء)',
    initialStabilityDays: 2.5,
    stabilityGrowth: 1.35,
  ),
];
