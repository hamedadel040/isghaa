// SPDX-License-Identifier: AGPL-3.0-or-later
/// رحلات حساب/مزامنة وهمية شاملة — خادم ذاكرة واحد وجهازان،
/// بلا خادم حي ولا شبكة ولا أسرار حقيقية: تسجيل وتأكيد بريد
/// ودخول واستعادة PKCE وحذف ومزامنة جهازين وتعارض وإلغاء
/// موافقة، وسباقات مسح/تبدّل حساب أثناء عمليات جارية.
/// الضيف/المحلي كامل في كل رحلة، وAI التسميع خارج هذه الطبقة
/// أصلًا (حفص فقط في طبقته) فلا شيء منه يُزامَن هنا.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/account_recovery.dart';
import 'package:muaalem_app/account_recovery_client.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_sync.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/progress_sync.dart';

AyahPosition pos(int surah, int ayah) => AyahPosition(surah: surah, ayah: ayah);

class _User {
  _User(this.id, this.email, this.password, {this.confirmed = true});
  final String id;
  final String email;
  String password;
  bool confirmed;
}

/// خادم وهمي بذاكرة: حسابات وجلسات دوّارة وتقدم لكل حساب
/// ورموز استعادة مربوطة بمُتحقق جهاز الطلب (محاكاة PKCE).
class FakeServer {
  DateTime now = DateTime.utc(2026, 12, 20, 12);
  bool requireEmailConfirmation = false;
  bool offline = false;
  int refreshCalls = 0;
  Completer<void>? signInGate;
  Completer<void>? refreshGate;

  final usersByEmail = <String, _User>{};
  final _accessOwner = <String, String>{};
  final _refreshOwner = <String, String>{};
  var _seq = 0;

  // تقدم خادمي لكل حساب.
  final marks = <String, Map<ProgressMark, DateTime>>{};
  final tombstones = <String, Map<ProgressMark, DateTime>>{};
  final reading = <String, ({AyahPosition? position, DateTime? clientAt})>{};
  DateTime _tickClock = DateTime.utc(2026, 12, 20, 12);
  DateTime _tick() => _tickClock = _tickClock.add(const Duration(seconds: 1));

  // كود استعادة -> (بريد، مُتحقق الجهاز الطالب).
  final resetCodes = <String, ({String email, String verifier})>{};

  void _requireOnline() {
    if (offline) {
      throw const AccountAuthException(AccountErrorKind.network);
    }
  }

  AccountSession _issueSession(_User user) {
    final n = ++_seq;
    final access = 'access-$n';
    final refresh = 'refresh-$n';
    _accessOwner[access] = user.id;
    _refreshOwner[refresh] = user.id;
    return AccountSession(
      user: AccountUser(id: user.id, email: user.email),
      accessToken: access,
      refreshToken: refresh,
      expiresAt: now.add(const Duration(hours: 1)),
    );
  }

  _User? _byId(String id) {
    for (final user in usersByEmail.values) {
      if (user.id == id) return user;
    }
    return null;
  }

  void confirmEmail(String email) => usersByEmail[email]?.confirmed = true;
  bool hasUser(String email) => usersByEmail.containsKey(email);
  Set<ProgressMark> serverMarks(String userId) => {...?marks[userId]?.keys};
}

class FakeAuthPort implements AccountAuthPort {
  FakeAuthPort(this.server);
  final FakeServer server;

  @override
  bool get isConfigured => true;

  @override
  Future<SignUpOutcome> signUp({
    required String email,
    required String password,
  }) async {
    server._requireOnline();
    if (!isPlausibleEmail(email)) {
      throw const AccountAuthException(AccountErrorKind.invalidEmail);
    }
    if (password.length < kMinAccountPasswordLength) {
      throw const AccountAuthException(AccountErrorKind.weakPassword);
    }
    final key = email.trim().toLowerCase();
    if (server.usersByEmail.containsKey(key)) {
      throw const AccountAuthException(AccountErrorKind.emailAlreadyRegistered);
    }
    final user = _User(
      'user-${server.usersByEmail.length + 1}',
      key,
      password,
      confirmed: !server.requireEmailConfirmation,
    );
    server.usersByEmail[key] = user;
    if (!user.confirmed) return SignUpNeedsEmailConfirmation(key);
    return SignUpSignedIn(server._issueSession(user));
  }

  @override
  Future<AccountSession> signIn({
    required String email,
    required String password,
  }) async {
    server._requireOnline();
    final gate = server.signInGate;
    if (gate != null) await gate.future;
    final user = server.usersByEmail[email.trim().toLowerCase()];
    if (user == null || user.password != password) {
      throw const AccountAuthException(AccountErrorKind.invalidCredentials);
    }
    if (!user.confirmed) {
      throw const AccountAuthException(AccountErrorKind.emailNotConfirmed);
    }
    return server._issueSession(user);
  }

  @override
  Future<AccountSession> refresh(String refreshToken) async {
    server._requireOnline();
    server.refreshCalls++;
    final gate = server.refreshGate;
    if (gate != null) await gate.future;
    final owner = server._refreshOwner.remove(refreshToken);
    final user = owner == null ? null : server._byId(owner);
    if (user == null) {
      throw const AccountAuthException(AccountErrorKind.sessionExpired);
    }
    return server._issueSession(user);
  }

