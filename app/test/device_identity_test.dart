// SPDX-License-Identifier: AGPL-3.0-or-later
// هوية الجهاز جهة التطبيق: تسجيل كسول عند أول تحليل فقط، حفظ آمن
// قابل للاستبدال، إرفاق التوكن، إعادة تسجيل واحدة عند الانتهاء/
// الرفض، وفشل الشبكة — بعميل HTTP وهمي يحاكي عقد الباك إند
// (POST /v1/devices/register -> 201، و401 بأكواد DEVICE_TOKEN_*).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/device_identity.dart';

const _base = 'https://backend.test';
final _now = DateTime.utc(2026, 12, 19, 12);
const _token1 = 'v1.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.1.2.sig-one';
const _token2 = 'v1.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.1.2.sig-two';

http.Response _json(Object body, int status, {Map<String, String>? headers}) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json', ...?headers},
  );
}

Map<String, dynamic> _registerBody(String token) => {
  'device_id': 'a' * 32,
  'device_token': token,
  'token_type': 'device',
  'issued_at': '2026-12-19T12:00:00+00:00',
  'expires_at': '2027-01-18T12:00:00+00:00',
  'expires_in_seconds': 30 * 24 * 3600,
  'daily_quota_minutes': 30.0,
};

Map<String, dynamic> _submission() => {
  'job_id': 'job-1',
  'status': 'queued',
  'priority': 'normal',
  'over_quota': false,
  'queue_position': 1,
  'poll_url': '/v1/jobs/job-1',
  'quota': null,
  'message_ar': 'استُلم طلبك.',
  'message_en': 'queued',
};

Map<String, dynamic> _error(String code, String ar, String en) => {
  'detail': {'code': code, 'message_ar': ar, 'message_en': en},
};

/// باك إند وهمي بعدّادات وطلبات مسجلة، وسلوك قابل للضبط لكل مسار.
class _FakeBackend {
  int registerCalls = 0;
  int analyzeCalls = 0;
  int jobCalls = 0;
  final List<http.BaseRequest> requests = [];

  /// رد التسجيل بحسب رقم المحاولة (1-based)؛ الافتراضي نجاح بتوكن
  /// مختلف كل مرة.
  Future<http.Response> Function(int attempt)? onRegister;

  /// رد التحليل بحسب التوكن المرفق ورقم المحاولة.
  Future<http.Response> Function(String? auth, int attempt)? onAnalyze;
  Future<http.Response> Function(String? auth, int attempt)? onJob;

  MockClient get mock => MockClient((request) async {
    requests.add(request);
    switch (request.url.path) {
      case '/v1/devices/register':
        registerCalls++;
        if (onRegister != null) return onRegister!(registerCalls);
        return _json(
          _registerBody(registerCalls == 1 ? _token1 : _token2),
          201,
        );
      case '/v1/analyze':
        analyzeCalls++;
        if (onAnalyze != null) {
          return onAnalyze!(request.headers['authorization'], analyzeCalls);
        }
        return _json(_submission(), 202);
      case '/health':
        return _json({
          'status': 'ok',
          'version': '0.1.0',
          'model_backend': 'fake',
          'model_name': 'fake',
          'is_fake_model': true,
          'max_concurrency': 1,
          'queue_depth': 0,
          'running_jobs': 0,
          'daily_quota_minutes': 30.0,
          'device_auth_enabled': true,
        }, 200);
      default:
        if (request.url.path.startsWith('/v1/jobs/')) {
          jobCalls++;
          if (onJob != null) {
            return onJob!(request.headers['authorization'], jobCalls);
          }
          return _json({
            'job_id': 'job-1',
            'status': 'succeeded',
            'priority': 'normal',
            'over_quota': false,
            'request': null,
            'result': null,
            'error': null,
            'audio_deleted': true,
            'created_at': null,
            'started_at': null,
            'finished_at': null,
          }, 200);
        }
        return _json(_error('NOT_FOUND', 'غير موجود', 'not found'), 404);
    }
  });

  List<http.BaseRequest> get analyzeRequests => [
    for (final r in requests)
      if (r.url.path == '/v1/analyze') r,
  ];
}

