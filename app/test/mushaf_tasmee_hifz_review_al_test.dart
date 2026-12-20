// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة مصحف/تسميع/حفظ al: حدث داخل نطاق مدمج لا يُقيَّم
// ثانية، سبق محفوظ اليوم/مؤرخ لاحقًا بلا أزرار ميتة، حذف
// تسجيل فاشل لا يقطع نسبته لجلسته، ملف مرفوض فشل حذفه
// التلقائي يبقى قابلًا للحذف اليدوي، وملخص AI متناقض
// العدّادات لا يصنع إشارة إتقان.
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/hifz_ai_signal.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wav_audio.dart';
import 'package:muaalem_app/wird.dart';

class _FlakyDeleteRecorder extends FakeRecorder {
  _FlakyDeleteRecorder({required super.filePath});

  bool failDelete = false;

  @override
  Future<bool> deleteRecording(String path) async {
    deleteCount++;
    if (failDelete) throw StateError('delete failed');
    final file = File(path);
    if (await file.exists()) await file.delete();
    return true;
  }
}

Uint8List _wavSeconds(double seconds) =>
    encodeWavPcm16(Int16List((seconds * kWavSampleRate).round()));

Future<File> _tempFile(List<int> bytes) async {
  final dir = await Directory.systemTemp.createTemp('isghaa_al_');
  addTearDown(() => dir.delete(recursive: true));
  final file = File('${dir.path}/tasmee.wav');
  await file.writeAsBytes(bytes);
  return file;
}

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

  HifzPlan fresh({Set<AyahPosition> memorized = const {}}) => HifzPlan.create(
    index: index,
    settings: HifzSettings(amountPerDay: 10),
    startDate: day0,
    memorized: memorized,
  );

  group('خطة الحفظ: حدث داخل النطاق وسبق محجوز', () {
    test('حدث منزل داخل نطاق مدمج يجعله منجزًا ويمنع تقييمًا ثانيًا', () {
      final absorbed = fresh(
        memorized: {for (var g = 0; g < 30; g++) index.positionAt(g)},
      );
      final json = absorbed.toJson();
      final chunks = (json['chunks'] as List).cast<Map<String, dynamic>>();
      // اتحاد النطاقات الثلاثة كما ينتجه دمج مزامنة متداخل،
      // وحدث اليوم يبدأ عند بداية النطاق الأوسط الأصلي.
      json['chunks'] = [
        {...chunks.first, 'e': 29},
      ];
      json['events'] = [
        {
          'date': '2026-01-01',
          'chunk': 10,
          'kind': 'manzil',
          'outcome': 'passed',
        },
      ];
      final plan = HifzPlan.fromJson(index, json)!;

      final manzil = plan.tasksFor(day0).manzil;
      expect(manzil, hasLength(1));
      expect(manzil.single.done, isTrue);
      expect(
        identical(plan.gradeChunk(0, ReviewOutcome.mastered, day0), plan),
        isTrue,
      );
    });

    test('سبق محفوظ اليوم بلا حدث يظهر منجزًا لا بأزرار ميتة', () {
      final completed = fresh().completeSabaq(day0, ReviewOutcome.passed);
      final json = completed.toJson()..['events'] = <dynamic>[];
      final plan = HifzPlan.fromJson(index, json)!;

      final sabaq = plan.tasksFor(day0).sabaq!;
      expect(sabaq.startGlobal, 0);
      expect(sabaq.done, isTrue);
    });

    test('درس مؤرخ لاحقًا يحجز سبق اليوم ويظهر منجزًا', () {
      final plan = fresh().completeSabaq(day(1), ReviewOutcome.passed);

      final sabaq = plan.tasksFor(day0).sabaq!;
      expect(sabaq.startGlobal, 0);
      expect(sabaq.done, isTrue);
      expect(
        identical(plan.completeSabaq(day0, ReviewOutcome.mastered), plan),
        isTrue,
      );
    });
  });

  group('إشارة AI: عدّادات متناقضة', () {
    test('ملخص ينفي غير المؤكد وأخطاؤه تحمله: لا إشارة إتقان', () {
      final job = AnalysisJob(
        jobId: 'job-al',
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
          errors: [
            RecitationErrorReport(
              ayah: 1,
              type: 'normal',
              severity: 'medium',
              messageAr: 'ملحوظة.',
              messageEn: 'A note.',
              wordIndex: null,
              isFake: false,
              alignmentConfidence: 0.0,
              alignmentUncertain: true,
            ),
          ],
          warnings: [],
          summary: AnalysisSummary(
            rangeAyahCount: 5,
            totalErrors: 1,
            certainErrors: 0,
            // متناقض: الخطأ الوحيد غير مؤكد الإسناد.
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

      expect(aiSignalFromJob(job, date: day0), isNull);
    });
  });

  group('ملف تسجيل متبقٍّ بعد فشل حذفه', () {
    test('ملف مرفوض فشل حذفه يبقى قابلًا للحذف اليدوي', () async {
      final file = await _tempFile([1, 2, 3, 4, 5]);
      final recorder = _FlakyDeleteRecorder(filePath: file.path)
        ..failDelete = true;
      final controller = RecordingController(
        recorder: recorder,
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);

      expect(await controller.startRecording(), isTrue);
      expect(await controller.stopRecording(), isNull);
      expect(controller.phase, RecordingPhase.invalidRecording);
      expect(controller.hasInvalidRecordingFile, isTrue);
      expect(await file.exists(), isTrue);

      // تسجيل جديد لا يُيتم الملف المتبقي.
      expect(await controller.startRecording(), isTrue);
      expect(controller.hasInvalidRecordingFile, isTrue);
      expect(await controller.stopRecording(), isNull);
      expect(controller.hasInvalidRecordingFile, isTrue);

      recorder.failDelete = false;
      expect(await controller.deleteInvalidRecordingFiles(), isTrue);
      expect(controller.hasInvalidRecordingFile, isFalse);
      expect(await file.exists(), isFalse);
    });

    test('إلغاء فشل حذف ملفه يعلن البقاء لا الحذف', () async {
      final file = await _tempFile(_wavSeconds(3));
      final recorder = _FlakyDeleteRecorder(filePath: file.path)
        ..failDelete = true;
      final controller = RecordingController(
        recorder: recorder,
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);

      expect(await controller.startRecording(), isTrue);
      expect(await controller.cancelRecording(), isTrue);
      expect(controller.hasInvalidRecordingFile, isTrue);
      expect(controller.messageAr, contains('تعذّر حذف ملفه'));

      recorder.failDelete = false;
      expect(await controller.deleteInvalidRecordingFiles(), isTrue);
      expect(await file.exists(), isFalse);
    });
  });

  group('ويدجت التسميع: حذف فاشل وملف متبقٍّ', () {
    // إيقاف/حذف التسجيل يلمس ملفًا حقيقيًا: IO لا يتقدم في
    // منطقة الزمن الوهمي، فيُنتظر داخل runAsync ثم يُبنى.
    Future<void> tapIo(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.runAsync(() async {
        await tester.tap(finder);
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump();
    }

    Future<RecordingController> pumpSession(
      WidgetTester tester,
      _FlakyDeleteRecorder recorder,
    ) async {
      final controller = RecordingController(
        recorder: recorder,
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TasmeeSessionView(
              data: data,
              recordingController: controller,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      return controller;
    }

    testWidgets('حذف فاشل يبقي التسجيل منسوبًا لجلسته', (tester) async {
      final file = await tester.runAsync(() => _tempFile(_wavSeconds(3)));
      final recorder = _FlakyDeleteRecorder(filePath: file!.path);
      final controller = await pumpSession(tester, recorder);

      await tapIo(tester, find.byKey(const ValueKey('tasmeeRecordButton')));
      await tapIo(tester, find.byKey(const ValueKey('tasmeeRecordButton')));
      expect(controller.hasRecording, isTrue);

      recorder.failDelete = true;
      await tapIo(tester, find.byKey(const ValueKey('tasmeeDeleteRecording')));

      expect(controller.hasRecording, isTrue);
      expect(find.textContaining('جلسة سابقة'), findsNothing);
      expect(
        find.byKey(const ValueKey('tasmeeDeleteRecording')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('زر حذف الملف المتبقي يظهر ويحذف فعلًا', (tester) async {
      final file = await tester.runAsync(() => _tempFile([1, 2, 3, 4, 5]));
      final recorder = _FlakyDeleteRecorder(filePath: file!.path)
        ..failDelete = true;
      final controller = await pumpSession(tester, recorder);

      await tapIo(tester, find.byKey(const ValueKey('tasmeeRecordButton')));
      await tapIo(tester, find.byKey(const ValueKey('tasmeeRecordButton')));
      expect(controller.hasInvalidRecordingFile, isTrue);
      expect(
        find.byKey(const ValueKey('tasmeeDeleteInvalidRecording')),
        findsOneWidget,
      );

      recorder.failDelete = false;
      await tapIo(
        tester,
        find.byKey(const ValueKey('tasmeeDeleteInvalidRecording')),
      );

      expect(controller.hasInvalidRecordingFile, isFalse);
      expect(
        find.byKey(const ValueKey('tasmeeDeleteInvalidRecording')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });
}
