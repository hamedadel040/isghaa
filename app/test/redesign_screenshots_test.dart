import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/session_tip.dart';
import 'package:muaalem_app/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // خط عربي حقيقي للقطات: بيئة الاختبار بلا خط نظام عربي.
    final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();
    await QuranData.load();
    await AdhkarData.load();
  });

  // توليد يدوي بـ--update-goldens؛ عدّاد الصلاة الحي يجعل
  // المقارنة غير ثابتة في CI.
  testWidgets('لقطات بعد إعادة التصميم', skip: true, (tester) async {
    SharedPreferences.setMockInitialValues({kOnboardingSeenKey: 'seen'});
    SessionTipCard.resetForTesting();
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MuaalemApp());
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    Future<void> shot(String label, String file) async {
      await tester.tap(find.text(label).last);
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$file'),
      );
    }

    await shot('التسميع', 'tasmee-after.png');
    await shot('التقدم', 'hifz-after.png');
    await shot('العبادة', 'worship-after.png');

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: SettingsPage(
          themeModeName: 'dawn',
          onThemeModeNameChanged: (_) {},
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/settings-after.png'),
    );
  });

  testWidgets('كارت الجلسة يختفي عند إغلاقه ولا يعود في الجلسة', (
    tester,
  ) async {
    SessionTipCard.resetForTesting();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SessionTipCard(id: 'x', text: 'ضروري واحد'),
        ),
      ),
    );
    expect(find.text('ضروري واحد'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('session-tip-close-x')));
    await tester.pump();
    expect(find.text('ضروري واحد'), findsNothing);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SessionTipCard(id: 'x', text: 'ضروري واحد'),
        ),
      ),
    );
    expect(find.text('ضروري واحد'), findsNothing);
  });
}
