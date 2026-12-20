// SPDX-License-Identifier: AGPL-3.0-or-later
// متانة التسميع اليدوي: استئناف جلسة بعد إغلاق التطبيق (حفص
// وغير حفص بنص روايته وبلا AI)، إيقاف المؤقت عند الخلفية
// واستئنافه، إنهاء لا يترك ميكروفونًا حيًا ولا يتكرر، قائمة
// النطاق لا تسرّب الآيات التالية، وتصحيح تقييم خاطئ.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/tasmee_hiding.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wav_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late Map<Riwaya, RiwayaData> riwayat;

  setUpAll(() async {
    data = await QuranData.load();
    riwayat = {
      for (final r in Riwaya.values)
        r: RiwayaData.parse(r, File(r.assetPath).readAsStringSync()),
    };
  });

  TasmeeSessionSnapshot sampleSnapshot({
    TasmeeRiwaya riwaya = TasmeeRiwaya.hafs,
  }) => TasmeeSessionSnapshot(
    riwaya: riwaya,
    surahNumber: 1,
    fromAyah: 1,
    toAyah: 3,
    currentIndex: 1,
    marks: const [AyahMark.completed, AyahMark.pending, AyahMark.stumbled],
    revealed: const [false, false, true],
    extraRevealedWords: const {0: 1},
    hiding: const TasmeeHidingSettings(
      mode: TasmeeHideMode.words,
      wordLevel: 2,
    ),
    elapsedSeconds: 95,
  );

  group('لقطة الاستئناف: ترميز وفك صارم متسامح', () {
    test('دورة كاملة تحفظ كل الحالة', () {
      final decoded = TasmeeSessionSnapshot.decode(sampleSnapshot().encode());
      expect(decoded, isNotNull);
      expect(decoded!.riwaya, TasmeeRiwaya.hafs);
      expect(decoded.marks, sampleSnapshot().marks);
      expect(decoded.revealed, [false, false, true]);
      expect(decoded.extraRevealedWords, {0: 1});
      expect(decoded.hiding.wordLevel, 2);
      expect(decoded.elapsedSeconds, 95);
      expect(decoded.currentIndex, 1);
    });

    test('تلف أو عدم اتساق يعني لا لقطة، لا نصف جلسة', () {
      expect(TasmeeSessionSnapshot.decode(null), isNull);
      expect(TasmeeSessionSnapshot.decode('{مكسور'), isNull);
      expect(TasmeeSessionSnapshot.decode('[]'), isNull);
      final good = sampleSnapshot().encode();
      // أطوال لا تساوي النطاق.
      expect(
        TasmeeSessionSnapshot.decode(
          good.replaceFirst(
            '"marks":["completed","pending","stumbled"]',
            '"marks":["completed"]',
          ),
        ),
        isNull,
      );
      // رواية مجهولة ونطاق مقلوب وإصدار مستقبلي.
      expect(
        TasmeeSessionSnapshot.decode(
          good.replaceFirst('"riwaya":"hafs"', '"riwaya":"مجهولة"'),
        ),
        isNull,
      );
      expect(
        TasmeeSessionSnapshot.decode(good.replaceFirst('"v":1', '"v":99')),
        isNull,
      );
      // إصدار بنوع خاطئ لا يتجاوز حارس الإصدار المستقبلي.
      expect(
        TasmeeSessionSnapshot.decode(good.replaceFirst('"v":1', '"v":"2"')),
        isNull,
      );
      // نطاق متضخم مستحيل لسورة واحدة لا يُستأنف ولا يُبنى في الذاكرة.
      final bloated = jsonEncode({
        'v': 1,
        'riwaya': 'hafs',
        'surah': 2,
        'from': 1,
        'to': 5000,
        'index': 0,
        'marks': List.filled(5000, 'pending'),
        'revealed': List.filled(5000, false),
        'extra': <String, int>{},
        'hiding': const TasmeeHidingSettings().encode(),
        'elapsed': 0,
        'running': true,
      });
      expect(TasmeeSessionSnapshot.decode(bloated), isNull);
      // عدد كلمات مكشوفة متضخم يُحصر، فلا يبقى في اللقطة للأبد.
      final hugeExtra = TasmeeSessionSnapshot.decode(
        good.replaceFirst('"extra":{"0":1}', '"extra":{"0":999999999}'),
      );
      expect(hugeExtra, isNotNull);
      expect(hugeExtra!.extraRevealedWords[0], lessThanOrEqualTo(1000));
    });

    test(
      'المفتاح مسجل بلا نسخة احتياطية، وقيمة تالفة النوع لا تنهار',
      () async {
        final item = localDataItemForKey(SharedPrefsTasmeeSessionStore.key);
        expect(item, isNotNull);
        expect(item!.inBackup, isFalse);

        SharedPreferences.setMockInitialValues({
          SharedPrefsTasmeeSessionStore.key: 42,
        });
        const store = SharedPrefsTasmeeSessionStore();
        expect(await store.load(), isNull);
        await store.save(sampleSnapshot());
        expect((await store.load())!.elapsedSeconds, 95);
        await store.clear();
        expect(await store.load(), isNull);
      },
    );
  });

  group('حواف منطق الجلسة والإخفاء', () {
    test('ساعة ترجع للخلف: المنقضي لا ينقص ولا يسلب', () {
      var now = DateTime(2026, 12, 20, 2);
      final session = TasmeeSession.fromData(
        data,
        surahNumber: 112,
        fromAyah: 1,
        toAyah: 4,
        clock: () => now,
      )..startTimer();
      now = now.add(const Duration(seconds: 60));
      expect(session.elapsed, const Duration(seconds: 60));
      now = now.subtract(const Duration(hours: 2));
      expect(session.elapsed, Duration.zero);
      session.pauseTimer();
      expect(session.elapsed, Duration.zero);
      expect(formatSessionDuration(session.elapsed), '٠٠:٠٠');
    });

    test('الإنهاء متكرر بلا أثر، وبعده لا تغيير في الملخص', () {
      final session = TasmeeSession.fromData(
        data,
        surahNumber: 112,
        fromAyah: 1,
        toAyah: 4,
      )..startTimer();
      session.markCurrent(AyahMark.completed);
      final first = session.finish();
      final second = session.finish();
      expect(second.completedCount, first.completedCount);
      session.markCurrent(AyahMark.stumbled);
      session.revealAll();
      session.next();
      expect(session.summary.completedCount, 1);
      expect(session.summary.stumbledCount, 0);
      expect(session.summary.revealedCount, 0);
      expect(session.currentIndex, 1);
    });

    test('أول حرف: كلمة الحرف الواحد صٓ ظاهرة لا مُلمَّحة', () {
      final ayah = data.surah(38).verses.first;
      final masked = maskTasmeeAyah(
        ayah,
        const TasmeeHidingSettings(mode: TasmeeHideMode.firstLetters),
      );
      final sad = masked.tokens.firstWhere((t) => t.text.contains('ص'));
      expect(sad.text, 'صٓ');
      expect(sad.hint, isFalse);
      expect(masked.hintedWords, masked.totalWords - 1);
    });

    test('حالة ابتدائية بأطوال خاطئة ترمي، والفهرس يُحصر', () {
      expect(
        () => TasmeeSession.fromData(
          data,
          surahNumber: 112,
          fromAyah: 1,
          toAyah: 4,
        ),
        returnsNormally,
      );
      expect(
        () => TasmeeSession(
          surahText: TasmeeSurahText.fromHafs(data.surah(112)),
          fromAyah: 1,
          toAyah: 4,
          initialMarks: const [AyahMark.completed],
        ),
        throwsArgumentError,
      );
      final restored = TasmeeSession(
        surahText: TasmeeSurahText.fromHafs(data.surah(112)),
        fromAyah: 1,
        toAyah: 4,
        initialIndex: 99,
        initialElapsed: const Duration(seconds: 30),
      );
      expect(restored.currentIndex, 3);
      expect(restored.elapsed, const Duration(seconds: 30));
    });
  });

  group('واجهة: استئناف ومتانة', () {
    Future<void> pumpView(
      WidgetTester tester, {
      TasmeeHidingStore? hidingStore,
      TasmeeSessionStore? sessionStore,
      RecordingController? recordingController,
    }) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: AppLanguageScope(
            language: AppLanguage.ar,
            child: Scaffold(
              body: SingleChildScrollView(
                child: TasmeeSessionView(
                  data: data,
                  hidingStore: hidingStore ?? MemoryTasmeeHidingStore(),
                  sessionStore: sessionStore,
                  recordingController: recordingController,
                  riwayaDataLoader: (r) async => riwayat[r]!,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('قتل التطبيق وسط جلسة: تستأنف حيث وقفت وتُمسح بالإنهاء', (
      tester,
    ) async {
      final hiding = MemoryTasmeeHidingStore(
        const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 2),
      );
      final sessions = MemoryTasmeeSessionStore();
      await pumpView(tester, hidingStore: hiding, sessionStore: sessions);
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeRevealNextWord')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeRevealNextWord')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeMarkCompleted')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeMarkCompleted')));
      await tester.pump();
      expect(sessions.snapshot, isNotNull);
      expect(sessions.snapshot!.currentIndex, 1);
      expect(sessions.snapshot!.extraRevealedWords, {0: 1});

      // محاكاة قتل العملية: الويدجت يموت والمخزن وحده يبقى.
      await tester.pumpWidget(const SizedBox());
      await pumpView(tester, hidingStore: hiding, sessionStore: sessions);

      // عدنا داخل الجلسة نفسها: الآية الثانية، واحدة أُتمت.
      expect(find.textContaining('الآية ٢ من ٧'), findsOneWidget);
      expect(find.textContaining('أتممت ١'), findsOneWidget);
      await tester.ensureVisible(find.text('السابقة'));
      await tester.tap(find.text('السابقة'));
      await tester.pump();
      // كلمة الآية الأولى المكشوفة قبل القتل ما زالت مكشوفة.
      expect(find.textContaining('١ من ٤ كلمة'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeFinishSession')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeFinishSession')));
      await tester.pump();
      await tester.pump();
      expect(find.text('ملخص الجلسة'), findsOneWidget);
      expect(sessions.snapshot, isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('استئناف ورش: نص ورش ويدوي بلا زر تحليل', (tester) async {
      final sessions = MemoryTasmeeSessionStore(
        sampleSnapshot(riwaya: TasmeeRiwaya.warsh),
      );
      await pumpView(tester, sessionStore: sessions);
      await tester.pump();
      expect(find.textContaining('تسميع يدوي بلا تصحيح ذكي'), findsOneWidget);
      expect(find.byKey(const ValueKey('tasmeeAnalyze')), findsNothing);
      expect(find.textContaining('مجمع الملك فهد'), findsOneWidget);
      // الآية الحالية ثانية الفاتحة بعدّ ورش، مقنّعة بمستوى كلمات.
      expect(find.textContaining(kTasmeeWordMask), findsWidgets);
      expect(find.textContaining(data.surah(1).verses[1]), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('خلفية توقف المؤقت والعودة تستأنفه، واليدوي يبقى', (
      tester,
    ) async {
      await pumpView(tester, sessionStore: MemoryTasmeeSessionStore());
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      expect(find.byTooltip('إيقاف المؤقت مؤقتًا'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(find.byTooltip('استئناف'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byTooltip('إيقاف المؤقت مؤقتًا'), findsOneWidget);

      // إيقاف يدوي ثم خلفية وعودة: لا استئناف تلقائي.
      await tester.tap(find.byTooltip('إيقاف المؤقت مؤقتًا'));
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byTooltip('استئناف'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('قائمة النطاق لا تعرّض أول كلمة من الآيات التالية', (
      tester,
    ) async {
      final hiding = MemoryTasmeeHidingStore(
        const TasmeeHidingSettings(mode: TasmeeHideMode.firstWord),
      );
      await pumpView(tester, hidingStore: hiding);
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      // أول كلمة من الآية الحالية تلميح ظاهر، وأول كلمة من
      // التالية (ٱلْحَمْدُ) غير معروضة في القائمة قبل الوصول.
      expect(find.textContaining('بِسْمِ'), findsWidgets);
      expect(find.textContaining('ٱلْحَمْدُ'), findsNothing);
      expect(find.text('آية مخفية'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ضغط التقييم نفسه يلغيه ويرجع الآية غير مقيّمة', (
      tester,
    ) async {
      await pumpView(tester);
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeMarkCompleted')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeMarkCompleted')));
      await tester.pump();
      expect(find.textContaining('الآية ٢ من ٧'), findsOneWidget);
      await tester.ensureVisible(find.text('السابقة'));
      await tester.tap(find.text('السابقة'));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeMarkCompleted')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeMarkCompleted')));
      await tester.pump();
      // بقي في الآية نفسها ورجع عدّ الإتمام صفرًا.
      expect(find.textContaining('الآية ١ من ٧'), findsOneWidget);
      expect(find.textContaining('أتممت ٠'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('إنهاء الجلسة يوقف تسجيل المتحكم الحي', (tester) async {
      late Directory dir;
      late File file;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('isghaa_finish_rec_');
        file = File('${dir.path}/tasmee.wav');
        await file.writeAsBytes(encodeWavPcm16(Int16List(32000)));
      });
      final controller = RecordingController(
        recorder: FakeRecorder(filePath: file.path),
      );
      addTearDown(() async {
        controller.dispose();
        await dir.delete(recursive: true);
      });
      await pumpView(tester, recordingController: controller);
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeRecordButton')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeRecordButton')));
      await tester.pump();
      await tester.pump();
      expect(controller.hasLiveRecording, isTrue);

      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeFinishSession')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeFinishSession')));
      // إيقاف التسجيل يفحص ملف الصوت (IO حقيقية): تناوب
      // runAsync/pump حتى يظهر الملخص.
      for (
        var i = 0;
        i < 30 && find.text('ملخص الجلسة').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.text('ملخص الجلسة'), findsOneWidget);
      expect(controller.hasLiveRecording, isFalse);
      expect(controller.hasRecording, isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
