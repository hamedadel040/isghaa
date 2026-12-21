// حزمة bl: ربط مصادر الإحصاءات (تسميع/اختبارات/أذكار/ورد)
// بلا عدّ مزدوج. بيانات تركيبية فقط.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/plan_stats_sync.dart';
import 'package:muaalem_app/stats.dart';
import 'package:muaalem_app/stats_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

final today = DateTime.utc(2026, 12, 21);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('اختبارات مشتقة من سجل النتائج', () {
    test('جلسة لكل سجل بتاريخها، والتالف يُتخطى وحده', () {
      final raw = jsonEncode({
        'v': 1,
        'records': [
          {
            'finishedAt': '2026-12-21T10:00:00',
            'difficulty': 'medium',
            'questionCount': 10,
            'correctCount': 7,
            'score': 140,
            'maxScore': 200,
            'durationSeconds': 130,
          },
          {
            'finishedAt': '2026-12-20T09:00:00',
            'difficulty': 'easy',
            'questionCount': 5,
            'correctCount': 5,
            'score': 50,
            'maxScore': 50,
          },
          // مستحيل: صواب أكثر من الأسئلة.
          {
            'finishedAt': '2026-12-21T11:00:00',
            'questionCount': 5,
            'correctCount': 9,
          },
          'تالف',
        ],
      });
      final events = statsEventsFromQuizHistoryJson(raw);
      expect(events, hasLength(2));
      expect(events.first.kind, StatsKind.quiz);
      expect(events.first.date, today);
      expect(events.first.count, 1);
      expect(events.first.items, 10);
      expect(events.first.correct, 7);
      expect(events.first.minutes, 2);
      expect(statsEventsFromQuizHistoryJson(null), isEmpty);
      expect(statsEventsFromQuizHistoryJson('ليس json'), isEmpty);
      expect(statsEventsFromQuizHistoryJson('{"v":2,"records":[]}'), isEmpty);
    });

    test('loadLocalStatsData يضم الاختبارات بلا تسجيل ثانٍ في السجل', () async {
      SharedPreferences.setMockInitialValues({
        statsQuizHistoryPrefsKey: jsonEncode({
          'v': 1,
          'records': [
            {
              'finishedAt': '2026-12-21T10:00:00',
              'questionCount': 10,
              'correctCount': 8,
            },
          ],
        }),
      });
      final logStore = MemoryStatsLogStore();
      final data = await loadLocalStatsData(statsLogStore: logStore);
      final report = buildStatsReport(
        data.events,
        period: StatsPeriod.week,
        today: today,
      );
      expect(report.totals.quizzes, 1);
      expect(report.totals.quizQuestions, 10);
      expect(report.totals.quizCorrect, 8);
      // الاشتقاق لا يكتب في سجل النشاط: مصدر واحد للحقيقة.
      expect((await logStore.load()).entries, isEmpty);
    });
  });

  group('أذكار: حدث يوم واحد يزيد', () {
    test(
      'زيادات اليوم نفسه تندمج، ويوم آخر حدث جديد، والصفر لا يكتب',
      () async {
        final store = MemoryStatsLogStore();
        await incrementDailyStatsEvent(
          date: today,
          kind: StatsKind.adhkar,
          items: 1,
          store: store,
        );
        await incrementDailyStatsEvent(
          date: today,
          kind: StatsKind.adhkar,
          items: 1,
          count: 1,
          store: store,
        );
        await incrementDailyStatsEvent(
          date: today.subtract(const Duration(days: 1)),
          kind: StatsKind.adhkar,
          items: 5,
          store: store,
        );
        final saves = store.saveCount;
        await incrementDailyStatsEvent(
          date: today,
          kind: StatsKind.adhkar,
          store: store,
        );
        expect(store.saveCount, saves);
        final entries = (await store.load()).entries;
        expect(entries, hasLength(2));
        final todayEvent = entries.singleWhere((e) => e.date == today);
        expect(todayEvent.items, 2);
        expect(todayEvent.count, 1);
      },
    );

    testWidgets('ضغطات العدّاد تُحسب، والقفز والتصفير لا يُحسبان', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const data = AdhkarData(
        categories: [
          AdhkarCategory(
            id: 'synthetic',
            title: 'فئة تجريبية',
            items: [
              Dhikr(id: 'a', text: 'ذكر تجريبي أول', repeat: 2),
              Dhikr(id: 'b', text: 'ذكر تجريبي ثانٍ', repeat: 1),
            ],
          ),
        ],
      );
      final statsStore = MemoryStatsLogStore();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdhkarView(
              data: data,
              store: MemoryAdhkarProgressStore(),
              clock: () => DateTime(2026, 12, 21, 8),
              statsLogStore: statsStore,
            ),
          ),
        ),
      );
      // التسجيل غير متزامن على سلسلة السجل: ضخّات حتى يستقر.
      Future<void> flush() async {
        // سلسلة سجل الإحصاءات العالمية قد تكون بدأت في منطقة
        // زمن حقيقي من اختبار سابق في الملف نفسه، فلا تتقدم
        // بضخّات الزمن الوهمي وحدها.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        for (var i = 0; i < 5; i++) {
          await tester.pump();
        }
      }

      await flush();
      // قفز للذكر الثاني من القائمة: لا تكرار يُحسب.
      await tester.tap(find.text('ذكر تجريبي ثانٍ'));
      await flush();
      expect((await statsStore.load()).entries, isEmpty);
      // تصفير ثم ثلاث ضغطات فعلية حتى إتمام الفئة.
      await tester.tap(find.byIcon(Icons.restart_alt));
      await flush();
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.textContaining('اضغط للتسبيح'));
        await flush();
      }
      var entries = (await statsStore.load()).entries;
      expect(entries, hasLength(1));
      expect(entries.single.kind, StatsKind.adhkar);
      expect(entries.single.items, 3);
      expect(entries.single.count, 1);
      // إعادة من جديد وضغطة: تكرار رابع قيل فعلًا، بلا إتمام ثانٍ.
      await tester.tap(find.byKey(const ValueKey('adhkar-restart-finished')));
      await flush();
      await tester.tap(find.textContaining('اضغط للتسبيح'));
      await flush();
      entries = (await statsStore.load()).entries;
      expect(entries, hasLength(1));
      expect(entries.single.items, 4);
      expect(entries.single.count, 1);
    });
  });

  group('تسميع', () {
    test('جلسة فارغة لا تُسجَّل، والمقيّمة أو الدقيقة تُسجَّل مرة', () {
      expect(
        tasmeeSessionStatsEvent(
          date: today,
          markedAyahs: 0,
          elapsed: const Duration(seconds: 20),
        ),
        isNull,
      );
      final marked = tasmeeSessionStatsEvent(
        date: today,
        markedAyahs: 6,
        elapsed: const Duration(seconds: 90),
      )!;
      expect(marked.kind, StatsKind.session);
      expect(marked.ayahs, 6);
      expect(marked.count, 1);
      expect(marked.minutes, 1);
      final timed = tasmeeSessionStatsEvent(
        date: today,
        markedAyahs: 0,
        elapsed: const Duration(minutes: 3),
      )!;
      expect(timed.count, 1);
      expect(timed.minutes, 3);
    });

    test('آيات الجلسة والاختبار والأذكار لا تدخل مجموع آيات الفترة', () {
      final report = buildStatsReport(
        [
          StatsEvent(
            date: today,
            kind: StatsKind.session,
            ayahs: 20,
            minutes: 5,
          ),
          StatsEvent(
            date: today,
            kind: StatsKind.quiz,
            items: 10,
            correct: 7,
            minutes: 2,
          ),
          StatsEvent(date: today, kind: StatsKind.adhkar, items: 100, count: 2),
          StatsEvent(date: today, kind: StatsKind.wird, ayahs: 30),
        ],
        period: StatsPeriod.week,
        today: today,
      );
      expect(report.totals.totalAyahs, 30);
      expect(report.totals.sessions, 1);
      // دقائق التسميع وحدها، لا مدة الاختبار.
      expect(report.totals.minutes, 5);
      expect(report.totals.quizzes, 1);
      expect(report.totals.quizCorrect, 7);
      expect(report.totals.adhkarRepetitions, 100);
      expect(report.totals.adhkarCategories, 2);
      expect(report.totals.activeDays, 1);
    });
  });

  group('ترميز الحدث والمزامنة', () {
    test('items/correct يدوران في JSON، والقديم بلا الحقلين يُقرأ', () {
      final event = StatsEvent(
        date: today,
        kind: StatsKind.quiz,
        items: 10,
        correct: 7,
      );
      expect(StatsEvent.fromJson(event.toJson()), event);
      final old = StatsEvent.fromJson({
        'date': '2026-12-21',
        'kind': 'wird',
        'ayahs': 30,
        'count': 1,
        'minutes': 0,
      })!;
      expect(old.items, 0);
      expect(old.correct, 0);
      expect(
        StatsEvent.fromJson({
          'date': '2026-12-21',
          'kind': 'quiz',
          'ayahs': 0,
          'count': 1,
          'minutes': 0,
          'items': 5,
          'correct': 9,
        }),
        isNull,
      );
    });

    test('الاختبارات والأذكار لا تدخل لقطة المزامنة وتبقى محفوظة', () {
      final aggregated = SafeStatsSnapshot.aggregate([
        StatsEvent(date: today, kind: StatsKind.wird, ayahs: 30),
        StatsEvent(date: today, kind: StatsKind.adhkar, items: 100, count: 2),
        StatsEvent(date: today, kind: StatsKind.session, ayahs: 6, minutes: 4),
      ], today: today);
      expect(
        aggregated.snapshot.days.values.map((d) => d.kind),
        containsAll([StatsKind.wird, StatsKind.session]),
      );
      expect(
        aggregated.snapshot.days.values.map((d) => d.kind),
        isNot(contains(StatsKind.adhkar)),
      );
      expect(aggregated.preserved.map((e) => e.kind), [StatsKind.adhkar]);
      // صفّ بعيد بنوع محلي يُرفض.
      expect(
        SafeStatsDay.fromJsonStrict({
          'date': '2026-12-21',
          'kind': 'adhkar',
          'ayahs': 0,
          'count': 2,
          'minutes': 0,
        }),
        isNull,
      );
      expect(
        SafeStatsDay.fromJsonStrict({
          'date': '2026-12-21',
          'kind': 'quiz',
          'ayahs': 0,
          'count': 1,
          'minutes': 0,
        }),
        isNull,
      );
    });
  });

  testWidgets('صفحة الإحصاءات تعرض بطاقتي الاختبارات والأذكار', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: StatsPage(
          today: today,
          loader: () async => StatsData(
            events: [
              StatsEvent(
                date: today,
                kind: StatsKind.quiz,
                items: 10,
                correct: 7,
              ),
              StatsEvent(
                date: today,
                kind: StatsKind.adhkar,
                items: 100,
                count: 2,
              ),
              StatsEvent(
                date: today,
                kind: StatsKind.session,
                ayahs: 6,
                minutes: 4,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('اختبارات الفترة'), findsOneWidget);
    expect(find.textContaining('٧ من ١٠'), findsOneWidget);
    expect(find.text('أذكار الفترة'), findsOneWidget);
    expect(find.textContaining('١٠٠ تكرارًا'), findsOneWidget);
  });
}
