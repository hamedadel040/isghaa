// SPDX-License-Identifier: AGPL-3.0-or-later
// مشغل صوت محلي لتطبيق «إصغاء».
//
// النطاق بصدق: يشغّل فقط ما هو على جهاز المستخدم أصلًا —
//   1. تسجيلات المستخدم نفسه (مجلد مستندات التطبيق/recordings،
//      وهو نفس مجلد DeviceRecorder في recording.dart).
//   2. دروس مسجلة محليًا (مجلد مستندات التطبيق/lessons) إن وُضعت
//      ملفاتها على الجهاز.
//   3. ملفات صوت يختارها المستخدم بنفسه من جهازه عبر منتقي ملفات
//      النظام (حزمة file_picker)، وتُنسخ إلى مجلد التطبيق/audio
//      حتى تبقى متاحة بعد إغلاق المنتقي (مسارات المنتقي المؤقتة
//      على Android/iOS لا يُعتمد عليها للبقاء).
//
// لا قرّاء ولا تسجيلات خارجية هنا إطلاقًا: أي صوت لغير المستخدم
// ينتظر تراخيصه ومراجعته، ولا يُبث ولا يُنزَّل من هذا المشغل.
//
// البنية مثل recording.dart: منفذ [LocalPlayerPort] بتنفيذ حقيقي
// عبر audioplayers ووهمي للاختبارات، ومتحكم [LocalPlayerController]
// (ChangeNotifier) يحمل الحالة ورسائل عربية للواجهة.
import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'i18n.dart';

/// من أين جاء الملف المحلي.
enum LocalAudioSource {
  /// تسجيل صوّره المستخدم بنفسه داخل التطبيق.
  recording('تسجيلي'),

  /// درس مسجل موجود محليًا على الجهاز.
  lesson('درس محلي'),

  /// ملف اختاره المستخدم من جهازه ونُسخ إلى مجلد التطبيق.
  picked('من جهازي');

  const LocalAudioSource(this.labelAr);

  final String labelAr;

  String labelFor(AppLanguage language) => labelAr.tr(language);
}

/// امتدادات الصوت المقبولة في القائمة والمنتقي.
///
/// ملحوظة صدق: قبول الامتداد لا يضمن أن مشغل المنصة يفك ترميز
/// الملف فعليًا (يختلف Android عن iOS)؛ فشل التشغيل يظهر للمستخدم
/// كحالة خطأ واضحة بدل صمت.
const Set<String> supportedAudioExtensions = {
  'mp3',
  'm4a',
  'aac',
  'wav',
  'ogg',
  'opus',
  'flac',
  'amr',
};

/// هل ينتهي [path] بامتداد صوت مدعوم (دون حساسية لحالة الأحرف)؟
bool isSupportedAudioPath(String path) {
  final name = path.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return false;
  return supportedAudioExtensions.contains(
    name.substring(dot + 1).toLowerCase(),
  );
}

/// ملف صوت محلي واحد في القائمة.
class LocalAudioItem {
  const LocalAudioItem({
    required this.path,
    required this.name,
    required this.source,
    this.bytes,
    this.modified,
  });

  /// المسار الكامل على الجهاز. هو هوية العنصر (المساواة به).
  final String path;

  /// اسم العرض (اسم الملف عادة).
  final String name;
  final LocalAudioSource source;

  /// الحجم بالبايت إن عُرف.
  final int? bytes;

  /// آخر تعديل إن عُرف (للترتيب والعرض).
  final DateTime? modified;

  @override
  bool operator ==(Object other) =>
      other is LocalAudioItem && other.path == path;

  @override
  int get hashCode => path.hashCode;

  @override
  String toString() => 'LocalAudioItem($source, $path)';
}

/// مجلد يُمسح بحثًا عن صوت محلي مع مصدر ملفاته.
typedef LocalAudioDir = ({Directory dir, LocalAudioSource source});

