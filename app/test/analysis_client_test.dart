import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/wav_audio.dart';

const _base = 'http://backend.test:8000';

http.Response _json(Object body, int status, {Map<String, String>? headers}) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json', ...?headers},
  );
}

Map<String, dynamic> _submission({
  bool overQuota = false,
  String priority = 'normal',
}) => {
  'job_id': 'job-1',
  'status': 'queued',
  'priority': priority,
  'over_quota': overQuota,
  'queue_position': overQuota ? 5 : 1,
  'poll_url': '/v1/jobs/job-1',
  'quota': {
    'daily_limit_minutes': 30.0,
    'used_minutes': overQuota ? 31.0 : 0.5,
    'remaining_minutes': overQuota ? 0.0 : 29.5,
    'over_quota': overQuota,
  },
  'message_ar': overQuota
      ? 'تجاوزت حصتك اليومية، فدخل طلبك طابورًا متدرجًا بأولوية أقل.'
      : 'استُلم طلبك ودخل طابور التحليل.',
  'message_en': 'queued',
};

Map<String, dynamic> _job(String status) => {
  'job_id': 'job-1',
  'status': status,
  'priority': 'normal',
  'over_quota': false,
  'request': {
    'surah': 1,
    'ayah_start': 1,
    'ayah_end': 7,
    'riwaya': 'hafs',
    'duration_seconds': 30.0,
  },
  'result': status == 'succeeded'
      ? {
          'model_name': 'fake-deterministic-v1',
          'is_fake': true,
          'warnings': ['FAKE_RESULT: not by Quran Muaalem.'],
          'errors': [
            {
              'ayah': 3,
              'type': 'tajweed',
              'severity': 'low',
              'message_ar': 'نتيجة وهمية للاختبار فقط — ليست تصحيحًا حقيقيًا.',
              'message_en': 'Fake test result only.',
              'word_index': 2,
              'is_fake': true,
            },
          ],
        }
      : null,
  'error': status == 'failed' ? 'RuntimeError: boom' : null,
  'audio_deleted': status == 'succeeded' || status == 'failed',
  'created_at': '2026-12-18T18:00:00+00:00',
  'started_at': null,
  'finished_at': null,
};

AnalysisClient _client(MockClient mock) => AnalysisClient(
  baseUrl: Uri.parse(_base),
  httpClient: mock,
  clientId: 'device-123',
  apiToken: 'test-token',
  pollInterval: Duration.zero,
  delay: (_) async {},
);

Future<AnalysisSubmission> _submit(AnalysisClient client) => client.submitBytes(
  bytes: [1, 2, 3],
  filename: 'tasmee.wav',
  surah: 1,
  ayahStart: 1,
  ayahEnd: 7,
);

