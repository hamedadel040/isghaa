// SPDX-License-Identifier: AGPL-3.0-or-later
// معايرة التكرار المتباعد (SRS) بحزمة تقييم اصطناعية موسومة.
//
// ⚠️ كل الأرقام هنا من محاكاة مولّدة (متعلمون افتراضيون بنموذج
// نسيان مخترع وبذور ثابتة في hifz_srs_simulation.dart): ليست
// مستخدمين حقيقيين ولا نتائج نموذج AI حقيقي، ولا تثبت دقة.
// التقرير والحدود: docs/hifz-srs-calibration-synthetic.md
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/wird.dart';

import 'hifz_srs_simulation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late WirdMushafIndex index;
  const seeds = 3;

  setUpAll(() async {
    index = WirdMushafIndex.fromData(await QuranData.load());
  });

  test('محاكاة SRS اصطناعية: انحراف فواصل وتراكم ونسيان', () {
    final aggregates = <SrsAggregate>[];
    for (final profile in srsProfiles()) {
      final results = [
        for (var seed = 1; seed <= seeds; seed++)
          runSrsSimulation(index: index, profile: profile, seed: seed * 104729),
      ];
      aggregates.add(SrsAggregate(profile, results));
    }

    String fmt(double v) => v.toStringAsFixed(2);
    // جدول الأرقام الاصطناعية (يُنسخ موسومًا إلى وثيقة المعايرة).
    // ignore: avoid_print
    print(
      '| scenario | maxManzil | p95Manzil | dailyReview | maxOverdueShown | '
      'maxDeferred | struggled% | maxOldGap | finalMeanInterval | '
      'finalMaxInterval | finalOverdue | overdue>30 | lapseInterval | '
      'p95Lapse | interval/gap | p95 interval/gap |',
    );
    for (final a in aggregates) {
      // ignore: avoid_print
      print(
        '| ${a.profile.id} | ${fmt(a.meanMaxManzilRanges)} | '
        '${fmt(a.meanP95ManzilRanges)} | ${fmt(a.meanDailyReviewRanges)} | '
        '${fmt(a.meanMaxOverdueShown)} | ${fmt(a.meanMaxDeferred)} | '
        '${fmt(a.meanStruggledRate * 100)} | ${fmt(a.meanMaxOldGap)} | '
        '${fmt(a.meanFinalInterval)} | ${fmt(a.meanFinalMaxInterval)} | '
        '${fmt(a.meanFinalOverdue)} | ${fmt(a.meanFinalOverdueOver30)} | '
        '${fmt(a.meanLapseInterval)} | ${fmt(a.meanP95LapseInterval)} | '
        '${fmt(a.meanIntervalToGapRatio)} | '
        '${fmt(a.meanP95IntervalToGapRatio)} |',
      );
    }

    for (final a in aggregates) {
      // سقف الإضافي اليومي لا يُتجاوز في أي سيناريو اصطناعي:
      // التراكم ينتظر دوره ولا يتحول جدار مهام.
      expect(
        a.meanMaxOverdueShown,
        lessThanOrEqualTo(15),
        reason: '${a.profile.id}: إضافي منزل فوق السقف',
      );
      // فاصل ما بعد التعثر قريب دائمًا (سقف أسبوع في القاعدة).
      expect(
        a.meanP95LapseInterval,
        lessThanOrEqualTo(7),
        reason: '${a.profile.id}: فاصل تعثر بعيد',
      );
    }
    final byId = {for (final a in aggregates) a.profile.id: a};
    // انحراف الفاصل عن الفجوة الفعلية محدود بعد التثبيت: كان
    // متوسط الفاصل ~١٦٢ يومًا ونسبة الفاصل/الفجوة ~٢٩ اصطناعيًا.
    expect(byId['diligent-364']!.meanFinalInterval, lessThan(40));
    expect(byId['diligent-364']!.meanIntervalToGapRatio, lessThan(6));
    // بلا تقييم مراجعة أبدًا لا جدار: كان منزل اليوم ١٧٠ نطاقًا.
    expect(byId['sabaq-only-180']!.meanMaxManzilRanges, lessThanOrEqualTo(45));
    expect(byId['sabaq-only-180']!.meanMaxDeferred, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 10)));

  group('حدود SRS آمنة (وحدة)', () {
    final day0 = DateTime(2026, 1, 1);
    DateTime day(int n) => day0.add(Duration(days: n));
    Set<AyahPosition> ayahs(int from, int to) => {
      for (var g = from; g <= to; g++) index.positionAt(g),
    };

    test('نطاق تخطته حصة الدورة يُنقذ كإضافي قبل أن يُنسى', () {
      // ٧٠ نطاقًا قديمًا، تقييم حصة كل يوم لأسبوعين: أي نطاق لم
      // تصله الحصة بسبب انحراف حدود التقسيم يظهر إضافيًا بعد
      // دورة ويومين بلا مراجعة، فلا فجوة صامتة طويلة.
      var plan = HifzPlan.create(
        index: index,
        settings: HifzSettings(amountPerDay: 10),
        startDate: day0,
        memorized: ayahs(0, 699),
      );
      final lastGraded = <int, int>{};
      var maxGap = 0;
      for (var d = 0; d < 21; d++) {
        final tasks = plan.tasksFor(day(d));
        for (final range in tasks.manzil) {
          final last = lastGraded[range.startGlobal];
          if (last != null && d - last > maxGap) maxGap = d - last;
          lastGraded[range.startGlobal] = d;
          plan = plan.gradeChunk(
            range.startGlobal,
            ReviewOutcome.passed,
            day(d),
          );
        }
      }
      expect(lastGraded, hasLength(70));
      expect(maxGap, lessThanOrEqualTo(14));
    });

    test('أولوية الإضافي للأطول بلا مراجعة، قبل حصة الدورة', () {
      final plan = HifzPlan.create(
        index: index,
        settings: HifzSettings(amountPerDay: 10),
        startDate: day0,
        memorized: ayahs(0, 699),
      );
      final tasks = plan.tasksFor(day(30));
      final extras = tasks.manzil.where((r) => r.overdue).toList();
      expect(extras, isNotEmpty);
      // الإضافي يتصدر المنزل حتى لا يستهلك سقف طاقة اليومي
      // حصةٌ جديدة بينما الأقدم ينتظر.
      expect(tasks.manzil.first.overdue, isTrue);
      expect(tasks.deferredOverdueCount, greaterThan(0));
    });

    test('تذكير مراجعة بعدد ضخم بلا رقم جدار', () {
      final candidate = SmartReminderCandidate(
        kind: SmartReminderKind.review,
        reasonDate: day0,
        deliverAt: day0,
        count: 170,
      );
      final text = smartReminderText(candidate);
      expect(text.body, isNot(contains('170')));
      expect(text.body, isNot(contains('١٧٠')));
      final small = smartReminderText(
        SmartReminderCandidate(
          kind: SmartReminderKind.review,
          reasonDate: day0,
          deliverAt: day0,
          count: 3,
        ),
      );
      // أرقام لغة الواجهة العربية مشرقية.
      expect(small.body, contains('٣'));
    });
  });
}
