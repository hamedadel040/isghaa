import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/kids_page.dart';
import 'package:muaalem_app/local_player_page.dart';
import 'package:muaalem_app/zakat_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();
  });

  // توليد يدوي بـ--update-goldens للقطات قبل/بعد نظام التصميم.
  testWidgets('لقطات نظام التصميم', skip: true, (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    Future<void> shot(Widget page, String file) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: accessibleTheme(A11yPalette.dawn),
          home: Scaffold(body: page),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$file'),
      );
    }

    await shot(const ZakatPage(), 'design-zakat.png');
    await shot(const LocalPlayerPage(), 'design-player.png');
    await shot(const KidsPage(), 'design-kids.png');
  });
}
