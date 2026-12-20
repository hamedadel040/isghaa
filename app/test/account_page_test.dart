// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات واجهة الحساب الاختياري — متحكم بمنفذ وهمي، لا شبكة
/// ولا مخزن منصة. الضيف كامل في كل حالة، والحساب لا يحجب شيئًا.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/account_page.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_page.dart';
import 'package:muaalem_app/i18n.dart';

class FakeAuthPort implements AccountAuthPort {
  FakeAuthPort({this.configured = true});

  bool configured;
  SignUpOutcome? signUpOutcome;
  AccountSession? signInSession;
  AccountAuthException? signInError;
  int signOutCalls = 0;
  Completer<void>? refreshGate;

  @override
  bool get isConfigured => configured;

  @override
  Future<SignUpOutcome> signUp({
    required String email,
    required String password,
  }) async => signUpOutcome!;

  @override
  Future<AccountSession> signIn({
    required String email,
    required String password,
  }) async {
    if (signInError != null) throw signInError!;
    return signInSession!;
  }

  @override
  Future<AccountSession> refresh(String refreshToken) async {
    final gate = refreshGate;
    if (gate != null) await gate.future;
    return signInSession!;
  }

  @override
  Future<void> signOut(String accessToken) async => signOutCalls++;
}

AccountSession session() => AccountSession(
  user: const AccountUser(id: 'u1', email: 'user@example.com'),
  accessToken: 'access-1',
  refreshToken: 'refresh-1',
  expiresAt: DateTime.now().add(const Duration(hours: 1)),
);

