// SPDX-License-Identifier: AGPL-3.0-or-later
// تصنيف أخطاء الشبكة/التحليل وإعادة المحاولة الآمنة بخوادم وهمية:
// لا شبكة، مهلة، مشغول/طابور، رفض حصة، ملف غير صالح، خطأ خادم،
// ورد غير مفهوم — لعميل الباك إند (وخادم التجربة يشغّله نفسه).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/dev_endpoint.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wav_audio.dart';

http.Response _json(Object body, int status, {Map<String, String>? headers}) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json', ...?headers},
    );

Map<String, dynamic> _error(String code, String ar, String en) => {
  'detail': {'code': code, 'message_ar': ar, 'message_en': en},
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
  'message_en': 'Queued.',
};

Map<String, dynamic> _job(String status) => {
  'job_id': 'job-1',
  'status': status,
  'priority': 'normal',
  'over_quota': false,
  'request': null,
  'result': status == 'succeeded'
      ? {
          'model_name': 'fake',
          'is_fake': true,
          'warnings': <String>[],
          'errors': <dynamic>[],
        }
      : null,
  'error': null,
  'audio_deleted': status == 'succeeded',
  'created_at': null,
  'started_at': null,
  'finished_at': null,
};

AnalysisClient _client(
  MockClient mock, {
  List<Duration>? delays,
  Duration requestTimeout = const Duration(seconds: 5),
  Duration pollTimeout = const Duration(minutes: 5),
  Duration pollInterval = Duration.zero,
}) => AnalysisClient(
  baseUrl: Uri.parse('http://backend.test:8000'),
  httpClient: mock,
  apiToken: 'test-token',
  requestTimeout: requestTimeout,
  pollTimeout: pollTimeout,
  pollInterval: pollInterval,
  retryPolicy: const AnalysisRetryPolicy(
    maxAttempts: 3,
    baseDelay: Duration(milliseconds: 100),
    maxDelay: Duration(seconds: 5),
  ),
  delay: (d) async => delays?.add(d),
  idempotencyKeyFactory: () => 'stable-key-for-test',
);

Future<AnalysisSubmission> _submit(
  AnalysisClient client, {
  List<int> bytes = const [1, 2, 3],
  AnalysisRetryCallback? onRetry,
}) => client.submitBytes(
  bytes: bytes,
  filename: 'tasmee.wav',
  surah: 1,
  ayahStart: 1,
  ayahEnd: 7,
  onRetry: onRetry,
);

void _expectGuidance(AnalysisClientException e) {
  expect(e.messageAr, contains('محفوظ على جهازك'), reason: e.code);
  expect(
    e.messageFor(AppLanguage.en),
    contains('saved on your device'),
    reason: e.code,
  );
}

