import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wav_audio.dart';
import 'package:record/record.dart';

/// WAV اصطناعي: مقاطع (ثوانٍ، سعة) نغمة/صمت لاختبار المعاينة.
Uint8List _synthWav(List<(double, double)> parts) {
  final out = <int>[];
  var t = 0;
  for (final (seconds, amplitude) in parts) {
    final count = (seconds * kWavSampleRate).round();
    for (var i = 0; i < count; i++, t++) {
      out.add(
        amplitude == 0
            ? 0
            : (math.sin(2 * math.pi * 220 * t / kWavSampleRate) *
                      amplitude *
                      32767)
                  .round(),
      );
    }
  }
  return encodeWavPcm16(Int16List.fromList(out));
}

void main() {
  group('إعداد التسجيل الحقيقي', () {
    test('WAV أحادي 16kHz بلا معالجات صوت', () {
      const config = DeviceRecorder.recordConfig;
      expect(config.encoder, AudioEncoder.wav);
      expect(config.sampleRate, 16000);
      expect(config.numChannels, 1);
      expect(config.autoGain, isFalse);
      expect(config.echoCancel, isFalse);
      expect(config.noiseSuppress, isFalse);
    });
  });

  group('دورة المسجل الوهمي: بدء/إيقاف/حذف', () {
    test('يطلب الإذن ويبدأ ويوقف ويحذف', () async {
      final recorder = FakeRecorder();
      expect(recorder.permission, RecorderPermission.unknown);
      expect(recorder.isRecording, isFalse);
      expect(await recorder.stop(), isNull);
      // لا تسجيل قبل منح الإذن صراحة.
      expect(recorder.start, throwsStateError);
      expect(await recorder.requestPermission(), RecorderPermission.granted);

      await recorder.start();
      expect(recorder.permission, RecorderPermission.granted);
      expect(recorder.isRecording, isTrue);
      expect(recorder.currentFilePath, 'fake_tasmee_recording.wav');
      expect(() => recorder.start(), throwsStateError);

      final path = await recorder.stop();
      expect(path, 'fake_tasmee_recording.wav');
      expect(recorder.isRecording, isFalse);
      expect(recorder.currentFilePath, isNull);
      expect(recorder.lastRecordingPath, path);

      expect(await recorder.deleteRecording(path!), isTrue);
      expect(recorder.lastRecordingPath, isNull);
      expect(await recorder.deleteRecording(path), isFalse);
      expect(recorder.deleteCount, 2);
    });

    test('رفض الإذن يمنع البدء', () async {
      final recorder = FakeRecorder(
        permissionAfterRequest: RecorderPermission.denied,
      );
      expect(await recorder.requestPermission(), RecorderPermission.denied);
      expect(() => recorder.start(), throwsStateError);
      expect(recorder.isRecording, isFalse);
      expect(recorder.startCount, 0);
    });
  });

  group('RecordingController', () {
    test('دورة كاملة: تسجيل ثم تشغيل ثم حذف', () async {
      final recorder = FakeRecorder();
      final playback = FakePlayback();
      var now = DateTime(2026, 12, 18, 20);
      final controller = RecordingController(
        recorder: recorder,
        playback: playback,
        clock: () => now,
      );
      addTearDown(controller.dispose);

      expect(controller.phase, RecordingPhase.idle);
      expect(await controller.startRecording(), isTrue);
      expect(controller.phase, RecordingPhase.recording);
      expect(controller.isRecording, isTrue);

      now = now.add(const Duration(seconds: 42));
      expect(controller.elapsed, const Duration(seconds: 42));

      final path = await controller.stopRecording();
      expect(path, 'fake_tasmee_recording.wav');
      expect(controller.phase, RecordingPhase.recorded);
      expect(controller.hasRecording, isTrue);
      expect(controller.recordingPath, path);
      expect(controller.elapsed, const Duration(seconds: 42));

      expect(await controller.playRecording(), isTrue);
      expect(controller.phase, RecordingPhase.playing);
      expect(playback.currentPath, path);

      playback.complete();
      await Future<void>.delayed(Duration.zero);
      expect(controller.phase, RecordingPhase.recorded);

      expect(await controller.deleteRecording(), isTrue);
      expect(controller.phase, RecordingPhase.idle);
      expect(controller.hasRecording, isFalse);
      expect(recorder.lastRecordingPath, isNull);
    });

    test('رفض إذن الميكروفون: حالة ورسالة بلا تسجيل', () async {
      final controller = RecordingController(
        recorder: FakeRecorder(
          permissionAfterRequest: RecorderPermission.denied,
        ),
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);

      expect(await controller.startRecording(), isFalse);
      expect(controller.phase, RecordingPhase.permissionDenied);
      expect(controller.isRecording, isFalse);
      expect(controller.hasRecording, isFalse);
      expect(controller.messageAr, contains('إذن الميكروفون غير ممنوح'));
    });

    test('الرفض النهائي يوجه لإعدادات الجهاز', () async {
      final controller = RecordingController(
        recorder: FakeRecorder(
          permissionAfterRequest: RecorderPermission.permanentlyDenied,
        ),
      );
      addTearDown(controller.dispose);

      await controller.toggleRecording();
      expect(controller.phase, RecordingPhase.permissionDenied);
      expect(controller.messageAr, contains('إعدادات الجهاز'));
    });

    test('toggle يبدأ ثم يوقف', () async {
      final controller = RecordingController(
        recorder: FakeRecorder(),
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);

      await controller.toggleRecording();
      expect(controller.isRecording, isTrue);
      await controller.toggleRecording();
      expect(controller.phase, RecordingPhase.recorded);
      expect(controller.hasRecording, isTrue);
    });
  });

  group('أذونات المنصات في ملفات المشروع', () {
    test('AndroidManifest فيه RECORD_AUDIO وINTERNET', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(manifest, contains('android.permission.RECORD_AUDIO'));
      expect(manifest, contains('android.permission.INTERNET'));
    });

    test('Info.plist فيه NSMicrophoneUsageDescription بنص عربي واضح', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist, contains('<key>NSMicrophoneUsageDescription</key>'));
      expect(plist, contains('الميكروفون'));
      expect(plist, contains('تسجيل تلاوتك'));
      // الوصف يلي المفتاح مباشرة في الملف.
      final keyIndex = plist.indexOf('NSMicrophoneUsageDescription');
      final descIndex = plist.indexOf('الميكروفون', keyIndex);
      expect(descIndex, greaterThan(keyIndex));
      expect(descIndex - keyIndex, lessThan(300));
    });
  });

  group('معاينة تجهيز الرفع بعد الإيقاف', () {
    test('متحكم التسجيل يعرض معاينة مقاطع/حجم بعد الإيقاف', () async {
      final dir = await Directory.systemTemp.createTemp('isghaa_wav_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/tasmee.wav');
      await file.writeAsBytes(_synthWav([(2, 0), (6, 0.4), (2, 0), (6, 0.4)]));

      final controller = RecordingController(
        recorder: FakeRecorder(filePath: file.path),
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);
      expect(controller.uploadPreview, isNull);
      await controller.startRecording();
      await controller.stopRecording();
      final preview = controller.uploadPreview;
      expect(preview, isNotNull);
      expect(preview!.segmentCount, greaterThanOrEqualTo(1));
      expect(preview.pauseCount, 1);
      expect(preview.preparedBytes, lessThan(preview.originalBytes));

      await controller.deleteRecording();
      expect(controller.uploadPreview, isNull);
    });

    test('معاينة غائبة بهدوء إن لم يوجد ملف فعلي (مسجل وهمي)', () async {
      final controller = RecordingController(
        recorder: FakeRecorder(),
        playback: FakePlayback(),
      );
      addTearDown(controller.dispose);
      await controller.startRecording();
      await controller.stopRecording();
      expect(controller.hasRecording, isTrue);
      expect(controller.uploadPreview, isNull);
    });
  });
}
