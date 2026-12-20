// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة مصحف/تسميع/حفظ (حزمة ao): مؤقت جلسة رتيب لا يقفز
// مع التوقيت الصيفي/ساعة الجهاز، تسلسل كتابة خطة الحفظ بين
// إشارة AI وحفظ القسم، سباق التحميل الأول للحالة المحلية مع
// إعادة تحميلها بعد حذف/استعادة، أحداث إحصاءات خطة قديمة بلا
// حقل إصدار، وأرقام مشرقية في تسمية موقع المتشابهات.
// كل البيانات هنا وهمية للاختبار.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/hifz_ai_signal.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/mutashabihat.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/stats.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// مخزن حالة محلية يعلّق تحميله الأول حتى يحرّره الاختبار،
/// ويعيد حالة ثانية مختلفة في أي تحميل لاحق.
class _DelayedLocalStore implements LocalStore {
  _DelayedLocalStore(this.second);

  final LocalState second;
  final Completer<LocalState> firstLoad = Completer<LocalState>();
  int loadCalls = 0;
  LocalState? saved;

  @override
  Future<LocalState> load() {
    loadCalls++;
    if (loadCalls == 1) return firstLoad.future;
    return Future.value(LocalState.decode(second.encode()));
  }

  @override
  Future<void> save(LocalState state) async {
    saved = LocalState.decode(state.encode());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('مؤقت جلسة التسميع', () {
    test('بلا ساعة محقونة: تراكم رتيب وإيقاف يجمّد المنقضي', () async {
      final session = TasmeeSession(
        surahText: const TasmeeSurahText(
          number: 1,
          name: 'الفاتحة',
          englishName: 'Al-Faatiha',
          verses: ['آية وهمية للاختبار'],
        ),
        fromAyah: 1,
        toAyah: 1,
        initialElapsed: const Duration(seconds: 30),
      );
      session.startTimer();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      // المنقضي زاد بزمن حقيقي قصير فقط، لا قفزة ساعة حائط.
      expect(
        session.elapsed,
        greaterThanOrEqualTo(const Duration(seconds: 30)),
      );
      expect(session.elapsed, lessThan(const Duration(seconds: 35)));
      session.pauseTimer();
      final frozen = session.elapsed;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(session.elapsed, frozen);
      // الاستئناف يكمل من المجمّد لا من الصفر ولا من ساعة الحائط.
      session.startTimer();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(session.elapsed, greaterThanOrEqualTo(frozen));
      expect(session.finish().elapsed, lessThan(const Duration(seconds: 35)));
    });
  });

  group('تحميل الحالة المحلية', () {
    test('تحميل أول معلّق لا يدهس إعادة تحميل بعد حذف/استعادة', () async {
      final old = LocalState(
        bookmarks: {const AyahPosition(surah: 1, ayah: 1)},
      );
      final restored = LocalState(
        bookmarks: {const AyahPosition(surah: 2, ayah: 255)},
      );
      final store = _DelayedLocalStore(restored);
      final controller = LocalStateController(store);

      final loadFuture = controller.load();
      final reloadFuture = controller.reloadFromStore();
      await pumpEventQueue();
      // التحميل الأول ما زال معلّقًا؛ إكماله الآن بلقطة ما قبل
      // الحذف/الاستعادة لا يجوز أن يعيدها فوق الحالة المستعادة.
      store.firstLoad.complete(old);
      await loadFuture;
      final reloaded = await reloadFuture;
      expect(reloaded.bookmarks, {const AyahPosition(surah: 2, ayah: 255)});
      expect(controller.state.bookmarks, {
        const AyahPosition(surah: 2, ayah: 255),
      });
    });

    test('تبديل أثناء التحميل الأول لا يعلق ويعمل على المحمّل', () async {
      final store = _DelayedLocalStore(LocalState());
      final controller = LocalStateController(store);
      final loadFuture = controller.load();
      final toggleFuture = controller.toggleBookmark(
        const AyahPosition(surah: 36, ayah: 1),
      );
      await pumpEventQueue();
      store.firstLoad.complete(
        LocalState(bookmarks: {const AyahPosition(surah: 1, ayah: 1)}),
      );
      await loadFuture;
      expect(await toggleFuture, isTrue);
      expect(controller.state.bookmarks, {
        const AyahPosition(surah: 1, ayah: 1),
        const AyahPosition(surah: 36, ayah: 1),
      });
      expect(store.saved?.bookmarks, controller.state.bookmarks);
    });

    test('فشل التحميل الأول لا يحبس المحاولة التالية', () async {
      var calls = 0;
      final controller = LocalStateController(
        _FlakyLocalStore(() {
          calls++;
          if (calls == 1) throw StateError('disk');
          return LocalState(
            bookmarks: {const AyahPosition(surah: 112, ayah: 1)},
          );
        }),
      );
      await expectLater(controller.load(), throwsStateError);
      final state = await controller.load();
      expect(state.bookmarks, {const AyahPosition(surah: 112, ayah: 1)});
    });
  });

  group('إحصاءات خطة الحفظ', () {
    Map<String, dynamic> planJson({Object? version}) => {
      'v': ?version,
      'startDate': '2026-12-01',
      'chunks': [
        {
          's': 0,
          'e': 9,
          'learned': '2026-12-01',
          'interval': 1,
          'ease': 2.5,
          'reps': 0,
          'lapses': 0,
          'due': '2026-12-02',
          'reviewed': '2026-12-01',
        },
      ],
      'events': [
        {
          'date': '2026-12-01',
          'chunk': 0,
          'kind': 'sabaq',
          'outcome': 'passed',
        },
      ],
    };

    test('خطة قديمة بلا حقل إصدار تظهر أحداثها كما تُفتح خطتها', () {
      final events = statsEventsFromHifzJson(jsonEncode(planJson()));
      expect(events.where((e) => e.kind == StatsKind.memorized), hasLength(1));
      expect(events.where((e) => e.kind == StatsKind.session), hasLength(1));
    });

    test('إصدار مستقبلي حاضر يبقى مرفوضًا في الإحصاءات', () {
      expect(
        statsEventsFromHifzJson(jsonEncode(planJson(version: 2))),
        isEmpty,
      );
      expect(
        statsEventsFromHifzJson(jsonEncode(planJson(version: '1'))),
        isEmpty,
      );
    });
  });

  test('تسمية موقع المتشابهات العربية بأرقام مشرقية', () {
    const match = MutashabihMatch(
      surah: Surah(
        number: 7,
        name: 'الأعراف',
        transliteration: 'Al-Araf',
        englishName: 'The Heights',
        isMeccan: true,
        revelationOrder: 39,
        verses: [],
      ),
      ayah: 67,
      text: 'نص وهمي للاختبار',
      score: 0.8,
      sequenceSimilarity: 0.8,
      commonPrefixWords: 1,
      onlyInSource: [],
      onlyInMatch: [],
    );
    expect(match.locationLabel, contains('٦٧'));
    expect(match.locationLabel, isNot(contains('67')));
  });

  group('كتابة خطة الحفظ', () {
    const channel = MethodChannel('plugins.flutter.io/shared_preferences');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    late WirdMushafIndex index;

    setUpAll(() async {
      index = WirdMushafIndex.fromData(await QuranData.load());
    });

    setUp(() {
      LocalStateController.instance.resetForTesting();
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      SharedPreferences.resetStatic();
    });

    test('تغذيتا إشارة AI متزامنتان للنتيجة نفسها تُسجَّل مرة واحدة', () async {
      final plan = HifzPlan.create(
        index: index,
        settings: HifzSettings(amountPerDay: 10),
        startDate: DateTime.now(),
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'getAll' => {'flutter.$kHifzPlanKey': plan.encode()},
          'setString' => true,
          'remove' => true,
          _ => null,
        };
      });
      SharedPreferences.resetStatic();

      const job = AnalysisJob(
        jobId: 'job-ao-1',
        status: AnalysisJobStatus.succeeded,
        priority: AnalysisPriority.normal,
        overQuota: false,
        request: AnalysisRequestEcho(
          surah: 2,
          ayahStart: 1,
          ayahEnd: 5,
          riwaya: 'hafs',
          durationSeconds: 60,
        ),
        report: AnalysisReport(
          modelName: 'muaalem',
          isFake: false,
          contractVersion: 3,
          errors: [],
          warnings: [],
          summary: AnalysisSummary(
            rangeAyahCount: 5,
            totalErrors: 0,
            certainErrors: 0,
            uncertainErrors: 0,
            highSeverityCertainErrors: 0,
            referenceWordCount: 100,
            coverageRatio: 0.98,
          ),
        ),
        error: null,
        audioDeleted: true,
        createdAt: null,
        startedAt: null,
        finishedAt: null,
      );

      final results = await Future.wait([
        feedAiResultToHifzPlan(job),
        feedAiResultToHifzPlan(job),
      ]);
      // الثانية تقرأ الخطة بعد كتابة الأولى فترى الإشارة مسجلة،
      // بدل أن تقرأ اللقطة نفسها وتعلن «سُجّلت» مرة ثانية.
      expect(results, [AiPlanFeedback.recorded, AiPlanFeedback.notRecorded]);
      final prefs = await SharedPreferences.getInstance();
      final stored = HifzPlan.decode(index, prefs.getString(kHifzPlanKey));
      expect(stored?.aiSignals, hasLength(1));
    });
  });
}

class _FlakyLocalStore implements LocalStore {
  _FlakyLocalStore(this._load);

  final LocalState Function() _load;

  @override
  Future<LocalState> load() async => _load();

  @override
  Future<void> save(LocalState state) async {}
}
