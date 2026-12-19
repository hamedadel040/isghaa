// SPDX-License-Identifier: AGPL-3.0-or-later
// متانة التسجيل والتسميع: رفض/سحب صلاحية الميكروفون، مقاطعة
// مكالمة/خروج من التطبيق أثناء التسجيل والتشغيل، انقطاع شبكة
// أثناء التحليل واستئناف متابعته، ملف تالف/فارغ/قصير، وإلغاء
// وإيقاف مؤقت واستئناف — كلها بوهمي وملفات مؤقتة، بلا جهاز
// حقيقي ولا شبكة ولا خدمة إنتاجية.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wav_audio.dart';

Uint8List _wavSeconds(double seconds) =>
    encodeWavPcm16(Int16List((seconds * kWavSampleRate).round()));

Future<File> _tempFile(List<int> bytes) async {
  final dir = await Directory.systemTemp.createTemp('isghaa_robust_');
  addTearDown(() => dir.delete(recursive: true));
  final file = File('${dir.path}/tasmee.wav');
  await file.writeAsBytes(bytes);
  return file;
}

void _expectTrilingual(RecordingController controller) {
  final ar = controller.messageFor(AppLanguage.ar);
  final en = controller.messageFor(AppLanguage.en);
  final id = controller.messageFor(AppLanguage.id);
  expect(ar, isNotNull);
  expect(en, isNotNull);
  expect(id, isNotNull);
  expect(en, isNot(ar), reason: 'English message must be translated');
  expect(id, isNot(ar), reason: 'Indonesian message must be translated');
  expect(en, isNot(id));
}

