// الإعداد الاختياري الموسّع: هدف/مستوى/رواية/ورد تُحفظ محليًا
// وتؤثر فعليًا — خطة حفظ بنقطة بداية ومقدار من الاختيار، خطة
// ورد بصفحات مختارة، ورواية افتراضية في التسميع والقراءة
// اليدوية مع بقاء AI لحفص فقط — دون استبدال خطة موجودة ودون
// حجب التطبيق في أي خطوة.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/riwayat_page.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _noop() {}

const _profile = OnboardingProfile(
  goal: OnboardingGoal.juzAmma,
  level: OnboardingLevel.advanced,
  riwaya: OnboardingRiwaya.warsh,
  wird: OnboardingWird.twoPages,
);

Widget _harness(
  Widget child, {
  AppLanguage language = AppLanguage.ar,
  double textScale = 1,
}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: AppLanguageScope(
        language: language,
        child: LocalizedDirectionality(
          language: language,
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late WirdMushafIndex index;
  final day0 = DateTime(2026, 1, 1);

  setUpAll(() async {
    index = WirdMushafIndex.fromData(await QuranData.load());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await LanguageController.instance.setLanguage(AppLanguage.ar);
  });

  group('منطق الاختيارات', () {
    test('حفظ/قراءة JSON، والتالف أو المجهول يرجع null', () {
      expect(OnboardingProfile.decode(_profile.encode()), _profile);
      expect(OnboardingProfile.decode(null), isNull);
      expect(OnboardingProfile.decode(''), isNull);
      expect(OnboardingProfile.decode('ليس json'), isNull);
      expect(
        OnboardingProfile.decode(
          '{"goal":"x","level":"beginner","riwaya":"hafs","wird":"none"}',
        ),
        isNull,
      );
    });

    test('الهدف يضبط البداية والاتجاه، والمستوى المقدار اليومي', () {
      final juz = _profile.hifzSettings!;
      expect(juz.start, const AyahPosition(surah: 78, ayah: 1));
      expect(juz.direction, HifzDirection.forward);
      expect(juz.amountPerDay, 20);

      const nas = OnboardingProfile(
        goal: OnboardingGoal.fullFromNas,
        level: OnboardingLevel.beginner,
        riwaya: OnboardingRiwaya.hafs,
        wird: OnboardingWird.none,
      );
      expect(nas.hifzSettings!.start, const AyahPosition(surah: 114, ayah: 6));
      expect(nas.hifzSettings!.direction, HifzDirection.backward);
      expect(nas.hifzSettings!.amountPerDay, 5);

      const none = OnboardingProfile(
        goal: OnboardingGoal.none,
        level: OnboardingLevel.intermediate,
        riwaya: OnboardingRiwaya.hafs,
        wird: OnboardingWird.none,
      );
      expect(none.hifzSettings, isNull);
    });

    test('خطة الحفظ المنشأة تبدأ سبقها من الهدف وبمقدار المستوى', () {
      final plan = onboardingHifzPlan(
        profile: _profile,
        index: index,
        today: day0,
      )!;
      expect(plan.settings.amountPerDay, 20);
      final sabaq = plan.tasksFor(day0).sabaq!;
      expect(sabaq.start, const AyahPosition(surah: 78, ayah: 1));
      expect(sabaq.ayahCount, 20);
    });

    test('المحفوظ المحلي يُبذر في الخطة المنشأة', () {
      final memorized = {const AyahPosition(surah: 1, ayah: 1)};
      final plan = onboardingHifzPlan(
        profile: _profile,
        index: index,
        memorized: memorized,
        today: day0,
      )!;
      expect(plan.memorizedAyahs, 1);
    });

    test('خطة الورد المنشأة بصفحات الاختيار، و«بلا ورد» بلا خطة', () {
      final plan = onboardingWirdPlan(
        profile: _profile,
        index: index,
        today: day0,
      )!;
      expect(plan.mode, WirdMode.pagesPerDay);
      expect(plan.value, 2);
      expect(plan.totalDays, 302);
      expect(plan.currentDay!.startPage, 1);
      expect(plan.currentDay!.endPage, 2);

      const noWird = OnboardingProfile(
        goal: OnboardingGoal.none,
        level: OnboardingLevel.beginner,
        riwaya: OnboardingRiwaya.hafs,
        wird: OnboardingWird.none,
      );
      expect(onboardingWirdPlan(profile: noWird, index: index), isNull);
      expect(onboardingHifzPlan(profile: noWird, index: index), isNull);
    });

    test('خطة موجودة لا تُستبدل أبدًا', () {
      final existingHifz = HifzPlan.create(
        index: index,
        settings: HifzSettings(amountPerDay: 3),
        startDate: day0,
      );
      expect(
        identical(
          onboardingHifzPlan(
            profile: _profile,
            index: index,
            existing: existingHifz,
          ),
          existingHifz,
        ),
        isTrue,
      );
      final existingWird = WirdPlan.byDuration(
        index: index,
        days: 30,
        startDate: day0,
      );
      expect(
        identical(
          onboardingWirdPlan(
            profile: _profile,
            index: index,
            existing: existingWird,
          ),
          existingWird,
        ),
        isTrue,
      );
    });

    test('الرواية: AI لحفص فقط، والتقابل مع التسميع والقراءة اليدوية', () {
      expect(OnboardingRiwaya.hafs.aiCorrectionAvailable, isTrue);
      for (final riwaya in OnboardingRiwaya.values.skip(1)) {
        expect(riwaya.aiCorrectionAvailable, isFalse);
        expect(riwaya.tasmeeRiwaya.aiCorrectionAvailable, isFalse);
      }
      expect(OnboardingRiwaya.qaloon.tasmeeRiwaya, TasmeeRiwaya.qalun);
      expect(OnboardingRiwaya.doori.tasmeeRiwaya, TasmeeRiwaya.duri);
      expect(OnboardingRiwaya.hafs.manualRiwaya, isNull);
      expect(OnboardingRiwaya.warsh.manualRiwaya, Riwaya.warsh);
      expect(OnboardingRiwaya.qaloon.manualRiwaya, Riwaya.qaloon);
      expect(OnboardingRiwaya.doori.manualRiwaya, Riwaya.doori);
    });

    test('مفتاح الاختيارات مسجّل في سجل البيانات ويدخل النسخة', () {
      final item = localDataItemForKey(kOnboardingProfileKey);
      expect(item, isNotNull);
      expect(item!.inBackup, isTrue);
      expect(item.valueKind, LocalDataValueKind.jsonString);
      expect(localDataItemForKey(kOnboardingSeenKey), isNotNull);
    });

    test('التطبيق الفعلي يحفظ الخطتين، وإعادة التطبيق لا تستبدلهما', () async {
      final first = await applyOnboardingProfile(_profile, today: day0);
      expect(first.hifzCreated, isTrue);
      expect(first.wirdCreated, isTrue);
      expect(first.keptAnyExisting, isFalse);

      final prefs = await SharedPreferences.getInstance();
      final hifz = HifzPlan.decode(index, prefs.getString(kHifzPlanKey))!;
      expect(hifz.settings.start, const AyahPosition(surah: 78, ayah: 1));
      expect(hifz.settings.amountPerDay, 20);
      final wird = WirdPlan.decode(prefs.getString(kWirdPlanKey))!;
      expect(wird.value, 2);

      const other = OnboardingProfile(
        goal: OnboardingGoal.fullFromFatiha,
        level: OnboardingLevel.beginner,
        riwaya: OnboardingRiwaya.hafs,
        wird: OnboardingWird.fivePages,
      );
      final second = await applyOnboardingProfile(other, today: day0);
      expect(second.hifzCreated, isFalse);
      expect(second.wirdCreated, isFalse);
      expect(second.hifzKeptExisting, isTrue);
      expect(second.wirdKeptExisting, isTrue);
      final kept = HifzPlan.decode(index, prefs.getString(kHifzPlanKey))!;
      expect(kept.settings.amountPerDay, 20);
      expect(WirdPlan.decode(prefs.getString(kWirdPlanKey))!.value, 2);
    });
  });

  group('واجهة التدفق', () {
    testWidgets('تدفق كامل عربي RTL: اختيارات تُحفظ وتُطبّق ويظهر ملخص', (
      tester,
    ) async {
      final store = MemoryOnboardingStore();
      OnboardingProfile? applied;
      await tester.pumpWidget(
        _harness(
          OnboardingCard(
            onStartTasmee: _noop,
            store: store,
            applyProfile: (profile) async {
              applied = profile;
              return const OnboardingApplyResult(
                hifzCreated: true,
                hifzKeptExisting: false,
                wirdCreated: true,
                wirdKeptExisting: false,
              );
            },
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        Directionality.of(
          tester.element(find.byKey(const ValueKey('onboardingCard'))),
        ),
        TextDirection.rtl,
      );

      await tester.tap(find.byKey(const ValueKey('onboardingSetup')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('خطوة ١ من ٤'), findsOneWidget);
      // سؤال واحد في الشاشة: الهدف وحده، بلا مستوى معه.
      expect(find.text('هدف الحفظ'), findsOneWidget);
      expect(find.text('مستواك ووقتك اليومي'), findsNothing);
      expect(find.byKey(const ValueKey('onboardingProgress')), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('onboardingGoal-fullFromFatiha')),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.ensureVisible(find.byKey(const ValueKey('onboardingNext')));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('خطوة ٢ من ٤'), findsOneWidget);
      expect(find.text('مستواك ووقتك اليومي'), findsOneWidget);
      expect(find.text('هدف الحفظ'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('onboardingLevel-intermediate')),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.ensureVisible(find.byKey(const ValueKey('onboardingNext')));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('خطوة ٣ من ٤'), findsOneWidget);
      expect(find.textContaining('التصحيح الذكي لحفص فقط'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('onboardingRiwaya-warsh')));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.ensureVisible(find.byKey(const ValueKey('onboardingNext')));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('خطوة ٤ من ٤'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('onboardingWird-twoPages')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('خطتك جاهزة'), findsOneWidget);
      expect(store.seen, isTrue);
      expect(
        store.profile,
        const OnboardingProfile(
          goal: OnboardingGoal.fullFromFatiha,
          level: OnboardingLevel.intermediate,
          riwaya: OnboardingRiwaya.warsh,
          wird: OnboardingWird.twoPages,
        ),
      );
      expect(applied, store.profile);

      await tester.tap(find.byKey(const ValueKey('onboardingDoneClose')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('onboardingCard')), findsNothing);
    });

    testWidgets('تخطي الإعداد من المنتصف: لا اختيارات محفوظة ولا بطاقة بعدها', (
      tester,
    ) async {
      final store = MemoryOnboardingStore();
      await tester.pumpWidget(
        _harness(OnboardingCard(onStartTasmee: _noop, store: store)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('onboardingSetup')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('onboardingSkipSetup')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('onboardingCard')), findsNothing);
      expect(store.seen, isTrue);
      expect(store.profile, isNull);
    });

    testWidgets('فشل إنشاء الخطط يُعلن في الملخص ولا يدّعي خطة جاهزة', (
      tester,
    ) async {
      final store = MemoryOnboardingStore();
      await tester.pumpWidget(
        _harness(
          OnboardingCard(
            onStartTasmee: _noop,
            store: store,
            applyProfile: (_) async => throw StateError('boom'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('onboardingSetup')));
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 4; i++) {
        await tester.ensureVisible(
          find.byKey(const ValueKey('onboardingNext')),
        );
        await tester.tap(find.byKey(const ValueKey('onboardingNext')));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('خطتك جاهزة'), findsNothing);
      expect(find.text('حُفظت اختياراتك'), findsOneWidget);
      expect(find.textContaining('تعذّر إنشاء الخطط الآن'), findsOneWidget);
      // الاختيارات نفسها حُفظت، فتُنشأ الخطط عند فتح قسميها.
      expect(store.profile, isNotNull);
    });

    testWidgets('بلا خطة حفظ ولا ورد: الملخص لا يدّعي خطة جاهزة', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          OnboardingCard(
            onStartTasmee: _noop,
            store: MemoryOnboardingStore(),
            applyProfile: (_) async => const OnboardingApplyResult(
              hifzCreated: false,
              hifzKeptExisting: false,
              wirdCreated: false,
              wirdKeptExisting: false,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('onboardingSetup')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('onboardingGoal-none')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.ensureVisible(find.byKey(const ValueKey('onboardingNext')));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));
      // «بلا خطة» يتجاوز سؤال المستوى: الرواية خطوة ٢ من ٣.
      expect(find.textContaining('خطوة ٢ من ٣'), findsOneWidget);
      expect(find.text('مستواك ووقتك اليومي'), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('onboardingNext')));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('onboardingWird-none')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.ensureVisible(find.byKey(const ValueKey('onboardingNext')));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('خطتك جاهزة'), findsNothing);
      expect(find.text('حُفظت اختياراتك'), findsOneWidget);
    });

    testWidgets('سؤال واحد كل خطوة، والتخطي ظاهر، والرجوع يعمل', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          OnboardingCard(onStartTasmee: _noop, store: MemoryOnboardingStore()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('onboardingSetup')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('هدف الحفظ'), findsOneWidget);
      expect(find.text('مستواك ووقتك اليومي'), findsNothing);
      expect(find.byKey(const ValueKey('onboardingSkipSetup')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('onboardingNext')));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('مستواك ووقتك اليومي'), findsOneWidget);
      expect(find.text('هدف الحفظ'), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('onboardingBack')));
      await tester.tap(find.byKey(const ValueKey('onboardingBack')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('هدف الحفظ'), findsOneWidget);
    });

    testWidgets('التدفق بالإنجليزية LTR', (tester) async {
      await tester.pumpWidget(
        _harness(
          OnboardingCard(onStartTasmee: _noop, store: MemoryOnboardingStore()),
          language: AppLanguage.en,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('onboardingSetup')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Memorization goal'), findsOneWidget);
      expect(find.textContaining('Step 1 of 4'), findsOneWidget);
      expect(
        Directionality.of(find.text('Memorization goal').evaluate().single),
        TextDirection.ltr,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('onboardingNext')));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Step 2 of 4'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('onboardingNext')));
      await tester.tap(find.byKey(const ValueKey('onboardingNext')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('AI correction is Hafs-only'), findsWidgets);
    });

    testWidgets('خطوة الهدف على هاتف ضيق بخط 200% بلا فيض', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _harness(
          OnboardingCard(onStartTasmee: _noop, store: MemoryOnboardingStore()),
          textScale: 2,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.byKey(const ValueKey('onboardingSetup')));
      await tester.tap(find.byKey(const ValueKey('onboardingSetup')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('onboardingCard')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('تكامل التطبيق', () {
    Future<void> pumpApp(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MuaalemApp());
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> tapKey(WidgetTester tester, String key) async {
      final finder = find.byKey(ValueKey(key));
      await tester.ensureVisible(finder);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(finder);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('إنهاء الإعداد ينشئ الخطتين فعلًا ويضبط رواية التسميع', (
      tester,
    ) async {
      await LanguageController.instance.setLanguage(AppLanguage.ar);
      await pumpApp(tester);
      expect(find.byKey(const ValueKey('onboardingCard')), findsOneWidget);
      // لا حجب: التنقل حاضر أثناء الإعداد.
      expect(find.text('التسميع'), findsOneWidget);

      await tapKey(tester, 'onboardingSetup');
      await tapKey(tester, 'onboardingGoal-juzAmma');
      await tapKey(tester, 'onboardingNext');
      await tapKey(tester, 'onboardingLevel-advanced');
      await tapKey(tester, 'onboardingNext');
      await tapKey(tester, 'onboardingRiwaya-warsh');
      await tapKey(tester, 'onboardingNext');
      await tapKey(tester, 'onboardingWird-twoPages');
      await tapKey(tester, 'onboardingNext');
      expect(find.text('خطتك جاهزة'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(
        OnboardingProfile.decode(prefs.getString(kOnboardingProfileKey)),
        _profile,
      );
      final hifz = HifzPlan.decode(index, prefs.getString(kHifzPlanKey))!;
      expect(hifz.settings.start, const AyahPosition(surah: 78, ayah: 1));
      expect(hifz.settings.amountPerDay, 20);
      expect(WirdPlan.decode(prefs.getString(kWirdPlanKey))!.value, 2);

      // بدء التسميع من الملخص: الرواية الافتراضية ورش، وAI معطّل
      // لها مع بقاء التسميع اليدوي.
      await tapKey(tester, 'onboardingDoneStart');
      for (var i = 0; i < 20 && find.text('ورش').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      final warshChip = tester.widget<ChoiceChip>(
        find.ancestor(of: find.text('ورش'), matching: find.byType(ChoiceChip)),
      );
      expect(warshChip.selected, isTrue);
      expect(
        find.textContaining('التصحيح الذكي غير متاح لرواية ورش'),
        findsOneWidget,
      );
    });

    testWidgets('صفحة الروايات تبدأ برواية الإعداد المحفوظة', (tester) async {
      SharedPreferences.setMockInitialValues({
        kOnboardingProfileKey: const OnboardingProfile(
          goal: OnboardingGoal.none,
          level: OnboardingLevel.beginner,
          riwaya: OnboardingRiwaya.qaloon,
          wird: OnboardingWird.none,
        ).encode(),
      });
      await tester.pumpWidget(const MaterialApp(home: RiwayatPage()));
      // تحميل نص الرواية من asset حقيقي: نمنحه وقتًا فعليًا بدل
      // pumpAndSettle الذي يعلق على مؤشر التحميل.
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        final chip = find.ancestor(
          of: find.text('قالون عن نافع'),
          matching: find.byType(ChoiceChip),
        );
        if (chip.evaluate().isNotEmpty &&
            tester.widget<ChoiceChip>(chip).selected) {
          break;
        }
      }
      final qaloonChip = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('قالون عن نافع'),
          matching: find.byType(ChoiceChip),
        ),
      );
      expect(qaloonChip.selected, isTrue);
    });
  });
}
