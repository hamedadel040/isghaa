// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة متخصص عائلة/حسابات/مزامنة/باك إند/عميل تحليل
// (2026-12-20): اسم multipart بلا هوية بعد التنقية، وانتهاء
// جلسة ضخم لا ينهار خارج FormatException، وRetry-After ضخم
// لا يفيض فيتحول إعادة فورية بلا انتظار.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/dev_endpoint.dart';

void main() {
  group('safeMultipartFilename', () {
    test('اسم لا هوية له بعد التنقية يرجع recitation.wav', () {
      for (final raw in [
        '',
        '   ',
        '/tmp/\u0000\u001f',
        r'C:\Users\x\"""',
        '...',
        '___',
        '- -',
        '/tmp/',
      ]) {
        expect(safeMultipartFilename(raw), 'recitation.wav', reason: raw);
      }
    });

    test('اسم حقيقي يبقى بلا مسار ولا محارف تحكم ولا اقتباس', () {
      expect(safeMultipartFilename('/home/u/تلاوة ١.wav'), 'تلاوة ١.wav');
      expect(safeMultipartFilename('a\nb"c.wav'), 'a_b_c.wav');
      expect(safeMultipartFilename(r'C:\x\rec.wav'), 'rec.wav');
    });

    test('اسم مزروع طويل يُقص مع حفظ الامتداد', () {
      final safe = safeMultipartFilename('${'a' * 500}.wav');
      expect(safe.runes.length, lessThanOrEqualTo(128));
      expect(safe, endsWith('.wav'));
    });
  });

  test('نفق التطوير ينقّي اسم الملف كعميل الإنتاج', () async {
    late http.BaseRequest seen;
    final client = DevTunnelClient(
      const DevEndpointSettings(
        baseUrl: 'https://tunnel.example.invalid',
        apiKey: 'test-key',
      ),
      httpClient: MockClient((request) async {
        seen = request;
        return http.Response(
          jsonEncode({
            'ok': true,
            'surah': 1,
            'ayah_start': 1,
            'ayah_end': 1,
            'riwaya': 'hafs',
            'errors': <dynamic>[],
            'error_count': 0,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    addTearDown(client.close);
    await client.analyzeBytes(
      bytes: const [1],
      filename: '/tmp/\u0000\u001f"',
      surah: 1,
      ayahStart: 1,
      ayahEnd: 1,
    );
    final body = (seen as http.Request).body;
    expect(body, contains('filename="recitation.wav"'));
    expect(body, isNot(contains('\u0000')));
  });

  test('انتهاء جلسة ضخم يُرفض FormatException لا انهيارًا', () {
    final now = DateTime.utc(2026, 12, 20, 12);
    Map<String, dynamic> sessionJson(Object expiresAt) => {
      'access_token': 'access-token-1',
      'refresh_token': 'refresh-token-1',
      'expires_at': expiresAt,
      'user': {'id': 'user-1', 'email': 'user@example.com'},
    };
    for (final huge in [1e13, 1e15, 1e18, double.maxFinite]) {
      expect(
        () => AccountSession.fromAuthJson(sessionJson(huge), now: now),
        throwsFormatException,
        reason: '$huge',
      );
    }
  });

  test('Retry-After ضخم لا يفيض ولا يعيد الرفع فورًا', () async {
    var posts = 0;
    final client = AnalysisClient(
      baseUrl: Uri.parse('https://backend.test'),
      httpClient: MockClient((_) async {
        posts++;
        return http.Response(
          jsonEncode({
            'detail': {
              'code': 'QUEUE_FULL',
              'message_ar': 'الطابور ممتلئ.',
              'message_en': 'Queue full.',
            },
          }),
          503,
          headers: {
            'content-type': 'application/json',
            // ثوانٍ تفيض Duration عند تحويلها ميكروثانية.
            'retry-after': '10000000000000',
          },
        );
      }),
      apiToken: 'test-token',
      delay: (_) async {},
    );
    await expectLater(
      client.submitBytes(
        bytes: const [1],
        filename: 'a.wav',
        surah: 1,
        ayahStart: 1,
        ayahEnd: 1,
      ),
      throwsA(
        isA<AnalysisClientException>().having(
          (e) => e.retryAfter,
          'retryAfter',
          allOf(isNotNull, greaterThan(Duration.zero)),
        ),
      ),
    );
    expect(posts, 1, reason: 'انتظار أطول من سقف الإعادة لا يُعاد تلقائيًا');
  });
}
