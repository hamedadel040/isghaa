// SPDX-License-Identifier: AGPL-3.0-or-later
// لقطة كارت التحديث (توليد يدوي):
// flutter test --update-goldens --dart-define=UPDATE_SHOTS=true test/app_update_screenshot_test.dart
// ثم تُنسخ test/goldens/update-card.png إلى
// ../files/update-screenshots/.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/app_update.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'لقطة كارت التحديث',
    skip: !const bool.fromEnvironment('UPDATE_SHOTS'),
    (tester) async {
      final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
      final loader = FontLoader('Roboto')
        ..addFont(Future.value(ByteData.sublistView(font)));
      await loader.load();
      SharedPreferences.setMockInitialValues({});
      final apk = List<int>.filled(27510850, 1);
      final digest = await Sha256().hash([1]);
      final sha = digest.bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      final service = AppUpdateService(
        client: http_testing.MockClient((request) async {
          return http.Response(
            jsonEncode({
              'schema': 1,
              'versionName': '1.0.0',
              'buildNumber': 1000100,
              'assets': [
                {
                  'abi': 'arm64-v8a',
                  'file': 'isghaa-arm64-v8a.apk',
                  'size': apk.length,
                  'sha256': sha,
                  'versionCode': 1002100,
                  'url': 'https://github.com/hamedadel040/isghaa/releases/download/trial-latest/isghaa-arm64-v8a.apk',
                },
              ],
            }),
            200,
          );
        }),
        buildInfoLoader: () async => const BuildInfo(
          versionCode: 1002050,
          versionName: '1.0.0',
          abis: ['arm64-v8a'],
        ),
      );
      tester.view.physicalSize = const Size(800, 700);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: AppLanguageScope(
            language: AppLanguage.ar,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(20),
                  child: AppUpdateCard(autoCheck: true, service: service),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/update-card.png'),
      );
    },
  );
}
