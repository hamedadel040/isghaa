// SPDX-License-Identifier: AGPL-3.0-or-later
// لقطات تجربة المستخدم الجديد قبل/بعد سؤال واحد في الشاشة
// (توليد يدوي فقط، متخطى في CI بلا define):
// flutter test --update-goldens --dart-define=BN_SHOT=before \
//   test/onboarding_bn_screenshots_test.dart
// ثم BN_SHOT=after بعد التعديل. الناتج في files/bn-screenshots/.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/onboarding.dart';

const _shot = String.fromEnvironment('BN_SHOT');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();
  });

  testWidgets('لقطة أول سؤال إعداد قبل/بعد', skip: _shot.isEmpty, (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: accessibleTheme(A11yPalette.dawn),
        home: AppLanguageScope(
          language: AppLanguage.ar,
          child: LocalizedDirectionality(
            language: AppLanguage.ar,
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: OnboardingCard(
                  onStartTasmee: () {},
                  store: MemoryOnboardingStore(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('onboardingSetup')));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../files/bn-screenshots/onboarding-$_shot.png'),
    );
  });
}
