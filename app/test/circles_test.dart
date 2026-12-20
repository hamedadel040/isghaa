import 'dart:convert';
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

/// Random scripted byte-by-byte to force id collisions.
class _ScriptedRandom implements Random {
  _ScriptedRandom(this.values);
  final List<int> values;
  int _index = 0;
  @override
  int nextInt(int max) => values[_index++ % values.length] % max;
  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0;
}

class _LoadFailStore implements CirclesStore {
  @override
  Future<CirclesState> load() async => throw StateError('disk gone');
  @override
  Future<void> save(CirclesState state) async {}
}

class _FlakyCirclesStore extends MemoryCirclesStore {
  _FlakyCirclesStore(super.initial, {this.failLoads = 0});
  int failLoads;
  @override
  Future<CirclesState> load() async {
    if (failLoads > 0) {
      failLoads--;
      throw StateError('load failed');
    }
    return super.load();
  }
}

class _SaveFailStore extends MemoryCirclesStore {
  _SaveFailStore(super.initial);
  @override
  Future<void> save(CirclesState state) async => throw StateError('disk full');
}

Circle manualCircle({
  String id = 'c1',
  List<CircleMember>? members,
  List<CircleCheckIn>? checkIns,
}) => Circle(
  id: id,
  name: 'حلقة',
  schedule: CircleWirdSchedule(
    ayahsPerDay: 10,
    weekdays: const {1},
    startDate: monday,
  ),
  members:
      members ??
      [CircleMember(id: 'm1', name: 'مشرف', role: CircleRole.supervisor)],
  checkIns: checkIns,
);

Map<String, dynamic> circleJson({
  String id = 'c1',
  Object? name = 'حلقة',
  Object? description = '',
  List<Object?>? members,
  List<Object?>? checkIns,
  Map<String, dynamic>? schedule,
}) => {
  'id': id,
  'name': name,
  'description': description,
  'schedule':
      schedule ??
      {
        'ayahsPerDay': 10,
        'weekdays': [1],
        'startDate': '2026-12-14',
      },
  'members':
      members ??
      [
        {'id': 'm1', 'name': 'مشرف', 'role': 'supervisor'},
      ],
  'checkIns': checkIns ?? [],
  'createdAt': '2026-12-14T00:00:00.000Z',
};

