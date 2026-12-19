import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/circles.dart';
import 'package:muaalem_app/circles_page.dart';

// 2026-12-14 is a Monday; the week Mon 14 .. Sun 20 is used below.
final monday = DateTime.utc(2026, 12, 14);

CirclesState sampleState() {
  final state = CirclesState();
  final circle = state.createCircle(
    name: 'حلقة الفجر',
    supervisorName: 'أبو نور',
    schedule: CircleWirdSchedule(
      ayahsPerDay: 10,
      weekdays: const {1, 3, 5}, // Mon, Wed, Fri
      startDate: monday,
    ),
    random: Random(7),
  );
  circle.addMember(name: 'نور', random: Random(8));
  circle.addMember(name: 'عمر', random: Random(9));
  return state;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('schedule', () {
    test('scheduled days respect weekdays and start date', () {
      final schedule = CircleWirdSchedule(
        ayahsPerDay: 10,
        weekdays: const {1, 3, 5},
        startDate: monday,
      );
      expect(schedule.isScheduledOn(monday), isTrue);
      expect(
        schedule.isScheduledOn(monday.add(const Duration(days: 1))),
        isFalse,
      );
      expect(
        schedule.scheduledDaysBetween(
          monday,
          monday.add(const Duration(days: 6)),
        ),
        3,
      );
      // Before the start date nothing is scheduled.
      expect(
        schedule.isScheduledOn(monday.subtract(const Duration(days: 7))),
        isFalse,
      );
    });

    test('invalid schedule values are rejected', () {
      expect(
        () => CircleWirdSchedule(ayahsPerDay: 0, weekdays: const {1}),
        throwsArgumentError,
      );
      expect(
        () => CircleWirdSchedule(ayahsPerDay: 10, weekdays: const {}),
        throwsArgumentError,
      );
      expect(
        () => CircleWirdSchedule(ayahsPerDay: 10, weekdays: const {8}),
        throwsArgumentError,
      );
    });
  });

  group('circle CRUD and roles', () {
    test('create circle with a first supervisor', () {
      final state = sampleState();
      final circle = state.circles.single;
      expect(circle.name, 'حلقة الفجر');
      expect(circle.members.length, 3);
      expect(circle.supervisors.single.name, 'أبو نور');
      expect(circle.supervisors.single.role.arabicLabel, 'مشرف');
    });

    test('blank names are rejected', () {
      final state = CirclesState();
      expect(
        () => state.createCircle(
          name: '  ',
          supervisorName: 'مشرف',
          schedule: CircleWirdSchedule(ayahsPerDay: 5, weekdays: const {1}),
        ),
        throwsArgumentError,
      );
    });

    test('promote/demote members, last supervisor is protected', () {
      final circle = sampleState().circles.single;
      final supervisor = circle.supervisors.single;
      final nour = circle.members.firstWhere((m) => m.name == 'نور');

      // Cannot demote or remove the only supervisor.
      expect(circle.setRole(supervisor.id, CircleRole.member), isFalse);
      expect(circle.removeMember(supervisor.id), isFalse);

      expect(circle.setRole(nour.id, CircleRole.supervisor), isTrue);
      expect(circle.supervisors.length, 2);
      // Now the first supervisor can be demoted.
      expect(circle.setRole(supervisor.id, CircleRole.member), isTrue);
      expect(circle.setRole('missing', CircleRole.member), isFalse);
    });

    test('removing a member removes their check-ins', () {
      final circle = sampleState().circles.single;
      final nour = circle.members.firstWhere((m) => m.name == 'نور');
      circle.completeWird(nour.id, monday);
      expect(circle.checkIns.length, 1);
      expect(circle.removeMember(nour.id), isTrue);
      expect(circle.checkIns, isEmpty);
      expect(circle.removeMember(nour.id), isFalse);
    });

    test('remove circle', () {
      final state = sampleState();
      final id = state.circles.single.id;
      expect(state.removeCircle(id), isTrue);
      expect(state.circles, isEmpty);
      expect(state.removeCircle(id), isFalse);
    });
  });

  group('check-ins and group progress', () {
    test('record, replace same day, unknown member rejected', () {
      final circle = sampleState().circles.single;
      final nour = circle.members.firstWhere((m) => m.name == 'نور');
      expect(
        circle.recordCheckIn(memberId: nour.id, date: monday, ayahsDone: 4),
        isTrue,
      );
      // Same day replaces instead of adding.
      circle.recordCheckIn(memberId: nour.id, date: monday, ayahsDone: 10);
      expect(circle.checkIns.length, 1);
      expect(circle.checkInFor(nour.id, monday)!.ayahsDone, 10);
      expect(
        circle.recordCheckIn(memberId: 'ghost', date: monday, ayahsDone: 1),
        isFalse,
      );
      expect(
        () => circle.recordCheckIn(
          memberId: nour.id,
          date: monday,
          ayahsDone: -1,
        ),
        throwsArgumentError,
      );
    });

    test('group progress for a day and a week', () {
      final circle = sampleState().circles.single;
      final byName = {for (final m in circle.members) m.name: m};
      circle.completeWird(byName['أبو نور']!.id, monday);
      circle.recordCheckIn(
        memberId: byName['نور']!.id,
        date: monday,
        ayahsDone: 5,
      );
      // عمر: no check-in.

      final day = circle.progressOn(monday);
      expect(day.doneAyahs, 15);
      expect(day.targetAyahs, 30); // 3 members x 10 ayahs
      expect(day.fraction, 0.5);
      expect(day.recordedCheckIns, 2);
      expect(day.expectedCheckIns, 3);
      expect(day.completedCheckIns, 1);

      final wednesday = monday.add(const Duration(days: 2));
      for (final member in circle.members) {
        circle.completeWird(member.id, wednesday);
      }
      final week = circle.groupProgress(
        monday,
        monday.add(const Duration(days: 6)),
      );
      // Mon+Wed+Fri scheduled: target 3 members x 10 x 3 days.
      expect(week.targetAyahs, 90);
      expect(week.doneAyahs, 45);
      expect(week.fraction, 0.5);
    });

    test('member leaderboard is sorted by ayahs done', () {
      final circle = sampleState().circles.single;
      final byName = {for (final m in circle.members) m.name: m};
      circle.recordCheckIn(
        memberId: byName['نور']!.id,
        date: monday,
        ayahsDone: 10,
      );
      circle.recordCheckIn(
        memberId: byName['عمر']!.id,
        date: monday,
        ayahsDone: 3,
      );
      final board = circle.memberProgress(
        monday,
        monday.add(const Duration(days: 6)),
      );
      expect(board.map((p) => p.member.name), ['نور', 'عمر', 'أبو نور']);
      expect(board.first.daysCompleted, 1);
      expect(board.first.targetAyahs, 30);
    });

    test('unscheduled-day check-in counts as extra, target unchanged', () {
      final circle = sampleState().circles.single;
      final nour = circle.members.firstWhere((m) => m.name == 'نور');
      final tuesday = monday.add(const Duration(days: 1));
      circle.recordCheckIn(memberId: nour.id, date: tuesday, ayahsDone: 10);
      final progress = circle.progressOn(tuesday);
      expect(progress.doneAyahs, 10);
      expect(progress.targetAyahs, 0);
      expect(progress.fraction, 0);
    });

    test('pre-start check-in does not inflate progress', () {
      final circle = sampleState().circles.single;
      final nour = circle.members.firstWhere((m) => m.name == 'نور');
      final before = monday.subtract(const Duration(days: 7));
      circle.recordCheckIn(memberId: nour.id, date: before, ayahsDone: 10);
      final progress = circle.groupProgress(before, monday);
      // Only Monday's target counts; the pre-start record adds nothing.
      expect(progress.doneAyahs, 0);
      expect(progress.targetAyahs, 30);
    });
  });

  group('local JSON persistence', () {
    test('encode/decode round-trips everything', () {
      final state = sampleState();
      final circle = state.circles.single;
      circle.completeWird(circle.members[1].id, monday);

      final restored = CirclesState.decode(state.encode());
      final restoredCircle = restored.circles.single;
      expect(restoredCircle.name, circle.name);
      expect(restoredCircle.schedule, circle.schedule);
      expect(restoredCircle.members.length, 3);
      expect(restoredCircle.supervisors.single.name, 'أبو نور');
      expect(restoredCircle.checkIns.single.ayahsDone, 10);
      expect(restoredCircle.checkIns.single.date, monday);
    });

    test('corrupt local data decodes to empty, never throws', () {
      expect(CirclesState.decode(null).circles, isEmpty);
      expect(CirclesState.decode('').circles, isEmpty);
      expect(CirclesState.decode('not json').circles, isEmpty);
      expect(CirclesState.decode('{"v":99,"circles":[]}').circles, isEmpty);
      // A circle without a supervisor is dropped, valid ones kept.
      final state = sampleState();
      final broken = state.encode().replaceAll('supervisor', 'member');
      expect(CirclesState.decode(broken).circles, isEmpty);
    });

    test('memory store saves and reloads', () async {
      final store = MemoryCirclesStore();
      await store.save(sampleState());
      expect(store.saveCount, 1);
      final loaded = await store.load();
      expect(loaded.circles.single.members.length, 3);
    });
  });

  group('CirclesPage', () {
    testWidgets('lists circles and shows honest local-only note', (
      tester,
    ) async {
      final store = MemoryCirclesStore(sampleState());
      await tester.pumpWidget(
        MaterialApp(
          home: CirclesPage(store: store, today: monday),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('حلقة الفجر'), findsOneWidget);
      expect(find.textContaining('محلية على هذا الجهاز فقط'), findsOneWidget);
    });

    testWidgets('detail: complete wird for a member persists', (tester) async {
      final store = MemoryCirclesStore(sampleState());
      await tester.pumpWidget(
        MaterialApp(
          home: CirclesPage(store: store, today: monday),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('حلقة الفجر'));
      await tester.pumpAndSettle();
      expect(find.textContaining('تقدم الحلقة اليوم'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('ترتيب آخر ٧ أيام'),
        200,
      );
      expect(find.textContaining('ترتيب آخر ٧ أيام'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byTooltip('أنجز الورد كاملًا').first,
        -200,
      );

      await tester.tap(find.byTooltip('أنجز الورد كاملًا').first);
      await tester.pumpAndSettle();
      final loaded = await store.load();
      expect(loaded.circles.single.checkIns.single.ayahsDone, 10);
      await tester.scrollUntilVisible(
        find.textContaining('تقدم الحلقة اليوم'),
        -200,
      );
      expect(find.textContaining('10 من 30 آية'), findsWidgets);
    });

    testWidgets('empty state invites creating a circle', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CirclesPage(store: MemoryCirclesStore(), today: monday),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('لا حلقات بعد'), findsOneWidget);
      expect(find.text('حلقة جديدة'), findsOneWidget);
    });
  });
}
