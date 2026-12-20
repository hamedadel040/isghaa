// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات واجهة عائلة الخادم — متحكمان وهميان، لا شبكة.
/// الموافقة حوار صريح بخانة إلزامية، والدفع بلا موافقة غير
/// متاح أصلًا في الواجهة، وكود الدعوة يُعرض مرة واحدة.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_sync.dart';
import 'package:muaalem_app/family_sync_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/progress_sync.dart' show ProgressSyncCredentials;

const guardianId = '11111111-1111-4111-8111-111111111111';

class FakeAuthPort implements AccountAuthPort {
  FakeAuthPort({this.configured = true});

  bool configured;

  @override
  bool get isConfigured => configured;

  @override
  Future<SignUpOutcome> signUp({
    required String email,
    required String password,
  }) async => throw UnimplementedError();

  @override
  Future<AccountSession> signIn({
    required String email,
    required String password,
  }) async => throw UnimplementedError();

  @override
  Future<AccountSession> refresh(String refreshToken) async =>
      throw UnimplementedError();

  @override
  Future<void> signOut(String accessToken) async {}
}

/// منفذ عائلة وهمي بلقطة قابلة للتبديل وسجل أفعال.
class FakeFamilyRemote implements FamilySyncRemote {
  bool configured = true;
  bool consentAvailable = true;
  bool granted = false;
  bool pushed = false;
  final calls = <String>[];

  static const familyId = 'family-1';
  static const childId = 'child-1';

  ServerFamilyMember get _guardian => const ServerFamilyMember(
    id: 'guardian-1',
    familyId: familyId,
    profileId: guardianId,
    role: FamilyRole.guardian,
    displayName: 'أبو يوسف',
    ageYears: null,
    isMe: true,
  );

  ServerFamilyMember get _child => const ServerFamilyMember(
    id: childId,
    familyId: familyId,
    profileId: null,
    role: FamilyRole.child,
    displayName: 'يوسف',
    ageYears: 9,
    isMe: false,
  );

  @override
  bool get isConfigured => configured;

  @override
  Future<FamilySnapshot> fetch(ProgressSyncCredentials credentials) async {
    calls.add('fetch');
    return FamilySnapshot(
      userId: credentials.userId,
      consentAvailable: consentAvailable,
      fetchedAt: DateTime.utc(2026, 12, 19),
      families: [
        ServerFamilyView(
          family: ServerFamily(
            id: familyId,
            name: 'عائلة النور',
            createdBy: guardianId,
            createdAt: DateTime.utc(2026, 12, 19),
            updatedAt: DateTime.utc(2026, 12, 19),
          ),
          mySeat: _guardian,
          members: [_guardian, _child],
          progressByMemberId: pushed
              ? {
                  childId: MemberProgressSummary(
                    memberId: childId,
                    progress: MemberProgress(memorizedAyahs: 120),
                    updatedBy: guardianId,
                    clientUpdatedAt: DateTime.utc(2026, 12, 19),
                    updatedAt: DateTime.utc(2026, 12, 19),
                  ),
                }
              : const {},
          consentByMemberId: granted && consentAvailable
              ? {
                  childId: ProgressConsent(
                    memberId: childId,
                    consentVersion: kFamilyConsentVersion,
                    grantedBy: guardianId,
                    grantedAt: DateTime.utc(2026, 12, 19),
                    guardianConfirmedBy: null,
                    guardianConfirmedAt: null,
                  ),
                }
              : const {},
          invites: const [],
        ),
      ],
    );
  }