/// المجلدات الافتراضية داخل مستندات التطبيق:
/// recordings (تسجيلات المستخدم) وlessons (دروس محلية)
/// وaudio (ملفات اختارها المستخدم ونُسخت).
Future<List<LocalAudioDir>> defaultLocalAudioDirs() async {
  final docs = await getApplicationDocumentsDirectory();
  return [
    (
      dir: Directory('${docs.path}/recordings'),
      source: LocalAudioSource.recording,
    ),
    (dir: Directory('${docs.path}/lessons'), source: LocalAudioSource.lesson),
    (dir: Directory('${docs.path}/audio'), source: LocalAudioSource.picked),
  ];
}

/// يمسح [dirs] (بما فيها المجلدات الفرعية) ويعيد ملفات الصوت
/// المدعومة مرتبة بالأحدث تعديلًا أولًا ثم بالاسم.
///
/// المجلد غير الموجود أو غير القابل للقراءة يُتخطى بهدوء (القائمة
/// الفارغة حالة طبيعية قبل أول تسجيل)، والمسار المكرر بين مجلدين
/// يظهر مرة واحدة بمصدر أول مجلد وجده.
Future<List<LocalAudioItem>> scanLocalAudio(List<LocalAudioDir> dirs) async {
  final byPath = <String, LocalAudioItem>{};
  for (final entry in dirs) {
    try {
      if (!await entry.dir.exists()) continue;
      await for (final entity in entry.dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File || !isSupportedAudioPath(entity.path)) continue;
        if (byPath.containsKey(entity.path)) continue;
        int? bytes;
        DateTime? modified;
        try {
          final stat = await entity.stat();
          bytes = stat.size;
          modified = stat.modified;
        } on FileSystemException {
          // ملف اختفى أثناء المسح: يبقى في القائمة بلا حجم/تاريخ،
          // وفشل تشغيله لاحقًا سيظهر كخطأ واضح.
        }
        byPath[entity.path] = LocalAudioItem(
          path: entity.path,
          name: entity.path.split(RegExp(r'[/\\]')).last,
          source: entry.source,
          bytes: bytes,
          modified: modified,
        );
      }
    } on FileSystemException {
      continue;
    }
  }
  final items = byPath.values.toList()
    ..sort((a, b) {
      final am = a.modified;
      final bm = b.modified;
      if (am != null && bm != null) {
        final byDate = bm.compareTo(am);
        if (byDate != 0) return byDate;
      } else if (am != null) {
        return -1;
      } else if (bm != null) {
        return 1;
      }
      return a.name.compareTo(b.name);
    });
  return items;
}

/// ينسخ ملفًا اختاره المستخدم إلى [destDir] ويعيد عنصره.
///
/// النسخ مقصود: مسار منتقي النظام قد يكون مؤقتًا أو مقيدًا بإذن
/// ينتهي، فالنسخة داخل مجلد التطبيق هي ما يُشغَّل لاحقًا بثبات.
/// تعارض الاسم يُحل بلاحقة « (1)» و« (2)»… دون الكتابة فوق ملف
/// موجود. إن كان الملف أصلًا داخل [destDir] بنفس الاسم أُعيد كما
/// هو دون نسخ. يرمي [ArgumentError] لامتداد غير مدعوم.
Future<LocalAudioItem> importAudioFile(
  String sourcePath,
  Directory destDir, {
  String? preferredName,
}) async {
  var rawName = (preferredName ?? sourcePath.split(RegExp(r'[/\\]')).last)
      .trim();
  // اسم العرض/النسخ لا يحمل فواصل مسار أبدًا. وإن جاء اسم المنتقي
  // بلا امتداد مدعوم بينما مسار الملف نفسه مدعوم، نأخذ اسم المسار.
  if (!isSupportedAudioPath(rawName.split(RegExp(r'[/\\]')).last) &&
      isSupportedAudioPath(sourcePath)) {
    rawName = sourcePath.split(RegExp(r'[/\\]')).last;
  }
  final name = rawName.split(RegExp(r'[/\\]')).last;
  if (name.isEmpty || !isSupportedAudioPath(name)) {
    throw ArgumentError.value(name, 'name', 'امتداد صوت غير مدعوم');
  }
  await destDir.create(recursive: true);
  final source = File(sourcePath);
  if (source.absolute.path == '${destDir.absolute.path}/$name') {
    final stat = await source.stat();
    return LocalAudioItem(
      path: source.path,
      name: name,
      source: LocalAudioSource.picked,
      bytes: stat.size,
      modified: stat.modified,
    );
  }
  final dot = name.lastIndexOf('.');
  final stem = name.substring(0, dot);
  final ext = name.substring(dot);
  var candidate = File('${destDir.path}/$name');
  var suffix = 1;
  while (await candidate.exists()) {
    candidate = File('${destDir.path}/$stem ($suffix)$ext');
    suffix++;
  }
  final copied = await source.copy(candidate.path);
  final stat = await copied.stat();
  return LocalAudioItem(
    path: copied.path,
    name: copied.path.split(RegExp(r'[/\\]')).last,
    source: LocalAudioSource.picked,
    bytes: stat.size,
    modified: stat.modified,
  );
}

