// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة حزمة ad: مصحف/تسميع/حفظ — سباقات حفظ واستئناف،
// حالة قديمة خلف التبويبات، ووصولية خطوات/أزرار.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/mushaf_pages.dart';
import 'package:muaalem_app/mutashabihat.dart';
import 'package:muaalem_app/onboarding.dart' show kHifzPlanKey;
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tasmee_hiding.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// مخزن لقطة أول حفظ فيه معلّق حتى يحرره الاختبار: يحاكي
/// حفظًا بطيئًا يهبط بعد حفظات أحدث ومسح الإنهاء.
class _GatedSessionStore implements TasmeeSessionStore {
  final Completer<void> gate = Completer<void>();
  TasmeeSessionSnapshot? stored;
  int saves = 0;

  @override
  Future<TasmeeSessionSnapshot?> load() async => null;

  @override
  Future<void> save(TasmeeSessionSnapshot snapshot) async {
    saves++;
    if (saves == 1) await gate.future;
    stored = snapshot;
  }

  @override
  Future<void> clear() async => stored = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late WirdMushafIndex index;

  setUpAll(() async {
    data = await QuranData.load();
    index = WirdMushafIndex.fromData(data);
    // تسخين كاش المتشابهات حتى لا يعتمد اختبار الواجهة على
    // isolate خلفي داخل زمن وهمي.
    await MutashabihatIndex.load();
  });

  setUp(() {
    LocalStateController.instance.resetForTesting();
  });

  Widget progressHarness({required bool visible}) => MaterialApp(
    home: Scaffold(
      body: TickerMode(
        enabled: visible,
        child: const ProgressPage(palette: Palette.dawn),
      ),
    ),
  );

