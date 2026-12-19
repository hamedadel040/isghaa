// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات مزامنة تقدم الحساب الاختياري — وهمية بالكامل، لا
/// شبكة حقيقية ولا مفاتيح: خادم ذاكرة يحاكي جداول المخطط لجهازين،
/// وHTTP محقون لمحوّل PostgREST، وساعات ثابتة. لا Supabase حي
/// مختبر هنا ولا مخطط مطبق (حدّ صريح في docs/progress-sync.md).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/progress_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

AyahPosition pos(int surah, int ayah) => AyahPosition(surah: surah, ayah: ayah);

const _creds = ProgressSyncCredentials(
  userId: 'user-1',
  accessToken: 'access-token-secret',
);

/// خادم وهمي بذاكرة يحاكي دلالات الجداول: upsert/delete بمفاتيح،
/// طوابع خادم متقدمة مع كل كتابة، وحقن فشل قبل/أثناء الدفع.
class FakeServer implements ProgressSyncRemote {
  FakeServer({this.configured = true});

  bool configured;
  final marks = <ProgressMark, DateTime>{};
  final tombstones = <ProgressMark, DateTime>{};
  bool hasReadingRow = false;
  AyahPosition? lastPosition;
  DateTime? lastPositionClientAt;

  DateTime _serverClock = DateTime.utc(2026, 12, 19, 12);
  int fetchCount = 0;
  int pushCount = 0;
  ProgressSyncException? fetchFailure;
  ProgressSyncException? pushFailure;

  /// فشل بعد تطبيق جزء من الدفعة (انقطاع منتصف الدفع).
  bool failPushMidway = false;

  /// خطاف أثناء الجلب لمحاكاة تعديل محلي متزامن.
  void Function()? onFetch;

  DateTime _tick() =>
      _serverClock = _serverClock.add(const Duration(seconds: 1));

  @override
  bool get isConfigured => configured;

  @override
  Future<RemoteProgress> fetch(ProgressSyncCredentials credentials) async {
    fetchCount++;
    onFetch?.call();
    final failure = fetchFailure;
    if (failure != null) throw failure;
    return RemoteProgress(
      marks: {...marks.keys},
      markServerUpdatedAt: {...marks},
      tombstones: {...tombstones},
      hasReadingStateRow: hasReadingRow,
      lastPosition: lastPosition,
      lastPositionClientUpdatedAt: lastPositionClientAt,
    );
  }

  @override
  Future<void> push(
    ProgressSyncCredentials credentials,
    ProgressPush push,
  ) async {
    pushCount++;
    final failure = pushFailure;
    if (failure != null) throw failure;
    for (final mark in push.upsertMarks) {
      marks[mark] = _tick();
    }
    if (failPushMidway) {
      failPushMidway = false;
      throw const ProgressSyncException(ProgressSyncErrorKind.network);
    }
    for (final mark in push.deleteTombstones) {
      tombstones.remove(mark);
    }
    for (final mark in push.deleteMarks) {
      marks.remove(mark);
    }
    for (final mark in push.upsertTombstones) {
      tombstones[mark] = _tick();
    }
    if (push.pushReadingState) {
      hasReadingRow = true;
      lastPosition = push.lastPosition;
      lastPositionClientAt = _tick();
    }
  }
}

class MemoryLocalPort implements LocalProgressPort {
  MemoryLocalPort([LocalState? initial]) : state = initial ?? LocalState();

  LocalState state;
  int saveCount = 0;
  bool failSave = false;

  @override
  Future<LocalState> load() async =>
      ProgressSnapshot.fromLocalState(state).toLocalState();

  @override
  Future<void> save(LocalState next) async {
    if (failSave) throw StateError('disk');
    saveCount++;
    state = ProgressSnapshot.fromLocalState(next).toLocalState();
  }
}

/// جهاز واحد: محلي + حالة مزامنة + محرك بساعة قابلة للتقدم.
class Device {
  Device(this.server, {LocalState? initial, this.credentials = _creds})
    : local = MemoryLocalPort(initial);

  final FakeServer server;
  final MemoryLocalPort local;
  final stateStore = MemoryProgressSyncStateStore();
  ProgressSyncCredentials? credentials;
  DateTime now = DateTime.utc(2026, 12, 19, 12);

  late final engine = ProgressSyncEngine(
    remote: server,
    local: local,
    stateStore: stateStore,
    credentialsProvider: () async => credentials,
    clock: () => now,
  );

