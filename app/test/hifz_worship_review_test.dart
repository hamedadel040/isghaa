// مراجعة حفظ/مراجعة/عبادة: صمت يوم الراحة عند التسليم، حرّاس
// انزياح الساعة للخلف، ودلالات وصولية لخطوات الإعداد والأذكار،
// وسباق حفظ الورد. اختبارات خفيفة حتمية بلا منصة.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/wird.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late WirdMushafIndex index;
  final jan1 = DateTime(2026, 1, 1);
  DateTime jan(int day, [int hour = 0]) => DateTime(2026, 1, day, hour);

  setUpAll(() async {
    data = await QuranData.load();
    index = WirdMushafIndex.fromData(data);
  });

  HifzPlan planDueJan2() => HifzPlan.create(
    index: index,
    settings: HifzSettings(amountPerDay: 10),
    startDate: jan1,
  ).completeSabaq(jan1, ReviewOutcome.passed);

  test('تذكير مراجعة رحّله الهدوء لصباح يوم راحة لا يصل فيه', () {
    // استحقاق ٢ يناير، وقت التذكير ٢٣:٠٠ داخل الهدوء فيُرحَّل
    // لصباح ٣ يناير، وهو يوم راحة: لا تسليم فيه. سبب ٣ يناير
    // نفسه صامت (راحة)، وسبب ٤ يناير يصل مساءه إن بقي الاستحقاق.
    final plan = planDueJan2().withRestDay(jan(3), rest: true);
    final planned = planSmartReminders(
      settings: SmartReminderSettings(
        enabled: true,
        wirdBehindEnabled: false,
        hour: 23,
      ),
      now: jan(2, 12),
      hifzPlan: plan,
    );
    expect(
      planned.where((c) => c.deliverAt.day == 3),
      isEmpty,
      reason: 'يوم الراحة صامت عند التسليم لا عند السبب فقط',
    );
    expect(planned, isNotEmpty);
    expect(planned.first.deliverAt, DateTime(2026, 1, 5, 7));
  });

  test('سبق مؤرخ قبل سبق موجود أو قبل بدء الخطة بلا أثر', () {
    final plan = planDueJan2(); // سبق ١ يناير منجز.
    // ساعة رجعت ليوم قبل بدء الخطة.
    expect(
      identical(
        plan.completeSabaq(DateTime(2025, 12, 31), ReviewOutcome.passed),
        plan,
      ),
      isTrue,
    );
    // سبق الغد منجز ثم رجعت الساعة لليوم: لا سبق ثانٍ مؤرخ قبله.
    final twoDays = plan.completeSabaq(jan(2), ReviewOutcome.passed);
    expect(twoDays.chunks, hasLength(2));
    final backdated = HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 10),
      startDate: jan1,
    ).completeSabaq(jan(3), ReviewOutcome.passed);
    expect(
      identical(
        backdated.completeSabaq(jan(2), ReviewOutcome.passed),
        backdated,
      ),
      isTrue,
    );
    // واليوم التالي الطبيعي يعمل كما كان.
    expect(
      twoDays.completeSabaq(jan(3), ReviewOutcome.passed).chunks,
      hasLength(3),
    );
  });

  test('تقييم مؤرخ قبل آخر مراجعة بلا أثر ولا يقصّر الفاصل', () {
    var plan = planDueJan2();
    plan = plan.gradeChunk(0, ReviewOutcome.passed, jan(5));
    final interval = plan.chunks.single.intervalDays;
    final backdated = plan.gradeChunk(0, ReviewOutcome.struggled, jan(3));
    expect(identical(backdated, plan), isTrue);
    expect(backdated.chunks.single.intervalDays, interval);
  });

  test('إشارة AI قبل بدء الخطة لا تصوّت على حملها', () {
    final plan = planDueJan2();
    final updated = plan.recordAiSignal(
      HifzAiSignal(
        date: DateTime(2025, 12, 31),
        outcome: ReviewOutcome.struggled,
        jobId: 'job-before-plan',
      ),
    );
    expect(identical(updated, plan), isTrue);
    expect(updated.aiSignals, isEmpty);
  });

  testWidgets('خطوتا السبقي والمنزل بتسمية حقل مميزة لقارئ الشاشة', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HifzTodayPage(data: data, today: jan1),
        ),
      ),
    );
    await tester.ensureVisible(find.text('خيارات متقدمة'));
    await tester.tap(find.text('خيارات متقدمة'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('أيام السبقي.*إنقاص')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('دورة المنزل.*زيادة')), findsOneWidget);
    // التخلص داخل جسم الاختبار: addTearDown يعمل بعد تحقق
    // الإطار من المقابض فيفشل الاختبار رغم سلامة الواجهة.
    semantics.dispose();
  });

  testWidgets('الذكر الحالي مختار دلاليًا في قائمة الأذكار', (tester) async {
    const adhkar = AdhkarData(
      categories: [
        AdhkarCategory(
          id: 'morning',
          title: 'أذكار الصباح',
          items: [
            Dhikr(id: 'a', text: 'ذكر أول', repeat: 1),
            Dhikr(id: 'b', text: 'ذكر ثانٍ', repeat: 2),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdhkarView(data: adhkar, store: MemoryAdhkarProgressStore()),
        ),
      ),
    );
    await tester.pump();
    final tiles = tester.widgetList<ListTile>(find.byType(ListTile)).toList();
    expect(tiles, hasLength(2));
    expect(tiles[0].selected, isTrue);
    expect(tiles[1].selected, isFalse);
  });

  testWidgets('إعادة جدولة الورد أثناء حفظ إنجاز لا تدهسه', (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final plan = WirdPlan.byDuration(index: index, days: 30, startDate: jan1);
    final saveGate = Completer<void>();
    final saved = <WirdPlan>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WirdPage(
            data: data,
            plan: plan,
            today: jan(5),
            onPlanChanged: (p) {
              saved.add(p);
              return saveGate.future;
            },
          ),
        ),
      ),
    );
    // متأخر عن الجدول: زر إعادة التوزيع ظاهر.
    await tester.tap(find.text('أنجزت ورد اليوم'));
    await tester.pump();
    expect(saved, hasLength(1));
    expect(saved.single.completedDays, 1);
    // أثناء الحفظ الزر معطّل، والضغط لا يولّد حفظًا ثانيًا مدهوسًا.
    final redistribute = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'توزيع المتبقي على الأيام المتبقية'),
    );
    expect(redistribute.onPressed, isNull);
    await tester.tap(find.text('توزيع المتبقي على الأيام المتبقية'));
    await tester.pump();
    expect(saved, hasLength(1));
    saveGate.complete();
    await tester.pump();
  });
}
