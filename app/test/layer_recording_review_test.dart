// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة طبقة التسجيل/التسميع/التحليل: حذف مقيد بالمجلد فعليًا،
// سباق dispose، ساعة ترجع للخلف، انتهاء هوية في الماضي، ومهلة
// كلية لقراءة رد التحليل (لا تقطير بطيء بلا نهاية).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/device_identity.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wav_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('حذف التسجيل لا يتجاوز مجلد التسجيلات بـ ..', () async {
    final root = await Directory.systemTemp.createTemp('isghaa_del_');
    addTearDown(() => root.delete(recursive: true));
    final recordings = Directory('${root.path}/recordings');
    await recordings.create();
    final outside = File('${root.path}/secret.txt');
    await outside.writeAsString('keep');
    final recorder = DeviceRecorder(
      recordingsDirectory: () async => recordings,
    );
    await expectLater(
      recorder.deleteRecording('${recordings.path}/../secret.txt'),
      throwsArgumentError,
    );
    expect(await outside.exists(), isTrue);
  });

  test('dispose أثناء طلب الإذن لا يرمي notify بعد التخلص', () async {
    final recorder = _SlowPermissionRecorder();
    final controller = RecordingController(recorder: recorder);
    final started = controller.startRecording();
    controller.dispose();
    recorder.completePermission();
    // لا استثناء، ولا تسجيل يبدأ بعد dispose.
    expect(await started, isFalse);
    expect(recorder.startCount, 0);
  });

  test('ساعة ترجع للخلف لا تجعل المنقضي سالبًا', () async {
    final dir = await Directory.systemTemp.createTemp('isghaa_clock_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/tasmee.wav');
    await file.writeAsBytes(encodeWavPcm16(Int16List(3 * kWavSampleRate)));
    var now = DateTime(2026, 12, 20, 12);
    final controller = RecordingController(
      recorder: FakeRecorder(filePath: file.path),
      clock: () => now,
    );
    addTearDown(controller.dispose);
    expect(await controller.startRecording(), isTrue);
    now = now.subtract(const Duration(minutes: 5));
    expect(controller.elapsed, Duration.zero);
    expect(await controller.pauseRecording(), isTrue);
    expect(controller.elapsed, Duration.zero);
  });

  test('انتهاء هوية في الماضي لا يُقبل من رد التسجيل', () {
    final now = DateTime.utc(2026, 12, 20, 12);
    expect(
      () => DeviceIdentity.fromRegisterJson({
        'device_id': 'a' * 32,
        'device_token': 'v1.token',
        'token_type': 'device',
        'expires_at': '2026-12-19T12:00:00Z',
      }, now: now),
      throwsFormatException,
    );
    // مع expires_in_seconds صالح يُحسب الانتهاء منه بدل الماضي.
    final identity = DeviceIdentity.fromRegisterJson({
      'device_id': 'a' * 32,
      'device_token': 'v1.token',
      'token_type': 'device',
      'expires_at': '2026-12-19T12:00:00Z',
      'expires_in_seconds': 3600,
    }, now: now);
    expect(identity.expiresAt, now.add(const Duration(hours: 1)));
  });

  test('رد تحليل يقطّر ببطء يفشل بمهلة كلية لا بلا نهاية', () async {
    final client = AnalysisClient(
      baseUrl: Uri.parse('https://example.invalid'),
      httpClient: _DripClient(),
      requestTimeout: const Duration(milliseconds: 300),
      retryPolicy: const AnalysisRetryPolicy(maxAttempts: 1),
    );
    await expectLater(
      client.health(),
      throwsA(isA<AnalysisTimeoutException>()),
    );
  });
}

class _SlowPermissionRecorder extends FakeRecorder {
  final Completer<RecorderPermission> _permission =
      Completer<RecorderPermission>();

  void completePermission() => _permission.complete(RecorderPermission.granted);

  @override
  Future<RecorderPermission> requestPermission() => _permission.future;
}

/// يرسل بايتًا كل 100ms بلا نهاية تقريبًا: مهلة الخمول وحدها
/// (300ms) لا تقطعه أبدًا، فالمهلة الكلية وحدها تحسمه.
class _DripClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    Stream<List<int>> drip() async* {
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        yield utf8.encode(' ');
      }
    }

    return http.StreamedResponse(drip(), 200);
  }
}