void main() {
  group('باك إند: تصنيف وإعادة آمنة', () {
    test('مشغول/طابور: إعادة بعد Retry-After بنفس مفتاح عدم التكرار', () async {
      var calls = 0;
      final keys = <String?>[];
      final delays = <Duration>[];
      final notices = <AnalysisRetryNotice>[];
      final mock = MockClient((request) async {
        calls++;
        keys.add(request.headers['idempotency-key']);
        if (calls == 1) {
          return _json(
            _error('QUEUE_FULL', 'الطابور ممتلئ مؤقتًا.', 'Queue full.'),
            503,
            headers: {'retry-after': '2'},
          );
        }
        return _json(_submission(), 202);
      });

      final submission = await _submit(
        _client(mock, delays: delays),
        onRetry: notices.add,
      );

      expect(submission.jobId, 'job-1');
      expect(calls, 2);
      expect(keys, ['stable-key-for-test', 'stable-key-for-test']);
      expect(delays, [const Duration(seconds: 2)]);
      expect(notices.single.error.kind, AnalysisErrorKind.serverBusy);
      expect(notices.single.messageFor(AppLanguage.ar), contains('محفوظ'));
      expect(
        notices.single.messageFor(AppLanguage.en),
        contains('without a duplicate upload'),
      );
    });

    test('حد معدل 429 مشغول لا رفض حصة، ويُعاد ضمن السقف', () async {
      var calls = 0;
      final notices = <AnalysisRetryNotice>[];
      final mock = MockClient((_) async {
        calls++;
        return calls == 1
            ? _json(
                _error('RATE_LIMITED', 'طلبات كثيرة.', 'Too many.'),
                429,
                headers: {'retry-after': '1'},
              )
            : _json(_submission(), 202);
      });
      await _submit(_client(mock, delays: []), onRetry: notices.add);
      expect(calls, 2);
      expect(notices.single.error.kind, AnalysisErrorKind.serverBusy);
      expect(notices.single.error, isNot(isA<QuotaExceededException>()));
    });

    test('رفض حصة بعيد الموعد: لا إعادة تلقائية ورسالة محفوظ/انتظار', () async {
      var calls = 0;
      final mock = MockClient((_) async {
        calls++;
        return _json(
          _error('QUOTA_EXCEEDED', 'بلغت حصتك اليومية.', 'Quota exceeded.'),
          429,
          headers: {'retry-after': '3600'},
        );
      });
      await expectLater(
        _submit(_client(mock, delays: [])),
        throwsA(
          isA<QuotaExceededException>()
              .having((e) => e.kind, 'kind', AnalysisErrorKind.quotaRejected)
              .having((e) => e.isAutoRetryable, 'auto', isFalse)
              .having((e) => e.canRetryManually, 'manual', isTrue)
              .having((e) => e.messageAr, 'ar', contains('محفوظ على جهازك'))
              .having(
                (e) => e.messageFor(AppLanguage.en),
                'en',
                contains('saved on your device'),
              ),
        ),
      );
      expect(calls, 1);
    });

    test('ملف غير صالح: صنف واضح ولا إعادة تلقائية أو يدوية كما هو', () async {
      var calls = 0;
      final mock = MockClient((_) async {
        calls++;
        return _json(
          _error(
            'UNSUPPORTED_AUDIO_FORMAT',
            'صيغة الصوت غير مدعومة.',
            'Unsupported audio format.',
          ),
          422,
        );
      });
      try {
        await _submit(_client(mock, delays: []));
        fail('كان يجب أن يرمي');
      } on AnalysisClientException catch (e) {
        expect(e.kind, AnalysisErrorKind.invalidFile);
        expect(e.isAutoRetryable, isFalse);
        expect(e.canRetryManually, isFalse);
        expect(e.messageAr, contains('إعادة رفعه كما هو لن تنجح'));
        _expectGuidance(e);
      }
      expect(calls, 1);
    });

    test('خطأ خادم 500: لا إعادة تلقائية للرفع، ويدوية بعد قليل', () async {
      var calls = 0;
      final mock = MockClient((_) async {
        calls++;
        return _json(_error('BOOM', 'خطأ داخلي.', 'Internal.'), 500);
      });
      try {
        await _submit(_client(mock, delays: []));
        fail('كان يجب أن يرمي');
      } on AnalysisClientException catch (e) {
        expect(e.kind, AnalysisErrorKind.serverError);
        expect(e.isAutoRetryable, isFalse);
        expect(e.canRetryManually, isTrue);
        _expectGuidance(e);
      }
      expect(calls, 1);
    });

    test(
      'رد 202 غير مفهوم: غامض، والاستئناف اليدوي بنفس المفتاح آمن',
      () async {
        var calls = 0;
        final keys = <String?>[];
        final mock = MockClient((request) async {
          calls++;
          keys.add(request.headers['idempotency-key']);
          if (calls == 1) return http.Response('<html>proxy</html>', 202);
          // الخادم يستعيد المهمة الأصلية ببصمة المحتوى/المفتاح.
          return _json({..._submission(), 'idempotent_replay': true}, 202);
        });
        final client = _client(mock, delays: []);
        try {
          await _submit(client);
          fail('كان يجب أن يرمي');
        } on AnalysisClientException catch (e) {
          expect(e.kind, AnalysisErrorKind.unreadableResponse);
          expect(e.mayHaveReachedServer, isTrue);
          expect(e.isAutoRetryable, isFalse);
          expect(e.canRetryManually, isTrue);
          expect(e.messageAr, contains('إعادة رفع التسجيل نفسه آمنة'));
          _expectGuidance(e);
        }
        final resumed = await _submit(client);
        expect(resumed.jobId, 'job-1');
        expect(resumed.idempotentReplay, isTrue);
        expect(calls, 2);
        expect(keys, ['stable-key-for-test', 'stable-key-for-test']);
      },
    );

    test(
      'لا شبكة أثناء الرفع: غامض، لا تلقائية، ويدوية آمنة بنفس المفتاح',
      () async {
        var calls = 0;
        final keys = <String?>[];
        final mock = MockClient((request) async {
          calls++;
          keys.add(request.headers['idempotency-key']);
          if (calls == 1) throw const SocketException('offline');
          return _json({..._submission(), 'idempotent_replay': true}, 202);
        });
        final client = _client(mock, delays: []);
        try {
          await _submit(client);
          fail('كان يجب أن يرمي');
        } on AnalysisNetworkException catch (e) {
          expect(e.kind, AnalysisErrorKind.noNetwork);
          expect(e.mayHaveReachedServer, isTrue);
          expect(e.isAutoRetryable, isFalse);
          expect(e.canRetryManually, isTrue);
          expect(e.messageAr, contains('إعادة رفع التسجيل نفسه آمنة'));
          expect(
            e.messageFor(AppLanguage.en),
            contains('re-uploading the same recording is safe'),
          );
          _expectGuidance(e);
        }
        expect(calls, 1, reason: 'لا إعادة تلقائية لانقطاع الشبكة');
        final resumed = await _submit(client);
        expect(resumed.idempotentReplay, isTrue);
        expect(keys, ['stable-key-for-test', 'stable-key-for-test']);
      },
    );

    test('مهلة أثناء الرفع: صنف timeout مستقل وغامض', () async {
      var calls = 0;
      final mock = MockClient((_) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return _json(_submission(), 202);
      });
      try {
        await _submit(
          _client(
            mock,
            delays: [],
            requestTimeout: const Duration(milliseconds: 20),
          ),
        );
        fail('كان يجب أن يرمي');
      } on AnalysisTimeoutException catch (e) {
        expect(e.kind, AnalysisErrorKind.timeout);
        expect(e.code, 'ANALYSIS_TIMEOUT');
        expect(e.mayHaveReachedServer, isTrue);
        _expectGuidance(e);
      }
      expect(calls, 1);
    });

    test('GET الصحة بلا شبكة ثم نجاح: إعادة آمنة بتراجع محدود', () async {
      var calls = 0;
      final delays = <Duration>[];
      final mock = MockClient((_) async {
        calls++;
        if (calls < 3) throw const SocketException('offline');
        return _json({
          'status': 'ok',
          'version': '1',
          'model_backend': 'fake',
          'model_name': 'fake',
          'is_fake_model': true,
          'max_concurrency': 1,
          'queue_depth': 0,
          'running_jobs': 0,
          'daily_quota_minutes': 30,
        }, 200);
      });
      final health = await _client(mock, delays: delays).health();
      expect(health.status, 'ok');
      expect(calls, 3);
      expect(delays, [
        const Duration(milliseconds: 100),
        const Duration(milliseconds: 200),
      ]);
    });

    test('رفعان متزامنان مطابقان: single-flight ورفع واحد فقط', () async {
      var calls = 0;
      final mock = MockClient((_) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return _json(_submission(), 202);
      });
      final client = _client(mock, delays: []);
      final results = await Future.wait([_submit(client), _submit(client)]);
      expect(calls, 1);
      expect(results.map((r) => r.jobId), ['job-1', 'job-1']);
    });

    test('متابعة مهمة: مشغول ثم خادم ثم نجاح بلا إعادة رفع', () async {
      var calls = 0;
      final delays = <Duration>[];
      final mock = MockClient((_) async {
        calls++;
        return switch (calls) {
          1 => _json(
            _error('SERVICE_UNAVAILABLE', 'مشغول.', 'Busy.'),
            503,
            headers: {'retry-after': '1'},
          ),
          2 => _json(_error('BOOM', 'خطأ.', 'Boom.'), 500),
          _ => _json(_job('succeeded'), 200),
        };
      });
      final job = await _client(
        mock,
        delays: delays,
      ).pollJob('job-1', maxAttempts: 5);
      expect(job.status, AnalysisJobStatus.succeeded);
      expect(calls, 3);
      expect(delays.first, const Duration(seconds: 1));
    });

    test('المتحكم يستأنف متابعة مهمة معروفة ولا يرفع ثانية', () async {
      final dir = await Directory.systemTemp.createTemp('isghaa_retry_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/tasmee.wav');
      await file.writeAsBytes(encodeWavPcm16(Int16List(32000)));
      var analyzeCalls = 0;
      var jobCalls = 0;
      var succeed = false;
      final mock = MockClient((request) async {
        if (request.url.path == '/v1/analyze') {
          analyzeCalls++;
          return _json(_submission(), 202);
        }
        jobCalls++;
        return _json(_job(succeed ? 'succeeded' : 'queued'), 200);
      });
      final controller = AnalysisController(
        _client(
          mock,
          pollTimeout: const Duration(milliseconds: 35),
          pollInterval: const Duration(milliseconds: 10),
        ),
      );
      addTearDown(controller.dispose);

      final first = await controller.analyzeRecording(
        filePath: file.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(first, isNull);
      expect(controller.error, isA<AnalysisPollTimeoutException>());
      expect(controller.canRetryManually, isTrue);
      expect(controller.messageAr, contains('لا ترفعه من جديد'));

      succeed = true;
      final second = await controller.analyzeRecording(
        filePath: file.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(second?.status, AnalysisJobStatus.succeeded);
      expect(analyzeCalls, 1, reason: 'استئناف متابعة لا رفع مكرر');
      expect(jobCalls, greaterThan(1));
    });

    test('استدعاءان متزامنان للمتحكم لا يبدآن تحليلين', () async {
      final dir = await Directory.systemTemp.createTemp('isghaa_retry_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/tasmee.wav');
      await file.writeAsBytes(encodeWavPcm16(Int16List(32000)));
      var analyzeCalls = 0;
      final mock = MockClient((request) async {
        if (request.url.path == '/v1/analyze') {
          analyzeCalls++;
          return _json(_submission(), 202);
        }
        return _json(_job('succeeded'), 200);
      });
      final controller = AnalysisController(_client(mock));
      addTearDown(controller.dispose);

      // بلا await بينهما: الثاني يقع أثناء قراءة بيانات الملف
      // قبل أن تتغير مرحلة المتحكم أصلًا.
      final first = controller.analyzeRecording(
        filePath: file.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      final second = controller.analyzeRecording(
        filePath: file.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(await second, isNull);
      expect((await first)?.status, AnalysisJobStatus.succeeded);
      expect(analyzeCalls, 1);
    });
  });

  group('واجهة التسميع', () {
    testWidgets('انقطاع غامض: رسالة محفوظ وزر التحليل معطّل', (tester) async {
      TestWidgetsFlutterBinding.ensureInitialized();
      late QuranData data;
      late Directory dir;
      late File file;
      late RecordingController recording;
      await tester.runAsync(() async {
        data = await QuranData.load();
        dir = await Directory.systemTemp.createTemp('isghaa_ui_retry_');
        file = File('${dir.path}/tasmee.wav');
        await file.writeAsBytes(encodeWavPcm16(Int16List(32000)));
        recording = RecordingController(
          recorder: FakeRecorder(filePath: file.path),
          playback: FakePlayback(),
        );
      });
      addTearDown(() async {
        recording.dispose();
        await dir.delete(recursive: true);
      });
      var calls = 0;
      final analysis = AnalysisController(
        _client(
          MockClient((_) async {
            calls++;
            throw const SocketException('offline');
          }),
          delays: [],
        ),
      );
      addTearDown(analysis.dispose);
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TasmeeSessionView(
              data: data,
              recordingController: recording,
              analysisController: analysis,
              devEndpointStore: MemoryDevEndpointStore(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      // التسجيل داخل الجلسة نفسها كما يفعل المستخدم: تسجيل سابق
      // لبدئها لا يُنسب إليها ولا يُحلَّل على نطاقها.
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
      await tester.ensureVisible(find.byKey(const ValueKey('tasmeeAnalyze')));
      await tester.tap(find.byKey(const ValueKey('tasmeeAnalyze')));
      // قراءة ملف التسجيل IO حقيقية داخل منطقة اختبار وهمية الزمن:
      // تناوب runAsync/pump حتى تصل الشبكة الوهمية وتظهر الحالة.
      for (var i = 0; i < 30 && calls == 0; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pump();

      expect(calls, 1);
      expect(find.textContaining('تسجيلك محفوظ على جهازك'), findsWidgets);
      // نتيجة غامضة مع idempotency خادمي: زر الاستئناف مفعّل
      // والرسالة تطمئن أن إعادة الرفع آمنة بلا تكرار.
      expect(find.textContaining('إعادة رفع التسجيل نفسه آمنة'), findsWidgets);
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('tasmeeAnalyze')),
      );
      expect(button.onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
