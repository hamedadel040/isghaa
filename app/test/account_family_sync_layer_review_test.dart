// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة طبقة العائلة والحسابات والمزامنة: عيبان أُصلحا —
/// انتهاء دعوة ٧ أيام بهامش انحراف ساعة الجهاز عن الخادم،
/// وحالة مزامنة تحمل خطة قانونية كبيرة داخل النسخة الاحتياطية.
/// وهمي بالكامل: HTTP محقون وSharedPreferences وهمية، لا شبكة.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/family.dart' show FamilyRole;
import 'package:muaalem_app/family_sync.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/plan_stats_sync.dart';
import 'package:muaalem_app/progress_sync.dart';
import 'package:muaalem_app/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('دعوة ٧ أيام تنتهي قبل حد الخادم بهامش انحراف ساعة', () async {
    final clock = DateTime.utc(2026, 12, 20, 12);
    Map<String, dynamic>? sentBody;
    final client = MockClient((request) async {
      sentBody = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode([
          {
            'id': '11111111-1111-4111-8111-111111111111',
            'family_id': '22222222-2222-4222-8222-222222222222',
            'role': 'child',
            'created_by': '33333333-3333-4333-8333-333333333333',
            'max_uses': 1,
            'uses': 0,
            'expires_at': sentBody!['expires_at'],
            'created_at': clock.toIso8601String(),
          },
        ]),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    final remote = SupabaseFamilySyncRemote(
      config: const SupabaseAuthConfig(
        url: 'https://example.supabase.co',
        anonKey: 'test-anon-key-0123456789abcdef',
      ),
      httpClient: client,
      clock: () => clock,
    );
    final code = await remote.createInvite(
      const ProgressSyncCredentials(
        userId: '33333333-3333-4333-8333-333333333333',
        accessToken: 'access-token',
      ),
      familyId: '22222222-2222-4222-8222-222222222222',
      role: FamilyRole.child,
      validFor: const Duration(days: 7),
    );
    expect(code, isNotEmpty);
    final expiresAt = DateTime.parse(sentBody!['expires_at'] as String);
    // قيد الخادم: expires_at <= created_at + ٧ أيام بساعة الخادم؛
    // ساعة جهاز متقدمة قليلًا لا يجب أن تُفشل الإنشاء.
    expect(expiresAt.isBefore(clock.add(const Duration(days: 7))), isTrue);
    expect(
      expiresAt,
      clock.add(const Duration(days: 7) - const Duration(minutes: 2)),
    );
    // الهاش وحده يسافر، لا الكود الصريح.
    expect(sentBody!.values, isNot(contains(code)));
    expect(sentBody!['code_hash'], familyInviteCodeHash(code));
  });

  test('حالة مزامنة بخطة قانونية كبيرة تدخل النسخة وتُستعاد', () async {
    final events = [
      for (var i = 0; i < 400; i++)
        HifzEvent(
          date: DateTime.utc(2025, 1, 1).add(Duration(days: i)),
          chunkStartGlobal: i,
          kind: HifzTaskKind.sabaq,
          outcome: ReviewOutcome.passed,
        ),
    ];
    final plan = HifzPlanSyncSnapshot.fromParts(
      settings: HifzSettings(amountPerDay: 10),
      startDate: DateTime.utc(2025, 1, 1),
      chunks: const [],
      events: events,
      adaptive: const HifzAdaptiveState(),
    );
    // الخطة القانونية نص واحد داخل حالة المزامنة يتجاوز حد النص
    // العام في تحقق النسخة (١٠٠٠٠) بمراحل.
    expect(plan.canonical.length, greaterThan(10000));
    final state = ProgressSyncState(
      ownerId: 'user-1',
      base: ProgressSnapshot(),
      knownTombstones: const {},
      lastSyncAt: DateTime.utc(2026, 12, 20),
      observedPosition: null,
      observedPositionAt: null,
      extended: ExtendedSyncBase(planSynced: true, planBase: plan),
    );
    final encoded = state.encode();
    SharedPreferences.setMockInitialValues({
      'isghaa.progress_sync.v1': encoded,
    });
    final service = LocalBackupService();
    final exported = await service.exportJson(password: 'backup-password');
    final parsed = await service.parseAsync(
      exported,
      password: 'backup-password',
    );
    expect(parsed.entries['isghaa.progress_sync.v1'], encoded);
    // لا إشارات AI في حالة المزامنة أصلًا، ولا توكنات.
    expect(exported.contains('aiSignals'), isFalse);
  });
}
