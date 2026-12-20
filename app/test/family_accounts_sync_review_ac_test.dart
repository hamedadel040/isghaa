// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة ac لطبقات عائلة/حسابات/مزامنة: هوية مانح موافقة
/// الطفل المرتبط ومؤكِّدها، تهدئة استعادة كلمة المرور عند
/// رجوع ساعة الجهاز، وطوابع كاتب مزامنة مستقبلية بعيدة.
/// وهمي بالكامل: لا شبكة ولا Supabase حي.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/account_recovery.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_sync.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/plan_stats_sync.dart';
import 'package:muaalem_app/progress_sync.dart';

const _guardianId = '11111111-1111-4111-8111-111111111111';
const _childId = '33333333-3333-4333-8333-333333333333';

ServerFamilyMember _linkedChild({int? age}) => ServerFamilyMember(
  id: 'member-1',
  familyId: 'family-1',
  profileId: _childId,
  role: FamilyRole.child,
  displayName: 'طفل',
  ageYears: age,
  isMe: false,
);

ProgressConsent _consent({required String grantedBy, String? confirmedBy}) =>
    ProgressConsent(
      memberId: 'member-1',
      consentVersion: kFamilyConsentVersion,
      grantedBy: grantedBy,
      grantedAt: DateTime.utc(2026, 12, 19),
      guardianConfirmedBy: confirmedBy,
      guardianConfirmedAt: confirmedBy == null
          ? null
          : DateTime.utc(2026, 12, 19, 1),
    );

class _FakeRecoveryPort implements AccountRecoveryPort {
  final List<String> resetEmails = [];

  @override
  bool get isAvailable => true;
  @override
  bool get isPasswordResetAvailable => true;
  @override
  bool get isAccountDeletionAvailable => true;

  @override
  Future<void> requestPasswordReset({required String email}) async {
    resetEmails.add(email);
  }

  @override
  Future<AccountSession> exchangePasswordResetLink(Uri link) =>
      throw UnimplementedError();

  @override
  Future<bool> completePasswordReset({
    required AccountSession recoverySession,
    required String newPassword,
  }) async => true;

  @override
  Future<void> deleteAccount({
    required String accessToken,
    required String email,
    required String expectedUserId,
    required String password,
  }) async {}
}

