// SPDX-License-Identifier: AGPL-3.0-or-later
// عقد idempotency الخادمي من جهة العميل: replay بنفس المهمة،
// إعادة تلقائية عند IDEMPOTENCY_IN_PROGRESS بنفس المفتاح، تعارض
// المفتاح بلا إعادة، وإعلان الدعم في /health.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/analysis_client.dart';

http.Response _json(Object body, int status, {Map<String, String>? headers}) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json', ...?headers},
    );

Map<String, dynamic> _error(String code) => {
  'detail': {'code': code, 'message_ar': 'رسالة.', 'message_en': 'Message.'},
};

Map<String, dynamic> _submission({bool replay = false}) => {
  'job_id': 'job-1',
  'status': replay ? 'succeeded' : 'queued',
  'priority': 'normal',
  'over_quota': false,
  'queue_position': 1,
  'poll_url': '/v1/jobs/job-1',
  'quota': {
    'daily_limit_minutes': 30.0,
    'used_minutes': 0.5,
    'remaining_minutes': 29.5,
    'over_quota': false,
  },
  'idempotent_replay': replay,
  'message_ar': 'استُلم طلبك.',
  'message_en': 'Queued.',
};

AnalysisClient _client(MockClient mock, {List<Duration>? delays}) =>
    AnalysisClient(
      baseUrl: Uri.parse('http://backend.test:8000'),
      httpClient: mock,
      apiToken: 'test-token',
      retryPolicy: const AnalysisRetryPolicy(
        maxAttempts: 3,
        baseDelay: Duration(milliseconds: 100),
        maxDelay: Duration(seconds: 5),
      ),
      delay: (d) async => delays?.add(d),
      idempotencyKeyFactory: () => 'stable-key-for-test',
    );

Future<AnalysisSubmission> _submit(AnalysisClient client) => client.submitBytes(
  bytes: const [1, 2, 3],
  filename: 'tasmee.wav',
  surah: 1,
  ayahStart: 1,
  ayahEnd: 7,
);

void main() {
  test('replay: نفس المهمة وعلم idempotentReplay وحصة أصلية', () async {
    final submission = await _submit(
      _client(MockClient((_) async => _json(_submission(replay: true), 202))),
    );
    expect(submission.jobId, 'job-1');
    expect(submission.idempotentReplay, isTrue);
    expect(submission.status, AnalysisJobStatus.succeeded);
    expect(submission.quota?.usedMinutes, 0.5);
  });

  test('غياب العلم من باك إند قديم يعني false', () async {
    final body = _submission()..remove('idempotent_replay');
    final submission = await _submit(
      _client(MockClient((_) async => _json(body, 202))),
    );
    expect(submission.idempotentReplay, isFalse);
  });

  test(
    'IDEMPOTENCY_IN_PROGRESS: إعادة تلقائية بنفس المفتاح بعد Retry-After',
    () async {
      var calls = 0;
      final keys = <String?>[];
      final delays = <Duration>[];
      final mock = MockClient((request) async {
        calls++;
        keys.add(request.headers['idempotency-key']);
        if (calls == 1) {
          return _json(
            _error('IDEMPOTENCY_IN_PROGRESS'),
            409,
            headers: {'retry-after': '2'},
          );
        }
        return _json(_submission(replay: true), 202);
      });
      final submission = await _submit(_client(mock, delays: delays));
      expect(submission.jobId, 'job-1');
      expect(submission.idempotentReplay, isTrue);
      expect(calls, 2);
      expect(keys, ['stable-key-for-test', 'stable-key-for-test']);
      expect(delays, [const Duration(seconds: 2)]);
    },
  );

  test('IDEMPOTENCY_KEY_CONFLICT: لا إعادة تلقائية ولا يدوية كما هي', () async {
    var calls = 0;
    final mock = MockClient((_) async {
      calls++;
      return _json(_error('IDEMPOTENCY_KEY_CONFLICT'), 409);
    });
    try {
      await _submit(_client(mock));
      fail('كان يجب أن يرمي');
    } on AnalysisClientException catch (e) {
      expect(e.code, 'IDEMPOTENCY_KEY_CONFLICT');
      expect(e.kind, AnalysisErrorKind.invalidRequest);
      expect(e.isAutoRetryable, isFalse);
      expect(e.canRetryManually, isFalse);
      expect(e.mayHaveReachedServer, isFalse);
    }
    expect(calls, 1);
  });

  test('INVALID_IDEMPOTENCY_KEY يصنف طلبًا غير صالح', () async {
    final mock = MockClient(
      (_) async => _json(_error('INVALID_IDEMPOTENCY_KEY'), 422),
    );
    try {
      await _submit(_client(mock));
      fail('كان يجب أن يرمي');
    } on AnalysisClientException catch (e) {
      expect(e.kind, AnalysisErrorKind.invalidRequest);
      expect(e.isAutoRetryable, isFalse);
    }
  });

  test('health يعلن دعم idempotency وغيابه يعني false', () async {
    Map<String, dynamic> healthBody({bool? supported}) => {
      'status': 'ok',
      'version': '1',
      'model_backend': 'fake',
      'model_name': 'fake',
      'is_fake_model': true,
      'max_concurrency': 1,
      'queue_depth': 0,
      'running_jobs': 0,
      'daily_quota_minutes': 30,
      'idempotency_supported': ?supported,
    };
    final supported = await _client(
      MockClient((_) async => _json(healthBody(supported: true), 200)),
    ).health();
    expect(supported.idempotencySupported, isTrue);
    final legacy = await _client(
      MockClient((_) async => _json(healthBody(), 200)),
    ).health();
    expect(legacy.idempotencySupported, isFalse);
  });
}
