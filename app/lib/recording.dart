// SPDX-License-Identifier: AGPL-3.0-or-later
// تسجيل التلاوة الحقيقي وتشغيلها لتطبيق «إصغاء».
//
// - [DeviceRecorder]: تنفيذ [RecorderPort] بحزمة record — WAV أحادي
//   القناة 16kHz (الصيغة التي ينتظرها نموذج التحليل)، إذن ميكروفون،
//   حذف الملف. الملفات في مجلد مستندات التطبيق/recordings.
// - [AudioPlayback]: تنفيذ [PlaybackPort] بحزمة audioplayers لتشغيل
//   التسجيل المحلي قبل رفعه.
// - [RecordingController]: حالات جاهزة للواجهة (ChangeNotifier) تجمع
//   المسجل والمشغل ورسائل عربية للمستخدم.
//
// ملحوظة صدق: حزمة record تعيد bool للإذن فقط، فلا تميّز الرفض
// النهائي (permanentlyDenied) عن الرفض العادي على الجهاز الحقيقي؛
// الحالة موجودة في الواجهة للوهمي ولأي تنفيذ مستقبلي أدق.
import 'dart:async';
import 'dart:io';
import 'dart:math' show Random;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'i18n.dart';
import 'tasmee_session.dart';
import 'wav_audio.dart';

/// رُفض إذن الميكروفون فلم يبدأ التسجيل.
class RecorderPermissionException implements Exception {
  const RecorderPermissionException(this.permission);

  final RecorderPermission permission;

  String get messageAr => permission == RecorderPermission.permanentlyDenied
      ? 'إذن الميكروفون مرفوض نهائيًا. فعّله من إعدادات الجهاز ثم حاول مجددًا.'
      : 'إذن الميكروفون غير ممنوح، فلم يبدأ التسجيل.';

  String messageFor(AppLanguage language) => messageAr.tr(language);

  @override
  String toString() => 'RecorderPermissionException($permission): $messageAr';
}

/// تطبيع معجمي لمسار مطلق: يحلّ «.» و«..» والمقاطع الفارغة بلا
/// لمس القرص (لا روابط رمزية: حذف رابط داخل المجلد يحذف الرابط
/// نفسه لا هدفه). «..» عند الجذر يبقى عند الجذر.
String _normalizeAbsolutePath(String path) {
  final segments = <String>[];
  for (final segment in path.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (segments.isNotEmpty) segments.removeLast();
    } else {
      segments.add(segment);
    }
  }
  return '/${segments.join('/')}';
}

/// مسجل حقيقي عبر حزمة record: WAV ‏16kHz mono.
class DeviceRecorder implements RecorderPort {
  DeviceRecorder({
    AudioRecorder? recorder,
    Future<Directory> Function()? recordingsDirectory,
    DateTime Function()? clock,
  }) : _recorderOrNull = recorder,
       _recordingsDirectory = recordingsDirectory ?? _defaultDirectory,
       _clock = clock ?? DateTime.now;

  /// إعداد التسجيل الموحد: WAV أحادي 16kHz، بلا معالجات تغيّر الصوت
  /// (echo/noise/gain مطفأة) حتى يصل النموذجَ صوتٌ خام قدر الإمكان.
  static const RecordConfig recordConfig = RecordConfig(
    encoder: AudioEncoder.wav,
    sampleRate: 16000,
    numChannels: 1,
    bitRate: 256000, // 16kHz × 16-bit mono
    autoGain: false,
    echoCancel: false,
    noiseSuppress: false,
  );

