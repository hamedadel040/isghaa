// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة طبقة العائلة/الحسابات/المزامنة (al):
/// - متحكم استعادة كلمة المرور كان يولد مع كل فتح للحوار،
///   فإغلاقه وإعادة فتحه يصفّر تهدئة إعادة الإرسال وسقف
///   الطلبات، والطلب الجديد يقتل مُتحقق PKCE للرسالة
///   السابقة. الآن يعيش بعمر قسم الحساب.
/// - سطر عمر فرد العائلة المحلية كان عربيًا ثابتًا بأرقام
///   غربية في كل اللغات؛ صار مترجمًا بأرقام لغة الواجهة.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/account_page.dart';
import 'package:muaalem_app/account_recovery.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_page.dart';
import 'package:muaalem_app/i18n.dart';

class _FakeAuthPort implements AccountAuthPort {
  @override
  bool get isConfigured => true;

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

class _FakeRecoveryPort implements AccountRecoveryPort {
  int resetRequests = 0;

  @override
  bool get isAvailable => true;

  @override
  bool get isPasswordResetAvailable => true;

  @override
  bool get isAccountDeletionAvailable => true;

  @override
  Future<void> requestPasswordReset({required String email}) async {
    resetRequests++;
  }

  @override
  Future<AccountSession> exchangePasswordResetLink(Uri link) async =>
      throw UnimplementedError();

  @override
  Future<bool> completePasswordReset({
    required AccountSession recoverySession,
    required String newPassword,
  }) async => throw UnimplementedError();

  @override
  Future<void> deleteAccount({
    required String accessToken,
    required String email,
    required String expectedUserId,
    required String password,
  }) async => throw UnimplementedError();
}

void main() {
  testWidgets('تهدئة الاستعادة تنجو من إغلاق الحوار وإعادة فتحه', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final account = AccountController(
      auth: _FakeAuthPort(),
      store: MemoryAccountSessionStore(),
    );
    addTearDown(account.dispose);
    final recovery = _FakeRecoveryPort();
    await tester.pumpWidget(
      MaterialApp(
        home: AppLanguageScope(
          language: AppLanguage.ar,
          child: LocalizedDirectionality(
            language: AppLanguage.ar,
            child: Scaffold(
              body: ListView(
                children: [
                  AccountSection(controller: account, recoveryPort: recovery),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('account-forgot-password')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('password-reset-email')),
      'user@example.com',
    );
    await tester.tap(find.byKey(const ValueKey('password-reset-submit')));
    await tester.pump();
    await tester.pump();
    expect(recovery.resetRequests, 1);
    expect(
      find.byKey(const ValueKey('password-reset-cooldown')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('password-reset-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-forgot-password')));
    await tester.pumpAndSettle();

    // لا طلب ثانٍ فوري: التهدئة ظاهرة وزر الإرسال معطّل.
    expect(
      find.byKey(const ValueKey('password-reset-cooldown')),
      findsOneWidget,
    );
    final submit = tester.widget<FilledButton>(
      find.byKey(const ValueKey('password-reset-submit')),
    );
    expect(submit.onPressed, isNull);
    expect(recovery.resetRequests, 1);

    await tester.tap(find.byKey(const ValueKey('password-reset-close')));
    await tester.pumpAndSettle();
  });

  testWidgets('عمر فرد العائلة مترجم وبأرقام لغة الواجهة', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    FamilyState state() => FamilyState(
      members: [
        FamilyMember(id: 'm1', name: 'نور', role: FamilyRole.child, age: 12),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AppLanguageScope(
          language: AppLanguage.ar,
          child: LocalizedDirectionality(
            language: AppLanguage.ar,
            child: FamilyPage(store: MemoryFamilyStore(state())),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('١٢ سنة'), findsOneWidget);
    expect(find.textContaining('12 سنة'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: AppLanguageScope(
          language: AppLanguage.en,
          child: LocalizedDirectionality(
            language: AppLanguage.en,
            child: FamilyPage(store: MemoryFamilyStore(state())),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('12 years old'), findsOneWidget);
    expect(find.textContaining('سنة'), findsNothing);
  });
}
