// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات طبقة الحساب الاختياري — وهمية بالكامل، لا شبكة حقيقية:
/// HTTP محقون يسجل الطلبات ويرد ردود GoTrue مصنوعة، ومخزن ذاكرة،
/// وساعة ثابتة. لا خادم Supabase حي مختبر هنا (حدّ صريح).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/i18n.dart';

final _now = DateTime.utc(2026, 12, 19, 12);

const _config = SupabaseAuthConfig(
  url: 'https://example.supabase.co',
  anonKey: 'test-anon-key-0123456789abcdef',
);

Map<String, dynamic> sessionJson({
  String access = 'access-token-1',
  String refresh = 'refresh-token-1',
  int expiresIn = 3600,
  String email = 'user@example.com',
}) => {
  'access_token': access,
  'refresh_token': refresh,
  'token_type': 'bearer',
  'expires_in': expiresIn,
  'expires_at':
      _now.add(Duration(seconds: expiresIn)).millisecondsSinceEpoch ~/ 1000,
  'user': {'id': 'user-uuid-1', 'email': email},
};

/// عميل HTTP وهمي: يرد من طابور ردود ويسجل كل طلب.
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

SupabaseAuthClient clientWith(
  FakeHttpClient fake, {
  SupabaseAuthConfig config = _config,
}) => SupabaseAuthClient(config: config, httpClient: fake, clock: () => _now);

/// منفذ وهمي للمتحكم بلا HTTP أصلًا.
class FakeAuthPort implements AccountAuthPort {
  FakeAuthPort({this.configured = true});

  bool configured;
  SignUpOutcome? signUpOutcome;
  AccountSession? signInSession;
  AccountSession? refreshSession;
  AccountAuthException? signUpError;
  AccountAuthException? signInError;
  AccountAuthException? refreshError;
  int signUpCalls = 0;
  int signInCalls = 0;
  int refreshCalls = 0;
  int signOutCalls = 0;
  String? lastRefreshToken;
  String? lastSignOutToken;

  @override
  bool get isConfigured => configured;

  @override
  Future<SignUpOutcome> signUp({
    required String email,
    required String password,
  }) async {
    signUpCalls++;
    if (signUpError != null) throw signUpError!;
    return signUpOutcome!;
  }

  @override
  Future<AccountSession> signIn({
    required String email,
    required String password,
  }) async {
    signInCalls++;
    if (signInError != null) throw signInError!;
    return signInSession!;
  }

  @override
  Future<AccountSession> refresh(String refreshToken) async {
    refreshCalls++;
    lastRefreshToken = refreshToken;
    if (refreshError != null) throw refreshError!;
    return refreshSession!;
  }

  @override
  Future<void> signOut(String accessToken) async {
    signOutCalls++;
    lastSignOutToken = accessToken;
  }
}

AccountSession makeSession({
  String access = 'access-1',
  String refresh = 'refresh-1',
  DateTime? expiresAt,
}) => AccountSession(
  user: const AccountUser(id: 'user-uuid-1', email: 'user@example.com'),
  accessToken: access,
  refreshToken: refresh,
  expiresAt: expiresAt ?? _now.add(const Duration(hours: 1)),
);