  static Future<Directory> _defaultDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/recordings');
  }

  // كسول: إنشاء AudioRecorder يخاطب منصة التسجيل فورًا، فلا يحدث
  // لمجرد فتح قسم التسميع — أول طلب إذن/تسجيل فعلي ينشئه. هكذا
  // لا ينهار فتح الشاشة على منصة بلا مسجل ولا يُطلب شيء قبل الحاجة.
  AudioRecorder? _recorderOrNull;
  AudioRecorder get _recorder => _recorderOrNull ??= AudioRecorder();
  final Future<Directory> Function() _recordingsDirectory;
  final DateTime Function() _clock;

  RecorderPermission _permission = RecorderPermission.unknown;
  bool _recording = false;
  bool _paused = false;

  /// بدء جارٍ لم يكتمل: بدء ثانٍ متزامن كان يمر من فحص
  /// [_recording] (لا يُضبط إلا بعد بدء المنصة) فيفتح تسجيلين.
  bool _starting = false;
  int _startCounter = 0;
  String? _currentFilePath;
  String? _lastRecordingPath;

  final StreamController<RecorderStoppedEvent> _stoppedController =
      StreamController<RecorderStoppedEvent>.broadcast();
  StreamSubscription<RecordStop>? _stoppedSub;

  @override
  RecorderPermission get permission => _permission;

  @override
  bool get isRecording => _recording;

  @override
  bool get isPaused => _paused;

  @override
  Stream<RecorderStoppedEvent> get onStopped => _stoppedController.stream;

  /// اشتراك كسول عند أول تسجيل فعلي: انتهاء من جهة المنصة
  /// (مكالمة/مقاطعة/مسار/خطأ) يُعلن للمتحكم بمسار ما كُتب،
  /// فلا يبقى التطبيق معتقدًا أن الميكروفون ما زال يسجل.
  void _listenForPlatformStop() {
    _stoppedSub ??= _recorder.onStopped().listen((event) {
      if (event.reason == RecordStopReason.stop) return;
      _recording = false;
      _paused = false;
      _currentFilePath = null;
      if (event.path != null) _lastRecordingPath = event.path;
      _stoppedController.add(RecorderStoppedEvent(path: event.path));
    });
  }

  @override
  String? get currentFilePath => _currentFilePath;

  @override
  String? get lastRecordingPath => _lastRecordingPath;

  @override
  Future<RecorderPermission> requestPermission() async {
    final granted = await _recorder.hasPermission();
    return _permission = granted
        ? RecorderPermission.granted
        : RecorderPermission.denied;
  }

  @override
  Future<void> start() async {
    if (_recording || _starting) throw StateError('التسجيل جارٍ بالفعل');
    if (_permission != RecorderPermission.granted) {
      throw RecorderPermissionException(_permission);
    }
    _starting = true;
    try {
      // الإذن قد يُسحب من إعدادات الجهاز بعد منحه: إعادة فحص بلا
      // طلب جديد، فلا يبدأ تسجيل صامت/فاشل بلا رسالة إذن واضحة.
      if (!await _recorder.hasPermission(request: false)) {
        _permission = RecorderPermission.denied;
        throw const RecorderPermissionException(RecorderPermission.denied);
      }
      final dir = await _recordingsDirectory();
      await dir.create(recursive: true);
      // اسم فريد حتى لو رجعت ساعة الجهاز أو بدأ تسجيلان في
      // المللي ثانية نفسها: الطابع وحده كان يكتب فوق تسجيل سابق.
      final stamp = _clock().millisecondsSinceEpoch;
      final unique =
          '${_startCounter++}_${Random.secure().nextInt(1 << 32).toRadixString(16)}';
      final path = '${dir.path}/tasmee_${stamp}_$unique.wav';
      _listenForPlatformStop();
      await _recorder.start(recordConfig, path: path);
      _recording = true;
      _paused = false;
      _currentFilePath = path;
    } finally {
      _starting = false;
    }
  }

  @override
  Future<String?> stop() async {
    if (!_recording) return null;
    final path = await _recorder.stop();
    _recording = false;
    _paused = false;
    _currentFilePath = null;
    return _lastRecordingPath = path;
  }

  @override
  Future<void> pause() async {
    if (!_recording || _paused) throw StateError('لا تسجيل جارٍ يُوقف');
    await _recorder.pause();
    _paused = true;
  }

  @override
  Future<void> resume() async {
    if (!_recording || !_paused) throw StateError('لا تسجيل موقوف يُستأنف');
    // قد يرمي إن أخذت مقاطعة جهاز الإدخال؛ تبقى الحالة موقوفة
    // حتى لا يدّعي التطبيق تسجيلًا لا يحدث.
    await _recorder.resume();
    _paused = false;
  }

  @override
  Future<void> cancel() async {
    if (!_recording) return;
    await _recorder.cancel();
    _recording = false;
    _paused = false;
    _currentFilePath = null;
  }

  @override
  Future<bool> deleteRecording(String path) async {
    if (_recording && path == _currentFilePath) {
      throw StateError('لا يمكن حذف تسجيل جارٍ؛ أوقفه أولًا');
    }
    // حذف مقيد بمجلد التسجيلات: مسار خارجي لا يحذف ملفات أخرى.
    // File.absolute لا يطبّع «..» (مُتحقق منه)، فمسار مثل
    // recordings/../secret كان يمر من فحص البادئة ويحذف خارجه؛
    // التطبيع المعجمي للمقاطع هنا هو الحارس الفعلي.
    final dir = await _recordingsDirectory();
    final normalizedDir = _normalizeAbsolutePath(
      Directory(dir.path).absolute.path,
    );
    final normalizedPath = _normalizeAbsolutePath(File(path).absolute.path);
    if (!normalizedPath.startsWith('$normalizedDir/')) {
      throw ArgumentError.value(path, 'path', 'خارج مجلد التسجيلات');
    }
    final file = File(path);
    if (!await file.exists()) {
      if (path == _lastRecordingPath) _lastRecordingPath = null;
      return false;
    }
    await file.delete();
    if (path == _lastRecordingPath) _lastRecordingPath = null;
    return true;
  }

  @override
  Future<void> dispose() async {
    _recording = false;
    _paused = false;
    _currentFilePath = null;
    await _stoppedSub?.cancel();
    _stoppedSub = null;
    await _stoppedController.close();
    // إن لم يُنشأ المسجل أصلًا فلا شيء يُحرَّر ولا منصة تُخاطب.
    await _recorderOrNull?.dispose();
    _recorderOrNull = null;
  }
}

/// منفذ تشغيل تسجيل محلي.
abstract interface class PlaybackPort {
  bool get isPlaying;
  String? get currentPath;

  /// ينطلق عند انتهاء التشغيل طبيعيًا (لا عند الإيقاف اليدوي).
  Stream<void> get onComplete;

  Future<void> play(String path);
  Future<void> stop();
  Future<void> dispose();
}

/// مشغل حقيقي عبر audioplayers لملف محلي.
class AudioPlayback implements PlaybackPort {
  AudioPlayback({AudioPlayer? player}) : _playerOrNull = player;