/// نتيجة اختيار ملفات من الجهاز.
class LocalAudioPickResult {
  const LocalAudioPickResult({required this.items, required this.skipped});

  /// ملفات نُسخت بنجاح إلى مجلد التطبيق. فارغة عند إلغاء الاختيار.
  final List<LocalAudioItem> items;

  /// ملفات اختيرت لكن تعذّر جلب مسارها المحلي أو نسخها، فتُركت.
  final int skipped;
}

/// منفذ اختيار ملفات صوت من جهاز المستخدم.
abstract interface class LocalAudioPicker {
  Future<LocalAudioPickResult> pickAndImport();
}

/// منتقي حقيقي عبر file_picker: منتقي نظام التشغيل نفسه، مقيد
/// بامتدادات الصوت المدعومة، ثم نسخ إلى مجلد التطبيق/audio.
class DeviceLocalAudioPicker implements LocalAudioPicker {
  DeviceLocalAudioPicker({Future<Directory> Function()? importDirectory})
    : _importDirectory = importDirectory ?? _defaultImportDirectory;

  static Future<Directory> _defaultImportDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/audio');
  }

  final Future<Directory> Function() _importDirectory;

  @override
  Future<LocalAudioPickResult> pickAndImport() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'اختر ملفات صوت من جهازك',
      type: FileType.custom,
      allowedExtensions: supportedAudioExtensions.toList()..sort(),
    );
    if (files.isEmpty) {
      return const LocalAudioPickResult(items: [], skipped: 0);
    }
    final destDir = await _importDirectory();
    final items = <LocalAudioItem>[];
    var skipped = 0;
    for (final file in files) {
      final path = file.path;
      if (path == null) {
        // لا مسار محلي (سحابة/ويب): لا نسخ ولا تشغيل من هنا.
        skipped++;
        continue;
      }
      try {
        items.add(
          await importAudioFile(path, destDir, preferredName: file.name),
        );
      } on Object {
        skipped++;
      }
    }
    return LocalAudioPickResult(items: items, skipped: skipped);
  }
}

/// منفذ تشغيل ملف محلي واحد في كل مرة.
abstract interface class LocalPlayerPort {
  /// موضع التشغيل الحالي أثناء التقدم.
  Stream<Duration> get onPosition;

  /// مدة الملف الحالي حين يعرفها المشغل.
  Stream<Duration> get onDuration;

  /// انتهاء التشغيل طبيعيًا (لا عند الإيقاف اليدوي).
  Stream<void> get onComplete;

  Future<void> play(String path, {required double rate});
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setRate(double rate);
  Future<void> dispose();
}

/// مشغل حقيقي عبر audioplayers لملف محلي.
class AudioplayersLocalPlayer implements LocalPlayerPort {
  AudioplayersLocalPlayer({AudioPlayer? player})
    : _player = player ?? AudioPlayer();

  final AudioPlayer _player;

  @override
  Stream<Duration> get onPosition => _player.onPositionChanged;

  @override
  Stream<Duration> get onDuration => _player.onDurationChanged;

  @override
  Stream<void> get onComplete => _player.onPlayerComplete.map<void>((_) {});