Future<AccountController> pumpSection(
  WidgetTester tester, {
  required FakeAuthPort auth,
  MemoryAccountSessionStore? store,
  AppLanguage language = AppLanguage.ar,
}) async {
  final controller = AccountController(
    auth: auth,
    store: store ?? MemoryAccountSessionStore(),
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: AppLanguageScope(
        language: language,
        child: LocalizedDirectionality(
          language: language,
          child: Scaffold(
            body: ListView(children: [AccountSection(controller: controller)]),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return controller;
}

void main() {
  testWidgets('غير مهيأ: رسالة صريحة بلا نموذج، والضيف كامل', (tester) async {
    await pumpSection(tester, auth: FakeAuthPort(configured: false));
    expect(find.textContaining('غير مهيأ في هذا البناء'), findsWidgets);
    expect(find.textContaining('استخدامك كضيف كامل'), findsWidgets);
    expect(find.byKey(const ValueKey('account-email')), findsNothing);
    expect(find.byKey(const ValueKey('account-submit')), findsNothing);
  });

  testWidgets('ضيف مهيأ: نموذج دخول/إنشاء وحدود صريحة', (tester) async {
    await pumpSection(tester, auth: FakeAuthPort());
    expect(find.byKey(const ValueKey('account-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('account-password')), findsOneWidget);
    expect(find.text('تسجيل الدخول'), findsWidgets);
    expect(find.text('إنشاء حساب'), findsOneWidget);
    expect(find.textContaining('مزامنة التقدم بزر صريح فقط'), findsOneWidget);
    // قسم المزامنة حاضر للضيف بحالة غير مسجّل وزر معطّل، بلا شبكة.
    expect(find.byKey(const ValueKey('progress-sync-section')), findsOneWidget);
    expect(find.textContaining('غير مسجّل الدخول'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('progress-sync-button')),
          )
          .onPressed,
      isNull,
    );
    // الاستعادة والحذف مبنيّان لكن غير مفعّلين في هذا البناء:
    // إعلان صريح، لا ادعاء إرسال بريد أو حذف حساب.
    expect(find.textContaining('غير مفعّلين في هذا البناء'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('account-forgot-password')),
      findsOneWidget,
    );
  });

  testWidgets('دخول ناجح: يظهر البريد وزر الخروج، وكلمة المرور تُمسح', (
    tester,
  ) async {
    final auth = FakeAuthPort()..signInSession = session();
    final store = MemoryAccountSessionStore();
    await pumpSection(tester, auth: auth, store: store);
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
    expect(
      find.textContaining('أنت مسجّل الدخول بـuser@example.com'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('account-sign-out')), findsOneWidget);
    expect(store.current, isNotNull);
    // لا توكنات في الواجهة أبدًا.
    expect(find.textContaining('access-1'), findsNothing);
    expect(find.textContaining('refresh-1'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('account-sign-out')));
    await tester.pumpAndSettle();
    expect(auth.signOutCalls, 1);
    expect(store.current, isNull);
    expect(find.byKey(const ValueKey('account-email')), findsOneWidget);
  });

  testWidgets('دخول فاشل: خطأ عربي مصنّف ويبقى ضيفًا', (tester) async {
    final auth = FakeAuthPort()
      ..signInError = const AccountAuthException(
        AccountErrorKind.invalidCredentials,
      );
    await pumpSection(tester, auth: auth);
    await tester.enterText(
      find.byKey(const ValueKey('account-email')),
      'user@example.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey('account-password')),
      'wrong-password',
    );
    await tester.tap(find.byKey(const ValueKey('account-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('account-error')), findsOneWidget);
    expect(find.text('البريد أو كلمة المرور غير صحيحة.'), findsOneWidget);
    expect(find.byKey(const ValueKey('account-email')), findsOneWidget);
  });

  testWidgets('إنشاء حساب بانتظار تأكيد البريد: حالة صريحة بلا دخول مدّعى', (
    tester,
  ) async {
    final auth = FakeAuthPort()
      ..signUpOutcome = const SignUpNeedsEmailConfirmation('new@example.com');
    await pumpSection(tester, auth: auth);
    await tester.tap(find.text('إنشاء حساب'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('account-email')),
      'new@example.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey('account-password')),
      'password123',
    );
    await tester.tap(find.byKey(const ValueKey('account-submit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('أُنشئ حسابك'), findsOneWidget);
    // البريد في إشعار التأكيد وفي حقل الإدخال معًا.
    expect(find.textContaining('new@example.com'), findsWidgets);
    expect(find.byKey(const ValueKey('account-sign-out')), findsNothing);
  });

  testWidgets('إنجليزي LTR: العنوان والخطأ بالإنجليزية', (tester) async {
    final auth = FakeAuthPort()
      ..signInError = const AccountAuthException(
        AccountErrorKind.emailNotConfirmed,
      );
    await pumpSection(tester, auth: auth, language: AppLanguage.en);
    expect(find.text('Optional account'), findsOneWidget);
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
    expect(
      find.textContaining('Your email is not confirmed yet'),
      findsOneWidget,
    );
  });

  testWidgets('صفحة العائلة: قسم الحساب فوقها والعائلة تعمل ضيفًا', (
    tester,
  ) async {
    final controller = AccountController(
      auth: FakeAuthPort(configured: false),
      store: MemoryAccountSessionStore(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: FamilyPage(
          store: MemoryFamilyStore(),
          accountController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('account-section')), findsOneWidget);
    expect(find.textContaining('غير مهيأ في هذا البناء'), findsWidgets);
    // لوحة العائلة المحلية ظاهرة وتعمل بلا حساب (تحت بطاقة
    // الحساب والمزامنة، فيُمرَّر إليها في القائمة الكسولة).
    await tester.scrollUntilVisible(find.textContaining('لوحة ولي الأمر'), 300);
    expect(find.textContaining('لوحة ولي الأمر'), findsOneWidget);
  });

  testWidgets('تحديث جلسة جارٍ: لوحة المسجّل تبقى لا نموذج دخول', (
    tester,
  ) async {
    final expired = AccountSession(
      user: const AccountUser(id: 'u1', email: 'user@example.com'),
      accessToken: 'access-old',
      refreshToken: 'refresh-old',
      expiresAt: DateTime.now().subtract(const Duration(hours: 1)),
    );
    final auth = FakeAuthPort()
      ..signInSession = session()
      ..refreshGate = Completer<void>();
    final controller = await pumpSection(
      tester,
      auth: auth,
      store: MemoryAccountSessionStore(expired),
    );
    await tester.pump();
    // الاستعادة تحدّث الجلسة المنتهية الآن (بوابة مغلقة).
    expect(controller.isBusy, isTrue);
    expect(find.byKey(const ValueKey('account-email')), findsNothing);
    expect(find.byKey(const ValueKey('account-sign-out')), findsOneWidget);
    auth.refreshGate!.complete();
    await tester.pump();
    await tester.pump();
    expect(controller.isSignedIn, isTrue);
    expect(find.byKey(const ValueKey('account-email')), findsNothing);
  });
}

/// مخزن عائلة ذاكرة للاختبار (نفس عقد FamilyStore).
class MemoryFamilyStore implements FamilyStore {
  FamilyState _state = FamilyState();

  @override
  Future<FamilyState> load() async => _state;

  @override
  Future<void> save(FamilyState state) async => _state = state;
}
