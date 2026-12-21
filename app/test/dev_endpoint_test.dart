// SPDX-License-Identifier: AGPL-3.0-or-later
// اختبارات خادم تجربة التحليل المؤقت (lib/dev_endpoint.dart +
// trial_gate.dart): إدخال العنوان/المفتاح في نسخة التجربة، عميل
// الباك إند نفسه بعقده الحالي خلف بوابة X-API-Key، والافتراضي
// المغلق بلا إعداد. العناوين والمفاتيح هنا وهمية صراحة (.invalid)؛
// لا رابط ولا مفتاح حقيقي في الكود أو الاختبارات.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/dev_endpoint.dart';
import 'package:muaalem_app/device_identity.dart';
import 'package:muaalem_app/hifz_ai_signal.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wav_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _url = 'https://tunnel.example.invalid';
const _key = 'test-trial-key-not-real';
const _settings = DevEndpointSettings(baseUrl: _url, apiKey: _key);

http.Response _json(Object body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> _healthJson({
  bool modelReady = true,
  bool isFake = false,
  bool deviceAuth = true,
}) => {
  'status': 'ok',
  'version': '0.1.0',
  'model_backend': isFake ? 'fake' : 'muaalem',
  'model_name': isFake ? 'fake-deterministic-v1' : 'obadx/muaalem-model-v3_2',
  'is_fake_model': isFake,
  'store_backend': 'memory',
  'store_ok': true,
  'max_concurrency': 1,
  'queue_depth': 0,
  'running_jobs': 0,
  'daily_quota_minutes': 30.0,
  'device_auth_enabled': deviceAuth,
  'shared_token_enabled': false,
  'idempotency_supported': true,
  'model_ready': modelReady,
  'warmup_state': modelReady ? 'ready' : 'pending',
};

Map<String, dynamic> _registerJson() => {
  'device_id': 'a' * 32,
  'device_token': 'v1.test-device-token',
  'token_type': 'device',
  'issued_at': '2026-12-21T00:00:00+00:00',
  'expires_at': '2027-01-20T00:00:00+00:00',
  'expires_in_seconds': 2592000,
  'daily_quota_minutes': 30.0,
};

Map<String, dynamic> _submissionJson() => {
  'job_id': 'job-1',
  'status': 'queued',
  'priority': 'normal',
  'over_quota': false,
  'queue_position': 1,
  'poll_url': '/v1/jobs/job-1',
  'idempotent_replay': false,
  'quota': {
    'daily_limit_minutes': 30.0,
    'used_minutes': 0.5,
    'remaining_minutes': 29.5,
    'over_quota': false,
    'quota_day': '2026-12-21',
  },
  'message_ar': 'استُلم طلبك ودخل طابور التحليل.',
  'message_en': 'queued',
};

Map<String, dynamic> _jobJson() => {
  'job_id': 'job-1',
  'status': 'succeeded',
  'priority': 'normal',
  'over_quota': false,
  'request': {
    'surah': 1,
    'ayah_start': 1,
    'ayah_end': 7,
    'riwaya': 'hafs',
    'duration_seconds': 2.0,
  },
  'result': {
    'model_name': 'obadx/muaalem-model-v3_2',
    'is_fake': false,
    'contract_version': 3,
    'summary': {
      'range_ayah_count': 7,
      'total_errors': 0,
      'certain_errors': 0,
      'uncertain_errors': 0,
      'high_severity_certain_errors': 0,
      'reference_word_count': 29,
      'coverage_ratio': 1.0,
    },
    'warnings': <dynamic>[],
    'errors': <dynamic>[],
  },
  'error': null,
  'audio_deleted': true,
  'created_at': '2026-12-21T00:00:00+00:00',
  'started_at': null,
  'finished_at': null,
};

AnalysisClient _trialClient(
  MockClient mock, {
  DevEndpointSettings settings = _settings,
  DeviceTokenStore? deviceTokenStore,
}) => buildTrialAnalysisClient(
  settings,
  httpClient: mock,
  deviceTokenStore: deviceTokenStore ?? MemoryDeviceTokenStore(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('تحقق العنوان والإعدادات', () {
    test('https صالح، والشرطة الأخيرة تُنظَّف', () {
      expect(DevEndpointSettings.validateBaseUrl(_url), isNull);
      expect(
        const DevEndpointSettings(
          baseUrl: '$_url/',
          apiKey: _key,
        ).normalizedBaseUrl.toString(),
        _url,
      );
      expect(_settings.isConfigured, isTrue);
      expect(const DevEndpointSettings().isConfigured, isFalse);
    });

    test('عناوين غير صالحة تُرفض برسالة عربية', () {
      for (final bad in [
        '',
        '   ',
        'http://tunnel.example.invalid', // http ممنوع: صوت ومفتاح
        'tunnel.example.invalid', // بلا scheme
        'ftp://tunnel.example.invalid',
        'https://', // بلا مضيف
        'https://user:pass@tunnel.example.invalid', // اعتماد مضمّن
        'https://tunnel.example.invalid/?x=1', // query
        'https://tunnel.example.invalid/#frag', // fragment
        'https://tunnel .example.invalid', // مسافة
      ]) {
        expect(
          DevEndpointSettings.validateBaseUrl(bad),
          isNotNull,
          reason: 'يجب رفض: "$bad"',
        );
        expect(
          DevEndpointSettings(baseUrl: bad, apiKey: _key).isConfigured,
          isFalse,
          reason: 'لا يُعد مضبوطًا: "$bad"',
        );
      }
      expect(DevEndpointSettings.validateApiKey('  '), isNotNull);
      expect(DevEndpointSettings.validateApiKey(_key), isNull);
    });

    test('toString لا يكشف العنوان ولا المفتاح', () {
      expect(_settings.toString(), isNot(contains(_url)));
      expect(_settings.toString(), isNot(contains(_key)));
    });

    test('بناء عميل بعنوان غير صالح أو بلا مفتاح يرمي قبل أي شبكة', () {
      var requests = 0;
      final mock = MockClient((_) async {
        requests++;
        return _json({}, 200);
      });
      expect(
        () => buildTrialAnalysisClient(
          const DevEndpointSettings(
            baseUrl: 'http://tunnel.example.invalid',
            apiKey: _key,
          ),
          httpClient: mock,
        ),
        throwsArgumentError,
      );
      expect(
        () => buildTrialAnalysisClient(
          const DevEndpointSettings(baseUrl: _url),
          httpClient: mock,
        ),
        throwsArgumentError,
      );
      expect(requests, 0);
    });

    test('خارج بوابة البناء: بناء العميل مرفوض قبل أي طلب', () {
      var requests = 0;
      final mock = MockClient((_) async {
        requests++;
        return _json({}, 200);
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
  });

  group('عميل التجربة: عقد الباك إند خلف بوابة المفتاح', () {
    test('الصحة تحمل مفتاح البوابة وتقرأ جاهزية النموذج', () async {
      late http.BaseRequest seen;
      final client = _trialClient(
        MockClient((request) async {
          seen = request;
          return _json(_healthJson(modelReady: false), 200);
        }),
      );
      addTearDown(client.close);
      final health = await client.health();
      expect(seen.url.path, '/health');
      expect(seen.headers['x-api-key'], _key);
      expect(seen.headers.containsKey('authorization'), isFalse);
      expect(health.status, 'ok');
      expect(health.modelReady, isFalse);
      expect(health.warmupState, 'pending');
      expect(health.isFakeModel, isFalse);
      expect(health.deviceAuthEnabled, isTrue);
    });

    test('تسجيل وتحليل ومتابعة: مفتاح البوابة وتوكن الجهاز معًا', () async {
      final seen = <http.BaseRequest>[];
      final client = _trialClient(
        MockClient((request) async {
          seen.add(request);
          return switch (request.url.path) {
            '/v1/devices/register' => _json(_registerJson(), 201),
            '/v1/analyze' => _json(_submissionJson(), 202),
            '/v1/jobs/job-1' => _json(_jobJson(), 200),
            _ => _json({}, 404),
          };
        }),
      );
      addTearDown(client.close);
      final submission = await client.submitBytes(
        bytes: [1, 2, 3],
        filename: 'tasmee.wav',
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(submission.jobId, 'job-1');
      final job = await client.pollJob(submission.jobId);
      expect(job.status, AnalysisJobStatus.succeeded);
      expect(job.report?.isExperimental, isFalse);
      expect(seen.map((r) => r.url.path), [
        '/v1/devices/register',
        '/v1/analyze',
        '/v1/jobs/job-1',
      ]);
      for (final request in seen) {
        expect(request.headers['x-api-key'], _key, reason: request.url.path);
      }
      // التسجيل بلا توكن جهاز (هو من يسكّه)، والتحليل/المتابعة به.
      expect(seen[0].headers.containsKey('authorization'), isFalse);
      expect(seen[1].headers['authorization'], 'Bearer v1.test-device-token');
      expect(seen[2].headers['authorization'], 'Bearer v1.test-device-token');
      expect(seen[1].headers['idempotency-key'], isNotEmpty);
    });

    test('رفض مفتاح البوابة 401 لا يعيد تسجيل الجهاز', () async {
      var registers = 0;
      final store = MemoryDeviceTokenStore(
        DeviceIdentity(
          deviceId: 'a' * 32,
          token: 'v1.stored-token',
          expiresAt: DateTime.now().add(const Duration(days: 1)),
        ),
      );
      final client = _trialClient(
        MockClient((request) async {
          if (request.url.path == '/v1/devices/register') registers++;
          return _json({
            'detail': {
              'code': 'TRIAL_KEY_REJECTED',
              'message_ar': 'رفض خادم التجربة المفتاح.',
              'message_en': 'The trial server rejected the key.',
            },
          }, 401);
        }),
        deviceTokenStore: store,
      );
      addTearDown(client.close);
      await expectLater(
        client.submitBytes(
          bytes: [1],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 1,
        ),
        throwsA(
          isA<AnalysisClientException>()
              .having((e) => e.code, 'code', 'TRIAL_KEY_REJECTED')
              .having((e) => e.kind, 'kind', AnalysisErrorKind.unauthorized)
              .having((e) => e.canRetryManually, 'canRetry', isFalse),
        ),
      );
      expect(registers, 0);
    });

    test('بلا إعداد محفوظ: لا عميل ولا شبكة', () async {
      var requests = 0;
      final client = await loadTrialAnalysisClient(
        store: MemoryDevEndpointStore(),
        httpClient: MockClient((_) async {
          requests++;
          return _json({}, 200);
        }),
      );
      expect(client, isNull);
      expect(requests, 0);
    });

    test('خارج البوابة: null ومسح الإعداد القديم', () async {
      final store = MemoryDevEndpointStore(_settings);
      final client = await loadTrialAnalysisClient(
        store: store,
        enabled: false,
      );
      expect(client, isNull);
      expect(store.clearCount, 1);
      expect(store.current.isConfigured, isFalse);
    });
  });

  group('المخزن المحلي: المفتاح في المخزن الآمن', () {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final secureValues = <String, String>{};

    setUp(() {
      secureValues.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = (call.arguments as Map).cast<String, Object?>();
            switch (call.method) {
              case 'write':
                secureValues[args['key']! as String] = args['value']! as String;
                return null;
              case 'read':
                return secureValues[args['key']! as String];
              case 'delete':
                secureValues.remove(args['key']! as String);
                return null;
              default:
                return null;
            }
          });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('حفظ وقراءة ومسح: المفتاح آمن لا في التفضيلات', () async {
      SharedPreferences.setMockInitialValues({});
      const store = SharedPrefsDevEndpointStore(enabled: true);
      await store.save(_settings);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('isghaa.dev_endpoint.base_url.v1'), _url);
      expect(prefs.getString('isghaa.dev_endpoint.api_key.v1'), isNull);
      expect(secureValues[kTrialEndpointApiKeyStorageKey], _key);
      expect(await store.load(), _settings);

      await store.clear();
      expect(prefs.getString('isghaa.dev_endpoint.base_url.v1'), isNull);
      expect(secureValues, isEmpty);
      expect((await store.load()).isConfigured, isFalse);
    });

    test('مفتاح قديم في التفضيلات يُرحَّل للمخزن الآمن ويُمسح', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.dev_endpoint.base_url.v1': _url,
        'isghaa.dev_endpoint.api_key.v1': _key,
      });
      const store = SharedPrefsDevEndpointStore(enabled: true);
      expect(await store.load(), _settings);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('isghaa.dev_endpoint.api_key.v1'), isNull);
      expect(secureValues[kTrialEndpointApiKeyStorageKey], _key);
    });

    test('خارج البوابة: قراءة تمسح وحفظ لا يكتب', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.dev_endpoint.base_url.v1': _url,
        'isghaa.dev_endpoint.api_key.v1': _key,
      });
      secureValues[kTrialEndpointApiKeyStorageKey] = _key;
      const store = SharedPrefsDevEndpointStore(enabled: false);
      expect((await store.load()).isConfigured, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('isghaa.dev_endpoint.base_url.v1'), isNull);
      expect(prefs.getString('isghaa.dev_endpoint.api_key.v1'), isNull);
      expect(secureValues, isEmpty);

      await store.save(_settings);
      expect(prefs.getString('isghaa.dev_endpoint.base_url.v1'), isNull);
      expect(secureValues, isEmpty);
    });
  });

  group('شاشة إعدادات التجربة', () {
    Widget wrap(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

    testWidgets('شرح واضح وحفظ واختبار اتصال ناجح', (tester) async {
      final store = MemoryDevEndpointStore();
      DevEndpointSettings? changed;
      await tester.pumpWidget(
        wrap(
          DevEndpointSettingsView(
            store: store,
            onChanged: (s) => changed = s,
            clientFactory: (settings) => _trialClient(
              MockClient((_) async => _json(_healthJson(), 200)),
              settings: settings,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('خادم تجربة التحليل (Kaggle، مؤقت)'), findsOneWidget);
      expect(find.textContaining('بلا ذلك لا يُرفع تسجيلك'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('devEndpointUrlField')),
        _url,
      );
      await tester.enterText(
        find.byKey(const ValueKey('devEndpointKeyField')),
        _key,
      );
      await tester.tap(find.byKey(const ValueKey('devEndpointSave')));
      await tester.pump();
      expect(store.current, _settings);
      expect(changed, _settings);
      expect(find.textContaining('حُفظ العنوان والمفتاح'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('devEndpointTest')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('devEndpointTest')));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.textContaining('متصل: خادم التجربة حي'), findsOneWidget);
      expect(find.textContaining('obadx/muaalem-model-v3_2'), findsOneWidget);
    });

    testWidgets('نموذج يُحمَّل ووهمي: رسائل صادقة لا نجاح كاذب', (
      tester,
    ) async {
      var fake = false;
      final store = MemoryDevEndpointStore(_settings);
      await tester.pumpWidget(
        wrap(
          DevEndpointSettingsView(
            store: store,
            clientFactory: (settings) => _trialClient(
              MockClient(
                (_) async =>
                    _json(_healthJson(modelReady: fake, isFake: fake), 200),
              ),
              settings: settings,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('devEndpointTest')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('devEndpointTest')));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.textContaining('النموذج ما زال يُحمَّل'), findsOneWidget);
      expect(find.textContaining('متصل:'), findsNothing);

      fake = true;
      await tester.ensureVisible(find.byKey(const ValueKey('devEndpointTest')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('devEndpointTest')));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.textContaining('نموذج وهمي تجريبي موسوم'), findsOneWidget);
      expect(find.textContaining('متصل:'), findsNothing);
    });

    testWidgets('مسح يفرّغ الحقول والمخزن', (tester) async {
      final store = MemoryDevEndpointStore(_settings);
      await tester.pumpWidget(wrap(DevEndpointSettingsView(store: store)));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('devEndpointClear')));
      await tester.pump();
      expect(store.current.isConfigured, isFalse);
      expect(find.textContaining('مُسح العنوان والمفتاح'), findsOneWidget);
    });
  });

  group('التسميع عبر خادم التجربة', () {
    late QuranData data;
    setUpAll(() async {
      data = await QuranData.load();
    });

    testWidgets('زر موسوم بالتجربة، نتيجة معروضة، ولا أثر في خطة الحفظ', (
      tester,
    ) async {
      late Directory dir;
      late File file;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('isghaa_trial_');
        file = File('${dir.path}/tasmee.wav');
        await file.writeAsBytes(encodeWavPcm16(Int16List(32000)));
      });
      final recording = RecordingController(
        recorder: FakeRecorder(filePath: file.path),
        playback: FakePlayback(),
      );
      addTearDown(() async {
        recording.dispose();
        await dir.delete(recursive: true);
      });
      var aiPlanCalls = 0;
      final seenPaths = <String>[];
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TasmeeSessionView(
              data: data,
              recordingController: recording,
              // متحكم عنوان بناء بلا خادم: التجربة وحدها تعمل.
              analysisController: AnalysisController(
                AnalysisClient(baseUrl: Uri.parse('')),
              ),
              devEndpointStore: MemoryDevEndpointStore(_settings),
              devClientFactory: (settings) => _trialClient(
                MockClient((request) async {
                  seenPaths.add(request.url.path);
                  expect(request.headers['x-api-key'], _key);
                  return switch (request.url.path) {
                    '/v1/devices/register' => _json(_registerJson(), 201),
                    '/v1/analyze' => _json(_submissionJson(), 202),
                    '/v1/jobs/job-1' => _json(_jobJson(), 200),
                    _ => _json({}, 404),
                  };
                }),
                settings: settings,
              ),
              onAiAnalysisResult: (job) async {
                aiPlanCalls++;
                return AiPlanFeedback.recorded;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      expect(
        find.textContaining('التحليل عبر خادم تجربة مؤقت'),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeRecordButton')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeRecordButton')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tasmeeRecordButton')));
      for (
        var i = 0;
        i < 30 &&
            find.byKey(const ValueKey('tasmeeAnalyze')).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.text('حلّل تلاوتي (خادم تجربة مؤقت)'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('tasmeeAnalyze')));
      await tester.tap(find.byKey(const ValueKey('tasmeeAnalyze')));
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
        if (find.textContaining('اكتمل التحليل').evaluate().isNotEmpty) {
          break;
        }
      }
      expect(seenPaths, [
        '/v1/devices/register',
        '/v1/analyze',
        '/v1/jobs/job-1',
      ]);
      expect(find.textContaining('اكتمل التحليل'), findsWidgets);
      // نتيجة التجربة لا تغذّي خطة الحفظ أبدًا.
      expect(aiPlanCalls, 0);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