AnalysisClient _client(
  _FakeBackend backend,
  MemoryDeviceTokenStore store, {
  String? apiToken,
  String? clientId,
}) => AnalysisClient(
  baseUrl: Uri.parse(_base),
  httpClient: backend.mock,
  apiToken: apiToken,
  clientId: clientId,
  deviceTokenStore: store,
  pollInterval: Duration.zero,
  delay: (_) async {},
  now: () => _now,
);

Future<AnalysisSubmission> _submit(AnalysisClient client) => client.submitBytes(
  bytes: [1, 2, 3],
  filename: 'tasmee.wav',
  surah: 1,
  ayahStart: 1,
  ayahEnd: 7,
);

DeviceIdentity _stored(String token, {DateTime? expiresAt}) => DeviceIdentity(
  deviceId: 'a' * 32,
  token: token,
  expiresAt: expiresAt ?? DateTime.utc(2027, 1, 18, 12),
);

void main() {
  group('تسجيل كسول عند أول تحليل فقط', () {
    test('أول تحليل: تسجيل واحد، حفظ، وإرفاق Bearer بلا X-Client-Id', () async {
      final backend = _FakeBackend();
      final store = MemoryDeviceTokenStore();
      final client = _client(backend, store, clientId: 'legacy-id');

      final submission = await _submit(client);

      expect(submission.jobId, 'job-1');
      expect(backend.registerCalls, 1);
      expect(backend.analyzeCalls, 1);
      // التسجيل بلا مصادقة وبلا جسم وبلا معرّف من عندنا.
      final register = backend.requests.first;
      expect(register.url.path, '/v1/devices/register');
      expect(register.method, 'POST');
      expect(register.headers.containsKey('authorization'), isFalse);
      expect(register.headers.containsKey('x-client-id'), isFalse);
      expect((register as http.Request).body, isEmpty);
      // التحليل بالتوكن وحده.
      final analyze = backend.analyzeRequests.single;
      expect(analyze.headers['authorization'], 'Bearer $_token1');
      expect(analyze.headers.containsKey('x-client-id'), isFalse);
      // وحُفظ محليًا لإعادة الاستخدام.
      expect(store.saveCount, 1);
      expect(store.current?.token, _token1);
      expect(store.current?.expiresAt, DateTime.utc(2027, 1, 18, 12));
    });

    test('بناء العميل وفحص الصحة لا يسجّلان شيئًا', () async {
      final backend = _FakeBackend();
      final store = MemoryDeviceTokenStore();
      final client = _client(backend, store);

      final health = await client.health();

      expect(health.deviceAuthEnabled, isTrue);
      expect(backend.registerCalls, 0);
      expect(store.loadCount, 0);
      expect(store.current, isNull);
    });

    test('طلب مرفوض محليًا (رواية غير حفص) لا يسجّل ولا يرفع', () async {
      final backend = _FakeBackend();
      final store = MemoryDeviceTokenStore();
      final client = _client(backend, store);

      await expectLater(
        client.submitBytes(
          bytes: [1],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
          riwaya: 'warsh',
        ),
        throwsArgumentError,
      );
      expect(backend.requests, isEmpty);
      expect(store.current, isNull);
    });

    test('تحليلان متزامنان أولان يتشاركان تسجيلًا واحدًا', () async {
      final backend = _FakeBackend();
      final gate = Completer<void>();
      backend.onRegister = (attempt) async {
        await gate.future;
        return _json(_registerBody(_token1), 201);
      };
      final store = MemoryDeviceTokenStore();
      final client = _client(backend, store);

      final first = _submit(client);
      // طلب ثانٍ مختلف المحتوى: المطابق تمامًا صار single-flight
      // لمنع الرفع المزدوج، وهنا المقصود مشاركة التسجيل فقط.
      final second = client.submitBytes(
        bytes: [4, 5, 6],
        filename: 'b.wav',
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await Future.wait([first, second]);

      expect(backend.registerCalls, 1);
      expect(backend.analyzeCalls, 2);
    });
  });

  group('إعادة استخدام الهوية المحفوظة', () {
    test('توكن محفوظ صالح: لا تسجيل، ويُرفق كما هو', () async {
      final backend = _FakeBackend();
      final store = MemoryDeviceTokenStore(_stored(_token1));
      final client = _client(backend, store);

      await _submit(client);
      await _submit(client);

      expect(backend.registerCalls, 0);
      expect(backend.analyzeCalls, 2);
      for (final r in backend.analyzeRequests) {
        expect(r.headers['authorization'], 'Bearer $_token1');
      }
    });

    test('جلسة جديدة بنفس المخزن تعيد الاستخدام بلا تسجيل', () async {
      final backend = _FakeBackend();
      final store = MemoryDeviceTokenStore();
      await _submit(_client(backend, store));
      await _submit(_client(backend, store));

      expect(backend.registerCalls, 1);
      expect(backend.analyzeCalls, 2);
    });

    test('متابعة مهمة بالتوكن المحفوظ بلا تسجيل', () async {
      final backend = _FakeBackend();
      final store = MemoryDeviceTokenStore(_stored(_token1));
      final client = _client(backend, store);

      final job = await client.getJob('job-1');

      expect(job.status, AnalysisJobStatus.succeeded);
      expect(backend.registerCalls, 0);
      expect(
        backend.requests.single.headers['authorization'],
        'Bearer $_token1',
      );
    });

    test('مسح من شاشة أخرى (حذف كل البيانات) يبطل ذاكرة العميل الحي', () async {
      final backend = _FakeBackend();
      final store = MemoryDeviceTokenStore(_stored(_token2));
      final client = _client(backend, store);
      await _submit(client); // الهوية الآن في ذاكرة العميل
      expect(backend.registerCalls, 0);

      // الإعدادات تمسح عبر نسخة مخزن أخرى فوق المخزن الآمن نفسه.
      await store.clear();

      await _submit(client);
      // لا إعادة استعمال للتوكن الممسوح: تسجيل جديد وتوكن جديد.
      expect(backend.registerCalls, 1);
      expect(
        backend.analyzeRequests.last.headers['authorization'],
        'Bearer $_token1', // توكن التسجيل الجديد من الباك الوهمي
      );
      expect(store.current, isNotNull);
    });

    test('مسح أثناء تسجيل جارٍ لا يبعث توكنًا بعد الحذف', () async {
      final backend = _FakeBackend();
      final gate = Completer<void>();
      backend.onRegister = (attempt) async {
        await gate.future;
        return _json(_registerBody(_token1), 201);
      };
      final store = MemoryDeviceTokenStore();
      final client = _client(backend, store);

      final pending = _submit(client);
      await Future<void>.delayed(Duration.zero);
      await store.clear(); // حذف كل البيانات أثناء التسجيل
      gate.complete();

      await expectLater(
        pending,
        throwsA(
          isA<AnalysisClientException>().having(
            (e) => e.code,
            'code',
            'DEVICE_IDENTITY_CLEARED',
          ),
        ),
      );
      expect(store.current, isNull); // لم يُحفظ شيء بعد المسح
      expect(backend.analyzeCalls, 0); // ولم يُرفع صوت
    });

    test('مسح الهوية: التحليل التالي يسجّل هوية جديدة', () async {
      final backend = _FakeBackend();
      final store = MemoryDeviceTokenStore(_stored(_token1));
      final client = _client(backend, store);

      await client.clearDeviceIdentity();
      expect(store.current, isNull);
      expect(backend.requests, isEmpty); // المسح بلا شبكة

      await _submit(client);
      expect(backend.registerCalls, 1);
    });
  });

  group('الانتهاء والرفض: إعادة تسجيل واحدة', () {
    test('توكن محفوظ منتهٍ: تسجيل قبل الرفع، رفع واحد بالجديد', () async {
      final backend = _FakeBackend();
      final store = MemoryDeviceTokenStore(
        _stored(_token1, expiresAt: _now.subtract(const Duration(days: 1))),
      );
      final client = _client(backend, store);

      await _submit(client);

      expect(backend.registerCalls, 1);
      expect(backend.analyzeCalls, 1);
      expect(
        backend.analyzeRequests.single.headers['authorization'],
        'Bearer $_token1', // التوكن الجديد من التسجيل
      );
      expect(store.current?.expiresAt, DateTime.utc(2027, 1, 18, 12));
    });

    test('توكن ينتهي خلال هامش الأمان يُعامل منتهيًا', () async {
      final backend = _FakeBackend();
      final store = MemoryDeviceTokenStore(
        _stored('v1.old', expiresAt: _now.add(const Duration(seconds: 30))),
      );
      final client = _client(backend, store);

      await _submit(client);

      expect(backend.registerCalls, 1);
      expect(
        backend.analyzeRequests.single.headers['authorization'],
        'Bearer $_token1',
      );
    });

    test('401 منتهٍ عند الرفع: إعادة تسجيل واحدة وإعادة رفع واحدة', () async {
      final backend = _FakeBackend();
      backend.onAnalyze = (auth, attempt) async => attempt == 1
          ? _json(
              _error(
                'DEVICE_TOKEN_EXPIRED',
                'انتهت صلاحية توكن الجهاز؛ سجّل الجهاز من جديد.',
                'Device token expired; register the device again.',
              ),
              401,
            )
          : _json(_submission(), 202);
      final store = MemoryDeviceTokenStore(_stored('v1.rejected'));
      final client = _client(backend, store);

      final submission = await _submit(client);

      expect(submission.jobId, 'job-1');
      expect(backend.registerCalls, 1);
      expect(backend.analyzeCalls, 2);
      expect(store.clearCount, 1);
      expect(store.current?.token, _token1);
      expect(
        backend.analyzeRequests.first.headers['authorization'],
        'Bearer v1.rejected',
      );
      expect(
        backend.analyzeRequests.last.headers['authorization'],
        'Bearer $_token1',
      );
    });

    test(
      'رفضان متزامنان: إعادة تسجيل واحدة مشتركة لا هويتان متنازعتان',
      () async {
        // تحليلان مختلفان بتوكن مرفوض واحد: كلاهما يطلب إعادة
        // تسجيل. لو سجّل كلٌّ وحده لقلبت الهوية الثانية توكن
        // الأولى تحت مهمتها (متابعتها تصبح 404 لمالك آخر) ولضاعت
        // حصة/مهام إحداهما. المطلوب تسجيل واحد وتوكن واحد للكل.
        final backend = _FakeBackend();
        final gate = Completer<void>();
        backend.onRegister = (attempt) async {
          await gate.future;
          return _json(_registerBody(attempt == 1 ? _token1 : _token2), 201);
        };
        backend.onAnalyze = (auth, attempt) async =>
            auth != 'Bearer $_token1' && auth != 'Bearer $_token2'
            ? _json(
                _error(
                  'DEVICE_TOKEN_EXPIRED',
                  'انتهت صلاحية توكن الجهاز؛ سجّل الجهاز من جديد.',
                  'Device token expired; register the device again.',
                ),
                401,
              )
            : _json(_submission(), 202);
        final store = MemoryDeviceTokenStore(_stored('v1.rejected'));
        final client = _client(backend, store);

        final first = _submit(client);
        final second = client.submitBytes(
          bytes: [4, 5, 6],
          filename: 'b.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        );
        // دع الرفضين يصلان وبوابة التسجيل مغلقة حتى يتراكم الطلبان.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        gate.complete();
        await Future.wait([first, second]);

        expect(backend.registerCalls, 1);
        expect(backend.analyzeCalls, 4); // رفضان + إعادتان
        expect(store.current?.token, _token1);
        final retryAuths = backend.analyzeRequests
            .skip(2)
            .map((r) => r.headers['authorization'])
            .toSet();
        expect(retryAuths, {'Bearer $_token1'});
      },
    );

    test('رفض ثانٍ بعد إعادة التسجيل يظهر بلا حلقة', () async {
      final backend = _FakeBackend();
      backend.onAnalyze = (auth, attempt) async => _json(
        _error('DEVICE_TOKEN_INVALID', 'توكن الجهاز غير صالح.', 'Invalid.'),
        401,
      );
      final store = MemoryDeviceTokenStore();
      final client = _client(backend, store);

      await expectLater(
        _submit(client),
        throwsA(
          isA<AnalysisClientException>()
              .having((e) => e.code, 'code', 'DEVICE_TOKEN_INVALID')
              .having((e) => e.statusCode, 'statusCode', 401),
        ),
      );
      // تسجيل أول + إعادة تسجيل واحدة فقط، ورفعان فقط.
      expect(backend.registerCalls, 2);
      expect(backend.analyzeCalls, 2);
    });

    test('401 عند متابعة مهمة: إعادة تسجيل واحدة وإعادة قراءة', () async {
      final backend = _FakeBackend();
      backend.onJob = (auth, attempt) async => attempt == 1
          ? _json(
              _error('DEVICE_TOKEN_INVALID', 'توكن غير صالح.', 'Invalid.'),
              401,
            )
          : _json({
              'job_id': 'job-1',
              'status': 'succeeded',
              'priority': 'normal',
              'over_quota': false,
              'request': null,
              'result': null,
              'error': null,
              'audio_deleted': true,
              'created_at': null,
              'started_at': null,
              'finished_at': null,
            }, 200);
      final store = MemoryDeviceTokenStore(_stored(_token1));
      final client = _client(backend, store);

      final job = await client.getJob('job-1');

      expect(job.status, AnalysisJobStatus.succeeded);
      expect(backend.registerCalls, 1);
      expect(backend.jobCalls, 2);
    });

    test('401 بلا وضع جهاز (توكن مشترك) لا يعيد تسجيلًا', () async {
      final backend = _FakeBackend();
      backend.onAnalyze = (auth, attempt) async =>
          _json(_error('UNAUTHORIZED', 'توكن غير صالح.', 'Invalid.'), 401);
      final store = MemoryDeviceTokenStore();
      final client = _client(backend, store, apiToken: 'shared-secret');

      await expectLater(
        _submit(client),
        throwsA(isA<AnalysisClientException>()),
      );
      expect(backend.registerCalls, 0);
      expect(backend.analyzeCalls, 1);
      expect(
        backend.analyzeRequests.single.headers['authorization'],
        'Bearer shared-secret',
      );
    });
  });

  group('فشل الشبكة وأخطاء التسجيل', () {
    test(
      'انقطاع أثناء التسجيل: لا رفع، لا حفظ، والمحاولة التالية تسجّل',
      () async {
        final backend = _FakeBackend();
        backend.onRegister = (attempt) async {
          if (attempt == 1) throw const SocketException('offline');
          return _json(_registerBody(_token1), 201);
        };
        final store = MemoryDeviceTokenStore();
        final client = _client(backend, store);

        await expectLater(
          _submit(client),
          throwsA(isA<AnalysisNetworkException>()),
        );
        expect(backend.analyzeCalls, 0);
        expect(store.current, isNull);

        await _submit(client);
        expect(backend.registerCalls, 2);
        expect(backend.analyzeCalls, 1);
        expect(store.current?.token, _token1);
      },
    );

    test('انقطاع أثناء الرفع بتوكن محفوظ: لا إعادة تسجيل', () async {
      final backend = _FakeBackend();
      backend.onAnalyze = (auth, attempt) async =>
          throw const SocketException('offline');
      final store = MemoryDeviceTokenStore(_stored(_token1));
      final client = _client(backend, store);

      await expectLater(
        _submit(client),
        throwsA(isA<AnalysisNetworkException>()),
      );
      expect(backend.registerCalls, 0);
      expect(store.current?.token, _token1);
    });

    test('تسجيل معطّل خادميًا 503: الكود يظهر ولا رفع', () async {
      final backend = _FakeBackend();
      backend.onRegister = (attempt) async => _json(
        _error(
          'DEVICE_REGISTRATION_DISABLED',
          'تسجيل الأجهزة غير مفعّل على هذا الخادم.',
          'Device registration is not enabled on this server.',
        ),
        503,
      );
      final store = MemoryDeviceTokenStore();
      final client = _client(backend, store);

      await expectLater(
        _submit(client),
        throwsA(
          isA<AnalysisClientException>()
              .having((e) => e.code, 'code', 'DEVICE_REGISTRATION_DISABLED')
              .having((e) => e.statusCode, 'statusCode', 503),
        ),
      );
      expect(backend.analyzeCalls, 0);
      expect(store.current, isNull);
    });

    test('حد تسجيل 429: RATE_LIMITED لا حصة تحليل، مع Retry-After', () async {
      final backend = _FakeBackend();
      backend.onRegister = (attempt) async => _json(
        _error('RATE_LIMITED', 'تسجيلات كثيرة؛ انتظر قليلًا.', 'Retry.'),
        429,
        headers: {'retry-after': '60'},
      );
      final client = _client(backend, MemoryDeviceTokenStore());

      await expectLater(
        _submit(client),
        throwsA(
          isA<AnalysisClientException>()
              .having((e) => e.code, 'code', 'RATE_LIMITED')
              .having(
                (e) => e.retryAfter,
                'retryAfter',
                const Duration(minutes: 1),
              )
              .having((e) => e is QuotaExceededException, 'notQuota', isFalse),
        ),
      );
      expect(backend.analyzeCalls, 0);
    });

    test('رد تسجيل مشوّه: خطأ واضح بلا رفع وبلا حفظ', () async {
      final backend = _FakeBackend();
      backend.onRegister = (attempt) async =>
          _json({'device_id': 'x', 'token_type': 'device'}, 201);
      final store = MemoryDeviceTokenStore();
      final client = _client(backend, store);

      await expectLater(
        _submit(client),
        throwsA(
          isA<AnalysisClientException>().having(
            (e) => e.code,
            'code',
            'DEVICE_REGISTRATION_INVALID_RESPONSE',
          ),
        ),
      );
      expect(backend.analyzeCalls, 0);
      expect(store.current, isNull);
    });

    test('محفوظ مشوّه في المخزن: يعامل كلا هوية ويسجّل', () async {
      final backend = _FakeBackend();
      final store = _CorruptStore();
      final client = AnalysisClient(
        baseUrl: Uri.parse(_base),
        httpClient: backend.mock,
        deviceTokenStore: store,
        now: () => _now,
      );

      await _submit(client);

      expect(backend.registerCalls, 1);
      expect(store.saved?.token, _token1);
    });
  });

  group('التوكن لا يتسرب', () {
    test('toString الهوية محجوب، والتخزين JSON يدور كاملًا', () {
      final identity = _stored(_token1);
      expect(identity.toString(), isNot(contains(_token1)));
      expect(identity.toString(), isNot(contains('a' * 32)));
      final restored = DeviceIdentity.fromStorageJson(identity.toStorageJson());
      expect(restored, identity);
      expect(DeviceIdentity.fromStorageJson('not json'), isNull);
      expect(DeviceIdentity.fromStorageJson('{"device_token":"x"}'), isNull);
      expect(DeviceIdentity.fromStorageJson(null), isNull);
    });

    test('رسالة خادم تصدي التوكن تُنقّى قبل العرض', () async {
      final backend = _FakeBackend();
      backend.onAnalyze = (auth, attempt) async => _json(
        _error('BOOM', 'خطأ مع $_token1 داخلي', 'failed with $_token1'),
        500,
      );
      final store = MemoryDeviceTokenStore(_stored(_token1));
      final client = _client(backend, store);

      try {
        await _submit(client);
        fail('كان يجب أن يرمي');
      } on AnalysisClientException catch (e) {
        expect(e.messageAr, isNot(contains(_token1)));
        expect(e.messageEn, isNot(contains(_token1)));
        expect(e.toString(), isNot(contains(_token1)));
      }
    });
  });

  group('SecureDeviceTokenStore عبر قناة المنصة', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final platformValues = <String, String>{};
    final calls = <MethodCall>[];

    setUp(() {
      platformValues.clear();
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            final args = (call.arguments as Map).cast<String, Object?>();
            switch (call.method) {
              case 'write':
                platformValues[args['key']! as String] =
                    args['value']! as String;
                return null;
              case 'read':
                return platformValues[args['key']! as String];
              case 'delete':
                platformValues.remove(args['key']! as String);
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

    test('حفظ وقراءة ومسح: الافتراضي يمسح معه هوية ومفتاح التجربة', () async {
      const store = SecureDeviceTokenStore();
      expect(await store.load(), isNull);

      await store.save(_stored(_token1));
      expect(platformValues.keys, ['isghaa.device_identity.v1']);
      expect(await store.load(), _stored(_token1));

      // سرّا تجربة مزروعان: مسح المخزن الافتراضي (حذف كل البيانات)
      // يجب أن يمسحهما معه لا أن يتركهما حيين.
      platformValues[kTrialDeviceIdentityStorageKey] = 'trial-identity';
      platformValues[kTrialEndpointApiKeyStorageKey] = 'trial-key';
      await store.clear();
      expect(platformValues, isEmpty);
      expect(await store.load(), isNull);
      expect(calls.map((c) => c.method), [
        'read',
        'write',
        'read',
        'delete',
        'delete',
        'delete',
        'read',
      ]);
    });
  });
}

/// مخزن يرمي عند القراءة (مفتاح منصة تبدّل مثلًا).
class _CorruptStore implements DeviceTokenStore {
  DeviceIdentity? saved;

  @override
  Future<DeviceIdentity?> load() async => throw StateError('keystore');

  @override
  Future<void> save(DeviceIdentity identity) async => saved = identity;

  @override
  Future<void> clear() async {}
}