Future<void> _untilPhase(
  RecordingController controller,
  RecordingPhase phase,
) async {
  for (var i = 0; i < 100 && controller.phase != phase; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late QuranData quranData;
  setUpAll(() async => quranData = await QuranData.load());
  group('صلاحية الميكروفون', () {
    test('سحب الإذن بعد منحه: رسالة إذن لا خطأ خام ولا تسجيل', () async {
      final recorder = FakeRecorder();
      final controller = RecordingController(recorder: recorder);
      addTearDown(controller.dispose);
      expect(await recorder.requestPermission(), RecorderPermission.granted);
      recorder.simulatePermissionRevoked();

      expect(await controller.startRecording(), isFalse);
      expect(controller.phase, RecordingPhase.permissionDenied);
      expect(controller.hasLiveRecording, isFalse);
      expect(recorder.startCount, 0);
      _expectTrilingual(controller);
    });
  });

  group('إيقاف مؤقت واستئناف وإلغاء', () {
    test('الإيقاف المؤقت لا يُحسب في المنقضي والاستئناف يكمل', () async {
      final file = await _tempFile(_wavSeconds(3));
      final recorder = FakeRecorder(filePath: file.path);
      var now = DateTime(2026, 12, 19, 22);
      final controller = RecordingController(
        recorder: recorder,
        playback: FakePlayback(),
        clock: () => now,
      );
      addTearDown(controller.dispose);

      expect(await controller.startRecording(), isTrue);
      now = now.add(const Duration(seconds: 5));
      expect(await controller.pauseRecording(), isTrue);
      expect(controller.phase, RecordingPhase.paused);
      _expectTrilingual(controller);
      now = now.add(const Duration(minutes: 2));
      expect(controller.elapsed, const Duration(seconds: 5));

      expect(await controller.resumeRecording(), isTrue);
      expect(controller.phase, RecordingPhase.recording);
      now = now.add(const Duration(seconds: 3));
      expect(controller.elapsed, const Duration(seconds: 8));

      expect(await controller.stopRecording(), file.path);
      expect(controller.phase, RecordingPhase.recorded);
      expect(controller.elapsed, const Duration(seconds: 8));
      expect(recorder.pauseCount, 1);
      expect(recorder.resumeCount, 1);
    });

    test('الإلغاء يحذف ما كُتب ولا يبقي تسجيلًا للتحليل', () async {
      final file = await _tempFile(_wavSeconds(3));
      final recorder = FakeRecorder(filePath: file.path);
      final controller = RecordingController(
        recorder: recorder,
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);

      await controller.startRecording();
      expect(await controller.cancelRecording(), isTrue);
      expect(controller.phase, RecordingPhase.idle);
      expect(controller.hasRecording, isFalse);
      expect(controller.recordingPath, isNull);
      expect(recorder.cancelCount, 1);
      expect(recorder.isRecording, isFalse);
      _expectTrilingual(controller);
    });

    test('إلغاء بلا تسجيل حي لا يفعل شيئًا', () async {
      final controller = RecordingController(recorder: FakeRecorder());
      addTearDown(controller.dispose);
      expect(await controller.cancelRecording(), isFalse);
      expect(await controller.pauseRecording(), isFalse);
      expect(await controller.resumeRecording(), isFalse);
      expect(controller.phase, RecordingPhase.idle);
    });
  });

  group('مقاطعة أثناء التسجيل', () {
    test('مكالمة أنهت التسجيل من المنصة: الجزء الصالح محفوظ', () async {
      final file = await _tempFile(_wavSeconds(4));
      final recorder = FakeRecorder(filePath: file.path);
      final controller = RecordingController(
        recorder: recorder,
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);

      await controller.startRecording();
      recorder.simulateInterruption();
      await _untilPhase(controller, RecordingPhase.interrupted);

      expect(controller.phase, RecordingPhase.interrupted);
      expect(controller.hasRecording, isTrue);
      expect(controller.recordingPath, file.path);
      expect(controller.hasLiveRecording, isFalse);
      _expectTrilingual(controller);
      // العودة للتطبيق لا تستأنف الميكروفون وحدها.
      await controller.handleAppLifecycleState(AppLifecycleState.resumed);
      expect(recorder.isRecording, isFalse);
      expect(controller.phase, RecordingPhase.interrupted);
    });

    test('خروج من التطبيق أثناء التسجيل: حفظ آمن ورسالة', () async {
      final file = await _tempFile(_wavSeconds(4));
      final recorder = FakeRecorder(filePath: file.path);
      final controller = RecordingController(
        recorder: recorder,
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);

      await controller.startRecording();
      await controller.handleAppLifecycleState(AppLifecycleState.paused);
      expect(controller.phase, RecordingPhase.interrupted);
      expect(controller.hasRecording, isTrue);
      expect(recorder.stopCount, 1);
      _expectTrilingual(controller);
    });

    test('مقاطعة قطعت الكتابة: ملف تالف يُرفض ولا يُحلَّل', () async {
      final file = await _tempFile([82, 73, 70, 70, 1, 2, 3]);
      final recorder = FakeRecorder(filePath: file.path);
      final controller = RecordingController(
        recorder: recorder,
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);

      await controller.startRecording();
      recorder.simulateInterruption();
      await _untilPhase(controller, RecordingPhase.invalidRecording);

      expect(controller.phase, RecordingPhase.invalidRecording);
      expect(controller.hasRecording, isFalse);
      expect(controller.recordingPath, isNull);
      expect(controller.recordingProblem, WavRecordingProblem.corrupt);
      _expectTrilingual(controller);
    });

    test('مقاطعة أثناء التشغيل توقفه والتسجيل يبقى', () async {
      final file = await _tempFile(_wavSeconds(3));
      final playback = FakePlayback();
      final controller = RecordingController(
        recorder: FakeRecorder(filePath: file.path),
        playback: playback,
      );
      addTearDown(controller.dispose);

      await controller.startRecording();
      await controller.stopRecording();
      expect(await controller.playRecording(), isTrue);
      await controller.handleAppLifecycleState(AppLifecycleState.inactive);
      expect(playback.isPlaying, isFalse);
      expect(controller.phase, RecordingPhase.recorded);
      expect(controller.hasRecording, isTrue);
      _expectTrilingual(controller);
    });
  });

  group('ملف تالف/فارغ/قصير عند الإيقاف', () {
    for (final (name, bytes, problem) in [
      ('فارغ', <int>[], WavRecordingProblem.empty),
      ('تالف', [1, 2, 3, 4, 5], WavRecordingProblem.corrupt),
      ('قصير', _wavSeconds(0.4), WavRecordingProblem.tooShort),
    ]) {
      test('$name: لا اكتمال ولا مسار للتحليل ورسالة بثلاث لغات', () async {
        final file = await _tempFile(bytes);
        final controller = RecordingController(
          recorder: FakeRecorder(filePath: file.path),
          playback: FakePlayback(),
        );
        addTearDown(controller.dispose);

        await controller.startRecording();
        expect(await controller.stopRecording(), isNull);
        expect(controller.phase, RecordingPhase.invalidRecording);
        expect(controller.recordingProblem, problem);
        expect(controller.hasRecording, isFalse);
        expect(controller.recordingPath, isNull);
        _expectTrilingual(controller);
        // تسجيل جديد بعد الرفض يعمل ولا يحمل الحالة القديمة.
        expect(await controller.startRecording(), isTrue);
        expect(controller.phase, RecordingPhase.recording);
        await controller.cancelRecording();
      });
    }

    test('validateWavRecordingBytes يميز الحالات بلا صمت مرفوض', () {
      expect(validateWavRecordingBytes([]), WavRecordingProblem.empty);
      expect(
        validateWavRecordingBytes([82, 73, 70, 70]),
        WavRecordingProblem.corrupt,
      );
      expect(
        validateWavRecordingBytes(_wavSeconds(0.9)),
        WavRecordingProblem.tooShort,
      );
      // ثانيتان صمت تام: تمرّ، فلا يُرفض صوت خافت حقيقي بكشف تقريبي.
      expect(validateWavRecordingBytes(_wavSeconds(2)), isNull);
    });
  });

  group('تحليل: ملف غير صالح وانقطاع شبكة', () {
    test('تالف/قصير يُرفض قبل أي طلب شبكة', () async {
      var calls = 0;
      final client = AnalysisClient(
        baseUrl: Uri.parse('http://backend.test:8000'),
        httpClient: MockClient((_) async {
          calls++;
          return http.Response('{}', 500);
        }),
        apiToken: 'test-token',
      );
      addTearDown(client.close);
      for (final bytes in [
        <int>[],
        [1, 2, 3],
        _wavSeconds(0.3),
      ]) {
        final file = await _tempFile(bytes);
        await expectLater(
          client.submitRecording(
            filePath: file.path,
            surah: 1,
            ayahStart: 1,
            ayahEnd: 7,
          ),
          throwsArgumentError,
        );
      }
      expect(calls, 0);
    });

    test('انقطاع أثناء متابعة مهمة ثم إعادة: استئناف بلا رفع ثانٍ', () async {
      final file = await _tempFile(_wavSeconds(2));
      var uploads = 0;
      var polls = 0;
      http.Response json(Object body, int status) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
      );
      final client = AnalysisClient(
        baseUrl: Uri.parse('http://backend.test:8000'),
        httpClient: MockClient((request) async {
          if (request.url.path == '/v1/analyze') {
            uploads++;
            return json({
              'job_id': 'job-1',
              'status': 'queued',
              'priority': 'normal',
              'over_quota': false,
              'queue_position': 1,
              'poll_url': '/v1/jobs/job-1',
              'quota': null,
              'message_ar': '',
              'message_en': '',
            }, 202);
          }
          polls++;
          // أول متابعة تنقطع شبكتها، التالية تنجح: المهمة نفسها.
          if (polls == 1) throw const SocketException('offline');
          return json({
            'job_id': 'job-1',
            'status': 'succeeded',
            'priority': 'normal',
            'over_quota': false,
            'request': null,
            'result': {
              'model_name': 'fake',
              'is_fake': true,
              'warnings': <String>[],
              'errors': <dynamic>[],
            },
            'error': null,
            'audio_deleted': true,
            'created_at': null,
            'started_at': null,
            'finished_at': null,
          }, 200);
        }),
        apiToken: 'test-token',
        delay: (_) async {},
      );
      final controller = AnalysisController(client);
      addTearDown(controller.dispose);

      final first = await controller.analyzeRecording(
        filePath: file.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      // انقطاع عابر أثناء المتابعة قد يُعاد داخليًا أو يظهر خطأ
      // قابلًا للاستئناف؛ في الحالتين لا رفع ثانٍ أبدًا.
      if (first == null) {
        expect(controller.phase, AnalysisPhase.error);
        expect(controller.canRetryManually, isTrue);
        final second = await controller.analyzeRecording(
          filePath: file.path,
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        );
        expect(second?.status, AnalysisJobStatus.succeeded);
      } else {
        expect(first.status, AnalysisJobStatus.succeeded);
      }
      expect(controller.phase, AnalysisPhase.succeeded);
      expect(
        uploads,
        1,
        reason: 'resume must poll the same job, not re-upload',
      );
    });
  });

  group('ويدجت التسميع', () {
    testWidgets('أزرار إيقاف مؤقت/استئناف/إلغاء ومقاطعة دورة حياة', (
      tester,
    ) async {
      final data = quranData;
      final file = await tester.runAsync(() => _tempFile(_wavSeconds(3)));
      final recorder = FakeRecorder(filePath: file!.path);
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
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeRecordButton')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeRecordButton')));
      await tester.pump();
      expect(controller.phase, RecordingPhase.recording);
      expect(
        find.byKey(const ValueKey('tasmeePauseResumeRecording')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('tasmeeCancelRecording')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('tasmeePauseResumeRecording')),
      );
      await tester.pump();
      expect(controller.phase, RecordingPhase.paused);
      await tester.tap(
        find.byKey(const ValueKey('tasmeePauseResumeRecording')),
      );
      await tester.pump();
      expect(controller.phase, RecordingPhase.recording);

      // مكالمة/خروج: دورة حياة التطبيق تحفظ وتعلن، بلا استئناف.
      await tester.runAsync(() async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await _untilPhase(controller, RecordingPhase.interrupted);
      });
      await tester.pump();
      expect(controller.hasRecording, isTrue);
      expect(find.textContaining('مقاطعة'), findsWidgets);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(recorder.isRecording, isFalse);

      await tester.pumpWidget(const SizedBox());
    });
  });
}
