// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات استعادة كلمة المرور وحذف الحساب — منفذ وهمي وساعة
/// وهمية فقط: لا شبكة، لا بريد فعلي، لا حذف خادمي فعلي.
/// الضيف/المحلي كامل في كل حالة، وفشل الحذف لا يمسّ شيئًا محليًا.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/account_page.dart';
import 'package:muaalem_app/account_recovery.dart';
import 'package:muaalem_app/i18n.dart';

class FakeRecoveryPort implements AccountRecoveryPort {
  FakeRecoveryPort({this.available = true});

  bool available;
  final List<String> resetEmails = [];
  final List<String> deletePasswords = [];
  AccountRecoveryException? resetError;
  Object? resetThrow;
  AccountRecoveryException? deleteError;
  Completer<void>? deleteGate;

  @override
  bool get isAvailable => available;

  @override
  bool get isPasswordResetAvailable => available;

  @override
  bool get isAccountDeletionAvailable => available;

  @override
  Future<AccountSession> exchangePasswordResetLink(Uri link) async =>
      AccountSession(
        user: const AccountUser(id: 'u1', email: 'user@example.com'),
        accessToken: 'recovery-access',
        refreshToken: 'recovery-refresh',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      );

  @override
  Future<bool> completePasswordReset({
    required AccountSession recoverySession,
    required String newPassword,
  }) async => true;

  @override
  Future<void> requestPasswordReset({required String email}) async {
    resetEmails.add(email);
    if (resetThrow != null) throw resetThrow!;
    if (resetError != null) throw resetError!;
  }

  @override
  Future<void> deleteAccount({
    required String accessToken,
    required String email,
    required String expectedUserId,
    required String password,
  }) async {
    deletePasswords.add(password);
    if (deleteGate != null) await deleteGate!.future;
    if (deleteError != null) throw deleteError!;
    if (password != 'correct-password') {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.wrongPassword,
      );
    }
  }
}

class FakeAuthPort implements AccountAuthPort {
  @override
  bool get isConfigured => true;

  @override
  Future<SignUpOutcome> signUp({
    required String email,
    required String password,
  }) async => const SignUpNeedsEmailConfirmation('user@example.com');

  @override
  Future<AccountSession> signIn({
    required String email,
    required String password,
  }) async => AccountSession(
    user: const AccountUser(id: 'u1', email: 'user@example.com'),
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    expiresAt: DateTime.now().add(const Duration(hours: 1)),
  );

  @override
  Future<AccountSession> refresh(String refreshToken) =>
      signIn(email: '', password: '');

  @override
  Future<void> signOut(String accessToken) async {}
}

