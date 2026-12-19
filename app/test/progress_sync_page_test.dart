// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات واجهة مزامنة التقدم — وهمية بالكامل: حساب بمنفذ
/// وهمي وخادم مزامنة ذاكرة، لا شبكة ولا Supabase حي ولا أسرار
/// حقيقية. الزر صريح فقط: فتح القسم والدخول لا يزامنان شيئًا.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/account_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/progress_sync.dart';
import 'package:muaalem_app/progress_sync_page.dart';

class FakeAuthPort implements AccountAuthPort {
  FakeAuthPort({this.configured = true});

  bool configured;
  AccountSession? signInSession;
  int signOutCalls = 0;

  @override
  bool get isConfigured => configured;

  @override
  Future<SignUpOutcome> signUp({
    required String email,
    required String password,
  }) async => SignUpSignedIn(signInSession!);

  @override
  Future<AccountSession> signIn({
    required String email,
    required String password,
  }) async => signInSession!;

  @override
  Future<AccountSession> refresh(String refreshToken) async => signInSession!;

  @override
  Future<void> signOut(String accessToken) async => signOutCalls++;
}

AccountSession sessionFor(String id) => AccountSession(
  user: AccountUser(id: id, email: '$id@example.com'),
  accessToken: 'access-secret-$id',
  refreshToken: 'refresh-secret-$id',
  expiresAt: DateTime.now().add(const Duration(hours: 1)),
);

class FakeRemote implements ProgressSyncRemote {
  bool configured = true;
  int fetchCount = 0;
  int pushCount = 0;
  ProgressSyncException? fetchFailure;
  Completer<void>? fetchGate;
  RemoteProgress remote = RemoteProgress.empty;

  @override
  bool get isConfigured => configured;

  @override
  Future<RemoteProgress> fetch(ProgressSyncCredentials credentials) async {
    fetchCount++;
    final gate = fetchGate;
    if (gate != null) await gate.future;
    final failure = fetchFailure;
    if (failure != null) throw failure;
    return remote;
  }

  @override
  Future<void> push(
    ProgressSyncCredentials credentials,
    ProgressPush push,
  ) async {
    pushCount++;
  }
}

class MemoryLocalPort implements LocalProgressPort {
  MemoryLocalPort(this.state);

  LocalState state;

  @override
  Future<LocalState> load() async =>
      ProgressSnapshot.fromLocalState(state).toLocalState();

  @override
  Future<void> save(LocalState next) async =>
      state = ProgressSnapshot.fromLocalState(next).toLocalState();
}

/// جهاز وهمي واحد: حساب + محرك مزامنة بساعة ثابتة واعتماديات
/// من جلسة الحساب الحي نفسه كما في الإنتاج.
class Harness {
  Harness({bool accountConfigured = true, LocalState? local, DateTime? now})
    : auth = FakeAuthPort(configured: accountConfigured),
      localPort = MemoryLocalPort(local ?? LocalState()),
      now = now ?? DateTime.utc(2026, 12, 19, 12, 30);

  final FakeAuthPort auth;
  final remote = FakeRemote();
  final MemoryLocalPort localPort;
  final stateStore = MemoryProgressSyncStateStore();
  final DateTime now;
  final sessionStore = MemoryAccountSessionStore();

  late final account = AccountController(auth: auth, store: sessionStore);
  late final sync = ProgressSyncController(
    ProgressSyncEngine(
      remote: remote,
      local: localPort,
      stateStore: stateStore,
      credentialsProvider: () async {
        final session = await account.validSession();
        if (session == null) return null;
        return ProgressSyncCredentials(
          userId: session.user.id,
          accessToken: session.accessToken,
        );
      },
      clock: () => now,
    ),
  );

  Future<void> signInAs(String id) async {
    auth.signInSession = sessionFor(id);
    await account.signIn(email: '$id@example.com', password: 'password123');
  }

  void dispose() {
    sync.dispose();
    account.dispose();
  }
}

