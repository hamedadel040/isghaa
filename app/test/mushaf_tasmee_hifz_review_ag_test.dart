// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة مصحف/تسميع/حفظ: بحث سور متناقض الاسمين أو الرقمين،
// إصدار حالة محلية مستقبلي، ساعة خادم شاذة في إحصاء الأخطاء،
// سباق حفظ إعدادات الإخفاء، دلالات أزرار التقييم/الملحوظات
// وإدخال آية بأرقام عربية، متشابهات آية قصيرة بلا ثنائية
// مشتركة، صفحات ورد مزاحة، وحدث/تواريخ حفظ تالفة.
// كل البيانات هنا وهمية للاختبار فقط.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/error_stats.dart';
import 'package:muaalem_app/error_stats_page.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/mutashabihat.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/tasmee_hiding.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wird.dart';

final _now = DateTime(2026, 12, 20, 12);

AnalysisJob _job({String jobId = 'job-1', DateTime? finishedAt}) => AnalysisJob(
  jobId: jobId,
  status: AnalysisJobStatus.succeeded,
  priority: AnalysisPriority.normal,
  overQuota: false,
  request: const AnalysisRequestEcho(
    surah: 2,
    ayahStart: 1,
    ayahEnd: 5,
    riwaya: 'hafs',
    durationSeconds: 60,
  ),
  report: const AnalysisReport(
    modelName: 'test-model',
    isFake: false,
    errors: [
      RecitationErrorReport(
        ayah: 2,
        type: 'nun_ikhfa',
        severity: 'medium',
        messageAr: 'ملحوظة اختبار وهمية.',
        messageEn: 'Fake test note.',
        wordIndex: 1,
        isFake: false,
        alignmentUncertain: false,
      ),
    ],
    warnings: [],
  ),
  error: null,
  audioDeleted: true,
  createdAt: null,
  startedAt: null,
  finishedAt: finishedAt,
);

/// مخزن إخفاء أول حفظ فيه معلّق: يحاكي حفظًا بطيئًا يهبط بعد
/// حفظ اختيار أحدث منه.
class _GatedHidingStore implements TasmeeHidingStore {
  final Completer<void> gate = Completer<void>();
  TasmeeHidingSettings stored = const TasmeeHidingSettings();
  int saves = 0;

  @override
  Future<TasmeeHidingSettings> load() async => stored;

