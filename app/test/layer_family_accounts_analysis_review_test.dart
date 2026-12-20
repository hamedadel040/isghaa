// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة متخصص عائلة/أطفال/حسابات/مزامنة/تحليل (2026-12-20):
// استثناء TLS خام كان يهرب من عميل التحليل ويعلّق المتحكم في
// uploading، وأفعال موافقة/حذف العائلة كانت تقبل عضوًا من عائلة
// أخرى غير عائلة العرض، وفحص وجود جدول الموافقة كان يخفي خطأ
// خادم/بيانات مشوّهة خلف «المشاركة غير مفعّلة»، ورد signup
// مشوّه كان يُدّعى انتظار تأكيد بريد، وPIN ولي الأمر كان يدخل
// نص ArgumentError. كلها وهمية بلا شبكة حقيقية.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_sync.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/progress_sync.dart';

const _config = SupabaseAuthConfig(
  url: 'https://example.supabase.co',
  anonKey: 'test-anon-key-0123456789abcdef',
);

void main() {
  group('عميل التحليل: فشل نقل غير Socket/Client', () {
    test('HandshakeException يصنّف شبكة لا يهرب خامًا', () async {
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://analysis.example.invalid'),
        apiToken: 'test-token',
        retryPolicy: const AnalysisRetryPolicy(maxAttempts: 1),
        httpClient: MockClient(
          (_) async => throw const HandshakeException('tls boom'),
        ),
      );
      await expectLater(
        client.health(),
        throwsA(
          isA<AnalysisNetworkException>().having(
            (e) => e.kind,
            'kind',
            AnalysisErrorKind.noNetwork,
          ),
        ),
      );
    });

    test('المتحكم ينتهي error لا uploading معلّقًا عند فشل TLS', () async {
      final dir = await Directory.systemTemp.createTemp('isghaa-tls-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/recitation.mp3');
      await file.writeAsBytes([0xff, 0xfb, 1, 2, 3, 4]);
      final controller = AnalysisController(
        AnalysisClient(
          baseUrl: Uri.parse('https://analysis.example.invalid'),
          apiToken: 'test-token',
          retryPolicy: const AnalysisRetryPolicy(maxAttempts: 1),
          httpClient: MockClient(
            (_) async => throw const HandshakeException('tls boom'),
          ),
        ),
      );
      addTearDown(controller.dispose);
      final job = await controller.analyzeRecording(
        filePath: file.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 1,
        durationSeconds: 2,
      );
      expect(job, isNull);
      expect(controller.phase, AnalysisPhase.error);
      expect(controller.isBusy, isFalse);
      expect(controller.error?.kind, AnalysisErrorKind.noNetwork);
    });
  });

  group('محرك العائلة: العضو يجب أن يكون من عائلة العرض نفسه', () {
    ServerFamilyMember member({
      required String id,
      required String familyId,
      required FamilyRole role,
      String? profileId,
      int? ageYears,
      bool isMe = false,
    }) => ServerFamilyMember(
      id: id,
      familyId: familyId,
      profileId: profileId,
      role: role,
      displayName: id,
      ageYears: ageYears,
      isMe: isMe,
    );

    test('منح/حذف/دفع لعضو عائلة أخرى يرفض قبل الشبكة', () async {
      final remote = _RecordingFamilyRemote();
      final engine = FamilySyncEngine(
        remote: remote,
        credentialsProvider: () async => const ProgressSyncCredentials(
          userId: 'guardian-1',
          accessToken: 'access-g',
        ),
      );
      final guardian = member(
        id: 'guardian-seat',
        familyId: 'family-a',
        role: FamilyRole.guardian,
        profileId: 'guardian-1',
        isMe: true,
      );
      final childA = member(
        id: 'child-a',
        familyId: 'family-a',
        role: FamilyRole.child,
        ageYears: 9,
      );
      final now = DateTime.utc(2026, 12, 20);
      final view = ServerFamilyView(
        family: ServerFamily(
          id: 'family-a',
          name: 'أ',
          createdBy: 'guardian-1',
          createdAt: now,
          updatedAt: now,
        ),
        mySeat: guardian,
        members: [guardian, childA],
        progressByMemberId: const {},
        consentByMemberId: {
          'child-a': ProgressConsent(
            memberId: 'child-a',
            consentVersion: 1,
            grantedBy: 'guardian-1',
            grantedAt: now,
            guardianConfirmedBy: null,
            guardianConfirmedAt: null,
          ),
        },
        invites: const [],
      );
      // طفل مُدار في عائلة أخرى أنا لست وليًّا فيها: عرض عائلة
      // أ التي أنا وليّها لا يمنحني سلطة عليه.
      final childB = member(
        id: 'child-b',
        familyId: 'family-b',
        role: FamilyRole.child,
        ageYears: 9,
      );
      await expectLater(
        engine.grantConsent(view: view, member: childB, consentAvailable: true),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.consentNotAllowed,
          ),
        ),
      );
      await expectLater(
        engine.deleteProgress(view: view, member: childB),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.forbidden,
          ),
        ),
      );
      // عضو مزيّف يحمل معرّف طفل أ (موافقته نشطة في العرض) لكن
      // ببيانات مختلفة: الدفع لا يبنى على معرّف وحده.
      final forged = member(
        id: 'child-a',
        familyId: 'family-b',
        role: FamilyRole.child,
        profileId: 'someone-else',
        ageYears: 30,
        isMe: true,
      );
      await expectLater(
        engine.pushProgress(
          view: view,
          member: forged,
          progress: MemberProgress(
            memorizedAyahs: 1,
            wirdTargetAyahs: 0,
            wirdDoneAyahs: 0,
            points: 0,
          ),
          consentAvailable: true,
        ),
        throwsA(isA<FamilySyncException>()),
      );
      expect(remote.calls, isEmpty);
    });
  });

  group('فحص جدول الموافقة لا يخفي خطأ خادم', () {
    Future<FamilySnapshot> fetchWith(http.Response probe) {
      final remote = SupabaseFamilySyncRemote(
        config: _config,
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/family_members')) {
            return http.Response('[]', 200);
          }
          return probe;
        }),
      );
      return remote.fetch(
        const ProgressSyncCredentials(
          userId: '11111111-1111-4111-8111-111111111111',
          accessToken: 'access',
        ),
      );
    }

    test('500 عند الفحص = خطأ خادم لا «غير مفعّلة»', () async {
      await expectLater(
        fetchWith(http.Response('{"code":"XX000"}', 500)),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.server,
          ),
        ),
      );
    });

    test('رد مشوّه عند الفحص = بيانات غير صالحة', () async {
      await expectLater(
        fetchWith(http.Response('not-json', 200)),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.invalidServerData,
          ),
        ),
      );
    });

    test('غياب الجدول فعلًا ما زال تعذّرًا معلنًا مغلقًا', () async {
      final snapshot = await fetchWith(
        http.Response(
          jsonEncode({'code': 'PGRST205', 'message': 'missing'}),
          404,
        ),
      );
      expect(snapshot.consentAvailable, isFalse);
      expect(snapshot.families, isEmpty);
    });
  });

  group('signup: رد مشوّه لا يُدّعى انتظار تأكيد', () {
    SupabaseAuthClient clientReturning(Object body) => SupabaseAuthClient(
      config: _config,
      httpClient: MockClient((_) async => http.Response(jsonEncode(body), 200)),
      clock: () => DateTime.utc(2026, 12, 20),
    );

    test('جسم فارغ أو بلا مستخدم صالح = خطأ خادم', () async {
      for (final body in [
        <String, dynamic>{},
        {'user': <String, dynamic>{}, 'session': null},
        {
          'user': {'id': 'user-1', 'email': 'other@example.com'},
          'session': null,
        },
      ]) {
        await expectLater(
          clientReturning(body)
              .signUp(email: 'new@example.com', password: 'password123'),
          throwsA(
            isA<AccountAuthException>().having(
              (e) => e.kind,
              'kind',
              AccountErrorKind.server,
            ),
          ),
          reason: '$body',
        );
      }
    });
  });

  test('PIN ولي الأمر لا يدخل نص الاستثناء', () {
    final lock = ParentLock();
    for (final pin in ['1234', '12']) {
      try {
        lock.setPin(pin);
        fail('setPin($pin) should throw');
      } on ArgumentError catch (e) {
        expect(e.toString(), isNot(contains(pin)));
      }
    }
  });
}

class _RecordingFamilyRemote extends Fake implements FamilySyncRemote {
  final List<String> calls = [];

  @override
  bool get isConfigured => true;

  @override
  Future<void> grantConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async => calls.add('grantConsent');

  @override
  Future<void> deleteProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async => calls.add('deleteProgress');

  @override
  Future<void> pushProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
    required MemberProgress progress,
  }) async => calls.add('pushProgress');
}
