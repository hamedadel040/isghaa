// SPDX-License-Identifier: AGPL-3.0-or-later
// لقطات ترحيل المجمع والعبادة والإعدادات قبل/بعد نظام التصميم
// (توليد يدوي فقط، متخطى في CI بلا define):
// flutter test --update-goldens --dart-define=BJ_SHOT=before \
//   test/bj_screenshots_test.dart
// ثم BJ_SHOT=after بعد التعديل. الناتج في files/bj-screenshots/.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/hadith_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/session_tip.dart';
import 'package:muaalem_app/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shot = String.fromEnvironment('BJ_SHOT');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();
    await HadithData.load();
  });

  testWidgets('لقطات المجمع والعبادة والإعدادات قبل/بعد', skip: _shot.isEmpty, (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    Future<void> shot(Widget page, String name) async {
      SessionTipCard.resetForTesting();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: accessibleTheme(A11yPalette.dawn),
          home: AppLanguageScope(
            language: AppLanguage.ar,
            child: Scaffold(body: page),
          ),
        ),
      );
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../../files/bj-screenshots/$name-$_shot.png'),
      );
    }

    await shot(
      WorshipPage(
        palette: Palette.dawn,
        mode: AppThemeMode.dawn,
        onThemeChanged: (_) {},
      ),
      'worship',
    );
    await shot(const SettingsPage(), 'settings');
    await shot(const HadithPage(), 'hadith');
  });
}
