// SPDX-License-Identifier: AGPL-3.0-or-later
// تحليل WAV محلي نقي لتسجيلات التسميع: كشف الوقفات، تقطيع عندها،
// وتجهيز نسخة رفع أصغر بأمان — بلا أي اعتماد على Flutter أو الشبكة،
// فتُختبر كلها بصوت اصطناعي في `test/wav_audio_test.dart`.
//
// لماذا PCM16 WAV نفسه بلا ترميز مضغوط جديد؟
// - الباك إند (`backend/app/audio.py`) يحسب مدة WAV بـPython `wave`
//   التي لا تقرأ إلا PCM، والنموذج يفك بـffmpeg. ترميز ADPCM مثلًا
//   كان سيحتاج `duration_seconds` من العميل ويثق بها الخادم في
//   الحصة/الحد، وفكّه غير مختبر في مسار النفق الاحتياطي (WAV PCM).
// - لذلك الضغط هنا محافظ وقابل للعكس من حيث الجودة: تقليم الصمت
//   الطويل فقط (بداية/نهاية، ووسط وقفة أطول من حدّ مع إبقاء وقفة
//   واضحة)، وتطبيع مستوى رفعًا فقط بسقف صغير عند خفوت التسجيل.
//   لا حذف لكلام، ولا تقصير لوقف قصير، ولا تغيير لسرعة/حدة الصوت.
// - الأصل لا يُمسّ أبدًا: هذه الوحدة تعمل على بايتات في الذاكرة
//   وتعيد نسخة رفع؛ ملف التسجيل على الجهاز يبقى كما سُجّل للتشغيل
//   وإعادة المحاولة. أي شك (صيغة غير مدعومة، لا كلام مكتشف، ملف
//   ضخم) يعيد البايتات الأصلية حرفيًا مع سبب صريح، فلا يتعطل رفع
//   كان يعمل قبل هذه الطبقة.
//
// التقطيع محلي للمعاينة ولأي رفع مجزأ مستقبلي: عقد الباك إند الحالي
// ملف واحد + نطاق آيات واحد، ولا خريطة مقطع→آيات، فلا تُرفع
// المقاطع منفصلة الآن حتى لا تُنسب نتيجة لآيات خاطئة.
import 'dart:math' as math;
import 'dart:typed_data';

/// معدل عينات تسجيل التسميع الموحد (انظر `DeviceRecorder`).
const int kWavSampleRate = 16000;

/// إعدادات كشف الوقفات والتقطيع وتجهيز الرفع. الافتراضيات محافظة:
/// وقفة ٧٠٠ms فأكثر حدٌّ طبيعي، مقطع ٤–٣٠ ثانية، تقليم وسطي لصمت
/// أطول من ٢٫٥ ثانية مع إبقاء ١٫٢ ثانية وقفة واضحة.
class WavAudioConfig {
  const WavAudioConfig({
    this.frameDuration = const Duration(milliseconds: 20),
    this.minPauseDuration = const Duration(milliseconds: 700),
    this.segmentPad = const Duration(milliseconds: 200),
    this.minSegmentDuration = const Duration(seconds: 4),
    this.maxSegmentDuration = const Duration(seconds: 30),
    this.mergeGapDuration = const Duration(milliseconds: 1500),
    this.trimPad = const Duration(milliseconds: 250),
    this.maxInternalSilence = const Duration(milliseconds: 2500),
    this.keepInternalSilence = const Duration(milliseconds: 1200),
    this.normalize = true,
    this.targetPeak = 0.89,
    this.maxGainDb = 10.0,
    this.minPeakForGain = 0.02,
    this.maxInputBytes = 64 * 1024 * 1024,
  });

  /// إطار تحليل الطاقة (RMS) لكشف الكلام/الصمت.
  final Duration frameDuration;

  /// صمت داخلي بهذا الطول فأكثر يُعدّ وقفة (waqf) وحدًّا للتقطيع.
  final Duration minPauseDuration;

  /// هامش يُضاف حول كل مقطع حتى لا يُقصّ أول حرف/آخره.
  final Duration segmentPad;

  /// مقطع أقصر من هذا يُدمج مع جاره إن اتسع الحد الأقصى.
  final Duration minSegmentDuration;

  /// لا مقطع أطول من هذا؛ الفائض يُقسم عند أطول وقفة متاحة،
  /// وإلا عند أهدأ إطار قرب الحد (يُعلَّم [SpeechSegment.endsAtPause]).
  final Duration maxSegmentDuration;