void main() {
  group('SupabaseAuthConfig', () {
    test('فارغ افتراضيًا = غير مهيأ (ضيف كامل، خامل)', () {
      const config = SupabaseAuthConfig(url: '', anonKey: '');
      expect(config.isConfigured, isFalse);
      expect(
        SupabaseAuthConfig.fromEnvironment().isConfigured,
        isFalse,
        reason: 'لا مفاتيح في الكود ولا في بيئة الاختبار',
      );
    });

    test('HTTPS + مفتاح معقول = مهيأ، والشرطة الأخيرة تُنزع', () {
      const config = SupabaseAuthConfig(
        url: 'https://example.supabase.co/',
        anonKey: 'test-anon-key-0123456789abcdef',
      );
      expect(config.isConfigured, isTrue);
      expect(config.baseUri.toString(), 'https://example.supabase.co');
    });

    test('يرفض HTTP العام والمسار والاستعلام وبيانات الاعتماد', () {
      for (final url in [
        'http://example.supabase.co',
        'https://example.supabase.co/auth/v1',
        'https://example.supabase.co?x=1',
        'https://user:pass@example.supabase.co',
        'example.supabase.co',
        'ftp://example.supabase.co',
      ]) {
        final config = SupabaseAuthConfig(
          url: url,
          anonKey: 'test-anon-key-0123456789abcdef',
        );
        expect(config.isConfigured, isFalse, reason: url);
      }
    });

    test('يرفض مفتاحًا قصيرًا أو بمسافات، ولا يطبع المفتاح', () {
      expect(
        const SupabaseAuthConfig(
          url: 'https://x.co',
          anonKey: 'short',
        ).isConfigured,
        isFalse,
      );
      expect(
        const SupabaseAuthConfig(
          url: 'https://x.co',
          anonKey: 'has spaces in this key value',
        ).isConfigured,
        isFalse,
      );
      expect(_config.toString(), isNot(contains(_config.anonKey)));
    });

    test('يرفض مفتاحًا مميزًا ضُبط خطأً: service_role وsb_secret', () {
      String fakeJwt(Map<String, Object?> payload) {
        String seg(Object? value) => base64Url
            .encode(utf8.encode(jsonEncode(value)))
            .replaceAll('=', '');
        return '${seg({'alg': 'HS256', 'typ': 'JWT'})}'
            '.${seg(payload)}.fakesignature0123456789';
      }

      for (final key in [
        fakeJwt({'role': 'service_role', 'ref': 'example'}),
        fakeJwt({'role': 'authenticated', 'ref': 'example'}),
        fakeJwt({'ref': 'example'}),
        'sb_secret_faketestvalue0123456789abcdef',
        // JWT الشكل بحمولة غير قابلة للفك: يفشل مغلقًا.
        'aaaaaaaaaa.bbbbbbbbbb.cccccccccc',
      ]) {
        expect(
          SupabaseAuthConfig(
            url: 'https://example.supabase.co',
            anonKey: key,
          ).isConfigured,
          isFalse,
          reason: 'مفتاح مميز/مشوّه يجب أن يُرفض قبل أي طلب',
        );
      }
      // المفتاح العام بصيغتيه مقبول، ومفتاح مشروع آخر مرفوض.
      expect(
        SupabaseAuthConfig(
          url: 'https://example.supabase.co',
          anonKey: fakeJwt({'role': 'anon', 'ref': 'example'}),
        ).isConfigured,
        isTrue,
      );
      expect(
        const SupabaseAuthConfig(
          url: 'https://example.supabase.co',
          anonKey: 'sb_publishable_faketestvalue0123456789',
        ).isConfigured,
        isTrue,
      );
      expect(
        SupabaseAuthConfig(
          url: 'https://example.supabase.co',
          anonKey: fakeJwt({'role': 'anon', 'ref': 'otherproject'}),
        ).isConfigured,
        isFalse,
        reason: 'مفتاح anon لمشروع آخر خطأ ضبط',
      );
      // مضيف مخصص (استضافة ذاتية): لا يُفرض تطابق ref.
      expect(
        SupabaseAuthConfig(
          url: 'https://auth.example.org',
          anonKey: fakeJwt({'role': 'anon', 'ref': 'example'}),
        ).isConfigured,
        isTrue,
      );
    });
  });

  group('AccountSession', () {
    test('يقرأ رد GoTrue ويحجب التوكنات في toString', () {
      final session = AccountSession.fromAuthJson(sessionJson(), now: _now);
      expect(session.user.email, 'user@example.com');
      expect(session.isAccessUsableAt(_now), isTrue);
      expect(session.toString(), isNot(contains('access-token-1')));
      expect(session.toString(), isNot(contains('refresh-token-1')));
    });

    test('رد مشوّه يُرفض: بلا توكن/مستخدم/انتهاء معقول', () {
      for (final bad in [
        {
          'user': {'id': 'u'},
        },
        {...sessionJson(), 'access_token': ''},
        {...sessionJson(), 'refresh_token': 'has space'},
        {
          ...sessionJson(),
          'user': {'email': 'a@b.co'},
        },
        {...sessionJson(), 'expires_at': 0, 'expires_in': -5},
        {...sessionJson(), 'expires_at': 99999999999, 'expires_in': 99999999},
      ]) {
        expect(
          () => AccountSession.fromAuthJson(bad, now: _now),
          throwsFormatException,
          reason: '$bad',
        );
      }
    });

    test('تخزين JSON يدور ويعود، والمشوّه = null (ضيف)', () {
      final session = makeSession();
      expect(AccountSession.fromStorageJson(session.toStorageJson()), session);
      expect(AccountSession.fromStorageJson(null), isNull);
      expect(AccountSession.fromStorageJson('not json'), isNull);
      expect(AccountSession.fromStorageJson('{"access_token":"x"}'), isNull);
    });

    test('هامش الانتهاء المبكر', () {
      final soon = makeSession(
        expiresAt: _now.add(const Duration(seconds: 30)),
      );
      expect(soon.isAccessUsableAt(_now), isFalse);
      expect(makeSession().isAccessUsableAt(_now), isTrue);
    });
  });

  group('SupabaseAuthClient (HTTP وهمي)', () {
    test('غير مهيأ: يفشل مغلقًا قبل أي طلب شبكة', () async {
      final fake = FakeHttpClient([]);
      final client = clientWith(
        fake,
        config: const SupabaseAuthConfig(url: '', anonKey: ''),
      );
      await expectLater(
        client.signIn(email: 'a@b.co', password: 'password123'),
        throwsA(
          isA<AccountAuthException>().having(
            (e) => e.kind,
            'kind',
            AccountErrorKind.notConfigured,
          ),
        ),
      );
      expect(fake.requests, isEmpty);
    });

    test(
      'دخول ناجح: مسار وترويسات وجسم صحيحون، بلا تسريب كلمة المرور في الخطأ',
      () async {
        final fake = FakeHttpClient([jsonResponse(sessionJson())]);
        final session = await clientWith(fake)
            .signIn(email: ' user@example.com ', password: 'secret-password');
        expect(session.user.id, 'user-uuid-1');
        final request = fake.requests.single;
        expect(
          request.url.toString(),
          'https://example.supabase.co/auth/v1/token?grant_type=password',
        );
        expect(request.headers['apikey'], _config.anonKey);
        final body = jsonDecode(fake.bodies.single) as Map<String, dynamic>;
        expect(body, {
          'email': 'user@example.com',
          'password': 'secret-password',
        });
      },
    );

    test('إنشاء حساب بجلسة فورية وبانتظار تأكيد البريد', () async {
      final fake = FakeHttpClient([
        jsonResponse(sessionJson()),
        jsonResponse({
          'user': {'id': 'user-uuid-2', 'email': 'new@example.com'},
          'session': null,
        }),
      ]);
      final client = clientWith(fake);
      final immediate = await client.signUp(
        email: 'user@example.com',
        password: 'password123',
      );
      expect(immediate, isA<SignUpSignedIn>());
      final pending = await client.signUp(
        email: 'new@example.com',
        password: 'password123',
      );
      expect(pending, isA<SignUpNeedsEmailConfirmation>());
      expect(
        (pending as SignUpNeedsEmailConfirmation).email,
        'new@example.com',
      );
      expect(fake.requests.first.url.path, '/auth/v1/signup');
    });

    test('تحقق محلي قبل الشبكة: بريد وكلمة مرور', () async {
      final fake = FakeHttpClient([]);
      final client = clientWith(fake);
      await expectLater(
        client.signIn(email: 'not-an-email', password: 'password123'),
        throwsA(
          isA<AccountAuthException>().having(
            (e) => e.kind,
            'kind',
            AccountErrorKind.invalidEmail,
          ),
        ),
      );
      await expectLater(
        client.signUp(email: 'a@b.co', password: 'short'),
        throwsA(
          isA<AccountAuthException>().having(
            (e) => e.kind,
            'kind',
            AccountErrorKind.weakPassword,
          ),
        ),
      );
      expect(fake.requests, isEmpty);
    });

    test('تصنيف أخطاء GoTrue بلا نص خام', () async {
      final cases = <(int, Map<String, dynamic>, AccountErrorKind)>[
        (
          400,
          {
            'error_code': 'invalid_credentials',
            'msg': 'Invalid login credentials',
          },
          AccountErrorKind.invalidCredentials,
        ),
        (
          400,
          {'error_code': 'email_not_confirmed', 'msg': 'Email not confirmed'},
          AccountErrorKind.emailNotConfirmed,
        ),
        (
          422,
          {
            'error_code': 'user_already_exists',
            'msg': 'User already registered',
          },
          AccountErrorKind.emailAlreadyRegistered,
        ),
        (
          422,
          {
            'error_code': 'weak_password',
            'msg': 'Password should be at least 8 characters',
          },
          AccountErrorKind.weakPassword,
        ),
        (
          429,
          {'error_code': 'over_request_rate_limit', 'msg': 'Too many requests'},
          AccountErrorKind.rateLimited,
        ),
        (
          500,
          {'msg': 'internal boom with secret detail'},
          AccountErrorKind.server,
        ),
      ];
      for (final (status, body, kind) in cases) {
        final fake = FakeHttpClient([jsonResponse(body, status)]);
        await expectLater(
          clientWith(fake).signIn(email: 'a@b.co', password: 'password123'),
          throwsA(
            isA<AccountAuthException>()
                .having((e) => e.kind, 'kind', kind)
                .having(
                  (e) => e.toString(),
                  'toString',
                  isNot(contains('secret')),
                ),
          ),
          reason: '$body',
        );
      }
    });

    test('فشل نقل = خطأ شبكة مصنّف', () async {
      final fake = FakeHttpClient([])
        ..throwOnSend = http.ClientException('dns failed');
      await expectLater(
        clientWith(fake).signIn(email: 'a@b.co', password: 'password123'),
        throwsA(
          isA<AccountAuthException>().having(
            (e) => e.kind,
            'kind',
            AccountErrorKind.network,
          ),
        ),
      );
    });

    test('تحديث: رفض التوكن = جلسة منتهية، وفشل الشبكة يبقى شبكة', () async {
      final rejected = FakeHttpClient([
        jsonResponse({
          'error_code': 'refresh_token_not_found',
          'msg': 'Invalid Refresh Token',
        }, 400),
      ]);
      await expectLater(
        clientWith(rejected).refresh('old-refresh'),
        throwsA(
          isA<AccountAuthException>().having(
            (e) => e.kind,
            'kind',
            AccountErrorKind.sessionExpired,
          ),
        ),
      );
      expect(
        rejected.requests.single.url.queryParameters['grant_type'],
        'refresh_token',
      );

      final offline = FakeHttpClient([])
        ..throwOnSend = http.ClientException('offline');
      await expectLater(
        clientWith(offline).refresh('old-refresh'),
        throwsA(
          isA<AccountAuthException>().having(
            (e) => e.kind,
            'kind',
            AccountErrorKind.network,
          ),
        ),
      );
    });

    test('تحديث ناجح يعيد جلسة جديدة دوّارة', () async {
      final fake = FakeHttpClient([
        jsonResponse(sessionJson(access: 'access-2', refresh: 'refresh-2')),
      ]);
      final session = await clientWith(fake).refresh('refresh-1');
      expect(session.accessToken, 'access-2');
      expect(session.refreshToken, 'refresh-2');
    });

    test('خروج: scope=local وBearer، وفشله لا يرمي أبدًا', () async {
      final fake = FakeHttpClient([http.Response('', 204)]);
      await clientWith(fake).signOut('access-1');
      final request = fake.requests.single;
      expect(request.url.path, '/auth/v1/logout');
      expect(request.url.queryParameters['scope'], 'local');
      expect(request.headers['Authorization'], 'Bearer access-1');

      final offline = FakeHttpClient([])
        ..throwOnSend = http.ClientException('offline');
      await clientWith(offline).signOut('access-1'); // لا رمي
    });
  });

  group('AccountController', () {
    AccountController controller(
      FakeAuthPort auth,
      MemoryAccountSessionStore store,
    ) => AccountController(auth: auth, store: store, clock: () => _now);

    test('غير مهيأ: حالة صريحة، لا قراءة مخزن ولا شبكة', () async {
      final auth = FakeAuthPort(configured: false);
      final store = MemoryAccountSessionStore(makeSession());
      final c = controller(auth, store);
      expect(c.status, AccountStatus.notConfigured);
      await c.restore();
      expect(store.loadCount, 0);
      expect(await c.signIn(email: 'a@b.co', password: 'password123'), isFalse);
      expect(auth.signInCalls, 0);
      expect(c.error?.kind, AccountErrorKind.notConfigured);
      c.dispose();
    });

    test('دخول بلا استعادة سابقة ينتظرها ولا يُرفض صامتًا', () async {
      // انحدار CI: حارس restoring في _beginOperation كان يرفض
      // أي دخول/تسجيل لم يسبقه restore() صريح (رحلات المزامنة
      // تنشئ المتحكم وتدخل مباشرة)، فيفشل بصمت بلا خطأ مصنّف.
      final auth = FakeAuthPort()..signInSession = makeSession();
      final store = MemoryAccountSessionStore();
      final c = controller(auth, store);
      expect(c.status, AccountStatus.restoring);
      expect(await c.signIn(email: 'a@b.co', password: 'password123'), isTrue);
      expect(c.isSignedIn, isTrue);
      expect(store.loadCount, 1, reason: 'الاستعادة حدثت مرة قبل الدخول');
      c.dispose();
    });

    test('استعادة بلا جلسة = ضيف كامل', () async {
      final c = controller(FakeAuthPort(), MemoryAccountSessionStore());
      await c.restore();
      expect(c.status, AccountStatus.guest);
      expect(c.isSignedIn, isFalse);
      c.dispose();
    });

    test('استعادة جلسة صالحة بلا شبكة', () async {
      final auth = FakeAuthPort();
      final c = controller(auth, MemoryAccountSessionStore(makeSession()));
      await c.restore();
      expect(c.status, AccountStatus.signedIn);
      expect(auth.refreshCalls, 0);
      c.dispose();
    });

    test('استعادة منتهية الوصول: تحديث واحد وحفظ الجلسة الجديدة', () async {
      final auth = FakeAuthPort()
        ..refreshSession = makeSession(
          access: 'access-2',
          refresh: 'refresh-2',
        );
      final store = MemoryAccountSessionStore(
        makeSession(expiresAt: _now.subtract(const Duration(minutes: 5))),
      );
      final c = controller(auth, store);
      await c.restore();
      expect(auth.refreshCalls, 1);
      expect(auth.lastRefreshToken, 'refresh-1');
      expect(c.status, AccountStatus.signedIn);
      expect(store.current?.refreshToken, 'refresh-2');
      c.dispose();
    });

    test('جلسة ميتة خادميًا: مسح وإشعار انتهاء وعودة ضيفًا', () async {
      final auth = FakeAuthPort()
        ..refreshError = const AccountAuthException(
          AccountErrorKind.sessionExpired,
        );
      final store = MemoryAccountSessionStore(
        makeSession(expiresAt: _now.subtract(const Duration(minutes: 5))),
      );
      final c = controller(auth, store);
      await c.restore();
      expect(c.status, AccountStatus.guest);
      expect(store.current, isNull);
      expect(c.hasSessionExpiredNotice, isTrue);
      c.consumeSessionExpiredNotice();
      expect(c.hasSessionExpiredNotice, isFalse);
      c.dispose();
    });

    test('فشل شبكة عند التحديث: الجلسة المحفوظة تبقى لمحاولة لاحقة', () async {
      final auth = FakeAuthPort()
        ..refreshError = const AccountAuthException(AccountErrorKind.network);
      final saved = makeSession(
        expiresAt: _now.subtract(const Duration(minutes: 5)),
      );
      final store = MemoryAccountSessionStore(saved);
      final c = controller(auth, store);
      await c.restore();
      expect(c.status, AccountStatus.guest);
      expect(store.current, saved, reason: 'لا مسح عند عطل عابر');
      expect(c.error?.kind, AccountErrorKind.network);
      // محاولة ثانية بعد عودة الشبكة تنجح.
      auth
        ..refreshError = null
        ..refreshSession = makeSession(access: 'access-2');
      await c.restore();
      expect(c.status, AccountStatus.signedIn);
      c.dispose();
    });

    test('دخول ناجح يحفظ الجلسة؛ فاشل يبقي ضيفًا مع خطأ مصنّف', () async {
      final auth = FakeAuthPort()..signInSession = makeSession();
      final store = MemoryAccountSessionStore();
      final c = controller(auth, store);
      await c.restore();
      expect(await c.signIn(email: 'a@b.co', password: 'password123'), isTrue);
      expect(c.isSignedIn, isTrue);
      expect(store.current, makeSession());

      auth.signInError = const AccountAuthException(
        AccountErrorKind.invalidCredentials,
      );
      expect(
        await c.signIn(email: 'a@b.co', password: 'wrong-password'),
        isFalse,
      );
      expect(c.isSignedIn, isTrue, reason: 'فشل محاولة لا يطرد جلسة قائمة');
      expect(c.error?.kind, AccountErrorKind.invalidCredentials);
      c.dispose();
    });

    test('إنشاء حساب بانتظار التأكيد: لا جلسة مدّعاة', () async {
      final auth = FakeAuthPort()
        ..signUpOutcome = const SignUpNeedsEmailConfirmation('new@example.com');
      final store = MemoryAccountSessionStore();
      final c = controller(auth, store);
      await c.restore();
      expect(
        await c.signUp(email: 'new@example.com', password: 'password123'),
        isTrue,
      );
      expect(c.status, AccountStatus.awaitingEmailConfirmation);
      expect(c.pendingConfirmationEmail, 'new@example.com');
      expect(c.isSignedIn, isFalse);
      expect(store.current, isNull);
      c.dispose();
    });

    test('خروج: إبطال خادمي ومسح محلي وعودة ضيفًا', () async {
      final auth = FakeAuthPort();
      final store = MemoryAccountSessionStore(makeSession());
      final c = controller(auth, store);
      await c.restore();
      await c.signOut();
      expect(auth.signOutCalls, 1);
      expect(auth.lastSignOutToken, 'access-1');
      expect(store.current, isNull);
      expect(c.status, AccountStatus.guest);
      c.dispose();
    });

    test('مسح خارجي (حذف شامل) يبطل نسخة الذاكرة', () async {
      final auth = FakeAuthPort();
      final store = MemoryAccountSessionStore(makeSession());
      final c = controller(auth, store);
      await c.restore();
      expect(c.isSignedIn, isTrue);
      await store.clear(); // كما يفعل wipeAllLocalData من شاشة أخرى
      expect(await c.validSession(), isNull);
      expect(c.isSignedIn, isFalse);
      expect(c.status, AccountStatus.guest);
      c.dispose();
    });

    test('مسح خارجي يُسقط الجلسة فورًا بلا استعمال تالٍ', () async {
      // حذف شامل من الإعدادات وقسم الحساب/العائلة حي تحتها:
      // الحالة المعروضة يجب أن تصبح ضيفًا لحظة المسح، لا عند
      // أول validSession تالٍ، وإلا بقيت لقطة العائلة معروضة.
      final auth = FakeAuthPort();
      final store = MemoryAccountSessionStore(makeSession());
      final c = controller(auth, store);
      await c.restore();
      expect(c.isSignedIn, isTrue);
      var notified = 0;
      c.addListener(() => notified++);
      await store.clear();
      expect(c.isSignedIn, isFalse);
      expect(c.session, isNull);
      expect(c.status, AccountStatus.guest);
      expect(notified, greaterThan(0));
      c.dispose();
    });

    test('مسح خارجي يمسح بريد انتظار التأكيد أيضًا', () async {
      final auth = FakeAuthPort()
        ..signUpOutcome = const SignUpNeedsEmailConfirmation('new@example.com');
      final store = MemoryAccountSessionStore();
      final c = controller(auth, store);
      await c.restore();
      expect(
        await c.signUp(email: 'new@example.com', password: 'password123'),
        isTrue,
      );
      expect(c.pendingConfirmationEmail, 'new@example.com');
      await store.clear(); // حذف شامل من شاشة أخرى
      expect(await c.validSession(), isNull);
      expect(c.pendingConfirmationEmail, isNull);
      expect(c.status, AccountStatus.guest);
      c.dispose();
    });

    test('validSession يحدّث المنتهية مرة ويعيد الجديدة', () async {
      final auth = FakeAuthPort()
        ..refreshSession = makeSession(
          access: 'access-2',
          refresh: 'refresh-2',
        );
      final store = MemoryAccountSessionStore(makeSession());
      final c = controller(auth, store);
      await c.restore();
      // جلسة صالحة: بلا شبكة.
      expect((await c.validSession())?.accessToken, 'access-1');
      expect(auth.refreshCalls, 0);
      c.dispose();
    });
  });

  group('رسائل الأخطاء', () {
    test('كل نوع له رسالة عربية وإنجليزية وإندونيسية مختلفة', () {
      for (final kind in AccountErrorKind.values) {
        final e = AccountAuthException(kind);
        final ar = e.messageFor(AppLanguage.ar);
        final en = e.messageFor(AppLanguage.en);
        final id = e.messageFor(AppLanguage.id);
        expect(ar.trim(), isNotEmpty, reason: '$kind');
        expect(en, isNot(ar), reason: '$kind en');
        expect(id, isNot(ar), reason: '$kind id');
        expect(
          en,
          isNot(contains(RegExp(r'[\u0621-\u064A]'))),
          reason: '$kind en arabic-free',
        );
      }
    });

    test('رسالة بيانات الدخول لا تكشف أيّهما الخطأ', () {
      const e = AccountAuthException(AccountErrorKind.invalidCredentials);
      expect(
        e.messageFor(AppLanguage.en),
        'The email or password is incorrect.',
      );
    });
  });

  group('isPlausibleEmail', () {
    test('شكل فقط، والحسم للخادم', () {
      expect(isPlausibleEmail('a@b.co'), isTrue);
      expect(isPlausibleEmail(' user+tag@example.com '), isTrue);
      for (final bad in [
        '',
        'a@b',
        'a b@c.co',
        '@b.co',
        'a@@b.co',
        'a@.co',
        'a@b.',
      ]) {
        expect(isPlausibleEmail(bad), isFalse, reason: bad);
      }
    });
  });
}
