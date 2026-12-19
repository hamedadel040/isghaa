// SPDX-License-Identifier: AGPL-3.0-or-later
// معايرة عتبات خطة الحفظ المتكيفة بحزمة تقييم اصطناعية موسومة.
//
// ⚠️ كل الأرقام هنا من محاكاة مولّدة (متعلمون افتراضيون باحتمالات
// مخترعة وبذور ثابتة في hifz_adaptive_simulation.dart): ليست
// مستخدمين حقيقيين ولا نتائج نموذج AI حقيقي، ولا تثبت دقة.
// التقرير والحدود: docs/hifz-adaptive-calibration-synthetic.md
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/wird.dart';

import 'hifz_adaptive_simulation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late WirdMushafIndex index;
  const seeds = 20;
  const days = 84; // ١٢ أسبوعًا اصطناعيًا.

  setUpAll(() async {
    index = WirdMushafIndex.fromData(await QuranData.load());
  });

  test('محاكاة اصطناعية: ضمانات الحمل والمراجعة والشرح عبر السيناريوهات', () {
    final aggregates = <SimAggregate>[];
    for (final profile in syntheticProfiles()) {
      final results = [
        for (var seed = 1; seed <= seeds; seed++)
          runSimulation(
            index: index,
            profile: profile,
            seed: seed * 7919,
            days: days,
          ),
      ];
      aggregates.add(SimAggregate(profile, results));
    }

    // جدول الأرقام الاصطناعية (يُنسخ موسومًا إلى وثيقة المعايرة).
    // ignore: avoid_print
    print(
      '| scenario | adj | reversals | finalLevel | meanLevel | '
      'daysFloor | daysCap | firstLighten | firstIncrease | rest | '
      'violations |',
    );
    for (final a in aggregates) {
      String fmt(double? v) => v == null ? '-' : v.toStringAsFixed(2);
      // ignore: avoid_print
      print(
        '| ${a.profile.id} | ${fmt(a.meanAdjustments)} | '
        '${fmt(a.meanReversals)} | ${fmt(a.meanFinalLevel)} '
        '${a.finalLevelDistribution} | ${fmt(a.meanLevel)} | '
        '${fmt(a.meanDaysAtFloor)} | ${fmt(a.meanDaysAtCap)} | '
        '${fmt(a.meanFirstLightenDay)} | ${fmt(a.meanFirstIncreaseDay)} | '
        '${fmt(a.meanRestDays)} | ${a.totalViolations} |',
      );
    }

    for (final a in aggregates) {
      // ضمانات صلبة في كل سيناريو اصطناعي: لا تجاوز سقف/أرضية،
      // لا نقصان مراجعة، لا مهام في راحة، كل تعديل مشروح المصدر،
      // خطوة واحدة وفترة تهدئة محترمة.
      expect(
        a.totalViolations,
        0,
        reason: '${a.profile.id}: انتهاك ضمانة في المحاكاة الاصطناعية',
      );
      expect(a.reviewDecreaseViolations, 0, reason: a.profile.id);
      expect(a.capFloorViolations, 0, reason: a.profile.id);
      expect(a.unexplainedAdjustments, 0, reason: a.profile.id);
      // لا تذبذب مفرط: انعكاسات الاتجاه محدودة في ١٢ أسبوعًا.
      expect(
        a.meanReversals,
        lessThanOrEqualTo(2),
        reason: '${a.profile.id}: تذبذب حمل مفرط اصطناعيًا',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 5)));

  group('عتبات معايرة اصطناعيًا (وحدة)', () {
    final day0 = DateTime(2026, 1, 1);
    DateTime day(int n) => day0.add(Duration(days: n));
    HifzPlan fresh() => HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 10),
      startDate: day0,
    );

    test('تعادل التعثر والنجاح لا يخفف: AI منحاز لا يتغلب على يدوي ناجح', () {
      // كل يوم: سبق يدوي ناجح + إشارة AI متعثرة = تعادل دائم ٥٠٪.
      var plan = fresh();
      for (var d = 0; d < 21; d++) {
        plan = plan.completeSabaq(day(d), ReviewOutcome.passed);
        plan = plan.recordAiSignal(
          HifzAiSignal(
            date: day(d),
            outcome: ReviewOutcome.struggled,
            jobId: 'tie-$d',
          ),
        );
      }
      expect(plan.adaptive.level, 0);
      expect(plan.sabaqLoadFactor, 1);
    });

    test('أغلبية تعثر صارمة تخفف حتى مع نجاح يدوي أقل عددًا', () {
      var plan = fresh().completeSabaq(day0, ReviewOutcome.passed);
      for (var d = 0; d < 3; d++) {
        plan = plan.recordAiSignal(
          HifzAiSignal(
            date: day(d),
            outcome: ReviewOutcome.struggled,
            jobId: 'maj-$d',
          ),
        );
      }
      // ٣ تعثرات من ٤ نتائج: أغلبية صارمة.
      expect(plan.adaptive.level, -1);
      expect(plan.adaptive.lastAdjustmentSource, HifzAdjustmentSource.ai);
    });

    test('إتقان مكثف في ٣ أيام لا يزيد؛ خمسة أيام إتقان تزيد', () {
      // ٦ إتقانات عبر ٣ أيام فقط (سبق + مراجعة يوميًا).
      var plan = fresh();
      for (var d = 0; d < 3; d++) {
        plan = plan.completeSabaq(day(d), ReviewOutcome.mastered);
        if (d > 0) {
          plan = plan.gradeChunk((d - 1) * 10, ReviewOutcome.mastered, day(d));
        }
      }
      expect(plan.adaptive.level, 0);

      // إتقان سبق عبر ٥ أيام مختلفة يزيد خطوة واحدة.
      var steady = fresh();
      for (var d = 0; d < 5; d++) {
        steady = steady.completeSabaq(day(d), ReviewOutcome.mastered);
      }
      expect(steady.adaptive.level, 1);
    });
  });
}
