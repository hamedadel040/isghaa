// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة متخصص تسميع/تسجيل/تقرير أخطاء/ربط باك إند (2026-12-20):
// فشل إيقاف/إلغاء لا يحبس الميكروفون، مقاطعة أثناء عملية مشغولة
// لا تُسقَط، تقرير جلسة لا يُنسب لجلسة جديدة، تحذيرات آلية خام
// (فونيمات) لا تُعرض، ورد نفق لا يصدي النطاق لا يُقبل.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/dev_endpoint.dart';
import 'package:muaalem_app/error_report.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wav_audio.dart';

/// مسجل يفشل مرة واحدة في العملية المطلوبة ويبقى يسجّل على المنصة.
class _FailOnceRecorder extends FakeRecorder {
  _FailOnceRecorder(this.failOn);

  final String failOn;
  bool _failed = false;

  bool _shouldFail(String op) {
    if (op != failOn || _failed) return false;
    _failed = true;
    return true;
  }

  @override
  Future<void> pause() async {
    if (_shouldFail('pause')) throw StateError('platform pause failed');
    return super.pause();
  }

  @override
  Future<String?> stop() async {
    if (_shouldFail('stop')) throw StateError('platform stop failed');
    return super.stop();
  }

  @override
  Future<void> cancel() async {
    if (_shouldFail('cancel')) throw StateError('platform cancel failed');
    return super.cancel();
  }
}

/// مسجل ببوابات يدوية لمحاكاة سباقات المقاطعة مع عملية مشغولة.
class _GatedRecorder extends FakeRecorder {
  Completer<void>? permissionGate;
  Completer<void>? pauseGate;

  @override
  Future<RecorderPermission> requestPermission() async {
    final gate = permissionGate;
    if (gate != null) await gate.future;
    return super.requestPermission();
  }

