// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة متخصص عائلة/حسابات/مزامنة/تحليل (2026-12-20):
// توكن جهاز ملغي (DEVICE_TOKEN_REVOKED) يعيد التسجيل مرة واحدة
// بدل حبس صاحب الجهاز حتى انتهاء التوكن، وذاكرة مفاتيح عدم
// التكرار المحتجزة بعد الفشل مقصوصة فلا تراكم بلا حد.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/device_identity.dart';

http.Response _json(Object body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> _error(String code) => {
  'detail': {'code': code, 'message_ar': 'رسالة.', 'message_en': 'Message.'},
};

Map<String, dynamic> _registerBody(String token) => {
  'device_id': 'a' * 32,
  'device_token': token,
  'token_type': 'device',
  'issued_at': '2026-12-20T12:00:00+00:00',
  'expires_at': '2027-01-19T12:00:00+00:00',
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
  'idempotent_replay': false,
  'message_ar': 'استُلم طلبك.',
  'message_en': 'Queued.',
};

void main() {
  group('DEVICE_TOKEN_REVOKED', () {
    test('رفع بتوكن ملغي: إعادة تسجيل واحدة وإعادة رفع واحدة', () async {
      var registerCalls = 0;
      final analyzeAuth = <String?>[];
      final mock = MockClient((request) async {
        switch (request.url.path) {
          case '/v1/devices/register':
            registerCalls++;
            return _json(
              _registerBody(
                registerCalls == 1 ? 'revoked-token' : 'fresh-token',
              ),
              201,
            );
          case '/v1/analyze':
            analyzeAuth.add(request.headers['authorization']);
            if (analyzeAuth.length == 1) {
              return _json(_error('DEVICE_TOKEN_REVOKED'), 401);
            }
            return _json(_submission(), 202);
          default:
            return _json(_error('NOT_FOUND'), 404);
        }
      });
      final store = MemoryDeviceTokenStore();
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: mock,
        deviceTokenStore: store,
        now: () => DateTime.utc(2026, 12, 20, 12),
      );
      final submission = await client.submitBytes(
        bytes: const [1, 2, 3],
        filename: 'tasmee.wav',
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      expect(submission.jobId, 'job-1');
      expect(registerCalls, 2);
      expect(analyzeAuth, ['Bearer revoked-token', 'Bearer fresh-token']);
      expect(store.current?.token, 'fresh-token');
    });

    test('متابعة مهمة بتوكن ملغي: إعادة تسجيل ثم قراءة بالجديد', () async {
      var registerCalls = 0;
      final jobAuth = <String?>[];
      final mock = MockClient((request) async {
        switch (request.url.path) {
          case '/v1/devices/register':
            registerCalls++;
            return _json(
              _registerBody(
                registerCalls == 1 ? 'revoked-token' : 'fresh-token',
              ),
              201,
            );
          default:
            jobAuth.add(request.headers['authorization']);
            if (jobAuth.length == 1) {
              return _json(_error('DEVICE_TOKEN_REVOKED'), 401);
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
      });
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: mock,
        deviceTokenStore: MemoryDeviceTokenStore(),
        now: () => DateTime.utc(2026, 12, 20, 12),
      );
      final job = await client.getJob('job-1');
      expect(job.jobId, 'job-1');
      expect(registerCalls, 2);
      expect(jobAuth, ['Bearer revoked-token', 'Bearer fresh-token']);
    });
  });

  group('سقف مفاتيح عدم التكرار المحتجزة', () {
    test('الأقدم فشلًا يُنسى بعد السقف والأحدث يبقى بمفتاحه', () async {
      var factoryCalls = 0;
      final seenKeys = <String?>[];
      final mock = MockClient((request) async {
        seenKeys.add(request.headers['idempotency-key']);
        return _json(_error('INVALID_AYAH_RANGE'), 422);
      });
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: mock,
        apiToken: 'test-token',
        idempotencyKeyFactory: () => 'key-${++factoryCalls}',
      );
      Future<void> submitFailing(int size) async {
        try {
          await client.submitBytes(
            bytes: List<int>.filled(size, 7),
            filename: 'tasmee.wav',
            surah: 1,
            ayahStart: 1,
            ayahEnd: 7,
          );
          fail('كان يجب أن يرمي');
        } on AnalysisClientException catch (e) {
          expect(e.code, 'INVALID_AYAH_RANGE');
        }
      }

      // 33 تسجيلًا متمايزًا فاشلًا: السقف 32، فيُنسى الأول.
      for (var size = 1; size <= 33; size++) {
        await submitFailing(size);
      }
      expect(factoryCalls, 33);
      // الأحدث ما زال بمفتاحه الأصلي عند الإعادة اليدوية.
      await submitFailing(33);
      expect(factoryCalls, 33);
      expect(seenKeys.last, 'key-33');
      // الأقدم نُسي: إعادته تبدأ محاولة منطقية بمفتاح جديد.
      await submitFailing(1);
      expect(factoryCalls, 34);
      expect(seenKeys.first, 'key-1');
      expect(seenKeys.last, 'key-34');
    });
  });
}