Future<void> pumpSection(
  WidgetTester tester,
  Harness h, {
  AppLanguage language = AppLanguage.ar,
  bool accountSection = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AppLanguageScope(
        language: language,
        child: LocalizedDirectionality(
          language: language,
          child: Scaffold(
            body: ListView(
              children: [
                if (accountSection)
                  AccountSection(controller: h.account, syncController: h.sync)
                else
                  ProgressSyncSection(
                    accountController: h.account,
                    syncController: h.sync,
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

bool buttonEnabled(WidgetTester tester) =>
    tester
        .widget<FilledButton>(
          find.byKey(const ValueKey('progress-sync-button')),
        )
        .onPressed !=
    null;

void main() {
  testWidgets('ضيف: غير مسجّل والزر معطّل ولا مزامنة عند الفتح', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.account.restore();
    await pumpSection(tester, h);
    expect(find.textContaining('غير مسجّل الدخول'), findsOneWidget);
    expect(find.textContaining('استخدامك كضيف كامل'), findsOneWidget);
    expect(find.textContaining('لا تُزامَن العائلة'), findsOneWidget);
    expect(buttonEnabled(tester), isFalse);
    expect(h.remote.fetchCount, 0);
    expect(h.remote.pushCount, 0);
  });

  testWidgets('غير مهيأ: رسالة صريحة والزر معطّل ولا شبكة', (tester) async {
    final h = Harness(accountConfigured: false);
    addTearDown(h.dispose);
    await pumpSection(tester, h);
    expect(find.textContaining('غير مهيأة في هذا البناء'), findsOneWidget);
    expect(buttonEnabled(tester), isFalse);
    expect(h.remote.fetchCount, 0);
  });

  testWidgets('مسجّل: جاهز بلا مزامنة تلقائية، ثم جارٍ ثم نجاح بوقت وعدّات', (
    tester,
  ) async {
    final h = Harness(
      local: LocalState(
        memorized: {const AyahPosition(surah: 2, ayah: 255)},
        bookmarks: {const AyahPosition(surah: 36, ayah: 1)},
      ),
    );
    addTearDown(h.dispose);
    await h.signInAs('user-1');
    await pumpSection(tester, h);
    // الفتح والدخول لا يزامنان.
    expect(find.textContaining('جاهز للمزامنة'), findsOneWidget);
    expect(find.textContaining('لا مزامنة تلقائية'), findsOneWidget);
    expect(buttonEnabled(tester), isTrue);
    expect(h.remote.fetchCount, 0);

    h.remote.fetchGate = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('progress-sync-button')));
    await tester.pump();
    expect(find.textContaining('جارٍ مزامنة تقدمك'), findsOneWidget);
    expect(buttonEnabled(tester), isFalse);
    expect(h.remote.fetchCount, 1);

    h.remote.fetchGate!.complete();
    h.remote.fetchGate = null;
    await tester.pumpAndSettle();
    expect(find.textContaining('نجحت المزامنة في'), findsOneWidget);
    expect(
      find.textContaining('رُفعت 2 علامة ونُزّلت 0 علامة'),
      findsOneWidget,
    );
    expect(find.text('مزامنة التقدم مجددًا'), findsOneWidget);
    expect(buttonEnabled(tester), isTrue);
    // لا أسرار ولا بريد في قسم المزامنة.
    expect(find.textContaining('access-secret'), findsNothing);
    expect(find.textContaining('refresh-secret'), findsNothing);
    expect(find.textContaining('user-1@example.com'), findsNothing);
  });

  testWidgets('فشل شبكة: رسالة آمنة والمحلي كما هو وإعادة تنجح', (
    tester,
  ) async {
    final local = LocalState(
      memorized: {const AyahPosition(surah: 1, ayah: 1)},
    );
    final h = Harness(local: local);
    addTearDown(h.dispose);
    await h.signInAs('user-1');
    h.remote.fetchFailure = const ProgressSyncException(
      ProgressSyncErrorKind.network,
    );
    await pumpSection(tester, h);
    await tester.tap(find.byKey(const ValueKey('progress-sync-button')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('تعذّر الوصول إلى خادم المزامنة'),
      findsOneWidget,
    );
    expect(find.textContaining('تقدمك المحلي كما هو'), findsOneWidget);
    expect(find.text('إعادة المحاولة'), findsOneWidget);
    expect(buttonEnabled(tester), isTrue);
    expect(h.localPort.state.memorized, local.memorized);
    expect(await h.stateStore.load(), isA<ProgressSyncStateAbsent>());

    h.remote.fetchFailure = null;
    await tester.tap(find.byKey(const ValueKey('progress-sync-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('نجحت المزامنة في'), findsOneWidget);
    expect(h.remote.fetchCount, 2);
  });

  testWidgets('آخر مزامنة ناجحة تظهر عند الفتح بلا شبكة', (tester) async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.stateStore.save(
      ProgressSyncState(
        ownerId: 'user-1',
        base: ProgressSnapshot(),
        knownTombstones: const {},
        lastSyncAt: DateTime.utc(2026, 12, 18, 9, 15),
        observedPosition: null,
        observedPositionAt: null,
      ),
    );
    await h.signInAs('user-1');
    await pumpSection(tester, h);
    expect(find.byKey(const ValueKey('progress-sync-last-at')), findsOneWidget);
    expect(find.textContaining('آخر مزامنة ناجحة:'), findsOneWidget);
    expect(h.remote.fetchCount, 0);
  });

  testWidgets('حساب آخر: اختلاف حساب بلا كشف وقت، وإعادة ضبط مؤكدة ثم جاهز', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.stateStore.save(
      ProgressSyncState(
        ownerId: 'other-user',
        base: ProgressSnapshot(),
        knownTombstones: const {},
        lastSyncAt: DateTime.utc(2026, 12, 18, 9, 15),
        observedPosition: null,
        observedPositionAt: null,
      ),
    );
    await h.signInAs('user-1');
    await pumpSection(tester, h);
    expect(find.textContaining('مرتبطة بحساب آخر'), findsOneWidget);
    expect(find.byKey(const ValueKey('progress-sync-last-at')), findsNothing);
    expect(buttonEnabled(tester), isFalse);
    expect(h.remote.fetchCount, 0);

    // إلغاء التأكيد يبقي الحالة كما هي.
    await tester.tap(find.byKey(const ValueKey('progress-sync-reset')));
    await tester.pumpAndSettle();
    expect(find.textContaining('قد يُرفع إليه'), findsOneWidget);
    expect(find.textContaining('يخص شخصًا آخر'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('progress-sync-reset-cancel')));
    await tester.pumpAndSettle();
    expect(find.textContaining('مرتبطة بحساب آخر'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('progress-sync-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('progress-sync-reset-confirm')));
    await tester.pumpAndSettle();
    expect(find.textContaining('جاهز للمزامنة'), findsOneWidget);
    expect(buttonEnabled(tester), isTrue);
    // إعادة الضبط نفسها لا ترسل شيئًا.
    expect(h.remote.fetchCount, 0);
    expect(h.remote.pushCount, 0);
  });

  testWidgets('حالة محلية تالفة: فشل مغلق وإعادة ضبط، بلا شبكة', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.dispose);
    // مخزن ذاكرة بنص تالف عبر حفظ حالة ثم إفسادها غير ممكن من
    // الواجهة؛ نبني متحكمًا بمخزن تالف مباشرة.
    final corruptSync = ProgressSyncController(
      ProgressSyncEngine(
        remote: h.remote,
        local: h.localPort,
        stateStore: MemoryProgressSyncStateStore('{"v":99}'),
        credentialsProvider: () async => const ProgressSyncCredentials(
          userId: 'user-1',
          accessToken: 'access-secret-user-1',
        ),
        clock: () => h.now,
      ),
    );
    addTearDown(corruptSync.dispose);
    await h.signInAs('user-1');
    await tester.pumpWidget(
      MaterialApp(
        home: AppLanguageScope(
          language: AppLanguage.ar,
          child: LocalizedDirectionality(
            language: AppLanguage.ar,
            child: Scaffold(
              body: ListView(
                children: [
                  ProgressSyncSection(
                    accountController: h.account,
                    syncController: corruptSync,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('تالفة أو من إصدار غير معروف'), findsOneWidget);
    expect(find.byKey(const ValueKey('progress-sync-reset')), findsOneWidget);
    expect(h.remote.fetchCount, 0);
  });

  testWidgets('داخل قسم الحساب: خروج معطّل أثناء المزامنة ثم يعمل', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.signInAs('user-1');
    await pumpSection(tester, h, accountSection: true);
    expect(find.byKey(const ValueKey('progress-sync-section')), findsOneWidget);
    expect(h.remote.fetchCount, 0);

    h.remote.fetchGate = Completer<void>();
    await tester.ensureVisible(
      find.byKey(const ValueKey('progress-sync-button')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('progress-sync-button')));
    await tester.pump();
    final signOut = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('account-sign-out')),
    );
    expect(signOut.onPressed, isNull);

    h.remote.fetchGate!.complete();
    h.remote.fetchGate = null;
    await tester.pumpAndSettle();
    expect(find.textContaining('نجحت المزامنة في'), findsOneWidget);
    final signOutAfter = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('account-sign-out')),
    );
    expect(signOutAfter.onPressed, isNotNull);
  });

  testWidgets('إنجليزي: جاهز وزر صريح بالإنجليزية', (tester) async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.signInAs('user-1');
    await pumpSection(tester, h, language: AppLanguage.en);
    expect(find.text('Sync my progress'), findsOneWidget);
    expect(find.textContaining('Ready to sync'), findsOneWidget);
    expect(find.text('Sync progress now'), findsOneWidget);
    expect(h.remote.fetchCount, 0);
  });

  test('رسائل كل أنواع الفشل آمنة ومترجمة بلا تفاصيل خام', () {
    for (final kind in ProgressSyncErrorKind.values) {
      for (final language in AppLanguage.values) {
        final message = kind.messageFor(language);
        expect(message.trim(), isNotEmpty, reason: '$kind/$language');
        expect(message, isNot(contains('token')), reason: '$kind/$language');
        expect(message, isNot(contains('Bearer')), reason: '$kind/$language');
        if (language != AppLanguage.ar) {
          expect(
            RegExp(r'[\u0600-\u06FF]').hasMatch(message),
            isFalse,
            reason: '$kind/$language: $message',
          );
        }
      }
    }
  });

  test('استثناء غير متوقع من البعيد يصبح فشلًا عامًا لا تعليقًا', () async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.signInAs('user-1');
    final throwingSync = ProgressSyncController(
      ProgressSyncEngine(
        remote: _ThrowingRemote(),
        local: h.localPort,
        stateStore: MemoryProgressSyncStateStore(),
        credentialsProvider: () async => const ProgressSyncCredentials(
          userId: 'user-1',
          accessToken: 'access-secret-user-1',
        ),
      ),
    );
    addTearDown(throwingSync.dispose);
    expect(await throwingSync.syncNow(), isFalse);
    expect(throwingSync.status, ProgressSyncStatus.failed);
    expect(throwingSync.lastError, ProgressSyncErrorKind.server);
  });
}

class _ThrowingRemote implements ProgressSyncRemote {
  @override
  bool get isConfigured => true;

  @override
  Future<RemoteProgress> fetch(ProgressSyncCredentials credentials) async =>
      throw StateError('internal detail with access-secret-user-1');

  @override
  Future<void> push(
    ProgressSyncCredentials credentials,
    ProgressPush push,
  ) async {}
}