  /// مقاطع متجاورة تفصلها وقفة بهذا الطول فأقل تُعبَّأ في مقطع
  /// واحد ما دام ضمن الحد الأقصى (الحد يبقى عند وقفة دائمًا).
  final Duration mergeGapDuration;

  /// صمت يُبقى قبل أول كلام وبعد آخره عند التقليم.
  final Duration trimPad;

  /// صمت داخلي أطول من هذا يُقلَّم وسطه عند تجهيز الرفع.
  final Duration maxInternalSilence;

  /// ما يبقى من ذلك الصمت الطويل: وقفة واضحة لا تختفي.
  final Duration keepInternalSilence;

  /// رفع مستوى تسجيل خافت فقط (لا خفض، لا ضغط ديناميكي).
  final bool normalize;

  /// ذروة مستهدفة (نسبة من ١٫٠) عند الرفع، بهامش ضد القصّ.
  final double targetPeak;

  /// سقف الرفع بالديسيبل؛ فوقه لا نضخّم ضجيج غرفة.
  final double maxGainDb;

  /// ذروة أهدأ من هذه تُعامل كصمت/ضجيج فلا تُرفع.
  final double minPeakForGain;

  /// فوق هذا الحجم لا نحلّل أصلًا ونعيد الأصل (حد ذاكرة/معالج).
  final int maxInputBytes;

  void validate() {
    if (frameDuration <= Duration.zero ||
        minPauseDuration <= Duration.zero ||
        minSegmentDuration <= Duration.zero ||
        maxSegmentDuration < minSegmentDuration ||
        segmentPad.isNegative ||
        mergeGapDuration.isNegative ||
        trimPad.isNegative ||
        maxInternalSilence <= Duration.zero ||
        keepInternalSilence.isNegative ||
        keepInternalSilence > maxInternalSilence ||
        targetPeak <= 0 ||
        targetPeak > 1 ||
        maxGainDb < 0 ||
        minPeakForGain < 0 ||
        minPeakForGain > 1 ||
        maxInputBytes <= 0) {
      throw ArgumentError('إعدادات تحليل WAV غير صالحة');
    }
  }
}

/// WAV PCM16 أحادي القناة مفكوكًا: عينات موقعة ١٦-بت.
class WavPcm16 {
  const WavPcm16({required this.samples, required this.sampleRate});

  final Int16List samples;
  final int sampleRate;

  Duration get duration => Duration(
    microseconds: samples.length * Duration.microsecondsPerSecond ~/ sampleRate,
  );
}

/// فترة زمنية داخل التسجيل بحدود عينات [startSample, endSample).
class AudioInterval {
  const AudioInterval({
    required this.startSample,
    required this.endSample,
    required this.sampleRate,
  });

  final int startSample;
  final int endSample;
  final int sampleRate;

  int get lengthSamples => endSample - startSample;
  Duration get start => _at(startSample);
  Duration get end => _at(endSample);
  Duration get duration => _at(lengthSamples);

  Duration _at(int sample) => Duration(
    microseconds: sample * Duration.microsecondsPerSecond ~/ sampleRate,
  );

  @override
  String toString() =>
      'AudioInterval(${start.inMilliseconds}ms..${end.inMilliseconds}ms)';
}

/// مقطع تلاوة مقترح بحدود عند وقفات قدر الإمكان.
class SpeechSegment extends AudioInterval {
  const SpeechSegment({
    required super.startSample,
    required super.endSample,
    required super.sampleRate,
    required this.endsAtPause,
    required this.startsAfterPause,
  });

  /// نهايته عند وقفة مكتشفة (أو نهاية التسجيل) لا قصًّا قسريًا
  /// وسط كلام متصل تجاوز الحد الأقصى بلا وقفة صالحة.
  final bool endsAtPause;

  /// بدايته بعد وقفة مكتشفة (أو بداية التسجيل).
  final bool startsAfterPause;
}

/// نتيجة تحليل عينات: وقفات، مقاطع، ومستويات — بلا تعديل الصوت.
class WavAnalysis {
  const WavAnalysis({
    required this.sampleRate,
    required this.totalSamples,
    required this.pauses,
    required this.internalSilences,
    required this.segments,
    required this.speechDuration,
    required this.firstSpeechSample,
    required this.lastSpeechSample,
    required this.peak,
    required this.silenceThresholdRms,
  });

  final int sampleRate;
  final int totalSamples;

  /// وقفات داخلية (بين أول كلام وآخره) بطول الحد الأدنى فأكثر.
  final List<AudioInterval> pauses;