  @override
  Future<void> signOut(String accessToken) async {
    final owner = server._accessOwner.remove(accessToken);
    server._refreshOwner.removeWhere((_, id) => id == owner);
  }
}

/// منفذ استعادة/حذف لكل جهاز: المُتحقق يعيش في الجهاز الطالب
/// وحده، ففتح الرابط على جهاز آخر يفشل كما PKCE الحقيقي.
class FakeRecoveryPort implements AccountRecoveryPort {
  FakeRecoveryPort(this.server, this.deviceName);
  final FakeServer server;
  final String deviceName;
  String? _verifier;
  int deleteCalls = 0;

  @override
  bool get isAvailable => true;
  @override
  bool get isPasswordResetAvailable => true;
  @override
  bool get isAccountDeletionAvailable => true;

  @override
  Future<void> requestPasswordReset({required String email}) async {
    if (server.offline) {
      throw const AccountRecoveryException(AccountRecoveryErrorKind.network);
    }
    _verifier = 'verifier-$deviceName-${server._seq++}';
    final key = email.trim().toLowerCase();
    // حياد تعداد: نجاح ظاهري واحد وُجد الحساب أم لا.
    if (server.usersByEmail.containsKey(key)) {
      server.resetCodes['code-${server._seq}'] = (
        email: key,
        verifier: _verifier!,
      );
    }
  }

  String get lastIssuedCode => server.resetCodes.keys.last;

  @override
  Future<AccountSession> exchangePasswordResetLink(Uri link) async {
    final code = link.queryParameters['code'];
    final entry = code == null ? null : server.resetCodes[code];
    if (entry == null || entry.verifier != _verifier) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.invalidResetLink,
      );
    }
    server.resetCodes.remove(code);
    _verifier = null;
    return server._issueSession(server.usersByEmail[entry.email]!);
  }

  @override
  Future<bool> completePasswordReset({
    required AccountSession recoverySession,
    required String newPassword,
  }) async {
    if (newPassword.length < kMinAccountPasswordLength) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.weakPassword,
      );
    }
    final user = server._byId(recoverySession.user.id);
    if (user == null) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.invalidResetLink,
      );
    }
    user.password = newPassword;
    // إبطال كل جلسات الحساب على كل الأجهزة.
    server._accessOwner.removeWhere((_, id) => id == user.id);
    server._refreshOwner.removeWhere((_, id) => id == user.id);
    return true;
  }

  @override
  Future<void> deleteAccount({
    required String accessToken,
    required String email,
    required String expectedUserId,
    required String password,
  }) async {
    deleteCalls++;
    if (server.offline) {
      throw const AccountRecoveryException(AccountRecoveryErrorKind.network);
    }
    final user = server.usersByEmail[email.trim().toLowerCase()];
    if (user == null ||
        user.id != expectedUserId ||
        user.password != password) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.wrongPassword,
      );
    }
    server.usersByEmail.remove(user.email);
    server._accessOwner.removeWhere((_, id) => id == user.id);
    server._refreshOwner.removeWhere((_, id) => id == user.id);
    server.marks.remove(user.id);
    server.tombstones.remove(user.id);
    server.reading.remove(user.id);
  }
}

class FakeProgressRemote implements ProgressSyncRemote {
  FakeProgressRemote(this.server, this.device);
  final FakeServer server;
  final FakeDevice device;
  int pushCalls = 0;
  void Function()? onFetch;

  @override
  bool get isConfigured => true;

  void _authorize(ProgressSyncCredentials credentials) {
    if (server.offline) {
      throw const ProgressSyncException(ProgressSyncErrorKind.network);
    }
    if (server._accessOwner[credentials.accessToken] != credentials.userId) {
      throw const ProgressSyncException(ProgressSyncErrorKind.unauthorized);
    }
  }

  @override
  Future<RemoteProgress> fetch(ProgressSyncCredentials credentials) async {
    _authorize(credentials);
    onFetch?.call();
    final userMarks = server.marks[credentials.userId] ?? const {};
    final userTombstones = server.tombstones[credentials.userId] ?? const {};
    final reading = server.reading[credentials.userId];
    return RemoteProgress(
      marks: {...userMarks.keys},
      markServerUpdatedAt: {...userMarks},
      tombstones: {...userTombstones},
      hasReadingStateRow: reading != null,
      lastPosition: reading?.position,
      lastPositionClientUpdatedAt: reading?.clientAt,
    );
  }

  @override
  Future<void> push(
    ProgressSyncCredentials credentials,
    ProgressPush push,
  ) async {
    _authorize(credentials);
    pushCalls++;
    final userMarks = server.marks.putIfAbsent(credentials.userId, () => {});
    final userTombstones = server.tombstones.putIfAbsent(
      credentials.userId,
      () => {},
    );
    for (final mark in push.upsertMarks) {
      userMarks[mark] = server._tick();
    }
    for (final mark in push.deleteTombstones) {
      userTombstones.remove(mark);
    }
    for (final mark in push.deleteMarks) {
      userMarks.remove(mark);
    }
    for (final mark in push.upsertTombstones) {
      userTombstones[mark] = server._tick();
    }
    if (push.pushReadingState) {
      server.reading[credentials.userId] = (
        position: push.lastPosition,
        clientAt: device.now,
      );
    }
  }
}

