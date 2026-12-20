// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات توسيع مزامنة التقدم (خطة الحفظ + إحصاءات آمنة) —
/// وهمية بالكامل: دمج نقي، خادم ذاكرة لجهازين، HTTP محقون،
/// وواجهة بحساب وهمي. لا شبكة ولا Supabase حي؛ جداول الخطة/
/// الإحصاءات غير مطبقة حيًا بعد (حدّ معلن في
/// docs/progress-sync.md وplan_stats_sync.dart).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/plan_stats_sync.dart';
import 'package:muaalem_app/progress_sync.dart';
import 'package:muaalem_app/progress_sync_page.dart';
import 'package:muaalem_app/stats.dart';

DateTime day(int d) => DateTime.utc(2026, 12, d);

HifzChunk chunk(
  int start,
  int end, {
  DateTime? learnedOn,
  int interval = 7,
  double ease = 2.5,
  int reps = 1,
  int lapses = 0,
  DateTime? dueOn,
  DateTime? reviewedOn,
}) => HifzChunk(
  startGlobal: start,
  endGlobal: end,
  learnedOn: learnedOn ?? day(1),
  intervalDays: interval,
  easeFactor: ease,
  repetitions: reps,
  lapses: lapses,
  dueOn: dueOn ?? day(10),
  lastReviewedOn: reviewedOn,
);

HifzPlanSyncSnapshot plan({
  int amount = 10,
  List<HifzChunk> chunks = const [],
  List<HifzEvent> events = const [],
  HifzAdaptiveState adaptive = const HifzAdaptiveState(),
  DateTime? startDate,
}) => HifzPlanSyncSnapshot.fromParts(
  settings: HifzSettings(amountPerDay: amount),
  startDate: startDate ?? day(1),
  chunks: chunks,
  events: events,
  adaptive: adaptive,
);

/// نص خطة محلي كما يكتبه التطبيق، بإشارات AI ومصدر تعديل.
String localPlanRaw(HifzPlanSyncSnapshot snapshot, {bool withSignals = true}) {
  final json = snapshot.toJson();
  json['adaptive'] = {
    ...(json['adaptive'] as Map<String, dynamic>),
    'lastSource': 'ai',
  };
  if (withSignals) {
    json['aiSignals'] = [
      {'date': '2026-12-18', 'outcome': 'passed', 'job': 'job-secret-1'},
    ];
  }
  return jsonEncode(json);
}

SafeStatsDay statsDay(
  int d,
  StatsKind kind, {
  int ayahs = 0,
  int count = 0,
  int minutes = 0,
}) => SafeStatsDay(
  date: day(d),
  kind: kind,
  ayahs: ayahs,
  count: count,
  minutes: minutes,
);