  /// كل فجوات الصمت بين الكلام مهما قصُرت (لتقليم الطويل منها).
  final List<AudioInterval> internalSilences;

  /// مقاطع معبأة ضمن الحدين الأدنى/الأقصى، حدودها عند وقفات.
  final List<SpeechSegment> segments;

  /// مجموع زمن إطارات الكلام المكتشفة (تقريبي بحدود الإطار).
  final Duration speechDuration;

  /// حدود أول/آخر كلام مكتشف بالعينات (null بلا كلام).
  final int? firstSpeechSample;
  final int? lastSpeechSample;

  /// أعلى عينة مطلقة كنسبة ٠..١.
  final double peak;

  /// عتبة RMS التكيفية التي فُصل بها الكلام عن الصمت في هذا الملف.
  final double silenceThresholdRms;

  bool get hasSpeech => segments.isNotEmpty;
  Duration get duration => Duration(
    microseconds: totalSamples * Duration.microsecondsPerSecond ~/ sampleRate,
  );
}

/// نسخة الرفع المجهزة (أو الأصل حرفيًا عند التراجع الآمن).
class PreparedWavUpload {
  const PreparedWavUpload({
    required this.bytes,
    required this.changed,
    required this.note,
    required this.originalBytes,
    required this.originalDuration,
    required this.preparedDuration,
    required this.gainDb,
    required this.segments,
    required this.pauses,
  });

  /// بايتات تُرفع: WAV PCM16 16kHz دائمًا عند التغيير، أو الأصل
  /// كما هو عند التراجع — لا صيغة لا يعرفها الباك إند أبدًا.
  final Uint8List bytes;

  /// هل اختلفت نسخة الرفع عن الأصل (تقليم و/أو رفع مستوى)؟
  final bool changed;

  /// سبب عدم التغيير إن وجد: `unsupported-wav`، `no-speech`،
  /// `too-large`، أو `already-compact` (لا صمت طويل ولا خفوت).
  final String? note;

  final int originalBytes;
  final Duration originalDuration;
  final Duration preparedDuration;

  /// رفع المستوى المطبق بالديسيبل (٠ = بلا تغيير مستوى).
  final double gainDb;
  final List<SpeechSegment> segments;
  final List<AudioInterval> pauses;

  int get preparedBytes => bytes.length;
  int get savedBytes => originalBytes - preparedBytes;
  double get savedRatio => originalBytes == 0 ? 0 : savedBytes / originalBytes;

  /// تراجع آمن للأصل لسبب يمنع التحليل، لا لمجرد غياب فائدة.
  bool get isFallback =>
      note == 'unsupported-wav' || note == 'no-speech' || note == 'too-large';

  WavUploadPreview get preview => WavUploadPreview(
    segmentCount: segments.length,
    pauseCount: pauses.length,
    originalBytes: originalBytes,
    preparedBytes: preparedBytes,
    originalDuration: originalDuration,
    preparedDuration: preparedDuration,
    gainDb: gainDb,
    changed: changed,
    note: note,
  );
}

/// ملخص خفيف للواجهة بعد التسجيل: بلا الاحتفاظ ببايتات النسخة.
class WavUploadPreview {
  const WavUploadPreview({
    required this.segmentCount,
    required this.pauseCount,
    required this.originalBytes,
    required this.preparedBytes,
    required this.originalDuration,
    required this.preparedDuration,
    required this.gainDb,
    required this.changed,
    required this.note,
  });

  final int segmentCount;
  final int pauseCount;
  final int originalBytes;
  final int preparedBytes;
  final Duration originalDuration;
  final Duration preparedDuration;
  final double gainDb;
  final bool changed;
  final String? note;

  int get savedBytes => originalBytes - preparedBytes;
}

/// مقطع واحد مرمّزًا WAV مستقلًا، لرفع مجزأ مستقبلي فقط.
class SegmentWav {
  const SegmentWav({required this.segment, required this.bytes});

  final SpeechSegment segment;
  final Uint8List bytes;
}

// --- فك/ترميز WAV PCM16 ---