class MemoryLocalPort implements LocalProgressPort {
  MemoryLocalPort([LocalState? initial]) : state = initial ?? LocalState();
  LocalState state;
  @override
  Future<LocalState> load() async =>
      ProgressSnapshot.fromLocalState(state).toLocalState();
  @override
  Future<void> save(LocalState next) async =>
      state = ProgressSnapshot.fromLocalState(next).toLocalState();
}

/// جهاز واحد كامل: حساب + استعادة + تقدم محلي + محرك مزامنة،
/// بساعة جهاز قد تنحرف عن ساعة الخادم (لتعارض الموضع).
class FakeDevice {
  FakeDevice(
    this.server,
    this.name, {
    LocalState? initial,
    this.clockOffset = Duration.zero,
  }) : local = MemoryLocalPort(initial);

  final FakeServer server;
  final String name;
  final Duration clockOffset;
  final MemoryLocalPort local;
  final store = MemoryAccountSessionStore();
  final syncState = MemoryProgressSyncStateStore();

  DateTime get now => server.now.add(clockOffset);

  late final account = AccountController(
    auth: FakeAuthPort(server),
    store: store,
    clock: () => now,
  );
  late final recovery = FakeRecoveryPort(server, name);
  late final remote = FakeProgressRemote(server, this);
  late final sync = ProgressSyncEngine(
    remote: remote,
    local: local,
    stateStore: syncState,
    credentialsProvider: () async {
      final session = await account.validSession();
      if (session == null) return null;
      return ProgressSyncCredentials(
        userId: session.user.id,
        accessToken: session.accessToken,
      );
    },
    clock: () => now,
  );

  ProgressSnapshot get snapshot => ProgressSnapshot.fromLocalState(local.state);

  void editLocal({
    Set<AyahPosition>? memorized,
    Set<AyahPosition>? bookmarks,
    AyahPosition? lastPosition,
    bool clearPosition = false,
  }) {
    local.state = LocalState(
      memorized: memorized ?? {...local.state.memorized},
      bookmarks: bookmarks ?? {...local.state.bookmarks},
      lastPosition: clearPosition
          ? null
          : (lastPosition ?? local.state.lastPosition),
    );
  }

  void dispose() => account.dispose();
}

LocalState localWith({
  Set<AyahPosition> memorized = const {},
  Set<AyahPosition> bookmarks = const {},
  AyahPosition? lastPosition,
}) => LocalState(
  memorized: {...memorized},
  bookmarks: {...bookmarks},
  lastPosition: lastPosition,
);