  @override
  Future<void> pause() async {
    final gate = pauseGate;
    if (gate != null) await gate.future;
    return super.pause();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // تحميل الأصول خارج testWidgets: انتظاره داخل FakeAsync قبل
  // تسخين الكاش يعلّق الاختبار (نفس علة CI chunk 6).
  late QuranData data;
  setUpAll(() async {
    data = await QuranData.load();
  });

  group('فشل عملية والميكروفون حي لا يحبسه بلا زر إيقاف', () {
    for (final op in ['pause', 'stop', 'cancel']) {
      test('فشل $op يبقي الحالة حية ثم الإيقاف ينجح', () async {
        final recorder = _FailOnceRecorder(op);
        final controller = RecordingController(recorder: recorder);
        addTearDown(controller.dispose);
        expect(await controller.startRecording(), isTrue);

        final ok = switch (op) {
          'pause' => await controller.pauseRecording(),
          'stop' => await controller.stopRecording() != null,
          _ => await controller.cancelRecording(),
        };
        expect(ok, isFalse);
        expect(recorder.isRecording, isTrue);
        expect(
          controller.phase,
          RecordingPhase.recording,
          reason: 'مرحلة خطأ كانت تخفي زر الإيقاف والميكروفون مفتوح',
        );
        expect(controller.hasLiveRecording, isTrue);
        final ar = controller.messageFor(AppLanguage.ar)!;
        expect(controller.messageFor(AppLanguage.en), isNot(ar));
        expect(controller.messageFor(AppLanguage.id), isNot(ar));

        expect(await controller.stopRecording(), isNotNull);
        expect(controller.phase, RecordingPhase.recorded);
      });
    }
  });

  group('مقاطعة أثناء عملية مشغولة لا تُسقَط', () {
    test('انتهاء المنصة أثناء إيقاف مؤقت معلّق يحفظ ما كُتب', () async {
      final recorder = _GatedRecorder()..pauseGate = Completer<void>();
      final controller = RecordingController(recorder: recorder);
      addTearDown(controller.dispose);
      expect(await controller.startRecording(), isTrue);

      final pausing = controller.pauseRecording();
      // مكالمة أنهت التسجيل من المنصة أثناء انتظار الإيقاف المؤقت.
      recorder.simulateInterruption();
      recorder.pauseGate!.complete();
      expect(await pausing, isFalse);
      // المقاطعة المنتظرة تُنفَّذ بعد انتهاء العملية المشغولة.
      for (
        var i = 0;
        i < 50 && controller.phase != RecordingPhase.interrupted;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(controller.phase, RecordingPhase.interrupted);
      expect(controller.hasRecording, isTrue);
      expect(recorder.isRecording, isFalse);
    });

    test(
      'خروج من المقدمة أثناء طلب الإذن لا يبدأ تسجيلًا في الخلفية',
      () async {
        final recorder = _GatedRecorder()..permissionGate = Completer<void>();
        final controller = RecordingController(recorder: recorder);
        addTearDown(controller.dispose);

        final starting = controller.startRecording();
        await controller.handleAppLifecycleState(AppLifecycleState.paused);
        recorder.permissionGate!.complete();
        expect(await starting, isTrue);
        for (
          var i = 0;
          i < 50 && controller.phase != RecordingPhase.interrupted;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(
          controller.phase,
          RecordingPhase.interrupted,
          reason: 'البدء اكتمل بعد الخروج فأوقفته المقاطعة المنتظرة',
        );
        expect(recorder.isRecording, isFalse);
      },
    );
  });

  test('تسجيل أطول من حد التحليل يُعلن عند الإيقاف بثلاث لغات', () async {
    var now = DateTime(2026, 12, 20, 12);
    final controller = RecordingController(
      recorder: FakeRecorder(),
      clock: () => now,
    );
    addTearDown(controller.dispose);
    expect(await controller.startRecording(), isTrue);
    now = now.add(const Duration(seconds: 181));
    expect(await controller.stopRecording(), isNotNull);
    expect(controller.phase, RecordingPhase.recorded);
    final ar = controller.messageFor(AppLanguage.ar)!;
    expect(ar, contains('حد التحليل'));
    expect(controller.messageFor(AppLanguage.en), contains('analysis limit'));
    expect(controller.messageFor(AppLanguage.id), contains('batas analisis'));
  });

  group('عميل التحليل: حدود وسباقات', () {
    test('مدة NaN/سالبة تُرفض محليًا قبل أي طلب', () async {
      var called = false;
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: MockClient((_) async {
          called = true;
          return http.Response('{}', 202);
        }),
        apiToken: 'test-token',
      );
      for (final bad in [double.nan, double.infinity, 0.0, -1.0]) {
        await expectLater(
          client.submitBytes(
            bytes: const [1, 2, 3],
            filename: 'a.wav',
            surah: 1,
            ayahStart: 1,
            ayahEnd: 1,
            durationSeconds: bad,
          ),
          throwsArgumentError,
        );
      }
      expect(called, isFalse);
    });

    test('اسم ملف فارغ/محارف تحكم لا يصل multipart كما هو', () async {
      late http.BaseRequest seen;
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: MockClient((request) async {
          seen = request;
          return http.Response(
            jsonEncode({
              'job_id': 'job-1',
              'status': 'queued',
              'priority': 'normal',
              'over_quota': false,
              'queue_position': 1,
              'poll_url': '/v1/jobs/job-1',
            }),
            202,
            headers: {'content-type': 'application/json'},
          );
        }),
        apiToken: 'test-token',
      );
      await client.submitBytes(
        bytes: const [1],
        filename: '/tmp/\u0000\u001f',
        surah: 1,
        ayahStart: 1,
        ayahEnd: 1,
      );
      final body = (seen as http.Request).body;
      expect(body, contains('filename="recitation.wav"'));
      expect(body, isNot(contains('\u0000')));
    });

    test('متابعة بانتظار صفر لا تطرق الخادم بلا نوم', () async {
      var gets = 0;
      final delays = <Duration>[];
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: MockClient((_) async {
          gets++;
          return http.Response(
            jsonEncode({
              'job_id': 'job-1',
              'status': gets < 3 ? 'queued' : 'succeeded',
              'priority': 'normal',
              'over_quota': false,
              'audio_deleted': true,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
        apiToken: 'test-token',
        delay: (d) async => delays.add(d),
      );
      final job = await client.pollJob('job-1', interval: Duration.zero);
      expect(job.status, AnalysisJobStatus.succeeded);
      expect(delays, isNotEmpty);
      expect(
        delays.every((d) => d >= const Duration(milliseconds: 50)),
        isTrue,
      );
    });

    test('dispose/reset أثناء تحليل جارٍ لا يرمي ولا يخفي حالته', () async {
      final dir = await Directory.systemTemp.createTemp('isghaa_disp_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/tasmee.wav');
      await file.writeAsBytes(encodeWavPcm16(Int16List(32000)));
      final gate = Completer<void>();
      var gets = 0;
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: MockClient((request) async {
          if (request.method == 'POST') {
            return http.Response(
              jsonEncode({
                'job_id': 'job-1',
                'status': 'queued',
                'priority': 'normal',
                'over_quota': false,
                'queue_position': 1,
                'poll_url': '/v1/jobs/job-1',
              }),
              202,
              headers: {'content-type': 'application/json'},
            );
          }
          gets++;
          if (gets == 1) {
            return http.Response(
              jsonEncode({
                'job_id': 'job-1',
                'status': 'queued',
                'priority': 'normal',
                'over_quota': false,
                'audio_deleted': false,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          await gate.future;
          return http.Response(
            jsonEncode({
              'job_id': 'job-1',
              'status': 'succeeded',
              'priority': 'normal',
              'over_quota': false,
              'audio_deleted': true,
              'result': {
                'model_name': 'm',
                'is_fake': false,
                'errors': <dynamic>[],
                'warnings': <dynamic>[],
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
        apiToken: 'test-token',
        pollInterval: const Duration(milliseconds: 10),
        delay: (_) async {},
      );
      final controller = AnalysisController(client);
      final analyzing = controller.analyzeRecording(
        filePath: file.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 1,
      );
      for (var i = 0; i < 100 && gets < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(controller.isBusy, isTrue);
      controller.reset();
      expect(
        controller.phase,
        isNot(AnalysisPhase.idle),
        reason: 'reset أثناء المتابعة كان يخفي تحليلًا جاريًا',
      );
      controller.dispose();
      gate.complete();
      final job = await analyzing;
      expect(job?.status, AnalysisJobStatus.succeeded);
    });
  });

  test('تحذيرات آلية خام لا تُعرض وإشعار AI يبقى بنصه', () async {
    final quran = await QuranData.load();
    final report = TasmeeErrorReport.fromAnalysis(
      report: const AnalysisReport(
        modelName: 'm',
        isFake: false,
        errors: [],
        warnings: [
          'AI_ADVISORY_AR: إشعار إلزامي للمستخدم.',
          'PREDICTED_PHONEMES: raw-user-phonemes',
          'REFERENCE_PHONEMES: raw-reference',
          'FAKE_RESULT: machine note',
          'WORD_POSITION_UNCERTAIN: 2 error(s)',
          'تحذير بشري عادي يبقى.',
        ],
      ),
      surah: 1,
      quran: quran,
      ayahStart: 1,
      ayahEnd: 1,
    );
    expect(report.warnings, [
      'إشعار إلزامي للمستخدم.',
      'تحذير بشري عادي يبقى.',
    ]);
  });

  group('نفق التطوير: نسبة النتيجة وعددها', () {
    test('نتيجة لا تصدي نطاق الطلب تُرفض غامضة بلا إعادة يدوية', () async {
      final client = DevTunnelClient(
        const DevEndpointSettings(
          baseUrl: 'https://tunnel.example.invalid',
          apiKey: 'test-key',
        ),
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'ok': true,
              'surah': 2,
              'ayah_start': 1,
              'ayah_end': 7,
              'riwaya': 'hafs',
              'errors': <dynamic>[],
              'error_count': 0,
            }),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      addTearDown(client.close);
      await expectLater(
        client.analyzeBytes(
          bytes: const [1],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        ),
        throwsA(
          isA<AnalysisClientException>()
              .having((e) => e.mayHaveReachedServer, 'mayHave', isTrue)
              .having((e) => e.canRetryManually, 'canRetry', isFalse),
        ),
      );
    });

    test('error_count متناقض مع القائمة لا يكذّب العرض', () {
      final result = DevAnalysisResult.fromJson({
        'ok': true,
        'surah': 1,
        'ayah_start': 1,
        'ayah_end': 1,
        'riwaya': 'hafs',
        'error_count': 0,
        'errors': [
          {'error_type': 'tajweed', 'speech_error_type': 'delete'},
        ],
        'advisory_ar': 'x' * 5000,
      });
      expect(result.errorCount, 1);
      expect(result.advisoryAr.runes.length, lessThanOrEqualTo(1001));
    });
  });

  testWidgets('تقرير تحليل جلسة لا يظهر منسوبًا لجلسة جديدة بدأت أثناءه', (
    tester,
  ) async {
    late Directory dir;
    late File file;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('isghaa_misattr_');
      file = File('${dir.path}/tasmee.wav');
      await file.writeAsBytes(encodeWavPcm16(Int16List(32000)));
    });
    final gate = Completer<void>();
    var gets = 0;
    final analysis = AnalysisController(
      AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: MockClient((request) async {
          if (request.method == 'POST') {
            return http.Response(
              jsonEncode({
                'job_id': 'job-1',
                'status': 'queued',
                'priority': 'normal',
                'over_quota': false,
                'queue_position': 1,
                'poll_url': '/v1/jobs/job-1',
              }),
              202,
              headers: {'content-type': 'application/json'},
            );
          }
          gets++;
          if (gets == 1) {
            return http.Response(
              jsonEncode({
                'job_id': 'job-1',
                'status': 'running',
                'priority': 'normal',
                'over_quota': false,
                'audio_deleted': false,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          await gate.future;
          return http.Response(
            jsonEncode({
              'job_id': 'job-1',
              'status': 'succeeded',
              'priority': 'normal',
              'over_quota': false,
              'audio_deleted': true,
              'request': {
                'surah': 1,
                'ayah_start': 1,
                'ayah_end': 7,
                'riwaya': 'hafs',
                'duration_seconds': 2.0,
              },
              'result': {
                'model_name': 'm',
                'is_fake': false,
                'errors': [
                  {
                    'ayah': 1,
                    'type': 'madd_tabii',
                    'severity': 'low',
                    'message_ar': 'ملحوظة جلسة أولى مميزة',
                    'message_en': 'first session note',
                    'word_index': 0,
                    'is_fake': false,
                  },
                ],
                'warnings': <dynamic>[],
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
        apiToken: 'test-token',
        pollInterval: const Duration(milliseconds: 10),
        delay: (_) async {},
      ),
    );
    final recording = RecordingController(
      recorder: FakeRecorder(filePath: file.path),
      playback: FakePlayback(),
    );
    addTearDown(() async {
      recording.dispose();
      analysis.dispose();
      await dir.delete(recursive: true);
    });
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TasmeeSessionView(
            data: data,
            recordingController: recording,
            analysisController: analysis,
            devEndpointStore: MemoryDevEndpointStore(),
          ),
        ),
      ),
    );
    await tester.pump();

    Future<void> tapKey(String key) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
    }

    await tapKey('tasmeeStartSession');
    await tapKey('tasmeeRecordButton');
    await tapKey('tasmeeRecordButton');
    for (
      var i = 0;
      i < 50 && find.byKey(const ValueKey('tasmeeAnalyze')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(recording.hasRecording, isTrue);
    await tapKey('tasmeeAnalyze');
    for (var i = 0; i < 50 && gets < 2; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(analysis.isBusy, isTrue);

    // إنهاء وبدء جلسة جديدة أثناء متابعة التحليل.
    await tapKey('tasmeeFinishSession');
    await tapKey('tasmeeNewSession');
    await tapKey('tasmeeStartSession');

    gate.complete();
    for (var i = 0; i < 50 && analysis.phase != AnalysisPhase.succeeded; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(analysis.phase, AnalysisPhase.succeeded);
    await tester.pump();
    expect(
      find.textContaining('ملحوظة جلسة أولى مميزة'),
      findsNothing,
      reason: 'تقرير التسجيل القديم لا يُعرض على آيات الجلسة الجديدة',
    );
    expect(find.byType(ErrorReportView), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });
}
