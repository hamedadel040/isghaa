// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات عميل استعادة كلمة المرور وحذف الحساب الإنتاجي —
/// وهمية بالكامل: HTTP محقون يسجل الطلبات ويرد ردود
/// GoTrue/PostgREST مصنوعة، ومخزن مُتحقق ذاكرة، وساعة ثابتة.
/// لا شبكة، لا بريد فعلي، لا حذف خادمي فعلي، لا Supabase حي.
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/account_recovery.dart';
import 'package:muaalem_app/account_recovery_client.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/password_reset_page.dart';

final _now = DateTime.utc(2026, 12, 19, 12);

const _config = SupabaseAuthConfig(
  url: 'https://example.supabase.co',
  anonKey: 'test-anon-key-0123456789abcdef',
);
final _redirect = Uri.parse('https://isghaa.example/auth/reset-password');

Map<String, dynamic> sessionJson({
  String access = 'access-token-1',
  String id = 'user-uuid-1',
  String email = 'user@example.com',
}) => {
  'access_token': access,
  'refresh_token': 'refresh-token-1',
  'token_type': 'bearer',
  'expires_in': 3600,
  'expires_at':
      _now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
  'user': {'id': id, 'email': email},
};

class FakeHttpClient extends http.BaseClient {
  FakeHttpClient(this.responses);

  final List<http.Response> responses;
  final List<http.BaseRequest> requests = [];
  final List<String> bodies = [];
  Object? throwOnSend;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    if (request is http.Request) bodies.add(request.body);
    final error = throwOnSend;
    if (error != null) throw error;
    final response = responses.removeAt(0);
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
    );
  }
}