void main() {
  group('تنقية لقطة الخطة', () {
    test('إشارات AI ومصدر التعديل لا يدخلان اللقطة ولا قانونيها', () {
      final snapshot = HifzPlanSyncSnapshot.fromLocalRaw(
        localPlanRaw(plan(chunks: [chunk(0, 9)])),
      );
      expect(snapshot, isNotNull);
      expect(snapshot!.canonical.contains('aiSignals'), isFalse);
      expect(snapshot.canonical.contains('job-secret-1'), isFalse);
      expect(snapshot.canonical.contains('lastSource'), isFalse);
      expect(snapshot.adaptive.lastAdjustmentSource, isNull);
    });

    test('مفتاح مجهول أو إشارة تالفة يرفض اللقطة كاملة', () {
      final json = plan().toJson()..['futureField'] = 1;
      expect(HifzPlanSyncSnapshot.fromJson(json), isNull);
      final badSignal = plan().toJson()
        ..['aiSignals'] = [
          {'date': 'x', 'outcome': 'passed', 'job': 'j'},
        ];
      expect(HifzPlanSyncSnapshot.fromJson(badSignal), isNull);
    });

    test('الكتابة المحلية تعيد إشارات الجهاز نفسه كما هي', () {
      final current = localPlanRaw(plan(chunks: [chunk(0, 9)]));
      final merged = plan(chunks: [chunk(0, 9), chunk(10, 19)]);
      final written = merged.encodeForLocalWrite(current);
      expect(written.contains('job-secret-1'), isTrue);
      // واللقطة المعاد فكها من المكتوب هي المدمجة نفسها.
      expect(HifzPlanSyncSnapshot.fromLocalRaw(written), merged);
    });
  });

  group('دمج الخطة النقي', () {
    test('اتحاد نطاقات وأحداث وأيام راحة بلا فقدان', () {
      final local = plan(
        chunks: [chunk(0, 9)],
        events: [
          HifzEvent(
            date: day(2),
            chunkStartGlobal: 0,
            kind: HifzTaskKind.sabaq,
            outcome: ReviewOutcome.passed,
          ),
        ],
        adaptive: HifzAdaptiveState(restDays: [day(5)]),
      );
      final remote = plan(
        chunks: [chunk(20, 29)],
        events: [
          HifzEvent(
            date: day(3),
            chunkStartGlobal: 20,
            kind: HifzTaskKind.sabaq,
            outcome: ReviewOutcome.mastered,
          ),
        ],
        adaptive: HifzAdaptiveState(restDays: [day(6)]),
      );
      final result = mergeHifzPlan(
        base: null,
        local: local,
        remote: remote,
        localChangedAt: null,
        remoteClientUpdatedAt: null,
      );
      expect(result.merged!.chunks.length, 2);
      expect(result.merged!.events.length, 2);
      expect(result.merged!.adaptive.restDays, [day(5), day(6)]);
      expect(HifzPlan.isValidJson(result.merged!.toJson()), isTrue);
    });

    test('تداخل حدود مختلفة يندمج نطاقًا واحدًا محافظًا صالحًا', () {
      final local = plan(
        chunks: [chunk(0, 9, interval: 14, ease: 2.6, reps: 3)],
      );
      final remote = plan(
        chunks: [chunk(5, 19, interval: 3, ease: 2.0, reps: 1, lapses: 2)],
      );
      final merged = mergeHifzPlan(
        base: null,
        local: local,
        remote: remote,
        localChangedAt: null,
        remoteClientUpdatedAt: null,
      ).merged!;
      expect(merged.chunks.length, 1);
      final only = merged.chunks.single;
      expect((only.startGlobal, only.endGlobal), (0, 19));
      expect(only.intervalDays, 3);
      expect(only.easeFactor, 2.0);
      expect(only.lapses, 2);
      expect(HifzPlan.isValidJson(merged.toJson()), isTrue);
    });

    test('نفس النطاق: الأحدث مراجعة يفوز بحالة جدوله', () {
      final local = plan(
        chunks: [chunk(0, 9, interval: 30, reviewedOn: day(8))],
      );
      final remote = plan(
        chunks: [chunk(0, 9, interval: 2, reviewedOn: day(3))],
      );
      final merged = mergeHifzPlan(
        base: null,
        local: local,
        remote: remote,
        localChangedAt: null,
        remoteClientUpdatedAt: null,
      ).merged!;
      expect(merged.chunks.single.intervalDays, 30);
    });

    test('تعارض حدث اليوم نفسه: التعثر المحافظ يفوز', () {
      HifzEvent event(ReviewOutcome outcome) => HifzEvent(
        date: day(2),
        chunkStartGlobal: 0,
        kind: HifzTaskKind.sabqi,
        outcome: outcome,
      );
      final merged = mergeHifzPlan(
        base: null,
        local: plan(events: [event(ReviewOutcome.mastered)]),
        remote: plan(events: [event(ReviewOutcome.struggled)]),
        localChangedAt: null,
        remoteClientUpdatedAt: null,
      ).merged!;
      expect(merged.events.single.outcome, ReviewOutcome.struggled);
    });

    test('أول مزامنة: إعدادات الخادم تفوز ونطاقات المحلي تتحد', () {
      final local = plan(amount: 5, chunks: [chunk(0, 4)]);
      final remote = plan(amount: 20, chunks: [chunk(10, 29)]);
      final result = mergeHifzPlan(
        base: null,
        local: local,
        remote: remote,
        localChangedAt: day(19),
        remoteClientUpdatedAt: day(1),
      );
      expect(result.merged!.settings.amountPerDay, 20);
      expect(result.merged!.chunks.length, 2);
      expect(result.settingsSource, PlanSettingsSource.conflictRemoteWon);
    });

    test('غيّر طرف واحد الإعدادات عن القاعدة فيفوز', () {
      final base = plan(amount: 10);
      final result = mergeHifzPlan(
        base: base,
        local: plan(amount: 15),
        remote: base,
        localChangedAt: null,
        remoteClientUpdatedAt: null,
      );
      expect(result.merged!.settings.amountPerDay, 15);
      expect(result.settingsSource, PlanSettingsSource.local);
    });

    test('غيّرها الطرفان: الأحدث بطابع الكاتب، والتعادل للخادم', () {
      final base = plan(amount: 10);
      final localNewer = mergeHifzPlan(
        base: base,
        local: plan(amount: 15),
        remote: plan(amount: 20),
        localChangedAt: DateTime.utc(2026, 12, 19, 12),
        remoteClientUpdatedAt: DateTime.utc(2026, 12, 18, 12),
      );
      expect(localNewer.merged!.settings.amountPerDay, 15);
      final tie = mergeHifzPlan(
        base: base,
        local: plan(amount: 15),
        remote: plan(amount: 20),
        localChangedAt: DateTime.utc(2026, 12, 19, 12),
        remoteClientUpdatedAt: DateTime.utc(2026, 12, 19, 12),
      );
      expect(tie.merged!.settings.amountPerDay, 20);
    });

    test('حذف الخطة ينتشر إن لم تتغير خادميًا، والتعديل يغلبه', () {
      final base = plan(chunks: [chunk(0, 9)]);
      final deleted = mergeHifzPlan(
        base: base,
        local: null,
        remote: base,
        localChangedAt: null,
        remoteClientUpdatedAt: null,
      );
      expect(deleted.merged, isNull);
      final edited = plan(chunks: [chunk(0, 9), chunk(10, 19)]);
      final kept = mergeHifzPlan(
        base: base,
        local: null,
        remote: edited,
        localChangedAt: null,
        remoteClientUpdatedAt: null,
      );
      expect(kept.merged, edited);
    });

    test('إلغاء يوم راحة ينتشر ثلاثيًا', () {
      final base = plan(
        adaptive: HifzAdaptiveState(restDays: [day(5), day(6)]),
      );
      final local = plan(adaptive: HifzAdaptiveState(restDays: [day(5)]));
      final merged = mergeHifzPlan(
        base: base,
        local: local,
        remote: base,
        localChangedAt: null,
        remoteClientUpdatedAt: null,
      ).merged!;
      expect(merged.adaptive.restDays, [day(5)]);
    });

    test('اتحاد راحة جهازين عند السقف لا ينتج خطة غير قابلة للقراءة', () {
      List<DateTime> restFrom(int offset) => [
        for (var i = 0; i < 3660; i++)
          DateTime.utc(2020, 1, 1).add(Duration(days: offset + i)),
      ];
      final local = plan(
        amount: 10,
        adaptive: HifzAdaptiveState(restDays: restFrom(0)),
      );
      final remote = plan(
        amount: 11,
        adaptive: HifzAdaptiveState(restDays: restFrom(2000)),
      );
      final merged = mergeHifzPlan(
        base: null,
        local: local,
        remote: remote,
        localChangedAt: null,
        remoteClientUpdatedAt: null,
      ).merged!;
      // أحدث ٣٦٦٠ يومًا فقط، والمدمجة تُقرأ خطةً ولقطةً كما هي.
      expect(merged.adaptive.restDays, hasLength(3660));
      expect(
        merged.adaptive.restDays.last,
        DateTime.utc(2020, 1, 1).add(const Duration(days: 2000 + 3659)),
      );
      expect(HifzPlan.isValidJson(merged.toJson()), isTrue);
      expect(HifzPlanSyncSnapshot.fromJson(merged.toJson()), merged);
    });
  });

  group('إحصاءات آمنة', () {
    test('التجميع اليومي يحفظ خارج النافذة محليًا ولا يزامنه', () {
      final entries = [
        StatsEvent(
          date: day(18),
          kind: StatsKind.session,
          ayahs: 10,
          minutes: 5,
        ),
        StatsEvent(
          date: day(18),
          kind: StatsKind.session,
          ayahs: 7,
          minutes: 3,
        ),
        StatsEvent(
          date: DateTime.utc(2020, 1, 1),
          kind: StatsKind.wird,
          ayahs: 30,
        ),
        StatsEvent(
          date: DateTime.utc(2027, 6, 1),
          kind: StatsKind.wird,
          ayahs: 30,
        ),
      ];
      final result = SafeStatsSnapshot.aggregate(entries, today: day(19));
      expect(result.snapshot.days.length, 1);
      final only = result.snapshot.days.values.single;
      expect((only.ayahs, only.count, only.minutes), (17, 2, 8));
      expect(result.preserved.length, 2);
    });

    test('أول مزامنة بتاريخ متماثل لا تضاعف العدّات', () {
      final both = SafeStatsSnapshot([
        statsDay(18, StatsKind.session, ayahs: 17, count: 2, minutes: 8),
      ]);
      final merged = mergeSafeStats(base: null, local: both, remote: both);
      expect(merged.merged, both);
      expect(merged.push.isEmpty, isTrue);
    });

    test('غيّرها الطرفان: الأكبر لا المجموع، فلا تضخم أبدًا', () {
      final base = SafeStatsSnapshot([
        statsDay(18, StatsKind.review, ayahs: 10, count: 1),
      ]);
      final local = SafeStatsSnapshot([
        statsDay(18, StatsKind.review, ayahs: 25, count: 2),
      ]);
      final remote = SafeStatsSnapshot([
        statsDay(18, StatsKind.review, ayahs: 20, count: 3),
      ]);
      final merged = mergeSafeStats(
        base: base,
        local: local,
        remote: remote,
      ).merged;
      final only = merged.days.values.single;
      expect((only.ayahs, only.count), (25, 3));
    });

    test('حذف السجل محليًا ينتشر إن لم يتغير الخادم عن القاعدة', () {
      final base = SafeStatsSnapshot([
        statsDay(18, StatsKind.wird, ayahs: 30, count: 1),
      ]);
      final result = mergeSafeStats(
        base: base,
        local: SafeStatsSnapshot.empty,
        remote: base,
      );
      expect(result.merged.isEmpty, isTrue);
      expect(result.push.deleteKeys, {'2026-12-18:wird'});
    });

    test('اتحاد نافذتين مزاحتين لا يتجاوز سقف الصفوف ولا يكسر القاعدة', () {
      List<SafeStatsDay> rowsFrom(int offset) => [
        for (var i = 0; i < kSafeStatsMaxRows; i++)
          SafeStatsDay(
            date: DateTime.utc(2020, 1, 1).add(Duration(days: offset + i)),
            kind: StatsKind.wird,
            ayahs: 10,
            count: 1,
            minutes: 0,
          ),
      ];
      final result = mergeSafeStats(
        base: null,
        local: SafeStatsSnapshot(rowsFrom(2500)),
        remote: SafeStatsSnapshot(rowsFrom(0)),
      );
      // أحدث ٥٠٠٠ صف فقط؛ الأقدم الخادمي يُحذف دفعًا لا يبقى
      // في قاعدة يرفضها فكّها الصارم عند الفتح التالي.
      expect(result.merged.days, hasLength(kSafeStatsMaxRows));
      expect(
        SafeStatsSnapshot.fromJsonStrict(result.merged.toJson()),
        result.merged,
      );
      expect(result.push.deleteKeys, hasLength(2500));
      expect(result.pushedRows, 5000);
      expect(result.pulledRows, 0);
    });

    test('فك صارم يرفض نوعًا مجهولًا وعدّادًا فوق السقف وتكرارًا', () {
      expect(
        SafeStatsSnapshot.fromJsonStrict([
          {
            'date': '2026-12-18',
            'kind': 'error_notes',
            'ayahs': 1,
            'count': 1,
            'minutes': 0,
          },
        ]),
        isNull,
      );
      expect(
        SafeStatsDay.fromJsonStrict({
          'date': '2026-12-18',
          'kind': 'wird',
          'ayahs': 100001,
          'count': 1,
          'minutes': 0,
        }),
        isNull,
      );
    });
  });

  group('حالة المزامنة v2', () {
    test('v1 يُقرأ بلا قاعدة موسّعة وv2 يدور بقاعدتها', () {
      final v1 = jsonEncode({
        'v': 1,
        'ownerId': 'user-1',
        'base': ProgressSnapshot().toJson(),
        'knownTombstones': <String>[],
        'lastSyncAt': '2026-12-19T12:00:00.000Z',
        'observedPosition': null,
        'observedPositionAt': null,
      });
      final decodedV1 = ProgressSyncState.decodeStrict(v1);
      expect(decodedV1, isNotNull);
      expect(decodedV1!.extended, isNull);

      final state = ProgressSyncState(
        ownerId: 'user-1',
        base: ProgressSnapshot(),
        knownTombstones: const {},
        lastSyncAt: day(19),
        observedPosition: null,
        observedPositionAt: null,
        extended: ExtendedSyncBase(
          planSynced: true,
          planBase: plan(chunks: [chunk(0, 9)]),
          statsBase: SafeStatsSnapshot([
            statsDay(18, StatsKind.wird, ayahs: 30, count: 1),
          ]),
          observedPlanHash: 'abc',
          observedPlanAt: day(19),
        ),
      );
      final decoded = ProgressSyncState.decodeStrict(state.encode());
      expect(decoded, isNotNull);
      expect(decoded!.extended!.planBase, state.extended!.planBase);
      expect(decoded.extended!.statsBase, state.extended!.statsBase);
      expect(state.encode().contains('job-secret'), isFalse);
    });
  });

  group('محرك بجهازين وهميين', () {
    test('رفع خطة/إحصاءات ثم تنزيلها لجهاز جديد بلا إشارات AI', () async {
      final server = FakeExtendedServer();
      final first = ExtendedDevice(server);
      first.extendedLocal.planRaw = localPlanRaw(plan(chunks: [chunk(0, 9)]));
      first.extendedLocal.statsEntries = [
        StatsEvent(
          date: day(18),
          kind: StatsKind.session,
          ayahs: 10,
          minutes: 5,
        ),
      ];
      final outcome = await first.engine.syncNow();
      expect(outcome.extended!.hasFailure, isFalse);
      expect(outcome.extended!.planPushed, isTrue);
      expect(outcome.extended!.statsRowsPushed, 1);
      // الخادم لا يرى إشارات AI أبدًا.
      expect(server.plan!.canonical.contains('job-secret'), isFalse);
      // وإشارات الجهاز الأول باقية محليًا بعد المزامنة.
      expect(first.extendedLocal.planRaw!.contains('job-secret-1'), isTrue);

      final fresh = ExtendedDevice(server);
      final pulled = await fresh.engine.syncNow();
      expect(pulled.extended!.hasFailure, isFalse);
      expect(pulled.extended!.planPulled, isTrue);
      final freshPlan = HifzPlanSyncSnapshot.fromLocalRaw(
        fresh.extendedLocal.planRaw,
      );
      expect(freshPlan!.chunks.length, 1);
      expect(fresh.extendedLocal.planRaw!.contains('job-secret'), isFalse);
      expect(fresh.extendedLocal.statsEntries.single.ayahs, 10);

      // مزامنة ثانية بلا تغييرات: لا دفع موسّع جديد.
      final pushes = server.planPushCount + server.statsPushCount;
      await fresh.engine.syncNow();
      expect(server.planPushCount + server.statsPushCount, pushes);
    });

    test('جداول موسّعة غائبة: الأساسية تنجح والتعذّر معلن جزئيًا', () async {
      final server = FakeExtendedServer()
        ..extendedFailure = const ProgressSyncException(
          ProgressSyncErrorKind.planStatsUnavailable,
        );
      final device = ExtendedDevice(
        server,
        local: LocalState(memorized: {const AyahPosition(surah: 1, ayah: 1)}),
      );
      device.extendedLocal.planRaw = localPlanRaw(plan());
      final outcome = await device.engine.syncNow();
      expect(outcome.merge.pushedMarks, 1);
      expect(
        outcome.extended!.planError,
        ProgressSyncErrorKind.planStatsUnavailable,
      );
      expect(
        outcome.extended!.statsError,
        ProgressSyncErrorKind.planStatsUnavailable,
      );
    });

    test('خطة محلية تالفة تفشل وحدها ولا تُمسّ والإحصاءات تنجح', () async {
      final server = FakeExtendedServer();
      final device = ExtendedDevice(server);
      device.extendedLocal.planRaw = '{"v":99,"broken":true}';
      device.extendedLocal.statsEntries = [
        StatsEvent(date: day(18), kind: StatsKind.wird, ayahs: 30),
      ];
      final outcome = await device.engine.syncNow();
      expect(
        outcome.extended!.planError,
        ProgressSyncErrorKind.localPlanInvalid,
      );
      expect(outcome.extended!.statsError, isNull);
      expect(device.extendedLocal.planRaw, '{"v":99,"broken":true}');
      expect(server.plan, isNull);
      expect(server.stats.days.length, 1);
    });

    test('تعديل خطة أثناء المزامنة يبقى ولا يدهسه المدمج', () async {
      final server = FakeExtendedServer()..plan = plan(chunks: [chunk(20, 29)]);
      final device = ExtendedDevice(server);
      device.extendedLocal.planRaw = localPlanRaw(
        plan(chunks: [chunk(0, 9)]),
        withSignals: false,
      );
      server.onFetchPlan = () {
        device.extendedLocal.planRaw = localPlanRaw(
          plan(chunks: [chunk(0, 9), chunk(40, 49)]),
          withSignals: false,
        );
      };
      final outcome = await device.engine.syncNow();
      expect(outcome.extended!.hasFailure, isFalse);
      final localAfter = HifzPlanSyncSnapshot.fromLocalRaw(
        device.extendedLocal.planRaw,
      )!;
      // نطاق الخادم وصل وتعديل أثناء المزامنة بقي.
      expect(
        localAfter.chunks.map((c) => c.startGlobal),
        containsAll([0, 20, 40]),
      );
      // والمزامنة التالية ترفع التعديل المحفوظ.
      server.onFetchPlan = null;
      await device.engine.syncNow();
      expect(
        server.plan!.chunks.map((c) => c.startGlobal),
        containsAll([0, 20, 40]),
      );
    });

    test('اختلاف حساب يرفض قبل أي اتصال موسّع', () async {
      final server = FakeExtendedServer();
      final device = ExtendedDevice(server);
      device.extendedLocal.planRaw = localPlanRaw(plan());
      await device.engine.syncNow();
      final fetches = server.planFetchCount;
      final other = ExtendedDevice(
        server,
        credentials: const ProgressSyncCredentials(
          userId: 'user-2',
          accessToken: 'token-2',
        ),
      );
      // حالة مزامنة الجهاز الأول نفسها على جهاز الحساب الثاني.
      await other.stateStore.seedFrom(device.stateStore);
      await expectLater(
        other.engine.syncNow(),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.accountMismatch,
          ),
        ),
      );
      expect(server.planFetchCount, fetches);
    });

    test('تبدّل الحساب أثناء جلب الخطة يوقف دفعها وإحصاءاتها', () async {
      final server = FakeExtendedServer();
      var credentials = const ProgressSyncCredentials(
        userId: 'user-1',
        accessToken: 'token-1',
      );
      final extendedLocal = MemoryLocalPlanStatsPort(
        planRaw: localPlanRaw(plan(chunks: [chunk(0, 9)])),
        statsEntries: [
          StatsEvent(
            date: day(18),
            kind: StatsKind.wird,
            ayahs: 10,
            count: 1,
            minutes: 5,
          ),
        ],
      );
      final engine = ProgressSyncEngine(
        remote: server,
        extendedRemote: server,
        extendedLocal: extendedLocal,
        local: FakeLocalProgressPort(),
        stateStore: MemoryProgressSyncStateStore(),
        credentialsProvider: () async => credentials,
        clock: () => DateTime.utc(2026, 12, 19, 12),
      );
      // خروج/دخول حساب آخر يحدث أثناء جلب الخطة، قبل أي دفع.
      server.onFetchPlan = () {
        credentials = const ProgressSyncCredentials(
          userId: 'user-2',
          accessToken: 'token-2',
        );
      };
      final outcome = await engine.syncNow();
      expect(
        outcome.extended!.planError,
        ProgressSyncErrorKind.accountMismatch,
      );
      expect(
        outcome.extended!.statsError,
        ProgressSyncErrorKind.accountMismatch,
      );
      expect(server.planPushCount, 0);
      expect(server.statsPushCount, 0);
      expect(server.plan, isNull);
    });
  });

  group('محوّل PostgREST الموسّع بـHTTP وهمي', () {
    const creds = ProgressSyncCredentials(
      userId: 'user-1',
      accessToken: 'access-token-secret',
    );
    SupabaseProgressSyncRemote remoteWith(
      Future<http.Response> Function(http.Request) handler,
    ) => SupabaseProgressSyncRemote(
      config: const SupabaseAuthConfig(
        url: 'https://example.supabase.co',
        anonKey: 'test-anon-key-0123456789abcdef',
      ),
      httpClient: MockClient(handler),
      clock: () => DateTime.utc(2026, 12, 19, 12),
    );

    test('غياب جدول الخطة يصنّف تعذّرًا لا خطأ خادم عامًا', () async {
      final remote = remoteWith(
        (_) async => http.Response(
          jsonEncode({'code': 'PGRST205', 'message': 'no table'}),
          404,
        ),
      );
      await expectLater(
        remote.fetchPlan(creds),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.planStatsUnavailable,
          ),
        ),
      );
    });

    test('دفع الخطة بلا إشارات AI وجلبها بتحقق مالك صارم', () async {
      String? pushedBody;
      final remote = remoteWith((request) async {
        if (request.method == 'POST') {
          pushedBody = request.body;
          return http.Response('', 201);
        }
        return http.Response(
          jsonEncode([
            {
              'owner_id': 'someone-else',
              'plan': plan().toJson(),
              'client_updated_at': null,
            },
          ]),
          200,
        );
      });
      await remote.pushPlan(creds, plan(chunks: [chunk(0, 9)]));
      expect(pushedBody!.contains('aiSignals'), isFalse);
      expect(pushedBody!.contains('access-token-secret'), isFalse);
      await expectLater(
        remote.fetchPlan(creds),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.invalidServerData,
          ),
        ),
      );
    });

    test('جلب إحصاءات يرفض نوعًا مجهولًا ودفعها يحذف بمفتاح يوم/نوع', () async {
      final requests = <http.Request>[];
      final remote = remoteWith((request) async {
        requests.add(request);
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode([
              {
                'owner_id': 'user-1',
                'day': '2026-12-18',
                'kind': 'error_notes',
                'ayahs': 1,
                'event_count': 1,
                'minutes': 0,
              },
            ]),
            200,
          );
        }
        return http.Response('', 204);
      });
      await expectLater(
        remote.fetchStats(creds),
        throwsA(
          isA<ProgressSyncException>().having(
            (e) => e.kind,
            'kind',
            ProgressSyncErrorKind.invalidServerData,
          ),
        ),
      );
      await remote.pushStats(
        creds,
        const SafeStatsPush(deleteKeys: {'2026-12-18:wird'}),
      );
      final delete = requests.last;
      expect(delete.method, 'DELETE');
      expect(
        delete.url.queryParameters['or'],
        '(and(day.eq.2026-12-18,kind.eq.wird))',
      );
    });
  });

  group('واجهة النطاق الموسّع', () {
    testWidgets('النطاق معلن قبل الضغط والفشل الجزئي ظاهر بعده', (
      tester,
    ) async {
      final server = FakeExtendedServer()
        ..extendedFailure = const ProgressSyncException(
          ProgressSyncErrorKind.planStatsUnavailable,
        );
      final auth = _FakeAuthPort();
      final account = AccountController(
        auth: auth,
        store: MemoryAccountSessionStore(),
      );
      addTearDown(account.dispose);
      auth.session = AccountSession(
        user: const AccountUser(id: 'user-1', email: 'u@example.com'),
        accessToken: 'access-secret',
        refreshToken: 'refresh-secret',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      );
      await account.signIn(email: 'u@example.com', password: 'password123');
      final sync = ProgressSyncController(
        ProgressSyncEngine(
          remote: server,
          extendedRemote: server,
          extendedLocal: MemoryLocalPlanStatsPort(
            planRaw: localPlanRaw(plan()),
          ),
          local: FakeLocalProgressPort(),
          stateStore: MemoryProgressSyncStateStore(),
          credentialsProvider: () async => const ProgressSyncCredentials(
            userId: 'user-1',
            accessToken: 'access-secret',
          ),
          clock: () => DateTime.utc(2026, 12, 19, 12),
        ),
      );
      addTearDown(sync.dispose);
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
                      accountController: account,
                      syncController: sync,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('خطة الحفظ وإحصاءات نشاط'), findsOneWidget);
      expect(find.textContaining('ملحوظات الأخطاء'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('progress-sync-button')));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('progress-sync-extended-error')),
        findsOneWidget,
      );
      expect(find.textContaining('غير مفعّلة على الخادم بعد'), findsOneWidget);
    });
  });
}

