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

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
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
  String? _currentFilePath;
  String? _lastRecordingPath;

  @override
  RecorderPermission get permission => _permission;

  @override
  bool get isRecording => _recording;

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
    if (_recording) throw StateError('التسجيل جارٍ بالفعل');
    if (_permission != RecorderPermission.granted) {
      throw RecorderPermissionException(_permission);
    }
    final dir = await _recordingsDirectory();
    await dir.create(recursive: true);
    final stamp = _clock().millisecondsSinceEpoch;
    final path = '${dir.path}/tasmee_$stamp.wav';
    await _recorder.start(recordConfig, path: path);
    _recording = true;
    _currentFilePath = path;
  }

  @override
  Future<String?> stop() async {
    if (!_recording) return null;
    final path = await _recorder.stop();
    _recording = false;
    _currentFilePath = null;
    return _lastRecordingPath = path;
  }

  @override
  Future<bool> deleteRecording(String path) async {
    if (_recording && path == _currentFilePath) {
      throw StateError('لا يمكن حذف تسجيل جارٍ؛ أوقفه أولًا');
    }
    // حذف مقيد بمجلد التسجيلات: مسار خارجي لا يحذف ملفات أخرى.
    final dir = await _recordingsDirectory();
    final normalizedDir = Directory(dir.path).absolute.path;
    if (!File(path).absolute.path.startsWith('$normalizedDir/')) {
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
    _currentFilePath = null;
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
  recorded,
  playing,
  permissionDenied,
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
  Timer? _ticker;

  RecordingPhase _phase = RecordingPhase.idle;
  String? _recordingPath;
  String? _messageTemplate;
  List<Object?> _messageArgs = const [];
  DateTime? _startedAt;
  Duration _lastDuration = Duration.zero;
  bool _busy = false;

  RecordingPhase get phase => _phase;
  RecorderPermission get permission => recorder.permission;
  bool get isRecording => _phase == RecordingPhase.recording;
  bool get isPlaying => _phase == RecordingPhase.playing;
  bool get isBusy => _busy;

  /// مسار آخر تسجيل مكتمل جاهز للتشغيل/الرفع/الحذف، أو null.
  String? get recordingPath => _recordingPath;

  /// معاينة تجهيز الرفع المحلية بعد الإيقاف (مقاطع عند الوقفات،
  /// حجم بعد تقليم الصمت الطويل) أو null إن تعذّر تحليل الملف.
  /// معاينة فقط: الأصل لا يُعدَّل، والرفع يعيد التجهيز عند الإرسال.
  WavUploadPreview? _uploadPreview;
  WavUploadPreview? get uploadPreview => _uploadPreview;
  bool get hasRecording => _recordingPath != null;

  /// رسالة عربية للمستخدم (حالة أو خطأ)، أو null.
  String? get messageAr => messageFor(AppLanguage.ar);

  /// [messageAr] in the UI language. The stored form is an Arabic
  /// template with {0} slots, so switching language re-renders it.
  String? messageFor(AppLanguage language) =>
      _messageTemplate?.trf(language, _messageArgs);

  /// مدة التسجيل الجاري، أو مدة آخر تسجيل مكتمل.
  Duration get elapsed {
    final started = _startedAt;
    if (isRecording && started != null) return _clock().difference(started);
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
    notifyListeners();
  }

  /// يبدأ التسجيل بعد طلب الإذن. يعيد true إن بدأ فعلًا.
  Future<bool> startRecording() async {
    if (_busy || isRecording) return false;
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
      await recorder.start();
      _startedAt = _clock();
      _lastDuration = Duration.zero;
      _recordingPath = null;
      _uploadPreview = null;
      _ticker?.cancel();
      _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (isRecording) notifyListeners();
      });
      _set(RecordingPhase.recording, messageAr: 'جارٍ التسجيل…');
      return true;
    } on RecorderPermissionException catch (e) {
      _set(RecordingPhase.permissionDenied, messageAr: e.messageAr);
      return false;
    } catch (e) {
      _set(
        RecordingPhase.error,
        messageAr: 'تعذّر بدء التسجيل: {0}',
        messageArgs: [e],
      );
      return false;
    } finally {
      _busy = false;
    }
  }

  /// يوقف التسجيل ويعيد مسار الملف، أو null إن لم يكن جاريًا/فشل.
  Future<String?> stopRecording() async {
    if (_busy || !isRecording) return null;
    _busy = true;
    try {
      final started = _startedAt;
      final path = await recorder.stop();
      _ticker?.cancel();
      _ticker = null;
      if (started != null) _lastDuration = _clock().difference(started);
      _startedAt = null;
      _recordingPath = path;
      _uploadPreview = path == null ? null : await _previewFor(path);
      _set(
        path == null ? RecordingPhase.idle : RecordingPhase.recorded,
        messageAr: path == null ? 'لم يكن هناك تسجيل جارٍ.' : 'اكتمل التسجيل.',
      );
      return path;
    } catch (e) {
      _ticker?.cancel();
      _ticker = null;
      _set(
        RecordingPhase.error,
        messageAr: 'تعذّر إيقاف التسجيل: {0}',
        messageArgs: [e],
      );
      return null;
    } finally {
      _busy = false;
    }
  }

  /// زر واحد: بدء إن كان خاملًا، إيقاف إن كان يسجل.
  Future<void> toggleRecording() async {
    if (isRecording) {
      await stopRecording();
    } else {
      await startRecording();
    }
  }

  /// يشغّل آخر تسجيل. يعيد false إن لا تسجيل أو لا مشغل مربوط.
  Future<bool> playRecording() async {
    final path = _recordingPath;
    final player = playback;
    if (path == null || player == null || isRecording) return false;
    try {
      await player.play(path);
      _set(RecordingPhase.playing, messageAr: 'جارٍ تشغيل تسجيلك…');
      return true;
    } catch (e) {
      _set(
        RecordingPhase.error,
        messageAr: 'تعذّر تشغيل التسجيل: {0}',
        messageArgs: [e],
      );
      return false;
    }
  }

  Future<void> stopPlayback() async {
    await playback?.stop();
    if (_phase == RecordingPhase.playing) {
      _set(RecordingPhase.recorded);
    }
  }

  /// يحذف آخر تسجيل من الجهاز (يوقف التشغيل أولًا؛ وإن كان التسجيل
  /// جاريًا يوقفه ثم يحذف). يعيد true إن حُذف فعلًا.
  Future<bool> deleteRecording() async {
    if (_busy) return false;
    if (isRecording) await stopRecording();
    final path = _recordingPath;
    if (path == null) return false;
    _busy = true;
    try {
      await playback?.stop();
      final deleted = await recorder.deleteRecording(path);
      if (deleted) {
        _recordingPath = null;
        _uploadPreview = null;
        _lastDuration = Duration.zero;
        _set(RecordingPhase.idle, messageAr: 'حُذف التسجيل.');
      } else {
        _set(RecordingPhase.recorded, messageAr: 'لم يُعثر على ملف التسجيل.');
      }
      return deleted;
    } catch (e) {
      _set(
        RecordingPhase.error,
        messageAr: 'تعذّر حذف التسجيل: {0}',
        messageArgs: [e],
      );
      return false;
    } finally {
      _busy = false;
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
    _ticker?.cancel();
    _completeSub?.cancel();
    // المتحكم يملك المسجل والمشغل الممررين له.
    unawaited(recorder.dispose());
    final player = playback;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }
}
