// SPDX-License-Identifier: AGPL-3.0-or-later
// لقطة بحث/مفضلة المجمع (توليد يدوي):
// flutter test --update-goldens --dart-define=BG_SHOTS=true test/drawer_search_screenshot_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'لقطة درج المجمع بالبحث والمفضلة',
    skip: !const bool.fromEnvironment('BG_SHOTS'),
    (tester) async {
      final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
      final loader = FontLoader('Roboto')
        ..addFont(Future.value(ByteData.sublistView(font)));
      await loader.load();
      SharedPreferences.setMockInitialValues({
        'isghaa.drawer_favorites.v1': ['hadith', 'zakat'],
      });
      await LanguageController.instance.setLanguage(AppLanguage.ar);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(body: AppDrawer(palette: Palette.dawn)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await expectLater(
        find.byType(AppDrawer),
        matchesGoldenFile('goldens/drawer-search-favorites.png'),
      );
    },
  );
}
