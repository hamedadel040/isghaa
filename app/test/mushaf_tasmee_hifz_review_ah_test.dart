// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة ah لطبقة مصحف/تسميع/حفظ: سباقات بدء التشغيل، رقاقة
// وضع الورد المختارة، أسابيع إحصاءات الأخطاء عبر التوقيت الصيفي،
// ويوم إشارة AI المحلي لا يوم UTC الخادم.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/error_stats.dart';
import 'package:muaalem_app/hifz_ai_signal.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wird.dart';

/// مشغل بدء تشغيله معلّق حتى يفتح الاختبار البوابة، كمنصة بطيئة:
/// `play` لا يكتمل ولا يعلن التشغيل إلا بعدها.
class _GatedPlayback implements PlaybackPort {
  final Completer<void> gate = Completer<void>();
  final StreamController<void> _complete = StreamController<void>.broadcast();
  bool _playing = false;
  String? _path;
  int playCount = 0;
  int stopCount = 0;

  @override
  bool get isPlaying => _playing;

  @override
  String? get currentPath => _path;

  @override
  Stream<void> get onComplete => _complete.stream;

  @override
  Future<void> play(String path) async {
    playCount++;
    await gate.future;
    _playing = true;
    _path = path;
  }

  @override
  Future<void> stop() async {
    stopCount++;
    _playing = false;
    _path = null;
  }

  @override
  Future<void> dispose() => _complete.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late WirdMushafIndex index;

  setUpAll(() async {
    data = await QuranData.load();
    index = WirdMushafIndex.fromData(data);
  });

  group('سباقات بدء تشغيل التسجيل', () {
    Future<(RecordingController, _GatedPlayback)> recorded() async {
      final playback = _GatedPlayback();
      final controller = RecordingController(
        recorder: FakeRecorder(),
        playback: playback,
      );
      addTearDown(controller.dispose);
      expect(await controller.startRecording(), isTrue);
      expect(await controller.stopRecording(), isNotNull);
      expect(controller.phase, RecordingPhase.recorded);
      return (controller, playback);
    }

    test('مقاطعة أثناء بدء التشغيل لا تترك صوتًا يعمل في الخلفية', () async {
      final (controller, playback) = await recorded();
      final playFuture = controller.playRecording();
      // خروج التطبيق/مكالمة قبل اكتمال بدء التشغيل على المنصة.
      await controller.handleInterruption();
      playback.gate.complete();
      expect(await playFuture, isFalse);
      expect(controller.phase, RecordingPhase.recorded);
      expect(playback.isPlaying, isFalse);
    });

    test('حذف أثناء بدء التشغيل لا يبعث مرحلة تشغيل لملف محذوف', () async {
      final (controller, playback) = await recorded();
      final playFuture = controller.playRecording();
      expect(await controller.deleteRecording(), isTrue);
      playback.gate.complete();
      expect(await playFuture, isFalse);
      expect(controller.phase, RecordingPhase.idle);
      expect(controller.hasRecording, isFalse);
      expect(playback.isPlaying, isFalse);
    });

    test('بدء تسجيل أثناء بدء التشغيل لا تدهسه مرحلة تشغيل متأخرة', () async {
      final (controller, playback) = await recorded();
      final playFuture = controller.playRecording();
      expect(await controller.startRecording(), isTrue);
      playback.gate.complete();
      expect(await playFuture, isFalse);
      expect(controller.phase, RecordingPhase.recording);
      expect(playback.isPlaying, isFalse);
      await controller.stopRecording();
    });

    test('ضغطة تشغيل ثانية أثناء بدء الأولى بلا أثر', () async {
      final (controller, playback) = await recorded();
      final playFuture = controller.playRecording();
      expect(await controller.playRecording(), isFalse);
      playback.gate.complete();
      expect(await playFuture, isTrue);
      expect(playback.playCount, 1);
      expect(controller.phase, RecordingPhase.playing);
    });
  });

  testWidgets('ضغط وضع ورد مختار أصلًا لا يعيد المقدار المضبوط', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WirdPage(data: data, today: DateTime(2026, 1, 1)),
        ),
      ),
    );
    // نموذج الإنشاء في صفحته المستقلة (منطق ختمة).
    await tester.tap(find.text('خطة ختمة جديدة'));
    await tester.pumpAndSettle();
    // المقدار الافتراضي ٣٠ يومًا؛ رفعه خطوة إلى ٣١.
    await tester.ensureVisible(find.byIcon(Icons.add_circle_outline));
    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.pump();
    expect(find.textContaining('٣١'), findsWidgets);
    // لمس رقاقة الوضع الحالي نفسه ليس تبديلًا.
    await tester.tap(find.text('مدة بالأيام'));
    await tester.pump();
    expect(find.textContaining('٣١'), findsWidgets);
  });

  test('أسابيع إحصاءات الأخطاء أيام تقويمية عبر انتقال التوقيت الصيفي', () {
    // ٢ مايو ٢٠٢٦ بعد بدء التوقيت الصيفي المصري (آخر جمعة أبريل):
    // طرح مدد ٢٤ ساعة من منتصف ليل محلي كان يزيح بداية الأسبوع
    // لساعة ٢٣:٠٠ من اليوم السابق فيُعرض تاريخ نهاية خاطئ ويُحسب
    // مساء اليوم السابق داخل الأسبوع. في منطقة بلا توقيت صيفي
    // يمر الاختبار قبل الإصلاح وبعده؛ الثابت المطلوب واحد.
    final summary = buildErrorStatsSummary(
      ErrorStatsLog(),
      now: DateTime(2026, 5, 2, 12),
    );
    expect(summary.weeks, hasLength(8));
    for (final week in summary.weeks) {
      expect(week.start.hour, 0, reason: 'بداية $week ليست منتصف ليل');
      expect(week.end.hour, 0);
      expect(
        DateTime.utc(week.end.year, week.end.month, week.end.day).difference(
          DateTime.utc(week.start.year, week.start.month, week.start.day),
        ),
        const Duration(days: 6),
      );
    }
    final last = summary.weeks.last;
    expect((last.end.year, last.end.month, last.end.day), (2026, 5, 2));
    expect((last.start.year, last.start.month, last.start.day), (2026, 4, 26));
  });

  test('إشارة AI تُؤرَّخ بيوم اكتمالها المحلي لا يوم UTC الخادم', () {
    // اكتمال ٢٢:٣٠ UTC هو بعد منتصف الليل محليًا في القاهرة
    // (+٢): يومه المحلي التالي ليوم UTC. الثابت: تاريخ الإشارة
    // هو اليوم المحلي للحظة الاكتمال أيًا كانت منطقة الجهاز.
    final finished = DateTime.utc(2026, 1, 1, 22, 30);
    final local = finished.toLocal();
    final plan = HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 10),
      startDate: DateTime.utc(2025, 12, 20),
    );
    final job = AnalysisJob(
      jobId: 'ah-tz',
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
      finishedAt: finished,
    );
    final (updated, feedback) = applyAiJobToPlan(plan, job, date: local);
    expect(feedback, AiPlanFeedback.recorded);
    expect(
      updated!.aiSignals.single.date,
      DateTime.utc(local.year, local.month, local.day),
    );
  });
}
