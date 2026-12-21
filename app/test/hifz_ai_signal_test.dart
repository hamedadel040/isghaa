import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/hifz_ai_signal.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/wird.dart';

// ربط نتائج تسميع AI بخطة الحفظ المتكيفة: المؤكد وحده يؤثر في
// الحمل، وغير المؤكد والتجريبي والجزئي لا يغيّرون شيئًا، والسقف
// والأرضية ومراجعة المستخدم تبقى، والشرح يميّز المصدر بلا لوم.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late WirdMushafIndex index;
  final day0 = DateTime(2026, 1, 1);
  DateTime day(int n) => day0.add(Duration(days: n));

  setUpAll(() async {
    data = await QuranData.load();
    index = WirdMushafIndex.fromData(data);
  });

  HifzPlan fresh() => HifzPlan.create(
    index: index,
    settings: HifzSettings(amountPerDay: 10),
    startDate: day0,
  );

  /// مهمة تحليل مكتملة مصنوعة بملخص v3 قابل للضبط.
  AnalysisJob job({
    String jobId = 'job-1',
    String riwaya = 'hafs',
    bool isFake = false,
    int certain = 0,
    int uncertain = 0,
    int? words = 100,
    double? coverage = 0.98,
    bool withSummary = true,
    bool uncertainFlagMissing = false,
    DateTime? finishedAt,
  }) {
    RecitationErrorReport error({required bool certainError}) =>
        RecitationErrorReport(
          ayah: 1,
          type: 'normal',
          severity: 'medium',
          messageAr: 'ملحوظة.',
          messageEn: 'A note.',
          wordIndex: certainError ? 0 : null,
          isFake: isFake,
          alignmentConfidence: certainError ? 0.9 : 0.0,
          alignmentUncertain: uncertainFlagMissing ? null : !certainError,
        );
    return AnalysisJob(
      jobId: jobId,
      status: AnalysisJobStatus.succeeded,
      priority: AnalysisPriority.normal,
      overQuota: false,
      request: AnalysisRequestEcho(
        surah: 2,
        ayahStart: 1,
        ayahEnd: 5,
        riwaya: riwaya,
        durationSeconds: 60,
      ),
      report: AnalysisReport(
        modelName: isFake ? 'fake-deterministic-v1' : 'muaalem',
        isFake: isFake,
        contractVersion: withSummary ? 3 : 2,
        errors: [
          for (var i = 0; i < certain; i++) error(certainError: true),
          for (var i = 0; i < uncertain; i++) error(certainError: false),
        ],
        warnings: const [],
        summary: withSummary
            ? AnalysisSummary(
                rangeAyahCount: 5,
                totalErrors: certain + uncertain,
                certainErrors: certain,
                uncertainErrors: uncertain,
                highSeverityCertainErrors: 0,
                referenceWordCount: words,
                coverageRatio: coverage,
              )
            : null,
      ),
      error: null,
      audioDeleted: true,
      createdAt: null,
      startedAt: null,
      finishedAt: finishedAt,
    );
  }

  group('اشتقاق الإشارة: المؤكد وحده يؤثر', () {
    test('إتقان مؤكد مكتمل التغطية يصبح إشارة إتقان', () {
      final signal = aiSignalFromJob(job(), date: day0);
      expect(signal?.outcome, ReviewOutcome.mastered);
    });

    test('تعثر بالأخطاء المؤكدة وحدها يصبح إشارة تعثر', () {
      // ١٠٠ كلمة: عتبة التعثر ٨ أخطاء مؤكدة.
      final signal = aiSignalFromJob(job(certain: 9), date: day0);
      expect(signal?.outcome, ReviewOutcome.struggled);
      // غير المؤكدة فوقها لا تمنع التعثر المثبت بالمؤكد وحده.
      final withUncertain = aiSignalFromJob(
        job(certain: 9, uncertain: 20),
        date: day0,
      );
      expect(withUncertain?.outcome, ReviewOutcome.struggled);
    });

    test('غير المؤكد وحده لا يخفف ولا يزيد: لا إشارة', () {
      // أخطاء كثيرة لكن كلها غير مؤكدة الإسناد.
      expect(aiSignalFromJob(job(uncertain: 30), date: day0), isNull);
      // صفر مؤكد مع شكّ واحد: لا إتقان يُستنتج.
      expect(aiSignalFromJob(job(uncertain: 1), date: day0), isNull);
    });

    test('التجريبي fake لا يؤثر أبدًا متقنًا أو متعثرًا', () {
      expect(aiSignalFromJob(job(isFake: true), date: day0), isNull);
      expect(
        aiSignalFromJob(job(isFake: true, certain: 50), date: day0),
        isNull,
      );
      final (_, feedback) = applyAiJobToPlan(
        fresh(),
        job(isFake: true),
        date: day0,
      );
      expect(feedback, AiPlanFeedback.experimentalIgnored);
    });

    test('غير حفص وبلا ملخص وتغطية مجهولة/منخفضة: لا إشارة', () {
      expect(aiSignalFromJob(job(riwaya: 'warsh'), date: day0), isNull);
      expect(aiSignalFromJob(job(withSummary: false), date: day0), isNull);
      expect(aiSignalFromJob(job(coverage: null), date: day0), isNull);
      // تلاوة جزئية على الأرجح: لا إتقان ولا تعثر.
      expect(aiSignalFromJob(job(coverage: 0.5), date: day0), isNull);
      expect(
        aiSignalFromJob(job(coverage: 0.5, certain: 50), date: day0),
        isNull,
      );
      // تغطية تكفي للتعثر المثبت لا للإتقان.
      expect(aiSignalFromJob(job(coverage: 0.85), date: day0), isNull);
      expect(
        aiSignalFromJob(job(coverage: 0.85, certain: 9), date: day0)?.outcome,
        ReviewOutcome.struggled,
      );
    });

    test('نطاق قصير ومنطقة وسطى ووسوم غائبة: لا إشارة', () {
      expect(aiSignalFromJob(job(words: 5), date: day0), isNull);
      expect(aiSignalFromJob(job(words: null), date: day0), isNull);
      // ٤ أخطاء مؤكدة في ١٠٠ كلمة: لا إتقان ولا تعثر.
      expect(aiSignalFromJob(job(certain: 4), date: day0), isNull);
      // نجاح: خطآن مؤكدان كحد أقصى (٢٪) بلا شك.
      expect(
        aiSignalFromJob(job(certain: 2), date: day0)?.outcome,
        ReviewOutcome.passed,
      );
      // ملخص يقول مؤكد لكن وسوم الأخطاء غائبة (باك إند قديم):
      // تناقض لا يُبنى عليه قرار.
      expect(
        aiSignalFromJob(
          job(certain: 9, uncertainFlagMissing: true),
          date: day0,
        ),
        isNull,
      );
    });
  });

  group('عقد العميل v3', () {
    test('يُقرأ الملخص ووسوم الثقة، والشاذ يُسقط الملخص', () {
      final report = AnalysisReport.fromJson({
        'model_name': 'm',
        'is_fake': false,
        'contract_version': 3,
        'warnings': <String>[],
        'summary': {
          'range_ayah_count': 5,
          'total_errors': 2,
          'certain_errors': 1,
          'uncertain_errors': 1,
          'high_severity_certain_errors': 0,
          'reference_word_count': 100,
          'coverage_ratio': 0.95,
        },
        'errors': [
          {
            'ayah': 1,
            'type': 'normal',
            'severity': 'low',
            'message_ar': 'أ',
            'message_en': 'a',
            'word_index': 0,
            'is_fake': false,
            'alignment_confidence': 0.9,
            'alignment_uncertain': false,
          },
          {
            'ayah': 2,
            'type': 'normal',
            'severity': 'low',
            'message_ar': 'ب',
            'message_en': 'b',
            'word_index': null,
            'is_fake': false,
            'alignment_confidence': 0.0,
            'alignment_uncertain': true,
          },
        ],
      });
      expect(report.summary?.certainErrors, 1);
      expect(report.summary?.coverageRatio, 0.95);
      expect(report.errors.first.isCertain, isTrue);
      expect(report.errors.last.isCertain, isFalse);

      // ملخص متناقض (مؤكد+غير مؤكد ≠ الكل) يُسقط كله.
      final bad = AnalysisReport.fromJson({
        'model_name': 'm',
        'is_fake': false,
        'contract_version': 3,
        'warnings': <String>[],
        'summary': {
          'range_ayah_count': 5,
          'total_errors': 9,
          'certain_errors': 1,
          'uncertain_errors': 1,
          'high_severity_certain_errors': 0,
          'reference_word_count': 100,
          'coverage_ratio': 0.95,
        },
        'errors': <Object>[],
      });
      expect(bad.summary, isNull);
    });
  });

  group('تكامل الخطة', () {
    HifzAiSignal signal(ReviewOutcome outcome, int onDay, String jobId) =>
        HifzAiSignal(date: day(onDay), outcome: outcome, jobId: jobId);

    test('تعثر AI متكرر عبر أيام يخفف ويزيد المراجعة بمصدر AI', () {
      var plan = fresh().completeSabaq(day0, ReviewOutcome.passed);
      plan = plan.recordAiSignal(signal(ReviewOutcome.struggled, 0, 'a'));
      plan = plan.recordAiSignal(signal(ReviewOutcome.struggled, 1, 'b'));
      expect(plan.adaptive.level, 0); // إشارتان لا تكفيان بعد.
      plan = plan.recordAiSignal(signal(ReviewOutcome.struggled, 2, 'c'));
      // ٣ تعثرات AI عبر ٣ أيام، ونصف النتائج فأكثر تعثر.
      expect(plan.adaptive.level, -1);
      expect(plan.adaptive.lastAdjustmentKind, HifzAdjustmentKind.lightened);
      expect(plan.adaptive.lastAdjustmentSource, HifzAdjustmentSource.ai);
      expect(plan.sabaqLoadFactor, closeTo(0.8, 1e-9));
      // المراجعة زادت لا نقصت، والتقدم كما هو.
      expect(plan.effectiveSabqiDays, 9);
      expect(plan.effectiveManzilCycleDays, 6);
      expect(plan.memorizedAyahs, 10);
      expect(plan.chunks.single.intervalDays, 1);
    });

    test('إتقان AI مستقر يزيد بسقف، والمراجعة لا تنقص عن اختيار المستخدم', () {
      var plan = fresh();
      for (var d = 0; d < 5; d++) {
        plan = plan.recordAiSignal(signal(ReviewOutcome.mastered, d, 'm$d'));
      }
      expect(plan.adaptive.level, 1);
      expect(plan.adaptive.lastAdjustmentSource, HifzAdjustmentSource.ai);
      expect(plan.sabaqLoadFactor, closeTo(1.2, 1e-9));
      // الزيادة لا تنقص المراجعة أبدًا.
      expect(plan.effectiveSabqiDays, plan.settings.sabqiDays);
      expect(plan.effectiveManzilCycleDays, plan.settings.manzilCycleDays);
      // سقف +٤٠٪ يبقى مهما تكرر الإتقان.
      for (var d = 7; d < 30; d++) {
        plan = plan.recordAiSignal(signal(ReviewOutcome.mastered, d, 'n$d'));
      }
      expect(plan.adaptive.level, HifzAdaptiveState.maxLevel);
      expect(plan.sabaqLoadFactor, closeTo(1.4, 1e-9));
    });

    test('أرضية ٤٠٪ تبقى مهما تكرر تعثر AI', () {
      var plan = fresh();
      for (var d = 0; d < 40; d++) {
        plan = plan.recordAiSignal(signal(ReviewOutcome.struggled, d, 's$d'));
      }
      expect(plan.adaptive.level, HifzAdaptiveState.minLevel);
      expect(plan.sabaqLoadFactor, closeTo(0.4, 1e-9));
    });

    test('مصدر مختلط ويدوي يُميَّزان في آخر تعديل', () {
      // يدوي وحده.
      var manual = fresh().completeSabaq(day0, ReviewOutcome.struggled);
      manual = manual.gradeChunk(0, ReviewOutcome.struggled, day(1));
      manual = manual.completeSabaq(day(1), ReviewOutcome.struggled);
      expect(manual.adaptive.lastAdjustmentSource, HifzAdjustmentSource.manual);
      // يدوي + AI معًا.
      var mixed = fresh().completeSabaq(day0, ReviewOutcome.struggled);
      mixed = mixed.recordAiSignal(signal(ReviewOutcome.struggled, 0, 'x'));
      mixed = mixed.recordAiSignal(signal(ReviewOutcome.struggled, 1, 'y'));
      mixed = mixed.gradeChunk(0, ReviewOutcome.struggled, day(1));
      expect(mixed.adaptive.level, -1);
      expect(mixed.adaptive.lastAdjustmentSource, HifzAdjustmentSource.mixed);
    });

    test(
      'لا تكرار: نفس النتيجة وإشارة ثانية في اليوم والتكييف متوقف والراحة',
      () {
        var plan = fresh();
        plan = plan.recordAiSignal(signal(ReviewOutcome.mastered, 0, 'same'));
        expect(
          identical(
            plan.recordAiSignal(signal(ReviewOutcome.mastered, 1, 'same')),
            plan,
          ),
          isTrue,
        );
        expect(
          identical(
            plan.recordAiSignal(signal(ReviewOutcome.struggled, 0, 'other')),
            plan,
          ),
          isTrue,
        );
        final off = fresh().withAdaptiveEnabled(false);
        expect(
          identical(
            off.recordAiSignal(signal(ReviewOutcome.mastered, 0, 'a')),
            off,
          ),
          isTrue,
        );
        final rest = fresh().withRestDay(day0, rest: true);
        expect(
          identical(
            rest.recordAiSignal(signal(ReviewOutcome.struggled, 0, 'a')),
            rest,
          ),
          isTrue,
        );
      },
    );

    test('إشارة AI لا تعلّم مهمة منجزة ولا تمسّ فواصل المراجعة', () {
      var plan = fresh().completeSabaq(day0, ReviewOutcome.passed);
      final chunkBefore = plan.chunks.single;
      plan = plan.recordAiSignal(signal(ReviewOutcome.struggled, 1, 'a'));
      expect(plan.chunks.single, chunkBefore);
      expect(plan.events, hasLength(1));
      expect(plan.tasksFor(day(1)).sabqi.single.done, isFalse);
    });

    test('حفظ JSON توافقي: إشارات ومصدر، وقديم بلا حقول يُقرأ', () {
      var plan = fresh();
      for (var d = 0; d < 3; d++) {
        plan = plan.recordAiSignal(signal(ReviewOutcome.struggled, d, 'j$d'));
      }
      final restored = HifzPlan.decode(index, plan.encode())!;
      expect(restored.aiSignals, plan.aiSignals);
      expect(restored.adaptive, plan.adaptive);
      expect(restored.adaptive.lastAdjustmentSource, HifzAdjustmentSource.ai);

      // نسخة قديمة: لا aiSignals ولا lastSource.
      final oldJson = plan.toJson()
        ..remove('aiSignals')
        ..['adaptive'] = (plan.adaptive.toJson()..remove('lastSource'));
      final old = HifzPlan.fromJson(index, oldJson)!;
      expect(old.aiSignals, isEmpty);
      expect(old.adaptive.lastAdjustmentSource, isNull);
      expect(old.adaptive.level, plan.adaptive.level);

      // إشارة تالفة ترفض الخطة كسائر البيانات.
      final badJson = plan.toJson();
      (badJson['aiSignals'] as List).add({'date': 'x'});
      expect(HifzPlan.fromJson(index, badJson), isNull);
    });

    test('applyAiJobToPlan: مسجل وغير مؤكد وبلا خطة', () {
      final (updated, recorded) = applyAiJobToPlan(fresh(), job(), date: day0);
      expect(recorded, AiPlanFeedback.recorded);
      expect(updated!.aiSignals, hasLength(1));

      final plan = fresh();
      final (same, uncertain) = applyAiJobToPlan(
        plan,
        job(uncertain: 5),
        date: day0,
      );
      expect(uncertain, AiPlanFeedback.uncertainIgnored);
      expect(identical(same, plan), isTrue);

      final (none, notRecorded) = applyAiJobToPlan(null, job(), date: day0);
      expect(none, isNull);
      expect(notRecorded, AiPlanFeedback.notRecorded);
    });

    test('اكتمال مستقبلي يُثبَّت على يوم الوصول وبائت لا يؤثر', () {
      // ساعة خادم متقدمة سنة: الإشارة بتاريخ الوصول، ولا تُقصّ
      // إشارة سابقة بتنظيف التسعين يومًا من تاريخ مستقبلي.
      // خطة بدأت قبل عشرة أيام وإشارة سابقة قبل خمسة: إشارة
      // قبل البدء تُرفض بحق (حارس انزياح الساعة) وإشارة ثانية
      // في اليوم نفسه تُرفض بحق (صوت واحد يوميًا)، والمقصود
      // هنا بقاء السابقة بعد تثبيت الاكتمال المستقبلي على يوم
      // الوصول لا قصّها بتنظيف التسعين من تاريخ مستقبلي.
      var plan =
          HifzPlan.create(
            index: index,
            settings: HifzSettings(amountPerDay: 10),
            startDate: day(-10),
          ).recordAiSignal(
            HifzAiSignal(
              date: day(-5),
              outcome: ReviewOutcome.passed,
              jobId: 'earlier',
            ),
          );
      final (updated, recorded) = applyAiJobToPlan(
        plan,
        job(jobId: 'future-clock', finishedAt: day(365)),
        date: day0,
      );
      expect(recorded, AiPlanFeedback.recorded);
      expect(updated!.aiSignals, hasLength(2));
      expect(updated.aiSignals.last.date, DateTime.utc(2026, 1, 1));

      // نتيجة اكتملت قبل نافذة التكييف كلها واستؤنفت اليوم:
      // لا تعديل رجعي التاريخ ولا أثر على حمل اليوم.
      plan = fresh();
      final (same, stale) = applyAiJobToPlan(
        plan,
        job(jobId: 'stale', certain: 9, finishedAt: day(-30)),
        date: day0,
      );
      expect(stale, AiPlanFeedback.notRecorded);
      expect(identical(same, plan), isTrue);
      expect(same!.aiSignals, isEmpty);
      expect(same.adaptive.level, 0);
    });
  });

  group('الواجهة', () {
    testWidgets('شرح التخفيف يذكر مصدر AI صراحة بلا لوم', (tester) async {
      var plan = fresh();
      for (var d = 0; d < 3; d++) {
        plan = plan.recordAiSignal(
          HifzAiSignal(
            date: day(d),
            outcome: ReviewOutcome.struggled,
            jobId: 'ui$d',
          ),
        );
      }
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        AppLanguageScope(
          language: AppLanguage.ar,
          child: MaterialApp(
            home: Scaffold(
              body: HifzTodayPage(data: data, plan: plan, today: day(3)),
            ),
          ),
        ),
      );
      expect(
        find.textContaining('نتائج تسميعك بالذكاء الاصطناعي المؤكدة'),
        findsOneWidget,
      );
      expect(find.textContaining('ولا شيء ضاع'), findsOneWidget);
    });
  });
}
