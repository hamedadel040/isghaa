import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/wird.dart';

// خطة الحفظ المتكيفة برفق: تخفيف عند التعثر المتكرر، زيادة محدودة
// بسقف عند الإتقان المستقر، أيام راحة بلا لوم، إيقاف يدوي،
// وعدم فقدان أي تقدم في كل ذلك.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late WirdMushafIndex index;
  final day0 = DateTime(2026, 1, 1);
  DateTime day(int n) => day0.add(Duration(days: n));

  setUpAll(() async {
    data = await QuranData.load();
    index = WirdMushafIndex.fromData(data);
  });

  HifzPlan fresh({HifzSettings? settings}) => HifzPlan.create(
    index: index,
    settings: settings ?? HifzSettings(amountPerDay: 10),
    startDate: day0,
  );

  /// تعثر متكرر عبر يومين: سبق متعثر، ثم مراجعته متعثرة وسبق متعثر.
  HifzPlan lightenedPlan() {
    var plan = fresh().completeSabaq(day0, ReviewOutcome.struggled);
    plan = plan.gradeChunk(0, ReviewOutcome.struggled, day(1));
    plan = plan.completeSabaq(day(1), ReviewOutcome.struggled);
    return plan;
  }

  group('التخفيف عند التعثر', () {
    test('تعثر متكرر عبر يومين يخفف السبق ويزيد وزن المراجعة', () {
      final plan = lightenedPlan();
      expect(plan.adaptive.level, -1);
      expect(plan.adaptive.lastAdjustmentKind, HifzAdjustmentKind.lightened);
      expect(plan.sabaqLoadFactor, closeTo(0.8, 1e-9));
      // المراجعة تزيد: سبقي أوسع ودورة منزل أقصر.
      expect(plan.effectiveSabqiDays, 9);
      expect(plan.effectiveManzilCycleDays, 6);
      // سبق الغد أخف: ٨ آيات بدل ١٠.
      expect(plan.tasksFor(day(2)).sabaq!.ayahCount, 8);
      // لا تقدم ضاع بالتخفيف.
      expect(plan.memorizedAyahs, 20);
      expect(plan.chunks, hasLength(2));
    });

    test('يوم واحد صعب لا يغيّر الحمل', () {
      var plan = fresh().completeSabaq(day0, ReviewOutcome.struggled);
      expect(plan.adaptive.level, 0);
      // حتى ثلاثة تعثرات في يوم واحد لا تكفي؛ لا بد من تكرار عبر أيام.
      plan = HifzPlan.create(
        index: index,
        settings: HifzSettings(amountPerDay: 10),
        startDate: day0,
        memorized: {for (var g = 0; g < 30; g++) index.positionAt(g)},
      );
      for (final start in [0, 10, 20]) {
        plan = plan.gradeChunk(start, ReviewOutcome.struggled, day0);
      }
      expect(plan.adaptive.level, 0);
    });

    test('التخفيف يطال وضع الصفحات ولو صفحة واحدة', () {
      var plan = fresh(
        settings: HifzSettings(mode: HifzAmountMode.pages, amountPerDay: 1),
      ).completeSabaq(day0, ReviewOutcome.struggled);
      final firstStart = plan.chunks.single.startGlobal;
      plan = plan.gradeChunk(firstStart, ReviewOutcome.struggled, day(1));
      plan = plan.completeSabaq(day(1), ReviewOutcome.struggled);
      expect(plan.adaptive.level, -1);
      final sabaq = plan.tasksFor(day(2)).sabaq!;
      final pageAyahs =
          index.pageStartGlobal(sabaq.startPage + 1) -
          index.pageStartGlobal(sabaq.startPage);
      expect(sabaq.ayahCount, lessThan(pageAyahs));
    });

    test('تخفيف الصفحات لا يتقلص هندسيًا دون أرضية الحمل', () {
      // مستوى -3 (٤٠٪) من JSON: سبق صفحة واحدة أيامًا متتالية
      // يجب أن يبقى ~٤٠٪ من طول صفحة البدء، لا ٤٠٪ من بقية
      // الصفحة المتقلصة حتى آية واحدة.
      final base = fresh(
        settings: HifzSettings(mode: HifzAmountMode.pages, amountPerDay: 1),
      );
      final json = base.toJson();
      (json['adaptive'] as Map<String, dynamic>)['level'] = -3;
      var plan = HifzPlan.fromJson(index, json)!;
      expect(plan.sabaqLoadFactor, closeTo(0.4, 1e-9));
      for (var d = 0; d < 6; d++) {
        final sabaq = plan.tasksFor(day(d)).sabaq!;
        final pageAyahs =
            index.pageStartGlobal(sabaq.startPage + 1) -
            index.pageStartGlobal(sabaq.startPage);
        expect(
          sabaq.ayahCount,
          (pageAyahs * 0.4).round(),
          reason: 'يوم $d: الحمل من طول الصفحة كاملة لا من بقيتها',
        );
        plan = plan.completeSabaq(day(d), ReviewOutcome.passed);
      }
      // والاتجاه الرجوعي بالمبدأ نفسه من آخر المصحف.
      final backJson = fresh(
        settings: HifzSettings(
          mode: HifzAmountMode.pages,
          amountPerDay: 1,
          start: const AyahPosition(surah: 114, ayah: 6),
          direction: HifzDirection.backward,
        ),
      ).toJson();
      (backJson['adaptive'] as Map<String, dynamic>)['level'] = -3;
      var back = HifzPlan.fromJson(index, backJson)!;
      for (var d = 0; d < 4; d++) {
        final sabaq = back.tasksFor(day(d)).sabaq!;
        final pageEnd = sabaq.endPage < index.totalPages
            ? index.pageStartGlobal(sabaq.endPage + 1)
            : index.totalAyahs;
        final pageAyahs = pageEnd - index.pageStartGlobal(sabaq.endPage);
        expect(sabaq.ayahCount, (pageAyahs * 0.4).round());
        back = back.completeSabaq(day(d), ReviewOutcome.passed);
      }
    });

    test('أرضية التخفيف ٤٠٪ ولا ينزل دونها', () {
      var plan = lightenedPlan();
      // تعثر مستمر أسابيع: كل يوم سبق متعثر ومراجعة متعثرة.
      for (var d = 2; d < 30; d++) {
        final tasks = plan.tasksFor(day(d));
        for (final range in [...tasks.sabqi, ...tasks.manzil]) {
          if (!range.done) {
            plan = plan.gradeChunk(
              range.startGlobal,
              ReviewOutcome.struggled,
              day(d),
            );
          }
        }
        plan = plan.completeSabaq(day(d), ReviewOutcome.struggled);
      }
      expect(plan.adaptive.level, HifzAdaptiveState.minLevel);
      expect(plan.sabaqLoadFactor, closeTo(0.4, 1e-9));
      expect(plan.tasksFor(day(30)).sabaq!.ayahCount, 4);
    });
  });

  group('الزيادة عند الإتقان', () {
    test('إتقان مستقر يزيد خطوة، وبسقف +٤٠٪ مهما استمر', () {
      var plan = fresh();
      for (var d = 0; d < 5; d++) {
        plan = plan.completeSabaq(day(d), ReviewOutcome.mastered);
      }
      expect(plan.adaptive.level, 1);
      expect(plan.adaptive.lastAdjustmentKind, HifzAdjustmentKind.increased);
      expect(plan.tasksFor(day(5)).sabaq!.ayahCount, 12);
      // المراجعة لا تنقص عن اختيار المستخدم عند الزيادة.
      expect(plan.effectiveSabqiDays, 7);
      expect(plan.effectiveManzilCycleDays, 7);

      for (var d = 5; d < 40; d++) {
        plan = plan.completeSabaq(day(d), ReviewOutcome.mastered);
      }
      expect(plan.adaptive.level, HifzAdaptiveState.maxLevel);
      expect(plan.sabaqLoadFactor, closeTo(1.4, 1e-9));
      expect(plan.tasksFor(day(40)).sabaq!.ayahCount, 14);
    });

    test('إتقان مع تعثر حديث لا يزيد الحمل', () {
      var plan = fresh();
      for (var d = 0; d < 4; d++) {
        plan = plan.completeSabaq(day(d), ReviewOutcome.mastered);
      }
      plan = plan.completeSabaq(day(4), ReviewOutcome.struggled);
      for (var d = 5; d < 9; d++) {
        plan = plan.completeSabaq(day(d), ReviewOutcome.mastered);
      }
      expect(plan.adaptive.level, 0);
    });
  });

  group('الإيقاف اليدوي وأيام الراحة', () {
    test('الإيقاف يعيد الحمل لاختيار المستخدم ويوقف التعديلات', () {
      var plan = lightenedPlan().withAdaptiveEnabled(false);
      expect(plan.sabaqLoadFactor, 1);
      expect(plan.effectiveSabqiDays, 7);
      expect(plan.effectiveManzilCycleDays, 7);
      expect(plan.tasksFor(day(2)).sabaq!.ayahCount, 10);
      expect(plan.memorizedAyahs, 20);

      // تعثر لاحق لا يحرّك المستوى ما دام التكييف متوقفًا.
      plan = plan.completeSabaq(day(2), ReviewOutcome.struggled);
      plan = plan.completeSabaq(day(3), ReviewOutcome.struggled);
      expect(plan.adaptive.level, -1);

      // إعادة التفعيل تستأنف المستوى المحفوظ.
      plan = plan.withAdaptiveEnabled(true);
      expect(plan.sabaqLoadFactor, closeTo(0.8, 1e-9));
    });

    test('يوم الراحة بلا مهام، لا يكسر السلسلة، ولا يفقد تقدمًا', () {
      var plan = fresh()
          .completeSabaq(day0, ReviewOutcome.passed)
          .completeSabaq(day(1), ReviewOutcome.passed);
      final nextStart = plan.tasksFor(day(2)).sabaq!.startGlobal;
      plan = plan.withRestDay(day(2), rest: true);

      final rest = plan.tasksFor(day(2));
      expect(rest.isRestDay, isTrue);
      expect(rest.all, isEmpty);
      // إنجاز سبق في يوم الراحة بلا أثر؛ الراحة تبقى راحة.
      expect(
        identical(plan.completeSabaq(day(2), ReviewOutcome.passed), plan),
        isTrue,
      );
      // السلسلة تجسر الراحة ولا تنكسر بها.
      expect(plan.streakDays(day(2)), 2);
      expect(plan.streakDays(day(3)), 2);
      // تذكير المراجعة صامت في يوم الراحة.
      expect(reviewDueCount(plan, day(2)), 0);
      // الاستئناف من الموضع نفسه، والتقدم كما هو.
      expect(plan.tasksFor(day(3)).sabaq!.startGlobal, nextStart);
      expect(plan.memorizedAyahs, 20);

      // إلغاء الراحة يعيد مهام اليوم.
      plan = plan.withRestDay(day(2), rest: false);
      expect(plan.tasksFor(day(2)).isRestDay, isFalse);
      expect(plan.tasksFor(day(2)).sabaq, isNotNull);
    });
  });

  group('الحفظ المحلي', () {
    test('حالة التكييف والراحة تُحفظ وتُستعاد مع الخطة', () {
      final plan = lightenedPlan()
          .withRestDay(day(5), rest: true)
          .withAdaptiveEnabled(false);
      final restored = HifzPlan.decode(index, plan.encode());
      expect(restored, isNotNull);
      expect(restored!.adaptive, plan.adaptive);
      expect(restored.memorizedAyahs, plan.memorizedAyahs);
      expect(restored.tasksFor(day(5)).isRestDay, isTrue);
    });

    test('نسخة قديمة بلا حالة تكييف تُقرأ بالافتراضي', () {
      final json = fresh().toJson()..remove('adaptive');
      final restored = HifzPlan.fromJson(index, json);
      expect(restored, isNotNull);
      expect(restored!.adaptive.enabled, isTrue);
      expect(restored.adaptive.level, 0);
    });

    test('حالة تكييف تالفة تُرفض ولا تُبنى عليها خطة', () {
      final json = fresh().toJson();
      (json['adaptive'] as Map<String, dynamic>)['level'] = 9;
      expect(HifzPlan.fromJson(index, json), isNull);
    });
  });

  group('الواجهة', () {
    Future<void> pumpPage(
      WidgetTester tester,
      HifzPlan plan, {
      AppLanguage language = AppLanguage.ar,
      ValueChanged<HifzPlan>? onChanged,
    }) {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      return tester.pumpWidget(
        AppLanguageScope(
          language: language,
          child: MaterialApp(
            home: Scaffold(
              body: HifzTodayPage(
                data: data,
                plan: plan,
                today: day(2),
                onPlanChanged: onChanged,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('شرح رحيم لسبب التخفيف ومفتاح إيقاف يدوي', (tester) async {
      HifzPlan? changed;
      await pumpPage(tester, lightenedPlan(), onChanged: (p) => changed = p);
      expect(find.text('خطة متكيفة برفق'), findsOneWidget);
      expect(find.textContaining('خففنا مقدار السبق'), findsOneWidget);
      expect(find.textContaining('٨٠٪'), findsOneWidget);

      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(changed, isNotNull);
      expect(changed!.adaptive.enabled, isFalse);
      expect(find.textContaining('التكييف متوقف باختيارك'), findsOneWidget);
    });

    testWidgets('زر يوم الراحة يخفي المهام بلا لوم', (tester) async {
      HifzPlan? changed;
      await pumpPage(tester, fresh(), onChanged: (p) => changed = p);
      await tester.tap(find.text('اجعل اليوم يوم راحة'));
      await tester.pump();
      expect(changed!.isRestDay(day(2)), isTrue);
      expect(find.text('يوم راحة'), findsOneWidget);
      expect(find.textContaining('بلا لوم'), findsOneWidget);
      expect(find.text('السبق'), findsNothing);
    });

    testWidgets('الشرح بالإنجليزية بمصطلحات القاموس', (tester) async {
      await pumpPage(tester, lightenedPlan(), language: AppLanguage.en);
      expect(find.text('Gently adaptive plan'), findsOneWidget);
      expect(find.textContaining('sabaq amount is lighter'), findsOneWidget);
      expect(find.textContaining('80%'), findsOneWidget);
    });
  });
}
