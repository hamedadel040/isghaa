// SPDX-License-Identifier: AGPL-3.0-or-later
// اختبارات طبقة أمان الإصدار: إدخال خادم تجربة التحليل خلف بوابة
// بناء صريحة (debug أو dart-define نسخة التجربة فقط؛ النسخة
// العادية لا تراه ولا تقرأ إعداده وتمسح القديم)، وعميل الباك إند
// يفشل مغلقًا بلا عنوان https مضبوط، وإعدادات منصات release
// (cleartext/ATS/النسخ الاحتياطي/التوقيع placeholder) كما هي
// موثقة في docs/release.md.
//
// بيئة الاختبار debug بلا dart-define التجربة، لذلك تُحاكى النسخة
// العادية عبر seams صريحة (enabled/includeDev = false) لا يمرّرها
// كود الإنتاج أبدًا؛ الافتراضي في كل واجهة هو kDevTunnelEnabled
// الثابت وقت الترجمة (trial_gate.dart).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/dev_endpoint.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _settings = DevEndpointSettings(
  baseUrl: 'https://tunnel.example.invalid',
  apiKey: 'test-dev-key-not-real',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData quranData;
  setUpAll(() async {
    quranData = await QuranData.load();
  });

  group('بوابة خادم التجربة: debug أو نسخة تجربة صريحة فقط', () {
    test('البوابة = debug أو علم التجربة، والعلم غائب افتراضيًا', () {
      expect(kDevTunnelEnabled, kDebugMode || kTrialEndpointEntryEnabled);
      // بلا --dart-define=ISGHAA_TRIAL_ENDPOINT_ENTRY=true لا تجربة:
      // هذا هو الافتراضي المغلق لأي بناء عادي.
      expect(kTrialEndpointEntryEnabled, isFalse);
    });

    test('علم التجربة في workflow الـrelease trial وحده', () {
      String workflow(String name) =>
          File('../.github/workflows/$name').readAsStringSync();
      expect(
        workflow('android-release-apk.yml'),
        contains('--dart-define=ISGHAA_TRIAL_ENDPOINT_ENTRY=true'),
      );
      for (final name in ['android-apk.yml', 'ci.yml']) {
        expect(
          workflow(name),
          isNot(contains('ISGHAA_TRIAL_ENDPOINT_ENTRY')),
          reason: name,
        );
      }
    });

    test('الدرج بلا قسم تجربة في النسخة العادية، في اللغتين', () {
      for (final strings in [AppStrings.ar, AppStrings.en]) {
        final release = strings.drawerSectionsFor(includeDev: false);
        expect(release.map((s) => s.id), isNot(contains('devSettings')));
        expect(
          release.length,
          strings.drawerSectionsFor(includeDev: true).length - 1,
        );
        // باقي الأقسام كما هي بترتيبها.
        expect(release.first.id, 'unifiedSearch');
        expect(release.last.id, 'about');
      }
    });

    testWidgets('شاشة إعدادات التجربة خاملة تمامًا خارج البوابة', (
      tester,
    ) async {
      final store = MemoryDevEndpointStore(_settings);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DevEndpointSettingsView(store: store, enabled: false),
          ),
        ),
      );
      await tester.pump();
      // لا حقول ولا نص تجربة ولا عنوان/مفتاح محفوظ يظهر.
      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('خادم تجربة'), findsNothing);
      expect(find.textContaining('tunnel.example'), findsNothing);
      expect(find.textContaining('test-dev-key'), findsNothing);
      // ولم يُحفظ/يُمسح شيء من الويدجت الخامل.
      expect(store.saveCount, 0);
      expect(store.clearCount, 0);
      expect(store.current.isConfigured, isTrue);
    });

    test('loadTrialAnalysisClient خارج البوابة: null ومسح القديم', () async {
      final store = MemoryDevEndpointStore(_settings);
      final client = await loadTrialAnalysisClient(
        store: store,
        enabled: false,
      );
      expect(client, isNull);
      expect(store.clearCount, 1);
      expect(store.current.isConfigured, isFalse);
    });

    test('بناء عميل التجربة خارج البوابة مرفوض قبل أي طلب', () {
      var requests = 0;
      final mock = MockClient((_) async {
        requests++;
        return http.Response('{}', 200);
      });
      expect(
        () => buildTrialAnalysisClient(
          _settings,
          httpClient: mock,
          enabled: false,
        ),
        throwsStateError,
      );
      expect(requests, 0);
    });

    test('المخزن خارج البوابة: يمسح ولا يقرأ ولا يكتب', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.dev_endpoint.base_url.v1': 'https://tunnel.example.invalid',
        'isghaa.dev_endpoint.api_key.v1': 'test-dev-key-not-real',
      });
      const store = SharedPrefsDevEndpointStore(enabled: false);
      final loaded = await store.load();
      expect(loaded.isConfigured, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('isghaa.dev_endpoint.base_url.v1'), isNull);
      expect(prefs.getString('isghaa.dev_endpoint.api_key.v1'), isNull);

      await store.save(_settings);
      expect(prefs.getString('isghaa.dev_endpoint.base_url.v1'), isNull);
      expect(prefs.getString('isghaa.dev_endpoint.api_key.v1'), isNull);
    });

    test(
      'جرد الخصوصية في النسخة العادية بلا إدخالي التجربة، والنسخ يستثنيهما',
      () async {
        SharedPreferences.setMockInitialValues({
          'isghaa.dev_endpoint.base_url.v1': 'https://tunnel.example.invalid',
          'isghaa.dev_endpoint.api_key.v1': 'test-dev-key-not-real',
        });
        final prefs = await SharedPreferences.getInstance();
        final release = inventoryLocalData(prefs, includeDevSecrets: false);
        expect(
          release.entries.map((e) => e.item.key),
          isNot(contains('isghaa.dev_endpoint.base_url.v1')),
        );
        expect(
          release.entries.map((e) => e.item.key),
          isNot(contains('isghaa.dev_endpoint.api_key.v1')),
        );
        expect(release.unknownKeys, isEmpty);
        // في بناء التجربة يظهران في الجرد (شفافية للمستخدم).
        final debug = inventoryLocalData(prefs, includeDevSecrets: true);
        expect(
          debug.entries.map((e) => e.item.key),
          contains('isghaa.dev_endpoint.api_key.v1'),
        );
        // والسجل نفسه يبقيهما خارج النسخة الاحتياطية دائمًا.
        for (final item in kLocalDataRegistry.where(
          (i) => i.key.startsWith('isghaa.dev_endpoint.'),
        )) {
          expect(item.inBackup, isFalse, reason: item.key);
        }
      },
    );

    testWidgets('التسميع خارج البوابة: يمسح إعداد التجربة ولا يعرضه', (
      tester,
    ) async {
      final data = quranData;
      final store = MemoryDevEndpointStore(_settings);
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TasmeeSessionView(
              data: data,
              devEndpointStore: store,
              devTunnelEnabled: false,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      // الإعداد القديم مُسح بدل قراءته/استخدامه.
      expect(store.clearCount, greaterThanOrEqualTo(1));
      expect(store.current.isConfigured, isFalse);
      expect(find.textContaining('خادم تجربة'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      expect(find.textContaining('خادم تجربة'), findsNothing);
      expect(find.textContaining('Kaggle'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('عميل الباك إند في release: https فقط وفشل مغلق', () {
    AnalysisClient client(Uri base, {required bool allowHttp}) {
      return AnalysisClient(
        baseUrl: base,
        allowInsecureHttp: allowHttp,
        httpClient: MockClient((_) async {
          fail('لا يجب أن يخرج أي طلب');
        }),
      );
    }

    test('عنوان http مرفوض خارج debug قبل أي طلب', () async {
      final c = client(
        Uri.parse('http://backend.example.invalid:8000'),
        allowHttp: false,
      );
      await expectLater(
        c.health(),
        throwsA(
          isA<AnalysisClientException>().having(
            (e) => e.code,
            'code',
            'BACKEND_NOT_CONFIGURED',
          ),
        ),
      );
      await expectLater(
        c.submitBytes(
          bytes: [1, 2, 3],
          filename: 'tasmee.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        ),
        throwsA(isA<AnalysisClientException>()),
      );
    });

    test('عنوان فارغ (release بلا dart-define) مرفوض قبل أي طلب', () async {
      final c = client(Uri.parse(''), allowHttp: false);
      await expectLater(c.health(), throwsA(isA<AnalysisClientException>()));
      await expectLater(
        c.getJob('job-1'),
        throwsA(isA<AnalysisClientException>()),
      );
    });

    test('https يعمل ولا يتبع إعادة التوجيه', () async {
      late http.BaseRequest seen;
      final c = AnalysisClient(
        baseUrl: Uri.parse('https://backend.example.invalid'),
        allowInsecureHttp: false,
        apiToken: 'test-token-not-real',
        httpClient: MockClient((request) async {
          seen = request;
          return http.Response(
            jsonEncode({
              'status': 'ok',
              'model_name': 'fake',
              'is_fake_model': true,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final health = await c.health();
      expect(health.status, 'ok');
      expect(seen.followRedirects, isFalse);
    });
  });

  group('إعدادات منصات release (فحص ثابت للملفات)', () {
    String read(String path) => File(path).readAsStringSync();

    test('أندرويد: cleartext مغلق، لا نسخ احتياطي تلقائي، لا debuggable', () {
      final manifest = read('android/app/src/main/AndroidManifest.xml');
      expect(manifest, contains('android:usesCleartextTraffic="false"'));
      expect(manifest, contains('android:allowBackup="false"'));
      // سمة مكررة في عنصر واحد XML غير صالح ويكسر بناء أندرويد.
      expect('android:allowBackup='.allMatches(manifest).length, 1);
      expect('android:usesCleartextTraffic='.allMatches(manifest).length, 1);
      expect(manifest, isNot(contains('android:debuggable')));
      expect(manifest, contains('android:label="إصغاء"'));
      // Debug وحده يفتح cleartext للباك إند المحلي، وبـtools:replace
      // صريح وإلا فشل دمج المانيفست ضد false في main (كسر بناء APK).
      final debugManifest = read('android/app/src/debug/AndroidManifest.xml');
      expect(debugManifest, contains('android:usesCleartextTraffic="true"'));
      expect(
        debugManifest,
        contains('tools:replace="android:usesCleartextTraffic"'),
      );
      // مستقبلات الإشعارات غير مصدّرة.
      expect(
        'android:exported="false"'.allMatches(manifest).length,
        greaterThanOrEqualTo(2),
      );
    });

    test('iOS: لا استثناء ATS، وأوصاف إذن الميكروفون/الموقع موجودة', () {
      final plist = read('ios/Runner/Info.plist');
      expect(plist, isNot(contains('<key>NSAppTransportSecurity</key>')));
      expect(plist, isNot(contains('NSAllowsArbitraryLoads')));
      expect(plist, contains('NSMicrophoneUsageDescription'));
      expect(plist, contains('NSLocationWhenInUseUsageDescription'));
      expect(plist, isNot(contains('NSLocationAlways')));
      expect(plist, contains('<string>إصغاء</string>'));
    });

    test('توقيع أندرويد: key.properties اختياري وموثق كـ placeholder', () {
      final gradle = read('android/app/build.gradle.kts');
      expect(gradle, contains('key.properties'));
      expect(gradle, contains('docs/release.md'));
      final gitignore = read('android/.gitignore');
      expect(gitignore, contains('key.properties'));
      expect(gitignore, contains('*.jks'));
      // لا أسرار توقيع مضمّنة في ملف البناء.
      expect(gradle, isNot(contains('storePassword = "')));
      expect(gradle, isNot(contains('keyPassword = "')));
      // CI يمنع الرجوع الصامت لتوقيع debug: غياب key.properties مع
      // ISGHAA_REQUIRE_RELEASE_SIGNING=1 فشل صريح لا بناء debug.
      expect(gradle, contains('ISGHAA_REQUIRE_RELEASE_SIGNING'));
      expect(gradle, contains('throw GradleException'));
    });

    test('APK تجربة release: split وتوقيع ثابت وversionCode متزايد', () {
      final workflow = read('../.github/workflows/android-release-apk.yml');
      // بناء release مقسّم لكل معمارية (AOT) لا universal debug.
      expect(workflow, contains('flutter build apk --release'));
      expect(workflow, contains('--split-per-abi'));
      expect(workflow, isNot(contains('flutter build apk --debug')));
      // التوقيع الثابت من أسرار Actions الأربعة فقط، بلا قيم في الشجرة.
      for (final secret in [
        'ISGHAA_RELEASE_KEYSTORE_BASE64',
        'ISGHAA_RELEASE_STORE_PASSWORD',
        'ISGHAA_RELEASE_KEY_ALIAS',
        'ISGHAA_RELEASE_KEY_PASSWORD',
      ]) {
        expect(workflow, contains('secrets.$secret'), reason: secret);
      }
      // غياب سر = فشل صريح، وحارس Gradle مفعّل في خطوة البناء.
      expect(workflow, contains('Missing Actions secret'));
      expect(workflow, contains('ISGHAA_REQUIRE_RELEASE_SIGNING: "1"'));
      // versionCode متزايد من رقم الـrun فوق قاعدة ثابتة لا تنخفض،
      // حتى يقبل كل بناء التحديث فوق سابقه.
      expect(workflow, contains('VERSION_CODE_BASE: "1000000"'));
      expect(workflow, contains('GITHUB_RUN_NUMBER'));
      expect(workflow, contains('--build-number='));
      // artifact منفصل واضح عن الـdebug، مع بصمات SHA-256.
      expect(workflow, contains('name: isghaa-release-trial-apks'));
      expect(workflow, contains('SHA256SUMS.txt'));
      expect(workflow, contains('app-arm64-v8a-release.apk'));
      // لا تشغيل على pull_request حيث الأسرار قرب كود غير موثوق
      // (الذكر في تعليق الترويسة مقصود؛ المحظور هو المُشغِّل نفسه).
      expect(workflow, isNot(contains('\n  pull_request')));
      expect(workflow, contains('branches: [main]'));
    });
  });
}