String encodeCircles(List<Object?> circles) =>
    jsonEncode({'v': 1, 'circles': circles});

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

    test('member progress is by name, never ranked by ayahs done', () {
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
      // نور أنجزت الأكثر لكنها ليست «الأولى»: الترتيب بالأسماء
      // فقط، فلا صدارة ولا مركز أخير محرج في الورد الجماعي.
      expect(board.map((p) => p.member.name), ['أبو نور', 'عمر', 'نور']);
      final nour = board.firstWhere((p) => p.member.name == 'نور');
      expect(nour.daysCompleted, 1);
      expect(nour.targetAyahs, 30);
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
        find.textContaining('تقدم الأعضاء آخر ٧ أيام'),
        200,
      );
      expect(find.textContaining('تقدم الأعضاء آخر ٧ أيام'), findsOneWidget);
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
      expect(find.textContaining('١٠ من ٣٠ آية'), findsWidgets);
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

  group('robustness: invariants, limits, duplication', () {
    test('constructor rejects circles that decode would silently drop', () {
      expect(() => manualCircle(members: []), throwsArgumentError);
      expect(
        () => manualCircle(
          members: [
            CircleMember(id: 'm1', name: 'عضو', role: CircleRole.member),
          ],
        ),
        throwsArgumentError,
      );
      // Duplicate member ids.
      expect(
        () => manualCircle(
          members: [
            CircleMember(id: 'm1', name: 'أ', role: CircleRole.supervisor),
            CircleMember(id: 'm1', name: 'ب', role: CircleRole.member),
          ],
        ),
        throwsArgumentError,
      );
      // Ghost and duplicate check-ins.
      expect(
        () => manualCircle(
          checkIns: [
            CircleCheckIn(memberId: 'ghost', date: monday, ayahsDone: 1),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => manualCircle(
          checkIns: [
            CircleCheckIn(memberId: 'm1', date: monday, ayahsDone: 1),
            CircleCheckIn(memberId: 'm1', date: monday, ayahsDone: 2),
          ],
        ),
        throwsArgumentError,
      );
      // Over the member cap.
      expect(
        () => manualCircle(
          members: [
            CircleMember(id: 'm0', name: 'مشرف', role: CircleRole.supervisor),
            for (var i = 1; i <= Circle.maxMembers; i++)
              CircleMember(id: 'm$i', name: 'عضو', role: CircleRole.member),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('state rejects duplicate circle ids and over-cap lists', () {
      expect(
        () => CirclesState(circles: [manualCircle(), manualCircle()]),
        throwsArgumentError,
      );
      expect(
        () => CirclesState(
          circles: [
            for (var i = 0; i <= CirclesState.maxCircles; i++)
              manualCircle(id: 'c$i'),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('exposed lists are unmodifiable and constructor copies input', () {
      final members = [
        CircleMember(id: 'm1', name: 'مشرف', role: CircleRole.supervisor),
      ];
      final circle = manualCircle(members: members);
      members.clear();
      expect(circle.members.length, 1);
      expect(
        () => circle.members.add(
          CircleMember(id: 'x', name: 'س', role: CircleRole.member),
        ),
        throwsUnsupportedError,
      );
      expect(
        () => circle.checkIns.add(
          CircleCheckIn(memberId: 'm1', date: monday, ayahsDone: 1),
        ),
        throwsUnsupportedError,
      );
      final state = CirclesState(circles: [circle]);
      expect(() => state.circles.clear(), throwsUnsupportedError);
    });

    test('id collisions are regenerated for members and circles', () {
      final circle = manualCircle(
        members: [
          CircleMember(
            id: '00' * 12,
            name: 'مشرف',
            role: CircleRole.supervisor,
          ),
        ],
      );
      // First candidate collides with the supervisor id, second is fresh.
      final added = circle.addMember(
        name: 'عضو',
        random: _ScriptedRandom([...List.filled(12, 0), ...List.filled(12, 1)]),
      );
      expect(added.id, '01' * 12);

      final state = CirclesState(circles: [manualCircle(id: '00' * 12)]);
      final created = state.createCircle(
        name: 'جديدة',
        supervisorName: 'مشرف',
        schedule: CircleWirdSchedule(ayahsPerDay: 5, weekdays: const {1}),
        random: _ScriptedRandom([
          ...List.filled(12, 0),
          ...List.filled(12, 1),
          ...List.filled(12, 2),
        ]),
      );
      expect(created.id, '01' * 12);
      expect(created.supervisors.single.id, '02' * 12);
    });

    test('member and circle caps throw StateError', () {
      final full = manualCircle(
        members: [
          CircleMember(id: 'm0', name: 'مشرف', role: CircleRole.supervisor),
          for (var i = 1; i < Circle.maxMembers; i++)
            CircleMember(id: 'm$i', name: 'عضو', role: CircleRole.member),
        ],
      );
      expect(() => full.addMember(name: 'زائد'), throwsStateError);

      final state = CirclesState(
        circles: [
          for (var i = 0; i < CirclesState.maxCircles; i++)
            manualCircle(id: 'c$i'),
        ],
      );
      expect(
        () => state.createCircle(
          name: 'زائدة',
          supervisorName: 'مشرف',
          schedule: CircleWirdSchedule(ayahsPerDay: 5, weekdays: const {1}),
        ),
        throwsStateError,
      );
    });

    test('check-in cap blocks new days but allows replacing', () {
      final base = DateTime.utc(1970);
      final circle = manualCircle(
        checkIns: [
          for (var i = 0; i < Circle.maxCheckIns; i++)
            CircleCheckIn(
              memberId: 'm1',
              date: base.add(Duration(days: i)),
              ayahsDone: 1,
            ),
        ],
      );
      expect(
        circle.recordCheckIn(
          memberId: 'm1',
          date: base.add(const Duration(days: Circle.maxCheckIns)),
          ayahsDone: 5,
        ),
        isFalse,
      );
      expect(
        circle.recordCheckIn(memberId: 'm1', date: base, ayahsDone: 9),
        isTrue,
      );
      expect(circle.checkInFor('m1', base)!.ayahsDone, 9);
    });

    test('duplicate names are allowed and tracked separately', () {
      final circle = manualCircle();
      final a = circle.addMember(name: 'محمد أحمد', random: Random(1));
      final b = circle.addMember(name: 'محمد أحمد', random: Random(2));
      expect(a.id, isNot(b.id));
      circle.completeWird(a.id, monday);
      final progress = circle.memberProgress(monday, monday);
      expect(progress.where((p) => p.doneAyahs == 10).length, 1);
      expect(progress.where((p) => p.doneAyahs == 0).length, 2);
    });

    test('scheduledDaysBetween is arithmetic and exact', () {
      final daily = CircleWirdSchedule(
        ayahsPerDay: 1,
        weekdays: const {1, 2, 3, 4, 5, 6, 7},
        startDate: DateTime.utc(2026),
      );
      expect(
        daily.scheduledDaysBetween(
          DateTime.utc(2026),
          DateTime.utc(2026, 12, 31),
        ),
        365,
      );
      expect(
        daily.scheduledDaysBetween(DateTime.utc(2026, 6), DateTime.utc(2026)),
        0,
      );
      final mwf = CircleWirdSchedule(
        ayahsPerDay: 1,
        weekdays: const {1, 3, 5},
        startDate: DateTime.utc(2024),
      );
      var brute = 0;
      for (
        var d = DateTime.utc(2024);
        !d.isAfter(DateTime.utc(2026, 12, 31));
        d = d.add(const Duration(days: 1))
      ) {
        if (mwf.isScheduledOn(d)) brute++;
      }
      expect(
        mwf.scheduledDaysBetween(
          DateTime.utc(2024),
          DateTime.utc(2026, 12, 31),
        ),
        brute,
      );
    });
  });

  group('robustness: corrupt local data salvage', () {
    test('valid circle after 50 corrupt ones is kept', () {
      final state = CirclesState.decode(
        encodeCircles([
          for (var i = 0; i < CirclesState.maxCircles; i++) {'bogus': i},
          circleJson(id: 'good'),
        ]),
      );
      expect(state.circles.single.id, 'good');
    });

    test('supervisor after the member cap still saves the circle', () {
      final state = CirclesState.decode(
        encodeCircles([
          circleJson(
            members: [
              for (var i = 0; i < Circle.maxMembers; i++)
                {'id': 'm$i', 'name': 'عضو $i', 'role': 'member'},
              {'id': 'boss', 'name': 'مشرف', 'role': 'supervisor'},
            ],
          ),
        ]),
      );
      final circle = state.circles.single;
      expect(circle.members.length, Circle.maxMembers);
      expect(circle.supervisors.single.id, 'boss');
    });

    test('valid check-in after a corrupt prefix is kept', () {
      final state = CirclesState.decode(
        encodeCircles([
          circleJson(
            checkIns: [
              for (var i = 0; i < Circle.maxCheckIns; i++)
                {'memberId': 'ghost', 'date': '2026-12-14', 'ayahsDone': 1},
              {'memberId': 'm1', 'date': '2026-12-14', 'ayahsDone': 7},
            ],
          ),
        ]),
      );
      expect(state.circles.single.checkIns.single.ayahsDone, 7);
    });

    test('overlong name/description truncated, circle kept', () {
      final state = CirclesState.decode(
        encodeCircles([
          circleJson(
            name: 'ح' * 100,
            description: 'و' * 500,
            members: [
              {'id': 'm1', 'name': 'م' * 100, 'role': 'supervisor'},
            ],
          ),
        ]),
      );
      final circle = state.circles.single;
      expect(circle.name.length, 60);
      expect(circle.description.length, 200);
      expect(circle.members.single.name.length, 40);
    });

    test('integral doubles and duplicate weekdays are salvaged', () {
      final state = CirclesState.decode(
        encodeCircles([
          circleJson(
            schedule: {
              'ayahsPerDay': 10.0,
              'weekdays': [1, 1, 1, 3, 3, 5, 5, 5],
              'startDate': '2026-12-14',
            },
            checkIns: [
              {'memberId': 'm1', 'date': '2026-12-14', 'ayahsDone': 4.0},
            ],
          ),
        ]),
      );
      final circle = state.circles.single;
      expect(circle.schedule.ayahsPerDay, 10);
      expect(circle.schedule.weekdays, {1, 3, 5});
      expect(circle.checkIns.single.ayahsDone, 4);
    });

    test('malformed and implausible dates are dropped, not fatal', () {
      for (final bad in ['2026-1-14', '2026-13-14', '1800-12-14', 'x']) {
        final state = CirclesState.decode(
          encodeCircles([
            circleJson(
              checkIns: [
                {'memberId': 'm1', 'date': bad, 'ayahsDone': 4},
              ],
            ),
          ]),
        );
        expect(state.circles.single.checkIns, isEmpty, reason: bad);
      }
    });
  });

  group('robustness: CirclesPage failures', () {
    testWidgets('load failure blocks creation instead of overwriting data', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CirclesPage(store: _LoadFailStore(), today: monday),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(const Key('circles-load-error')), findsOneWidget);
      // No empty state and no create button: saving over unread
      // on-disk data would silently destroy existing circles.
      expect(find.textContaining('لا حلقات بعد'), findsNothing);
      expect(find.text('حلقة جديدة'), findsNothing);
      expect(find.byKey(const Key('circles-retry')), findsOneWidget);
    });

    testWidgets('load failure retry recovers existing circles', (tester) async {
      final store = _FlakyCirclesStore(sampleState(), failLoads: 1);
      await tester.pumpWidget(
        MaterialApp(
          home: CirclesPage(store: store, today: monday),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('circles-load-error')), findsOneWidget);
      await tester.tap(find.byKey(const Key('circles-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('circles-load-error')), findsNothing);
      expect(find.text('حلقة الفجر'), findsOneWidget);
    });

    testWidgets('save failure is reported, not announced as success', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CirclesPage(
            store: _SaveFailStore(sampleState()),
            today: monday,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('حلقة الفجر'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('أنجز الورد كاملًا').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('تعذّر الحفظ'), findsOneWidget);
    });

    testWidgets('double tap on create opens a single dialog', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CirclesPage(store: MemoryCirclesStore(), today: monday),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('حلقة جديدة'));
      await tester.tap(find.text('حلقة جديدة'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('حلقة حفظ جديدة'), findsOneWidget);
    });

    testWidgets('Arabic-Indic digits are accepted for the wird amount', (
      tester,
    ) async {
      final store = MemoryCirclesStore(sampleState());
      await tester.pumpWidget(
        MaterialApp(
          home: CirclesPage(store: store, today: monday),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('حلقة الفجر'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('الجدول'), 200);
      await tester.tap(find.text('الجدول'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '٥');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      final loaded = await store.load();
      expect(loaded.circles.single.schedule.ayahsPerDay, 5);
    });
  });
}