void main() {
  group('موافقة طفل مرتبط: هوية المانح والمؤكِّد', () {
    test('منح ولي أمر نيابة عن مرتبط لا يُفعّل مشاركة أبدًا', () {
      for (final age in [null, 12, 18, 30]) {
        expect(
          consentStatusFor(
            member: _linkedChild(age: age),
            consent: _consent(grantedBy: _guardianId, confirmedBy: _childId),
            consentAvailable: true,
          ),
          ConsentStatus.notGranted,
          reason: 'age=$age',
        );
      }
    });

    test('تأكيد المانح نفسه لا يكمل منح قاصر مرتبط', () {
      expect(
        consentStatusFor(
          member: _linkedChild(age: 12),
          consent: _consent(grantedBy: _childId, confirmedBy: _childId),
          consentAvailable: true,
        ),
        ConsentStatus.pendingGuardianConfirmation,
      );
      // تأكيد ولي أمر مختلف يكمله كالمعتاد.
      expect(
        consentStatusFor(
          member: _linkedChild(age: 12),
          consent: _consent(grantedBy: _childId, confirmedBy: _guardianId),
          consentAvailable: true,
        ),
        ConsentStatus.active,
      );
    });
  });

  group('تهدئة استعادة كلمة المرور ورجوع الساعة', () {
    test('رجوع الساعة يومًا لا يحبس الاستعادة يومًا كاملًا', () async {
      var now = DateTime.utc(2026, 12, 20, 12);
      final port = _FakeRecoveryPort();
      final c = PasswordResetController(port: port, clock: () => now);
      addTearDown(c.dispose);
      expect(await c.requestReset('user@example.com'), isTrue);
      expect(c.remainingCooldown, kPasswordResetCooldown);

      now = now.subtract(const Duration(days: 1));
      // العرض مقصوص عند التهدئة نفسها لا مدة الانزياح.
      expect(c.remainingCooldown, kPasswordResetCooldown);
      c.refresh();
      now = now.add(kPasswordResetCooldown + const Duration(seconds: 1));
      expect(c.remainingCooldown, Duration.zero);
      expect(await c.requestReset('user@example.com'), isTrue);
      expect(port.resetEmails.length, 2);
      // عدد النافذة لم يُصفَّر بالرجوع: الطلبان محسوبان معًا.
      expect(c.acceptedInWindow, 2);
    });

    test('نافذة ممتلئة ورجوع ساعة: تنقضي بعد مدتها لا الانزياح', () async {
      var now = DateTime.utc(2026, 12, 20, 12);
      final port = _FakeRecoveryPort();
      final c = PasswordResetController(
        port: port,
        clock: () => now,
        maxRequests: 1,
      );
      addTearDown(c.dispose);
      expect(await c.requestReset('user@example.com'), isTrue);
      now = now.subtract(const Duration(days: 2));
      expect(c.remainingCooldown, kPasswordResetWindow);
      c.refresh();
      now = now.add(kPasswordResetWindow + const Duration(seconds: 1));
      expect(c.remainingCooldown, Duration.zero);
      expect(await c.requestReset('user@example.com'), isTrue);
    });
  });

  group('طابع كاتب مزامنة مستقبلي بعيد', () {
    const creds = ProgressSyncCredentials(
      userId: 'user-1',
      accessToken: 'access-token',
    );
    final now = DateTime.utc(2026, 12, 20, 12);

    SupabaseProgressSyncRemote remoteWith(
      Future<http.Response> Function(http.Request) handler,
    ) => SupabaseProgressSyncRemote(
      config: const SupabaseAuthConfig(
        url: 'https://example.supabase.co',
        anonKey: 'test-anon-key-0123456789abcdef',
      ),
      httpClient: MockClient(handler),
      clock: () => now,
    );

    test('موضع قراءة بطابع سنة قادمة: الموضع يبقى والطابع يُهمَل', () async {
      final remote = remoteWith((request) async {
        final table = request.url.pathSegments.last;
        final body = table == 'reading_state'
            ? [
                {
                  'owner_id': 'user-1',
                  'last_surah': 2,
                  'last_ayah': 255,
                  'client_updated_at': '2027-12-20T12:00:00Z',
                },
              ]
            : const [];
        return http.Response(jsonEncode(body), 200);
      });
      final fetched = await remote.fetch(creds);
      expect(fetched.lastPosition?.surah, 2);
      expect(fetched.lastPosition?.ayah, 255);
      expect(fetched.lastPositionClientUpdatedAt, isNull);
    });

    test('طابع ضمن هامش انحراف الساعة يبقى حكمًا صالحًا', () async {
      final remote = remoteWith((request) async {
        final table = request.url.pathSegments.last;
        final body = table == 'reading_state'
            ? [
                {
                  'owner_id': 'user-1',
                  'last_surah': 2,
                  'last_ayah': 255,
                  'client_updated_at': now
                      .add(const Duration(minutes: 2))
                      .toIso8601String(),
                },
              ]
            : const [];
        return http.Response(jsonEncode(body), 200);
      });
      final fetched = await remote.fetch(creds);
      expect(
        fetched.lastPositionClientUpdatedAt,
        now.add(const Duration(minutes: 2)),
      );
    });

    test('خطة بطابع مستقبلي بعيد: الطابع يُهمَل لا الخطة', () async {
      final snapshot = HifzPlanSyncSnapshot.fromParts(
        settings: HifzSettings(amountPerDay: 10),
        startDate: DateTime.utc(2026, 12, 1),
        chunks: const [],
        events: const [],
        adaptive: const HifzAdaptiveState(),
      );
      final remote = remoteWith(
        (_) async => http.Response(
          jsonEncode([
            {
              'owner_id': 'user-1',
              'plan': snapshot.toJson(),
              'client_updated_at': '2030-01-01T00:00:00Z',
            },
          ]),
          200,
        ),
      );
      final fetched = await remote.fetchPlan(creds);
      expect(fetched.snapshot, snapshot);
      expect(fetched.clientUpdatedAt, isNull);
    });
  });
}
