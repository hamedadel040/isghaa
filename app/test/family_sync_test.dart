// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات مزامنة العائلة الخادمية — وهمية بالكامل، لا شبكة
/// حقيقية ولا مفاتيح: خادم ذاكرة يحاكي دلالات المخطط وموافقة
/// migration 5 لعدة مستخدمين، وHTTP محقون لمحوّل PostgREST،
/// وساعات ثابتة. لا Supabase حي مختبر هنا ولا migration 5
/// مطبقة (حدّ صريح في docs/family-sync.md).
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_sync.dart';
import 'package:muaalem_app/progress_sync.dart' show ProgressSyncCredentials;

const guardianId = '11111111-1111-4111-8111-111111111111';
const guardian2Id = '22222222-2222-4222-8222-222222222222';
const childAccountId = '33333333-3333-4333-8333-333333333333';
const outsiderId = '44444444-4444-4444-8444-444444444444';

ProgressSyncCredentials creds(String userId) =>
    ProgressSyncCredentials(userId: userId, accessToken: 'token-$userId');

ServerFamilyMember member({
  String id = 'member-1',
  String familyId = 'family-1',
  String? profileId,
  FamilyRole role = FamilyRole.child,
  String name = 'طفل',
  int? age,
  bool isMe = false,
}) => ServerFamilyMember(
  id: id,
  familyId: familyId,
  profileId: profileId,
  role: role,
  displayName: name,
  ageYears: age,
  isMe: isMe,
);

ProgressConsent consent({
  String memberId = 'member-1',
  String grantedBy = guardianId,
  String? confirmedBy,
}) => ProgressConsent(
  memberId: memberId,
  consentVersion: kFamilyConsentVersion,
  grantedBy: grantedBy,
  grantedAt: DateTime.utc(2026, 12, 19),
  guardianConfirmedBy: confirmedBy,
  guardianConfirmedAt: confirmedBy == null
      ? null
      : DateTime.utc(2026, 12, 19, 1),
);

/// خادم وهمي بذاكرة يحاكي دلالات المخطط + migration 5: RLS
/// رؤية، موافقة قبل دفع طفل، إلغاء يمسح الملخص، آخر ولي محمي،
/// دعوة أحادية، ونقاط/هدف بيد ولي الأمر.
class FakeFamilyServer implements FamilySyncRemote {
  bool configured = true;
  bool consentAvailable = true;
  final calls = <String>[];
  FamilySyncException? fetchFailure;
  int _seq = 0;
  DateTime _clock = DateTime.utc(2026, 12, 19, 12);

  final families = <String, ServerFamily>{};
  final members = <String, ServerFamilyMember>{};
  final progress = <String, MemberProgressSummary>{};
  final consents = <String, ProgressConsent>{};
  final invites = <String, ({FamilyInviteInfo info, String code})>{};

  String _id(String prefix) => '$prefix-${++_seq}';
  DateTime _tick() => _clock = _clock.add(const Duration(seconds: 1));

  @override
  bool get isConfigured => configured;

  bool _isGuardian(String userId, String familyId) => members.values.any(
    (m) => m.familyId == familyId && m.profileId == userId && m.isGuardian,
  );

  ServerFamilyMember _copy(ServerFamilyMember m, String userId) =>
      ServerFamilyMember(
        id: m.id,
        familyId: m.familyId,
        profileId: m.profileId,
        role: m.role,
        displayName: m.displayName,
        ageYears: m.ageYears,
        isMe: m.profileId == userId,
      );

  void _purgeConsent(String memberId) {
    consents.remove(memberId);
    progress.remove(memberId);
  }

  @override
  Future<FamilySnapshot> fetch(ProgressSyncCredentials credentials) async {
    calls.add('fetch');
    final failure = fetchFailure;
    if (failure != null) throw failure;
    final userId = credentials.userId;
    final seats = members.values.where((m) => m.profileId == userId);
    final views = <ServerFamilyView>[];
    for (final seat in seats) {
      final family = families[seat.familyId]!;
      final visible = seat.isGuardian
          ? members.values.where((m) => m.familyId == seat.familyId).toList()
          : [seat];
      views.add(
        ServerFamilyView(
          family: family,
          mySeat: _copy(seat, userId),
          members: [for (final m in visible) _copy(m, userId)],
          progressByMemberId: {
            for (final m in visible)
              if (progress.containsKey(m.id)) m.id: progress[m.id]!,
          },
          consentByMemberId: consentAvailable
              ? {
                  for (final m in visible)
                    if (consents.containsKey(m.id)) m.id: consents[m.id]!,
                }
              : const {},
          invites: seat.isGuardian
              ? [
                  for (final invite in invites.values)
                    if (invite.info.familyId == seat.familyId) invite.info,
                ]
              : const [],
        ),
      );
    }
    return FamilySnapshot(
      userId: userId,
      families: views,
      consentAvailable: consentAvailable,
      fetchedAt: _tick(),
    );
  }

  @override
  Future<String> createFamily(
    ProgressSyncCredentials credentials, {
    required String name,
    String? displayName,
  }) async {
    calls.add('createFamily');
    final familyId = _id('family');
    families[familyId] = ServerFamily(
      id: familyId,
      name: name,
      createdBy: credentials.userId,
      createdAt: _tick(),
      updatedAt: _clock,
    );
    final seat = member(
      id: _id('member'),
      familyId: familyId,
      profileId: credentials.userId,
      role: FamilyRole.guardian,
      name: displayName ?? 'ولي الأمر',
    );
    members[seat.id] = seat;
    return familyId;
  }