  test('ضمّ المحفوظ بساعة قبل بدء الخطة لا يولّد استحقاقًا فائتًا', () {
    final start = DateTime(2026, 1, 10);
    final plan = HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 5),
      startDate: start,
    );
    final absorbed = plan.absorbMemorized({
      for (var ayah = 1; ayah <= 5; ayah++) AyahPosition(surah: 1, ayah: ayah),
    }, on: DateTime(2026, 1, 1));
    expect(absorbed.chunks, hasLength(1));
    // مؤرّخ بيوم البدء: استحقاقه بعد دورة كاملة منه، لا قبله.
    expect(absorbed.chunks.single.dueOn, DateTime.utc(2026, 1, 17));
    expect(
      absorbed.chunks.single.learnedOn,
      DateTime.utc(2026, 1, 2),
      reason: 'سبقي ٧ أيام قبل يوم البدء لا قبل يوم الساعة الراجعة',
    );
  });

  test('تحميلا متشابهات متزامنان يشاركان نسخة واحدة', () async {
    MutashabihatIndex.releaseCache();
    final results = await Future.wait([
      MutashabihatIndex.loadInBackground(),
      MutashabihatIndex.load(),
    ]);
    expect(identical(results[0], results[1]), isTrue);
  });

  testWidgets('حفظ لقطة معلّق لا يُبعث جلسة منتهية بعد مسحها', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _GatedSessionStore();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TasmeeSessionView(
            data: data,
            sessionStore: store,
            hidingStore: MemoryTasmeeHidingStore(),
            devTunnelEnabled: false,
            initialSurahNumber: 112,
            initialFromAyah: 1,
            initialToAyah: 2,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
    await tester.pump();
    // تقييم يولّد حفظًا ثانيًا، ثم إنهاء يمسح اللقطة، وكل ذلك
    // والحفظ الأول ما زال معلّقًا.
    await tester.tap(find.byKey(const ValueKey('tasmeeMarkCompleted')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tasmeeFinishSession')));
    await tester.pump();
    store.gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      store.stored,
      isNull,
      reason: 'الحفظ المعلّق يهبط قبل المسح بترتيبه، لا بعده فيُبعث الجلسة',
    );
  });

  testWidgets('قسم الحفظ يعيد قراءة خطة تغيّرت خلفه عند العودة للظهور', (
    tester,
  ) async {
    final today = DateTime.now();
    HifzPlan planWith(int amount) => HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: amount),
      startDate: today,
    ).completeSabaq(today, ReviewOutcome.passed);
    SharedPreferences.setMockInitialValues({
      kHifzPlanKey: planWith(5).encode(),
    });
    tester.view.physicalSize = const Size(1000, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(progressHarness(visible: true));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('حفظت ٥ آية'), findsOneWidget);

    // كتابة خلف القسم كما تفعل إشارة AI من تبويب التسميع.
    await tester.pumpWidget(progressHarness(visible: false));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kHifzPlanKey, planWith(10).encode());
    await tester.pumpWidget(progressHarness(visible: true));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.textContaining('حفظت ١٠ آية'),
      findsOneWidget,
      reason: 'العودة للظهور تعرض الخطة المحفوظة الحالية لا نسخة الذاكرة',
    );
  });

  testWidgets('متشابهات موضع قديم تُصفَّر عند تغيّر آخر موضع', (tester) async {
    SharedPreferences.setMockInitialValues({
      'isghaa.local_state.v1': LocalState(
        lastPosition: const AyahPosition(surah: 1, ayah: 1),
      ).encode(),
    });
    tester.view.physicalSize = const Size(1000, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(progressHarness(visible: true));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('اعرض المتشابهات'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('متشابهات سورة ١ آية ١'), findsOneWidget);

    await tester.pumpWidget(progressHarness(visible: false));
    await tester.runAsync(
      () => LocalStateController.instance.setLastPosition(
        const AyahPosition(surah: 2, ayah: 255),
      ),
    );
    await tester.pumpWidget(progressHarness(visible: true));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.text('اعرض المتشابهات'),
      findsOneWidget,
      reason: 'نتائج الموضع القديم لا تبقى منسوبة لآخر موضع جديد',
    );
    await tester.tap(find.text('اعرض المتشابهات'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('متشابهات سورة ٢ آية ٢٥٥'), findsOneWidget);
  });

  testWidgets('إجراءات آية قارئ السورة تسمّي السورة والآية', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: SurahReaderPage(
          palette: Palette.dawn,
          data: data,
          surah: data.surah(112),
        ),
      ),
    );
    await tester.pump();
    // لا أيقونات بجانب الآيات في الصفحة المتصلة؛ الإجراءات في
    // ورقة سفلية تفتح بضغط الآية وتسمّي موضعها.
    final textRect = tester.getRect(find.byType(ContinuousAyahText).first);
    await tester.tapAt(textRect.topRight + const Offset(-24, 24));
    await tester.pumpAndSettle();
    expect(find.textContaining('الإخلاص'), findsWidgets);
    expect(find.byKey(const ValueKey('ayah-action-bookmark')), findsOneWidget);
    expect(find.byKey(const ValueKey('ayah-action-memorized')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('تصحيح رقم الصفحة يزيل رسالة رفض القفزة', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: MushafPageReaderPage(data: data, initialPage: 1)),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('mushaf-jump-page')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '9999');
    await tester.tap(find.text('افتح'));
    await tester.pump();
    expect(find.textContaining('أدخل رقم صفحة بين'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '2');
    await tester.pump();
    expect(find.textContaining('أدخل رقم صفحة بين'), findsNothing);
  });

  testWidgets('مقدار الحفظ: قيمة حية وتسميات خطوة صريحة', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HifzTodayPage(data: data)),
      ),
    );
    await tester.pump();
    // زر الزيادة بتسميته، والقيمة منطقة حية تحمل المقدار ووحدته.
    expect(find.bySemanticsLabel('زيادة المقدار'), findsOneWidget);
    final valueNode = tester.getSemantics(find.textContaining('١٠ آيات'));
    expect(valueNode.flagsCollection.isLiveRegion, isTrue);
    handle.dispose();
  });
}