void main() {
  late FakeServer server;
  late FakeDevice a;
  late FakeDevice b;

  setUp(() {
    server = FakeServer();
    a = FakeDevice(server, 'a');
    b = FakeDevice(server, 'b');
  });
  tearDown(() {
    a.dispose();
    b.dispose();
  });

  Future<void> signUpAndIn(FakeDevice device) async {
    expect(
      await device.account.signUp(
        email: 'user@example.com',
        password: 'password-1',
      ),
      isTrue,
    );
    if (!device.account.isSignedIn) {
      expect(
        await device.account.signIn(
          email: 'user@example.com',
          password: 'password-1',
        ),
        isTrue,
      );
    }
  }

  group('رحلة تسجيل/تأكيد/دخول/مزامنة جهازين وتعارض', () {
    test('ضيف بتقدم محلي يسجل ويزامن، وجهاز ثانٍ ينزّل ثم يتقاربان', () async {
      server.requireEmailConfirmation = true;
      a.editLocal(memorized: {pos(2, 255)}, lastPosition: pos(2, 255));

      // إنشاء بانتظار التأكيد: لا جلسة مدّعاة، والدخول قبل
      // التأكيد يفشل مصنّفًا، والتقدم المحلي كامل كضيف.
      expect(
        await a.account.signUp(
          email: 'user@example.com',
          password: 'password-1',
        ),
        isTrue,
      );
      expect(a.account.status, AccountStatus.awaitingEmailConfirmation);
      expect(a.account.isSignedIn, isFalse);
      expect(
        await a.account.signIn(
          email: 'user@example.com',
          password: 'password-1',
        ),
        isFalse,
      );
      expect(a.account.error?.kind, AccountErrorKind.emailNotConfirmed);
      expect(a.snapshot.memorized, {pos(2, 255)});

      server.confirmEmail('user@example.com');
      expect(
        await a.account.signIn(
          email: 'user@example.com',
          password: 'password-1',
        ),
        isTrue,
      );
      final first = await a.sync.syncNow();
      expect(first.firstSync, isTrue);
      expect(server.serverMarks(a.account.user!.id), {
        ProgressMark(position: pos(2, 255), kind: ProgressMarkKind.memorized),
      });

      // جهاز ثانٍ فارغ: دخول ثم تنزيل كامل.
      expect(
        await b.account.signIn(
          email: 'user@example.com',
          password: 'password-1',
        ),
        isTrue,
      );
      await b.sync.syncNow();
      expect(b.snapshot.memorized, {pos(2, 255)});
      expect(b.snapshot.lastPosition, pos(2, 255));

      // تعارض متزامن: أ يضيف علامة، ب يضيف أخرى ويحذف الأصلية
      // صراحة ويغيّر الموضع؛ أ يغيّر الموضع أيضًا بساعة أحدث.
      a.editLocal(
        memorized: {pos(2, 255), pos(36, 1)},
        lastPosition: pos(36, 1),
      );
      b.editLocal(memorized: {pos(67, 1)}, lastPosition: pos(67, 1));
      await b.sync.syncNow();
      server.now = server.now.add(const Duration(minutes: 5));
      await a.sync.syncNow();
      await b.sync.syncNow();

      // الاتحاد بلا بعث المحذوف صراحة، والجهازان متطابقان.
      expect(a.snapshot.memorized, {pos(36, 1), pos(67, 1)});
      expect(b.snapshot, a.snapshot);
      expect(
        server.serverMarks(a.account.user!.id).map((m) => m.position).toSet(),
        {pos(36, 1), pos(67, 1)},
      );
    });

    test(
      'فشل شبكة أثناء المزامنة لا يمس المحلي وإعادة المحاولة تنجح',
      () async {
        await signUpAndIn(a);
        a.editLocal(memorized: {pos(1, 1)});
        server.offline = true;
        await expectLater(
          a.sync.syncNow(),
          throwsA(
            isA<ProgressSyncException>().having(
              (e) => e.kind,
              'kind',
              ProgressSyncErrorKind.network,
            ),
          ),
        );
        expect(a.snapshot.memorized, {pos(1, 1)});
        server.offline = false;
        await a.sync.syncNow();
        expect(server.serverMarks(a.account.user!.id), hasLength(1));
      },
    );

    test('خروج/تبدّل أثناء جلب المزامنة يوقف الدفع والتطبيق', () async {
      await signUpAndIn(a);
      a.editLocal(memorized: {pos(1, 1)});
      await a.sync.syncNow();
      final pushesBefore = a.remote.pushCalls;
      final userId = a.account.user!.id;
      a.editLocal(memorized: {pos(1, 1), pos(1, 2)});
      // محاكاة مسح شامل/خروج أثناء الجلب: الجلسة تختفي قبل الدفع.
      a.remote.onFetch = () => unawaited(a.store.clear());
      await expectLater(
        a.sync.syncNow(),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.notSignedIn,
          ),
        ),
      );
      expect(a.remote.pushCalls, pushesBefore);
      expect(server.serverMarks(userId).map((m) => m.position), [pos(1, 1)]);
    });
  });

  group('رحلة استعادة كلمة المرور', () {
    test('حياد تعداد، رابط جهاز آخر يفشل، إكمال يبطل كل الجلسات', () async {
      await signUpAndIn(a);
      expect(
        await b.account.signIn(
          email: 'user@example.com',
          password: 'password-1',
        ),
        isTrue,
      );

      final resetA = PasswordResetController(
        port: a.recovery,
        clock: () => server.now,
      );
      addTearDown(resetA.dispose);
      // بريد بلا حساب: نفس النجاح المحايد، ولا كود يصدر.
      expect(await resetA.requestReset('ghost@example.com'), isTrue);
      expect(server.resetCodes, isEmpty);
      server.now = server.now.add(const Duration(seconds: 61));
      expect(await resetA.requestReset('user@example.com'), isTrue);
      final code = a.recovery.lastIssuedCode;
      final link = Uri.parse(
        'https://example.com/auth/reset-password?code=$code&type=recovery',
      );

      // فتح الرابط على الجهاز الآخر: لا مُتحقق هنا فيفشل.
      final completionB = PasswordResetCompletionController(
        port: b.recovery,
        link: link,
      );
      addTearDown(completionB.dispose);
      await completionB.start();
      expect(completionB.step, PasswordResetCompletionStep.failed);
      expect(
        completionB.error?.kind,
        AccountRecoveryErrorKind.invalidResetLink,
      );
      expect(completionB.canSubmit, isFalse);

      // على جهاز الطلب: عدم تطابق ثم كلمة ضعيفة ثم نجاح، بلا
      // إعادة تبادل للكود المستهلَك.
      final completionA = PasswordResetCompletionController(
        port: a.recovery,
        link: link,
      );
      addTearDown(completionA.dispose);
      await completionA.start();
      expect(completionA.step, PasswordResetCompletionStep.ready);
      expect(
        await completionA.submit('new-password-2', 'different-2'),
        isFalse,
      );
      expect(
        completionA.error?.kind,
        AccountRecoveryErrorKind.passwordMismatch,
      );
      expect(await completionA.submit('short', 'short'), isFalse);
      expect(completionA.canSubmit, isTrue);
      expect(
        await completionA.submit('new-password-2', 'new-password-2'),
        isTrue,
      );
      expect(completionA.allSessionsRevoked, isTrue);

      // جلساتا الجهازين أُبطلتا: عند انتهاء الوصول يفشل
      // التحديث ويعودان ضيفين مع إشعار، والقديمة لا تدخل
      // والجديدة تدخل.
      server.now = server.now.add(const Duration(hours: 2));
      expect(await a.account.validSession(), isNull);
      expect(a.account.isSignedIn, isFalse);
      expect(a.account.hasSessionExpiredNotice, isTrue);
      expect(await b.account.validSession(), isNull);
      expect(
        await a.account.signIn(
          email: 'user@example.com',
          password: 'password-1',
        ),
        isFalse,
      );
      expect(
        await a.account.signIn(
          email: 'user@example.com',
          password: 'new-password-2',
        ),
        isTrue,
      );
    });

    test('جلسة استعادة ميتة عند التعيين لا تبقي نموذج إعادة محاولة', () async {
      final port = _DeadCompletionPort();
      final c = PasswordResetCompletionController(
        port: port,
        link: Uri.parse('https://example.com/auth/reset-password?code=x'),
      );
      addTearDown(c.dispose);
      await c.start();
      expect(c.canSubmit, isTrue);
      expect(await c.submit('new-password-2', 'new-password-2'), isFalse);
      expect(c.error?.kind, AccountRecoveryErrorKind.invalidResetLink);
      expect(c.canSubmit, isFalse);
    });
  });

  group('رحلة حذف الحساب وإلغاؤه', () {
    test(
      'إلغاء وكلمة خاطئة لا يحذفان، ونجاح يمسح الجلسة ويبقي المحلي',
      () async {
        await signUpAndIn(a);
        a.editLocal(memorized: {pos(18, 1)});
        await a.sync.syncNow();
        expect(
          await b.account.signIn(
            email: 'user@example.com',
            password: 'password-1',
          ),
          isTrue,
        );

        final deletion = AccountDeletionController(
          port: a.recovery,
          accountEmail: () => a.account.user?.email,
          accessToken: () => a.account.session?.accessToken,
          accountUserId: () => a.account.user?.id,
          onDeleted: a.account.handleAccountDeleted,
        );
        addTearDown(deletion.dispose);

        // لا حذف من خطوة الشرح ولو مُلئ التأكيد برمجيًا (إلغاء
        // فعلي: المستخدم لم يتابع أصلًا).
        deletion.setTypedEmail('user@example.com');
        deletion.setAcknowledged(true);
        expect(await deletion.deleteAccount('password-1'), isFalse);
        expect(a.recovery.deleteCalls, 0);
        expect(server.hasUser('user@example.com'), isTrue);

        deletion.proceedToConfirmation();
        // رجوع (إلغاء) ثم متابعة من جديد.
        deletion.backToExplanation();
        expect(deletion.step, AccountDeletionStep.explanation);
        deletion.proceedToConfirmation();

        // كلمة خاطئة: لا حذف ولا مسح جلسة ولا مساس بالمحلي.
        expect(await deletion.deleteAccount('wrong-password'), isFalse);
        expect(deletion.error?.kind, AccountRecoveryErrorKind.wrongPassword);
        expect(a.account.isSignedIn, isTrue);
        expect(server.hasUser('user@example.com'), isTrue);

        expect(await deletion.deleteAccount('password-1'), isTrue);
        expect(deletion.step, AccountDeletionStep.deleted);
        expect(server.hasUser('user@example.com'), isFalse);
        expect(a.account.isSignedIn, isFalse);
        expect(a.account.hasAccountDeletedNotice, isTrue);
        expect(a.store.current, isNull);
        // المحلي كامل كضيف، والدخول بالحساب المحذوف يفشل.
        expect(a.snapshot.memorized, {pos(18, 1)});
        expect(
          await a.account.signIn(
            email: 'user@example.com',
            password: 'password-1',
          ),
          isFalse,
        );
        // جهاز ثانٍ: جلسته ميتة خادميًا عند التحديث.
        server.now = server.now.add(const Duration(hours: 2));
        expect(await b.account.validSession(), isNull);
        expect(b.account.isSignedIn, isFalse);
      },
    );
  });

  group('سباقات جلسة وحساب', () {
    test('مسح خارجي أثناء دخول جارٍ لا يبعث جلسة بعده', () async {
      await signUpAndIn(b); // إنشاء الحساب خادميًا
      await b.account.signOut();
      server.signInGate = Completer<void>();
      final signingIn = a.account.signIn(
        email: 'user@example.com',
        password: 'password-1',
      );
      await Future<void>.delayed(Duration.zero);
      await a.store.clear(); // حذف كل البيانات أثناء الدخول
      server.signInGate!.complete();
      server.signInGate = null;
      await signingIn;
      expect(a.account.isSignedIn, isFalse);
      expect(a.account.status, AccountStatus.guest);
      expect(a.store.current, isNull);
    });

    test('طالبا جلسة متزامنان يشاركان تحديثًا واحدًا', () async {
      await signUpAndIn(a);
      server.now = server.now.add(const Duration(hours: 2));
      server.refreshGate = Completer<void>();
      final first = a.account.validSession();
      final second = a.account.validSession();
      await Future<void>.delayed(Duration.zero);
      server.refreshGate!.complete();
      server.refreshGate = null;
      final sessions = await Future.wait([first, second]);
      expect(server.refreshCalls, 1);
      expect(sessions[0], isNotNull);
      expect(sessions[1]?.accessToken, sessions[0]?.accessToken);
      expect(a.account.isSignedIn, isTrue);
    });

    test('خروج أثناء تحديث جلسة ينتظره ثم يخرج فعلًا', () async {
      await signUpAndIn(a);
      server.now = server.now.add(const Duration(hours: 2));
      server.refreshGate = Completer<void>();
      final refreshing = a.account.validSession();
      await Future<void>.delayed(Duration.zero);
      final signingOut = a.account.signOut();
      server.refreshGate!.complete();
      server.refreshGate = null;
      await refreshing;
      await signingOut;
      expect(a.account.isSignedIn, isFalse);
      expect(a.store.current, isNull);
    });

    test('مسح عرض المزامنة أثناءها لا ينشر نتيجة حساب سابق', () async {
      await signUpAndIn(a);
      a.editLocal(memorized: {pos(1, 1)});
      final gate = Completer<void>();
      // بوابة جلب حقيقية عبر منفذ بطيء منفصل.
      final slowEngine = ProgressSyncEngine(
        remote: _GatedRemote(a.remote, gate),
        local: a.local,
        stateStore: a.syncState,
        credentialsProvider: () async {
          final session = await a.account.validSession();
          return session == null
              ? null
              : ProgressSyncCredentials(
                  userId: session.user.id,
                  accessToken: session.accessToken,
                );
        },
        clock: () => a.now,
      );
      final slowController = ProgressSyncController(slowEngine);
      addTearDown(slowController.dispose);
      final syncing = slowController.syncNow();
      await Future<void>.delayed(Duration.zero);
      slowController.clearTransientStatus();
      gate.complete();
      expect(await syncing, isFalse);
      expect(slowController.lastOutcome, isNull);
      expect(slowController.lastSyncAt, isNull);
      expect(slowController.status, ProgressSyncStatus.idle);
    });
  });

  group('عائلة: موافقة وإلغاؤها', () {
    test('منح ثم دفع ثم إلغاء يمسح الملخص ويغلق الدفع', () async {
      final remote = _FakeFamilyRemote();
      final engine = FamilySyncEngine(
        remote: remote,
        credentialsProvider: () async => const ProgressSyncCredentials(
          userId: 'guardian-1',
          accessToken: 'access-g',
        ),
      );
      final controller = FamilySyncController(engine);
      addTearDown(controller.dispose);
      expect(await controller.load(), isTrue);
      var view = controller.snapshot!.families.single;
      var child = view.members.singleWhere((m) => m.isChild);

      // بلا موافقة: الدفع مرفوض محليًا ولا يصل الخادم.
      expect(
        await controller.pushProgress(
          view: view,
          member: child,
          progress: MemberProgress(memorizedAyahs: 10),
        ),
        isFalse,
      );
      expect(controller.lastError, FamilySyncErrorKind.consentRequired);
      expect(remote.pushCalls, 0);

      expect(await controller.grantConsent(view: view, member: child), isTrue);
      view = controller.snapshot!.families.single;
      child = view.members.singleWhere((m) => m.isChild);
      expect(
        await controller.pushProgress(
          view: view,
          member: child,
          progress: MemberProgress(memorizedAyahs: 10, points: 5),
        ),
        isTrue,
      );
      expect(remote.summary?.progress.memorizedAyahs, 10);

      // إلغاء الموافقة يمسح الملخص خادميًا ويغلق أي دفع تالٍ.
      view = controller.snapshot!.families.single;
      child = view.members.singleWhere((m) => m.isChild);
      expect(await controller.revokeConsent(view: view, member: child), isTrue);
      expect(remote.summary, isNull);
      view = controller.snapshot!.families.single;
      child = view.members.singleWhere((m) => m.isChild);
      expect(
        await controller.pushProgress(
          view: view,
          member: child,
          progress: MemberProgress(memorizedAyahs: 11),
        ),
        isFalse,
      );
      expect(remote.pushCalls, 1);
    });

    test('تبدّل حساب أثناء تحميل العائلة لا ينشر لقطة السابق', () async {
      final remote = _FakeFamilyRemote()..fetchGate = Completer<void>();
      final controller = FamilySyncController(
        FamilySyncEngine(
          remote: remote,
          credentialsProvider: () async => const ProgressSyncCredentials(
            userId: 'guardian-1',
            accessToken: 'access-g',
          ),
        ),
      );
      addTearDown(controller.dispose);
      final loading = controller.load();
      await Future<void>.delayed(Duration.zero);
      controller.clearForAccountChange();
      remote.fetchGate!.complete();
      expect(await loading, isFalse);
      expect(controller.snapshot, isNull);
      expect(controller.lastError, isNull);
    });

    test('حذف خادمي بصفر صفوف لا يُدّعى نجاحًا (محوّل HTTP وهمي)', () async {
      const config = SupabaseAuthConfig(
        url: 'https://example.supabase.co',
        anonKey: 'test-anon-key-0123456789abcdef',
      );
      const creds = ProgressSyncCredentials(
        userId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        accessToken: 'access-x',
      );
      const targetId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
      SupabaseFamilySyncRemote remoteReturning(String body) =>
          SupabaseFamilySyncRemote(
            config: config,
            httpClient: _QueueHttpClient([
              http.Response(
                body,
                200,
                headers: {'content-type': 'application/json'},
              ),
            ]),
          );
      for (final op in <Future<void> Function(SupabaseFamilySyncRemote)>[
        (r) => r.deleteFamily(creds, familyId: targetId),
        (r) => r.removeMember(creds, memberId: targetId),
        (r) => r.revokeInvite(creds, inviteId: targetId),
        (r) => r.deleteProgress(creds, memberId: targetId),
      ]) {
        await expectLater(
          op(remoteReturning('[]')),
          throwsA(
            isA<FamilySyncException>().having(
              (e) => e.kind,
              'kind',
              FamilySyncErrorKind.notFound,
            ),
          ),
        );
      }
      // صف واحد بالمعرّف نفسه = حذف مثبت ينجح.
      await remoteReturning('[{"id":"$targetId"}]')
          .deleteFamily(creds, familyId: targetId);
      await remoteReturning('[{"member_id":"$targetId"}]')
          .deleteProgress(creds, memberId: targetId);
    });
  });

  group('عميل الاستعادة الإنتاجي عبر HTTP وهمي', () {
    const config = SupabaseAuthConfig(
      url: 'https://example.supabase.co',
      anonKey: 'test-anon-key-0123456789abcdef',
    );
    final redirect = Uri.parse('https://example.com/auth/reset-password');

    test('فشل طلب استعادة جديد يعيد مُتحقق الطلب السابق', () async {
      final store = MemoryPasswordResetVerifierStore();
      final client = _QueueHttpClient([
        http.Response('{}', 200),
        http.Response('{"error_code":"over_email_send_rate_limit"}', 429),
      ]);
      final port = SupabaseAccountRecoveryPort(
        config: config,
        redirectUri: redirect,
        verifierStore: store,
        httpClient: client,
        clock: () => DateTime.utc(2026, 12, 20, 12),
        random: Random(3),
      );
      await port.requestPasswordReset(email: 'user@example.com');
      final firstVerifier =
          (jsonDecode(store.raw!) as Map<String, dynamic>)['verifier'];
      await expectLater(
        port.requestPasswordReset(email: 'user@example.com'),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.rateLimited,
          ),
        ),
      );
      // رابط الرسالة الأولى ما زال قابلًا للإكمال على هذا الجهاز.
      expect(
        (jsonDecode(store.raw!) as Map<String, dynamic>)['verifier'],
        firstVerifier,
      );
    });

    test('غموض شبكة في حذف RPC يبطل جلسة إعادة المصادقة الطازجة', () async {
      final sessionBody = jsonEncode({
        'access_token': 'fresh-access',
        'refresh_token': 'fresh-refresh',
        'expires_in': 3600,
        'user': {'id': 'user-1', 'email': 'user@example.com'},
      });
      final client = _QueueHttpClient([
        http.Response(sessionBody, 200),
        http.ClientException('boom'),
        http.Response('', 204),
      ]);
      final port = SupabaseAccountRecoveryPort(
        config: config,
        redirectUri: redirect,
        verifierStore: MemoryPasswordResetVerifierStore(),
        httpClient: client,
        clock: () => DateTime.utc(2026, 12, 20, 12),
      );
      await expectLater(
        port.deleteAccount(
          accessToken: 'old-access',
          email: 'user@example.com',
          expectedUserId: 'user-1',
          password: 'password-1',
        ),
        throwsA(
          isA<AccountRecoveryException>().having(
            (e) => e.kind,
            'kind',
            AccountRecoveryErrorKind.network,
          ),
        ),
      );
      // الطلب الثالث إبطال الجلسة الطازجة، لا حذف ثانٍ.
      expect(client.requests, hasLength(3));
      expect(client.requests.last.url.path, '/auth/v1/logout');
      expect(
        client.requests.last.headers['Authorization'],
        'Bearer fresh-access',
      );
    });
  });
}

