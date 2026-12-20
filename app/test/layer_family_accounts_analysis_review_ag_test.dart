// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة متخصص عائلة/أطفال/حسابات/مزامنة/باك إند/تحليل (ag):
// مسح هوية الجهاز (حذف كل البيانات) أثناء قراءة الهوية المخزنة
// أو أثناء مسح إعادة التسجيل لا يبعث التوكن الممسوح ولا يسجّل
// هوية جديدة بعده؛ الفشل مغلق قبل أي رفع.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/device_identity.dart';

final _now = DateTime.utc(2026, 12, 20, 12);
const _token = 'v1.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.1.2.sig-one';

DeviceIdentity _stored() => DeviceIdentity(
  deviceId: 'a' * 32,
  token: _token,
  expiresAt: DateTime.utc(2027, 1, 18, 12),
);

/// مخزن يقرأ الهوية ثم يقع مسح خارجي قبل أن تعود القراءة:
/// لقطة ما قبل المسح لا يجوز أن تُستعمل بعده.
class _ClearDuringLoadStore extends MemoryDeviceTokenStore {
  _ClearDuringLoadStore(super.initial);

  @override
  Future<DeviceIdentity?> load() async {
    final snapshot = current;
    await clear(); // حذف كل البيانات أثناء القراءة
    return snapshot;
  }
}

/// مخزن يقع فيه مسح خارجي ثانٍ أثناء مسح إعادة التسجيل نفسه.
class _ClearDuringClearStore extends MemoryDeviceTokenStore {
  _ClearDuringClearStore(super.initial);

  @override
  Future<void> clear() async {
    await super.clear(); // مسح إعادة التسجيل
    await super.clear(); // حذف كل البيانات متزامنًا
  }
}

void main() {
  test(
    'مسح الهوية أثناء قراءتها: لا رفع بالتوكن الممسوح ولا تسجيل جديد',
    () async {
      var registerCalls = 0;
      var analyzeCalls = 0;
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: MockClient((request) async {
          if (request.url.path == '/v1/devices/register') {
            registerCalls++;
          }
          if (request.url.path == '/v1/analyze') analyzeCalls++;
          return http.Response(
            jsonEncode({
              'detail': {
                'code': 'NOT_FOUND',
                'message_ar': 'غير موجود',
                'message_en': 'not found',
              },
            }),
            404,
            headers: {'content-type': 'application/json'},
          );
        }),
        deviceTokenStore: _ClearDuringLoadStore(_stored()),
        pollInterval: Duration.zero,
        delay: (_) async {},
        now: () => _now,
      );

      await expectLater(
        client.submitBytes(
          bytes: const [1, 2, 3],
          filename: 'tasmee.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        ),
        throwsA(
          isA<AnalysisClientException>().having(
            (e) => e.code,
            'code',
            'DEVICE_IDENTITY_CLEARED',
          ),
        ),
      );
      expect(analyzeCalls, 0, reason: 'الصوت لا يُرفع بتوكن مُسح');
      expect(registerCalls, 0, reason: 'لا هوية جديدة بعد حذف شامل');
    },
  );

  test(
    'مسح خارجي أثناء مسح إعادة التسجيل بعد 401: لا تسجيل ولا رفع ثانٍ',
    () async {
      var registerCalls = 0;
      var analyzeCalls = 0;
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case '/v1/devices/register':
              registerCalls++;
              return http.Response(
                jsonEncode({
                  'device_id': 'b' * 32,
                  'device_token': 'v1.${'b' * 32}.1.2.sig-two',
                  'token_type': 'device',
                  'expires_at': '2027-01-18T12:00:00+00:00',
                  'expires_in_seconds': 30 * 24 * 3600,
                }),
                201,
                headers: {'content-type': 'application/json'},
              );
            case '/v1/analyze':
              analyzeCalls++;
              return http.Response(
                jsonEncode({
                  'detail': {
                    'code': 'DEVICE_TOKEN_INVALID',
                    'message_ar': 'توكن غير صالح',
                    'message_en': 'invalid token',
                  },
                }),
                401,
                headers: {'content-type': 'application/json'},
              );
            default:
              return http.Response('{}', 404);
          }
        }),
        deviceTokenStore: _ClearDuringClearStore(_stored()),
        pollInterval: Duration.zero,
        delay: (_) async {},
        now: () => _now,
      );

      await expectLater(
        client.submitBytes(
          bytes: const [1, 2, 3],
          filename: 'tasmee.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        ),
        throwsA(
          isA<AnalysisClientException>().having(
            (e) => e.code,
            'code',
            'DEVICE_IDENTITY_CLEARED',
          ),
        ),
      );
      expect(analyzeCalls, 1, reason: 'الرفع الأول وحده قبل المسح');
      expect(registerCalls, 0, reason: 'لا هوية جديدة بعد حذف شامل');
    },
  );
}