  @override
  Future<void> grantConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    calls.add('grantConsent');
    granted = true;
  }

  @override
  Future<void> pushProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
    required MemberProgress progress,
  }) async {
    calls.add('pushProgress');
    pushed = true;
  }

  @override
  Future<String> createInvite(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required FamilyRole role,
    required Duration validFor,
  }) async {
    calls.add('createInvite');
    return 'shown-once-invite-code-1234567890';
  }

  @override
  Future<String> createFamily(
    ProgressSyncCredentials credentials, {
    required String name,
    String? displayName,
  }) async => familyId;

  @override
  Future<void> renameFamily(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required String name,
  }) async {}

  @override
  Future<void> deleteFamily(
    ProgressSyncCredentials credentials, {
    required String familyId,
  }) async {}

  @override
  Future<ServerFamilyMember> addManagedChild(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required String displayName,
    int? ageYears,
  }) async => _child;

  @override
  Future<ServerFamilyMember> updateMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
    String? displayName,
    int? ageYears,
    bool clearAge = false,
    FamilyRole? role,
  }) async => _child;

  @override
  Future<void> unlinkMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {}

  @override
  Future<void> removeMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {}

  @override
  Future<void> revokeInvite(
    ProgressSyncCredentials credentials, {
    required String inviteId,
  }) async {}

  @override
  Future<String> acceptInvite(
    ProgressSyncCredentials credentials, {
    required String code,
    String? displayName,
  }) async => childId;

  @override
  Future<void> confirmConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {}

  @override
  Future<bool> revokeConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    calls.add('revokeConsent');
    granted = false;
    pushed = false;
    return true;
  }

  @override
  Future<void> deleteProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {}
}