void main() {
  group('منطق استعادة كلمة المرور', () {
    test('غير مفعّل: لا استدعاء منفذ ولا ادعاء إرسال', () async {
      final port = FakeRecoveryPort(available: false);
      final c = PasswordResetController(port: port);
      addTearDown(c.dispose);
      expect(await c.requestReset('user@example.com'), isFalse);
      expect(port.resetEmails, isEmpty);
      expect(c.error?.kind, AccountRecoveryErrorKind.unavailable);
      // المنفذ الإنتاجي نفسه يرفض صراحةً.
      const prod = UnavailableAccountRecoveryPort();
      expect(prod.isAvailable, isFalse);
      await expectLater(
        prod.requestPasswordReset(email: 'user@example.com'),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.unavailable,
          ),
        ),
      );
      await expectLater(
        prod.deleteAccount(
          accessToken: 't',
          email: 'user@example.com',
          expectedUserId: 'u1',
          password: 'p',
        ),
        throwsA(isA<AccountRecoveryException>()),
      );
    });

    test('بريد غير صالح الشكل: رفض محلي بلا منفذ', () async {
      final port = FakeRecoveryPort();
      final c = PasswordResetController(port: port);
      addTearDown(c.dispose);
      for (final bad in ['', 'x', 'a@b', 'a b@c.d', '@c.d']) {
        expect(await c.requestReset(bad), isFalse, reason: bad);
        expect(c.error?.kind, AccountRecoveryErrorKind.invalidEmail);
      }
      expect(port.resetEmails, isEmpty);
    });

    test('نجاح محايد + انتظار + سقف نافذة + انتهاء النافذة', () async {
      var now = DateTime(2026, 12, 19, 12);
      final port = FakeRecoveryPort();
      final c = PasswordResetController(port: port, clock: () => now);
      addTearDown(c.dispose);

      expect(await c.requestReset('user@example.com'), isTrue);
      expect(c.status, PasswordResetStatus.sentNotice);
      expect(c.acceptedInWindow, 1);

      // إعادة فورية ممنوعة حتى ببريد مختلف (لا تصفير بتغييره).
      expect(await c.requestReset('other@example.com'), isFalse);
      expect(c.error?.kind, AccountRecoveryErrorKind.cooldown);
      expect(c.error?.cooldownSeconds, 60);
      expect(port.resetEmails, ['user@example.com']);
      expect(c.canRequest, isFalse);

      now = now.add(const Duration(seconds: 61));
      expect(c.canRequest, isTrue);
      expect(await c.requestReset('user@example.com'), isTrue);
      now = now.add(const Duration(seconds: 61));
      expect(await c.requestReset('user@example.com'), isTrue);
      expect(c.acceptedInWindow, 3);

      // السقف: بعد الانتظار القصير ما زال محظورًا حتى نهاية النافذة.
      now = now.add(const Duration(seconds: 61));
      expect(await c.requestReset('user@example.com'), isFalse);
      expect(c.error?.kind, AccountRecoveryErrorKind.cooldown);
      expect(port.resetEmails.length, 3);

      now = now.add(kPasswordResetWindow);
      c.refresh();
      expect(c.acceptedInWindow, 0);
      expect(await c.requestReset('user@example.com'), isTrue);
    });

    test(
      'فشل شبكة لا يبدأ انتظارًا ولا يستهلك السقف؛ حد المعدل يبدأه',
      () async {
        var now = DateTime(2026, 12, 19, 12);
        final port = FakeRecoveryPort()
          ..resetError = const AccountRecoveryException(
            AccountRecoveryErrorKind.network,
          );
        final c = PasswordResetController(port: port, clock: () => now);
        addTearDown(c.dispose);
        expect(await c.requestReset('user@example.com'), isFalse);
        expect(c.acceptedInWindow, 0);
        expect(c.canRequest, isTrue);

        port.resetError = const AccountRecoveryException(
          AccountRecoveryErrorKind.rateLimited,
        );
        expect(await c.requestReset('user@example.com'), isFalse);
        expect(c.canRequest, isFalse);
        now = now.add(const Duration(seconds: 61));
        port.resetError = null;
        expect(await c.requestReset('user@example.com'), isTrue);
      },
    );

    test('استثناء غير مصنّف يصبح خطأ خادم عام بلا تفاصيل', () async {
      final port = FakeRecoveryPort()..resetThrow = StateError('boom-secret');
      final c = PasswordResetController(port: port);
      addTearDown(c.dispose);
      expect(await c.requestReset('user@example.com'), isFalse);
      expect(c.error?.kind, AccountRecoveryErrorKind.server);
      expect(
        c.error!.messageFor(AppLanguage.ar),
        isNot(contains('boom-secret')),
      );
    });
  });

  group('منطق حذف الحساب', () {
    AccountDeletionController deletion(
      FakeRecoveryPort port, {
      String? email = 'user@example.com',
      String? token = 'access-1',
      String? userId = 'u1',
      Future<void> Function()? onDeleted,
    }) {
      final c = AccountDeletionController(
        port: port,
        accountEmail: () => email,
        accessToken: () => token,
        accountUserId: () => userId,
        onDeleted: onDeleted ?? () async {},
      );
      addTearDown(c.dispose);
      return c;
    }

    test('غير مفعّل: لا حذف ولا انتقال لخطوة التأكيد', () async {
      final port = FakeRecoveryPort(available: false);
      final c = deletion(port);
      c.proceedToConfirmation();
      expect(c.step, AccountDeletionStep.explanation);
      expect(await c.deleteAccount('correct-password'), isFalse);
      expect(port.deletePasswords, isEmpty);
      expect(c.error?.kind, AccountRecoveryErrorKind.unavailable);
    });

    test('تأكيد ناقص (إقرار/بريد/كلمة مرور) لا يصل المنفذ', () async {
      final port = FakeRecoveryPort();
      var cleared = 0;
      final c = deletion(port, onDeleted: () async => cleared++);
      c.proceedToConfirmation();
      expect(await c.deleteAccount('correct-password'), isFalse);
      c.setAcknowledged(true);
      c.setTypedEmail('wrong@example.com');
      expect(await c.deleteAccount('correct-password'), isFalse);
      c.setTypedEmail(' User@Example.com ');
      expect(c.typedEmailMatches, isTrue);
      expect(await c.deleteAccount(''), isFalse);
      expect(c.error?.kind, AccountRecoveryErrorKind.incompleteConfirmation);
      expect(port.deletePasswords, isEmpty);
      expect(cleared, 0);
    });

    test('كلمة مرور خاطئة: فشل صريح، لا مسح محلي، إعادة محاولة تنجح', () async {
      final port = FakeRecoveryPort();
      var cleared = 0;
      final c = deletion(port, onDeleted: () async => cleared++);
      c.proceedToConfirmation();
      c.setAcknowledged(true);
      c.setTypedEmail('user@example.com');
      expect(await c.deleteAccount('wrong'), isFalse);
      expect(c.step, AccountDeletionStep.failed);
      expect(c.error?.kind, AccountRecoveryErrorKind.wrongPassword);
      expect(cleared, 0);
      expect(await c.deleteAccount('correct-password'), isTrue);
      expect(c.step, AccountDeletionStep.deleted);
      expect(cleared, 1);
      expect(c.acknowledged, isFalse);
      // لا حذف ثانٍ بعد الاكتمال.
      expect(await c.deleteAccount('correct-password'), isFalse);
      expect(port.deletePasswords.length, 2);
    });

    test('فشل شبكة/خادم يبقي كل شيء قابلًا لإعادة المحاولة', () async {
      final port = FakeRecoveryPort()
        ..deleteError = const AccountRecoveryException(
          AccountRecoveryErrorKind.network,
        );
      var cleared = 0;
      final c = deletion(port, onDeleted: () async => cleared++);
      c.proceedToConfirmation();
      c.setAcknowledged(true);
      c.setTypedEmail('user@example.com');
      expect(await c.deleteAccount('correct-password'), isFalse);
      expect(c.step, AccountDeletionStep.failed);
      expect(cleared, 0);
      port.deleteError = null;
      expect(await c.deleteAccount('correct-password'), isTrue);
      expect(cleared, 1);
    });

    test('بلا جلسة: انتهاء جلسة بلا استدعاء منفذ', () async {
      final port = FakeRecoveryPort();
      final c = deletion(port, token: null);
      c.proceedToConfirmation();
      c.setAcknowledged(true);
      c.setTypedEmail('user@example.com');
      expect(await c.deleteAccount('correct-password'), isFalse);
      expect(c.error?.kind, AccountRecoveryErrorKind.sessionExpired);
      expect(port.deletePasswords, isEmpty);
    });

    test('ضغطة مزدوجة أثناء الحذف لا تطلق حذفين', () async {
      final port = FakeRecoveryPort()..deleteGate = Completer<void>();
      final c = deletion(port);
      c.proceedToConfirmation();
      c.setAcknowledged(true);
      c.setTypedEmail('user@example.com');
      final first = c.deleteAccount('correct-password');
      expect(c.isDeleting, isTrue);
      expect(await c.deleteAccount('correct-password'), isFalse);
      port.deleteGate!.complete();
      expect(await first, isTrue);
      expect(port.deletePasswords.length, 1);
    });

    test('نجاح خادمي مع تعثر المسح المحلي يُعلن ولا يُخفى', () async {
      final port = FakeRecoveryPort();
      final c = deletion(
        port,
        onDeleted: () async => throw StateError('store down'),
      );
      c.proceedToConfirmation();
      c.setAcknowledged(true);
      c.setTypedEmail('user@example.com');
      expect(await c.deleteAccount('correct-password'), isTrue);
      expect(c.step, AccountDeletionStep.deleted);
      expect(c.localClearFailed, isTrue);
    });
  });

  test('رسائل الأخطاء عربي/إنجليزي/إندونيسي بلا عربية في الترجمة', () {
    final arabic = RegExp(r'[\u0600-\u06FF]');
    for (final kind in AccountRecoveryErrorKind.values) {
      final e = AccountRecoveryException(kind, cooldownSeconds: 42);
      expect(e.messageFor(AppLanguage.ar), isNotEmpty, reason: kind.name);
      expect(
        arabic.hasMatch(e.messageFor(AppLanguage.en)),
        isFalse,
        reason: 'en ${kind.name}',
      );
      expect(
        arabic.hasMatch(e.messageFor(AppLanguage.id)),
        isFalse,
        reason: 'id ${kind.name}',
      );
    }
    expect(
      const AccountRecoveryException(
        AccountRecoveryErrorKind.cooldown,
        cooldownSeconds: 42,
      ).messageFor(AppLanguage.en),
      contains('42'),
    );
  });

  group('واجهة الاستعادة والحذف', () {
    Future<MemoryAccountSessionStore> pumpSection(
      WidgetTester tester, {
      AccountRecoveryPort? recoveryPort,
      AppLanguage language = AppLanguage.ar,
      VoidCallback? onExportBackup,
    }) async {
      final store = MemoryAccountSessionStore();
      final controller = AccountController(auth: FakeAuthPort(), store: store);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          // كالإنتاج (main.dart): النطاق يلفّ Navigator كله فتصل
          // اللغة للحوارات أيضًا، لا لصفحة home وحدها.
          builder: (context, child) => AppLanguageScope(
            language: language,
            child: LocalizedDirectionality(language: language, child: child!),
          ),
          home: Scaffold(
            body: ListView(
              children: [
                AccountSection(
                  controller: controller,
                  recoveryPort: recoveryPort,
                  onExportBackup: onExportBackup,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      return store;
    }

    Future<void> signIn(WidgetTester tester) async {
      await tester.enterText(
        find.byKey(const ValueKey('account-email')),
        'user@example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('account-password')),
        'password123',
      );
      await tester.tap(find.byKey(const ValueKey('account-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('account-delete-open')), findsOneWidget);
    }

    testWidgets('غير مفعّل: حوار الاستعادة يعلن ولا يعرض نموذج إرسال', (
      tester,
    ) async {
      await pumpSection(tester);
      await tester.tap(find.byKey(const ValueKey('account-forgot-password')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('password-reset-unavailable')),
        findsOneWidget,
      );
      expect(find.textContaining('لم يُرسل بريد'), findsOneWidget);
      expect(find.byKey(const ValueKey('password-reset-email')), findsNothing);
      expect(find.byKey(const ValueKey('password-reset-submit')), findsNothing);
    });

    testWidgets('استعادة وهمية: إشعار محايد وعدّ انتظار وإعادة معطلة', (
      tester,
    ) async {
      final port = FakeRecoveryPort();
      await pumpSection(tester, recoveryPort: port);
      await tester.enterText(
        find.byKey(const ValueKey('account-email')),
        'user@example.com',
      );
      await tester.tap(find.byKey(const ValueKey('account-forgot-password')));
      await tester.pumpAndSettle();
      // البريد مملوء مسبقًا من نموذج الدخول.
      expect(find.text('user@example.com'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('password-reset-submit')));
      // لا pumpAndSettle هنا: مؤقّت العدّ التنازلي الحقيقي (60
      // ثانية) سينتهي بزمن الاختبار الوهمي ويُفعّل إعادة الإرسال.
      await tester.pump();
      await tester.pump();
      expect(port.resetEmails, ['user@example.com']);
      expect(find.byKey(const ValueKey('password-reset-sent')), findsOneWidget);
      expect(find.textContaining('إن كان لهذا البريد حساب'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('password-reset-cooldown')),
        findsOneWidget,
      );
      final resend = tester.widget<FilledButton>(
        find.byKey(const ValueKey('password-reset-submit')),
      );
      expect(resend.onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('password-reset-close')));
      await tester.pumpAndSettle();
    });

    testWidgets('استعادة ببريد غير صالح: خطأ واضح بلا استدعاء منفذ', (
      tester,
    ) async {
      final port = FakeRecoveryPort();
      await pumpSection(tester, recoveryPort: port);
      await tester.tap(find.byKey(const ValueKey('account-forgot-password')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('password-reset-email')),
        'not-an-email',
      );
      await tester.tap(find.byKey(const ValueKey('password-reset-submit')));
      await tester.pumpAndSettle();
      expect(find.text('أدخل بريدًا إلكترونيًا صحيحًا.'), findsOneWidget);
      expect(port.resetEmails, isEmpty);
    });

    testWidgets('حذف غير مفعّل: شرح خادمي/محلي/أطفال بلا زر متابعة', (
      tester,
    ) async {
      await pumpSection(tester);
      await signIn(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('account-delete-open')),
      );
      await tester.tap(find.byKey(const ValueKey('account-delete-open')));
      await tester.pumpAndSettle();
      expect(find.textContaining('يُحذف خادميًا نهائيًا'), findsOneWidget);
      expect(find.textContaining('يبقى على هذا الجهاز'), findsOneWidget);
      expect(find.textContaining('بلا حسابات أطفال'), findsOneWidget);
      expect(find.textContaining('نسخة احتياطية محلية مشفرة'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('account-delete-unavailable')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('account-delete-continue')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('account-delete-cancel')));
      await tester.pumpAndSettle();
    });

    testWidgets('حذف وهمي كامل: تأكيد متعدد، فشل لا يمسّ، نجاح يمسح الجلسة', (
      tester,
    ) async {
      final port = FakeRecoveryPort();
      final store = await pumpSection(tester, recoveryPort: port);
      await signIn(tester);
      expect(store.current, isNotNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('account-delete-open')),
      );
      await tester.tap(find.byKey(const ValueKey('account-delete-open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('account-delete-continue')));
      await tester.pumpAndSettle();

      // زر الحذف معطّل حتى يكتمل التأكيد كله.
      FilledButton confirm() => tester.widget<FilledButton>(
        find.byKey(const ValueKey('account-delete-confirm')),
      );
      expect(confirm().onPressed, isNull);
      await tester.enterText(
        find.byKey(const ValueKey('account-delete-email')),
        'user@example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('account-delete-password')),
        'wrong',
      );
      await tester.pump();
      expect(confirm().onPressed, isNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('account-delete-acknowledge')),
      );
      await tester.tap(
        find.byKey(const ValueKey('account-delete-acknowledge')),
      );
      await tester.pumpAndSettle();
      expect(confirm().onPressed, isNotNull);

      // كلمة مرور خاطئة: فشل صريح والجلسة المحلية كما هي.
      await tester.tap(find.byKey(const ValueKey('account-delete-confirm')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('account-delete-failed')),
        findsOneWidget,
      );
      expect(find.textContaining('فلم نكمل الحذف'), findsOneWidget);
      expect(store.current, isNotNull);

      // إعادة محاولة صحيحة: حذف ومسح جلسة وإشعار في القسم.
      await tester.enterText(
        find.byKey(const ValueKey('account-delete-password')),
        'correct-password',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('account-delete-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('account-delete-done')), findsOneWidget);
      expect(store.current, isNull);
      await tester.tap(find.byKey(const ValueKey('account-delete-close')));
      await tester.pumpAndSettle();
      expect(find.textContaining('حُذف حسابك'), findsOneWidget);
      expect(find.byKey(const ValueKey('account-email')), findsOneWidget);
      expect(port.deletePasswords, ['wrong', 'correct-password']);
    });

    testWidgets('خيار النسخة قبل الحذف يستدعي الآلية القائمة المربوطة', (
      tester,
    ) async {
      var exported = 0;
      await pumpSection(
        tester,
        recoveryPort: FakeRecoveryPort(),
        onExportBackup: () => exported++,
      );
      await signIn(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('account-delete-open')),
      );
      await tester.tap(find.byKey(const ValueKey('account-delete-open')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('account-delete-export-first')),
      );
      await tester.tap(
        find.byKey(const ValueKey('account-delete-export-first')),
      );
      await tester.pumpAndSettle();
      expect(exported, 1);
      expect(find.byKey(const ValueKey('account-delete-dialog')), findsNothing);
    });

    testWidgets('إنجليزي وإندونيسي: عناوين التدفقين مترجمة', (tester) async {
      await pumpSection(
        tester,
        recoveryPort: FakeRecoveryPort(),
        language: AppLanguage.en,
      );
      await tester.tap(find.byKey(const ValueKey('account-forgot-password')));
      await tester.pumpAndSettle();
      expect(find.text('Recover password'), findsOneWidget);
      expect(find.textContaining('will not confirm'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('password-reset-close')));
      await tester.pumpAndSettle();

      await pumpSection(
        tester,
        recoveryPort: FakeRecoveryPort(),
        language: AppLanguage.id,
      );
      await tester.tap(find.byKey(const ValueKey('account-forgot-password')));
      await tester.pumpAndSettle();
      expect(find.text('Pulihkan kata sandi'), findsOneWidget);
    });
  });
}