class _DeadCompletionPort implements AccountRecoveryPort {
  @override
  bool get isAvailable => true;
  @override
  bool get isPasswordResetAvailable => true;
  @override
  bool get isAccountDeletionAvailable => true;
  @override
  Future<void> requestPasswordReset({required String email}) async {}
  @override
  Future<AccountSession> exchangePasswordResetLink(Uri link) async =>
      AccountSession(
        user: const AccountUser(id: 'u1', email: 'user@example.com'),
        accessToken: 'recovery-access',
        refreshToken: 'recovery-refresh',
        expiresAt: DateTime.utc(2027),
      );
  @override
  Future<bool> completePasswordReset({
    required AccountSession recoverySession,
    required String newPassword,
  }) async => throw const AccountRecoveryException(
    AccountRecoveryErrorKind.invalidResetLink,
  );
  @override
  Future<void> deleteAccount({
    required String accessToken,
    required String email,
    required String expectedUserId,
    required String password,
  }) async {}
}

class _GatedRemote implements ProgressSyncRemote {
  _GatedRemote(this.inner, this.gate);
  final FakeProgressRemote inner;
  final Completer<void> gate;
  @override
  bool get isConfigured => true;
  @override
  Future<RemoteProgress> fetch(ProgressSyncCredentials credentials) async {
    final result = await inner.fetch(credentials);
    await gate.future;
    return result;
  }

