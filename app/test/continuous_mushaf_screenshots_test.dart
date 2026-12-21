// SPDX-License-Identifier: AGPL-3.0-or-later
// لقطات المصحف المتصل (توليد يدوي):
// flutter test --update-goldens --dart-define=CONTINUOUS_SHOTS=true \
//   test/continuous_mushaf_screenshots_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/mushaf_pages.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'لقطة صفحة ٧٧ متصلة وقائمة إجراءات آية',
    skip: !const bool.fromEnvironment('CONTINUOUS_SHOTS'),
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
      for (final family in ['Roboto', 'AmiriQuran']) {
        final loader = FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(font)));
        await loader.load();
      }
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final data = await tester.runAsync(QuranData.load);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: AppLanguageScope(
            language: AppLanguage.ar,
            child: MushafPageReaderPage(
              data: data!,
              initialPage: 77,
              onTasmeeAyah: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/continuous-page77-after.png'),
      );
      final rect = tester.getRect(
        find.byKey(const ValueKey('mushafContinuousPage')),
      );
      await tester.tapAt(Offset(rect.right - 40, rect.top + 90));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/continuous-ayah-actions-after.png'),
      );
    },
  );
}
