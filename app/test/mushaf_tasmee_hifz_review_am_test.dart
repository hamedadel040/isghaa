// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة متخصص مصحف/تسميع/حفظ (حزمة am): حفظ كاذب متبقٍّ في
// مسارين لخطة الحفظ كانا يتجاهلان `false` من SharedPreferences
// (إشارة AI تُعلن «سُجّلت» وهي لم تصل القرص، وخطة منشأة من
// اختيارات الإعداد تُعرض محفوظة بلا إعلان فشل)، وبطاقة «أكمل
// القراءة» تموت صامتة عند فشل تحميلها بلا خطأ ولا إعادة محاولة.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/hifz_ai_signal.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  /// قناة تفضيلات بذاكرة اختبار: [initial] بمفاتيح بلا بادئة،
  /// وكتابة مفتاح الخطة ترجع [planWriteSucceeds] كما يفعل
  /// القرص حين يرفض الكتابة دون رمي.
  void mockPrefs({
    Map<String, Object> initial = const {},
    bool planWriteSucceeds = true,
    bool readsThrow = false,
  }) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (readsThrow && call.method == 'getAll') {
        throw PlatformException(code: 'io', message: 'disk');
      }
      return switch (call.method) {
        'getAll' => {
          for (final e in initial.entries) 'flutter.${e.key}': e.value,
        },
        'setString' =>
          (call.arguments as Map)['key'] == 'flutter.$kHifzPlanKey'
              ? planWriteSucceeds
              : true,
        'remove' => true,
        _ => null,
      };
    });
    SharedPreferences.resetStatic();
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      SharedPreferences.resetStatic();
    });
  }

  AnalysisJob masteredJob() => const AnalysisJob(
    jobId: 'job-am-1',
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

  test('إشارة AI: كتابة خطة بـfalse لا تُعلن مسجلة', () async {
    final plan = HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 10),
      startDate: DateTime.now(),
    );
    mockPrefs(initial: {kHifzPlanKey: plan.encode()}, planWriteSucceeds: false);
    final feedback = await feedAiResultToHifzPlan(masteredJob());
    expect(
      feedback,
      AiPlanFeedback.notRecorded,
      reason: 'إشارة لم تصل القرص لا تُقدَّم للمستخدم كأنها سُجّلت في خطته',
    );
  });

  test('إشارة AI: كتابة ناجحة تُعلن مسجلة كما كانت', () async {
    final plan = HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 10),
      startDate: DateTime.now(),
    );
    mockPrefs(initial: {kHifzPlanKey: plan.encode()});
    expect(
      await feedAiResultToHifzPlan(masteredJob()),
      AiPlanFeedback.recorded,
    );
  });

  testWidgets('خطة إعداد فشل حفظها تُعلن الفشل ولا تدّعي الحفظ', (
    tester,
  ) async {
    const profile = OnboardingProfile(
      goal: OnboardingGoal.juzAmma,
      level: OnboardingLevel.advanced,
      riwaya: OnboardingRiwaya.hafs,
      wird: OnboardingWird.none,
    );
    mockPrefs(
      initial: {kOnboardingProfileKey: profile.encode()},
      planWriteSucceeds: false,
    );
    tester.view.physicalSize = const Size(1000, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ProgressPage(palette: Palette.dawn)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.textContaining('تعذّر الحفظ على هذا الجهاز'),
      findsOneWidget,
      reason: 'خطة لم تصل القرص لا تُعرض محفوظة بصمت',
    );
    // الخطة نفسها معروضة رغم الفشل: أول تقييم يحفظها كاملة،
    // فلا يُحبس المستخدم في شاشة خطأ بلا خطة.
    expect(find.textContaining('النبإ'), findsWidgets);
  });

  testWidgets('بطاقة أكمل القراءة: فشل التحميل خطأ معلن قابل لإعادة المحاولة', (
    tester,
  ) async {
    mockPrefs(readsThrow: true);
    tester.view.physicalSize = const Size(1000, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(palette: Palette.dawn, onGo: (_) {}),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.textContaining('تعذّر تحميل بيانات المصحف المحلية'),
      findsOneWidget,
      reason: 'بطاقة ميتة بنص «ابدأ» توحي أن لا موضع محفوظًا أصلًا',
    );
    // زال الفشل وضغط البطاقة يعيد التحميل فعلًا لا يبقى الخطأ.
    mockPrefs();
    await tester.tap(find.textContaining('تعذّر تحميل بيانات المصحف المحلية'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('ابدأ من سورة الفاتحة'), findsOneWidget);
  });
}