  @override
  Future<void> play(String path, {required double rate}) async {
    await _player.stop();
    await _player.play(DeviceFileSource(path));
    if (rate != 1.0) await _player.setPlaybackRate(rate);
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setRate(double rate) => _player.setPlaybackRate(rate);

  @override
  Future<void> dispose() => _player.dispose();
}

/// مشغل وهمي للاختبارات: لا يصدر صوتًا، يسجل النداءات ويحاكي
/// الأحداث يدويًا عبر [emitPosition]/[emitDuration]/[complete].
class FakeLocalPlayer implements LocalPlayerPort {
  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durationController =
      StreamController<Duration>.broadcast();
  final StreamController<void> _completeController =
      StreamController<void>.broadcast();

  final List<String> playedPaths = [];
  final List<double> playedRates = [];
  final List<Duration> seeks = [];
  final List<double> ratesSet = [];
  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;
  bool disposed = false;

  /// إن ضُبط، يرميه [play] بدل النجاح (محاكاة ملف تالف/غير مدعوم).
  Object? playError;

  @override
  Stream<Duration> get onPosition => _positionController.stream;

  @override
  Stream<Duration> get onDuration => _durationController.stream;

  @override
  Stream<void> get onComplete => _completeController.stream;

  @override
  Future<void> play(String path, {required double rate}) async {
    final error = playError;
    if (error != null) throw error;
    playedPaths.add(path);
    playedRates.add(rate);
  }

  @override
  Future<void> pause() async => pauseCount++;

  @override
  Future<void> resume() async => resumeCount++;

  @override
  Future<void> stop() async => stopCount++;

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  Future<void> setRate(double rate) async => ratesSet.add(rate);

  void emitPosition(Duration position) => _positionController.add(position);

  void emitDuration(Duration duration) => _durationController.add(duration);

  /// يحاكي انتهاء التشغيل طبيعيًا.
  void complete() => _completeController.add(null);

  @override
  Future<void> dispose() async {
    disposed = true;
    await _positionController.close();
    await _durationController.close();
    await _completeController.close();
  }
}

/// حالة المشغل كما تراها الواجهة.
enum LocalPlayerPhase {
  idle('اختر ملفًا للتشغيل'),
  loading('جارٍ تجهيز الملف…'),
  playing('جارٍ التشغيل'),
  paused('متوقف مؤقتًا'),
  completed('انتهى التشغيل'),
  error('تعذّر التشغيل');

  const LocalPlayerPhase(this.labelAr);

  final String labelAr;

  String labelFor(AppLanguage language) => labelAr.tr(language);
}

/// سرعات التشغيل المعروضة (مفيدة لمراجعة درس أو تسجيل ببطء/سرعة).
const List<double> localPlayerRates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

/// تنسيق مدة للعرض: `3:07` أو `1:02:03`، والسالب يصبح `0:00`.
String formatPlaybackDuration(Duration duration) {
  final total = duration.isNegative ? 0 : duration.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:${minutes.toString().padLeft(2, '0')}:$ss';
  return '$minutes:$ss';
}

/// متحكم المشغل المحلي: قائمة، ملف حالي، تشغيل/إيقاف مؤقت/إيقاف،
/// تقديم وتأخير، سرعة، تالٍ/سابق — برسائل عربية وحالة واضحة.
///
/// المتحكم يملك [player] الممرر له ويحرره في [dispose].
class LocalPlayerController extends ChangeNotifier {
  LocalPlayerController({required this.player}) {
    _positionSub = player.onPosition.listen((position) {
      if (_current == null) return;
      _position = _clampToDuration(position);
      notifyListeners();
    });
    _durationSub = player.onDuration.listen((duration) {
      if (_current == null) return;
      _duration = duration.isNegative ? Duration.zero : duration;
      _position = _clampToDuration(_position);
      notifyListeners();
    });
    _completeSub = player.onComplete.listen((_) {
      if (_current == null) return;
      _phase = LocalPlayerPhase.completed;
      if (_duration > Duration.zero) _position = _duration;
      _messageTemplate = 'انتهى تشغيل «{0}».';
      _messageArgs = [_current!.name];
      notifyListeners();
    });
  }

