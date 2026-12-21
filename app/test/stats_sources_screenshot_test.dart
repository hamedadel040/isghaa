// SPDX-License-Identifier: AGPL-3.0-or-later
// لقطة إحصاءات بمصادرها المرتبطة (توليد يدوي):
// flutter test --update-goldens --dart-define=BL_SHOTS=true \
//   test/stats_sources_screenshot_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/stats.dart';
import 'package:muaalem_app/stats_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'لقطة الإحصاءات ببطاقات التسميع والاختبارات والأذكار والورد',
    skip: !const bool.fromEnvironment('BL_SHOTS'),
    (tester) async {
      final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
      final loader = FontLoader('Roboto')
        ..addFont(Future.value(ByteData.sublistView(font)));
      await loader.load();
      tester.view.physicalSize = const Size(780, 3200);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final today = DateTime.utc(2026, 12, 21);
      StatsEvent event(
        int daysAgo,
        StatsKind kind, {
        int ayahs = 0,
        int count = 1,
        int minutes = 0,
        int items = 0,
        int correct = 0,
      }) => StatsEvent(
        date: today.subtract(Duration(days: daysAgo)),
        kind: kind,
        ayahs: ayahs,
        count: count,
        minutes: minutes,
        items: items,
        correct: correct,
      );
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: StatsPage(
            today: today,
            loader: () async => StatsData(
              snapshot: const StatsSnapshot(
                memorizedAyahs: 320,
                bookmarks: 5,
                wirdCompletedDays: 12,
                wirdTotalDays: 30,
              ),
              events: [
                event(0, StatsKind.memorized, ayahs: 10, count: 0),
                event(0, StatsKind.wird, ayahs: 40),
                event(0, StatsKind.session, ayahs: 10, minutes: 12),
                event(0, StatsKind.quiz, items: 10, correct: 8, minutes: 3),
                event(0, StatsKind.adhkar, items: 137, count: 2),
                event(1, StatsKind.review, ayahs: 20),
                event(1, StatsKind.adhkar, items: 99, count: 1),
                event(2, StatsKind.wird, ayahs: 40),
                event(3, StatsKind.quiz, items: 10, correct: 6),
              ],
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('اختبارات الفترة'), findsOneWidget);
      expect(find.text('أذكار الفترة'), findsOneWidget);
      await expectLater(
        find.byType(StatsPage),
        matchesGoldenFile('../../files/bl-screenshots/stats-sources-after.png'),
      );
    },
  );
}