/// خادم ذاكرة واحد للأساسية والموسّعة معًا.
class FakeExtendedServer implements ProgressSyncRemote, PlanStatsSyncRemote {
  HifzPlanSyncSnapshot? plan;
  DateTime? planClientUpdatedAt;
  SafeStatsSnapshot stats = SafeStatsSnapshot.empty;
  ProgressSyncException? extendedFailure;
  void Function()? onFetchPlan;
  int planFetchCount = 0;
  int planPushCount = 0;
  int statsPushCount = 0;

  @override
  bool get isConfigured => true;

  @override
  Future<RemoteProgress> fetch(ProgressSyncCredentials credentials) async =>
      RemoteProgress.empty;

  @override
  Future<void> push(
    ProgressSyncCredentials credentials,
    ProgressPush push,
  ) async {}

  @override
  Future<RemotePlan> fetchPlan(ProgressSyncCredentials credentials) async {
    planFetchCount++;
    onFetchPlan?.call();
    final failure = extendedFailure;
    if (failure != null) throw failure;
    return RemotePlan(
      hasRow: plan != null,
      snapshot: plan,
      clientUpdatedAt: planClientUpdatedAt,
    );
  }

  @override
  Future<void> pushPlan(
    ProgressSyncCredentials credentials,
    HifzPlanSyncSnapshot? snapshot,
  ) async {
    final failure = extendedFailure;
    if (failure != null) throw failure;
    planPushCount++;
    plan = snapshot;
    planClientUpdatedAt = DateTime.utc(2026, 12, 19, 12);
  }

