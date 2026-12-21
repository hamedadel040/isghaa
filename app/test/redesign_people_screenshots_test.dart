import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/circles.dart';
import 'package:muaalem_app/circles_page.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_page.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/kids_page.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/session_tip.dart';
import 'package:muaalem_app/volunteers.dart';
import 'package:muaalem_app/volunteers_page.dart';

/// لقطات قبل/بعد لأقسام الناس (أطفال/عائلة/حلقات/متطوعون).
/// توليد يدوي فقط:
/// flutter test test/redesign_people_screenshots_test.dart \
///   --update-goldens --dart-define=PEOPLE_SHOTS=true \
///   --dart-define=PEOPLE_PHASE=before
/// ثم تُنسخ test/goldens/people-*.png إلى ../files/redesign-screenshots/.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const phase = String.fromEnvironment('PEOPLE_PHASE', defaultValue: 'after');

  setUpAll(() async {
    final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();
    await QuranData.load();
  });

  testWidgets(
    'لقطات أقسام الناس',
    skip: !const bool.fromEnvironment('PEOPLE_SHOTS'),
    (tester) async {
      SessionTipCard.resetForTesting();
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);

      Future<void> shot(Widget page, String name) async {
        SessionTipCard.resetForTesting();
        await tester.pumpWidget(
          MaterialApp(debugShowCheckedModeBanner: false, home: page),
        );
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/people-$name-$phase.png'),
        );
      }

      final data = await QuranData.load();
      await shot(
        KidsPage(
          store: MemoryKidsStore(
            KidsState(
              profile: createKidsProfile(nickname: 'نور', approxAge: 7)
                ..awardStars(4),
              lock: ParentLock()..setPin('2468'),
            ),
          ),
          dataLoader: () async => data,
          adhkarLoader: () async => throw StateError('no adhkar in shot'),
        ),
        'kids',
      );

      final family = FamilyState();
      family.addMember(name: 'أبو نور', role: FamilyRole.guardian, age: 38);
      final nour = family.addMember(
        name: 'نور',
        role: FamilyRole.child,
        age: 9,
      );
      family.updateProgress(
        nour.id,
        MemberProgress(
          memorizedAyahs: 120,
          wirdTargetAyahs: 10,
          wirdDoneAyahs: 10,
          points: 45,
        ),
      );
      await shot(FamilyPage(store: MemoryFamilyStore(family)), 'family');

      final monday = DateTime.utc(2026, 12, 14);
      final circles = CirclesState();
      final circle = circles.createCircle(
        name: 'حلقة الفجر',
        supervisorName: 'أبو نور',
        schedule: CircleWirdSchedule(
          ayahsPerDay: 10,
          weekdays: const {1, 3, 5},
          startDate: monday,
        ),
        random: Random(7),
      );
      circle.addMember(name: 'نور', random: Random(8));
      await shot(
        CirclesPage(store: MemoryCirclesStore(circles), today: monday),
        'circles',
      );

      final now = DateTime(2026, 12, 21, 10);
      final volunteers = VolunteersState(
        sheikhs: [
          SheikhProfile(
            id: 'sheikh-1',
            displayName: 'شيخ موثق',
            checks: VerificationCheck.values.toSet(),
          ),
        ],
      );
      volunteers.scheduleSession(
        sheikhId: 'sheikh-1',
        title: 'جلسة تسميع الفجر',
        startsAt: now.add(const Duration(days: 1)),
        durationMinutes: 45,
        capacity: 10,
        audience: SessionAudience.adults,
        recordingRequested: false,
        now: now,
      );
      await shot(
        VolunteersPage(
          store: MemoryVolunteersStore(volunteers),
          now: () => now,
        ),
        'volunteers',
      );
    },
  );
}