  final LocalPlayerPort player;
  late final StreamSubscription<Duration> _positionSub;
  late final StreamSubscription<Duration> _durationSub;
  late final StreamSubscription<void> _completeSub;

  List<LocalAudioItem> _items = const [];
  LocalAudioItem? _current;
  LocalPlayerPhase _phase = LocalPlayerPhase.idle;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _rate = 1.0;
  String? _messageTemplate;
  List<Object?> _messageArgs = const [];
  bool _busy = false;

  /// يزيد عند كل تشغيل/إزالة/استبدال قائمة، حتى لا يكتب تشغيلٌ
  /// تأخر اكتمالُه فوق حالة أحدث (إزالة أثناء التحميل مثلًا).
  int _generation = 0;

  List<LocalAudioItem> get items => List.unmodifiable(_items);
  LocalAudioItem? get current => _current;
  LocalPlayerPhase get phase => _phase;
  Duration get position => _position;

  /// مدة الملف الحالي؛ صفر حتى يعرفها المشغل.
  Duration get duration => _duration;
  double get rate => _rate;
  String? get messageAr => messageFor(AppLanguage.ar);

  /// [messageAr] in the UI language (stored as an Arabic template).
  String? messageFor(AppLanguage language) =>
      _messageTemplate?.trf(language, _messageArgs);
  bool get isPlaying => _phase == LocalPlayerPhase.playing;
  bool get isBusy => _busy;

  /// تقدم 0..1 لشريط التقديم، أو 0 إن لم تُعرف المدة بعد.
  double get progress {
    if (_duration <= Duration.zero) return 0;
    final value = _position.inMilliseconds / _duration.inMilliseconds;
    return value.clamp(0.0, 1.0);
  }

  int get _currentIndex => _current == null ? -1 : _items.indexOf(_current!);

  bool get hasNext => _items.isNotEmpty && _currentIndex < _items.length - 1;

  bool get hasPrevious => _currentIndex > 0;

  Duration _clampToDuration(Duration value) {
    if (value.isNegative) return Duration.zero;
    if (_duration > Duration.zero && value > _duration) return _duration;
    return value;
  }

  void _set(
    LocalPlayerPhase phase, {
    String? messageAr,
    List<Object?> messageArgs = const [],
  }) {
    _phase = phase;
    _messageTemplate = messageAr;
    _messageArgs = messageArgs;
    notifyListeners();
  }

  /// يستبدل القائمة (بعد مسح المجلدات). إن اختفى الملف الحالي من
  /// القائمة الجديدة أُوقف التشغيل وعاد المشغل خاملًا.
  Future<void> setItems(List<LocalAudioItem> items) async {
    final seen = <String>{};
    _items = [
      for (final item in items)
        if (seen.add(item.path)) item,
    ];
    if (_current != null && !_items.contains(_current)) {
      _generation++;
      await _stopInternal();
      _current = null;
      _position = Duration.zero;
      _duration = Duration.zero;
      _set(LocalPlayerPhase.idle);
    } else {
      notifyListeners();
    }
  }

  /// يضيف عناصر جديدة (من المنتقي) دون تكرار، في مقدمة القائمة
  /// لأنها الأحدث اختيارًا. يعيد عدد ما أُضيف فعلًا.
  int addItems(List<LocalAudioItem> items) {
    final existing = {for (final item in _items) item.path};
    final fresh = [
      for (final item in items)
        if (existing.add(item.path)) item,
    ];
    if (fresh.isEmpty) return 0;
    _items = [...fresh, ..._items];
    notifyListeners();
    return fresh.length;
  }