  @override
  Future<void> renameFamily(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required String name,
  }) async {
    calls.add('renameFamily');
    if (!_isGuardian(credentials.userId, familyId)) {
      throw const FamilySyncException(FamilySyncErrorKind.forbidden);
    }
    final old = families[familyId]!;
    families[familyId] = ServerFamily(
      id: old.id,
      name: name,
      createdBy: old.createdBy,
      createdAt: old.createdAt,
      updatedAt: _tick(),
    );
  }

  @override
  Future<void> deleteFamily(
    ProgressSyncCredentials credentials, {
    required String familyId,
  }) async {
    calls.add('deleteFamily');
    if (!_isGuardian(credentials.userId, familyId)) {
      throw const FamilySyncException(FamilySyncErrorKind.forbidden);
    }
    final memberIds = members.values
        .where((m) => m.familyId == familyId)
        .map((m) => m.id)
        .toList();
    for (final id in memberIds) {
      members.remove(id);
      progress.remove(id);
      consents.remove(id);
    }
    invites.removeWhere((_, invite) => invite.info.familyId == familyId);
    families.remove(familyId);
  }

  @override
  Future<ServerFamilyMember> addManagedChild(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required String displayName,
    int? ageYears,
  }) async {
    calls.add('addManagedChild');
    if (!_isGuardian(credentials.userId, familyId)) {
      throw const FamilySyncException(FamilySyncErrorKind.forbidden);
    }
    final child = member(
      id: _id('member'),
      familyId: familyId,
      name: displayName,
      age: ageYears,
    );
    members[child.id] = child;
    return _copy(child, credentials.userId);
  }

  @override
  Future<ServerFamilyMember> updateMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
    String? displayName,
    int? ageYears,
    bool clearAge = false,
    FamilyRole? role,
  }) async {
    calls.add('updateMember');
    final old = members[memberId];
    if (old == null) {
      throw const FamilySyncException(FamilySyncErrorKind.notFound);
    }
    if (!_isGuardian(credentials.userId, old.familyId)) {
      throw const FamilySyncException(FamilySyncErrorKind.forbidden);
    }
    final newRole = role ?? old.role;
    final newAge = clearAge ? null : (ageYears ?? old.ageYears);
    if (old.isGuardian && newRole == FamilyRole.child) {
      final guardians = members.values.where(
        (m) => m.familyId == old.familyId && m.isGuardian,
      );
      if (guardians.length <= 1) {
        throw const FamilySyncException(FamilySyncErrorKind.lastGuardian);
      }
    }
    final updated = ServerFamilyMember(
      id: old.id,
      familyId: old.familyId,
      profileId: old.profileId,
      role: newRole,
      displayName: displayName ?? old.displayName,
      ageYears: newAge,
      isMe: false,
    );
    members[memberId] = updated;
    // محاكاة حارس تغيّر المقعد في migration 5.
    if (updated.isChild &&
        (old.isGuardian ||
            (updated.profileId == null && updated.statesAdultAge))) {
      _purgeConsent(memberId);
    } else if (updated.isLinkedChild &&
        updated.statesMinorAge &&
        consents[memberId] != null &&
        !consents[memberId]!.hasGuardianConfirmation) {
      progress.remove(memberId);
    }
    return _copy(updated, credentials.userId);
  }

  @override
  Future<void> unlinkMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    calls.add('unlinkMember');
    final old = members[memberId]!;
    if (!_isGuardian(credentials.userId, old.familyId)) {
      throw const FamilySyncException(FamilySyncErrorKind.forbidden);
    }
    members[memberId] = ServerFamilyMember(
      id: old.id,
      familyId: old.familyId,
      profileId: null,
      role: old.role,
      displayName: old.displayName,
      ageYears: old.ageYears,
      isMe: false,
    );
    _purgeConsent(memberId);
  }

  @override
  Future<void> removeMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    calls.add('removeMember');
    final old = members[memberId];
    if (old == null) return;
    if (old.profileId != credentials.userId &&
        !_isGuardian(credentials.userId, old.familyId)) {
      throw const FamilySyncException(FamilySyncErrorKind.forbidden);
    }
    if (old.isGuardian &&
        members.values
                .where((m) => m.familyId == old.familyId && m.isGuardian)
                .length <=
            1) {
      throw const FamilySyncException(FamilySyncErrorKind.lastGuardian);
    }
    members.remove(memberId);
    progress.remove(memberId);
    consents.remove(memberId);
  }

  @override
  Future<String> createInvite(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required FamilyRole role,
    required Duration validFor,
  }) async {
    calls.add('createInvite');
    if (!_isGuardian(credentials.userId, familyId)) {
      throw const FamilySyncException(FamilySyncErrorKind.forbidden);
    }
    final code = 'invite-code-${++_seq}-abcdefghijklmnop';
    final info = FamilyInviteInfo(
      id: _id('invite'),
      familyId: familyId,
      role: role,
      createdBy: credentials.userId,
      maxUses: 1,
      uses: 0,
      expiresAt: _clock.add(validFor),
      createdAt: _tick(),
    );
    invites[info.id] = (info: info, code: code);
    return code;
  }

  @override
  Future<void> revokeInvite(
    ProgressSyncCredentials credentials, {
    required String inviteId,
  }) async {
    calls.add('revokeInvite');
    final invite = invites[inviteId];
    if (invite == null) return;
    if (!_isGuardian(credentials.userId, invite.info.familyId)) {
      throw const FamilySyncException(FamilySyncErrorKind.forbidden);
    }
    invites.remove(inviteId);
  }

  @override
  Future<String> acceptInvite(
    ProgressSyncCredentials credentials, {
    required String code,
    String? displayName,
  }) async {
    calls.add('acceptInvite');
    final entry = invites.values
        .where((invite) => invite.code == code)
        .firstOrNull;
    if (entry == null ||
        !entry.info.isUsableAt(_clock) ||
        !_isGuardian(entry.info.createdBy, entry.info.familyId)) {
      throw const FamilySyncException(FamilySyncErrorKind.invalidInvite);
    }
    if (members.values.any(
      (m) =>
          m.familyId == entry.info.familyId &&
          m.profileId == credentials.userId,
    )) {
      throw const FamilySyncException(FamilySyncErrorKind.alreadyMember);
    }
    final seat = member(
      id: _id('member'),
      familyId: entry.info.familyId,
      profileId: credentials.userId,
      role: entry.info.role,
      name: displayName ?? 'عضو',
    );
    members[seat.id] = seat;
    final old = entry.info;
    invites[old.id] = (
      info: FamilyInviteInfo(
        id: old.id,
        familyId: old.familyId,
        role: old.role,
        createdBy: old.createdBy,
        maxUses: old.maxUses,
        uses: old.uses + 1,
        expiresAt: old.expiresAt,
        createdAt: old.createdAt,
      ),
      code: entry.code,
    );
    return seat.id;
  }

  void _requireConsentAvailable() {
    if (!consentAvailable) {
      throw const FamilySyncException(FamilySyncErrorKind.consentUnavailable);
    }
  }

  @override
  Future<void> grantConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    calls.add('grantConsent');
    _requireConsentAvailable();
    final target = members[memberId];
    if (target == null || !target.isChild) {
      throw const FamilySyncException(FamilySyncErrorKind.consentNotAllowed);
    }
    if (target.isGuardianManagedChild) {
      if (target.statesAdultAge ||
          !_isGuardian(credentials.userId, target.familyId)) {
        throw const FamilySyncException(FamilySyncErrorKind.consentNotAllowed);
      }
    } else if (target.profileId != credentials.userId) {
      throw const FamilySyncException(FamilySyncErrorKind.consentNotAllowed);
    }
    consents[memberId] = ProgressConsent(
      memberId: memberId,
      consentVersion: kFamilyConsentVersion,
      grantedBy: credentials.userId,
      grantedAt: _tick(),
      guardianConfirmedBy: null,
      guardianConfirmedAt: null,
    );
  }

  @override
  Future<void> confirmConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    calls.add('confirmConsent');
    _requireConsentAvailable();
    final target = members[memberId];
    final existing = consents[memberId];
    if (target == null ||
        !target.isLinkedChild ||
        !target.statesMinorAge ||
        !_isGuardian(credentials.userId, target.familyId) ||
        existing == null ||
        existing.grantedBy != target.profileId) {
      throw const FamilySyncException(FamilySyncErrorKind.consentNotAllowed);
    }
    consents[memberId] = ProgressConsent(
      memberId: memberId,
      consentVersion: existing.consentVersion,
      grantedBy: existing.grantedBy,
      grantedAt: existing.grantedAt,
      guardianConfirmedBy: credentials.userId,
      guardianConfirmedAt: _tick(),
    );
  }

  @override
  Future<bool> revokeConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    calls.add('revokeConsent');
    _requireConsentAvailable();
    final target = members[memberId];
    if (target == null ||
        (target.profileId != credentials.userId &&
            !_isGuardian(credentials.userId, target.familyId))) {
      throw const FamilySyncException(FamilySyncErrorKind.consentNotAllowed);
    }
    final existed = consents.containsKey(memberId);
    _purgeConsent(memberId);
    return existed;
  }

  @override
  Future<void> pushProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
    required MemberProgress progress,
  }) async {
    calls.add('pushProgress');
    final target = members[memberId]!;
    if (target.isChild) {
      final status = consentStatusFor(
        member: target,
        consent: consents[memberId],
        consentAvailable: consentAvailable,
      );
      if (status != ConsentStatus.active) {
        throw const FamilySyncException(FamilySyncErrorKind.consentRequired);
      }
    }
    if (target.isLinkedChild &&
        credentials.userId == target.profileId &&
        !_isGuardian(credentials.userId, target.familyId)) {
      final existing = this.progress[memberId]?.progress;
      if (progress.points != (existing?.points ?? 0) ||
          progress.wirdTargetAyahs != (existing?.wirdTargetAyahs ?? 0)) {
        throw const FamilySyncException(
          FamilySyncErrorKind.guardianControlledFields,
        );
      }
    }
    this.progress[memberId] = MemberProgressSummary(
      memberId: memberId,
      progress: progress,
      updatedBy: credentials.userId,
      clientUpdatedAt: _tick(),
      updatedAt: _clock,
    );
  }

  @override
  Future<void> deleteProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    calls.add('deleteProgress');
    progress.remove(memberId);
  }
}