  // كسول كالمسجل: إنشاء AudioPlayer يخاطب منصة الصوت فورًا، فلا
  // يحدث لمجرد فتح قسم التسميع — أول تشغيل فعلي ينشئه ويشترك في
  // حدث الاكتمال.
  AudioPlayer? _playerOrNull;
  AudioPlayer get _player {
    final player = _playerOrNull ??= AudioPlayer();
    // الاشتراك مرة واحدة عند أول استخدام فعلي، محقونًا كان المشغل
    // أم منشأً هنا.
    _completeSub ??= player.onPlayerComplete.listen((_) {
      _playing = false;
      _currentPath = null;
      _completeController.add(null);
    });
    return player;
  }

  final StreamController<void> _completeController =
      StreamController<void>.broadcast();
  StreamSubscription<void>? _completeSub;
  bool _playing = false;
  String? _currentPath;

  @override
  bool get isPlaying => _playing;

  @override
  String? get currentPath => _currentPath;

  @override
  Stream<void> get onComplete => _completeController.stream;

  @override
  Future<void> play(String path) async {
    await _player.stop();
    await _player.play(DeviceFileSource(path));
    _playing = true;
    _currentPath = path;
  }

  @override
  Future<void> stop() async {
    // إيقاف قبل أي تشغيل لا ينشئ مشغلًا من العدم.
    await _playerOrNull?.stop();
    _playing = false;
    _currentPath = null;
  }

  @override
  Future<void> dispose() async {
    await _completeSub?.cancel();
    await _completeController.close();
    await _playerOrNull?.dispose();
    _playerOrNull = null;
  }
}

/// مشغل وهمي للاختبارات: لا يصدر صوتًا، يحاكي الحالات فقط.
class FakePlayback implements PlaybackPort {
  final StreamController<void> _completeController =
      StreamController<void>.broadcast();
  bool _playing = false;
  String? _currentPath;
  int playCount = 0;
  int stopCount = 0;
  bool disposed = false;

  @override
  bool get isPlaying => _playing;

  @override
  String? get currentPath => _currentPath;

  @override
  Stream<void> get onComplete => _completeController.stream;

  @override
  Future<void> play(String path) async {
    playCount++;
    _playing = true;
    _currentPath = path;
  }

  @override
  Future<void> stop() async {
    stopCount++;
    _playing = false;
    _currentPath = null;
  }

  /// يحاكي انتهاء التشغيل طبيعيًا.
  void complete() {
    _playing = false;
    _currentPath = null;
    _completeController.add(null);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _completeController.close();
  }
}

/// حالة التسجيل كما تراها الواجهة.
enum RecordingPhase {
  idle,
  requestingPermission,
  recording,

  /// موقوف مؤقتًا بطلب المستخدم، قابل للاستئناف في الملف نفسه.
  paused,
  recorded,
  playing,
  permissionDenied,

  /// أنهته مقاطعة (مكالمة/خروج من التطبيق)؛ ما كُتب قبلها صالح
  /// ومحفوظ، ولا يُستأنف الميكروفون تلقائيًا أبدًا.
  interrupted,

  /// ملف فارغ/تالف/قصير جدًا: لا تشغيل ولا تحليل له.
  invalidRecording,
  error,
}

