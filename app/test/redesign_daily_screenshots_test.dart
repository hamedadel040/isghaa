import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/about_page.dart';
import 'package:muaalem_app/content_packs.dart';
import 'package:muaalem_app/content_packs_page.dart';
import 'package:muaalem_app/hijri_page.dart';
import 'package:muaalem_app/local_player.dart';
import 'package:muaalem_app/local_player_page.dart';
import 'package:muaalem_app/quiz_page.dart';
import 'package:muaalem_app/session_tip.dart';
import 'package:muaalem_app/stats.dart';
import 'package:muaalem_app/stats_page.dart';
import 'package:muaalem_app/unified_search.dart';
import 'package:muaalem_app/unified_search_page.dart';
import 'package:muaalem_app/zakat_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

// توليد يدوي فقط:
// flutter test --update-goldens \
//   --dart-define=DAILY_SHOT=before \
//   test/redesign_daily_screenshots_test.dart
// ثم DAILY_SHOT=after بعد التعديل. بلا define يُتخطى في CI.
const _shot = String.fromEnvironment('DAILY_SHOT');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();
  });

  testWidgets('لقطات أقسام الحياة اليومية قبل/بعد', skip: _shot.isEmpty, (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final today = DateTime(2026, 12, 18);

    Future<void> pump(Widget home) async {
      SessionTipCard.resetForTesting();
      await tester.pumpWidget(
        MaterialApp(debugShowCheckedModeBanner: false, home: home),
      );
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> shot(String name) => expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
        '../../files/redesign-screenshots/daily-$name-$_shot.png',
      ),
    );

    await pump(HijriPage(today: today));
    await shot('hijri');

    await pump(const ZakatPage());
    await shot('zakat');

    StatsEvent event(int daysAgo, StatsKind kind, {int ayahs = 0}) =>
        StatsEvent(
          date: today.subtract(Duration(days: daysAgo)),
          kind: kind,
          ayahs: ayahs,
          count: 1,
        );
    await pump(
      StatsPage(
        today: today,
        loader: () async => StatsData(
          snapshot: const StatsSnapshot(
            memorizedAyahs: 120,
            bookmarks: 3,
            wirdCompletedDays: 10,
            wirdTotalDays: 30,
          ),
          events: [
            event(0, StatsKind.memorized, ayahs: 10),
            event(1, StatsKind.wird, ayahs: 20),
            event(2, StatsKind.review, ayahs: 10),
            event(9, StatsKind.memorized, ayahs: 5),
          ],
        ),
      ),
    );
    await shot('stats');

    await pump(const QuizPage());
    await shot('quiz');

    await pump(
      UnifiedSearchPage(
        index: UnifiedSearchIndex.fromEntries([
          SearchEntry(
            source: SearchSource.quran,
            ref: 'quran:1:1',
            title: 'الفاتحة — الآية ١',
            location: 'الجزء ١ — صفحة المصحف ١',
            displayText: 'بسم الله الرحمن الرحيم',
          ),
        ]),
      ),
    );
    await shot('search');

    await pump(
      LocalPlayerPage(
        controller: LocalPlayerController(player: FakeLocalPlayer()),
        scanner: () async => const [],
      ),
    );
    await shot('player');

    final manager = ContentPackManager(store: InMemoryPackStore());
    await manager.load();
    await pump(ContentPacksPage(manager: manager));
    await shot('packs');

    await pump(const AboutPage());
    await shot('about');
  });
}