class Harness {
  Harness({FakeFamilyServer? server}) : server = server ?? FakeFamilyServer() {
    engine = FamilySyncEngine(
      remote: this.server,
      credentialsProvider: () async => signedOut ? null : creds(currentUser),
    );
    controller = FamilySyncController(engine);
  }

  final FakeFamilyServer server;
  late final FamilySyncEngine engine;
  late final FamilySyncController controller;
  String currentUser = guardianId;
  bool signedOut = false;

  Future<ServerFamilyView> loadView() async {
    final snapshot = await engine.load();
    return snapshot.families.single;
  }

  Future<({ServerFamilyView view, ServerFamilyMember child})>
  familyWithManagedChild({int? age = 9}) async {
    final familyId = await engine.createFamily(name: 'عائلة النور');
    final child = await engine.addManagedChild(
      familyId: familyId,
      displayName: 'يوسف',
      ageYears: age,
    );
    final view = await loadView();
    return (view: view, child: view.memberById(child.id)!);
  }
}

void main() {
  group('منطق الموافقة النقي', () {
    test('مُدار: بلا موافقة لا مشاركة، وبموافقة ولي نشطة، وبالغ لا', () {
      final child = member(age: 9);
      expect(
        consentStatusFor(member: child, consent: null, consentAvailable: true),
        ConsentStatus.notGranted,
      );
      expect(
        consentStatusFor(
          member: child,
          consent: consent(),
          consentAvailable: true,
        ),
        ConsentStatus.active,
      );
      expect(
        consentStatusFor(
          member: member(age: 20),
          consent: consent(),
          consentAvailable: true,
        ),
        ConsentStatus.notGranted,
      );
      expect(
        consentStatusFor(
          member: child,
          consent: consent(),
          consentAvailable: false,
        ),
        ConsentStatus.unavailable,
      );
    });

    test('مرتبط قاصر: منح وحده معلّق، وبالتأكيد نشط؛ بالغ/بلا عمر نشط', () {
      final minor = member(profileId: childAccountId, age: 12);
      expect(
        consentStatusFor(
          member: minor,
          consent: consent(grantedBy: childAccountId),
          consentAvailable: true,
        ),
        ConsentStatus.pendingGuardianConfirmation,
      );
      expect(
        consentStatusFor(
          member: minor,
          consent: consent(grantedBy: childAccountId, confirmedBy: guardianId),
          consentAvailable: true,
        ),
        ConsentStatus.active,
      );
      for (final age in [null, 18, 30]) {
        expect(
          consentStatusFor(
            member: member(profileId: childAccountId, age: age),
            consent: consent(grantedBy: childAccountId),
            consentAvailable: true,
          ),
          ConsentStatus.active,
        );
      }
    });

    test('من يمنح/يؤكد/يلغي: الولي لا يوافق عن مرتبط أبدًا', () {
      final managed = member(age: 9);
      final linked = member(profileId: childAccountId, age: 12);
      final linkedMe = member(profileId: childAccountId, age: 12, isMe: true);
      expect(
        canGrantConsent(member: managed, iAmGuardianOfFamily: true),
        isTrue,
      );
      expect(
        canGrantConsent(member: managed, iAmGuardianOfFamily: false),
        isFalse,
      );
      expect(
        canGrantConsent(member: member(age: 19), iAmGuardianOfFamily: true),
        isFalse,
      );
      expect(
        canGrantConsent(member: linked, iAmGuardianOfFamily: true),
        isFalse,
      );
      expect(
        canGrantConsent(member: linkedMe, iAmGuardianOfFamily: false),
        isTrue,
      );
      expect(
        canConfirmConsent(
          member: linked,
          consent: consent(grantedBy: childAccountId),
          iAmGuardianOfFamily: true,
        ),
        isTrue,
      );
      expect(
        canConfirmConsent(
          member: linked,
          consent: null,
          iAmGuardianOfFamily: true,
        ),
        isFalse,
      );
      expect(
        canRevokeConsent(
          member: linked,
          consent: consent(grantedBy: childAccountId),
          iAmGuardianOfFamily: true,
        ),
        isTrue,
      );
      expect(
        canRevokeConsent(
          member: linkedMe,
          consent: consent(grantedBy: childAccountId),
          iAmGuardianOfFamily: false,
        ),
        isTrue,
      );
      expect(
        canRevokeConsent(
          member: linked,
          consent: null,
          iAmGuardianOfFamily: true,
        ),
        isFalse,
      );
    });

    test('كود الدعوة عالي العشوائية وهاشه مطابق لشرط الخادم', () {
      final code = generateFamilyInviteCode(Random(42));
      expect(code.length, 43);
      expect(isPlausibleInviteCode(code), isTrue);
      expect(familyInviteCodeHash(code), matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(
        generateFamilyInviteCode(Random(42)),
        code,
        reason: 'بذرة ثابتة في الاختبار فقط',
      );
      expect(isPlausibleInviteCode('short'), isFalse);
      expect(isPlausibleInviteCode('has space in the middle......'), isFalse);
    });

    test('أسماء: رفض محارف الاتجاه إدخالًا وتجريدها من الخادم', () {
      expect(validateFamilyInputName('يوسف\u202E', maxLength: 40), isNull);
      expect(validateFamilyInputName('يوسف\u061C', maxLength: 40), isNull);
      expect(validateFamilyInputName('  يوسف  ', maxLength: 40), 'يوسف');
      expect(validateFamilyInputName('   ', maxLength: 40), isNull);
      expect(sanitizeServerName('\u2066يوسف\u202E', maxLength: 40), 'يوسف');
      expect(sanitizeServerName('\u061Cيوسف', maxLength: 40), 'يوسف');
    });

    test('أسماء إيموجي تُعدّ بالرونات ولا يُشطر زوج بديل عند القصّ', () {
      final emojiName = '🌙' * 40;
      expect(validateFamilyInputName(emojiName, maxLength: 40), emojiName);
      expect(validateFamilyInputName('🌙' * 41, maxLength: 40), isNull);
      final sanitized = sanitizeServerName('🌙' * 41, maxLength: 40);
      expect(sanitized, emojiName);
      expect(sanitized.runes.length, 40);
    });
  });

  group('محرك: تحقق قبل الشبكة', () {
    test('غير مهيأ/ضيف: لا شبكة أصلًا', () async {
      final h = Harness();
      h.server.configured = false;
      await expectLater(
        h.engine.load(),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.notConfigured,
          ),
        ),
      );
      h.server.configured = true;
      h.signedOut = true;
      await expectLater(
        h.engine.load(),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.notSignedIn,
          ),
        ),
      );
      expect(h.server.calls, isEmpty);
    });

    test(
      'إدخال فاسد يُرفض قبل الشبكة: اسم، عمر بالغ مُدار، دعوة طويلة',
      () async {
        final h = Harness();
        await expectLater(
          h.engine.createFamily(name: '  '),
          throwsA(isA<FamilySyncException>()),
        );
        await expectLater(
          h.engine.addManagedChild(
            familyId: 'family-1',
            displayName: 'بالغ',
            ageYears: 25,
          ),
          throwsA(isA<FamilySyncException>()),
        );
        await expectLater(
          h.engine.createInvite(
            familyId: 'family-1',
            role: FamilyRole.child,
            validFor: const Duration(days: 8),
          ),
          throwsA(isA<FamilySyncException>()),
        );
        await expectLater(
          h.engine.acceptInvite(code: 'x'),
          throwsA(
            isA<FamilySyncException>().having(
              (e) => e.kind,
              'kind',
              FamilySyncErrorKind.invalidInvite,
            ),
          ),
        );
        expect(h.server.calls, isEmpty);
      },
    );

    test('دفع طفل بلا موافقة يُرفض محليًا ولا يصل الخادم', () async {
      final h = Harness();
      final setup = await h.familyWithManagedChild();
      h.server.calls.clear();
      await expectLater(
        h.engine.pushProgress(
          view: setup.view,
          member: setup.child,
          progress: MemberProgress(memorizedAyahs: 10),
          consentAvailable: true,
        ),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.consentRequired,
          ),
        ),
      );
      expect(h.server.calls, isEmpty);
      expect(h.server.progress, isEmpty);
    });

    test('ترقية قاصر مذكور العمر لولي أمر تُرفض محليًا بلا شبكة', () async {
      final h = Harness();
      await h.familyWithManagedChild();
      h.server.calls.clear();
      const minor = ServerFamilyMember(
        id: 'member-minor',
        familyId: 'family-1',
        profileId: 'user-minor',
        role: FamilyRole.child,
        displayName: 'ابن',
        ageYears: 15,
        isMe: false,
      );
      await expectLater(
        h.engine.updateMember(member: minor, role: FamilyRole.guardian),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.validation,
          ),
        ),
      );
      expect(h.server.calls, isEmpty);
    });

    test('موافقة غير مفعّلة خادميًا: منح ودفع مغلقان بلا شبكة دفع', () async {
      final h = Harness();
      final setup = await h.familyWithManagedChild();
      h.server.consentAvailable = false;
      final snapshot = await h.engine.load();
      expect(snapshot.consentAvailable, isFalse);
      h.server.calls.clear();
      await expectLater(
        h.engine.grantConsent(
          view: setup.view,
          member: setup.child,
          consentAvailable: false,
        ),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.consentUnavailable,
          ),
        ),
      );
      await expectLater(
        h.engine.pushProgress(
          view: setup.view,
          member: setup.child,
          progress: MemberProgress(memorizedAyahs: 10),
          consentAvailable: false,
        ),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.consentUnavailable,
          ),
        ),
      );
      expect(h.server.calls, isEmpty);
    });
  });

  group('تدفق متعدد المستخدمين على خادم وهمي', () {
    test('مُدار: منح ثم دفع ثم إلغاء يمسح الملخص', () async {
      final h = Harness();
      final setup = await h.familyWithManagedChild();
      await h.engine.grantConsent(
        view: setup.view,
        member: setup.child,
        consentAvailable: true,
      );
      var view = await h.loadView();
      var child = view.memberById(setup.child.id)!;
      expect(
        view.consentStatusOf(child, consentAvailable: true),
        ConsentStatus.active,
      );
      await h.engine.pushProgress(
        view: view,
        member: child,
        progress: MemberProgress(
          memorizedAyahs: 120,
          wirdTargetAyahs: 10,
          wirdDoneAyahs: 7,
          points: 50,
        ),
        consentAvailable: true,
      );
      view = await h.loadView();
      child = view.memberById(setup.child.id)!;
      expect(view.progressByMemberId[child.id]!.progress.points, 50);
      await h.engine.revokeConsent(
        view: view,
        member: child,
        consentAvailable: true,
      );
      view = await h.loadView();
      expect(view.progressByMemberId, isEmpty);
      expect(view.consentByMemberId, isEmpty);
    });

    test(
      'مرتبط: قبول دعوة لا يشارك، والولي لا يمنح عنه، وهو يمنح ويدفع',
      () async {
        final h = Harness();
        final familyId = await h.engine.createFamily(name: 'عائلة النور');
        final code = await h.engine.createInvite(
          familyId: familyId,
          role: FamilyRole.child,
          validFor: const Duration(hours: 48),
        );
        h.currentUser = childAccountId;
        final seatId = await h.engine.acceptInvite(
          code: code,
          displayName: 'مريم',
        );
        var childView = await h.loadView();
        expect(childView.members.length, 1, reason: 'لا يعدّد إخوته');
        expect(childView.progressByMemberId, isEmpty);
        expect(childView.consentByMemberId, isEmpty);

        // ولي الأمر يحاول المنح عن المرتبط: مرفوض محليًا وخادميًا.
        h.currentUser = guardianId;
        final guardianView = await h.loadView();
        final linked = guardianView.memberById(seatId)!;
        await expectLater(
          h.engine.grantConsent(
            view: guardianView,
            member: linked,
            consentAvailable: true,
          ),
          throwsA(
            isA<FamilySyncException>().having(
              (e) => e.kind,
              'kind',
              FamilySyncErrorKind.consentNotAllowed,
            ),
          ),
        );
        await expectLater(
          h.server.grantConsent(creds(guardianId), memberId: seatId),
          throwsA(isA<FamilySyncException>()),
        );

        // صاحب المقعد يمنح ويدفع؛ النقاط/الهدف لا يضبطهما بنفسه.
        h.currentUser = childAccountId;
        childView = await h.loadView();
        await h.engine.grantConsent(
          view: childView,
          member: childView.mySeat,
          consentAvailable: true,
        );
        childView = await h.loadView();
        await expectLater(
          h.engine.pushProgress(
            view: childView,
            member: childView.mySeat,
            progress: MemberProgress(memorizedAyahs: 30, points: 999),
            consentAvailable: true,
          ),
          throwsA(
            isA<FamilySyncException>().having(
              (e) => e.kind,
              'kind',
              FamilySyncErrorKind.guardianControlledFields,
            ),
          ),
        );
        await h.engine.pushProgress(
          view: childView,
          member: childView.mySeat,
          progress: MemberProgress(memorizedAyahs: 30, wirdDoneAyahs: 5),
          consentAvailable: true,
        );
        h.currentUser = guardianId;
        final seen = await h.loadView();
        expect(seen.progressByMemberId[seatId]!.progress.memorizedAyahs, 30);

        // إلغاء الولي يمسح الملخص فورًا.
        await h.engine.revokeConsent(
          view: seen,
          member: seen.memberById(seatId)!,
          consentAvailable: true,
        );
        expect((await h.loadView()).progressByMemberId, isEmpty);
      },
    );

    test('مرتبط قاصر مذكور العمر: منح معلّق حتى تأكيد الولي', () async {
      final h = Harness();
      final familyId = await h.engine.createFamily(name: 'عائلة النور');
      final code = await h.engine.createInvite(
        familyId: familyId,
        role: FamilyRole.child,
        validFor: const Duration(hours: 24),
      );
      h.currentUser = childAccountId;
      final seatId = await h.engine.acceptInvite(code: code);
      // الولي يذكر العمر (تعديل عضو) قبل المنح.
      h.currentUser = guardianId;
      var guardianView = await h.loadView();
      await h.engine.updateMember(
        member: guardianView.memberById(seatId)!,
        ageYears: 12,
      );
      h.currentUser = childAccountId;
      var childView = await h.loadView();
      await h.engine.grantConsent(
        view: childView,
        member: childView.mySeat,
        consentAvailable: true,
      );
      childView = await h.loadView();
      expect(
        childView.consentStatusOf(childView.mySeat, consentAvailable: true),
        ConsentStatus.pendingGuardianConfirmation,
      );
      await expectLater(
        h.engine.pushProgress(
          view: childView,
          member: childView.mySeat,
          progress: MemberProgress(memorizedAyahs: 5),
          consentAvailable: true,
        ),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.consentRequired,
          ),
        ),
      );
      h.currentUser = guardianId;
      guardianView = await h.loadView();
      await h.engine.confirmConsent(
        view: guardianView,
        member: guardianView.memberById(seatId)!,
        consentAvailable: true,
      );
      h.currentUser = childAccountId;
      childView = await h.loadView();
      expect(
        childView.consentStatusOf(childView.mySeat, consentAvailable: true),
        ConsentStatus.active,
      );
      await h.engine.pushProgress(
        view: childView,
        member: childView.mySeat,
        progress: MemberProgress(memorizedAyahs: 5),
        consentAvailable: true,
      );
      expect(h.server.progress[seatId], isNotNull);
    });

    test('دعوة مستخدمة/ملغاة/عضو أصلًا وآخر ولي وحذف عائلة', () async {
      final h = Harness();
      final familyId = await h.engine.createFamily(name: 'عائلة النور');
      final code = await h.engine.createInvite(
        familyId: familyId,
        role: FamilyRole.guardian,
        validFor: const Duration(hours: 24),
      );
      h.currentUser = guardian2Id;
      await h.engine.acceptInvite(code: code, displayName: 'أم يوسف');
      // الكود أحادي: إعادة استعماله تفشل خطأً عامًا.
      h.currentUser = outsiderId;
      await expectLater(
        h.engine.acceptInvite(code: code),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.invalidInvite,
          ),
        ),
      );
      // عضو أصلًا بدعوة جديدة.
      h.currentUser = guardianId;
      final code2 = await h.engine.createInvite(
        familyId: familyId,
        role: FamilyRole.child,
        validFor: const Duration(hours: 24),
      );
      h.currentUser = guardian2Id;
      await expectLater(
        h.engine.acceptInvite(code: code2),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.alreadyMember,
          ),
        ),
      );
      // إلغاء الدعوة يقتل كودها.
      h.currentUser = guardianId;
      var view = await h.loadView();
      final invite = view.invites.firstWhere((i) => i.uses == 0);
      await h.engine.revokeInvite(inviteId: invite.id);
      h.currentUser = outsiderId;
      await expectLater(
        h.engine.acceptInvite(code: code2),
        throwsA(isA<FamilySyncException>()),
      );

      // وليان: مغادرة أحدهما ممكنة، وآخر ولي محمي بعدها.
      h.currentUser = guardian2Id;
      view = await h.loadView();
      await h.engine.removeMember(memberId: view.mySeat.id);
      h.currentUser = guardianId;
      view = await h.loadView();
      await expectLater(
        h.engine.removeMember(memberId: view.mySeat.id),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.lastGuardian,
          ),
        ),
      );
      await expectLater(
        h.engine.updateMember(member: view.mySeat, role: FamilyRole.child),
        throwsA(isA<FamilySyncException>()),
      );
      // حذف العائلة يمسح كل شيء خادميًا.
      await h.engine.deleteFamily(familyId: familyId);
      expect(h.server.families, isEmpty);
      expect(h.server.members, isEmpty);
    });

    test('فك ربط وخفض دور وبلوغ مُدار: الموافقة والملخص يُمسحان', () async {
      final h = Harness();
      final setup = await h.familyWithManagedChild();
      await h.engine.grantConsent(
        view: setup.view,
        member: setup.child,
        consentAvailable: true,
      );
      var view = await h.loadView();
      await h.engine.pushProgress(
        view: view,
        member: view.memberById(setup.child.id)!,
        progress: MemberProgress(memorizedAyahs: 40),
        consentAvailable: true,
      );
      // ذكر عمر بالغ لمُدار يمسح الموافقة والملخص.
      view = await h.loadView();
      await h.engine.updateMember(
        member: view.memberById(setup.child.id)!,
        ageYears: 18,
      );
      view = await h.loadView();
      expect(view.consentByMemberId, isEmpty);
      expect(view.progressByMemberId, isEmpty);
    });

    test('غريب لا يرى ولا يفعل شيئًا في عائلة غيره', () async {
      final h = Harness();
      final setup = await h.familyWithManagedChild();
      h.currentUser = outsiderId;
      final snapshot = await h.engine.load();
      expect(snapshot.families, isEmpty);
      await expectLater(
        h.server.deleteFamily(
          creds(outsiderId),
          familyId: setup.view.family.id,
        ),
        throwsA(isA<FamilySyncException>()),
      );
      await expectLater(
        h.server.grantConsent(creds(outsiderId), memberId: setup.child.id),
        throwsA(isA<FamilySyncException>()),
      );
    });
  });

  group('متحكم', () {
    test('تحميل ثم فعل يعيد القراءة، وخطأ مصنّف يبقى', () async {
      final h = Harness();
      expect(await h.controller.load(), isTrue);
      expect(h.controller.snapshot!.families, isEmpty);
      expect(await h.controller.createFamily(name: 'عائلة النور'), isTrue);
      expect(h.controller.snapshot!.families.length, 1);
      expect(h.controller.lastError, isNull);
      h.server.fetchFailure = const FamilySyncException(
        FamilySyncErrorKind.network,
      );
      expect(await h.controller.load(), isFalse);
      expect(h.controller.lastError, FamilySyncErrorKind.network);
      expect(
        h.controller.snapshot!.families.length,
        1,
        reason: 'فشل التحميل لا يمسح لقطة سليمة',
      );
    });

    test(
      'نجاح فعل مع فشل إعادة قراءة: لقطة قديمة معلّمة لا نجاح صامت',
      () async {
        final h = Harness();
        await h.controller.load();
        // إنشاء ينجح ثم إعادة القراءة تفشل مرة.
        final original = h.server.fetchFailure;
        expect(original, isNull);
        var fetchCount = 0;
        final server = h.server;
        // محاكاة: فشل الجلب التالي فقط عبر علم يُستهلك.
        server.fetchFailure = const FamilySyncException(
          FamilySyncErrorKind.network,
        );
        // createFamily لا يجلب؛ إعادة قراءة المتحكم ستفشل.
        expect(await h.controller.createFamily(name: 'عائلة النور'), isTrue);
        expect(h.controller.snapshotStale, isTrue);
        expect(h.controller.lastError, FamilySyncErrorKind.network);
        fetchCount++;
        expect(fetchCount, 1);
        server.fetchFailure = null;
        expect(await h.controller.load(), isTrue);
        expect(h.controller.snapshotStale, isFalse);
        expect(h.controller.snapshot!.families.length, 1);
      },
    );

    test('تبدّل حساب يمسح اللقطة والخطأ', () async {
      final h = Harness();
      await h.controller.createFamily(name: 'عائلة النور');
      expect(h.controller.snapshot, isNotNull);
      h.controller.clearForAccountChange();
      expect(h.controller.snapshot, isNull);
      expect(h.controller.lastError, isNull);
    });

    test('إنشاء دعوة يرجع الكود مرة ويحدّث القائمة بلا كود فيها', () async {
      final h = Harness();
      await h.controller.createFamily(name: 'عائلة النور');
      final familyId = h.controller.snapshot!.families.single.family.id;
      final code = await h.controller.createInvite(
        familyId: familyId,
        role: FamilyRole.child,
        validFor: const Duration(hours: 48),
      );
      expect(code, isNotNull);
      final invites = h.controller.snapshot!.families.single.invites;
      expect(invites.length, 1);
      expect(invites.single.maxUses, 1);
    });
  });

  group('محوّل PostgREST عبر HTTP وهمي', () {
    const config = SupabaseAuthConfig(
      url: 'https://example.supabase.co',
      anonKey: 'test-anon-key-0123456789abcdef',
    );
    const familyId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    const guardianSeatId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
    const childSeatId = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
    const inviteId = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
    const ts = '2026-12-19T12:00:00Z';

    Map<String, dynamic> memberRow({
      String id = guardianSeatId,
      String? profileId = guardianId,
      String role = 'guardian',
      String name = 'أبو يوسف',
      int? age,
    }) => {
      'id': id,
      'family_id': familyId,
      'profile_id': profileId,
      'role': role,
      'display_name': name,
      'age_years': age,
      'created_at': ts,
      'updated_at': ts,
    };

    FakeHttpClient fetchClient({
      List<Object?>? members,
      List<Object?>? progressRows,
      Object? consents = const [],
      int consentStatus = 200,
      String consentBody = '',
    }) {
      return FakeHttpClient((request) async {
        final path = request.url.path;
        if (path.endsWith('family_progress_consents')) {
          if (consentStatus != 200) {
            return utf8Response(consentBody, consentStatus);
          }
          return utf8Response(jsonEncode(consents), 200);
        }
        if (path.endsWith('family_members')) {
          if (request.url.queryParameters.containsKey('profile_id')) {
            return utf8Response(jsonEncode([memberRow()]), 200);
          }
          return utf8Response(
            jsonEncode(
              members ??
                  [
                    memberRow(),
                    memberRow(
                      id: childSeatId,
                      profileId: null,
                      role: 'child',
                      name: 'يوسف',
                      age: 9,
                    ),
                  ],
            ),
            200,
          );
        }
        if (path.endsWith('families')) {
          return utf8Response(
            jsonEncode([
              {
                'id': familyId,
                'name': 'عائلة النور',
                'created_by': guardianId,
                'created_at': ts,
                'updated_at': ts,
              },
            ]),
            200,
          );
        }
        if (path.endsWith('member_progress')) {
          return utf8Response(jsonEncode(progressRows ?? const []), 200);
        }
        if (path.endsWith('family_invites')) {
          return utf8Response(
            jsonEncode([
              {
                'id': inviteId,
                'family_id': familyId,
                'role': 'child',
                'created_by': guardianId,
                'max_uses': 1,
                'uses': 0,
                'expires_at': '2026-12-21T12:00:00Z',
                'created_at': ts,
              },
            ]),
            200,
          );
        }
        return utf8Response('[]', 200);
      });
    }

    SupabaseFamilySyncRemote remoteWith(FakeHttpClient client) =>
        SupabaseFamilySyncRemote(
          config: config,
          httpClient: client,
          clock: () => DateTime.utc(2026, 12, 19, 12),
          random: Random(7),
        );

    test('جلب ولي: أعضاء وموافقة ودعوة، بلا هاش ولا توكن في الرابط', () async {
      final client = fetchClient(
        consents: [
          {
            'member_id': childSeatId,
            'scope': 'progress_summary',
            'consent_version': 1,
            'granted_by': guardianId,
            'granted_at': ts,
            'guardian_confirmed_by': null,
            'guardian_confirmed_at': null,
          },
        ],
        progressRows: [
          {
            'member_id': childSeatId,
            'memorized_ayahs': 120,
            'wird_target_ayahs': 10,
            'wird_done_ayahs': 7,
            'points': 50,
            'updated_by': guardianId,
            'client_updated_at': ts,
            'updated_at': ts,
          },
        ],
      );
      final snapshot = await remoteWith(client).fetch(creds(guardianId));
      expect(snapshot.consentAvailable, isTrue);
      final view = snapshot.families.single;
      expect(view.iAmGuardian, isTrue);
      expect(view.members.length, 2);
      expect(
        view.consentStatusOf(
          view.memberById(childSeatId)!,
          consentAvailable: true,
        ),
        ConsentStatus.active,
      );
      expect(view.invites.single.maxUses, 1);
      for (final request in client.requests) {
        expect(request.headers['Authorization'], startsWith('Bearer '));
        expect(request.url.toString(), isNot(contains('token-')));
        expect(
          request.url.queryParameters['select'] ?? '',
          isNot(contains('code_hash')),
        );
      }
    });

    test('جدول موافقة غائب: تعذّر معلن والعائلة تحمل', () async {
      final client = fetchClient(
        consentStatus: 404,
        consentBody: jsonEncode({
          'code': 'PGRST205',
          'message': "Could not find the table 'public.family_progress_consents' in the schema cache",
        }),
      );
      final snapshot = await remoteWith(client).fetch(creds(guardianId));
      expect(snapshot.consentAvailable, isFalse);
      expect(snapshot.families.single.members.length, 2);
      expect(snapshot.families.single.consentByMemberId, isEmpty);
    });

    test('حالة الموافقة تُفحص ولو لا أطفال مرئيون بعد', () async {
      // عائلة أولياء فقط وجدول موافقة غائب: التعذّر معلن قبل
      // إضافة أول طفل، لا مفترض متاحًا.
      final guardianOnly = fetchClient(
        members: [memberRow()],
        consentStatus: 404,
        consentBody: jsonEncode({
          'code': 'PGRST205',
          'message': "Could not find the table 'public.family_progress_consents' in the schema cache",
        }),
      );
      final snapshot = await remoteWith(guardianOnly).fetch(creds(guardianId));
      expect(snapshot.consentAvailable, isFalse);
      expect(snapshot.families.single.members.length, 1);
    });

    test('حالة الموافقة تُفحص ولو لا عائلات بعد', () async {
      FakeHttpClient noSeats({required bool consentTable}) {
        return FakeHttpClient((request) async {
          if (request.url.path.endsWith('family_progress_consents')) {
            return consentTable
                ? utf8Response('[]', 200)
                : utf8Response(
                    jsonEncode({
                      'code': 'PGRST205',
                      'message': "Could not find the table 'public.family_progress_consents' in the schema cache",
                    }),
                    404,
                  );
          }
          return utf8Response('[]', 200);
        });
      }

      final missing = await remoteWith(noSeats(consentTable: false))
          .fetch(creds(guardianId));
      expect(missing.families, isEmpty);
      expect(missing.consentAvailable, isFalse);
      final present = await remoteWith(noSeats(consentTable: true))
          .fetch(creds(guardianId));
      expect(present.families, isEmpty);
      expect(present.consentAvailable, isTrue);
    });

    test('بيانات خادم مشوّهة تُرفض كاملة', () async {
      final cases = <String, FakeHttpClient>{
        'دور مجهول': fetchClient(
          members: [
            memberRow(),
            memberRow(id: childSeatId, role: 'admin'),
          ],
        ),
        'ولي بلا حساب': fetchClient(
          members: [
            memberRow(),
            memberRow(id: childSeatId, profileId: null, role: 'guardian'),
          ],
        ),
        'تقدم خارج النطاق': fetchClient(
          progressRows: [
            {
              'member_id': childSeatId,
              'memorized_ayahs': 99999,
              'wird_target_ayahs': 0,
              'wird_done_ayahs': 0,
              'points': 0,
              'updated_by': guardianId,
              'client_updated_at': ts,
              'updated_at': ts,
            },
          ],
        ),
        'موافقة نطاق مجهول': fetchClient(
          consents: [
            {
              'member_id': childSeatId,
              'scope': 'everything',
              'consent_version': 1,
              'granted_by': guardianId,
              'granted_at': ts,
              'guardian_confirmed_by': null,
              'guardian_confirmed_at': null,
            },
          ],
        ),
        'عضو مكرر': fetchClient(members: [memberRow(), memberRow()]),
      };
      for (final entry in cases.entries) {
        await expectLater(
          remoteWith(entry.value).fetch(creds(guardianId)),
          throwsA(
            isA<FamilySyncException>().having(
              (e) => e.kind,
              'kind',
              FamilySyncErrorKind.invalidServerData,
            ),
          ),
          reason: entry.key,
        );
      }
    });

    test('إنشاء دعوة: يرسل الهاش فقط وأحادي الاستخدام ويرجع الكود', () async {
      final client = FakeHttpClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['code_hash'], matches(RegExp(r'^[0-9a-f]{64}$')));
        expect(body['max_uses'], 1);
        expect(body['created_by'], guardianId);
        expect(request.body, isNot(contains('invite-code')));
        return utf8Response(
          jsonEncode([
            {
              'id': inviteId,
              'family_id': familyId,
              'role': 'child',
              'created_by': guardianId,
              'max_uses': 1,
              'uses': 0,
              'expires_at': body['expires_at'],
              'created_at': ts,
            },
          ]),
          201,
        );
      });
      final code = await remoteWith(client).createInvite(
        creds(guardianId),
        familyId: familyId,
        role: FamilyRole.child,
        validFor: const Duration(hours: 48),
      );
      expect(isPlausibleInviteCode(code), isTrue);
      final sent =
          jsonDecode(client.requests.single.body) as Map<String, dynamic>;
      expect(sent['code_hash'], familyInviteCodeHash(code));
      expect(client.requests.single.body, isNot(contains(code)));
    });

    test('دوال الموافقة وقبول الدعوة: مسارات وحمولات صحيحة', () async {
      final client = FakeHttpClient((request) async {
        if (request.url.path.endsWith('accept_family_invite')) {
          return utf8Response(jsonEncode(childSeatId), 200);
        }
        if (request.url.path.endsWith('revoke_progress_consent')) {
          return utf8Response('true', 200);
        }
        return utf8Response('', 204);
      });
      final remote = remoteWith(client);
      await remote.grantConsent(creds(guardianId), memberId: childSeatId);
      await remote.confirmConsent(creds(guardianId), memberId: childSeatId);
      expect(
        await remote.revokeConsent(creds(guardianId), memberId: childSeatId),
        isTrue,
      );
      expect(
        await remote.acceptInvite(
          creds(childAccountId),
          code: 'some-invite-code-123456',
        ),
        childSeatId,
      );
      final grantBody =
          jsonDecode(client.requests[0].body) as Map<String, dynamic>;
      expect(grantBody['p_member_id'], childSeatId);
      expect(grantBody['p_consent_version'], kFamilyConsentVersion);
      expect(client.requests.map((r) => r.url.path).toList(), [
        '/rest/v1/rpc/grant_progress_consent',
        '/rest/v1/rpc/confirm_progress_consent',
        '/rest/v1/rpc/revoke_progress_consent',
        '/rest/v1/rpc/accept_family_invite',
      ]);
    });

    test('تصنيف أخطاء الخادم بلا تسريب نص خام', () async {
      final cases = <(int, String, FamilySyncErrorKind)>[
        (
          400,
          '{"code":"P0001","message":"invalid or expired invite"}',
          FamilySyncErrorKind.invalidInvite,
        ),
        (
          400,
          '{"code":"P0001","message":"already a member of this family"}',
          FamilySyncErrorKind.alreadyMember,
        ),
        (
          400,
          '{"code":"P0001","message":"progress sharing requires active guardian consent"}',
          FamilySyncErrorKind.consentRequired,
        ),
        (
          400,
          '{"code":"P0001","message":"consent not allowed"}',
          FamilySyncErrorKind.consentNotAllowed,
        ),
        (
          400,
          '{"code":"P0001","message":"points and wird target are set by a guardian"}',
          FamilySyncErrorKind.guardianControlledFields,
        ),
        (
          400,
          '{"code":"P0001","message":"cannot remove the last guardian; delete the family instead"}',
          FamilySyncErrorKind.lastGuardian,
        ),
        (
          403,
          '{"code":"42501","message":"new row violates row-level security policy"}',
          FamilySyncErrorKind.forbidden,
        ),
        (401, '{"message":"JWT expired"}', FamilySyncErrorKind.unauthorized),
        (429, '{"message":"rate"}', FamilySyncErrorKind.rateLimited),
        (500, '{"message":"boom secret detail"}', FamilySyncErrorKind.server),
      ];
      for (final (status, body, kind) in cases) {
        final client = FakeHttpClient(
          (request) async => utf8Response(body, status),
        );
        await expectLater(
          remoteWith(client)
              .deleteFamily(creds(guardianId), familyId: familyId),
          throwsA(
            isA<FamilySyncException>()
                .having((e) => e.kind, 'kind', kind)
                .having(
                  (e) => e.toString(),
                  'toString',
                  isNot(contains('secret')),
                ),
          ),
          reason: '$status $body',
        );
      }
      // دالة موافقة غائبة = تعذّر موافقة لا خطأ خادم.
      final missingRpc = FakeHttpClient(
        (request) async => utf8Response(
          '{"code":"PGRST202","message":"Could not find the function"}',
          404,
        ),
      );
      await expectLater(
        remoteWith(missingRpc)
            .grantConsent(creds(guardianId), memberId: childSeatId),
        throwsA(
          isA<FamilySyncException>().having(
            (e) => e.kind,
            'kind',
            FamilySyncErrorKind.consentUnavailable,
          ),
        ),
      );
    });

    test('دفع ملخص: upsert بعدّات فقط بلا أسرار', () async {
      final client = FakeHttpClient((request) async => utf8Response('', 201));
      await remoteWith(client).pushProgress(
        creds(guardianId),
        memberId: childSeatId,
        progress: MemberProgress(
          memorizedAyahs: 120,
          wirdTargetAyahs: 10,
          wirdDoneAyahs: 7,
          points: 50,
        ),
      );
      final request = client.requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/rest/v1/member_progress');
      expect(request.url.queryParameters['on_conflict'], 'member_id');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body.keys.toSet(), {
        'member_id',
        'memorized_ayahs',
        'wird_target_ayahs',
        'wird_done_ayahs',
        'points',
        'client_updated_at',
      });
    });

    test('غير مهيأ: لا HTTP أصلًا', () async {
      final client = FakeHttpClient((request) async => utf8Response('[]', 200));
      final remote = SupabaseFamilySyncRemote(
        config: const SupabaseAuthConfig(url: '', anonKey: ''),
        httpClient: client,
      );
      await expectLater(
        remote.fetch(creds(guardianId)),
        throwsA(isA<FamilySyncException>()),
      );
      expect(client.requests, isEmpty);
    });
  });
}

http.Response utf8Response(String body, int status) => http.Response.bytes(
  utf8.encode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

class FakeHttpClient extends http.BaseClient {
  FakeHttpClient(this._handler);

  final Future<http.Response> Function(http.Request request) _handler;
  final requests = <http.Request>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final req = request as http.Request;
    requests.add(req);
    final response = await _handler(req);
    return http.StreamedResponse(
      Stream.value(utf8.encode(response.body)),
      response.statusCode,
      headers: response.headers,
    );
  }
}
