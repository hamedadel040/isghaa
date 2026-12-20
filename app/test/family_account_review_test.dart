// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة عائلة/حسابات: عيوب منطق/أمان/خصوصية أُصلحت — وهمي
/// بالكامل، لا شبكة ولا خادم حي.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/account_recovery.dart';
import 'package:muaalem_app/account_recovery_client.dart';
import 'package:muaalem_app/device_identity.dart';
import 'package:muaalem_app/family.dart';

final _now = DateTime.utc(2026, 12, 20, 12);
const _config = SupabaseAuthConfig(
  url: 'https://example.supabase.co',
  anonKey: 'test-anon-key-0123456789abcdef',
);

http.Response _json(Object body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> _sessionJson() => {
  'access_token': 'access-1',
  'refresh_token': 'refresh-1',
  'expires_in': 3600,
  'user': {'id': 'user-uuid-1', 'email': 'user@example.com'},
};

class _ThrowingSignOutPort implements AccountAuthPort {
  @override
  bool get isConfigured => true;
  @override
  Future<SignUpOutcome> signUp({
    required String email,
    required String password,
  }) => throw UnimplementedError();
  @override
  Future<AccountSession> signIn({
    required String email,
    required String password,
  }) async => AccountSession(
    user: const AccountUser(id: 'u1', email: 'user@example.com'),
    accessToken: 'a',
    refreshToken: 'r',
    expiresAt: _now.add(const Duration(hours: 1)),
  );
  @override
  Future<AccountSession> refresh(String refreshToken) =>
      throw UnimplementedError();
  @override
  Future<void> signOut(String accessToken) async =>
      throw StateError('port down');
}

void main() {
  test('refresh: خطأ خادم 5xx لا يُصنّف جلسة منتهية', () async {
    final client = SupabaseAuthClient(
      config: _config,
      clock: () => _now,
      httpClient: MockClient((_) async => _json({'msg': 'boom'}, 503)),
    );
    await expectLater(
      client.refresh('old'),
      throwsA(
        isA<AccountAuthException>().having(
          (e) => e.kind,
          'kind',
          AccountErrorKind.server,
        ),
      ),
    );
  });

  test('signOut: منفذ يرمي لا يعلّق busy ولا يبقي الجلسة', () async {
    final store = MemoryAccountSessionStore();
    final controller = AccountController(
      auth: _ThrowingSignOutPort(),
      store: store,
      clock: () => _now,
    );
    addTearDown(controller.dispose);
    expect(
      await controller.signIn(
        email: 'user@example.com',
        password: 'password-1',
      ),
      isTrue,
    );
    await controller.signOut();
    expect(controller.status, AccountStatus.guest);
    expect(controller.session, isNull);
    expect(store.current, isNull);
  });

  test('family: تعيين اسم فارغ/طويل يُرفض ويبقى القديم', () {
    final member = FamilyMember(id: 'm1', name: 'أحمد', role: FamilyRole.child);
    expect(() => member.name = '  ', throwsArgumentError);
    expect(() => member.name = 'أ' * 41, throwsArgumentError);
    expect(member.name, 'أحمد');
  });

  test('family: دمج يتجاوز السقف ذرّي — لا تغيير جزئي', () {
    FamilyState stateOf(int start, int count) => FamilyState(
      members: [
        for (var i = 0; i < count; i++)
          FamilyMember(
            id: 'id-${start + i}',
            name: 'عضو ${start + i}',
            role: FamilyRole.child,
          ),
      ],
    );
    final current = stateOf(0, FamilyState.maxMembers - 1);
    expect(() => current.mergeFrom(stateOf(1000, 2)), throwsArgumentError);
    expect(current.members.length, FamilyState.maxMembers - 1);
    // تحديث موجود + واحد جديد ضمن السقف ينجح.
    final ok = stateOf(0, 2);
    ok.mergeFrom(stateOf(0, 1));
    expect(ok.members.length, 2);
    expect(
      () => stateOf(
        0,
        FamilyState.maxMembers,
      ).addMember(name: 'زائد', role: FamilyRole.child),
      throwsArgumentError,
    );
  });

  test('delete: رفض RPC عام 400 = خطأ خادم لا رابط استعادة', () async {
    var call = 0;
    final port = SupabaseAccountRecoveryPort(
      config: _config,
      redirectUri: null,
      clock: () => _now,
      httpClient: MockClient((request) async {
        call++;
        if (request.url.path.endsWith('/auth/v1/token')) {
          return _json(_sessionJson(), 200);
        }
        if (request.url.path.contains('delete_my_account')) {
          return _json({'code': 'P0001', 'message': 'nope'}, 400);
        }
        return http.Response('', 204); // logout quietly
      }),
    );
    await expectLater(
      port.deleteAccount(
        accessToken: 'a',
        email: 'user@example.com',
        expectedUserId: 'user-uuid-1',
        password: 'password-1',
      ),
      throwsA(
        isA<AccountRecoveryException>().having(
          (e) => e.kind,
          'kind',
          AccountRecoveryErrorKind.server,
        ),
      ),
    );
    expect(call, greaterThanOrEqualTo(2));
  });

  test('device identity: توكن بمسافة داخلية مرفوض، ومخزن متضخم مرفوض', () {
    expect(
      () => DeviceIdentity.fromRegisterJson({
        'device_id': 'a' * 32,
        'device_token': 'v1.abc def',
        'token_type': 'device',
        'expires_in_seconds': 3600,
      }, now: _now),
      throwsFormatException,
    );
    expect(DeviceIdentity.fromStorageJson('x' * 40000), isNull);
  });
}