  ProgressSnapshot get snapshot => ProgressSnapshot.fromLocalState(local.state);
}

LocalState stateWith({
  Set<AyahPosition> memorized = const {},
  Set<AyahPosition> bookmarks = const {},
  AyahPosition? lastPosition,
}) => LocalState(
  memorized: {...memorized},
  bookmarks: {...bookmarks},
  lastPosition: lastPosition,
);

void main() {
  group('أول مزامنة', () {
    test(
      'محلي فقط: يُرفع كله والقاعدة تُحفظ والمزامنة التالية فارغة',
      () async {
        final server = FakeServer();
        final device = Device(
          server,
          initial: stateWith(
            memorized: {pos(2, 255), pos(2, 256)},
            bookmarks: {pos(36, 1)},
            lastPosition: pos(36, 5),
          ),
        );
        final outcome = await device.engine.syncNow();
        expect(outcome.firstSync, isTrue);
        expect(outcome.merge.pushedMarks, 3);
        expect(server.marks.length, 3);
        expect(server.lastPosition, pos(36, 5));

        final pushesBefore = server.pushCount;
        final second = await device.engine.syncNow();
        expect(second.firstSync, isFalse);
        expect(second.merge.push.isEmpty, isTrue);
        expect(server.pushCount, pushesBefore);
        expect(device.snapshot.memorized, {pos(2, 255), pos(2, 256)});
      },
    );

    test('خادم فقط: يُنزّل كله لجهاز جديد فارغ', () async {
      final server = FakeServer();
      final first = Device(
        server,
        initial: stateWith(memorized: {pos(1, 1)}, lastPosition: pos(1, 7)),
      );
      await first.engine.syncNow();

      final fresh = Device(server);
      final outcome = await fresh.engine.syncNow();
      expect(outcome.merge.pulledMarks, 1);
      expect(fresh.snapshot.memorized, {pos(1, 1)});
      expect(fresh.snapshot.lastPosition, pos(1, 7));
      expect(outcome.merge.push.isEmpty, isTrue);
    });

    test(
      'طرفان فيهما تقدم: اتحاد بلا فقدان، والموضع للخادمي المطابع',
      () async {
        final server = FakeServer();
        final account = Device(
          server,
          initial: stateWith(memorized: {pos(1, 1)}, lastPosition: pos(1, 7)),
        );
        await account.engine.syncNow();

        final guest = Device(
          server,
          initial: stateWith(
            memorized: {pos(2, 1)},
            bookmarks: {pos(2, 2)},
            lastPosition: pos(2, 10),
          ),
        );
        final outcome = await guest.engine.syncNow();
        expect(guest.snapshot.memorized, {pos(1, 1), pos(2, 1)});
        expect(guest.snapshot.bookmarks, {pos(2, 2)});
        expect(guest.snapshot.lastPosition, pos(1, 7));
        expect(
          outcome.merge.positionSource,
          ProgressPositionSource.conflictRemoteWon,
        );
        expect(server.marks.length, 3);
      },
    );

    test('أول مزامنة بلا طابع موضع خادمي: موضع الضيف المحلي يبقى ويُرفع', () {
      final result = mergeProgress(
        base: null,
        knownTombstones: const {},
        local: ProgressSnapshot(lastPosition: pos(2, 10)),
        remote: RemoteProgress(
          marks: const {},
          markServerUpdatedAt: const {},
          tombstones: const {},
          hasReadingStateRow: true,
          lastPosition: pos(1, 7),
          lastPositionClientUpdatedAt: null,
        ),
        localPositionChangedAt: null,
      );
      expect(result.merged.lastPosition, pos(2, 10));
      expect(result.push.pushReadingState, isTrue);
    });
  });

  group('جهازان عدّلا معًا', () {
    Future<(FakeServer, Device, Device)> syncedPair() async {
      final server = FakeServer();
      final a = Device(
        server,
        initial: stateWith(memorized: {pos(1, 1)}, lastPosition: pos(1, 7)),
      );
      await a.engine.syncNow();
      final b = Device(server);
      await b.engine.syncNow();
      return (server, a, b);
    }

    test('إضافات مختلفة تتحد عند الطرفين', () async {
      final (server, a, b) = await syncedPair();
      a.local.state.memorized.add(pos(2, 255));
      b.local.state.bookmarks.add(pos(36, 1));
      await a.engine.syncNow();
      await b.engine.syncNow();
      await a.engine.syncNow();
      expect(a.snapshot.memorized, {pos(1, 1), pos(2, 255)});
      expect(a.snapshot.bookmarks, {pos(36, 1)});
      expect(b.snapshot.memorized, {pos(1, 1), pos(2, 255)});
      expect(b.snapshot.bookmarks, {pos(36, 1)});
      expect(server.marks.length, 3);
    });

    test('حذف صريح ينتشر ولا يُبعث من الجهاز المتأخر', () async {
      final (server, a, b) = await syncedPair();
      a.local.state.memorized.remove(pos(1, 1));
      await a.engine.syncNow();
      expect(server.marks, isEmpty);
      expect(server.tombstones.length, 1);

      final outcome = await b.engine.syncNow();
      expect(outcome.merge.deletedLocally, 1);
      expect(b.snapshot.memorized, isEmpty);
      // إعادة مزامنة الجهاز المتأخر لا تبعث المحذوف.
      await b.engine.syncNow();
      expect(server.marks, isEmpty);
      expect(b.snapshot.memorized, isEmpty);
    });

    test('حذف محلي مقابل بقاء خادمي: الحذف يفوز ويُدفع شاهد', () async {
      final (server, a, b) = await syncedPair();
      b.local.state.memorized.remove(pos(1, 1));
      final outcome = await b.engine.syncNow();
      expect(outcome.merge.deletedRemotely, 1);
      expect(server.marks, isEmpty);
      expect(server.tombstones.length, 1);
      await a.engine.syncNow();
      expect(a.snapshot.memorized, isEmpty);
    });

    test(
      'حذف ثم إعادة تعليم بعد المزامنة: الشاهد يُنظّف والعلامة تعود',
      () async {
        final (server, a, b) = await syncedPair();
        a.local.state.memorized.remove(pos(1, 1));
        await a.engine.syncNow();
        await b.engine.syncNow();
        a.local.state.memorized.add(pos(1, 1));
        await a.engine.syncNow();
        expect(server.marks.length, 1);
        expect(server.tombstones, isEmpty);
        await b.engine.syncNow();
        expect(b.snapshot.memorized, {pos(1, 1)});
      },
    );

    test('موضع غيّره طرف واحد فقط يفوز في الاتجاهين', () async {
      final (server, a, b) = await syncedPair();
      a.local.state.lastPosition = pos(2, 10);
      await a.engine.syncNow();
      final pulled = await b.engine.syncNow();
      expect(b.snapshot.lastPosition, pos(2, 10));
      expect(pulled.merge.positionSource, ProgressPositionSource.remote);

      b.local.state.lastPosition = pos(3, 5);
      final pushed = await b.engine.syncNow();
      expect(pushed.merge.positionSource, ProgressPositionSource.local);
      expect(server.lastPosition, pos(3, 5));
    });

    test('موضع غيّره الطرفان: الأحدث بطابع الكاتب يفوز', () async {
      final (server, a, b) = await syncedPair();
      // A يغيّر ويرفع أولًا بطابع خادمي/عميل متقدم.
      a.now = DateTime.utc(2026, 12, 19, 13);
      a.local.state.lastPosition = pos(2, 10);
      await a.engine.syncNow();
      server.lastPositionClientAt = DateTime.utc(2026, 12, 19, 13);

      // B غيّر لاحقًا زمنيًا (رصد محلي أحدث) فيفوز ويُرفع.
      b.now = DateTime.utc(2026, 12, 19, 14);
      b.local.state.lastPosition = pos(3, 5);
      final outcome = await b.engine.syncNow();
      expect(
        outcome.merge.positionSource,
        ProgressPositionSource.conflictLocalWon,
      );
      expect(b.snapshot.lastPosition, pos(3, 5));
      expect(server.lastPosition, pos(3, 5));
    });

    test('موضع غيّره الطرفان والمحلي أقدم: الخادمي يفوز بلا دفع', () async {
      final (server, a, b) = await syncedPair();
      b.now = DateTime.utc(2026, 12, 19, 12, 30);
      b.local.state.lastPosition = pos(3, 5);
      // رصد التغيير المحلي عند محاولة فاشلة شبكيًا يثبّت وقته.
      server.fetchFailure = const ProgressSyncException(
        ProgressSyncErrorKind.network,
      );
      await expectLater(
        b.engine.syncNow(),
        throwsA(isA<ProgressSyncException>()),
      );
      server.fetchFailure = null;

      a.local.state.lastPosition = pos(2, 10);
      await a.engine.syncNow();
      server.lastPositionClientAt = DateTime.utc(2026, 12, 19, 13);

      b.now = DateTime.utc(2026, 12, 19, 14);
      final outcome = await b.engine.syncNow();
      expect(
        outcome.merge.positionSource,
        ProgressPositionSource.conflictRemoteWon,
      );
      expect(b.snapshot.lastPosition, pos(2, 10));
      expect(outcome.merge.push.pushReadingState, isFalse);
    });

    test('مسح موضع محلي صريح ينتشر', () async {
      final (server, a, b) = await syncedPair();
      a.local.state.lastPosition = null;
      await a.engine.syncNow();
      expect(server.lastPosition, isNull);
      await b.engine.syncNow();
      expect(b.snapshot.lastPosition, isNull);
    });
  });

  group('فشل وإعادة محاولة آمنة', () {
    test(
      'فشل جلب: المحلي وحالة المزامنة سليمان وإعادة المحاولة تنجح',
      () async {
        final server = FakeServer()
          ..fetchFailure = const ProgressSyncException(
            ProgressSyncErrorKind.network,
          );
        final device = Device(
          server,
          initial: stateWith(memorized: {pos(2, 255)}, lastPosition: pos(2, 1)),
        );
        await expectLater(
          device.engine.syncNow(),
          throwsA(
            isA<ProgressSyncException>().having(
              (e) => e.kind,
              'kind',
              ProgressSyncErrorKind.network,
            ),
          ),
        );
        expect(device.snapshot.memorized, {pos(2, 255)});
        expect(device.local.saveCount, 0);
        expect(await device.stateStore.load(), isA<ProgressSyncStateAbsent>());

        server.fetchFailure = null;
        await device.engine.syncNow();
        expect(server.marks.length, 1);
      },
    );

    test(
      'فشل دفع منتصفه: المحلي لا يُمسّ وإعادة المحاولة تتقارب بلا تكرار',
      () async {
        final server = FakeServer()..failPushMidway = true;
        final device = Device(
          server,
          initial: stateWith(
            memorized: {pos(1, 1), pos(1, 2)},
            lastPosition: pos(1, 7),
          ),
        );
        await expectLater(
          device.engine.syncNow(),
          throwsA(isA<ProgressSyncException>()),
        );
        // العلامات وصلت جزئيًا لكن المحلي والقاعدة لم يتقدما.
        expect(device.local.saveCount, 0);
        expect(await device.stateStore.load(), isA<ProgressSyncStateAbsent>());

        await device.engine.syncNow();
        expect(server.marks.length, 2);
        expect(server.lastPosition, pos(1, 7));
        final again = await device.engine.syncNow();
        expect(again.merge.push.isEmpty, isTrue);
      },
    );

    test('فشل حفظ محلي بعد دفع ناجح: إعادة المزامنة تتقارب', () async {
      final server = FakeServer();
      final a = Device(server, initial: stateWith(memorized: {pos(1, 1)}));
      await a.engine.syncNow();

      final b = Device(server)..local.failSave = true;
      await expectLater(
        b.engine.syncNow(),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.localStorage,
          ),
        ),
      );
      b.local.failSave = false;
      await b.engine.syncNow();
      expect(b.snapshot.memorized, {pos(1, 1)});
    });

    test('تعديل محلي أثناء المزامنة لا يُدهس ويُرفع في التالية', () async {
      final server = FakeServer();
      final a = Device(server, initial: stateWith(memorized: {pos(1, 1)}));
      await a.engine.syncNow();
      final b = Device(server);
      server.onFetch = () {
        server.onFetch = null;
        b.local.state.memorized.add(pos(2, 255));
      };
      final outcome = await b.engine.syncNow();
      expect(outcome.localEditPreserved, isTrue);
      // دلتا الدمج طُبقت (المسحوب وصل) وتعديل المستخدم بقي.
      expect(b.snapshot.memorized, {pos(1, 1), pos(2, 255)});
      await b.engine.syncNow();
      expect(b.snapshot.memorized, {pos(1, 1), pos(2, 255)});
      expect(server.marks.length, 2);
    });

    test('نداءان متزامنان يشاركان مزامنة واحدة', () async {
      final server = FakeServer();
      final device = Device(server, initial: stateWith(memorized: {pos(1, 1)}));
      final results = await Future.wait([
        device.engine.syncNow(),
        device.engine.syncNow(),
      ]);
      expect(identical(results[0], results[1]), isTrue);
      expect(server.fetchCount, 1);
    });
  });

  group('حراسات قبل الشبكة', () {
    test('ضيف بلا جلسة: لا شبكة والمحلي كامل', () async {
      final server = FakeServer();
      final device = Device(
        server,
        initial: stateWith(memorized: {pos(1, 1)}),
        credentials: null,
      );
      await expectLater(
        device.engine.syncNow(),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.notSignedIn,
          ),
        ),
      );
      expect(server.fetchCount, 0);
      expect(device.snapshot.memorized, {pos(1, 1)});
    });

    test('غير مهيأ: لا شبكة', () async {
      final server = FakeServer(configured: false);
      final device = Device(server);
      await expectLater(
        device.engine.syncNow(),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.notConfigured,
          ),
        ),
      );
      expect(server.fetchCount, 0);
    });

    test('حساب مختلف عن قاعدة المزامنة: رفض قبل الشبكة بلا رفع تقدم', () async {
      final server = FakeServer();
      final device = Device(server, initial: stateWith(memorized: {pos(1, 1)}));
      await device.engine.syncNow();
      final fetchBefore = server.fetchCount;

      device.credentials = const ProgressSyncCredentials(
        userId: 'user-2',
        accessToken: 'other-token',
      );
      await expectLater(
        device.engine.syncNow(),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.accountMismatch,
          ),
        ),
      );
      expect(server.fetchCount, fetchBefore);
      expect(device.snapshot.memorized, {pos(1, 1)});
    });

    test(
      'حالة مزامنة تالفة/إصدار غير معروف: فشل مغلق حتى إعادة ضبط صريحة',
      () async {
        final server = FakeServer();
        final device = Device(
          server,
          initial: stateWith(memorized: {pos(1, 1)}),
        );
        await device.stateStore.save(
          ProgressSyncState(
            ownerId: 'user-1',
            base: ProgressSnapshot(),
            knownTombstones: const {},
            lastSyncAt: DateTime.utc(2026),
            observedPosition: null,
            observedPositionAt: null,
          ),
        );
        // إفساد الإصدار كما لو كتبته نسخة مستقبلية.
        final store = device.stateStore;
        final raw = (await store.load() as ProgressSyncStatePresent).state;
        await store.save(raw);
        final corrupt = MemoryProgressSyncStateStore(
          jsonEncode({'v': 99, 'ownerId': 'user-1'}),
        );
        final engine = ProgressSyncEngine(
          remote: server,
          local: device.local,
          stateStore: corrupt,
          credentialsProvider: () async => _creds,
        );
        await expectLater(
          engine.syncNow(),
          throwsA(
            isA<ProgressSyncException>().having(
              (e) => e.kind,
              'kind',
              ProgressSyncErrorKind.localSyncStateInvalid,
            ),
          ),
        );
        expect(server.fetchCount, 0);
        expect(device.snapshot.memorized, {pos(1, 1)});

        await engine.resetSyncState();
        await engine.syncNow();
        expect(server.marks.length, 1);
      },
    );

    test('شاهد قديم معروف عند القاعدة لا يحذف علامة متفقًا على وجودها', () {
      final mark = ProgressMark(
        position: pos(1, 1),
        kind: ProgressMarkKind.memorized,
      );
      final result = mergeProgress(
        base: ProgressSnapshot(memorized: {pos(1, 1)}),
        knownTombstones: {mark},
        local: ProgressSnapshot(memorized: {pos(1, 1)}),
        remote: RemoteProgress(
          marks: const {},
          markServerUpdatedAt: const {},
          tombstones: {mark: DateTime.utc(2026, 1, 1)},
          hasReadingStateRow: false,
          lastPosition: null,
          lastPositionClientUpdatedAt: null,
        ),
        localPositionChangedAt: null,
      );
      expect(result.merged.memorized, {pos(1, 1)});
      expect(result.push.upsertMarks, {mark});
      expect(result.push.deleteTombstones, {mark});
    });

    test('صف وشاهد معًا: الأحدث خادميًا يفوز والتعادل للحذف', () {
      final mark = ProgressMark(
        position: pos(1, 1),
        kind: ProgressMarkKind.bookmark,
      );
      RemoteProgress remote(DateTime rowAt, DateTime deletedAt) =>
          RemoteProgress(
            marks: {mark},
            markServerUpdatedAt: {mark: rowAt},
            tombstones: {mark: deletedAt},
            hasReadingStateRow: false,
            lastPosition: null,
            lastPositionClientUpdatedAt: null,
          );
      final rowNewer = mergeProgress(
        base: ProgressSnapshot(),
        knownTombstones: const {},
        local: ProgressSnapshot(),
        remote: remote(DateTime.utc(2026, 1, 2), DateTime.utc(2026, 1, 1)),
        localPositionChangedAt: null,
      );
      expect(rowNewer.merged.bookmarks, {pos(1, 1)});
      expect(rowNewer.push.deleteTombstones, {mark});

      final tie = mergeProgress(
        base: ProgressSnapshot(),
        knownTombstones: const {},
        local: ProgressSnapshot(),
        remote: remote(DateTime.utc(2026, 1, 1), DateTime.utc(2026, 1, 1)),
        localPositionChangedAt: null,
      );
      expect(tie.merged.bookmarks, isEmpty);
    });
  });

  group('محوّل PostgREST عبر HTTP وهمي', () {
    const config = SupabaseAuthConfig(
      url: 'https://example.supabase.co',
      anonKey: 'test-anon-key-0123456789abcdef',
    );

    SupabaseProgressSyncRemote remoteWith(FakeHttpClient client) =>
        SupabaseProgressSyncRemote(config: config, httpClient: client);

    Map<String, dynamic> markRow({
      String owner = 'user-1',
      int surah = 2,
      int ayah = 255,
      String kind = 'memorized',
    }) => {
      'owner_id': owner,
      'surah': surah,
      'ayah': ayah,
      'kind': kind,
      'client_updated_at': '2026-12-19T12:00:00Z',
      'updated_at': '2026-12-19T12:00:01Z',
    };

    FakeHttpClient clientReturning({
      Object? marks = const [],
      Object? tombstones = const [],
      Object? reading = const [],
      int status = 200,
    }) => FakeHttpClient((request) async {
      if (status != 200) return http.Response('{"message":"raw"}', status);
      final table = request.url.pathSegments.last;
      final body = switch (table) {
        'ayah_marks' => marks,
        'sync_tombstones' => tombstones,
        'reading_state' => reading,
        _ => const [],
      };
      return http.Response(jsonEncode(body), 200);
    });

    test(
      'جلب سليم: تحقق وتصفية مالك وترويسات بلا تسريب توكن في الرابط',
      () async {
        final client = clientReturning(
          marks: [markRow()],
          reading: [
            {
              'owner_id': 'user-1',
              'last_surah': 2,
              'last_ayah': 255,
              'client_updated_at': '2026-12-19T12:00:00Z',
            },
          ],
        );
        final remote = await remoteWith(client).fetch(_creds);
        expect(remote.marks.length, 1);
        expect(remote.lastPosition, pos(2, 255));
        for (final request in client.requests) {
          expect(
            request.headers['Authorization'],
            'Bearer access-token-secret',
          );
          expect(request.headers['apikey'], config.anonKey);
          expect(request.url.toString(), isNot(contains('access-token')));
          expect(request.url.queryParameters['owner_id'], 'eq.user-1');
        }
      },
    );

    test('ترقيم صفحات: أكثر من 1000 صف يُجلب كاملًا بلا قطع صامت', () async {
      final all = [
        for (var ayah = 1; ayah <= 286; ayah++)
          for (final kind in ['memorized', 'bookmark'])
            markRow(surah: 2, ayah: ayah, kind: kind),
        for (var ayah = 1; ayah <= 200; ayah++)
          for (final kind in ['memorized', 'bookmark'])
            markRow(surah: 3, ayah: ayah, kind: kind),
        for (var ayah = 1; ayah <= 176; ayah++) markRow(surah: 4, ayah: ayah),
      ]; // 1148 صفًا
      final client = FakeHttpClient((request) async {
        if (!request.url.path.endsWith('ayah_marks')) {
          return http.Response('[]', 200);
        }
        final offset = int.parse(request.url.queryParameters['offset']!);
        final limit = int.parse(request.url.queryParameters['limit']!);
        final page = all.skip(offset).take(limit).toList();
        return http.Response(jsonEncode(page), 200);
      });
      final remote = await remoteWith(client).fetch(_creds);
      expect(remote.marks.length, all.length);
    });

    final corruptCases = <String, FakeHttpClient Function()>{
      'نوع علامة غير معروف (إصدار مستقبلي)': () =>
          clientReturning(marks: [markRow(kind: 'highlight')]),
      'موضع آية مستحيل': () =>
          clientReturning(marks: [markRow(surah: 2, ayah: 287)]),
      'مالك مختلف': () => clientReturning(marks: [markRow(owner: 'user-2')]),
      'صف مكرر': () => clientReturning(marks: [markRow(), markRow()]),
      'كيان شاهد غير معروف': () => clientReturning(
        tombstones: [
          {
            'owner_id': 'user-1',
            'entity': 'hifz_plan',
            'entity_key': '2:255:memorized',
            'deleted_at': '2026-12-19T12:00:00Z',
          },
        ],
      ),
      'موضع قراءة نصف فارغ': () => clientReturning(
        reading: [
          {
            'owner_id': 'user-1',
            'last_surah': 2,
            'last_ayah': null,
            'client_updated_at': null,
          },
        ],
      ),
      'رد ليس قائمة': () => clientReturning(marks: {'error': 'x'}),
    };
    for (final entry in corruptCases.entries) {
      test('بيانات خادم تالفة تُرفض: ${entry.key}', () async {
        await expectLater(
          remoteWith(entry.value()).fetch(_creds),
          throwsA(
            isA<ProgressSyncException>().having(
              (e) => e.kind,
              'kind',
              ProgressSyncErrorKind.invalidServerData,
            ),
          ),
        );
      });
    }

    test('تصنيف أخطاء HTTP بلا نص خام', () async {
      final cases = {
        401: ProgressSyncErrorKind.unauthorized,
        403: ProgressSyncErrorKind.unauthorized,
        429: ProgressSyncErrorKind.rateLimited,
        500: ProgressSyncErrorKind.server,
      };
      for (final entry in cases.entries) {
        await expectLater(
          remoteWith(clientReturning(status: entry.key)).fetch(_creds),
          throwsA(
            isA<ProgressSyncException>().having(
              (e) => e.kind,
              'kind',
              entry.value,
            ),
          ),
        );
      }
    });

    test('فشل نقل ومهلة يصنّفان شبكة', () async {
      final throwing = FakeHttpClient(
        (_) async => throw http.ClientException('socket'),
      );
      await expectLater(
        remoteWith(throwing).fetch(_creds),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.network,
          ),
        ),
      );
      final slow = FakeHttpClient((_) => Completer<http.Response>().future);
      final remote = SupabaseProgressSyncRemote(
        config: config,
        httpClient: slow,
        timeout: const Duration(milliseconds: 10),
      );
      await expectLater(
        remote.fetch(_creds),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.network,
          ),
        ),
      );
    });

    test('دفع: حمولة بقائمة سماح فقط، بلا أسرار/بريد/صوت', () async {
      final client = FakeHttpClient((_) async => http.Response('', 201));
      await remoteWith(client).push(
        _creds,
        ProgressPush(
          upsertMarks: {
            ProgressMark(
              position: pos(2, 255),
              kind: ProgressMarkKind.memorized,
            ),
          },
          deleteMarks: {
            ProgressMark(position: pos(1, 1), kind: ProgressMarkKind.bookmark),
          },
          upsertTombstones: {
            ProgressMark(position: pos(1, 1), kind: ProgressMarkKind.bookmark),
          },
          deleteTombstones: {
            ProgressMark(position: pos(3, 5), kind: ProgressMarkKind.memorized),
          },
          pushReadingState: true,
          lastPosition: pos(2, 255),
        ),
      );
      expect(client.requests.length, 5);
      for (final request in client.requests) {
        final wire = '${request.url} ${request.body}';
        expect(wire, isNot(contains('access-token-secret')));
        expect(wire.toLowerCase(), isNot(contains('password')));
        expect(wire.toLowerCase(), isNot(contains('refresh')));
        expect(wire.toLowerCase(), isNot(contains('email')));
        expect(wire.toLowerCase(), isNot(contains('audio')));
        expect(request.headers['Authorization'], 'Bearer access-token-secret');
      }
      final upsert = client.requests.firstWhere(
        (r) => r.method == 'POST' && r.url.path.endsWith('ayah_marks'),
      );
      final rows = jsonDecode(upsert.body) as List;
      expect((rows.single as Map).keys.toSet(), {
        'owner_id',
        'surah',
        'ayah',
        'kind',
        'client_updated_at',
      });
      expect(upsert.headers['Prefer'], contains('merge-duplicates'));
      final delete = client.requests.firstWhere(
        (r) => r.method == 'DELETE' && r.url.path.endsWith('ayah_marks'),
      );
      expect(delete.url.queryParameters['or'], contains('surah.eq.1'));
      expect(delete.url.queryParameters['owner_id'], 'eq.user-1');
    });

    test('غير مهيأ: المحوّل يرفض قبل أي طلب', () async {
      final client = FakeHttpClient((_) async => http.Response('[]', 200));
      final remote = SupabaseProgressSyncRemote(
        config: const SupabaseAuthConfig(url: '', anonKey: ''),
        httpClient: client,
      );
      await expectLater(
        remote.fetch(_creds),
        throwsA(isA<ProgressSyncException>()),
      );
      expect(client.requests, isEmpty);
    });
  });

  group('متحكم ومخزن دائم', () {
    test('المتحكم يعكس نجاحًا وفشلًا مصنّفًا بلا محتوى', () async {
      final server = FakeServer();
      final device = Device(server, initial: stateWith(memorized: {pos(1, 1)}));
      final controller = ProgressSyncController(device.engine);
      addTearDown(controller.dispose);
      expect(await controller.syncNow(), isTrue);
      expect(controller.status, ProgressSyncStatus.succeeded);
      expect(controller.lastSyncAt, isNotNull);

      server.fetchFailure = const ProgressSyncException(
        ProgressSyncErrorKind.rateLimited,
      );
      expect(await controller.syncNow(), isFalse);
      expect(controller.status, ProgressSyncStatus.failed);
      expect(controller.lastError, ProgressSyncErrorKind.rateLimited);
    });

    test(
      'حالة المزامنة في SharedPreferences: دورة كاملة ونوع خاطئ = تلف',
      () async {
        SharedPreferences.setMockInitialValues({});
        final store = SharedPrefsProgressSyncStateStore();
        expect(await store.load(), isA<ProgressSyncStateAbsent>());
        final state = ProgressSyncState(
          ownerId: 'user-1',
          base: ProgressSnapshot(
            memorized: {pos(2, 255)},
            lastPosition: pos(2, 1),
          ),
          knownTombstones: {
            ProgressMark(position: pos(1, 1), kind: ProgressMarkKind.bookmark),
          },
          lastSyncAt: DateTime.utc(2026, 12, 19),
          observedPosition: pos(2, 1),
          observedPositionAt: DateTime.utc(2026, 12, 19),
        );
        await store.save(state);
        final loaded = await store.load();
        expect(loaded, isA<ProgressSyncStatePresent>());
        final present = (loaded as ProgressSyncStatePresent).state;
        expect(present.base, state.base);
        expect(present.knownTombstones, state.knownTombstones);
        expect(present.ownerId, 'user-1');
        // لا أسرار في المحفوظ.
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(SharedPrefsProgressSyncStateStore.key)!;
        expect(raw, isNot(contains('token')));
        expect(raw.toLowerCase(), isNot(contains('password')));

        SharedPreferences.setMockInitialValues({
          SharedPrefsProgressSyncStateStore.key: 42,
        });
        expect(await store.load(), isA<ProgressSyncStateInvalid>());
        await store.clear();
        expect(await store.load(), isA<ProgressSyncStateAbsent>());
      },
    );

    test(
      'ربط متحكم الحالة المحلية: كتابة المزامنة لا تدهسها تبديلات لاحقة',
      () async {
        final controller = LocalStateController(
          MemoryLocalStore(stateWith(memorized: {pos(1, 1)})),
        );
        final port = ControllerLocalProgressPort(controller);
        await port.save(stateWith(memorized: {pos(1, 1), pos(2, 255)}));
        await controller.toggleBookmark(pos(36, 1));
        expect(controller.state.memorized, {pos(1, 1), pos(2, 255)});
        expect(controller.state.bookmarks, {pos(36, 1)});
      },
    );
  });
}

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
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
    );
  }
}