Future<({AccountController account, FamilySyncController sync})> pumpSection(
  WidgetTester tester, {
  required FakeFamilyRemote remote,
  bool signedIn = true,
  bool configured = true,
  AppLanguage language = AppLanguage.ar,
}) async {
  final store = MemoryAccountSessionStore();
  if (signedIn) {
    await store.save(
      AccountSession(
        user: const AccountUser(id: guardianId, email: 'g@example.com'),
        accessToken: 'access-token',
        refreshToken: 'refresh-token',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
    );
  }
  final account = AccountController(
    auth: FakeAuthPort(configured: configured),
    store: store,
  );
  final sync = FamilySyncController(
    FamilySyncEngine(
      remote: remote,
      credentialsProvider: () async {
        final session = await account.validSession();
        if (session == null) return null;
        return ProgressSyncCredentials(
          userId: session.user.id,
          accessToken: session.accessToken,
        );
      },
    ),
  );
  addTearDown(account.dispose);
  addTearDown(sync.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: AppLanguageScope(
        language: language,
        child: LocalizedDirectionality(
          language: language,
          child: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                FamilySyncSection(
                  accountController: account,
                  familySyncController: sync,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await account.restore();
  await tester.pump();
  return (account: account, sync: sync);
}

void main() {
  testWidgets('غير مهيأ وضيف: إعلان صريح بلا أفعال ولا شبكة', (tester) async {
    final remote = FakeFamilyRemote()..configured = false;
    await pumpSection(tester, remote: remote, configured: false);
    expect(find.textContaining('غير مهيأة في هذا البناء'), findsOneWidget);
    expect(find.byKey(const ValueKey('family-sync-load')), findsNothing);
    expect(remote.calls, isEmpty);

    final remote2 = FakeFamilyRemote();
    await pumpSection(tester, remote: remote2, signedIn: false);
    expect(find.textContaining('سجّل الدخول أولًا'), findsOneWidget);
    expect(find.byKey(const ValueKey('family-sync-load')), findsNothing);
    expect(remote2.calls, isEmpty);
  });

  testWidgets('تحميل صريح فقط: لا شبكة عند الفتح، ثم عائلة وطفل بلا موافقة', (
    tester,
  ) async {
    final remote = FakeFamilyRemote();
    await pumpSection(tester, remote: remote);
    expect(remote.calls, isEmpty, reason: 'لا تحميل عند فتح القسم');
    await tester.tap(find.byKey(const ValueKey('family-sync-load')));
    await tester.pumpAndSettle();
    expect(find.text('عائلة النور'), findsOneWidget);
    expect(find.text('يوسف'), findsOneWidget);
    expect(
      find.textContaining('لا موافقة مشاركة: تقدم هذا الطفل لا يُرفع'),
      findsOneWidget,
    );
    // قائمة إجراءات الطفل: منح متاح، ودفع غير متاح بلا موافقة.
    await tester.ensureVisible(
      find.byKey(const ValueKey('family-sync-member-actions-child-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('family-sync-member-actions-child-1')),
    );
    await tester.pumpAndSettle();
    expect(find.text('منح موافقة مشاركة التقدم'), findsOneWidget);
    expect(find.text('تحديث الملخص المشارك'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
  });

  testWidgets('منح الموافقة: خانة إلزامية قبل تفعيل الزر، ثم دفع متاح', (
    tester,
  ) async {
    final remote = FakeFamilyRemote();
    await pumpSection(tester, remote: remote);
    await tester.tap(find.byKey(const ValueKey('family-sync-load')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('family-sync-member-actions-child-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('family-sync-member-actions-child-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('منح موافقة مشاركة التقدم'));
    await tester.pumpAndSettle();
    expect(find.text('موافقة مشاركة تقدم الطفل'), findsOneWidget);
    expect(
      find.textContaining('يُشارك فقط: عدد الآيات المحفوظة'),
      findsOneWidget,
    );
    final submit = tester.widget<FilledButton>(
      find.byKey(const ValueKey('family-sync-consent-submit')),
    );
    expect(submit.onPressed, isNull, reason: 'بلا خانة تأكيد لا منح');
    await tester.tap(find.byKey(const ValueKey('family-sync-consent-agree')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('family-sync-consent-submit')));
    await tester.pumpAndSettle();
    expect(remote.calls, contains('grantConsent'));
    expect(find.textContaining('موافقة مشاركة نشطة منذ'), findsOneWidget);
    // بعد المنح يظهر الدفع في القائمة.
    await tester.ensureVisible(
      find.byKey(const ValueKey('family-sync-member-actions-child-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('family-sync-member-actions-child-1')),
    );
    await tester.pumpAndSettle();
    expect(find.text('تحديث الملخص المشارك'), findsOneWidget);
    expect(find.text('إلغاء الموافقة وحذف الملخص'), findsOneWidget);
  });

  testWidgets('موافقة غير مفعّلة خادميًا: بانر صريح ولا منح ولا دفع', (
    tester,
  ) async {
    final remote = FakeFamilyRemote()..consentAvailable = false;
    await pumpSection(tester, remote: remote);
    await tester.tap(find.byKey(const ValueKey('family-sync-load')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('غير مفعّلة على الخادم بعد، فلا يُرفع تقدم أي طفل'),
      findsWidgets,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('family-sync-member-actions-child-1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('family-sync-member-actions-child-1')),
    );
    await tester.pumpAndSettle();
    expect(find.text('منح موافقة مشاركة التقدم'), findsNothing);
    expect(find.text('تحديث الملخص المشارك'), findsNothing);
  });

  testWidgets('إنشاء دعوة يعرض الكود مرة واحدة مع تحذير', (tester) async {
    final remote = FakeFamilyRemote();
    await pumpSection(tester, remote: remote);
    await tester.tap(find.byKey(const ValueKey('family-sync-load')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('دعوة بحساب'));
    await tester.tap(find.text('دعوة بحساب'));
    await tester.pumpAndSettle();
    expect(find.textContaining('كود أحادي الاستخدام'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('family-sync-invite-submit')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('family-sync-invite-code-shown')),
      findsOneWidget,
    );
    expect(find.textContaining('يُعرض هذا الكود مرة واحدة'), findsOneWidget);
    await tester.tap(find.text('تم'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('family-sync-invite-code-shown')),
      findsNothing,
    );
  });

  testWidgets('ملخص طفل بلا موافقة نشطة محجوب عن ولي الأمر', (tester) async {
    // صف ملخص سابق لتفعيل الموافقة: وصل في اللقطة لكن بلا منح.
    final remote = FakeFamilyRemote()..pushed = true;
    await pumpSection(tester, remote: remote);
    await tester.tap(find.byKey(const ValueKey('family-sync-load')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('محجوب حتى تفعيل موافقة مشاركة نشطة'),
      findsOneWidget,
    );
    expect(find.textContaining('محفوظ:'), findsNothing);
    // وبموافقة نشطة يظهر الملخص نفسه.
    remote.granted = true;
    await tester.tap(find.byKey(const ValueKey('family-sync-load')));
    await tester.pumpAndSettle();
    expect(find.textContaining('محفوظ:'), findsOneWidget);
    expect(
      find.textContaining('محجوب حتى تفعيل موافقة مشاركة نشطة'),
      findsNothing,
    );
  });

  testWidgets('إنجليزي: القسم مترجم بلا عربي متسرب في العناوين', (
    tester,
  ) async {
    final remote = FakeFamilyRemote();
    await pumpSection(tester, remote: remote, language: AppLanguage.en);
    expect(find.text('Server family (optional)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('family-sync-load')));
    await tester.pumpAndSettle();
    expect(find.textContaining('No sharing consent'), findsOneWidget);
  });
}