http.Response jsonResponse(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

SupabaseAccountRecoveryPort portWith(
  FakeHttpClient fake, {
  SupabaseAuthConfig config = _config,
  Uri? redirect,
  bool noRedirect = false,
  MemoryPasswordResetVerifierStore? verifierStore,
}) => SupabaseAccountRecoveryPort(
  config: config,
  redirectUri: noRedirect ? null : (redirect ?? _redirect),
  verifierStore: verifierStore ?? MemoryPasswordResetVerifierStore(),
  httpClient: fake,
  clock: () => _now,
  random: Random(42),
);

void main() {
  group('إعداد رابط العودة والتوفر', () {
    test('رابط HTTPS بمسار الاستعادة فقط؛ غيره يفشل مغلقًا', () {
      expect(
        parsePasswordResetRedirect(
          'https://isghaa.example/auth/reset-password',
        ),
        _redirect,
      );
      for (final bad in [
        '',
        'isghaa://auth/reset-password',
        'http://isghaa.example/auth/reset-password',
        'https://isghaa.example/reset',
        'https://isghaa.example/auth/reset-password?next=/x',
        'https://isghaa.example/auth/reset-password#frag',
        'https://user:pass@isghaa.example/auth/reset-password',
      ]) {
        expect(parsePasswordResetRedirect(bad), isNull, reason: bad);
      }
    });

    test('بلا إعداد: لا توفر ولا شبكة؛ بلا رابط عودة: حذف فقط', () async {
      final fake = FakeHttpClient([]);
      final unconfigured = portWith(
        fake,
        config: const SupabaseAuthConfig(url: '', anonKey: ''),
      );
      expect(unconfigured.isAvailable, isFalse);
      expect(unconfigured.isPasswordResetAvailable, isFalse);
      expect(unconfigured.isAccountDeletionAvailable, isFalse);
      await expectLater(
        unconfigured.requestPasswordReset(email: 'user@example.com'),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.unavailable,
          ),
        ),
      );
      final deleteOnly = portWith(fake, noRedirect: true);
      expect(deleteOnly.isAccountDeletionAvailable, isTrue);
      expect(deleteOnly.isPasswordResetAvailable, isFalse);
      expect(deleteOnly.isAvailable, isFalse);
      expect(fake.requests, isEmpty);
    });

    test('اسم مسار الرابط العميق يُركّب على أصل الرابط المضبوط', () {
      expect(
        passwordResetLinkFromRouteName(
          '/auth/reset-password?code=abc123',
          _redirect,
        ),
        Uri.parse('https://isghaa.example/auth/reset-password?code=abc123'),
      );
      expect(passwordResetLinkFromRouteName('/', _redirect), isNull);
      expect(passwordResetLinkFromRouteName('/mushaf', _redirect), isNull);
      expect(
        passwordResetLinkFromRouteName(
          'https://evil.example/auth/reset-password?code=abc123',
          _redirect,
        ),
        isNull,
      );
      expect(
        passwordResetLinkFromRouteName('/auth/reset-password?code=x', null),
        isNull,
      );
    });
  });

  group('طلب الاستعادة PKCE وحياد التعداد', () {
    test('طلب ناجح: recover برابط العودة وتحدي S256 ومُتحقق محفوظ', () async {
      final fake = FakeHttpClient([jsonResponse({})]);
      final store = MemoryPasswordResetVerifierStore();
      final port = portWith(fake, verifierStore: store);
      await port.requestPasswordReset(email: ' user@example.com ');
      final request = fake.requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/auth/v1/recover');
      expect(
        request.url.queryParameters['redirect_to'],
        'https://isghaa.example/auth/reset-password',
      );
      expect(request.headers['apikey'], _config.anonKey);
      final body = jsonDecode(fake.bodies.single) as Map<String, dynamic>;
      expect(body['email'], 'user@example.com');
      expect(body['code_challenge_method'], 's256');
      expect(body['code_challenge'], isA<String>());
      expect(body.containsKey('password'), isFalse);
      // المُتحقق محفوظ محليًا ولا يسافر؛ التحدي وحده في الطلب.
      final verifier = await store.load(_now);
      expect(verifier, isNotNull);
      expect(fake.bodies.single.contains(verifier!), isFalse);
    });

    test('لا حساب/رفض 4xx: نجاح محايد بلا كشف وجود', () async {
      for (final response in [
        jsonResponse({'error_code': 'user_not_found'}, 404),
        jsonResponse({'msg': 'User not found'}, 400),
        jsonResponse({'error_code': 'validation_failed'}, 422),
      ]) {
        final fake = FakeHttpClient([response]);
        await portWith(fake).requestPasswordReset(email: 'ghost@example.com');
      }
    });

    test('حد معدل وخادم وشبكة تُصنّف ولا تُبتلع', () async {
      Future<AccountRecoveryErrorKind> kindOf(FakeHttpClient fake) async {
        try {
          await portWith(fake).requestPasswordReset(email: 'user@example.com');
          fail('expected throw');
        } on AccountRecoveryException catch (e) {
          return e.kind;
        }
      }

      expect(
        await kindOf(
          FakeHttpClient([
            jsonResponse({'error_code': 'over_email_send_rate_limit'}, 429),
          ]),
        ),
        AccountRecoveryErrorKind.rateLimited,
      );
      expect(
        await kindOf(
          FakeHttpClient([
            jsonResponse({'msg': 'boom'}, 500),
          ]),
        ),
        AccountRecoveryErrorKind.server,
      );
      expect(
        await kindOf(
          FakeHttpClient([])..throwOnSend = http.ClientException('offline'),
        ),
        AccountRecoveryErrorKind.network,
      );
    });

    test('بريد مشوّه يُرفض محليًا بلا شبكة ولا مُتحقق', () async {
      final fake = FakeHttpClient([]);
      final store = MemoryPasswordResetVerifierStore();
      await expectLater(
        portWith(
          fake,
          verifierStore: store,
        ).requestPasswordReset(email: 'not-an-email'),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.invalidEmail,
          ),
        ),
      );
      expect(fake.requests, isEmpty);
      expect(store.raw, isNull);
    });

    test('طلب فاشل يعيد المُتحقق السابق بعمره الأصلي لا ممدّدًا', () async {
      final store = MemoryPasswordResetVerifierStore();
      final createdAt = _now.subtract(const Duration(minutes: 110));
      await store.save('v' * 64, createdAt);
      final fake = FakeHttpClient([
        jsonResponse({'error_code': 'over_email_send_rate_limit'}, 429),
      ]);
      await expectLater(
        portWith(
          fake,
          verifierStore: store,
        ).requestPasswordReset(email: 'user@example.com'),
        throwsA(isA<AccountRecoveryException>()),
      );
      // الرابط السابق ما زال صالحًا حتى انتهائه الأصلي فقط
      // (بعد ١٠ دقائق)، لا ساعتين من الطلب الفاشل.
      expect(await store.load(_now), 'v' * 64);
      expect(await store.load(_now.add(const Duration(minutes: 11))), isNull);
    });
  });

  group('إكمال الاستعادة من رابط العودة', () {
    Future<MemoryPasswordResetVerifierStore> storeWithVerifier() async {
      final store = MemoryPasswordResetVerifierStore();
      await store.save('v' * 64, _now);
      return store;
    }

    final link = Uri.parse(
      'https://isghaa.example/auth/reset-password?code=auth-code-1234567890',
    );

    test('تبادل ناجح ثم تغيير كلمة وإبطال شامل ومسح المُتحقق', () async {
      final store = await storeWithVerifier();
      final fake = FakeHttpClient([
        jsonResponse(sessionJson(access: 'recovery-access')),
        jsonResponse({'id': 'user-uuid-1'}),
        http.Response('', 204),
      ]);
      final port = portWith(fake, verifierStore: store);
      final session = await port.exchangePasswordResetLink(link);
      expect(session.user.email, 'user@example.com');
      expect(fake.requests[0].url.path, '/auth/v1/token');
      expect(fake.requests[0].url.queryParameters['grant_type'], 'pkce');
      final exchangeBody = jsonDecode(fake.bodies[0]) as Map<String, dynamic>;
      expect(exchangeBody['auth_code'], 'auth-code-1234567890');
      expect(exchangeBody['code_verifier'], 'v' * 64);
      expect(store.raw, isNull);

      final revoked = await port.completePasswordReset(
        recoverySession: session,
        newPassword: 'new-password-123',
      );
      expect(revoked, isTrue);
      expect(fake.requests[1].method, 'PUT');
      expect(fake.requests[1].url.path, '/auth/v1/user');
      expect(
        fake.requests[1].headers['Authorization'],
        'Bearer recovery-access',
      );
      expect(fake.requests[2].url.path, '/auth/v1/logout');
      expect(fake.requests[2].url.queryParameters['scope'], 'global');
    });

    test('رابط غريب/توكنات fragment/معامل زائد: رفض بلا شبكة', () async {
      final store = await storeWithVerifier();
      final fake = FakeHttpClient([]);
      final port = portWith(fake, verifierStore: store);
      for (final bad in [
        Uri.parse(
          'https://evil.example/auth/reset-password?code=auth-code-1234567890',
        ),
        Uri.parse(
          'https://isghaa.example/auth/reset-password#access_token=x&type=recovery',
        ),
        Uri.parse(
          'https://isghaa.example/auth/reset-password?code=auth-code-1234567890&next=/admin',
        ),
        Uri.parse(
          'https://isghaa.example/auth/reset-password?error=access_denied',
        ),
        Uri.parse('https://isghaa.example/auth/reset-password'),
      ]) {
        await expectLater(
          port.exchangePasswordResetLink(bad),
          throwsA(
            isA<AccountRecoveryException>().having(
              (e) => e.kind,
              'kind',
              AccountRecoveryErrorKind.invalidResetLink,
            ),
          ),
          reason: '$bad',
        );
      }
      expect(fake.requests, isEmpty);
    });

    test('بلا مُتحقق (جهاز آخر) أو منتهٍ: رفض بلا شبكة', () async {
      final fake = FakeHttpClient([]);
      await expectLater(
        portWith(fake).exchangePasswordResetLink(link),
        throwsA(isA<AccountRecoveryException>()),
      );
      final expired = MemoryPasswordResetVerifierStore();
      await expired.save(
        'v' * 64,
        _now.subtract(kPasswordResetVerifierTtl + const Duration(minutes: 1)),
      );
      await expectLater(
        portWith(fake, verifierStore: expired).exchangePasswordResetLink(link),
        throwsA(isA<AccountRecoveryException>()),
      );
      expect(fake.requests, isEmpty);
      expect(expired.raw, isNull);
    });

    test('كود مستهلَك: رابط غير صالح ومسح مُتحقق؛ شبكة: بقاؤه', () async {
      final store = await storeWithVerifier();
      final fake = FakeHttpClient([
        jsonResponse({'error_code': 'flow_state_not_found'}, 400),
      ]);
      await expectLater(
        portWith(fake, verifierStore: store).exchangePasswordResetLink(link),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.invalidResetLink,
          ),
        ),
      );
      expect(store.raw, isNull);

      final store2 = await storeWithVerifier();
      final fake2 = FakeHttpClient([])
        ..throwOnSend = http.ClientException('offline');
      await expectLater(
        portWith(fake2, verifierStore: store2).exchangePasswordResetLink(link),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.network,
          ),
        ),
      );
      expect(store2.raw, isNotNull);
    });

    test('كلمة ضعيفة خادميًا مصنّفة؛ فشل الإبطال الشامل يُعلن', () async {
      final session = AccountSession(
        user: const AccountUser(id: 'user-uuid-1', email: 'user@example.com'),
        accessToken: 'recovery-access',
        refreshToken: 'recovery-refresh',
        expiresAt: _now.add(const Duration(hours: 1)),
      );
      final weak = FakeHttpClient([
        jsonResponse({'error_code': 'weak_password'}, 422),
      ]);
      await expectLater(
        portWith(weak).completePasswordReset(
          recoverySession: session,
          newPassword: 'long-enough-123',
        ),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.weakPassword,
          ),
        ),
      );
      final revokeFails = FakeHttpClient([
        jsonResponse({'id': 'user-uuid-1'}),
        jsonResponse({'msg': 'boom'}, 500),
      ]);
      expect(
        await portWith(revokeFails).completePasswordReset(
          recoverySession: session,
          newPassword: 'new-password-123',
        ),
        isFalse,
      );
    });

    test('متحكم الإكمال: تبادل مرة، عدم تطابق، نجاح ومسح جلسة', () async {
      final store = await storeWithVerifier();
      final fake = FakeHttpClient([
        jsonResponse(sessionJson(access: 'recovery-access')),
        jsonResponse({'id': 'user-uuid-1'}),
        http.Response('', 204),
      ]);
      final controller = PasswordResetCompletionController(
        port: portWith(fake, verifierStore: store),
        link: link,
      );
      addTearDown(controller.dispose);
      await controller.start();
      await controller.start(); // لا تبادل ثانٍ
      expect(controller.step, PasswordResetCompletionStep.ready);
      expect(controller.accountEmail, 'user@example.com');
      expect(fake.requests.length, 1);
      expect(
        await controller.submit('new-password-123', 'different-123'),
        isFalse,
      );
      expect(controller.error?.kind, AccountRecoveryErrorKind.passwordMismatch);
      expect(fake.requests.length, 1);
      expect(
        await controller.submit('new-password-123', 'new-password-123'),
        isTrue,
      );
      expect(controller.step, PasswordResetCompletionStep.done);
      expect(controller.allSessionsRevoked, isTrue);
      expect(controller.canSubmit, isFalse);
    });
  });

  group('حذف الحساب خادميًا', () {
    Future<void> deleteWith(FakeHttpClient fake) => portWith(fake)
        .deleteAccount(
          accessToken: 'access-token-1',
          email: 'user@example.com',
          expectedUserId: 'user-uuid-1',
          password: 'correct-password',
        );

    test('إعادة مصادقة ثم RPC بالجلسة الطازجة؛ نجاح 204', () async {
      final fake = FakeHttpClient([
        jsonResponse(sessionJson(access: 'fresh-access')),
        http.Response('', 204),
      ]);
      await deleteWith(fake);
      expect(fake.requests[0].url.path, '/auth/v1/token');
      expect(fake.requests[0].url.queryParameters['grant_type'], 'password');
      expect(fake.requests[1].url.path, '/rest/v1/rpc/delete_my_account');
      expect(fake.requests[1].headers['Authorization'], 'Bearer fresh-access');
      expect(fake.requests[1].headers['apikey'], _config.anonKey);
      expect(fake.bodies[1], '{}');
    });

    test('كلمة خاطئة: لا RPC أصلًا وخطأ كلمة مرور', () async {
      final fake = FakeHttpClient([
        jsonResponse({'error_code': 'invalid_credentials'}, 400),
      ]);
      await expectLater(
        deleteWith(fake),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.wrongPassword,
          ),
        ),
      );
      expect(fake.requests.length, 1);
    });

    test('جلسة طازجة لشخص آخر: لا حذف', () async {
      final fake = FakeHttpClient([
        jsonResponse(sessionJson(id: 'someone-else')),
        http.Response('', 204),
      ]);
      await expectLater(
        deleteWith(fake),
        throwsA(isA<AccountRecoveryException>()),
      );
      // إعادة مصادقة + إبطال جلستها الطازجة، ولا RPC حذف أبدًا.
      expect(fake.requests.length, 2);
      expect(fake.requests[1].url.path, '/auth/v1/logout');
    });

    test('RPC غائب (مخطط غير مطبق): غير مفعّل صراحةً', () async {
      final fake = FakeHttpClient([
        jsonResponse(sessionJson(access: 'fresh-access')),
        jsonResponse({
          'code': 'PGRST202',
          'message': 'Could not find the function public.delete_my_account',
        }, 404),
        http.Response('', 204),
      ]);
      await expectLater(
        deleteWith(fake),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.unavailable,
          ),
        ),
      );
    });

    test('فشل RPC/شبكة مصنّف بلا ادعاء نجاح', () async {
      final fake = FakeHttpClient([
        jsonResponse(sessionJson(access: 'fresh-access')),
        jsonResponse({'message': 'boom-secret'}, 500),
        http.Response('', 204),
      ]);
      try {
        await deleteWith(fake);
        fail('expected throw');
      } on AccountRecoveryException catch (e) {
        expect(e.kind, AccountRecoveryErrorKind.server);
        expect(e.toString(), isNot(contains('boom-secret')));
      }
      final offline = FakeHttpClient([])
        ..throwOnSend = http.ClientException('offline');
      await expectLater(
        deleteWith(offline),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.network,
          ),
        ),
      );
    });
  });

  testWidgets('صفحة الإكمال: نموذج، عدم تطابق، نجاح معلن', (tester) async {
    final store = MemoryPasswordResetVerifierStore();
    await store.save('v' * 64, _now);
    final fake = FakeHttpClient([
      jsonResponse(sessionJson(access: 'recovery-access')),
      jsonResponse({'id': 'user-uuid-1'}),
      http.Response('', 204),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => AppLanguageScope(
          language: AppLanguage.ar,
          child: LocalizedDirectionality(
            language: AppLanguage.ar,
            child: child!,
          ),
        ),
        home: PasswordResetPage(
          link: Uri.parse(
            'https://isghaa.example/auth/reset-password?code=auth-code-1234567890',
          ),
          port: portWith(fake, verifierStore: store),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('user@example.com'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('password-reset-new-password')),
      'new-password-123',
    );
    await tester.enterText(
      find.byKey(const ValueKey('password-reset-confirm-password')),
      'different-123',
    );
    await tester.tap(
      find.byKey(const ValueKey('password-reset-complete-submit')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('غير متطابقتين'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('password-reset-confirm-password')),
      'new-password-123',
    );
    await tester.tap(
      find.byKey(const ValueKey('password-reset-complete-submit')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('password-reset-done')), findsOneWidget);
    expect(find.textContaining('غُيّرت كلمة مرورك'), findsOneWidget);
  });

  testWidgets('صفحة الإكمال برابط ميت: خطأ صريح ونموذج معطّل', (tester) async {
    final fake = FakeHttpClient([]);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => AppLanguageScope(
          language: AppLanguage.ar,
          child: LocalizedDirectionality(
            language: AppLanguage.ar,
            child: child!,
          ),
        ),
        home: PasswordResetPage(
          link: Uri.parse(
            'https://isghaa.example/auth/reset-password?code=auth-code-1234567890',
          ),
          port: portWith(fake),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('password-reset-complete-error')),
      findsOneWidget,
    );
    expect(find.textContaining('رابط الاستعادة غير صالح'), findsOneWidget);
    final submit = tester.widget<FilledButton>(
      find.byKey(const ValueKey('password-reset-complete-submit')),
    );
    expect(submit.onPressed, isNull);
    expect(fake.requests, isEmpty);
  });
}