  /// يشغّل [item] من البداية بالسرعة الحالية. يعيد true إن بدأ.
  Future<bool> playItem(LocalAudioItem item) async {
    if (_busy) return false;
    _busy = true;
    final generation = ++_generation;
    _current = item;
    _position = Duration.zero;
    _duration = Duration.zero;
    _set(
      LocalPlayerPhase.loading,
      messageAr: 'جارٍ تجهيز «{0}»…',
      messageArgs: [item.name],
    );
    try {
      await player.play(item.path, rate: _rate);
      if (generation != _generation) {
        // أُزيل/استُبدل أثناء التحميل: لا نكتب فوق الحالة الأحدث.
        await _stopInternal();
        return false;
      }
      // ملف قصير اكتمل قبل عودة play(): «انتهى» أحدث من «جارٍ».
      if (_phase == LocalPlayerPhase.completed) return true;
      _set(
        LocalPlayerPhase.playing,
        messageAr: 'جارٍ تشغيل «{0}».',
        messageArgs: [item.name],
      );
      return true;
    } on Object catch (e) {
      if (generation != _generation || _phase == LocalPlayerPhase.completed) {
        return false;
      }
      _set(
        LocalPlayerPhase.error,
        messageAr:
            'تعذّر تشغيل «{0}». قد يكون الملف تالفًا أو '
            'بترميز لا يدعمه جهازك. ({1})',
        messageArgs: [item.name, e],
      );
      return false;
    } finally {
      _busy = false;
    }
  }

  /// زر التشغيل الرئيسي: إيقاف مؤقت أثناء التشغيل، استئناف عند
  /// الإيقاف المؤقت، إعادة من البداية بعد الانتهاء/الخطأ.
  Future<void> togglePlayPause() async {
    switch (_phase) {
      case LocalPlayerPhase.playing:
        await pause();
      case LocalPlayerPhase.paused:
        await resume();
      case LocalPlayerPhase.completed ||
          LocalPlayerPhase.error ||
          LocalPlayerPhase.idle:
        // بعد الانتهاء/الخطأ/الإيقاف الكامل: إعادة من البداية
        // إن كان هناك ملف مختار.
        final item = _current;
        if (item != null) await playItem(item);
      case LocalPlayerPhase.loading:
        break;
    }
  }

  Future<void> pause() async {
    if (_phase != LocalPlayerPhase.playing) return;
    final generation = _generation;
    try {
      await player.pause();
      // اكتمل الملف أو بدأ غيره أثناء الانتظار: حالته أحدث،
      // و«متوقف مؤقتًا» بعدها كانت تُحيي ملفًا منتهيًا.
      if (!_still(generation, LocalPlayerPhase.playing)) return;
      _set(LocalPlayerPhase.paused, messageAr: 'متوقف مؤقتًا.');
    } on Object catch (e) {
      if (!_still(generation, LocalPlayerPhase.playing)) return;
      _set(
        LocalPlayerPhase.error,
        messageAr: 'تعذّر الإيقاف المؤقت. ({0})',
        messageArgs: [e],
      );
    }
  }

  Future<void> resume() async {
    if (_phase != LocalPlayerPhase.paused) return;
    final generation = _generation;
    try {
      await player.resume();
      if (!_still(generation, LocalPlayerPhase.paused)) return;
      _set(
        LocalPlayerPhase.playing,
        messageAr: 'جارٍ تشغيل «{0}».',
        messageArgs: [_current?.name],
      );
    } on Object catch (e) {
      if (!_still(generation, LocalPlayerPhase.paused)) return;
      _set(
        LocalPlayerPhase.error,
        messageAr: 'تعذّر الاستئناف. ({0})',
        messageArgs: [e],
      );
    }
  }

  /// هل ما زالت الحالة هي نفسها التي بدأت عندها عملية معلّقة؟
  bool _still(int generation, LocalPlayerPhase phase) =>
      generation == _generation && _phase == phase;

  Future<void> _stopInternal() async {
    try {
      await player.stop();
    } on Object {
      // الإيقاف أفضل جهد: الحالة المحلية تُصفَّر على أي حال.
    }
  }

  /// إيقاف كامل وتصفير الموضع؛ الملف الحالي يبقى مختارًا لإعادة
  /// تشغيله بزر التشغيل.
  Future<void> stop() async {
    if (_current == null) return;
    final generation = ++_generation;
    await _stopInternal();
    // بدأ تشغيل جديد أثناء الإيقاف: لا نصفّر حالته.
    if (generation != _generation) return;
    _position = Duration.zero;
    _set(LocalPlayerPhase.idle, messageAr: 'أُوقف التشغيل.');
  }

