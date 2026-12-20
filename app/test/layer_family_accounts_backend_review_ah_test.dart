// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة ah — عائلة/حسابات: فعل مبني على عرض عائلة حسابٍ ما
/// يجب ألا يُنفَّذ ببيانات اعتماد حساب آخر تبدّل أثناء الفعل
/// (مسح اللقطة في الواجهة لا يكفي: المحرك نفسه يتحقق قبل
/// الشبكة، كما يتحقق أن العضو داخل العرض نفسه).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_sync.dart';
import 'package:muaalem_app/progress_sync.dart' show ProgressSyncCredentials;

const _guardianA = '11111111-1111-4111-8111-111111111111';
const _guardianB = '22222222-2222-4222-8222-222222222222';

class _RecordingRemote implements FamilySyncRemote {
  final calls = <String>[];

  @override
  bool get isConfigured => true;

  @override
  Future<FamilySnapshot> fetch(ProgressSyncCredentials credentials) =>
      throw UnimplementedError();

  @override
  Future<String> createFamily(
    ProgressSyncCredentials credentials, {
    required String name,
    String? displayName,
  }) => throw UnimplementedError();

  @override
  Future<void> renameFamily(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required String name,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteFamily(
    ProgressSyncCredentials credentials, {
    required String familyId,
  }) => throw UnimplementedError();

  @override
  Future<ServerFamilyMember> addManagedChild(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required String displayName,
    int? ageYears,
  }) => throw UnimplementedError();

  @override
  Future<ServerFamilyMember> updateMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
    String? displayName,
    int? ageYears,
    bool clearAge = false,
    FamilyRole? role,
  }) => throw UnimplementedError();

  @override
  Future<void> unlinkMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) => throw UnimplementedError();

  @override
  Future<void> removeMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) => throw UnimplementedError();

  @override
  Future<String> createInvite(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required FamilyRole role,
    required Duration validFor,
  }) => throw UnimplementedError();

  @override
  Future<void> revokeInvite(
    ProgressSyncCredentials credentials, {
    required String inviteId,
  }) => throw UnimplementedError();

  @override
  Future<String> acceptInvite(
    ProgressSyncCredentials credentials, {
    required String code,
    String? displayName,
  }) => throw UnimplementedError();

  @override
  Future<void> grantConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async => calls.add('grant:${credentials.userId}');

  @override
  Future<void> confirmConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async => calls.add('confirm:${credentials.userId}');

  @override
  Future<bool> revokeConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    calls.add('revoke:${credentials.userId}');
    return true;
  }

  @override
  Future<void> pushProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
    required MemberProgress progress,
  }) async => calls.add('push:${credentials.userId}');

  @override
  Future<void> deleteProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async => calls.add('deleteProgress:${credentials.userId}');
}

ServerFamilyMember _member({
  required String id,
  String? profileId,
  required FamilyRole role,
  int? ageYears,
  bool isMe = false,
}) => ServerFamilyMember(
  id: id,
  familyId: 'family-1',
  profileId: profileId,
  role: role,
  displayName: 'عضو',
  ageYears: ageYears,
  isMe: isMe,
);

void main() {
  // عرض عائلة الولي A: مقعده هو mySeat، وطفل مُدار بموافقة نشطة.
  final mySeat = _member(
    id: 'seat-a',
    profileId: _guardianA,
    role: FamilyRole.guardian,
    isMe: true,
  );
  final child = _member(id: 'seat-child', role: FamilyRole.child, ageYears: 10);
  final view = ServerFamilyView(
    family: ServerFamily(
      id: 'family-1',
      name: 'عائلة',
      createdBy: _guardianA,
      createdAt: DateTime.utc(2026, 12, 19),
      updatedAt: DateTime.utc(2026, 12, 19),
    ),
    mySeat: mySeat,
    members: [mySeat, child],
    progressByMemberId: const {},
    consentByMemberId: {
      child.id: ProgressConsent(
        memberId: child.id,
        consentVersion: kFamilyConsentVersion,
        grantedBy: _guardianA,
        grantedAt: DateTime.utc(2026, 12, 19),
        guardianConfirmedBy: null,
        guardianConfirmedAt: null,
      ),
    },
    invites: const [],
  );

  FamilySyncEngine engineFor(_RecordingRemote remote, String userId) =>
      FamilySyncEngine(
        remote: remote,
        credentialsProvider: () async => ProgressSyncCredentials(
          userId: userId,
          accessToken: 'token-$userId',
        ),
      );

  test('grant/push/delete من عرض A ببيانات B تُرفض قبل الشبكة', () async {
    final remote = _RecordingRemote();
    final engine = engineFor(remote, _guardianB);

    await expectLater(
      engine.grantConsent(view: view, member: child, consentAvailable: true),
      throwsA(
        isA<FamilySyncException>().having(
          (e) => e.kind,
          'kind',
          FamilySyncErrorKind.consentNotAllowed,
        ),
      ),
    );
    await expectLater(
      engine.pushProgress(
        view: view,
        member: child,
        progress: MemberProgress(memorizedAyahs: 5),
        consentAvailable: true,
      ),
      throwsA(
        isA<FamilySyncException>().having(
          (e) => e.kind,
          'kind',
          FamilySyncErrorKind.forbidden,
        ),
      ),
    );
    await expectLater(
      engine.deleteProgress(view: view, member: child),
      throwsA(
        isA<FamilySyncException>().having(
          (e) => e.kind,
          'kind',
          FamilySyncErrorKind.forbidden,
        ),
      ),
    );
    await expectLater(
      engine.revokeConsent(view: view, member: child, consentAvailable: true),
      throwsA(
        isA<FamilySyncException>().having(
          (e) => e.kind,
          'kind',
          FamilySyncErrorKind.consentNotAllowed,
        ),
      ),
    );
    expect(remote.calls, isEmpty);
  });

  test('نفس الأفعال ببيانات صاحب العرض تمر كما كانت', () async {
    final remote = _RecordingRemote();
    final engine = engineFor(remote, _guardianA);

    await engine.grantConsent(
      view: view,
      member: child,
      consentAvailable: true,
    );
    await engine.pushProgress(
      view: view,
      member: child,
      progress: MemberProgress(memorizedAyahs: 5),
      consentAvailable: true,
    );
    expect(remote.calls, ['grant:$_guardianA', 'push:$_guardianA']);
  });
}
