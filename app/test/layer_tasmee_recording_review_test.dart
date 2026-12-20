// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة متخصص تسجيل/تسميع/تقرير أخطاء (2026-12-20):
// 1) فشل بدء تسجيل جديد (إذن سُحب) في جلسة جديدة لا ينسب تسجيل
//    الجلسة السابقة لنطاقها ولا يجعله قابلًا للتحليل عليه.
// 2) رد خادم مشوّه الأنواع (رقم مكان نص، خريطة مكان قائمة) لا
//    ينهار باستثناء خام؛ يمر بمسار «رد غير مفهوم» أو غياب الحقل.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/dev_endpoint.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wav_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // تحميل الأصول (rootBundle/IO حقيقي) خارج جسم testWidgets:
  // انتظاره داخل منطقة FakeAsync يعلّق الاختبار للأبد (CI chunk 6).
  late QuranData data;
  setUpAll(() async {
    data = await QuranData.load();
  });

  testWidgets(
    'فشل بدء تسجيل بعد سحب الإذن لا ينسب تسجيل جلسة سابقة للجلسة الجديدة',
    (tester) async {
      late Directory dir;
      late File file;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('isghaa_stale_rec_');
        file = File('${dir.path}/tasmee.wav');
        await file.writeAsBytes(encodeWavPcm16(Int16List(32000)));
      });
      final recorder = FakeRecorder(filePath: file.path);
      final recording = RecordingController(
        recorder: recorder,
        playback: FakePlayback(),
      );
      final analysis = AnalysisController(
        AnalysisClient(baseUrl: Uri.parse('https://example.invalid')),
      );
      addTearDown(() async {
        recording.dispose();
        analysis.dispose();
        await dir.delete(recursive: true);
      });
      tester.view.physicalSize = const Size(1200, 2600);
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

      Future<void> tapRecordAndSettle() async {
        await tester.ensureVisible(
          find.byKey(const ValueKey('tasmeeRecordButton')),
        );
        await tester.tap(find.byKey(const ValueKey('tasmeeRecordButton')));
        await tester.pump();
      }

      // جلسة أولى: تسجيل مكتمل منسوب لها.
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      await tapRecordAndSettle();
      expect(recorder.isRecording, isTrue);
      await tapRecordAndSettle();
      for (
        var i = 0;
        i < 30 &&
            find.byKey(const ValueKey('tasmeeAnalyze')).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(recording.hasRecording, isTrue);

      // إنهاء ثم جلسة جديدة بنفس النطاق: التحليل معطّل بسبب ظاهر.
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeFinishSession')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeFinishSession')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeNewSession')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeNewSession')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('tasmeeAnalyze')));
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('tasmeeAnalyze')))
            .onPressed,
        isNull,
      );

      // سُحب إذن الميكروفون: ضغطة تسجيل جديدة تفشل، والتسجيل
      // السابق يبقى تسجيل جلسته — لا يصير قابلًا للتحليل هنا.
      recorder.simulatePermissionRevoked();
      await tapRecordAndSettle();
      await tester.pump();
      expect(recording.phase, RecordingPhase.permissionDenied);
      expect(recording.hasRecording, isTrue);
      await tester.ensureVisible(find.byKey(const ValueKey('tasmeeAnalyze')));
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('tasmeeAnalyze')))
            .onPressed,
        isNull,
        reason: 'تسجيل جلسة سابقة لا يُحلَّل على نطاق جلسة لم يُسجَّل فيها',
      );
      expect(find.textContaining('هذا التسجيل من جلسة سابقة'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    },
  );

  group('رد خادم مشوّه الأنواع لا ينهار بتحويل قسري', () {
    AnalysisClient clientReturning(Map<String, dynamic> body, int status) =>
        AnalysisClient(
          baseUrl: Uri.parse('https://backend.test'),
          httpClient: MockClient(
            (_) async => http.Response(
              jsonEncode(body),
              status,
              headers: {'content-type': 'application/json'},
            ),
          ),
          apiToken: 'test-token',
          delay: (_) async {},
        );

    test('رقم مهمة رقمي عند الرفع: رد غير مفهوم قابل لإعادة يدوية', () async {
      final client = clientReturning({
        'job_id': 123,
        'status': 'queued',
        'message_ar': 42,
      }, 202);
      await expectLater(
        client.submitBytes(
          bytes: const [1, 2, 3],
          filename: 'tasmee.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 1,
        ),
        throwsA(
          isA<AnalysisClientException>()
              .having((e) => e.code, 'code', 'INVALID_RESPONSE')
              .having((e) => e.canRetryManually, 'canRetryManually', isTrue)
              .having(
                (e) => e.mayHaveReachedServer,
                'mayHaveReachedServer',
                isTrue,
              ),
        ),
      );
    });

    test(
      'تقرير بأخطاء/تحذيرات مشوّهة النوع يُقرأ بلا ملحوظات مخترعة',
      () async {
        final client = clientReturning({
          'job_id': 'job-1',
          'status': 'succeeded',
          'error': 7,
          'result': {
            'model_name': 9,
            'is_fake': true,
            'errors': {'ayah': 1},
            'warnings': [5, 'تنبيه نصي'],
          },
        }, 200);
        final job = await client.getJob('job-1');
        expect(job.status, AnalysisJobStatus.succeeded);
        expect(job.error, isNull);
        expect(job.report, isNotNull);
        expect(job.report!.modelName, isEmpty);
        expect(job.report!.errors, isEmpty);
        expect(job.report!.warnings, ['تنبيه نصي']);
        // الوسم التجريبي باقٍ رغم تشوّه بقية الحقول.
        expect(job.report!.isExperimental, isTrue);
      },
    );

    test('تفصيل خطأ مشوّه النوع يرجع لتصنيف HTTP بلا انهيار', () async {
      final client = clientReturning({
        'detail': {
          'code': 503,
          'message_ar': ['x'],
          'message_en': true,
        },
      }, 503);
      await expectLater(
        client.getJob('job-1'),
        throwsA(isA<AnalysisClientException>()),
      );
    });
  });
}
