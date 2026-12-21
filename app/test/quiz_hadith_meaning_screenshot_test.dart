// SPDX-License-Identifier: AGPL-3.0-or-later
// لقطة اختبارات الأحاديث ومعاني الآيات (توليد يدوي):
// flutter test --update-goldens --dart-define=BK_SHOTS=true \
//   test/quiz_hadith_meaning_screenshot_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hadith.dart' hide normalizeArabic;
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/quiz_page.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'لقطة إعداد الاختبارات بنطاقي الأحاديث والمعاني',
    skip: !const bool.fromEnvironment('BK_SHOTS'),
    (tester) async {
      final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
      final loader = FontLoader('Roboto')
        ..addFont(Future.value(ByteData.sublistView(font)));
      await loader.load();
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(780, 2400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final quran = QuranData.parse(
        File('assets/quran/quran.json').readAsStringSync(),
      );
      final adhkar = AdhkarData.parse(File(adhkarAssetPath).readAsStringSync());
      final hadith = HadithData.parse(File(hadithAssetPath).readAsStringSync());
      final tafsir = TafsirData.parse(File(tafsirAssetPath).readAsStringSync());
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: QuizPage(
            store: MemoryQuizScoreStore(),
            quranLoader: () async => quran,
            adhkarLoader: () async => adhkar,
            hadithLoader: () async => hadith,
            tafsirLoader: () async => tafsir,
            seedFactory: () => 21,
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('أحاديث'), findsOneWidget);
      expect(find.text('معاني الآيات'), findsOneWidget);
      await expectLater(
        find.byType(QuizPage),
        matchesGoldenFile('../../files/bk-screenshots/quiz-setup-after.png'),
      );
    },
  );
}