  /// تقديم/تأخير إلى موضع مطلق، مقيدًا بحدود المدة المعروفة.
  /// بعد الانتهاء، الرجوع لموضع أبكر يترك المشغل متوقفًا مؤقتًا
  /// عند ذلك الموضع حتى يستأنف المستخدم.
  Future<void> seekTo(Duration target) async {
    if (_current == null ||
        (_phase != LocalPlayerPhase.playing &&
            _phase != LocalPlayerPhase.paused &&
            _phase != LocalPlayerPhase.completed)) {
      return;
    }
    final clamped = _clampToDuration(target);
    final generation = _generation;
    final phase = _phase;
    try {
      await player.seek(clamped);
      // اكتمل/تغيّر الملف أثناء التقديم: موضعه أحدث من هدفنا.
      if (!_still(generation, phase)) return;
      _position = clamped;
      if (_phase == LocalPlayerPhase.completed && clamped < _duration) {
        _phase = LocalPlayerPhase.paused;
        _messageTemplate = 'متوقف مؤقتًا عند {0}.';
        _messageArgs = [formatPlaybackDuration(clamped)];
      }
      notifyListeners();
    } on Object catch (e) {
      if (!_still(generation, phase)) return;
      _set(
        LocalPlayerPhase.error,
        messageAr: 'تعذّر التقديم/التأخير. ({0})',
        messageArgs: [e],
      );
    }
  }

  /// تقديم أو تأخير نسبي (موجب للأمام)، مثل ±10 ثوانٍ.
  Future<void> seekBy(Duration delta) => seekTo(_position + delta);

  /// تغيير سرعة التشغيل. القيم خارج [localPlayerRates] تُقيَّد
  /// لأقرب حد آمن 0.5..2.0. تطبق فورًا إن كان هناك ملف حالي.
  Future<void> setRate(double rate) async {
    // clamp(NaN) يعيد الحد الأقصى في Dart: سرعة تالفة كانت
    // تقفز بالتشغيل لأسرع حد صامتة؛ تبقى السرعة الحالية.
    if (rate.isNaN) return;
    final clamped = rate.clamp(0.5, 2.0);
    if (clamped == _rate) return;
    _rate = clamped;
    notifyListeners();
    if (_current == null ||
        _phase == LocalPlayerPhase.idle ||
        _phase == LocalPlayerPhase.completed) {
      return;
    }
    final generation = _generation;
    final phase = _phase;
    try {
      await player.setRate(clamped);
    } on Object catch (e) {
      if (!_still(generation, phase)) return;
      _set(
        LocalPlayerPhase.error,
        messageAr: 'تعذّر تغيير سرعة التشغيل. ({0})',
        messageArgs: [e],
      );
    }
  }

  /// الملف التالي في القائمة (دون التفاف). يعيد false عند النهاية.
  Future<bool> playNext() async {
    if (!hasNext) return false;
    return playItem(_items[_currentIndex + 1]);
  }

  /// الملف السابق في القائمة (دون التفاف). يعيد false عند البداية.
  Future<bool> playPrevious() async {
    if (!hasPrevious) return false;
    return playItem(_items[_currentIndex - 1]);
  }

  /// يزيل عنصرًا من القائمة فقط — لا يحذف الملف من الجهاز.
  /// إن كان هو الحالي أُوقف التشغيل أولًا.
  Future<void> removeItem(LocalAudioItem item) async {
    if (_current == item) {
      _generation++;
      await _stopInternal();
      _current = null;
      _position = Duration.zero;
      _duration = Duration.zero;
      _phase = LocalPlayerPhase.idle;
      _messageTemplate = 'أُزيل «{0}» من القائمة (الملف باقٍ على جهازك).';
      _messageArgs = [item.name];
    }
    _items = [
      for (final i in _items)
        if (i != item) i,
    ];
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_positionSub.cancel());
    unawaited(_durationSub.cancel());
    unawaited(_completeSub.cancel());
    unawaited(player.dispose());
    super.dispose();
  }
}
