// SPDX-License-Identifier: AGPL-3.0-or-later
// اختبارات خيار نفق تطوير Kaggle المؤقت (lib/dev_endpoint.dart).
// العناوين والمفاتيح هنا وهمية صراحة (.invalid)؛ لا رابط ولا مفتاح
// حقيقي في الكود أو الاختبارات.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/dev_endpoint.dart';

const _url = 'https://tunnel.example.invalid';
const _key = 'test-dev-key-not-real';
const _settings = DevEndpointSettings(baseUrl: _url, apiKey: _key);

http.Response _json(Object body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> _healthJson() => {
  'ok': true,
  'model': 'fake/model-for-tests',
  'device': 'cuda',
  'dtype': 'float16',
  'load_seconds': 12.5,
  'temporary': true,
  'note': 'Dev tunnel inside a Kaggle session; dies with it.',
};

Map<String, dynamic> _analyzeJson() => {
  'ok': true,
  'model': 'fake/model-for-tests',
  'device': 'cuda',
  'dtype': 'float16',
  'surah': 1,
  'ayah_start': 1,
  'ayah_end': 7,
  'riwaya': 'hafs',
  'audio_seconds': 9.5,
  'latency_ms': 123,
  'predicted_phonemes': 'predicted-ph',
  'reference_phonemes': 'reference-ph',
  'errors': [
    {
      'uthmani_pos': [3, 4],
      'ph_pos': [10, 11],
      'error_type': 'tajweed',
      'speech_error_type': 'replace',
      'expected_ph': 'expected-ph',
      // اسم الخادم الفعلي بخطئه الإملائي في المكتبة.
      'preditected_ph': 'predicted-ph',
      'expected_len': 2,
      'predicted_len': 1,
      'expected_tashkeel': null,
      'predicted_tashkeel': null,
      'ref_tajweed_rules': <dynamic>[],
    },
  ],
  'error_count': 1,
  'sifat_count': 4,
  'advisory_ar': 'إشعار AI من الخادم للاختبار.',
  'advisory_en': 'AI advisory from the server (test).',
};

DevTunnelClient _client(MockClient mock, [DevEndpointSettings? settings]) =>
    DevTunnelClient(settings ?? _settings, httpClient: mock);

void main() {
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
    });

    test('بناء عميل بعنوان غير صالح يرمي قبل أي شبكة', () {
      expect(
        () => DevTunnelClient(
          const DevEndpointSettings(
            baseUrl: 'http://tunnel.example.invalid',
            apiKey: _key,
          ),
        ),
        throwsArgumentError,
      );
    });

    test('المفتاح والرابط لا يظهران في toString أبدًا', () {
      expect(_settings.toString(), isNot(contains(_key)));
      expect(_settings.toString(), isNot(contains(_url)));
    });

    test('حفظ محلي ومسح عبر المخزن', () async {
      final store = MemoryDevEndpointStore();
      expect((await store.load()).isConfigured, isFalse);
      expect(await loadDevTunnelClient(store: store), isNull);

      await store.save(_settings);
      expect(await store.load(), _settings);
      final client = await loadDevTunnelClient(
        store: store,
        httpClient: MockClient((_) async => _json(_healthJson(), 200)),
      );
      expect(client, isNotNull);
      expect(client!.baseUrl.toString(), _url);

      await store.clear();
      expect((await store.load()).isConfigured, isFalse);
      expect(store.clearCount, 1);
    });
  });

  group('عميل النفق عبر MockClient', () {
    test('health بلا مصادقة: لا هيدر مفتاح، وحقول مؤقتة واضحة', () async {
      late http.BaseRequest seen;
      final mock = MockClient((request) async {
        seen = request;
        return _json(_healthJson(), 200);
      });
      final health = await _client(mock).health();
      expect(seen.method, 'GET');
      expect(seen.url.toString(), '$_url/health');
      expect(seen.headers.containsKey('x-api-key'), isFalse);
      expect(health.ok, isTrue);
      expect(health.device, 'cuda');
      expect(health.dtype, 'float16');
      expect(health.loadSeconds, 12.5);
      expect(health.temporary, isTrue);
    });

    test('تحليل ناجح: multipart وحفص ومفتاح، وفونيمات وأخطاء وإشعار', () async {
      late http.BaseRequest seen;
      final mock = MockClient((request) async {
        seen = request;
        return _json(_analyzeJson(), 200);
      });
      final result = await _client(mock).analyzeBytes(
        bytes: [1, 2, 3],
        filename: 'tasmee.wav',
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(seen.method, 'POST');
      expect(seen.url.toString(), '$_url/analyze');
      expect(seen.headers['x-api-key'], _key);
      final body = (seen as http.Request).body;
      expect(body, contains('name="file"'));
      expect(body, contains('filename="tasmee.wav"'));
      expect(body, contains('name="surah"'));
      expect(body, contains('name="ayah_start"'));
      expect(body, contains('name="ayah_end"'));
      expect(body, contains('name="riwaya"'));
      expect(body, contains('hafs'));

      expect(result.ok, isTrue);
      expect(result.latencyMs, 123);
      expect(result.audioSeconds, 9.5);
      expect(result.predictedPhonemes, 'predicted-ph');
      expect(result.referencePhonemes, 'reference-ph');
      expect(result.errorCount, 1);
      expect(result.sifatCount, 4);
      expect(result.advisoryAr, contains('إشعار AI'));
      final error = result.errors.single;
      expect(error.errorType, 'tajweed');
      expect(error.speechErrorType, 'replace');
      expect(error.expectedPhonemes, 'expected-ph');
      // preditected_ph من الخادم يُقرأ رغم الخطأ الإملائي.
      expect(error.predictedPhonemes, 'predicted-ph');
      expect(error.uthmaniPos, [3, 4]);
      expect(error.raw['ref_tajweed_rules'], isEmpty);
    });

    test('غياب إشعار AI من الرد يعرض الاحتياطي المحلي', () async {
      final json = _analyzeJson()..remove('advisory_ar');
      final mock = MockClient((_) async => _json(json, 200));
      final result = await _client(mock).analyzeBytes(
        bytes: [1],
        filename: 'a.wav',
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(result.advisoryAr, kDevAiAdvisoryAr);
    });

    test('401 يتحول DevUnauthorizedException عربيًا', () async {
      final mock = MockClient(
        (_) async => _json({'detail': 'invalid API key'}, 401),
      );
      await expectLater(
        _client(mock).analyzeBytes(
          bytes: [1],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        ),
        throwsA(
          isA<DevUnauthorizedException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.messageAr, 'messageAr', contains('401')),
        ),
      );
    });

    test('رواية غير حفص تُرفض محليًا قبل أي طلب شبكة', () async {
      var called = false;
      final mock = MockClient((_) async {
        called = true;
        return _json(_analyzeJson(), 200);
      });
      await expectLater(
        _client(mock).analyzeBytes(
          bytes: [1],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
          riwaya: 'warsh',
        ),
        throwsArgumentError,
      );
      expect(called, isFalse);
    });

    test('بلا مفتاح: رفض محلي قبل أي طلب شبكة', () async {
      var called = false;
      final mock = MockClient((_) async {
        called = true;
        return _json(_analyzeJson(), 200);
      });
      await expectLater(
        _client(mock, const DevEndpointSettings(baseUrl: _url)).analyzeBytes(
          bytes: [1],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        ),
        throwsA(
          isA<AnalysisClientException>().having(
            (e) => e.code,
            'code',
            'DEV_API_KEY_MISSING',
          ),
        ),
      );
      expect(called, isFalse);
    });

    test('تعذر الوصول (مات النفق): DevNetworkException عربي', () async {
      final mock = MockClient(
        (_) async => throw const SocketException('no route'),
      );
      await expectLater(
        _client(mock).health(),
        throwsA(
          isA<DevNetworkException>().having(
            (e) => e.messageAr,
            'messageAr',
            contains('Kaggle'),
          ),
        ),
      );
    });

    test('خطأ FastAPI نصي 422 يحتفظ بالحالة والتفصيل', () async {
      final mock = MockClient(
        (_) async =>
            _json({'detail': 'AI correction supports Hafs only for now'}, 422),
      );
      await expectLater(
        _client(mock).analyzeBytes(
          bytes: [1],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        ),
        throwsA(
          isA<AnalysisClientException>()
              .having((e) => e.statusCode, 'statusCode', 422)
              .having((e) => e.messageEn, 'messageEn', contains('Hafs')),
        ),
      );
    });
  });

  group('ويدجت الإعدادات RTL', () {
    Widget wrap(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

    testWidgets('حفظ محلي ثم اختبار اتصال ناجح ثم مسح', (tester) async {
      final store = MemoryDevEndpointStore();
      DevEndpointSettings? changed;
      var cleared = false;
      final mock = MockClient((_) async => _json(_healthJson(), 200));
      await tester.pumpWidget(
        wrap(
          DevEndpointSettingsView(
            store: store,
            clientFactory: (s) => DevTunnelClient(s, httpClient: mock),
            onChanged: (s) {
              if (s == null) {
                cleared = true;
              } else {
                changed = s;
              }
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('نفق تطوير Kaggle (مؤقت)'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('devEndpointUrlField')),
        _url,
      );
      await tester.enterText(
        find.byKey(const ValueKey('devEndpointKeyField')),
        _key,
      );
      await tester.tap(find.byKey(const ValueKey('devEndpointSave')));
      await tester.pumpAndSettle();
      expect(store.current, _settings);
      expect(changed, _settings);
      expect(find.textContaining('على هذا الجهاز فقط'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('devEndpointTest')));
      await tester.pumpAndSettle();
      expect(find.textContaining('النفق حي'), findsOneWidget);
      // صدق الاختبار: الصحة لا تتحقق من المفتاح.
      expect(find.textContaining('لا يتحقق من المفتاح'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('devEndpointClear')));
      await tester.pumpAndSettle();
      expect(store.current.isConfigured, isFalse);
      expect(cleared, isTrue);
      expect(find.textContaining('مُسح العنوان والمفتاح'), findsOneWidget);
    });

    testWidgets('عنوان http يُرفض في الويدجت ولا يُحفظ', (tester) async {
      final store = MemoryDevEndpointStore();
      await tester.pumpWidget(wrap(DevEndpointSettingsView(store: store)));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('devEndpointUrlField')),
        'http://tunnel.example.invalid',
      );
      await tester.enterText(
        find.byKey(const ValueKey('devEndpointKeyField')),
        _key,
      );
      await tester.tap(find.byKey(const ValueKey('devEndpointSave')));
      await tester.pumpAndSettle();
      expect(store.saveCount, 0);
      expect(find.textContaining('https://'), findsWidgets);
    });

    testWidgets('إعدادات محفوظة تُحمَّل في الحقول عند الفتح', (tester) async {
      final store = MemoryDevEndpointStore(_settings);
      await tester.pumpWidget(wrap(DevEndpointSettingsView(store: store)));
      await tester.pumpAndSettle();
      final urlField = tester.widget<TextField>(
        find.byKey(const ValueKey('devEndpointUrlField')),
      );
      expect(urlField.controller!.text, _url);
      expect(find.byKey(const ValueKey('devEndpointClear')), findsOneWidget);
    });
  });

  group('مراجعة أمان وحدود النفق', () {
    test('عنوان بشرطة عكسية أو منفذ خارج النطاق يُرفض', () {
      expect(
        DevEndpointSettings.validateBaseUrl(
          r'https://tunnel.example.invalid\@evil.example.invalid',
        ),
        isNotNull,
      );
      expect(
        DevEndpointSettings.validateBaseUrl(
          'https://tunnel.example.invalid:99999',
        ),
        isNotNull,
      );
    });

    test('أعداد آيات السور كاملة ومجموعها 6236', () {
      expect(kDevAyahCounts, hasLength(114));
      expect(kDevAyahCounts.fold<int>(0, (a, b) => a + b), 6236);
      expect(kDevAyahCounts.first, 7);
      expect(kDevAyahCounts[1], 286);
      expect(kDevAyahCounts.last, 6);
    });

    test('نهاية نطاق تتجاوز آيات السورة تُرفض قبل الشبكة', () async {
      var called = false;
      final mock = MockClient((_) async {
        called = true;
        return _json(_analyzeJson(), 200);
      });
      await expectLater(
        _client(mock).analyzeBytes(
          bytes: [1],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 8,
        ),
        throwsArgumentError,
      );
      expect(called, isFalse);
    });

    test('صوت فارغ أو أكبر من حد النفق يُرفض قبل الشبكة', () async {
      var called = false;
      final mock = MockClient((_) async {
        called = true;
        return _json(_analyzeJson(), 200);
      });
      await expectLater(
        _client(mock).analyzeBytes(
          bytes: const [],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 1,
        ),
        throwsArgumentError,
      );
      await expectLater(
        _client(mock).analyzeBytes(
          bytes: Uint8List(kDevMaxUploadBytes + 1),
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 1,
        ),
        throwsArgumentError,
      );
      expect(called, isFalse);
    });

    test('رواية Hafs بمسافات وحروف كبيرة تُقبل وتُرسل hafs حرفيًا', () async {
      late http.BaseRequest seen;
      final mock = MockClient((request) async {
        seen = request;
        return _json(_analyzeJson(), 200);
      });
      await _client(mock).analyzeBytes(
        bytes: [1],
        filename: '/home/someone/rec.wav',
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
        riwaya: ' Hafs ',
      );
      final body = (seen as http.Request).body;
      expect(body, contains('hafs'));
      expect(body, isNot(contains('Hafs')));
      // اسم الملف بلا مسار جهاز.
      expect(body, contains('filename="rec.wav"'));
      expect(body, isNot(contains('/home/')));
      expect(seen.followRedirects, isFalse);
    });

    test('health لا يتبع إعادة توجيه', () async {
      late http.BaseRequest seen;
      final mock = MockClient((request) async {
        seen = request;
        return http.Response('', 307, headers: {'location': '$_url/health'});
      });
      await expectLater(
        _client(mock).health(),
        throwsA(
          isA<AnalysisClientException>().having(
            (e) => e.code,
            'code',
            'DEV_HTTP_307',
          ),
        ),
      );
      expect(seen.followRedirects, isFalse);
      expect(seen.headers.containsKey('x-api-key'), isFalse);
    });

    test('تفصيل خطأ يصدي المفتاح يُنقّى قبل العرض', () async {
      final mock = MockClient(
        (_) async => _json({'detail': 'failed with key $_key at $_url'}, 500),
      );
      await expectLater(
        _client(mock).analyzeBytes(
          bytes: [1],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 1,
        ),
        throwsA(
          isA<AnalysisClientException>()
              .having((e) => e.messageAr, 'messageAr', isNot(contains(_key)))
              .having((e) => e.messageEn, 'messageEn', isNot(contains(_key)))
              .having((e) => e.messageEn, 'messageEn', isNot(contains(_url))),
        ),
      );
    });

    test('رد أكبر من سقف الجسم يُقطع', () async {
      final mock = MockClient(
        (_) async => http.Response('x' * (kDevMaxResponseBytes + 1), 200),
      );
      await expectLater(
        _client(mock).health(),
        throwsA(
          isA<AnalysisClientException>().having(
            (e) => e.code,
            'code',
            'DEV_RESPONSE_TOO_LARGE',
          ),
        ),
      );
    });

    test('مهلة التحليل إجمالية واحدة', () async {
      final mock = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return _json(_analyzeJson(), 200);
      });
      final client = DevTunnelClient(
        _settings,
        httpClient: mock,
        analyzeTimeout: const Duration(milliseconds: 50),
      );
      await expectLater(
        client.analyzeBytes(
          bytes: [1],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 1,
        ),
        throwsA(isA<DevNetworkException>()),
      );
    });

    test('أنواع شاذة في الرد لا تنهار ولا تلغي إشعار AI', () {
      final result = DevAnalysisResult.fromJson({
        'ok': true,
        'errors': 'ليست قائمة',
        'advisory_ar': 42,
        'model': 7,
      });
      expect(result.errors, isEmpty);
      expect(result.advisoryAr, kDevAiAdvisoryAr);
      expect(result.model, '');
      final settings = DevEndpointSettings.fromJson({
        'base_url': 5,
        'api_key': true,
      });
      expect(settings.isConfigured, isFalse);
    });
  });
}