void main() {
  group('رفع ومتابعة ناجحة عبر طابور', () {
    test('multipart بالنطاق وحفص، ثم queued->running->succeeded', () async {
      final requests = <http.BaseRequest>[];
      var polls = 0;
      final mock = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/v1/analyze') {
          // MockClient يسلّم الطلب مجسّدًا بجسم جاهز.
          final body = request.body;
          expect(body, contains('name="surah"'));
          expect(body, contains('name="ayah_start"'));
          expect(body, contains('name="ayah_end"'));
          expect(body, contains('name="riwaya"'));
          expect(body, contains('hafs'));
          expect(body, contains('filename="tasmee.wav"'));
          expect(request.headers['x-client-id'], 'device-123');
          expect(request.headers['authorization'], 'Bearer test-token');
          return _json(_submission(), 202);
        }
        polls++;
        return _json(
          _job(switch (polls) {
            1 => 'queued',
            2 => 'running',
            _ => 'succeeded',
          }),
          200,
        );
      });
      final client = _client(mock);

      final submission = await _submit(client);
      expect(submission.jobId, 'job-1');
      expect(submission.status, AnalysisJobStatus.queued);
      expect(submission.enteredGradualQueue, isFalse);
      expect(submission.quota?.remainingMinutes, 29.5);

      final seen = <AnalysisJobStatus>[];
      final job = await client.pollJob(
        submission.jobId,
        onUpdate: (j) => seen.add(j.status),
      );
      expect(seen, [
        AnalysisJobStatus.queued,
        AnalysisJobStatus.running,
        AnalysisJobStatus.succeeded,
      ]);
      expect(job.status, AnalysisJobStatus.succeeded);
      expect(job.audioDeleted, isTrue);
      expect(job.request?.riwaya, 'hafs');

      // النتيجة الوهمية موسومة تجريبيًا في البيانات نفسها.
      final report = job.report!;
      expect(report.isFake, isTrue);
      expect(report.isExperimental, isTrue);
      expect(report.experimentalLabelAr, contains('تجريبية'));
      expect(report.errors.single.isExperimental, isTrue);
      expect(report.errors.single.ayah, 3);
      expect(requests.length, 4);
    });

    test('health يكشف الموديل الوهمي', () async {
      final mock = MockClient(
        (_) async => _json({
          'status': 'ok',
          'version': '0.1.0',
          'model_backend': 'fake',
          'model_name': 'fake-deterministic-v1',
          'is_fake_model': true,
          'max_concurrency': 2,
          'queue_depth': 0,
          'running_jobs': 0,
          'daily_quota_minutes': 30.0,
        }, 200),
      );
      final health = await _client(mock).health();
      expect(health.isFakeModel, isTrue);
      expect(health.isExperimental, isTrue);
      expect(health.dailyQuotaMinutes, 30);
    });
  });

  group('الحصة والطابور', () {
    test('تجاوز الحصة: قبول 202 بأولوية low لا رفض', () async {
      final mock = MockClient(
        (_) async => _json(_submission(overQuota: true, priority: 'low'), 202),
      );
      final submission = await _submit(_client(mock));
      expect(submission.overQuota, isTrue);
      expect(submission.priority, AnalysisPriority.low);
      expect(submission.enteredGradualQueue, isTrue);
      expect(submission.queuePosition, 5);
      expect(submission.quota?.overQuota, isTrue);
      expect(submission.messageAr, contains('طابورًا متدرجًا'));
    });

    test('429 مستقبلي يتحول QuotaExceededException', () async {
      final mock = MockClient(
        (_) async => _json(
          {
            'detail': {
              'code': 'QUOTA_EXCEEDED',
              'message_ar': 'بلغت حصتك اليومية.',
              'message_en': 'Daily quota exceeded.',
            },
          },
          429,
          headers: {'retry-after': '3600'},
        ),
      );
      await expectLater(
        _submit(_client(mock)),
        throwsA(
          isA<QuotaExceededException>()
              .having(
                (e) => e.retryAfter,
                'retryAfter',
                const Duration(hours: 1),
              )
              .having((e) => e.messageAr, 'messageAr', contains('حصتك')),
        ),
      );
    });

    test('امتلاء الطابور 503 QUEUE_FULL مع Retry-After', () async {
      final mock = MockClient(
        (_) async => _json(
          {
            'detail': {
              'code': 'QUEUE_FULL',
              'message_ar': 'الطابور ممتلئ مؤقتًا، حاول بعد قليل.',
              'message_en': 'Queue is temporarily full.',
            },
          },
          503,
          headers: {'retry-after': '30'},
        ),
      );
      await expectLater(
        _submit(_client(mock)),
        throwsA(
          isA<QueueFullException>().having(
            (e) => e.retryAfter,
            'retryAfter',
            const Duration(seconds: 30),
          ),
        ),
      );
    });

    test('مهلة المتابعة وهي queued ترمي PollTimeout', () async {
      final mock = MockClient((_) async => _json(_job('queued'), 200));
      await expectLater(
        _client(mock).pollJob('job-1', maxAttempts: 3),
        throwsA(
          isA<AnalysisPollTimeoutException>().having(
            (e) => e.lastStatus,
            'lastStatus',
            AnalysisJobStatus.queued,
          ),
        ),
      );
    });
  });

  group('انقطاع الشبكة والأخطاء', () {
    test('انقطاع أثناء الرفع: AnalysisNetworkException عربي', () async {
      final mock = MockClient(
        (_) async => throw const SocketException('no route'),
      );
      await expectLater(
        _submit(_client(mock)),
        throwsA(
          isA<AnalysisNetworkException>().having(
            (e) => e.messageAr,
            'messageAr',
            contains('تعذّر الاتصال'),
          ),
        ),
      );
    });

    test('انقطاع عابر أثناء المتابعة لا يسقطها', () async {
      var calls = 0;
      final mock = MockClient((_) async {
        calls++;
        if (calls == 1) throw http.ClientException('connection reset');
        return _json(_job('succeeded'), 200);
      });
      final job = await _client(mock).pollJob('job-1', maxAttempts: 5);
      expect(job.status, AnalysisJobStatus.succeeded);
      expect(calls, 2);
    });

    test('خطأ عقد موحد 422 يحتفظ بالكود والرسالة العربية', () async {
      final mock = MockClient(
        (_) async => _json({
          'detail': {
            'code': 'RIWAYA_NOT_SUPPORTED_FOR_AI',
            'message_ar': 'التصحيح متاح لحفص فقط.',
            'message_en': 'Hafs only.',
          },
        }, 422),
      );
      await expectLater(
        _submit(_client(mock)),
        throwsA(
          isA<AnalysisClientException>()
              .having((e) => e.code, 'code', 'RIWAYA_NOT_SUPPORTED_FOR_AI')
              .having((e) => e.statusCode, 'statusCode', 422),
        ),
      );
    });

    test('رواية غير حفص تُرفض محليًا قبل أي طلب شبكة', () async {
      var called = false;
      final mock = MockClient((_) async {
        called = true;
        return _json(_submission(), 202);
      });
      await expectLater(
        _client(mock).submitBytes(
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
  });

  group('AnalysisController للواجهة', () {
    late Directory tempDir;
    late File wav;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('isghaa_test_');
      wav = File('${tempDir.path}/tasmee.wav');
      // WAV صالح ثانيتان: التالف/القصير يُرفض محليًا قبل الشبكة.
      await wav.writeAsBytes(encodeWavPcm16(Int16List(32000)));
    });
    tearDown(() => tempDir.delete(recursive: true));

    test('حالات queued ثم succeeded ووسم تجريبي', () async {
      var polls = 0;
      final mock = MockClient((request) async {
        if (request.url.path == '/v1/analyze') {
          return _json(_submission(overQuota: true, priority: 'low'), 202);
        }
        polls++;
        return _json(_job(polls == 1 ? 'queued' : 'succeeded'), 200);
      });
      final controller = AnalysisController(_client(mock));
      addTearDown(controller.dispose);
      final phases = <AnalysisPhase>[];
      controller.addListener(() => phases.add(controller.phase));

      final job = await controller.analyzeRecording(
        filePath: wav.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(job?.status, AnalysisJobStatus.succeeded);
      expect(phases, contains(AnalysisPhase.uploading));
      expect(phases, contains(AnalysisPhase.queued));
      expect(controller.phase, AnalysisPhase.succeeded);
      expect(controller.enteredGradualQueue, isTrue);
      expect(controller.isExperimental, isTrue);
      expect(controller.messageAr, contains('تجريبية'));
    });

    test('انقطاع الشبكة: مرحلة error ورسالة، بلا استثناء للواجهة', () async {
      final mock = MockClient(
        (_) async => throw const SocketException('offline'),
      );
      final controller = AnalysisController(_client(mock));
      addTearDown(controller.dispose);

      final job = await controller.analyzeRecording(
        filePath: wav.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(job, isNull);
      expect(controller.phase, AnalysisPhase.error);
      expect(controller.error, isA<AnalysisNetworkException>());
      expect(controller.messageAr, contains('تعذّر الاتصال'));
    });

    test('مهمة فاشلة على الخادم: مرحلة failed', () async {
      final mock = MockClient((request) async {
        if (request.url.path == '/v1/analyze') {
          return _json(_submission(), 202);
        }
        return _json(_job('failed'), 200);
      });
      final controller = AnalysisController(_client(mock));
      addTearDown(controller.dispose);

      final job = await controller.analyzeRecording(
        filePath: wav.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(job?.status, AnalysisJobStatus.failed);
      expect(controller.phase, AnalysisPhase.failed);
      expect(controller.messageAr, contains('فشل التحليل'));
    });

    test('بلا خادم مضبوط: رسالة صادقة فورًا بلا طلب شبكة', () async {
      var requests = 0;
      final mock = MockClient((request) async {
        requests++;
        return _json(_submission(), 202);
      });
      final controller = AnalysisController(
        AnalysisClient(
          baseUrl: Uri.parse('http://10.0.2.2:8000'),
          httpClient: mock,
        ),
      );
      addTearDown(controller.dispose);

      final job = await controller.analyzeRecording(
        filePath: wav.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(job, isNull);
      expect(requests, 0);
      expect(controller.phase, AnalysisPhase.error);
      expect(controller.error?.code, 'SERVICE_NOT_CONFIGURED');
      expect(controller.messageAr, contains('غير مفعّلة بعد'));
      // بيئة الاختبار debug = بوابة تجربة مفتوحة: الرسالة تدلّ على
      // مكان إدخال خادم التجربة بدل إغلاق الباب، وبلا لوم الاتصال.
      expect(controller.messageAr, contains('إعدادات تجربة التحليل'));
      expect(controller.messageAr, contains('لم يُرفع'));
      expect(controller.messageAr, isNot(contains('تحقق من اتصالك')));
    });
  });
}
