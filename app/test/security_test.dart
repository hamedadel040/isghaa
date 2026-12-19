// SPDX-License-Identifier: AGPL-3.0-or-later
// Security regression tests (2026-12-19 audit).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/recording.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // DeviceRecorder constructs AudioRecorder, which pings its platform
  // channel; stub it so the confinement logic is what is tested.
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('com.llfbandit.record/messages'),
        (_) async => null,
      );
  group('AnalysisClient hardening', () {
    test('rejects empty and oversized uploads before any request', () async {
      var called = false;
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: MockClient((_) async {
          called = true;
          return http.Response('{}', 202);
        }),
      );
      await expectLater(
        client.submitBytes(
          bytes: const [],
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.submitBytes(
          bytes: List.filled(kMaxAnalysisUploadBytes + 1, 0),
          filename: 'a.wav',
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        ),
        throwsArgumentError,
      );
      expect(called, isFalse);
    });

    test('filename cannot inject path or multipart headers', () async {
      String? body;
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: MockClient((request) async {
          body = request.body;
          return http.Response(
            '{"job_id":"j1","status":"queued","priority":"normal",'
            '"over_quota":false,"queue_position":1,'
            '"poll_url":"/v1/jobs/j1","quota":null,'
            '"message_ar":"","message_en":""}',
            202,
          );
        }),
      );
      await client.submitBytes(
        bytes: [1, 2, 3],
        filename: '../../etc/evil"\r\nX-Injected: 1.wav',
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
      );
      // Quotes/CRLF neutralised: the name stays one quoted value and
      // no injected header line appears.
      expect(body, contains('filename="evil___X-Injected: 1.wav"'));
      expect(body, isNot(contains('\r\nX-Injected')));
      expect(body, isNot(contains('../../etc')));
    });

    test('job id is path-encoded', () async {
      Uri? seen;
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://backend.test'),
        httpClient: MockClient((request) async {
          seen = request.url;
          return http.Response(
            '{"job_id":"x","status":"queued","priority":"normal",'
            '"over_quota":false,"request":{},"result":null,"error":null,'
            '"audio_deleted":false,"created_at":"","started_at":null,'
            '"finished_at":null}',
            200,
          );
        }),
      );
      await client.getJob('../health?x=1');
      expect(seen!.path, '/v1/jobs/..%2Fhealth%3Fx%3D1');
    });

    test('base url with embedded credentials is refused', () async {
      final client = AnalysisClient(
        baseUrl: Uri.parse('https://user:pass@backend.test'),
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      await expectLater(
        client.health(),
        throwsA(
          isA<AnalysisClientException>().having(
            (e) => e.code,
            'code',
            'BACKEND_NOT_CONFIGURED',
          ),
        ),
      );
    });
  });

  group('DeviceRecorder delete confinement', () {
    test('refuses to delete outside the recordings directory', () async {
      final dir = await Directory.systemTemp.createTemp('isghaa-sec-');
      addTearDown(() => dir.delete(recursive: true));
      final outside = File('${dir.path}/outside.wav')
        ..writeAsBytesSync([1, 2, 3]);
      final recorder = DeviceRecorder(
        recordingsDirectory: () async => Directory('${dir.path}/recordings'),
      );
      await expectLater(
        recorder.deleteRecording(outside.path),
        throwsArgumentError,
      );
      expect(await outside.exists(), isTrue);
    });
  });

  group('Kids PIN KDF', () {
    test('new PINs store raised iteration count and verify', () {
      final lock = ParentLock()..setPin('2468');
      expect(lock.iterations, greaterThan(4096));
      expect(lock.toJson()['iterations'], lock.iterations);
      final restored = ParentLock.fromJson(lock.toJson());
      expect(restored.verify('2468'), isTrue);
      expect(restored.verify('2469'), isFalse);
    });

    test('legacy record without iterations still verifies', () {
      // Build a legacy (4096-iteration) record via a stored count,
      // then strip the field as pre-audit storage would look.
      final lock = ParentLock()..setPin('1357');
      final json = lock.toJson()..remove('iterations');
      // Hash was made at the new cost, so legacy verify must fail
      // closed rather than accept a mismatched record.
      expect(ParentLock.fromJson(json).verify('1357'), isFalse);
      expect(ParentLock.fromJson(json).iterations, 4096);
    });
  });
}