  @override
  Future<void> push(ProgressSyncCredentials credentials, ProgressPush push) =>
      inner.push(credentials, push);
}

/// عائلة وهمية بمقعدي ولي وطفل مُدار وموافقة وملخص بذاكرة.
class _FakeFamilyRemote implements FamilySyncRemote {
  bool consentGranted = false;
  MemberProgressSummary? summary;
  int pushCalls = 0;
  Completer<void>? fetchGate;

  static const guardian = ServerFamilyMember(
    id: 'seat-g',
    familyId: 'family-1',
    profileId: 'guardian-1',
    role: FamilyRole.guardian,
    displayName: 'ولي',
    ageYears: null,
    isMe: true,
  );
  static const child = ServerFamilyMember(
    id: 'seat-c',
    familyId: 'family-1',
    profileId: null,
    role: FamilyRole.child,
    displayName: 'طفل',
    ageYears: 9,
    isMe: false,
  );

  @override
  bool get isConfigured => true;

  @override
  Future<FamilySnapshot> fetch(ProgressSyncCredentials credentials) async {
    final gate = fetchGate;
    if (gate != null) await gate.future;
    final now = DateTime.utc(2026, 12, 20, 12);
    return FamilySnapshot(
      userId: credentials.userId,
      consentAvailable: true,
      fetchedAt: now,
      families: [
        ServerFamilyView(
          family: ServerFamily(
            id: 'family-1',
            name: 'عائلة',
            createdBy: 'guardian-1',
            createdAt: now,
            updatedAt: now,
          ),
          mySeat: guardian,
          members: const [guardian, child],
          progressByMemberId: {child.id: ?summary},
          consentByMemberId: {
            if (consentGranted)
              child.id: ProgressConsent(
                memberId: child.id,
                consentVersion: kFamilyConsentVersion,
                grantedBy: 'guardian-1',
                grantedAt: now,
                guardianConfirmedBy: null,
                guardianConfirmedAt: null,
              ),
          },
          invites: const [],
        ),
      ],
    );
  }

