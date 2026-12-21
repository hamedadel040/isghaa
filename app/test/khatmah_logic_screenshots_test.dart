// SPDX-License-Identifier: AGPL-3.0-or-later
// لقطات منطق ختمة (توليد يدوي):
// flutter test --update-goldens --dart-define=KHATMAH_SHOTS=true \
//   test/khatmah_logic_screenshots_test.dart
// ثم تُنسخ test/goldens/khatmah-*.png إلى ../files/khatmah-screenshots/.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> shot(WidgetTester tester, Widget child, String name) async {
    final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: AppLanguageScope(
          language: AppLanguage.ar,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: SingleChildScrollView(child: child)),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets(
    'لقطة بطاقة الورد',
    skip: !const bool.fromEnvironment('KHATMAH_SHOTS'),
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final data = await tester.runAsync(() => QuranData.load());
      final index = WirdMushafIndex.fromData(data!);
      final plan = WirdPlan.byDuration(
        index: index,
        days: 30,
        startDate: DateTime(2026, 12, 21),
      ).completeCurrentDay();
      await shot(
        tester,
        WirdPage(
          data: data,
          plan: plan,
          today: DateTime(2026, 12, 22),
          onReadWird: (_) {},
        ),
        'khatmah-wird',
      );
    },
  );

  testWidgets(
    'لقطة الأذكار صباح مساء بعرض كامل',
    skip: !const bool.fromEnvironment('KHATMAH_SHOTS'),
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final data = await tester.runAsync(() => AdhkarData.load());
      await shot(tester, AdhkarView(data: data), 'khatmah-adhkar');
    },
  );

  testWidgets(
    'لقطة الصلاة عد تنازلي وأجراس',
    skip: !const bool.fromEnvironment('KHATMAH_SHOTS'),
    (tester) async {
      await shot(
        tester,
        PrayerTimesCard(
          latitude: 30.0444,
          longitude: 31.2357,
          timezoneOffsetHours: 2,
          locationName: 'القاهرة',
          clock: () => DateTime(2026, 12, 21, 15, 30),
          bellEnabled: {for (final p in Prayer.values) p: p != Prayer.sunrise},
          onBellChanged: (_, _) {},
        ),
        'khatmah-prayer',
      );
    },
  );
}