  @override
  Future<SafeStatsSnapshot> fetchStats(
    ProgressSyncCredentials credentials,
  ) async {
    final failure = extendedFailure;
    if (failure != null) throw failure;
    return stats;
  }

  @override
  Future<void> pushStats(
    ProgressSyncCredentials credentials,
    SafeStatsPush push,
  ) async {
    final failure = extendedFailure;
    if (failure != null) throw failure;
    statsPushCount++;
    final days = {...stats.days};
    for (final key in push.deleteKeys) {
      days.remove(key);
    }
    for (final day in push.upsertDays) {
      days[day.key] = day;
    }
    stats = SafeStatsSnapshot(days.values);
  }
}

class FakeLocalProgressPort implements LocalProgressPort {
  FakeLocalProgressPort([LocalState? initial])
    : state = initial ?? LocalState();

  LocalState state;

  @override
  Future<LocalState> load() async =>
      ProgressSnapshot.fromLocalState(state).toLocalState();

  @override
  Future<void> save(LocalState next) async =>
      state = ProgressSnapshot.fromLocalState(next).toLocalState();
}

/// مخزن حالة بذاكرة قابل للبذر من جهاز آخر لاختبار اختلاف الحساب.
class SeedableStateStore extends MemoryProgressSyncStateStore {
  Future<void> seedFrom(MemoryProgressSyncStateStore other) async {
    final loaded = await other.load();
    if (loaded is ProgressSyncStatePresent) await save(loaded.state);
  }
}