  @override
  Future<void> grantConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async => consentGranted = true;

  @override
  Future<bool> revokeConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    final had = consentGranted;
    consentGranted = false;
    summary = null; // الخادم يمسح الملخص مع الإلغاء في معاملة واحدة
    return had;
  }

  @override
  Future<void> pushProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
    required MemberProgress progress,
  }) async {
    pushCalls++;
    if (!consentGranted) {
      throw const FamilySyncException(FamilySyncErrorKind.consentRequired);
    }
    summary = MemberProgressSummary(
      memberId: memberId,
      progress: progress,
      updatedBy: credentials.userId,
      clientUpdatedAt: DateTime.utc(2026, 12, 20, 12),
      updatedAt: DateTime.utc(2026, 12, 20, 12),
    );
  }

  @override
  Future<void> deleteProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async => summary = null;

  // بقية المنفذ خارج رحلة الموافقة هذه.
  @override
  Future<String> createFamily(
    ProgressSyncCredentials c, {
    required String name,
    String? displayName,
  }) => throw UnimplementedError();
  @override
  Future<void> renameFamily(
    ProgressSyncCredentials c, {
    required String familyId,
    required String name,
  }) => throw UnimplementedError();
  @override
  Future<void> deleteFamily(
    ProgressSyncCredentials c, {
    required String familyId,
  }) => throw UnimplementedError();
  @override
  Future<ServerFamilyMember> addManagedChild(
    ProgressSyncCredentials c, {
    required String familyId,
    required String displayName,
    int? ageYears,
  }) => throw UnimplementedError();
  @override
  Future<ServerFamilyMember> updateMember(
    ProgressSyncCredentials c, {
    required String memberId,
    String? displayName,
    int? ageYears,
    bool clearAge = false,
    FamilyRole? role,
  }) => throw UnimplementedError();
  @override
  Future<void> unlinkMember(
    ProgressSyncCredentials c, {
    required String memberId,
  }) => throw UnimplementedError();
  @override
  Future<void> removeMember(
    ProgressSyncCredentials c, {
    required String memberId,
  }) => throw UnimplementedError();
  @override
  Future<String> createInvite(
    ProgressSyncCredentials c, {
    required String familyId,
    required FamilyRole role,
    required Duration validFor,
  }) => throw UnimplementedError();
  @override
  Future<void> revokeInvite(
    ProgressSyncCredentials c, {
    required String inviteId,
  }) => throw UnimplementedError();
  @override
  Future<String> acceptInvite(
    ProgressSyncCredentials c, {
    required String code,
    String? displayName,
  }) => throw UnimplementedError();
  @override
  Future<void> confirmConsent(
    ProgressSyncCredentials c, {
    required String memberId,
  }) => throw UnimplementedError();
}

/// HTTP وهمي بطابور ردود/استثناءات ويسجل الطلبات.
class _QueueHttpClient extends http.BaseClient {
  _QueueHttpClient(this.queue);
  final List<Object> queue;
  final requests = <http.Request>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request as http.Request);
    final next = queue.removeAt(0);
    if (next is Exception) throw next;
    final response = next as http.Response;
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
    );
  }
}
