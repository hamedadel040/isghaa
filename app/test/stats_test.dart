import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/stats.dart';
import 'package:muaalem_app/stats_page.dart';

final today = DateTime.utc(2026, 12, 19);

StatsEvent event(int daysAgo, StatsKind kind, {int ayahs = 0, int count = 1}) =>
    StatsEvent(
      date: today.subtract(Duration(days: daysAgo)),
      kind: kind,
      ayahs: ayahs,
      count: count,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('buildStatsReport', () {
    test('week: 7 daily buckets, totals, previous-week comparison', () {
      final events = [
        event(0, StatsKind.memorized, ayahs: 10, count: 0),
        event(0, StatsKind.wird, ayahs: 20),
        event(3, StatsKind.review, ayahs: 10),
        event(6, StatsKind.session),
        // Previous week (8..14 days ago).
        event(8, StatsKind.memorized, ayahs: 5, count: 0),
        event(10, StatsKind.wird, ayahs: 10),
        // Outside both windows + future: ignored.
        event(30, StatsKind.memorized, ayahs: 100, count: 0),
        StatsEvent(
          date: today.add(const Duration(days: 1)),
          kind: StatsKind.memorized,
          ayahs: 100,
          count: 0,
        ),
      ];
      final report = buildStatsReport(
        events,
        period: StatsPeriod.week,
        today: today,
      );
      expect(report.buckets.length, 7);
      expect(report.start, today.subtract(const Duration(days: 6)));
      expect(report.end, today);
      expect(report.totals.memorizedAyahs, 10);
      expect(report.totals.wirdAyahs, 20);
      expect(report.totals.reviewAyahs, 10);
      expect(report.totals.reviews, 1);
      expect(report.totals.sessions, 1);
      expect(report.totals.totalAyahs, 40);
      expect(report.totals.activeDays, 3);
      expect(report.previousTotals.memorizedAyahs, 5);
      expect(report.memorizedDelta, 1.0); // doubled
      expect(report.wirdDelta, 1.0);
      // Last bucket is today.
      expect(report.buckets.last.totals.memorizedAyahs, 10);
      expect(report.buckets.last.totals.wirdAyahs, 20);
    });

    test('month: 30 days in six 5-day buckets vs previous 30', () {
      final events = [
        event(0, StatsKind.memorized, ayahs: 30, count: 0),
        event(29, StatsKind.memorized, ayahs: 10, count: 0),
        event(30, StatsKind.memorized, ayahs: 20, count: 0), // previous window
        event(59, StatsKind.memorized, ayahs: 20, count: 0), // previous window
        event(60, StatsKind.memorized, ayahs: 999, count: 0), // outside
      ];
      final report = buildStatsReport(
        events,
        period: StatsPeriod.month,
        today: today,
      );
      expect(report.buckets.length, 6);
      expect(report.totals.memorizedAyahs, 40);
      expect(report.previousTotals.memorizedAyahs, 40);
      expect(report.memorizedDelta, 0);
      expect(report.buckets.first.totals.memorizedAyahs, 10);
      expect(report.buckets.last.totals.memorizedAyahs, 30);
    });

    test('delta is null when previous period is zero', () {
      final report = buildStatsReport(
        [event(0, StatsKind.memorized, ayahs: 10, count: 0)],
        period: StatsPeriod.week,
        today: today,
      );
      expect(report.memorizedDelta, isNull);
      expect(report.totalAyahsDelta, isNull);
    });

    test('empty history yields zeroed report', () {
      final report = buildStatsReport(
        const [],
        period: StatsPeriod.week,
        today: today,
      );
      expect(report.totals.totalAyahs, 0);
      expect(report.totals.activeDays, 0);
      expect(report.buckets.length, 7);
    });

    test('streak counts consecutive days ending today or yesterday', () {
      final events = [
        event(1, StatsKind.wird, ayahs: 5),
        event(2, StatsKind.wird, ayahs: 5),
        event(4, StatsKind.wird, ayahs: 5),
      ];
      expect(statsStreakDays(events, today), 2);
      expect(statsStreakDays([event(3, StatsKind.wird, ayahs: 5)], today), 0);
    });

    test('negative event values are rejected', () {
      expect(
        () => StatsEvent(date: today, kind: StatsKind.wird, ayahs: -1),
        throwsArgumentError,
      );
    });
  });

  group('local data adapters', () {
    test('snapshot from LocalState (totals only, no dates)', () {
      final state = LocalState(
        memorized: {
          const AyahPosition(surah: 1, ayah: 1),
          const AyahPosition(surah: 1, ayah: 2),
        },
        bookmarks: {const AyahPosition(surah: 2, ayah: 255)},
      );
      final snapshot = StatsSnapshot.fromLocalState(state);
      expect(snapshot.memorizedAyahs, 2);
      expect(snapshot.bookmarks, 1);
      expect(snapshot.totalAyahs, 6236);
      expect(snapshot.wirdTotalDays, 0);
    });

    test('events from hifz plan JSON: chunks, reviews, sabaq sessions', () {
      final raw = jsonEncode({
        'v': 1,
        'settings': {},
        'startDate': '2026-12-01',
        'chunks': [
          {
            's': 0,
            'e': 9,
            'learned': '2026-12-18',
            'interval': 1,
            'ease': 2.5,
            'reps': 0,
            'lapses': 0,
            'due': '2026-12-19',
          },
          {
            's': 10,
            'e': 14,
            'learned': '2026-12-19',
            'interval': 1,
            'ease': 2.5,
            'reps': 0,
            'lapses': 0,
            'due': '2026-12-20',
          },
        ],
        'events': [
          {
            'date': '2026-12-19',
            'chunk': 10,
            'kind': 'sabaq',
            'outcome': 'passed',
          },
          {
            'date': '2026-12-19',
            'chunk': 0,
            'kind': 'sabqi',
            'outcome': 'mastered',
          },
        ],
      });
      final events = statsEventsFromHifzJson(raw);
      final memorized = events.where((e) => e.kind == StatsKind.memorized);
      expect(memorized.map((e) => e.ayahs), [10, 5]);
      final review = events.singleWhere((e) => e.kind == StatsKind.review);
      expect(review.ayahs, 10); // chunk 0..9
      final session = events.singleWhere((e) => e.kind == StatsKind.session);
      expect(session.ayahs, 0); // sabaq ayahs not double-counted
    });

    test('corrupt hifz JSON yields no events, never throws', () {
      expect(statsEventsFromHifzJson(null), isEmpty);
      expect(statsEventsFromHifzJson('nope'), isEmpty);
      expect(statsEventsFromHifzJson('{"v":2}'), isEmpty);
    });

    test('stats log round-trips and records via store', () async {
      final store = MemoryStatsLogStore();
      await recordStatsEvent(
        event(0, StatsKind.session, ayahs: 12, count: 1),
        store: store,
      );
      await recordStatsEvent(event(0, StatsKind.wird, ayahs: 30), store: store);
      final log = await store.load();
      expect(log.entries.length, 2);
      expect(log.entries.first.kind, StatsKind.session);
      expect(StatsLog.decode('garbage').entries, isEmpty);
      expect(StatsLog.decode(log.encode()).entries, log.entries);
    });

    test('stats log decode keeps newest entries when over capacity', () {
      final entries = [
        for (var i = 0; i < StatsLog.maxEntries + 5; i++)
          StatsEvent(
            date: DateTime.utc(2026, 1, 1).add(Duration(days: i)),
            kind: StatsKind.wird,
            ayahs: i,
          ),
      ];
      final decoded = StatsLog.decode(StatsLog(entries: entries).encode());
      expect(decoded.entries.length, StatsLog.maxEntries);
      expect(decoded.entries.first.ayahs, 5);
      expect(decoded.entries.last.ayahs, StatsLog.maxEntries + 4);
    });
  });

  group('StatsPage', () {
    StatsData sampleData() => StatsData(
      snapshot: const StatsSnapshot(
        memorizedAyahs: 120,
        bookmarks: 3,
        wirdCompletedDays: 10,
        wirdTotalDays: 30,
      ),
      events: [
        event(0, StatsKind.memorized, ayahs: 10, count: 0),
        event(1, StatsKind.wird, ayahs: 20),
        event(2, StatsKind.review, ayahs: 10),
        event(9, StatsKind.memorized, ayahs: 5, count: 0),
      ],
    );

    testWidgets('shows totals, chart, comparison; month toggle works', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: StatsPage(loader: () async => sampleData(), today: today),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('١٢٠ من ٦٢٣٦ آية'), findsOneWidget);
      expect(find.textContaining('١٠ من ٣٠ يومًا'), findsOneWidget);
      expect(find.byType(StatsBarChart), findsOneWidget);
      expect(find.textContaining('تقرير آخر ٧ أيام'), findsOneWidget);
      // Memorized doubled vs previous week (10 vs 5).
      await tester.scrollUntilVisible(
        find.textContaining('أعلى من الفترة السابقة بـ١٠٠٪'),
        200,
      );
      expect(
        find.textContaining('أعلى من الفترة السابقة بـ١٠٠٪'),
        findsWidgets,
      );

      await tester.scrollUntilVisible(find.text('شهري'), -200);
      await tester.tap(find.text('شهري'));
      await tester.pumpAndSettle();
      expect(find.textContaining('تقرير آخر ٣٠ يومًا'), findsOneWidget);
    });

    testWidgets('empty history is explained, totals still shown', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: StatsPage(
            loader: () async =>
                const StatsData(snapshot: StatsSnapshot(memorizedAyahs: 7)),
            today: today,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('٧ من ٦٢٣٦ آية'), findsOneWidget);
      expect(find.textContaining('لا نشاط مؤرخًا بعد'), findsOneWidget);
      expect(find.byType(StatsBarChart), findsNothing);
    });
  });
}