class ExtendedDevice {
  ExtendedDevice(
    this.server, {
    LocalState? local,
    this.credentials = const ProgressSyncCredentials(
      userId: 'user-1',
      accessToken: 'access-token-secret',
    ),
  }) : localPort = FakeLocalProgressPort(local);

  final FakeExtendedServer server;
  final FakeLocalProgressPort localPort;
  final extendedLocal = MemoryLocalPlanStatsPort();
  final stateStore = SeedableStateStore();
  final ProgressSyncCredentials credentials;

  late final engine = ProgressSyncEngine(
    remote: server,
    extendedRemote: server,
    extendedLocal: extendedLocal,
    local: localPort,
    stateStore: stateStore,
    credentialsProvider: () async => credentials,
    clock: () => DateTime.utc(2026, 12, 19, 12),
  );
}

class _FakeAuthPort implements AccountAuthPort {
  AccountSession? session;

  @override
  bool get isConfigured => true;

  @override
  Future<SignUpOutcome> signUp({
    required String email,
    required String password,
  }) async => SignUpSignedIn(session!);

  @override
  Future<AccountSession> signIn({
    required String email,
    required String password,
  }) async => session!;

  @override
  Future<AccountSession> refresh(String refreshToken) async => session!;

  @override
  Future<void> signOut(String accessToken) async {}
}
