import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/dev_endpoint.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wav_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late RiwayaData warsh;

  setUpAll(() async {
    data = await QuranData.load();
    // ورش غير مضمّنة (حزمة عند الطلب): الاختبار يقرأ ملف مصدر
    // الحزمة في المستودع مباشرة.
    warsh = RiwayaData.parse(
      Riwaya.warsh,
      File(Riwaya.warsh.assetPath).readAsStringSync(),
    );
  });

  group('بناء النطاق من سورة حقيقية وحدوده', () {
    test('نطاق داخل سورة الإخلاص بنصوصها الحقيقية', () {
      final session = TasmeeSession.fromData(
        data,
        surahNumber: 112,
        fromAyah: 1,
        toAyah: 4,
      );
      expect(session.surahName, 'الإخلاص');
      expect(session.riwaya, TasmeeRiwaya.hafs);
      expect(session.totalAyahs, 4);
      expect(session.ayahs.map((a) => a.ayah), [1, 2, 3, 4]);
      expect(session.ayahs.map((a) => a.text), data.surah(112).verses);
      expect(session.currentAyah.text, contains('قُلْ هُوَ'));
    });

    test('جلسة ورش بنص ورش وعدّه لا نص حفص', () {
      // الفاتحة ١ عند ورش ليست البسملة، والبقرة ٢٨٥ آية بعدّ ورش.
      final session = TasmeeSession.fromRiwayaData(
        warsh,
        surahNumber: 1,
        fromAyah: 1,
        toAyah: 1,
      );
      expect(session.riwaya, TasmeeRiwaya.warsh);
      expect(session.currentAyah.text, warsh.surah(1)!.verses.first);
      expect(session.currentAyah.text, isNot(data.surah(1).verses.first));
      expect(session.sourceAttribution, contains('مجمع الملك فهد'));
      expect(session.summary.riwaya, TasmeeRiwaya.warsh);
      expect(
        () => TasmeeSession.fromRiwayaData(
          warsh,
          surahNumber: 2,
          fromAyah: 1,
          toAyah: 286,
        ),
        throwsArgumentError,
      );
      final baqarah = TasmeeSession.fromRiwayaData(
        warsh,
        surahNumber: 2,
        fromAyah: 285,
        toAyah: 285,
      );
      expect(baqarah.currentAyah.text, warsh.surah(2)!.verses[284]);
    });

    test('نطاق جزئي وآية واحدة وسورة كاملة', () {
      final partial = TasmeeSession.fromData(
        data,
        surahNumber: 18,
        fromAyah: 1,
        toAyah: 8,
      );
      expect(partial.totalAyahs, 8);
      expect(partial.ayahAt(7).ayah, 8);
      expect(partial.ayahAt(7).text, data.surah(18).verses[7]);

      final single = TasmeeSession.fromData(
        data,
        surahNumber: 2,
        fromAyah: 255,
        toAyah: 255,
      );
      expect(single.totalAyahs, 1);
      expect(single.currentAyah.text, data.surah(2).verses[254]);
      expect(normalizeArabic(single.currentAyah.text), contains('الحي القيوم'));

      final full = TasmeeSession.fromData(
        data,
        surahNumber: 1,
        fromAyah: 1,
        toAyah: 7,
      );
      expect(full.totalAyahs, data.surah(1).ayahCount);
    });

    test('حدود غير صالحة ترمي ArgumentError', () {
      expect(
        () => TasmeeSession.fromData(
          data,
          surahNumber: 112,
          fromAyah: 0,
          toAyah: 2,
        ),
        throwsArgumentError,
      );
      expect(
        () => TasmeeSession.fromData(
          data,
          surahNumber: 112,
          fromAyah: 1,
          toAyah: 5, // الإخلاص ٤ آيات فقط
        ),
        throwsArgumentError,
      );
      expect(
        () => TasmeeSession.fromData(
          data,
          surahNumber: 112,
          fromAyah: 3,
          toAyah: 2,
        ),
        throwsArgumentError,
      );
    });
  });

  group('الإخفاء والكشف التدريجي', () {
    test('تبدأ كل الآيات مخفية، والكشف التدريجي آية آية بالترتيب', () {
      final session = TasmeeSession.fromData(
        data,
        surahNumber: 112,
        fromAyah: 1,
        toAyah: 4,
      );
      expect(session.revealMode, RevealMode.allHidden);
      expect(session.revealedCount, 0);
      expect(session.isCurrentRevealed, isFalse);

      expect(session.revealNext(), 1);
      expect(session.isRevealed(0), isTrue);
      expect(session.isRevealed(1), isFalse);
      expect(session.currentIndex, 0);
      expect(session.revealMode, RevealMode.progressive);

      expect(session.revealNext(), 2);
      expect(session.currentIndex, 1);
      expect(session.revealedCount, 2);
    });

    test('إظهار الكل ثم إخفاء الكل، وكشف آية مفردة', () {
      final session = TasmeeSession.fromData(
        data,
        surahNumber: 113,
        fromAyah: 1,
        toAyah: 5,
      );
      session.revealAll();
      expect(session.revealMode, RevealMode.allShown);
      expect(session.revealNext(), isNull);

      session.hideAll();
      expect(session.revealMode, RevealMode.allHidden);

      session.toggleReveal(2);
      expect(session.isRevealed(2), isTrue);
      expect(session.revealMode, RevealMode.progressive);
      session.toggleReveal(2);
      expect(session.revealMode, RevealMode.allHidden);
    });
  });

  group('التنقل والتقييم اليدوي والمؤقت والملخص', () {
    test('تنقل بين آيات النطاق بحدوده', () {
      final session = TasmeeSession.fromData(
        data,
        surahNumber: 114,
        fromAyah: 1,
        toAyah: 6,
      );
      expect(session.isFirst, isTrue);
      expect(session.previous(), isFalse);
      expect(session.next(), isTrue);
      expect(session.currentAyah.ayah, 2);
      session.goTo(5);
      expect(session.isLast, isTrue);
      expect(session.next(), isFalse);
      expect(() => session.goTo(6), throwsRangeError);
    });

    test('المؤقت بساعة وهمية: تشغيل وإيقاف مؤقت واستئناف وإنهاء', () {
      var now = DateTime(2026, 12, 18, 20);
      final session = TasmeeSession.fromData(
        data,
        surahNumber: 112,
        fromAyah: 1,
        toAyah: 4,
        clock: () => now,
      );
      expect(session.elapsed, Duration.zero);

      session.startTimer();
      now = now.add(const Duration(seconds: 90));
      expect(session.elapsed, const Duration(seconds: 90));

      session.pauseTimer();
      now = now.add(const Duration(minutes: 5));
      expect(session.elapsed, const Duration(seconds: 90));

      session.startTimer();
      now = now.add(const Duration(seconds: 30));
      final summary = session.finish();
      expect(summary.elapsed, const Duration(minutes: 2));
      expect(session.isFinished, isTrue);

      // بعد الإنهاء لا يتحرك المؤقت ولا يعيد التشغيل.
      now = now.add(const Duration(minutes: 10));
      session.startTimer();
      expect(session.elapsed, const Duration(minutes: 2));
    });

    test('الملخص: آيات وزمن ومتعثرات بأرقامها', () {
      var now = DateTime(2026, 12, 18, 20);
      final session = TasmeeSession.fromData(
        data,
        surahNumber: 18,
        fromAyah: 1,
        toAyah: 8,
        clock: () => now,
      )..startTimer();

      session.markCurrent(AyahMark.completed); // ١، يتقدم
      session.markCurrent(AyahMark.stumbled); // ٢، يتقدم
      session.markCurrent(AyahMark.completed); // ٣
      session.markAtIndex(7, AyahMark.stumbled); // ٨
      now = now.add(const Duration(minutes: 3, seconds: 15));

      final summary = session.finish();
      expect(summary.surahName, 'الكهف');
      expect(summary.totalAyahs, 8);
      expect(summary.completedCount, 2);
      expect(summary.stumbledCount, 2);
      expect(summary.pendingCount, 4);
      expect(summary.stumbledAyahNumbers, [2, 8]);
      expect(summary.elapsed, const Duration(minutes: 3, seconds: 15));
      expect(summary.isFullyMarked, isFalse);
      expect(formatSessionDuration(summary.elapsed), '٠٣:١٥');
    });
  });

  group('المسجل الوهمي RecorderPort', () {
    test('إذن ثم بدء وإيقاف ومسار ملف', () async {
      final recorder = FakeRecorder();
      expect(recorder.permission, RecorderPermission.unknown);
      expect(recorder.isRecording, isFalse);
      expect(recorder.currentFilePath, isNull);

      // لا تسجيل قبل الإذن.
      expect(recorder.start, throwsStateError);

      final permission = await recorder.requestPermission();
      expect(permission, RecorderPermission.granted);

      await recorder.start();
      expect(recorder.isRecording, isTrue);
      expect(recorder.currentFilePath, recorder.filePath);
      expect(recorder.start, throwsStateError); // جارٍ بالفعل

      final path = await recorder.stop();
      expect(path, recorder.filePath);
      expect(recorder.isRecording, isFalse);
      expect(recorder.currentFilePath, isNull);
      expect(await recorder.stop(), isNull);
      expect(recorder.startCount, 1);
      expect(recorder.stopCount, 1);
    });

    test('إذن مرفوض يمنع التسجيل', () async {
      final recorder = FakeRecorder(
        permissionAfterRequest: RecorderPermission.denied,
      );
      expect(await recorder.requestPermission(), RecorderPermission.denied);
      expect(recorder.start, throwsStateError);
      expect(recorder.isRecording, isFalse);
    });

    test('التصحيح الذكي لحفص فقط', () {
      expect(TasmeeRiwaya.hafs.aiCorrectionAvailable, isTrue);
      for (final riwaya in TasmeeRiwaya.values.skip(1)) {
        expect(riwaya.aiCorrectionAvailable, isFalse, reason: riwaya.label);
      }
    });
  });

  group('ويدجت الجلسة', () {
    Future<void> pumpView(WidgetTester tester, {RecorderPort? recorder}) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TasmeeSessionView(data: data, recorder: recorder),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('بلا مسجل: زر التسجيل معطّل برسالة صادقة، والجلسة تعمل', (
      tester,
    ) async {
      await pumpView(tester);
      expect(find.text('جلسة تسميع جديدة'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();

      // الآيات مخفية في البداية.
      expect(find.textContaining('الآية مخفية'), findsOneWidget);

      // زر التسجيل معطّل مع رسالة صريحة أنه غير مربوط بعد.
      final recordButton = tester.widget<FilledButton>(
        find.byKey(const ValueKey('tasmeeRecordButton')),
      );
      expect(recordButton.onPressed, isNull);
      expect(
        find.textContaining('التسجيل الصوتي غير مربوط بعد'),
        findsOneWidget,
      );

      // الكشف التدريجي يُظهر نص الآية الأولى الحقيقي.
      await tester.tap(find.byKey(const ValueKey('tasmeeRevealNext')));
      await tester.pump();
      expect(
        find.textContaining(data.surah(1).verses.first.substring(0, 12)),
        findsWidgets,
      );

      // التقييم اليدوي ثم الإنهاء والملخص.
      await tester.tap(find.byKey(const ValueKey('tasmeeMarkCompleted')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeFinishSession')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeFinishSession')));
      await tester.pump();
      expect(find.text('ملخص الجلسة'), findsOneWidget);
      expect(find.text('آيات النطاق'), findsOneWidget);
      expect(find.text('زمن الجلسة'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('مع مسجل وهمي: البدء والإيقاف يعرضان الحالة والمسار', (
      tester,
    ) async {
      final recorder = FakeRecorder();
      await pumpView(tester, recorder: recorder);

      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();

      final recordButton = tester.widget<FilledButton>(
        find.byKey(const ValueKey('tasmeeRecordButton')),
      );
      expect(recordButton.onPressed, isNotNull);

      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeRecordButton')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeRecordButton')));
      await tester.pump();
      expect(recorder.isRecording, isTrue);
      expect(find.text('إيقاف التسجيل'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tasmeeRecordButton')));
      await tester.pump();
      expect(recorder.isRecording, isFalse);
      expect(find.textContaining(recorder.filePath), findsWidgets);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'الملخص يبقي تحليل تسجيل الجلسة، وجلسة جديدة بنفس النطاق لا ترثه',
      (tester) async {
        late Directory dir;
        late File file;
        await tester.runAsync(() async {
          dir = await Directory.systemTemp.createTemp('isghaa_summary_');
          file = File('${dir.path}/tasmee.wav');
          await file.writeAsBytes(encodeWavPcm16(Int16List(32000)));
        });
        final recording = RecordingController(
          recorder: FakeRecorder(filePath: file.path),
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
        await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
        await tester.pump();
        await tester.ensureVisible(
          find.byKey(const ValueKey('tasmeeRecordButton')),
        );
        await tester.tap(find.byKey(const ValueKey('tasmeeRecordButton')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('tasmeeRecordButton')));
        // إيقاف التسجيل يفحص ملف WAV بقراءة حقيقية.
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
        expect(find.byKey(const ValueKey('tasmeeAnalyze')), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const ValueKey('tasmeeFinishSession')),
        );
        await tester.tap(find.byKey(const ValueKey('tasmeeFinishSession')));
        await tester.pump();
        expect(find.text('ملخص الجلسة'), findsOneWidget);
        // لا تسجيل جديد في الملخص، لكن تحليل تسجيل الجلسة نفسه
        // وتشغيله باقيان بدل أن يختفيا بالإنهاء.
        expect(find.byKey(const ValueKey('tasmeeRecordButton')), findsNothing);
        expect(
          find.byKey(const ValueKey('tasmeePlayRecording')),
          findsOneWidget,
        );
        final summaryAnalyze = tester.widget<FilledButton>(
          find.byKey(const ValueKey('tasmeeAnalyze')),
        );
        expect(summaryAnalyze.onPressed, isNotNull);

        // جلسة جديدة بنفس النطاق تمامًا: التسجيل السابق لا يُحلَّل
        // منسوبًا إليها، والسبب ظاهر لا زر معطّل صامت.
        await tester.ensureVisible(
          find.byKey(const ValueKey('tasmeeNewSession')),
        );
        await tester.tap(find.byKey(const ValueKey('tasmeeNewSession')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
        await tester.pump();
        await tester.ensureVisible(find.byKey(const ValueKey('tasmeeAnalyze')));
        final staleAnalyze = tester.widget<FilledButton>(
          find.byKey(const ValueKey('tasmeeAnalyze')),
        );
        expect(staleAnalyze.onPressed, isNull);
        expect(
          find.textContaining('هذا التسجيل من جلسة سابقة'),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox());
      },
    );
  });
}
