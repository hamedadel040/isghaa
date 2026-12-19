import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/wird.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late WirdMushafIndex index;
  final start = DateTime(2026, 1, 1);

  setUpAll(() async {
    data = await QuranData.load();
    index = WirdMushafIndex.fromData(data);
  });

  void expectFullCoverage(WirdPlan plan) {
    expect(plan.days.first.start, const AyahPosition(surah: 1, ayah: 1));
    expect(plan.days.first.startPage, 1);
    expect(plan.days.last.end, const AyahPosition(surah: 114, ayah: 6));
    expect(plan.days.last.endPage, 604);
    var ayahs = 0;
    for (var i = 0; i < plan.days.length; i++) {
      final day = plan.days[i];
      expect(day.dayIndex, i + 1);
      expect(day.start, index.positionAt(day.startGlobal));
      expect(day.end, index.positionAt(day.endGlobal));
      expect(day.startPage, index.pageAt(day.startGlobal));
      expect(day.endPage, index.pageAt(day.endGlobal));
      if (i > 0) {
        // بلا فجوات أو تكرار.
        expect(day.startGlobal, plan.days[i - 1].endGlobal + 1);
      }
      ayahs += day.ayahCount;
    }
    expect(ayahs, 6236);
    expect(plan.totalAyahs, 6236);
  }

  test('index maps global positions, surahs and pages', () {
    expect(index.totalAyahs, 6236);
    expect(index.totalPages, 604);
    expect(index.positionAt(0), const AyahPosition(surah: 1, ayah: 1));
    expect(index.positionAt(6235), const AyahPosition(surah: 114, ayah: 6));
    expect(index.globalOf(const AyahPosition(surah: 2, ayah: 255)), 7 + 254);
    expect(index.pageAt(0), 1);
    expect(index.pageAt(6235), 604);
    expect(index.pageStartGlobal(1), 0);
  });

  test('30-day plan covers 604 pages and 6236 ayahs without gaps', () {
    final plan = WirdPlan.byDuration(index: index, days: 30, startDate: start);
    expect(plan.totalDays, 30);
    expect(plan.mode, WirdMode.durationDays);
    expect(plan.value, 30);
    expect(plan.endDate, DateTime(2026, 1, 30));
    expectFullCoverage(plan);
    // 604 صفحة على 30 يومًا: 20 أو 21 صفحة لليوم، ومجموعها 604.
    var pages = 0;
    for (final day in plan.days) {
      expect(day.pageCount, anyOf(20, 21));
      pages += day.pageCount;
    }
    expect(pages, 604);
  });

  test('pages-per-day plan uses a fixed daily amount', () {
    final plan = WirdPlan.byPagesPerDay(
      index: index,
      pagesPerDay: 20,
      startDate: start,
    );
    expect(plan.totalDays, 31); // 30 يومًا × 20 + 4 صفحات أخيرة
    expect(plan.days.last.pageCount, 4);
    expectFullCoverage(plan);
    var pages = 0;
    for (final day in plan.days) {
      pages += day.pageCount;
    }
    expect(pages, 604);
  });

  test('ayahs-per-day plan uses a fixed daily amount', () {
    final plan = WirdPlan.byAyahsPerDay(
      index: index,
      ayahsPerDay: 100,
      startDate: start,
    );
    expect(plan.totalDays, 63); // 62 × 100 + 36
    expect(plan.days.last.ayahCount, 36);
    for (final day in plan.days.take(62)) {
      expect(day.ayahCount, 100);
    }
    expectFullCoverage(plan);
  });

  test('invalid amounts are rejected', () {
    expect(
      () => WirdPlan.byDuration(index: index, days: 0),
      throwsArgumentError,
    );
    expect(
      () => WirdPlan.byDuration(index: index, days: 6237),
      throwsArgumentError,
    );
    expect(
      () => WirdPlan.byPagesPerDay(index: index, pagesPerDay: 0),
      throwsArgumentError,
    );
    expect(
      () => WirdPlan.byAyahsPerDay(index: index, ayahsPerDay: -5),
      throwsArgumentError,
    );
  });

  test('progress: current, previous, next, fraction, completion', () {
    var plan = WirdPlan.byDuration(index: index, days: 30, startDate: start);
    expect(plan.completedDays, 0);
    expect(plan.remainingDays, 30);
    expect(plan.progressFraction, 0);
    expect(plan.currentDay!.dayIndex, 1);
    expect(plan.previousDay, isNull);
    expect(plan.nextDay!.dayIndex, 2);
    expect(plan.currentPosition, const AyahPosition(surah: 1, ayah: 1));
    expect(plan.upcomingDays.length, 29); // الأيام 2..30

    plan = plan.completeCurrentDay().completeCurrentDay();
    expect(plan.completedDays, 2);
    expect(plan.remainingDays, 28);
    expect(plan.previousDay!.dayIndex, 2);
    expect(plan.currentDay!.dayIndex, 3);
    expect(plan.nextDay!.dayIndex, 4);
    expect(plan.pastDays.length, 2);
    expect(plan.completedAyahs, plan.days[1].endGlobal + 1);
    expect(plan.progressFraction, plan.completedAyahs / 6236);
    expect(plan.progressPercent, (plan.progressFraction * 100).round());

    plan = plan.undoLastCompletion();
    expect(plan.completedDays, 1);

    // إتمام الخطة كلها.
    var done = WirdPlan.byPagesPerDay(
      index: index,
      pagesPerDay: 604,
      startDate: start,
    );
    expect(done.totalDays, 1);
    done = done.completeCurrentDay();
    expect(done.isComplete, isTrue);
    expect(done.currentDay, isNull);
    expect(done.progressFraction, 1);
    expect(done.completeCurrentDay(), done);
  });

  test('daysBehindOn counts missed scheduled days only', () {
    var plan = WirdPlan.byDuration(index: index, days: 30, startDate: start);
    expect(plan.daysBehindOn(start), 0);
    expect(plan.daysBehindOn(DateTime(2026, 1, 5)), 4);
    plan = plan.completeCurrentDay().completeCurrentDay();
    expect(plan.daysBehindOn(DateTime(2026, 1, 5)), 2);
    expect(plan.isBehindOn(DateTime(2026, 1, 5)), isTrue);
    expect(plan.daysBehindOn(DateTime(2026, 3, 1)), 28);
  });

  test('reschedule redistribute keeps the original end date', () {
    var plan = WirdPlan.byDuration(index: index, days: 30, startDate: start);
    for (var i = 0; i < 5; i++) {
      plan = plan.completeCurrentDay();
    }
    final today = DateTime(2026, 1, 10); // اليوم العاشر، أُنجز 5 فقط
    final rescheduled = plan.reschedule(
      index: index,
      strategy: WirdRescheduleStrategy.redistribute,
      today: today,
    );
    expect(rescheduled.completedDays, 5);
    expect(rescheduled.pastDays, plan.pastDays);
    expect(rescheduled.endDate, DateTime(2026, 1, 30));
    expect(rescheduled.remainingDays, 21); // من 10 إلى 30 يناير
    expect(rescheduled.scheduledDateFor(6), today);
    expect(rescheduled.currentDay!.startGlobal, plan.currentDay!.startGlobal);
    expectFullCoverage(rescheduled);
    expect(rescheduled.daysBehindOn(today), 0);
  });

  test('reschedule extend keeps portions and shifts the end date', () {
    var plan = WirdPlan.byDuration(index: index, days: 30, startDate: start);
    for (var i = 0; i < 5; i++) {
      plan = plan.completeCurrentDay();
    }
    final today = DateTime(2026, 1, 10);
    final rescheduled = plan.reschedule(
      index: index,
      strategy: WirdRescheduleStrategy.extend,
      today: today,
    );
    expect(rescheduled.days, plan.days);
    expect(rescheduled.completedDays, 5);
    expect(rescheduled.scheduledDateFor(6), today);
    expect(rescheduled.endDate, DateTime(2026, 2, 3)); // تأخر 4 أيام
    expect(rescheduled.daysBehindOn(today), 0);
  });

  test('reschedule after the end date still covers the remainder', () {
    var plan = WirdPlan.byAyahsPerDay(
      index: index,
      ayahsPerDay: 1000,
      startDate: start,
    );
    plan = plan.completeCurrentDay();
    final today = DateTime(2026, 2, 1); // بعد نهاية الخطة
    final rescheduled = plan.reschedule(
      index: index,
      strategy: WirdRescheduleStrategy.redistribute,
      today: today,
    );
    expect(rescheduled.completedDays, 1);
    expect(rescheduled.scheduledDateFor(2), today);
    expectFullCoverage(rescheduled);
  });

  test('JSON round-trip preserves the whole plan and progress', () {
    var plan = WirdPlan.byPagesPerDay(
      index: index,
      pagesPerDay: 10,
      startDate: start,
    );
    plan = plan.completeCurrentDay().completeCurrentDay().completeCurrentDay();

    final restored = WirdPlan.fromJson(plan.toJson());
    expect(restored, plan);
    expect(restored!.currentDay, plan.currentDay);
    expect(WirdPlan.decode(plan.encode()), plan);

    expect(WirdPlan.decode(null), isNull);
    expect(WirdPlan.decode(''), isNull);
    expect(WirdPlan.decode('not json'), isNull);
    expect(WirdPlan.fromJson({'days': []}), isNull);
    expect(WirdPlan.fromJson('x'), isNull);
  });

  testWidgets('WirdPage shows today wird and completes it via callback', (
    tester,
  ) async {
    final plan = WirdPlan.byDuration(index: index, days: 30, startDate: start);
    WirdPlan? completed;
    WirdPlan? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WirdPage(
            data: data,
            plan: plan,
            today: start,
            onCompleteToday: (p) => completed = p,
            onPlanChanged: (p) => changed = p,
          ),
        ),
      ),
    );

    expect(find.textContaining('ورد اليوم (اليوم 1)'), findsOneWidget);
    expect(find.textContaining('الفاتحة 1'), findsWidgets);
    expect(find.textContaining('من صفحة 1'), findsWidgets);
    expect(find.textContaining('تقدم الختمة: 0%'), findsOneWidget);
    expect(find.textContaining('الورد القادم'), findsOneWidget);

    await tester.tap(find.text('أنجزت ورد اليوم'));
    await tester.pump();

    expect(completed, isNotNull);
    expect(completed!.completedDays, 1);
    expect(changed, completed);
    expect(find.textContaining('الورد السابق'), findsOneWidget);
    expect(find.textContaining('ورد اليوم (اليوم 2)'), findsOneWidget);
  });

  testWidgets('WirdPage setup creates a plan through onPlanChanged', (
    tester,
  ) async {
    WirdPlan? created;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WirdPage(
            data: data,
            today: start,
            onPlanChanged: (p) => created = p,
          ),
        ),
      ),
    );

    expect(find.text('خطة ختمة جديدة'), findsOneWidget);
    await tester.tap(find.text('ابدأ الختمة'));
    await tester.pump();

    expect(created, isNotNull);
    expect(created!.mode, WirdMode.durationDays);
    expect(created!.totalDays, 30);
    expect(find.textContaining('ورد اليوم (اليوم 1)'), findsOneWidget);
  });
}