/// متحكم تسجيل/تشغيل جاهز للربط بالواجهة.
///
/// الاستخدام النموذجي:
/// ```dart
/// final controller = RecordingController(
///   recorder: DeviceRecorder(),
///   playback: AudioPlayback(),
/// );
/// // زر التسجيل: controller.toggleRecording()
/// // بعد الإيقاف: controller.recordingPath لرفعه للتحليل
/// // تشغيل/حذف: controller.playRecording() / controller.deleteRecording()
/// ```
class RecordingController extends ChangeNotifier {
  RecordingController({
    required this.recorder,
    this.playback,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _stoppedSub = recorder.onStopped.listen((event) {
      if (event.interrupted) unawaited(_finalizeInterrupted(event.path));
    });
    _completeSub = playback?.onComplete.listen((_) {
      if (_phase == RecordingPhase.playing) {
        _phase = RecordingPhase.recorded;
        _messageTemplate = null;
        _messageArgs = const [];
        notifyListeners();
      }
    });
  }

  final RecorderPort recorder;
  final PlaybackPort? playback;
  final DateTime Function() _clock;
  StreamSubscription<void>? _completeSub;
  StreamSubscription<RecorderStoppedEvent>? _stoppedSub;
  Timer? _ticker;

  RecordingPhase _phase = RecordingPhase.idle;
  String? _recordingPath;

  /// ملفات مرفوضة (تالفة/قصيرة) فشل حذفها التلقائي وبقيت على
  /// الجهاز لحذف يدوي لاحق. قائمة لا مسار واحد: بدء تسجيل جديد
  /// أو إلغاؤه أو نجاحه كان يصفّر المسار الواحد فيبقى الملف
  /// يتيمًا بلا أي طريق لحذفه من الواجهة.
  final List<String> _pendingDeletePaths = [];
  WavRecordingProblem? _problem;
  String? _messageTemplate;
  List<Object?> _messageArgs = const [];
  DateTime? _startedAt;

  /// زمن مقاطع التسجيل المنتهية قبل إيقاف مؤقت؛ المنقضي لا
  /// يحسب زمن الإيقاف.
  Duration _accumulated = Duration.zero;
  Duration _lastDuration = Duration.zero;
  bool _busy = false;

  /// جيل نية التشغيل: بدء التشغيل عملية غير متزامنة لا يحميها
  /// [_busy] (التسجيل/الحذف يجب أن يبقيا متاحين أثناءها)، فأي
  /// إيقاف/حذف/مقاطعة/بدء تسجيل أثناء تعليق `play` على المنصة
  /// يرفع الجيل، واكتمال البدء المتأخر يجد نيته ملغاة فيوقف
  /// المشغل ولا يعلن «يُشغَّل» فوق حالة أحدث (تسجيل حي، ملف
  /// محذوف، أو خروج من التطبيق).
  int _playbackGeneration = 0;

  /// بدء تشغيل معلّق الآن: ضغطة ثانية لا تبدأ تشغيلًا موازيًا.
  bool _playStarting = false;

  /// بعد [dispose] لا إشعار ولا بدء جديد: عملية غير متزامنة كانت
  /// جارية (طلب إذن مثلًا) قد تكمل بعد إغلاق الشاشة، و
  /// notifyListeners بعد dispose يرمي، وبدء الميكروفون بعده تسريب.
  bool _disposed = false;

  /// مقاطعة وصلت أثناء عملية مشغولة (إيقاف مؤقت/طلب إذن/بدء):
  /// إسقاطها كان يترك الميكروفون يسجّل في الخلفية أو يضيّع ما
  /// أنهته المنصة. تُنفَّذ فور انتهاء العملية الجارية.
  ({bool platformStopped, String? path})? _pendingInterruption;

  RecordingPhase get phase => _phase;
  RecorderPermission get permission => recorder.permission;
  bool get isRecording => _phase == RecordingPhase.recording;
  bool get isPaused => _phase == RecordingPhase.paused;

  /// تسجيل حي (جارٍ أو موقوف مؤقتًا) لم يُحفظ بعد.
  bool get hasLiveRecording => isRecording || isPaused;
  bool get isPlaying => _phase == RecordingPhase.playing;
  bool get isBusy => _busy;

  /// سبب رفض آخر ملف إن كان [RecordingPhase.invalidRecording].
  WavRecordingProblem? get recordingProblem => _problem;

  /// مسار آخر تسجيل مكتمل جاهز للتشغيل/الرفع/الحذف، أو null.
  String? get recordingPath => _recordingPath;

  /// معاينة تجهيز الرفع المحلية بعد الإيقاف (مقاطع عند الوقفات،
  /// حجم بعد تقليم الصمت الطويل) أو null إن تعذّر تحليل الملف.
  /// معاينة فقط: الأصل لا يُعدَّل، والرفع يعيد التجهيز عند الإرسال.
  WavUploadPreview? _uploadPreview;
  WavUploadPreview? get uploadPreview => _uploadPreview;
  bool get hasRecording => _recordingPath != null;

  /// ملف مرفوض بقي على الجهاز بعد فشل حذفه التلقائي، فيعرض
  /// له حذف يدوي؛ لا يصلح للتشغيل ولا التحليل أبدًا.
  bool get hasInvalidRecordingFile => _pendingDeletePaths.isNotEmpty;

  /// رسالة عربية للمستخدم (حالة أو خطأ)، أو null.
  String? get messageAr => messageFor(AppLanguage.ar);

  /// [messageAr] in the UI language. The stored form is an Arabic
  /// template with {0} slots, so switching language re-renders it.
  String? messageFor(AppLanguage language) =>
      _messageTemplate?.trf(language, _messageArgs);

  /// مدة التسجيل الجاري، أو مدة آخر تسجيل مكتمل.
  Duration get elapsed {
    final started = _startedAt;
    if (isRecording && started != null) {
      // ساعة جهاز ترجع للخلف (ضبط يدوي/NTP) لا تجعل المنقضي سالبًا.
      final segment = _clock().difference(started);
      return _accumulated + (segment.isNegative ? Duration.zero : segment);
    }
    if (isPaused) return _accumulated;
    return _lastDuration;
  }

  void _set(
    RecordingPhase phase, {
    String? messageAr,
    List<Object?> messageArgs = const [],
  }) {
    _phase = phase;
    _messageTemplate = messageAr;
    _messageArgs = messageArgs;
    if (!_disposed) notifyListeners();
  }

  /// إنهاء عملية مشغولة وتنفيذ أي مقاطعة انتظرتها، إن بقي تسجيل
  /// حي تخصه. بدء فشل بعد مقاطعة لا يحتاج شيئًا (لا ميكروفون).
  void _endBusy() {
    _busy = false;
    final pending = _pendingInterruption;
    _pendingInterruption = null;
    if (pending == null || _disposed) return;
    // انتهاء المنصة أثناء إيقاف مؤقت فاشل ترك المرحلة «خطأ» لا
    // حية، لكن الملف المكتوب ما زال يستحق الحفظ والرسالة؛ أما
    // مقاطعة دورة حياة بلا تسجيل حي فلا شيء توقفه.
    if (!pending.platformStopped && !hasLiveRecording) return;
    if (pending.platformStopped &&
        _recordingPath != null &&
        (pending.path == null || pending.path == _recordingPath)) {
      return; // الإيقاف العادي سبقها وحفظ الملف نفسه.
    }
    scheduleMicrotask(() {
      if (_disposed || _busy) return;
      if (pending.platformStopped) {
        unawaited(_finalizeInterrupted(pending.path, fromPending: true));
      } else if (hasLiveRecording) {
        unawaited(handleInterruption());
      }
    });
  }

  void _ensureTicker() {
    _ticker ??= Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (isRecording && !_disposed) notifyListeners();
    });
  }

  /// فشل إيقاف/إيقاف مؤقت/إلغاء والمسجل ما زال حيًا على المنصة:
  /// الحالة تعود حية (يسجّل/موقوف كما يقول المسجل) حتى يبقى زر
  /// الإيقاف/الإلغاء متاحًا؛ مرحلة «خطأ» كانت تحبس الميكروفون
  /// مفتوحًا بلا أي مسار واجهة لإغلاقه.
  void _failLiveOperation(String liveTemplate, String deadTemplate, Object e) {
    if (recorder.isRecording) {
      if (!recorder.isPaused) _ensureTicker();
      _set(
        recorder.isPaused ? RecordingPhase.paused : RecordingPhase.recording,
        messageAr: liveTemplate,
        messageArgs: [e],
      );
    } else {
      _ticker?.cancel();
      _ticker = null;
      _set(RecordingPhase.error, messageAr: deadTemplate, messageArgs: [e]);
    }
  }

  /// يبدأ التسجيل بعد طلب الإذن. يعيد true إن بدأ فعلًا.
  Future<bool> startRecording() async {
    if (_disposed || _busy || hasLiveRecording) return false;
    _playbackGeneration++;
    _busy = true;
    try {
      await playback?.stop();
      if (recorder.permission != RecorderPermission.granted) {
        _set(RecordingPhase.requestingPermission);
        final permission = await recorder.requestPermission();
        if (permission != RecorderPermission.granted) {
          _set(
            RecordingPhase.permissionDenied,
            messageAr: RecorderPermissionException(permission).messageAr,
          );
          return false;
        }
      }
      if (_disposed) return false;
      await recorder.start();
      _startedAt = _clock();
      _accumulated = Duration.zero;
      _lastDuration = Duration.zero;
      _recordingPath = null;
      _problem = null;
      _uploadPreview = null;
      _ticker?.cancel();
      _ticker = null;
      _ensureTicker();
      _set(RecordingPhase.recording, messageAr: 'جارٍ التسجيل…');
      return true;
    } on RecorderPermissionException catch (e) {
      _set(RecordingPhase.permissionDenied, messageAr: e.messageAr);
      return false;
    } catch (e) {
      // إذن سُحب بعد منحه: رسالة إذن لا خطأ خام.
      if (recorder.permission != RecorderPermission.granted) {
        _set(
          RecordingPhase.permissionDenied,
          messageAr: RecorderPermissionException(recorder.permission).messageAr,
        );
      } else {
        _set(
          RecordingPhase.error,
          messageAr: 'تعذّر بدء التسجيل: {0}',
          messageArgs: [e],
        );
      }
      return false;
    } finally {
      _endBusy();
    }
  }

  /// يوقف التسجيل ويعيد مسار الملف الصالح، أو null إن لم يكن
  /// جاريًا/فشل/كان الملف تالفًا أو قصيرًا (الحالة والرسالة
  /// توضحان، ولا يُعرض للتحليل).
  Future<String?> stopRecording() async {
    if (_disposed || _busy || !hasLiveRecording) return null;
    _busy = true;
    try {
      final path = await recorder.stop();
      return await _finalize(path, interrupted: false);
    } catch (e) {
      _failLiveOperation(
        'تعذّر إيقاف التسجيل: {0}. ما زال الميكروفون يسجّل؛ حاول الإيقاف مجددًا أو ألغِ التسجيل.',
        'تعذّر إيقاف التسجيل: {0}',
        e,
      );
      return null;
    } finally {
      _endBusy();
    }
  }

  /// يوقف مؤقتًا بطلب المستخدم؛ الاستئناف في الملف نفسه.
  Future<bool> pauseRecording() async {
    if (_disposed || _busy || !isRecording) return false;
    _busy = true;
    try {
      await recorder.pause();
      final started = _startedAt;
      if (started != null) {
        final segment = _clock().difference(started);
        if (!segment.isNegative) _accumulated += segment;
      }
      _startedAt = null;
      _set(
        RecordingPhase.paused,
        messageAr: 'أُوقف التسجيل مؤقتًا. اضغط استئناف للمتابعة من حيث توقفت.',
      );
      return true;
    } catch (e) {
      _failLiveOperation(
        'تعذّر إيقاف التسجيل مؤقتًا: {0}. ما زال الميكروفون يسجّل؛ يمكنك إيقافه وحفظه أو إلغاءه.',
        'تعذّر إيقاف التسجيل مؤقتًا: {0}',
        e,
      );
      return false;
    } finally {
      _endBusy();
    }
  }

  /// يستأنف تسجيلًا موقوفًا مؤقتًا. فشله (جهاز إدخال أخذته
  /// مقاطعة) يبقيه موقوفًا قابلًا للحفظ/الإلغاء، لا «يسجل» كذبًا.
  Future<bool> resumeRecording() async {
    if (_disposed || _busy || !isPaused) return false;
    _busy = true;
    try {
      await recorder.resume();
      _startedAt = _clock();
      _set(RecordingPhase.recording, messageAr: 'استُؤنف التسجيل…');
      return true;
    } catch (e) {
      _set(
        RecordingPhase.paused,
        messageAr:
            'تعذّر استئناف التسجيل: {0}. ما سُجّل قبل الإيقاف ما زال '
            'محفوظًا؛ أوقف التسجيل لحفظه أو ألغِه.',
        messageArgs: [e],
      );
      return false;
    } finally {
      _endBusy();
    }
  }

  /// يلغي التسجيل الحي ويحذف ما كُتب منه؛ لا ملف ولا تحليل بعده.
  Future<bool> cancelRecording() async {
    if (_disposed || _busy || !hasLiveRecording) return false;
    _playbackGeneration++;
    _busy = true;
    try {
      final livePath = recorder.currentFilePath;
      await recorder.cancel();
      _ticker?.cancel();
      _ticker = null;
      _startedAt = null;
      _accumulated = Duration.zero;
      _lastDuration = Duration.zero;
      _recordingPath = null;
      _problem = null;
      _uploadPreview = null;
      // إلغاء المنصة يحذف ملفه عادة؛ حذف احتياطي مقيد بمجلد
      // التسجيلات إن بقي، وفشله لا يعيد إحياء تسجيل أُلغي.
      var deletePending = false;
      if (livePath != null) {
        try {
          if (!await recorder.deleteRecording(livePath) &&
              await File(livePath).exists()) {
            deletePending = true;
          }
        } catch (_) {
          deletePending = true;
        }
        if (deletePending && !_pendingDeletePaths.contains(livePath)) {
          _pendingDeletePaths.add(livePath);
        }
      }
      _set(
        RecordingPhase.idle,
        messageAr: deletePending
            ? 'أُلغي التسجيل، لكن تعذّر حذف ملفه من الجهاز؛ احذفه من زر حذف الملف المتبقي.'
            : 'أُلغي التسجيل وحُذف ما سُجّل منه.',
      );
      return true;
    } catch (e) {
      _failLiveOperation(
        'تعذّر إلغاء التسجيل: {0}. ما زال التسجيل قائمًا؛ حاول الإلغاء مجددًا أو أوقفه لحفظه.',
        'تعذّر إلغاء التسجيل: {0}',
        e,
      );
      return false;
    } finally {
      _endBusy();
    }
  }

  /// مقاطعة خارجية (مكالمة/خروج من التطبيق/إخفاؤه): يُحفظ ما
  /// كُتب إن صلح ولا يُستأنف الميكروفون تلقائيًا عند العودة،
  /// فالعودة قد تكون وسط مكالمة أو بلا نية تسجيل. التشغيل
  /// يتوقف ويبقى التسجيل محفوظًا.
  Future<void> handleInterruption() async {
    if (isPlaying || _playStarting) {
      // بدء تشغيل معلّق أيضًا: إسقاط المقاطعة لأن المرحلة لم
      // تصبح «يُشغَّل» بعد كان يترك الصوت يبدأ في الخلفية بعد
      // خروج التطبيق. رفع الجيل يلغي نية البدء المعلّقة.
      _playbackGeneration++;
      await playback?.stop();
      if (_phase == RecordingPhase.playing ||
          _phase == RecordingPhase.recorded) {
        _set(
          RecordingPhase.recorded,
          messageAr:
              'توقّف تشغيل تسجيلك بسبب مقاطعة. التسجيل نفسه محفوظ '
              'على جهازك.',
        );
      }
      return;
    }
    if (_busy) {
      // حتى أثناء طلب الإذن/البدء: إن اكتمل البدء بعد خروج
      // التطبيق من المقدمة أوقفته المقاطعة المنتظرة فورًا بدل
      // تسجيل في الخلفية بلا علم المستخدم.
      _pendingInterruption ??= (platformStopped: false, path: null);
      return;
    }
    if (!hasLiveRecording) return;
    _busy = true;
    try {
      final path = await recorder.stop();
      await _finalize(path, interrupted: true);
    } catch (_) {
      // المنصة قد تكون أنهته أصلًا؛ مسار آخر تسجيل إن وجد يُفحص،
      // وإلا رسالة مقاطعة صريحة بلا ادعاء حفظ.
      final path = recorder.lastRecordingPath;
      if (path != null && !recorder.isRecording) {
        await _finalize(path, interrupted: true);
      } else {
        _ticker?.cancel();
        _ticker = null;
        _startedAt = null;
        _set(
          RecordingPhase.interrupted,
          messageAr:
              'توقّف التسجيل بسبب مقاطعة (مكالمة أو خروج من '
              'التطبيق)، ولم يكتمل حفظه. سجّل مجددًا.',
        );
      }
    } finally {
      _endBusy();
    }
  }

  /// ربط دورة حياة التطبيق بالمقاطعة: أي خروج عن الواجهة أثناء
  /// تسجيل/تشغيل يُعامل كمقاطعة؛ العودة لا تستأنف شيئًا وحدها.
  Future<void> handleAppLifecycleState(AppLifecycleState state) async {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        await handleInterruption();
      case AppLifecycleState.resumed:
        break;
    }
  }

  /// انتهاء من جهة المنصة وصل عبر [RecorderPort.onStopped].
  Future<void> _finalizeInterrupted(
    String? path, {
    bool fromPending = false,
  }) async {
    if (_busy) {
      // المنصة أنهته فعلًا؛ إسقاط الحدث كان يترك الواجهة تعتقد
      // أن الميكروفون يسجّل ويضيّع الملف المكتوب.
      _pendingInterruption = (platformStopped: true, path: path);
      return;
    }
    if (!hasLiveRecording && !fromPending) return;
    _busy = true;
    try {
      await _finalize(path ?? recorder.lastRecordingPath, interrupted: true);
    } finally {
      _endBusy();
    }
  }

  /// قبول ملف منتهٍ بعد فحصه إن وجد فعليًا على الجهاز: التالف/
  /// الفارغ/القصير يُرفض برسالة واضحة ولا يصل للتحليل. ملف لا
  /// يوجد (مسجل وهمي في الاختبارات) يبقى بلا حكم هنا، وعميل
  /// التحليل يرفضه عند الرفع برسالة «لم يُعثر».
  Future<String?> _finalize(String? path, {required bool interrupted}) async {
    _ticker?.cancel();
    _ticker = null;
    _lastDuration = elapsed;
    _startedAt = null;
    _accumulated = Duration.zero;
    if (path == null) {
      _recordingPath = null;
      _uploadPreview = null;
      _set(
        interrupted ? RecordingPhase.interrupted : RecordingPhase.idle,
        messageAr: interrupted
            ? 'توقّف التسجيل بسبب مقاطعة (مكالمة أو خروج من '
                  'التطبيق)، ولم يكتمل حفظه. سجّل مجددًا.'
            : 'لم يكن هناك تسجيل جارٍ.',
      );
      return null;
    }
    final problem = await _problemFor(path);
    if (problem != null) {
      _recordingPath = null;
      // ملف لا يصلح لشيء لا يبقى يتيمًا على الجهاز؛ الحذف
      // أفضل-جهد ومقيد بمجلد التسجيلات في التنفيذ الحقيقي،
      // وفشله يبقي المسار لحذف يدوي لاحق.
      try {
        if (!await recorder.deleteRecording(path) &&
            await File(path).exists()) {
          _pendingDeletePaths.add(path);
        }
      } catch (_) {
        if (!_pendingDeletePaths.contains(path)) {
          _pendingDeletePaths.add(path);
        }
      }
      _problem = problem;
      _uploadPreview = null;
      _set(
        RecordingPhase.invalidRecording,
        messageAr: interrupted
            ? 'توقّف التسجيل بسبب مقاطعة، وما سُجّل قبلها قصير جدًا '
                  'أو تالف فلا يصلح للتحليل. سجّل مجددًا.'
            : problem.messageAr,
      );
      return null;
    }
    _recordingPath = path;
    _problem = null;
    _uploadPreview = await _previewFor(path);
    // حد تحليل الباك إند الافتراضي ١٨٠ ثانية: تسجيل أطول يبقى
    // صالحًا للتشغيل والحفظ المحلي، لكن إعلان ذلك الآن أوفر من
    // رفض بعد رفع كامل. المعاينة بعد تقليم الصمت قد تدخله الحد.
    final preparedSeconds = _uploadPreview?.preparedDuration.inSeconds;
    final tooLongForAnalysis =
        _lastDuration > const Duration(seconds: 180) &&
        (preparedSeconds == null || preparedSeconds > 180);
    _set(
      interrupted ? RecordingPhase.interrupted : RecordingPhase.recorded,
      messageAr: interrupted
          ? 'توقّف التسجيل بسبب مقاطعة (مكالمة أو خروج من التطبيق). '
                'ما سُجّل قبلها محفوظ على جهازك؛ يمكنك تشغيله أو '
                'تحليله أو تسجيل جديد.'
          : tooLongForAnalysis
          ? 'اكتمل التسجيل وحُفظ على جهازك، لكنه أطول من حد التحليل (٣ دقائق)؛ قسّم التسميع لمقاطع أقصر عند الوقفات لتحليله.'
          : 'اكتمل التسجيل.',
    );
    return path;
  }

  Future<WavRecordingProblem?> _problemFor(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      if (await file.length() > 64 * 1024 * 1024) {
        return WavRecordingProblem.corrupt;
      }
      return validateWavRecordingBytes(await file.readAsBytes());
    } catch (_) {
      return WavRecordingProblem.corrupt;
    }
  }

  /// زر واحد: بدء إن كان خاملًا، إيقاف وحفظ إن كان يسجل/موقوفًا.
  Future<void> toggleRecording() async {
    if (hasLiveRecording) {
      await stopRecording();
    } else {
      await startRecording();
    }
  }

  /// يشغّل آخر تسجيل. يعيد false إن لا تسجيل أو لا مشغل مربوط.
  Future<bool> playRecording() async {
    final path = _recordingPath;
    final player = playback;
    if (_disposed ||
        _busy ||
        _playStarting ||
        path == null ||
        player == null ||
        hasLiveRecording) {
      return false;
    }
    final generation = _playbackGeneration;
    _playStarting = true;
    try {
      await player.play(path);
      if (_disposed || generation != _playbackGeneration) {
        // أُلغيت نية التشغيل أثناء بدئه (إيقاف/حذف/مقاطعة/تسجيل
        // جديد): المنصة قد تكون بدأت فعلًا بعد إيقافها، فيُوقف
        // المشغل الآن ولا تُدهس الحالة الأحدث بمرحلة تشغيل.
        try {
          await player.stop();
        } catch (_) {}
        return false;
      }
      if (!player.isPlaying) {
        // انتهى طبيعيًا قبل أن يعود بدء التشغيل (ملف قصير):
        // حدث الاكتمال مرّ والمرحلة لم تكن «يُشغَّل» بعد فلم
        // يلتقطه المستمع، وإعلان تشغيل الآن يعلّق الواجهة عليه.
        _set(RecordingPhase.recorded);
        return true;
      }
      _set(RecordingPhase.playing, messageAr: 'جارٍ تشغيل تسجيلك…');
      return true;
    } catch (e) {
      // فشل بدء أُلغيت نيته أصلًا لا يدهس حالة أحدث بمرحلة خطأ.
      if (_disposed || generation != _playbackGeneration) return false;
      _set(
        RecordingPhase.error,
        messageAr: 'تعذّر تشغيل التسجيل: {0}',
        messageArgs: [e],
      );
      return false;
    } finally {
      _playStarting = false;
    }
  }

  Future<void> stopPlayback() async {
    _playbackGeneration++;
    await playback?.stop();
    if (_phase == RecordingPhase.playing) {
      _set(RecordingPhase.recorded);
    }
  }

  Future<void> _deletePendingFiles() async {
    for (final pending in [..._pendingDeletePaths]) {
      try {
        if (await recorder.deleteRecording(pending) ||
            !await File(pending).exists()) {
          _pendingDeletePaths.remove(pending);
        }
      } catch (_) {}
    }
  }

  /// يحذف الملفات المتبقية وحدها دون مسّ تسجيل صالح قائم:
  /// زر «حذف الملف المتبقي» لا يجوز أن يحذف تسجيل الجلسة
  /// الصالح معه. يعيد true إن لم يبقَ ملف متبقٍّ.
  Future<bool> deleteInvalidRecordingFiles() async {
    if (_disposed || _busy || isPlaying || _pendingDeletePaths.isEmpty) {
      return _pendingDeletePaths.isEmpty;
    }
    _busy = true;
    try {
      await _deletePendingFiles();
      final gone = _pendingDeletePaths.isEmpty;
      _set(
        gone
            ? (_recordingPath != null
                  ? RecordingPhase.recorded
                  : RecordingPhase.idle)
            : RecordingPhase.error,
        // تسجيل صالح باقٍ: «حُذف التسجيل» كذب عليه، فتُمسح
        // الرسالة ويبقى هو ظاهرًا بأزراره.
        messageAr: gone
            ? (_recordingPath != null ? null : 'حُذف التسجيل.')
            : 'تعذّر حذف التسجيل: {0}',
        messageArgs: gone ? const [] : [_pendingDeletePaths.first],
      );
      return gone;
    } finally {
      _endBusy();
    }
  }

  /// يحذف آخر تسجيل من الجهاز (يوقف التشغيل أولًا؛ وإن كان التسجيل
  /// جاريًا يوقفه ثم يحذف)، ومعه أي ملف مرفوض بقي بعد فشل حذفه
  /// التلقائي. بلا تسجيل صالح يحذف الملفات المتبقية وحدها.
  /// يعيد true إن حُذف التسجيل الصالح فعلًا، أو إن حُذفت
  /// المتبقية كلها عند غيابه.
  Future<bool> deleteRecording() async {
    if (_disposed || _busy) return false;
    _playbackGeneration++;
    if (hasLiveRecording) await stopRecording();
    final path = _recordingPath;
    if (path == null && _pendingDeletePaths.isEmpty) return false;
    _busy = true;
    try {
      await playback?.stop();
      var deleted = false;
      if (path != null) {
        deleted = await recorder.deleteRecording(path);
        // محذوف فعلًا أو لا ملف أصلًا: لا يبقى «تسجيل» وهمي
        // قابل للتحليل. بقاء الملف مع false يبقيه تسجيلًا
        // قائمًا قابلًا لإعادة المحاولة، لا وهميًا يُنسى.
        if (deleted || !await File(path).exists()) {
          _recordingPath = null;
          _problem = null;
          _uploadPreview = null;
          _lastDuration = Duration.zero;
        } else {
          _set(
            RecordingPhase.error,
            messageAr: 'تعذّر حذف التسجيل: {0}',
            messageArgs: [path],
          );
          return false;
        }
      }
      // الملفات المتبقية تُحاول معه؛ فشل واحد يبقيه وحده
      // لحذف يدوي تالٍ ولا يعيد إحياء ما حُذف.
      await _deletePendingFiles();
      if (path == null) {
        deleted = _pendingDeletePaths.isEmpty;
        _set(
          deleted ? RecordingPhase.idle : RecordingPhase.error,
          messageAr: deleted ? 'حُذف التسجيل.' : 'تعذّر حذف التسجيل: {0}',
          messageArgs: deleted ? const [] : [_pendingDeletePaths.first],
        );
        return deleted;
      }
      _set(
        RecordingPhase.idle,
        messageAr: deleted ? 'حُذف التسجيل.' : 'لم يُعثر على ملف التسجيل.',
      );
      return deleted;
    } catch (e) {
      _set(
        RecordingPhase.error,
        messageAr: 'تعذّر حذف التسجيل: {0}',
        messageArgs: [e],
      );
      return false;
    } finally {
      _endBusy();
    }
  }

  /// يحلّل ملف التسجيل محليًا للمعاينة؛ أي فشل (ملف وهمي/غير
  /// WAV/ضخم) يعني لا معاينة، لا خطأ يعطّل التسجيل نفسه.
  Future<WavUploadPreview?> _previewFor(String path) async {
    try {
      final file = File(path);
      if (await file.length() > 64 * 1024 * 1024) return null;
      final prepared = prepareWavForUpload(await file.readAsBytes());
      return prepared.isFallback ? null : prepared.preview;
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _playbackGeneration++;
    _pendingInterruption = null;
    _ticker?.cancel();
    _completeSub?.cancel();
    _stoppedSub?.cancel();
    // المتحكم يملك المسجل والمشغل الممررين له.
    unawaited(recorder.dispose());
    final player = playback;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }
}