/// يفك WAV PCM16 أحادي 16kHz. يرمي [FormatException] لأي غير ذلك
/// (ستيريو، معدل آخر، float/ADPCM، مقطوع) فلا يُخمَّن صوت مشوّه.
/// يقبل مقاطع RIFF إضافية (LIST/fact/bext…) بأي ترتيب حول data.
WavPcm16 parseWavPcm16(List<int> bytes) {
  FormatException bad(String why) => FormatException('WAV غير مدعوم: $why');
  if (bytes.length < 44) throw bad('أقصر من ترويسة WAV');
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final view = ByteData.sublistView(data);
  String tag(int offset) =>
      String.fromCharCodes(data.sublist(offset, offset + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') throw bad('ليست RIFF/WAVE');

  int? audioFormat, channels, sampleRate, bitsPerSample;
  int? dataOffset, dataLength;
  var offset = 12;
  while (offset + 8 <= data.length) {
    final id = tag(offset);
    final size = view.getUint32(offset + 4, Endian.little);
    final body = offset + 8;
    if (body + size > data.length) {
      // مقطع data مقطوع بآخر الملف: بعض المسجلات تكتب حجمًا أكبر
      // من الفعلي؛ نقبل ما وُجد فعلًا إن كان data، ونرفض غيره.
      if (id == 'data') {
        dataOffset = body;
        dataLength = data.length - body;
        break;
      }
      throw bad('مقطع $id يتجاوز نهاية الملف');
    }
    if (id == 'fmt ') {
      if (size < 16) throw bad('fmt قصير');
      audioFormat = view.getUint16(body, Endian.little);
      channels = view.getUint16(body + 2, Endian.little);
      sampleRate = view.getUint32(body + 4, Endian.little);
      bitsPerSample = view.getUint16(body + 14, Endian.little);
    } else if (id == 'data') {
      dataOffset = body;
      dataLength = size;
    }
    // مقاطع RIFF مبطنة لحد زوجي.
    offset = body + size + (size.isOdd ? 1 : 0);
  }
  if (audioFormat == null || dataOffset == null) {
    throw bad('ينقص fmt أو data');
  }
  if (audioFormat != 1) throw bad('ترميز $audioFormat ليس PCM');
  if (channels != 1) throw bad('$channels قناة لا قناة واحدة');
  if (sampleRate != kWavSampleRate) throw bad('معدل $sampleRate لا 16000');
  if (bitsPerSample != 16) throw bad('$bitsPerSample بت لا 16');

  final count = dataLength! ~/ 2;
  final samples = Int16List(count);
  for (var i = 0; i < count; i++) {
    samples[i] = view.getInt16(dataOffset + i * 2, Endian.little);
  }
  return WavPcm16(samples: samples, sampleRate: sampleRate!);
}

/// يرمّز عينات WAV PCM16 أحادي بترويسة قياسية ٤٤ بايت.
Uint8List encodeWavPcm16(Int16List samples, {int sampleRate = kWavSampleRate}) {
  final dataBytes = samples.length * 2;
  final out = Uint8List(44 + dataBytes);
  final view = ByteData.sublistView(out);
  void tag(int offset, String text) =>
      out.setRange(offset, offset + 4, text.codeUnits);
  tag(0, 'RIFF');
  view.setUint32(4, 36 + dataBytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  view.setUint32(16, 16, Endian.little);
  view.setUint16(20, 1, Endian.little); // PCM
  view.setUint16(22, 1, Endian.little); // mono
  view.setUint32(24, sampleRate, Endian.little);
  view.setUint32(28, sampleRate * 2, Endian.little); // byte rate
  view.setUint16(32, 2, Endian.little); // block align
  view.setUint16(34, 16, Endian.little); // bits
  tag(36, 'data');
  view.setUint32(40, dataBytes, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    view.setInt16(44 + i * 2, samples[i], Endian.little);
  }
  return out;
}

// --- صلاحية تسجيل للتحليل ---

/// أقل مدة تسجيل تصلح للتحليل: أقل من ثانية ضغطة عابرة أو مقاطعة
/// فورية، لا تلاوة آية مهما قصُرت.
const Duration kMinRecordingDuration = Duration(seconds: 1);

/// لماذا لا يصلح ملف WAV للتحليل، أو null إن صلح.
enum WavRecordingProblem {
  empty,
  corrupt,
  tooShort;

  /// رسالة عربية للمستخدم؛ ترجمتها في خرائط `i18n.dart`.
  String get messageAr => switch (this) {
    WavRecordingProblem.empty =>
      'ملف الصوت فارغ فلا يوجد ما يُحلَّل. سجّل مجددًا.',
    WavRecordingProblem.corrupt =>
      'ملف الصوت تالف أو غير مكتمل فلا يصلح للتحليل. سجّل مجددًا؛ '
          'إعادة المحاولة بالملف نفسه لن تنجح.',
    WavRecordingProblem.tooShort =>
      'ملف الصوت قصير جدًا (أقل من ثانية) فلا يصلح للتحليل. '
          'سجّل مجددًا واقرأ بهدوء.',
  };
}

/// يفحص بايتات WAV قبل رفعها/قبولها تسجيلًا مكتملًا: فارغة، أو
/// تالفة/غير مكتملة (مقاطعة قطعت الكتابة)، أو أقصر من
/// [kMinRecordingDuration]. لا يحكم على الصمت: تسجيل هادئ طويل
/// يمرّ، فكشف الكلام تقريبي ولا يُرفض به صوت خافت حقيقي.
WavRecordingProblem? validateWavRecordingBytes(List<int> bytes) {
  if (bytes.isEmpty) return WavRecordingProblem.empty;
  final WavPcm16 wav;
  try {
    wav = parseWavPcm16(bytes);
  } on FormatException {
    return WavRecordingProblem.corrupt;
  }
  if (wav.duration < kMinRecordingDuration) {
    return WavRecordingProblem.tooShort;
  }
  return null;
}

// --- كشف الكلام/الوقفات والتقطيع ---

int _samplesFor(Duration d, int sampleRate) =>
    (d.inMicroseconds * sampleRate) ~/ Duration.microsecondsPerSecond;

/// يحلّل عينات PCM16: عتبة صمت تكيفية من ضجيج الملف نفسه،
/// وقفات داخلية، ومقاطع معبأة بحدود دنيا/قصوى عند الوقفات.
WavAnalysis analyzeWavSamples(
  Int16List samples, {
  int sampleRate = kWavSampleRate,
  WavAudioConfig config = const WavAudioConfig(),
}) {
  config.validate();
  final frameSamples = math.max(
    1,
    _samplesFor(config.frameDuration, sampleRate),
  );
  final frameCount = (samples.length + frameSamples - 1) ~/ frameSamples;
  final rms = Float64List(frameCount);
  var peak = 0;
  for (var f = 0; f < frameCount; f++) {
    final start = f * frameSamples;
    final end = math.min(samples.length, start + frameSamples);
    var sumSquares = 0.0;
    for (var i = start; i < end; i++) {
      final v = samples[i];
      if (v.abs() > peak) peak = v.abs();
      final n = v / 32768.0;
      sumSquares += n * n;
    }
    rms[f] = end > start ? math.sqrt(sumSquares / (end - start)) : 0;
  }

  // عتبة تكيفية: أرضية ضجيج الملف (المئوي ١٠ لإطارات RMS) +١٠dB،
  // محصورة بين أرضية مطلقة وسقف حتى لا يبتلع كلامٌ متواصل العتبةَ.
  final sorted = [...rms]..sort();
  final noise = sorted.isEmpty
      ? 0.0
      : sorted[(sorted.length * 0.10).floor().clamp(0, sorted.length - 1)];
  final threshold = math.min(0.03, math.max(0.0025, noise * 3.16));

  final speech = [for (final r in rms) r >= threshold];
  // سدّ فجوات صمت قصيرة جدًا داخل كلمة (وقفات حروف ≤٤٠ms)،
  // وإسقاط نتوءات كلام معزولة ≤٤٠ms (نقرة) ما لم تكن كل الكلام.
  for (var f = 1; f + 1 < frameCount; f++) {
    if (!speech[f] && speech[f - 1] && speech[f + 1]) speech[f] = true;
  }
  final runs = _speechRuns(speech, frameSamples, samples.length, sampleRate);
  final keptRuns = [
    for (final r in runs)
      if (r.endSample - r.startSample > frameSamples * 2) r,
  ];
  final speechRuns = keptRuns.isEmpty ? runs : keptRuns;

  WavAnalysis empty() => WavAnalysis(
    sampleRate: sampleRate,
    totalSamples: samples.length,
    pauses: const [],
    internalSilences: const [],
    segments: const [],
    speechDuration: Duration.zero,
    firstSpeechSample: null,
    lastSpeechSample: null,
    peak: peak / 32768.0,
    silenceThresholdRms: threshold,
  );
  if (speechRuns.isEmpty) return empty();

  final minPauseSamples = _samplesFor(config.minPauseDuration, sampleRate);
  final pauses = <AudioInterval>[];
  final internalSilences = <AudioInterval>[];
  for (var i = 0; i + 1 < speechRuns.length; i++) {
    final start = speechRuns[i].endSample;
    final end = speechRuns[i + 1].startSample;
    if (end <= start) continue;
    final gap = AudioInterval(
      startSample: start,
      endSample: end,
      sampleRate: sampleRate,
    );
    internalSilences.add(gap);
    if (end - start >= minPauseSamples) pauses.add(gap);
  }

  // دمج كلام تفصله وقفة أقصر من الحد الأدنى في وحدة واحدة،
  // ثم هامش حولها، ثم تعبئة/دمج/قسم بحدود المقطع.
  final units = <AudioInterval>[];
  for (final run in speechRuns) {
    if (units.isNotEmpty &&
        run.startSample - units.last.endSample < minPauseSamples) {
      units[units.length - 1] = AudioInterval(
        startSample: units.last.startSample,
        endSample: run.endSample,
        sampleRate: sampleRate,
      );
    } else {
      units.add(run);
    }
  }
  final pad = _samplesFor(config.segmentPad, sampleRate);
  final padded = <AudioInterval>[];
  for (final unit in units) {
    final start = math.max(0, unit.startSample - pad);
    final end = math.min(samples.length, unit.endSample + pad);
    if (padded.isNotEmpty && start <= padded.last.endSample) {
      padded[padded.length - 1] = AudioInterval(
        startSample: padded.last.startSample,
        endSample: math.max(padded.last.endSample, end),
        sampleRate: sampleRate,
      );
    } else {
      padded.add(
        AudioInterval(
          startSample: start,
          endSample: end,
          sampleRate: sampleRate,
        ),
      );
    }
  }

  final minSegment = _samplesFor(config.minSegmentDuration, sampleRate);
  final maxSegment = _samplesFor(config.maxSegmentDuration, sampleRate);
  final mergeGap = _samplesFor(config.mergeGapDuration, sampleRate);
  final packed = <AudioInterval>[];
  for (final unit in padded) {
    if (packed.isNotEmpty) {
      final current = packed.last;
      final combined = unit.endSample - current.startSample;
      final gap = unit.startSample - current.endSample;
      if (combined <= maxSegment &&
          (gap <= mergeGap ||
              current.lengthSamples < minSegment ||
              unit.lengthSamples < minSegment)) {
        packed[packed.length - 1] = AudioInterval(
          startSample: current.startSample,
          endSample: unit.endSample,
          sampleRate: sampleRate,
        );
        continue;
      }
    }
    packed.add(unit);
  }

  final silenceRuns = _silenceRuns(
    speech,
    frameSamples,
    samples.length,
    sampleRate,
  );
  final segments = <SpeechSegment>[];
  for (final interval in packed) {
    segments.addAll(
      _splitOversized(
        interval,
        silenceRuns: silenceRuns,
        rms: rms,
        frameSamples: frameSamples,
        minSegment: minSegment,
        maxSegment: maxSegment,
        sampleRate: sampleRate,
      ),
    );
  }
  // علّم الحدود: بداية/نهاية التسجيل أو وقفة مكتشفة بجوارهما.
  final marked = [
    for (var i = 0; i < segments.length; i++)
      SpeechSegment(
        startSample: segments[i].startSample,
        endSample: segments[i].endSample,
        sampleRate: sampleRate,
        startsAfterPause: i == 0 || segments[i].startsAfterPause,
        endsAtPause: i == segments.length - 1 || segments[i].endsAtPause,
      ),
  ];

  final speechSamples = speechRuns.fold(0, (sum, r) => sum + r.lengthSamples);
  return WavAnalysis(
    sampleRate: sampleRate,
    totalSamples: samples.length,
    pauses: List.unmodifiable(pauses),
    internalSilences: List.unmodifiable(internalSilences),
    segments: List.unmodifiable(marked),
    speechDuration: Duration(
      microseconds:
          speechSamples * Duration.microsecondsPerSecond ~/ sampleRate,
    ),
    firstSpeechSample: speechRuns.first.startSample,
    lastSpeechSample: speechRuns.last.endSample,
    peak: peak / 32768.0,
    silenceThresholdRms: threshold,
  );
}

List<AudioInterval> _speechRuns(
  List<bool> speech,
  int frameSamples,
  int total,
  int sampleRate,
) {
  final runs = <AudioInterval>[];
  var start = -1;
  for (var f = 0; f <= speech.length; f++) {
    final isSpeech = f < speech.length && speech[f];
    if (isSpeech && start < 0) start = f;
    if (!isSpeech && start >= 0) {
      runs.add(
        AudioInterval(
          startSample: start * frameSamples,
          endSample: math.min(total, f * frameSamples),
          sampleRate: sampleRate,
        ),
      );
      start = -1;
    }
  }
  return runs;
}

List<AudioInterval> _silenceRuns(
  List<bool> speech,
  int frameSamples,
  int total,
  int sampleRate,
) {
  final runs = <AudioInterval>[];
  var start = -1;
  for (var f = 0; f <= speech.length; f++) {
    final isSilence = f < speech.length && !speech[f];
    if (isSilence && start < 0) start = f;
    if (!isSilence && start >= 0) {
      runs.add(
        AudioInterval(
          startSample: start * frameSamples,
          endSample: math.min(total, f * frameSamples),
          sampleRate: sampleRate,
        ),
      );
      start = -1;
    }
  }
  return runs;
}

/// يقسم مقطعًا فوق الحد الأقصى عند وقفة صالحة (≥٢٥٠ms) أقرب ما
/// تكون للحد، وإلا عند أهدأ إطار في آخر ثانيتين قبل الحد.
List<SpeechSegment> _splitOversized(
  AudioInterval interval, {
  required List<AudioInterval> silenceRuns,
  required Float64List rms,
  required int frameSamples,
  required int minSegment,
  required int maxSegment,
  required int sampleRate,
}) {
  final out = <SpeechSegment>[];
  var start = interval.startSample;
  var startsAfterPause = true;
  while (interval.endSample - start > maxSegment) {
    final latest = start + maxSegment;
    final earliest = start + minSegment;
    int? splitAt;
    var atPause = false;
    // وقفة وسطها داخل النافذة: اختر الأقرب للحد الأقصى (تعبئة كاملة).
    for (final silence in silenceRuns) {
      if (silence.lengthSamples < sampleRate ~/ 4) continue;
      final mid = (silence.startSample + silence.endSample) ~/ 2;
      if (mid >= earliest &&
          mid <= latest &&
          (splitAt == null || mid > splitAt)) {
        splitAt = mid;
        atPause = true;
      }
    }
    if (splitAt == null) {
      final searchFrom = math.max(earliest, latest - sampleRate * 2);
      var bestFrame = searchFrom ~/ frameSamples;
      var bestRms = double.infinity;
      for (
        var f = bestFrame;
        f * frameSamples <= latest && f < rms.length;
        f++
      ) {
        if (rms[f] < bestRms) {
          bestRms = rms[f];
          bestFrame = f;
        }
      }
      splitAt = math.max(earliest, math.min(latest, bestFrame * frameSamples));
    }
    out.add(
      SpeechSegment(
        startSample: start,
        endSample: splitAt,
        sampleRate: sampleRate,
        startsAfterPause: startsAfterPause,
        endsAtPause: atPause,
      ),
    );
    start = splitAt;
    startsAfterPause = atPause;
  }
  out.add(
    SpeechSegment(
      startSample: start,
      endSample: interval.endSample,
      sampleRate: sampleRate,
      startsAfterPause: startsAfterPause,
      endsAtPause: true,
    ),
  );
  return out;
}

// --- تجهيز نسخة الرفع ---

/// يجهّز نسخة رفع أصغر/أوضح من WAV تسجيل، أو يعيد الأصل حرفيًا.
///
/// التقليم: صمت قبل أول كلام وبعد آخره إلى [WavAudioConfig.trimPad]،
/// ووسط صمت داخلي أطول من الحد مع إبقاء وقفة واضحة. التطبيع: رفع
/// فقط بسقف، بذروة مئوية ٩٩٫٥ حتى لا تقود نقرة واحدة المستوى.
PreparedWavUpload prepareWavForUpload(
  List<int> bytes, {
  WavAudioConfig config = const WavAudioConfig(),
}) {
  config.validate();
  final original = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  PreparedWavUpload fallback(String note, [WavAnalysis? analysis]) =>
      PreparedWavUpload(
        bytes: original,
        changed: false,
        note: note,
        originalBytes: original.length,
        originalDuration: analysis?.duration ?? Duration.zero,
        preparedDuration: analysis?.duration ?? Duration.zero,
        gainDb: 0,
        segments: analysis?.segments ?? const [],
        pauses: analysis?.pauses ?? const [],
      );
  if (original.length > config.maxInputBytes) return fallback('too-large');

  final WavPcm16 wav;
  try {
    wav = parseWavPcm16(original);
  } on FormatException {
    return fallback('unsupported-wav');
  }
  final analysis = analyzeWavSamples(wav.samples, config: config);
  if (!analysis.hasSpeech) return fallback('no-speech', analysis);

  final samples = wav.samples;
  final pad = _samplesFor(config.trimPad, wav.sampleRate);
  final keepStart = math.max(0, analysis.firstSpeechSample! - pad);
  final keepEnd = math.min(samples.length, analysis.lastSpeechSample! + pad);

  // فترات محفوظة: [keepStart, keepEnd) ناقص أوساط الصمت الطويل.
  final kept = <(int, int)>[];
  var cursor = keepStart;
  final maxSilence = _samplesFor(config.maxInternalSilence, wav.sampleRate);
  final keepSilence = _samplesFor(config.keepInternalSilence, wav.sampleRate);
  for (final silence in analysis.internalSilences) {
    if (silence.lengthSamples <= maxSilence) continue;
    final removeStart = silence.startSample + keepSilence ~/ 2;
    final removeEnd = silence.endSample - (keepSilence - keepSilence ~/ 2);
    if (removeEnd <= removeStart || removeStart < cursor) continue;
    kept.add((cursor, removeStart));
    cursor = removeEnd;
  }
  kept.add((cursor, keepEnd));

  final keptLength = kept.fold(0, (sum, r) => sum + (r.$2 - r.$1));
  final trimmed = keptLength < samples.length;

  // مستوى: ذروة مئوية ٩٩٫٥ للفترات المحفوظة عبر مدرج تكراري.
  var gain = 1.0;
  if (config.normalize) {
    final percentilePeak = _percentilePeak(samples, kept, 0.995);
    if (percentilePeak >= config.minPeakForGain &&
        percentilePeak < config.targetPeak) {
      final maxGain = math.pow(10, config.maxGainDb / 20).toDouble();
      gain = math.min(config.targetPeak / percentilePeak, maxGain);
      if (gain < 1.12) gain = 1.0; // أقل من ~١dB: لا عبث بلا فائدة.
    }
  }
  if (!trimmed && gain == 1.0) return fallback('already-compact', analysis);

  final out = Int16List(keptLength);
  var write = 0;
  for (final range in kept) {
    for (var i = range.$1; i < range.$2; i++) {
      out[write++] = gain == 1.0
          ? samples[i]
          : (samples[i] * gain).round().clamp(-32768, 32767);
    }
  }
  final encoded = encodeWavPcm16(out, sampleRate: wav.sampleRate);
  // لا نسخة أكبر من الأصل بلا رفع مستوى يبررها.
  if (encoded.length >= original.length && gain == 1.0) {
    return fallback('already-compact', analysis);
  }
  return PreparedWavUpload(
    bytes: encoded,
    changed: true,
    note: null,
    originalBytes: original.length,
    originalDuration: analysis.duration,
    preparedDuration: Duration(
      microseconds:
          keptLength * Duration.microsecondsPerSecond ~/ wav.sampleRate,
    ),
    gainDb: gain == 1.0 ? 0 : 20 * (math.log(gain) / math.ln10),
    segments: analysis.segments,
    pauses: analysis.pauses,
  );
}

double _percentilePeak(
  Int16List samples,
  List<(int, int)> ranges,
  double percentile,
) {
  final histogram = Int32List(32768);
  var total = 0;
  for (final range in ranges) {
    for (var i = range.$1; i < range.$2; i++) {
      histogram[samples[i].abs().clamp(0, 32767)]++;
      total++;
    }
  }
  if (total == 0) return 0;
  final target = (total * percentile).ceil();
  var seen = 0;
  for (var v = 0; v < histogram.length; v++) {
    seen += histogram[v];
    if (seen >= target) return v / 32768.0;
  }
  return 1;
}

/// مقاطع WAV مستقلة عند الوقفات (لرفع مجزأ مستقبلي؛ العقد الحالي
/// ملف واحد فلا تُستعمل في الرفع الآن). فارغة عند صيغة غير مدعومة
/// أو غياب كلام، فلا تُخترع مقاطع من صمت.
List<SegmentWav> segmentWavForUpload(
  List<int> bytes, {
  WavAudioConfig config = const WavAudioConfig(),
}) {
  config.validate();
  if (bytes.length > config.maxInputBytes) return const [];
  final WavPcm16 wav;
  try {
    wav = parseWavPcm16(bytes);
  } on FormatException {
    return const [];
  }
  final analysis = analyzeWavSamples(wav.samples, config: config);
  return [
    for (final segment in analysis.segments)
      SegmentWav(
        segment: segment,
        bytes: encodeWavPcm16(
          Int16List.sublistView(
            wav.samples,
            segment.startSample,
            segment.endSample,
          ),
          sampleRate: wav.sampleRate,
        ),
      ),
  ];
}