  @override
  Future<void> save(TasmeeHidingSettings settings) async {
    saves++;
    if (saves == 1) await gate.future;
    stored = settings;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late WirdMushafIndex index;

  setUpAll(() async {
    data = await QuranData.load();
    index = WirdMushafIndex.fromData(data);
  });

  test('بحث السور: اسم عربي ولاتيني متناقضان لا يعيدان سورتين', () {
    expect(data.searchSurahs('الفاتحة baqara'), isEmpty);
    expect(data.searchSurahs('البقرة cow').map((s) => s.number), [
      2,
    ], reason: 'الاسمان معًا لسورة واحدة يطابقانها');
    expect(data.searchSurahs('الفاتحة').map((s) => s.number), contains(1));
    expect(data.searchSurahs('baqara').map((s) => s.number), [2]);
  });

  test('حالة المصحف المحلية بإصدار مستقبلي لا تُفسَّر كـv1', () {
    final future = LocalState.decode(
      jsonEncode({
        'v': 2,
        'lastPosition': {'surah': 2, 'ayah': 255},
        'bookmarks': ['2:255'],
        'memorized': ['1:1'],
        'futureField': true,
      }),
    );
    expect(future.lastPosition, isNull);
    expect(future.bookmarks, isEmpty);
    expect(future.memorized, isEmpty);
    // نوع إصدار شاذ كذلك، وغيابه وحده متسامح لبيانات أقدم.
    expect(
      LocalState.decode('{"v":"1","bookmarks":["1:1"]}').bookmarks,
      isEmpty,
    );
    expect(LocalState.decode('{"bookmarks":["1:1"]}').bookmarks, {
      const AyahPosition(surah: 1, ayah: 1),
    });
  });

  test('إحصاء الأخطاء: ساعة خادم شاذة لا تقصي الجلسة ولا تمحوها', () {
    for (final finishedAt in [
      _now.add(const Duration(days: 365)),
      DateTime(2200, 1, 1),
      DateTime(1990, 1, 1),
    ]) {
      final log = ErrorStatsLog();
      final outcome = log.recordAnalysisJob(
        _job(finishedAt: finishedAt),
        now: _now,
      );
      expect(outcome.recorded, isTrue);
      expect(log.sessions.single.at, _now);
      expect(log.records.single.at, _now);
      // تصمد بعد إعادة الفتح فلا تُسجَّل المهمة نفسها من جديد.
      final restored = ErrorStatsLog.decode(log.encode());
      expect(restored.sessions, hasLength(1));
      expect(restored.records, hasLength(1));
    }
    // اكتمال قديم مشروع يبقى بتاريخه.
    final old = ErrorStatsLog();
    old.recordAnalysisJob(
      _job(finishedAt: _now.subtract(const Duration(days: 40))),
      now: _now,
    );
    expect(old.sessions.single.at, _now.subtract(const Duration(days: 40)));
  });

  test('إحصاء الأخطاء: معرف مهمة أطول من سقف السجلّ يُرفض صراحة', () {
    final log = ErrorStatsLog();
    final outcome = log.recordAnalysisJob(
      _job(jobId: 'j' * 191, finishedAt: _now),
      now: _now,
    );
    expect(outcome.status, ErrorStatsRecordStatus.incomplete);
    expect(log.isEmpty, isTrue);
  });

  testWidgets('حفظ إعدادات الإخفاء متسلسل بترتيب الاختيار', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _GatedHidingStore();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TasmeeSessionView(
              data: data,
              hidingStore: store,
              devTunnelEnabled: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tasmeeHideMode-words')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tasmeeHideMode-firstWord')));
    await tester.pump();
    store.gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      store.stored.mode,
      TasmeeHideMode.firstWord,
      reason: 'الحفظ البطيء الأول لا يدهس الاختيار الأحدث',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('أزرار تقييم الحفظ تسمّي النطاق دلاليًا', (tester) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    final plan = HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 5),
      startDate: _now,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HifzTodayPage(data: data, plan: plan, today: _now),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.bySemanticsLabel(RegExp('الفاتحة.*١.*٥.*أنجزت السبق: متقن')),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('إحصاء الأخطاء: أزرار بسياقها وآية يدوية بأرقام عربية', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 9000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    final store = MemoryErrorStatsStore(
      ErrorStatsLog(
        records: [
          ErrorNoteRecord(
            id: 'manual-1',
            code: 'nun_ikhfa',
            surah: 2,
            ayah: 255,
            source: ErrorNoteSource.manual,
            at: _now,
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ErrorStatsPage(
          store: store,
          quran: data,
          tajweed: const TajweedData(lessons: [], attribution: 'test'),
          now: () => _now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel(RegExp('حذف هذه الملحوظة.*البقرة.*٢٥٥')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('درس:.*البقرة.*٢٥٥')), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(const ValueKey('errorStatsAddManual')),
    );
    await tester.tap(find.byKey(const ValueKey('errorStatsAddManual')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('errorStatsManualAyah')),
      '٥',
    );
    await tester.tap(find.byKey(const ValueKey('errorStatsManualSave')));
    await tester.pumpAndSettle();
    final restored = await store.load();
    expect(restored.records, hasLength(2));
    expect(restored.records.last.ayah, 5);
    handle.dispose();
  });

  test('بحث السور: رقمان متناقضان لا يُتجاهل أحدهما صامتًا', () {
    expect(data.searchSurahs('2 3'), isEmpty);
    expect(data.searchSurahs('٣ ٢'), isEmpty);
    expect(data.searchSurahs('surah 2 3'), isEmpty);
    // تكرار الرقم نفسه أو رقمه مع اسميه ليس تناقضًا.
    expect(data.searchSurahs('2 2').map((s) => s.number), [2]);
    expect(data.searchSurahs('البقرة 2 cow').map((s) => s.number), [2]);
  });

  test('المتشابهات: آية قصيرة بلا ثنائية مشتركة لا تضيع', () {
    // نصوص وهمية: القصيرة كلماتها كلها في الطويلة بترتيبها،
    // لكن بلا ثنائية متجاورة مشتركة؛ الدرجة فوق العتبة
    // الافتراضية في الاتجاهين، فلا يجوز أن يخفيها توليد المرشحين.
    final mini = QuranData.parse(
      jsonEncode({
        'surahs': [
          {
            'n': 1,
            'name': 'اختبار',
            'tname': 'Test',
            'ename': 'Test',
            'type': 'Meccan',
            'order': 1,
            'verses': ['نور هدى سلام', 'نور كتاب هدى دفتر سلام'],
          },
        ],
        'juzStarts': [
          [1, 1],
        ],
        'pageStarts': [
          [1, 1],
        ],
      }),
    );
    final miniIndex = MutashabihatIndex.build(mini);
    expect(miniIndex.similarTo(1, 1).map((m) => m.ayah), [2]);
    expect(miniIndex.similarTo(1, 2).map((m) => m.ayah), [1]);
  });

  test('الورد: صفحات يوم تالفة لا تكسر اتصال إعادة التوزيع', () {
    final plan = WirdPlan.byPagesPerDay(
      index: index,
      pagesPerDay: 20,
      startDate: DateTime(2026, 12, 1),
    ).completeCurrentDay();
    final json = jsonDecode(jsonEncode(plan.toJson())) as Map<String, dynamic>;
    final days = json['days'] as List<dynamic>;
    // إزاحة صفحات الأيام المتبقية صفحة للخلف: تجتاز فحوص الشكل
    // الحالية (رتيبة وعدد صفحات لا يتجاوز الآيات وآخرها ٦٠٤)
    // لكنها لا تصف مواضع الأيام في المصحف.
    for (var i = 1; i < days.length; i++) {
      final day = days[i] as Map<String, dynamic>;
      day['startPage'] = (day['startPage'] as int) - 1;
      if (i < days.length - 1) day['endPage'] = (day['endPage'] as int) - 1;
    }
    final restored = WirdPlan.fromJson(json)!;
    final rescheduled = restored.reschedule(
      index: index,
      strategy: WirdRescheduleStrategy.redistribute,
      today: DateTime(2026, 12, 10),
    );
    for (var i = 1; i < rescheduled.days.length; i++) {
      expect(
        rescheduled.days[i].startGlobal,
        rescheduled.days[i - 1].endGlobal + 1,
        reason: 'لا فجوة ولا تداخل بعد إعادة التوزيع',
      );
    }
    expect(rescheduled.days.last.endGlobal, 6235);
    // الفك بفهرس المصحف يصلح الصفحات المزاحة ويحفظ التقدم.
    final repaired = WirdPlan.decode(jsonEncode(json), index: index)!;
    expect(repaired.completedDays, 1);
    expect(repaired.days[1].startPage, 21);
    expect(repaired.days[1].endPage, 40);
  });

  test('الحفظ: حدث خارج أي نطاق محفوظ لا يصوّت ولا يبني سلسلة', () {
    final plan = HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 5),
      startDate: _now,
    ).completeSabaq(_now, ReviewOutcome.passed);
    final json = jsonDecode(jsonEncode(plan.toJson())) as Map<String, dynamic>;
    (json['events'] as List<dynamic>).add({
      'date': '2026-12-20',
      'chunk': 6000,
      'kind': 'manzil',
      'outcome': 'struggled',
    });
    final restored = HifzPlan.fromJson(index, json)!;
    expect(restored.events, hasLength(1));
    expect(restored.events.single.outcome, ReviewOutcome.passed);
  });

  test('الحفظ: تواريخ نطاق مستحيلة ترفض الخطة لا تُبنى عليها', () {
    final plan = HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 5),
      startDate: _now,
    ).completeSabaq(_now, ReviewOutcome.passed);
    Map<String, dynamic> tampered(void Function(Map<String, dynamic>) edit) {
      final json =
          jsonDecode(jsonEncode(plan.toJson())) as Map<String, dynamic>;
      edit((json['chunks'] as List<dynamic>).single as Map<String, dynamic>);
      return json;
    }

    // مراجعة قبل الحفظ، واستحقاق لا يتجاوز يوم الحفظ: لا عملية
    // شرعية (سبق/تقييم/ضمّ/دمج) تنتجهما.
    expect(
      HifzPlan.fromJson(index, tampered((c) => c['reviewed'] = '2026-12-19')),
      isNull,
    );
    expect(
      HifzPlan.fromJson(index, tampered((c) => c['due'] = '2026-12-20')),
      isNull,
    );
    expect(HifzPlan.fromJson(index, tampered((_) {})), isNotNull);
  });
}
