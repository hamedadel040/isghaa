// اختبارات اصطناعية بحتة لوحدة WAV المحلية: موجات مولّدة هنا،
// لا تسجيل جهاز ولا ادعاء جودة نموذج. تتحقق من كشف الوقفات،
// حدود التقطيع/الدمج، تقليم الصمت الطويل، التطبيع المحافظ،
// والتراجع للأصل حرفيًا عند أي صيغة/حالة غير آمنة.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/wav_audio.dart';

/// يبني عينات من مقاطع (ثوانٍ، سعة): سعة ٠ صمت، وغيرها نغمة جيبية.
Int16List synth(List<(double, double)> parts) {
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
  return Int16List.fromList(out);
}

Uint8List wavOf(List<(double, double)> parts) => encodeWavPcm16(synth(parts));

void main() {
  group('فك/ترميز WAV PCM16', () {
    test('roundtrip يحفظ العينات والمعدل', () {
      final samples = synth([(0.5, 0.4), (0.25, 0)]);
      final parsed = parseWavPcm16(encodeWavPcm16(samples));
      expect(parsed.sampleRate, 16000);
      expect(parsed.samples, samples);
      expect(parsed.duration.inMilliseconds, 750);
    });

    test('مقطع RIFF إضافي فردي الحجم قبل data يُتخطى ببطانته', () {
      final base = encodeWavPcm16(synth([(0.1, 0.3)]));
      // LIST بحجم ٣ + بايت بطانة، يُحقن قبل data (offset 36).
      final injected = Uint8List.fromList([
        ...base.sublist(0, 36),
        ...'LIST'.codeUnits,
        3, 0, 0, 0, // size
        65, 66, 67, 0, // body + pad
        ...base.sublist(36),
      ]);
      expect(parseWavPcm16(injected).samples.length, 1600);
    });

    test('يرفض ستيريو/معدلًا آخر/ADPCM/قمامة بدل تخمينها', () {
      final stereo = encodeWavPcm16(synth([(0.1, 0.3)]));
      stereo[22] = 2; // channels
      expect(() => parseWavPcm16(stereo), throwsFormatException);

      final rate8k = encodeWavPcm16(synth([(0.1, 0.3)]), sampleRate: 8000);
      expect(() => parseWavPcm16(rate8k), throwsFormatException);

      final adpcm = encodeWavPcm16(synth([(0.1, 0.3)]));
      adpcm[20] = 0x11; // IMA ADPCM format tag
      expect(() => parseWavPcm16(adpcm), throwsFormatException);

      expect(
        () => parseWavPcm16(Uint8List.fromList([1, 2, 3])),
        throwsFormatException,
      );
    });
  });

  group('كشف الوقفات والتقطيع', () {
    test('وقفة ثانية بين كلامين تُكشف بحدودها تقريبًا', () {
      final analysis = analyzeWavSamples(synth([(2, 0.4), (1, 0), (2, 0.4)]));
      expect(analysis.pauses, hasLength(1));
      expect(analysis.pauses.single.start.inMilliseconds, closeTo(2000, 60));
      expect(analysis.pauses.single.duration.inMilliseconds, closeTo(1000, 60));
      expect(analysis.speechDuration.inMilliseconds, closeTo(4000, 120));
    });

    test('صمت قصير داخل كلام لا يُعدّ وقفة ولا يقطع المقطع', () {
      final analysis = analyzeWavSamples(synth([(2, 0.4), (0.3, 0), (2, 0.4)]));
      expect(analysis.pauses, isEmpty);
      expect(analysis.segments, hasLength(1));
    });

    test('ضجيج غرفة خافت في الوقفة لا يخفيها (عتبة تكيفية)', () {
      final samples = synth([(2, 0.4), (1.5, 0.006), (2, 0.4)]);
      final analysis = analyzeWavSamples(samples);
      expect(analysis.pauses, hasLength(1));
      expect(analysis.silenceThresholdRms, greaterThan(0.0025));
    });

    test('دمج بحد أدنى: مقطع قصير يلتحق بجاره رغم وقفة', () {
      final analysis = analyzeWavSamples(
        synth([(1, 0.4), (1, 0), (5, 0.4)]),
        config: const WavAudioConfig(mergeGapDuration: Duration.zero),
      );
      // الأول ~١٫٤s بهامشه < الحد الأدنى ٤s فيُدمج.
      expect(analysis.segments, hasLength(1));
    });

    test('بلا دمج قسري: وقفة طويلة تفصل مقطعين كافيين', () {
      final analysis = analyzeWavSamples(
        synth([(6, 0.4), (2, 0), (6, 0.4)]),
        config: const WavAudioConfig(mergeGapDuration: Duration.zero),
      );
      expect(analysis.segments, hasLength(2));
      expect(analysis.segments.first.endsAtPause, isTrue);
      expect(analysis.segments.last.startsAfterPause, isTrue);
      // لا فقدان كلام: المقاطع تغطي الكلامين بهامش.
      expect(analysis.segments.first.start.inMilliseconds, lessThan(200));
      expect(analysis.segments.last.end.inMilliseconds, greaterThan(13800));
    });

    test('حد أقصى: كلام طويل بوقفة يُقسم عندها لا وسط كلمة', () {
      final analysis = analyzeWavSamples(
        synth([(8, 0.4), (1, 0), (8, 0.4)]),
        config: const WavAudioConfig(
          maxSegmentDuration: Duration(seconds: 10),
          mergeGapDuration: Duration.zero,
        ),
      );
      expect(analysis.segments, hasLength(2));
      for (final segment in analysis.segments) {
        expect(segment.duration.inMilliseconds, lessThanOrEqualTo(10000));
      }
      expect(analysis.segments.first.endsAtPause, isTrue);
      expect(analysis.segments.first.end.inMilliseconds, closeTo(8500, 300));
    });

    test('حد أقصى بلا أي وقفة: قصّ عند أهدأ إطار ويُعلَّم صراحة', () {
      final analysis = analyzeWavSamples(
        synth([(25, 0.4)]),
        config: const WavAudioConfig(maxSegmentDuration: Duration(seconds: 10)),
      );
      expect(analysis.segments, hasLength(3));
      for (final segment in analysis.segments) {
        expect(segment.duration.inMilliseconds, lessThanOrEqualTo(10000));
      }
      expect(analysis.segments.first.endsAtPause, isFalse);
      // تغطية متصلة بلا فجوات/تداخل.
      for (var i = 0; i + 1 < analysis.segments.length; i++) {
        expect(
          analysis.segments[i].endSample,
          analysis.segments[i + 1].startSample,
        );
      }
      expect(analysis.segments.last.end.inMilliseconds, 25000);
    });

    test('كل الصمت: لا وقفات ولا مقاطع مخترعة', () {
      final analysis = analyzeWavSamples(synth([(3, 0)]));
      expect(analysis.hasSpeech, isFalse);
      expect(analysis.segments, isEmpty);
      expect(analysis.pauses, isEmpty);
    });

    test('إعدادات متناقضة تُرفض', () {
      expect(
        () => analyzeWavSamples(
          synth([(1, 0.4)]),
          config: const WavAudioConfig(
            minSegmentDuration: Duration(seconds: 10),
            maxSegmentDuration: Duration(seconds: 5),
          ),
        ),
        throwsArgumentError,
      );
    });
  });

  group('تجهيز الرفع: تقليم وتطبيع وتراجع', () {
    test('يقلّم صمت البداية/النهاية ووسط وقفة طويلة ويبقي وقفة', () {
      final original = wavOf([(3, 0), (2, 0.5), (5, 0), (2, 0.5), (3, 0)]);
      final prepared = prepareWavForUpload(original);
      expect(prepared.changed, isTrue);
      expect(prepared.note, isNull);
      expect(prepared.originalDuration.inSeconds, 15);
      // ٠٫٢٥ + ٢ + ١٫٢ + ٢ + ٠٫٢٥ ≈ ٥٫٧ ثانية.
      expect(prepared.preparedDuration.inMilliseconds, closeTo(5700, 250));
      expect(prepared.savedRatio, greaterThan(0.55));
      // النسخة WAV PCM16 صالحة وفيها الكلامان ووقفة واضحة بينهما.
      final reparsed = parseWavPcm16(prepared.bytes);
      final reanalysis = analyzeWavSamples(reparsed.samples);
      expect(reanalysis.pauses, hasLength(1));
      expect(
        reanalysis.pauses.single.duration.inMilliseconds,
        closeTo(1200, 150),
      );
      expect(reanalysis.speechDuration.inMilliseconds, closeTo(4000, 200));
    });

    test('وقف قصير لا يُقلَّم أبدًا', () {
      final original = wavOf([(2, 0.95), (0.8, 0), (2, 0.95)]);
      final prepared = prepareWavForUpload(original);
      // لا صمت طويل ولا خفوت (ذروة ٠٫٩٥): الأصل حرفيًا.
      expect(prepared.changed, isFalse);
      expect(prepared.note, 'already-compact');
      expect(prepared.bytes, original);
    });

    test('تسجيل خافت يُرفع بسقف ١٠dB بلا قصّ', () {
      final original = wavOf([(3, 0.08)]);
      final prepared = prepareWavForUpload(original);
      expect(prepared.changed, isTrue);
      expect(prepared.gainDb, closeTo(10, 0.6));
      final peak = parseWavPcm16(prepared.bytes).samples
          .fold(0, (m, v) => math.max(m, v.abs()));
      expect(peak / 32768, closeTo(0.25, 0.03));
      expect(peak, lessThan(32767));
      expect(prepared.preparedDuration, prepared.originalDuration);
    });

    test('خفوت شديد كالضجيج لا يُضخَّم', () {
      final original = wavOf([(2, 0.01), (1, 0), (2, 0.01)]);
      final prepared = prepareWavForUpload(original);
      expect(prepared.gainDb, 0);
    });

    test('نقرة معزولة قبل الكلام لا تمنع تقليم الصمت قبلها', () {
      final original = wavOf([(0.02, 0.9), (3, 0), (2, 0.5)]);
      final prepared = prepareWavForUpload(original);
      expect(prepared.changed, isTrue);
      expect(prepared.preparedDuration.inMilliseconds, closeTo(2250, 250));
    });

    test('صيغة غير مدعومة وكل الصمت: الأصل حرفيًا مع سبب', () {
      final garbage = Uint8List.fromList(List.filled(200, 7));
      final a = prepareWavForUpload(garbage);
      expect(a.changed, isFalse);
      expect(a.note, 'unsupported-wav');
      expect(a.isFallback, isTrue);
      expect(a.bytes, garbage);

      final silence = wavOf([(4, 0)]);
      final b = prepareWavForUpload(silence);
      expect(b.changed, isFalse);
      expect(b.note, 'no-speech');
      expect(b.bytes, silence);
    });

    test('مقاطع مستقلة صالحة عند الوقفات', () {
      final segments = segmentWavForUpload(
        wavOf([(6, 0.4), (2, 0), (6, 0.4)]),
        config: const WavAudioConfig(mergeGapDuration: Duration.zero),
      );
      expect(segments, hasLength(2));
      for (final segment in segments) {
        final parsed = parseWavPcm16(segment.bytes);
        expect(
          parsed.duration.inMilliseconds,
          closeTo(segment.segment.duration.inMilliseconds, 2),
        );
      }
      expect(segmentWavForUpload(wavOf([(2, 0)])), isEmpty);
    });
  });

  group('ربط عميل التحليل والمتحكم', () {
    test(
      'submitRecording يرفع النسخة المقلّمة والأصل على القرص سليم',
      () async {
        final dir = await Directory.systemTemp.createTemp('isghaa_wav_test');
        addTearDown(() => dir.delete(recursive: true));
        final file = File('${dir.path}/tasmee.wav');
        final original = wavOf([(4, 0), (2, 0.5), (4, 0)]);
        await file.writeAsBytes(original);

        var uploadedLength = 0;
        final mock = MockClient((request) async {
          uploadedLength = request.bodyBytes.length;
          return http.Response(
            '{"job_id":"j1","status":"queued","priority":"normal",'
            '"over_quota":false,"queue_position":1,"poll_url":"/v1/jobs/j1",'
            '"quota":null,"message_ar":"","message_en":""}',
            202,
            headers: {'content-type': 'application/json'},
          );
        });
        final client = AnalysisClient(
          baseUrl: Uri.parse('http://backend.test:8000'),
          httpClient: mock,
          apiToken: 'test-token',
        );
        await client.submitRecording(
          filePath: file.path,
          surah: 1,
          ayahStart: 1,
          ayahEnd: 7,
        );
        expect(client.lastPreparation?.changed, isTrue);
        expect(client.lastPreparation!.savedRatio, greaterThan(0.5));
        // جسم multipart أصغر بكثير من الأصل رغم ترويساته.
        expect(uploadedLength, lessThan(original.length));
        // ملف التسجيل نفسه لم يُمسّ.
        expect(await file.readAsBytes(), original);
      },
    );

    test('prepareAudio:false يرفع الأصل كما هو', () async {
      final dir = await Directory.systemTemp.createTemp('isghaa_wav_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/tasmee.wav');
      final original = wavOf([(4, 0), (2, 0.5), (4, 0)]);
      await file.writeAsBytes(original);

      var uploadedLength = 0;
      final mock = MockClient((request) async {
        uploadedLength = request.bodyBytes.length;
        return http.Response(
          '{"job_id":"j1","status":"queued","priority":"normal",'
          '"over_quota":false,"queue_position":1,"poll_url":"/v1/jobs/j1",'
          '"quota":null,"message_ar":"","message_en":""}',
          202,
          headers: {'content-type': 'application/json'},
        );
      });
      final client = AnalysisClient(
        baseUrl: Uri.parse('http://backend.test:8000'),
        httpClient: mock,
        apiToken: 'test-token',
      );
      await client.submitRecording(
        filePath: file.path,
        surah: 1,
        ayahStart: 1,
        ayahEnd: 7,
        prepareAudio: false,
      );
      expect(client.lastPreparation, isNull);
      expect(uploadedLength, greaterThan(original.length));
    });
  });
}
