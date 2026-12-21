// SPDX-License-Identifier: AGPL-3.0-or-later
// لقطات صقل المصحف والتسميع والحفظ قبل/بعد نظام التصميم
// (توليد يدوي فقط، متخطى في CI بلا define):
// flutter test --update-goldens --dart-define=POLISH_SHOT=before \
//   test/polish_screenshots_test.dart
// ثم POLISH_SHOT=after بعد التعديل. الناتج في
// files/polish-screenshots/.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/session_tip.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shot = String.fromEnvironment('POLISH_SHOT');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
    for (final family in ['Roboto', 'AmiriQuran']) {
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(font)));
      await loader.load();
    }
  });

  testWidgets('لقطات صقل المصحف والتسميع والحفظ قبل/بعد', skip: _shot.isEmpty, (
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
        matchesGoldenFile('../../files/polish-screenshots/$name-$_shot.png'),
      );
    }

    // تحميل مسبق حقيقي حتى لا تلتقط اللقطة مؤشر التحميل.
    final data = await tester.runAsync(QuranData.load);
    await shot(const MushafPage(palette: Palette.dawn), 'mushaf');
    await shot(const TasmeePage(palette: Palette.dawn), 'tasmee');

    final day0 = DateTime(2026, 1, 1);
    final plan = HifzPlan.create(
      index: WirdMushafIndex.fromData(data!),
      settings: HifzSettings(amountPerDay: 10),
      startDate: day0,
    );
    await shot(HifzTodayPage(data: data, plan: plan, today: day0), 'hifz');
  });
}
