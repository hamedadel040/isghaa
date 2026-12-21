// SPDX-License-Identifier: AGPL-3.0-or-later
// المحدّث الذاتي لنسخ التجربة: بيان القناة الثابتة، مقارنة
// versionCode، تنزيل مع تحقق حجم/SHA-256، وكارت الواجهة.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/app_update.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<String> _sha(List<int> bytes) async {
  final digest = await Sha256().hash(bytes);
  return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

Future<Map<String, dynamic>> _manifestJson(List<int> apk) async => {
  'schema': 1,
  'versionName': '1.0.0',
  'buildNumber': 1000100,
  'publishedAt': '2026-12-21T00:00:00Z',
  'commit': 'abc',
  'assets': [
    {
      'abi': 'armeabi-v7a',
      'file': 'isghaa-armeabi-v7a.apk',
      'size': apk.length,
      'sha256': await _sha(apk),
      'versionCode': 1001100,
      'url': 'https://github.com/hamedadel040/isghaa/releases/download/trial-latest/isghaa-armeabi-v7a.apk',
    },
    {
      'abi': 'arm64-v8a',
      'file': 'isghaa-arm64-v8a.apk',
      'size': apk.length,
      'sha256': await _sha(apk),
      'versionCode': 1002100,
      'url': 'https://github.com/hamedadel040/isghaa/releases/download/trial-latest/isghaa-arm64-v8a.apk',
    },
  ],
};

AppUpdateService _service(
  List<int> apk, {
  int currentCode = 1002050,
  List<String> abis = const ['arm64-v8a', 'armeabi-v7a'],
  Directory? dir,
  List<String>? installed,
}) {
  return AppUpdateService(
    client: http_testing.MockClient((request) async {
      if (request.url.path.endsWith('update.json')) {
        return http.Response(jsonEncode(await _manifestJson(apk)), 200);
      }
      return http.Response.bytes(apk, 200);
    }),
    buildInfoLoader: () async =>
        BuildInfo(versionCode: currentCode, versionName: '1.0.0', abis: abis),
    installLauncher: (path) async {
      installed?.add(path);
      return true;
    },
    cacheDirectory: () async =>
        dir ?? await Directory.systemTemp.createTemp('isghaa-update-test'),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('manifest', () {
    test('parses and picks the device ABI asset', () async {
      final manifest = UpdateManifest.parse(
        jsonEncode(await _manifestJson([1, 2, 3])),
      );
      expect(manifest.buildNumber, 1000100);
      expect(manifest.assetFor(['arm64-v8a'])!.versionCode, 1002100);
      expect(manifest.assetFor(['x86']), isNull);
    });

    test('rejects non-github or malformed assets', () async {
      final json = await _manifestJson([1]);
      (json['assets'] as List)[0]['url'] = 'https://evil.example/x.apk';
      expect(
        () => UpdateManifest.parse(jsonEncode(json)),
        throwsFormatException,
      );
    });
  });

  group('check and download', () {
    test('newer versionCode is available, same is not', () async {
      final apk = List<int>.filled(1000, 7);
      expect((await _service(apk).check()).available, isTrue);
      expect(
        (await _service(apk, currentCode: 1002100).check()).available,
        isFalse,
      );
    });

    test('download verifies size and sha256 with progress', () async {
      final apk = List<int>.generate(5000, (i) => i % 251);
      final dir = await Directory.systemTemp.createTemp('isghaa-upd');
      addTearDown(() => dir.delete(recursive: true));
      final service = _service(apk, dir: dir);
      final check = await service.check();
      final progress = <double>[];
      final file = await service.download(
        check.asset!,
        onProgress: progress.add,
      );
      expect(await file.readAsBytes(), apk);
      expect(progress.last, 1.0);
    });

    test('sha mismatch deletes the file and throws honestly', () async {
      final apk = List<int>.filled(100, 1);
      final dir = await Directory.systemTemp.createTemp('isghaa-upd');
      addTearDown(() => dir.delete(recursive: true));
      // بيان يصف apk لكن الخادم يرسل بايتات أخرى بنفس الحجم.
      final service = AppUpdateService(
        client: http_testing.MockClient((request) async {
          if (request.url.path.endsWith('update.json')) {
            return http.Response(jsonEncode(await _manifestJson(apk)), 200);
          }
          return http.Response.bytes(List<int>.filled(100, 2), 200);
        }),
        buildInfoLoader: () async => const BuildInfo(
          versionCode: 1,
          versionName: '1.0.0',
          abis: ['arm64-v8a'],
        ),
        cacheDirectory: () async => dir,
      );
      final check = await service.check();
      await expectLater(
        service.download(check.asset!),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.code,
            'code',
            'sha256_mismatch',
          ),
        ),
      );
      expect(
        await File('${dir.path}/updates/isghaa-arm64-v8a.apk').exists(),
        isFalse,
      );
    });
  });

  group('widget', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Widget wrap(Widget child) => MaterialApp(
      home: AppLanguageScope(
        language: AppLanguage.ar,
        child: Scaffold(body: ListView(children: [child])),
      ),
    );

    testWidgets('auto card appears only with an update, downloads, installs', (
      tester,
    ) async {
      final apk = List<int>.filled(2000, 3);
      final installed = <String>[];
      final dir = Directory.systemTemp.createTempSync('isghaa-upd-ui');
      addTearDown(() => dir.deleteSync(recursive: true));
      await tester.pumpWidget(
        wrap(
          AppUpdateCard(
            autoCheck: true,
            service: _service(apk, dir: dir, installed: installed),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('يوجد تحديث جديد'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('نزّل التحديث'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(find.text('ثبّت التحديث'), findsOneWidget);
      await tester.tap(find.text('ثبّت التحديث'));
      await tester.pumpAndSettle();
      expect(installed.single, endsWith('isghaa-arm64-v8a.apk'));
    });

    testWidgets('manual check reports up to date', (tester) async {
      final apk = List<int>.filled(10, 1);
      await tester.pumpWidget(
        wrap(AppUpdateCard(service: _service(apk, currentCode: 1002100))),
      );
      await tester.tap(find.text('تحقق من التحديث'));
      await tester.pumpAndSettle();
      expect(find.text('أنت على أحدث نسخة.'), findsOneWidget);
    });

    testWidgets('disabled (store build) renders nothing', (tester) async {
      await tester.pumpWidget(wrap(const AppUpdateCard(enabled: false)));
      expect(find.text('تحقق من التحديث'), findsNothing);
    });
  });
}
