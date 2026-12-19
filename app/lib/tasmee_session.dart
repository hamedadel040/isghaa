import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'content_packs.dart';
import 'content_packs_page.dart';
import 'pack_content.dart';
import 'analysis_client.dart';
import 'dev_endpoint.dart';
import 'error_report.dart';
import 'error_stats.dart';
import 'error_stats_page.dart';
import 'hifz_ai_signal.dart';
import 'i18n.dart';
import 'onboarding.dart';
import 'tajweed_page.dart';
import 'tasmee_hiding.dart';
import 'quran_data.dart';
import 'riwayat.dart';
import 'recording.dart';
import 'wav_audio.dart';

// حلقة التسميع المحلية لتطبيق «إصغاء».
//
// اختيار سورة ونطاق آيات من بيانات المصحف الحقيقية، إخفاء تدريجي
// (آيات/كلمات متزايدة/تلميح أول كلمة أو حرف، منطقُه في
// `tasmee_hiding.dart`) وكشف عند الطلب كلمةً كلمة،
// مؤقت، تنقّل، وتسجيل إتمام/تعثر يدويًا، ثم ملخص جلسة. التسجيل الصوتي
// الحقيقي خلف واجهة [RecorderPort] وتنفيذه في `recording.dart`
// (DeviceRecorder عبر حزمة record، WAV 16kHz mono)، وربط الباك إند في
// `analysis_client.dart`. التصحيح بالذكاء الاصطناعي لحفص فقط؛ باقي
// الروايات تسميع يدوي بلا AI حتى لا يُحسب اختلاف الرواية الصحيح خطأً،
// ونصها وعدّ آياتها وخطها من بيانات الرواية نفسها (`riwayat.dart`)
// لا من نص حفص: اختيار ورش يعني نص ورش وترقيمه، ولا يبدأ التسميع
// بنص رواية أخرى إن تعذّر تحميل نص الرواية المختارة.

/// الروايات المعروضة في التسميع، وهل التصحيح الذكي متاح لها.
enum TasmeeRiwaya {
  hafs('حفص', 'Hafs', 'Hafs', aiCorrectionAvailable: true),
  warsh('ورش', 'Warsh', 'Warsy', aiCorrectionAvailable: false),
  qalun('قالون', 'Qalun', 'Qalun', aiCorrectionAvailable: false),
  duri('الدوري', 'Al-Duri', 'ad-Duri', aiCorrectionAvailable: false);

  const TasmeeRiwaya(
    this.label,
    this.englishLabel,
    this.indonesianLabel, {
    required this.aiCorrectionAvailable,
  });

  final String label;
  final String englishLabel;
  final String indonesianLabel;

  String labelFor({required bool english}) => english ? englishLabel : label;

  String labelForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => label,
    AppLanguage.en => englishLabel,
    AppLanguage.id => indonesianLabel,
  };

  /// التصحيح الذكي لحفص فقط حاليًا (النموذج لم يُربط بعد أصلًا).
  final bool aiCorrectionAvailable;

  /// رواية القراءة اليدوية المقابلة في طبقة بيانات الروايات، أو
  /// null لحفص (نصه من بيانات المصحف الأساسية).
  Riwaya? get manualRiwaya => switch (this) {
    TasmeeRiwaya.hafs => null,
    TasmeeRiwaya.warsh => Riwaya.warsh,
    TasmeeRiwaya.qalun => Riwaya.qaloon,
    TasmeeRiwaya.duri => Riwaya.doori,
  };

  /// خط المجمع الخاص بالرواية؛ null لحفص (خط التطبيق الافتراضي).
  /// نص الرواية مضبوط على خطها ولا يُعرض بخط حفص.
  String? get fontFamily => manualRiwaya?.fontFamily;
}

/// نص سورة واحدة كما ستُسمَّع: من بيانات حفص أو من بيانات رواية
/// يدوية، بعدّ آيات تلك الرواية نفسها. الجلسة تعمل على هذا النوع
/// وحده حتى لا يتسرب نص حفص إلى جلسة رواية أخرى.
class TasmeeSurahText {
  const TasmeeSurahText({
    required this.number,
    required this.name,
    required this.englishName,
    required this.verses,
  });

  factory TasmeeSurahText.fromHafs(Surah surah) => TasmeeSurahText(
    number: surah.number,
    name: surah.name,
    englishName: surah.englishName,
    verses: surah.verses,
  );

  factory TasmeeSurahText.fromRiwaya(RiwayaSurah surah) => TasmeeSurahText(
    number: surah.number,
    name: surah.nameAr.trim(),
    englishName: surah.nameEn.trim(),
    verses: surah.verses,
  );

  final int number;
  final String name;
  final String englishName;

  /// نصوص الآيات حرفيًا من مصدرها، بترتيب عدّ الرواية نفسها.
  final List<String> verses;

  int get ayahCount => verses.length;
}

/// آية داخل جلسة تسميع: رقمها بعدّ رواية الجلسة ونصها الحرفي.
class TasmeeAyahText {
  const TasmeeAyahText({required this.ayah, required this.text});

  final int ayah;
  final String text;
}

/// مقابل رواية الإعداد الاختياري في محدد التسميع؛ التصحيح
/// الذكي لحفص فقط كما في [TasmeeRiwaya.aiCorrectionAvailable].
extension OnboardingRiwayaTasmee on OnboardingRiwaya {
  TasmeeRiwaya get tasmeeRiwaya => switch (this) {
    OnboardingRiwaya.hafs => TasmeeRiwaya.hafs,
    OnboardingRiwaya.warsh => TasmeeRiwaya.warsh,
    OnboardingRiwaya.qaloon => TasmeeRiwaya.qalun,
    OnboardingRiwaya.doori => TasmeeRiwaya.duri,
  };
}

/// حالة آية داخل الجلسة كما يقيّمها المستخدم يدويًا.
enum AyahMark { pending, completed, stumbled }

/// وضع كشف الآيات الحالي، مشتق من عدد الآيات المكشوفة.
enum RevealMode { allHidden, progressive, allShown }

/// ملخص جلسة تسميع (أثناء الجلسة أو بعد إنهائها).
class TasmeeSummary {
  const TasmeeSummary({
    required this.riwaya,
    required this.surahNumber,
    required this.surahName,
    required this.surahEnglishName,
    required this.fromAyah,
    required this.toAyah,
    required this.totalAyahs,
    required this.completedCount,
    required this.stumbledCount,
    required this.pendingCount,
    required this.revealedCount,
    required this.stumbledAyahNumbers,
    required this.elapsed,
  });

  /// رواية الجلسة كما سُمّعت فعلًا (نصها وعدّها)، لا اختيار
  /// الواجهة الحالي الذي قد يتغير بعد انتهاء الجلسة.
  final TasmeeRiwaya riwaya;
  final int surahNumber;
  final String surahName;
  final String surahEnglishName;
  final int fromAyah;
  final int toAyah;
  final int totalAyahs;
  final int completedCount;
  final int stumbledCount;
  final int pendingCount;
  final int revealedCount;

  /// أرقام الآيات المتعثر فيها داخل السورة (1-based)، بترتيب المصحف.
  final List<int> stumbledAyahNumbers;
  final Duration elapsed;

  /// اكتمل تقييم كل آيات النطاق (إتمامًا أو تعثرًا).
  bool get isFullyMarked => pendingCount == 0;

  double get completionRatio =>
      totalAyahs == 0 ? 0 : completedCount / totalAyahs;
}

/// منطق جلسة تسميع واحدة على نطاق آيات من سورة واحدة.
///
/// قابل للاختبار بلا ويدجت: مرّر [clock] وهمية للتحكم في المؤقت.
class TasmeeSession extends ChangeNotifier {
  TasmeeSession({
    required this.surahText,
    required this.fromAyah,
    required this.toAyah,
    this.riwaya = TasmeeRiwaya.hafs,
    this.sourceAttribution,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (fromAyah < 1) {
      throw ArgumentError.value(fromAyah, 'fromAyah', 'يبدأ من ١');
    }
    if (toAyah > surahText.ayahCount) {
      throw ArgumentError.value(
        toAyah,
        'toAyah',
        'سورة ${surahText.name} فيها ${surahText.ayahCount} آية فقط '
            'بعدّ رواية ${riwaya.label}',
      );
    }
    if (fromAyah > toAyah) {
      throw ArgumentError('بداية النطاق بعد نهايته: $fromAyah > $toAyah');
    }
    _marks = List.filled(totalAyahs, AyahMark.pending);
    _revealed = List.filled(totalAyahs, false);
  }

  /// يبني جلسة حفص من بيانات المصحف الحقيقية برقم السورة.
  factory TasmeeSession.fromData(
    QuranData data, {
    required int surahNumber,
    required int fromAyah,
    required int toAyah,
    DateTime Function()? clock,
  }) {
    return TasmeeSession(
      surahText: TasmeeSurahText.fromHafs(data.surah(surahNumber)),
      fromAyah: fromAyah,
      toAyah: toAyah,
      clock: clock,
    );
  }

  /// يبني جلسة يدوية من بيانات رواية غير حفص: نصها وعدّ آياتها
  /// هي، بلا تصحيح ذكي.
  factory TasmeeSession.fromRiwayaData(
    RiwayaData data, {
    required int surahNumber,
    required int fromAyah,
    required int toAyah,
    DateTime Function()? clock,
  }) {
    final riwaya = TasmeeRiwaya.values.firstWhere(
      (r) => r.manualRiwaya == data.riwaya,
    );
    return TasmeeSession(
      surahText: TasmeeSurahText.fromRiwaya(data.surah(surahNumber)!),
      fromAyah: fromAyah,
      toAyah: toAyah,
      riwaya: riwaya,
      sourceAttribution: data.source.attribution,
      clock: clock,
    );
  }

  /// إسناد مصدر نص الرواية اليدوية كما يشترطه مصدره، يُعرض مع
  /// النص في الجلسة. null لحفص (إسناده في صفحة المصادر).
  final String? sourceAttribution;

  /// نص السورة بعدّ رواية الجلسة.
  final TasmeeSurahText surahText;

  /// رواية الجلسة؛ التصحيح الذكي لحفص فقط.
  final TasmeeRiwaya riwaya;

  int get surahNumber => surahText.number;
  String get surahName => surahText.name;
  String get surahEnglishName => surahText.englishName;

  /// أول آية في النطاق (1-based داخل السورة).
  final int fromAyah;

  /// آخر آية في النطاق (1-based داخل السورة، شاملة).
  final int toAyah;

  final DateTime Function() _clock;

  late final List<AyahMark> _marks;
  late final List<bool> _revealed;
  int _currentIndex = 0;

  Duration _accumulated = Duration.zero;
  DateTime? _runningSince;
  bool _finished = false;

  int get totalAyahs => toAyah - fromAyah + 1;

  /// آيات النطاق بنصوصها الحقيقية من بيانات رواية الجلسة.
  List<TasmeeAyahText> get ayahs =>
      List.unmodifiable([for (var i = 0; i < totalAyahs; i++) ayahAt(i)]);

  TasmeeAyahText ayahAt(int index) {
    RangeError.checkValidIndex(index, _marks, 'index');
    final ayah = fromAyah + index;
    return TasmeeAyahText(ayah: ayah, text: surahText.verses[ayah - 1]);
  }

  // --- التنقّل ---

  /// موضع الآية الحالية داخل النطاق (0-based).
  int get currentIndex => _currentIndex;
  TasmeeAyahText get currentAyah => ayahAt(_currentIndex);
  bool get isFirst => _currentIndex == 0;
  bool get isLast => _currentIndex == totalAyahs - 1;

  bool next() {
    if (isLast) return false;
    _currentIndex++;
    notifyListeners();
    return true;
  }

  bool previous() {
    if (isFirst) return false;
    _currentIndex--;
    notifyListeners();
    return true;
  }

  void goTo(int index) {
    RangeError.checkValidIndex(index, _marks, 'index');
    if (index == _currentIndex) return;
    _currentIndex = index;
    notifyListeners();
  }

  // --- الإخفاء والكشف ---

  bool isRevealed(int index) {
    RangeError.checkValidIndex(index, _revealed, 'index');
    return _revealed[index];
  }

  bool get isCurrentRevealed => _revealed[_currentIndex];
  int get revealedCount => _revealed.where((r) => r).length;

  RevealMode get revealMode {
    final revealed = revealedCount;
    if (revealed == 0) return RevealMode.allHidden;
    if (revealed == totalAyahs) return RevealMode.allShown;
    return RevealMode.progressive;
  }

  /// كشف تدريجي: يكشف أول آية مخفية بترتيب النطاق وينتقل إليها.
  /// يعيد رقم الآية المكشوفة داخل السورة، أو null إن كان الكل مكشوفًا.
  int? revealNext() {
    final index = _revealed.indexOf(false);
    if (index < 0) return null;
    _revealed[index] = true;
    _currentIndex = index;
    notifyListeners();
    return fromAyah + index;
  }

  void revealAll() {
    if (revealMode == RevealMode.allShown) return;
    _revealed.fillRange(0, totalAyahs, true);
    notifyListeners();
  }

  void hideAll() {
    if (revealMode == RevealMode.allHidden) return;
    _revealed.fillRange(0, totalAyahs, false);
    notifyListeners();
  }

  void revealAt(int index) {
    RangeError.checkValidIndex(index, _revealed, 'index');
    if (_revealed[index]) return;
    _revealed[index] = true;
    notifyListeners();
  }

  void toggleReveal(int index) {
    RangeError.checkValidIndex(index, _revealed, 'index');
    _revealed[index] = !_revealed[index];
    notifyListeners();
  }

  // --- التقييم اليدوي ---

  AyahMark markAt(int index) {
    RangeError.checkValidIndex(index, _marks, 'index');
    return _marks[index];
  }

  AyahMark get currentMark => _marks[_currentIndex];

  void markAtIndex(int index, AyahMark mark) {
    RangeError.checkValidIndex(index, _marks, 'index');
    if (_marks[index] == mark) return;
    _marks[index] = mark;
    notifyListeners();
  }

  /// يقيّم الآية الحالية، ويتقدم للتي بعدها افتراضيًا إن وُجدت.
  void markCurrent(AyahMark mark, {bool advance = true}) {
    _marks[_currentIndex] = mark;
    if (advance && !isLast) _currentIndex++;
    notifyListeners();
  }

  int get completedCount => _marks.where((m) => m == AyahMark.completed).length;
  int get stumbledCount => _marks.where((m) => m == AyahMark.stumbled).length;
  int get pendingCount => _marks.where((m) => m == AyahMark.pending).length;

  // --- المؤقت ---

  bool get isRunning => _runningSince != null;
  bool get isFinished => _finished;

  Duration get elapsed {
    final since = _runningSince;
    if (since == null) return _accumulated;
    return _accumulated + _clock().difference(since);
  }

  void startTimer() {
    if (isRunning || _finished) return;
    _runningSince = _clock();
    notifyListeners();
  }

  void pauseTimer() {
    final since = _runningSince;
    if (since == null) return;
    _accumulated += _clock().difference(since);
    _runningSince = null;
    notifyListeners();
  }

  /// ينهي الجلسة: يوقف المؤقت نهائيًا ويعيد الملخص.
  TasmeeSummary finish() {
    pauseTimer();
    _finished = true;
    notifyListeners();
    return summary;
  }

  TasmeeSummary get summary => TasmeeSummary(
    riwaya: riwaya,
    surahNumber: surahNumber,
    surahName: surahName,
    surahEnglishName: surahEnglishName,
    fromAyah: fromAyah,
    toAyah: toAyah,
    totalAyahs: totalAyahs,
    completedCount: completedCount,
    stumbledCount: stumbledCount,
    pendingCount: pendingCount,
    revealedCount: revealedCount,
    stumbledAyahNumbers: List.unmodifiable([
      for (var i = 0; i < totalAyahs; i++)
        if (_marks[i] == AyahMark.stumbled) fromAyah + i,
    ]),
    elapsed: elapsed,
  );
}

// --- واجهة التسجيل الصوتي المجردة ---

enum RecorderPermission { unknown, granted, denied, permanentlyDenied }

/// منفذ تسجيل صوتي مجرد. التنفيذ الحقيقي `DeviceRecorder` في
/// `recording.dart` (حزمة record + إذن ميكروفون)؛ الوهمي للاختبارات
/// [FakeRecorder] أدناه.
/// انتهاء تسجيل من جهة المنصة لا بطلب التطبيق: مكالمة/مقاطعة،
/// تغيّر مسار الصوت، أو خطأ التقاط. [path] ما كُتب قبل الانقطاع
/// إن وجد، وقد يكون قصيرًا/غير مكتمل فيُفحص قبل قبوله.
class RecorderStoppedEvent {
  const RecorderStoppedEvent({this.path, this.interrupted = true});

  final String? path;

  /// true إن أنهته المنصة (مقاطعة/مسار/خطأ)، لا إيقاف التطبيق.
  final bool interrupted;
}

abstract interface class RecorderPort {
  RecorderPermission get permission;
  bool get isRecording;

  /// تسجيل جارٍ لكنه موقوف مؤقتًا بطلب المستخدم.
  bool get isPaused;

  /// ينطلق عند انتهاء تسجيل من جهة المنصة (مكالمة/مقاطعة).
  Stream<RecorderStoppedEvent> get onStopped;

  /// مسار ملف التسجيل الجاري، أو null إن لم يكن هناك تسجيل جارٍ.
  String? get currentFilePath;

  /// مسار آخر تسجيل اكتمل ولم يُحذف بعد، أو null.
  String? get lastRecordingPath;

  /// يطلب إذن الميكروفون ويعيد الحالة بعد الطلب.
  Future<RecorderPermission> requestPermission();

  /// يبدأ التسجيل. يرمي إن لم يكن الإذن ممنوحًا مسبقًا عبر
  /// [requestPermission] (`RecorderPermissionException` في التنفيذ
  /// الحقيقي)، و[StateError] إن كان التسجيل جاريًا بالفعل.
  Future<void> start();

  /// يوقف التسجيل ويعيد مسار الملف الناتج، أو null إن لم يكن جاريًا.
  Future<String?> stop();

  /// يوقف مؤقتًا مع بقاء الملف نفسه قابلًا للاستئناف.
  Future<void> pause();

  /// يستأنف تسجيلًا موقوفًا مؤقتًا في الملف نفسه. قد يرمي إن أخذت
  /// مقاطعةٌ جهازَ الإدخال ولم يعد متاحًا.
  Future<void> resume();

  /// يلغي التسجيل الجاري ويحذف ما كُتب منه؛ لا ملف بعده.
  Future<void> cancel();

  /// يحذف ملف تسجيل من الجهاز. يعيد true إن حُذف فعلًا.
  Future<bool> deleteRecording(String path);

  /// يحرر موارد المسجل. لا يُستخدم بعدها.
  Future<void> dispose();
}

/// مسجل وهمي للاختبارات فقط: لا يلتقط أي صوت ولا يكتب أي ملف،
/// لكنه يحاكي حالات الإذن والبدء/الإيقاف ومسار الملف.
class FakeRecorder implements RecorderPort {
  FakeRecorder({
    this._permission = RecorderPermission.unknown,
    this.permissionAfterRequest = RecorderPermission.granted,
    this.filePath = 'fake_tasmee_recording.wav',
  });

  RecorderPermission _permission;

  /// الحالة التي يعيدها [requestPermission].
  RecorderPermission permissionAfterRequest;

  /// المسار الوهمي الذي يعيده [stop].
  final String filePath;

  bool _recording = false;
  bool _paused = false;
  String? _lastRecordingPath;
  bool disposed = false;
  int startCount = 0;
  int stopCount = 0;
  int pauseCount = 0;
  int resumeCount = 0;
  int cancelCount = 0;
  int deleteCount = 0;
  int permissionRequestCount = 0;

  final StreamController<RecorderStoppedEvent> _stoppedController =
      StreamController<RecorderStoppedEvent>.broadcast();

  @override
  Stream<RecorderStoppedEvent> get onStopped => _stoppedController.stream;

  @override
  bool get isPaused => _paused;

  /// يحاكي سحب إذن الميكروفون من إعدادات الجهاز بعد منحه.
  void simulatePermissionRevoked() {
    _permission = RecorderPermission.denied;
    permissionAfterRequest = RecorderPermission.denied;
  }

  /// يحاكي مكالمة/مقاطعة أنهت التسجيل من جهة المنصة.
  void simulateInterruption() {
    if (!_recording) return;
    _recording = false;
    _paused = false;
    _lastRecordingPath = filePath;
    _stoppedController.add(RecorderStoppedEvent(path: filePath));
  }

  @override
  RecorderPermission get permission => _permission;

  @override
  bool get isRecording => _recording;

  @override
  String? get currentFilePath => _recording ? filePath : null;

  @override
  String? get lastRecordingPath => _lastRecordingPath;

  @override
  Future<RecorderPermission> requestPermission() async {
    permissionRequestCount++;
    return _permission = permissionAfterRequest;
  }

  @override
  Future<void> start() async {
    if (_permission != RecorderPermission.granted) {
      throw StateError('إذن الميكروفون غير ممنوح');
    }
    if (_recording) throw StateError('التسجيل جارٍ بالفعل');
    _recording = true;
    _paused = false;
    startCount++;
  }

  @override
  Future<String?> stop() async {
    if (!_recording) return null;
    _recording = false;
    _paused = false;
    stopCount++;
    return _lastRecordingPath = filePath;
  }

  @override
  Future<void> pause() async {
    if (!_recording || _paused) throw StateError('لا تسجيل جارٍ يُوقف');
    _paused = true;
    pauseCount++;
  }

  @override
  Future<void> resume() async {
    if (!_recording || !_paused) throw StateError('لا تسجيل موقوف يُستأنف');
    _paused = false;
    resumeCount++;
  }

  @override
  Future<void> cancel() async {
    if (!_recording) return;
    _recording = false;
    _paused = false;
    cancelCount++;
  }

  @override
  Future<bool> deleteRecording(String path) async {
    deleteCount++;
    if (path != _lastRecordingPath) return false;
    _lastRecordingPath = null;
    return true;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    _recording = false;
    _paused = false;
    await _stoppedController.close();
  }
}

// --- أدوات عرض ---

/// أرقام عربية مشرقية (٠١٢٣…) لعرض الأعداد في الواجهة.
String toArabicDigits(Object value) {
  const digits = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
  return value.toString().replaceAllMapped(
    RegExp(r'[0-9]'),
    (m) => digits[int.parse(m.group(0)!)],
  );
}

/// مدة بصيغة دقائق:ثوانٍ (أو ساعات:دقائق:ثوانٍ) بأرقام عربية.
String formatSessionDuration(
  Duration duration, {
  bool english = false,
  AppLanguage? language,
}) {
  final totalSeconds = duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  final text = hours > 0
      ? '$hours:${two(minutes)}:${two(seconds)}'
      : '${two(minutes)}:${two(seconds)}';
  final western = language != null ? language != AppLanguage.ar : english;
  return western ? text : toArabicDigits(text);
}

// --- ويدجت الجلسة ---

enum _Phase { select, session, summary }

/// شاشة جلسة تسميع محلية كاملة (RTL): اختيار سورة ونطاق، ثم جلسة
/// بإخفاء/كشف ومؤقت وتقييم يدوي، ثم ملخص.
///
/// [recorder] اختياري: إن لم يُمرَّر مسجل حقيقي يظهر زر التسجيل معطّلًا
/// برسالة صريحة أن التسجيل غير مربوط بعد — لا ادعاء تسجيل فعلي.
class TasmeeSessionView extends StatefulWidget {
  const TasmeeSessionView({
    super.key,
    required this.data,
    this.recorder,
    this.recordingController,
    this.analysisController,
    this.devEndpointStore,
    this.devClientFactory,
    this.devTunnelEnabled = kDevTunnelEnabled,
    this.hidingStore,
    this.riwayaDataLoader,
    this.packManager,
    this.initialHidingSettings,
    this.initialRiwaya = TasmeeRiwaya.hafs,
    this.initialSurahNumber = 1,
    this.initialFromAyah = 1,
    this.initialToAyah,
    this.onFinished,
    this.onAiAnalysisResult,
    this.errorStatsStore,
  });

  final QuranData data;
  final RecorderPort? recorder;
  final RecordingController? recordingController;
  final AnalysisController? analysisController;

  /// مخزن إعدادات نفق تطوير Kaggle؛ إن ضُبط عنوان ومفتاح فيه يستخدم
  /// زر التحليل النفق المؤقت بدل الباك إند. قابل للحقن للاختبارات.
  final DevEndpointStore? devEndpointStore;

  /// يبني عميل النفق من الإعدادات المحفوظة (MockClient في الاختبارات).
  final DevTunnelClient Function(DevEndpointSettings settings)?
  devClientFactory;

  /// بوابة إصدار النفق: debug فقط افتراضيًا ([kDevTunnelEnabled]).
  /// عند الإغلاق (profile/release) لا يُقرأ أي إعداد نفق محفوظ ولا
  /// يُستخدم ولا يظهر في نص الزر، ويُمسح أي إعداد قديم من الجهاز؛
  /// التحليل يذهب لمسار الباك إند وحده. seam للاختبارات فقط —
  /// الإنتاج لا يمرّره.
  final bool devTunnelEnabled;

  /// مخزن إعدادات الإخفاء التدريجي المحلي؛ قابل للحقن للاختبارات.
  final TasmeeHidingStore? hidingStore;

  /// محمّل نص رواية يدوية (ورش/قالون/الدوري)؛ قابل للحقن
  /// للاختبارات، والافتراضي يحمّل من حزمتها المنزلة.
  final Future<RiwayaData> Function(Riwaya riwaya)? riwayaDataLoader;

  /// مدير حزم لبوابة «نزّلها أولًا» عند غياب حزمة الرواية
  /// اليدوية (اختبارات)؛ الافتراضي المدير الإنتاجي المشترك.
  final ContentPackManager? packManager;

  /// إعدادات إخفاء ابتدائية (معاينة/اختبار)؛ إن غابت تُقرأ المحفوظة
  /// محليًا، والافتراضي إخفاء الآيات.
  final TasmeeHidingSettings? initialHidingSettings;
  final TasmeeRiwaya initialRiwaya;
  final int initialSurahNumber;
  final int initialFromAyah;

  /// افتراضيًا نهاية السورة المختارة.
  final int? initialToAyah;

  /// يُستدعى بملخص الجلسة عند إنهائها.
  final ValueChanged<TasmeeSummary>? onFinished;

  /// يُستدعى بنتيجة تحليل الباك إند المكتملة لتغذية خطة الحفظ
  /// المتكيفة (المنسّق في main يحفظ الخطة)، ويرجع سبب الأثر أو
  /// عدمه لرسالة رحيمة. نتائج نفق التطوير لا تمرّ هنا أبدًا:
  /// مصدرها تجريبي مؤقت فلا تؤثر في الحمل.
  final Future<AiPlanFeedback> Function(AnalysisJob job)? onAiAnalysisResult;

  /// مخزن إحصاءات ملحوظات التسميع المحلية؛ قابل للحقن
  /// للاختبارات. نتيجة باك إند مكتملة حقيقية لحفص تُسجَّل فيه
  /// مرة واحدة (error_stats.dart يرفض التجريبي وغير حفص
  /// والمكرر)؛ نتائج نفق التطوير لا تمرّ هنا أبدًا.
  final ErrorStatsStore? errorStatsStore;

  @override
  State<TasmeeSessionView> createState() => _TasmeeSessionViewState();
}

class _TasmeeSessionViewState extends State<TasmeeSessionView>
    with WidgetsBindingObserver {
  _Phase _phase = _Phase.select;
  late TasmeeRiwaya _riwaya = widget.initialRiwaya;

  /// لمس المستخدم محدد الرواية بنفسه؛ بعده لا يغيّر وصولُ
  /// الافتراضي المحفوظ (من الإعداد الاختياري) اختياره.
  bool _riwayaTouched = false;
  late int _surahNumber = widget.initialSurahNumber.clamp(
    1,
    widget.data.surahs.length,
  );
  late int _fromAyah;
  late int _toAyah;

  /// حالة الإخفاء التدريجي للجلسة (إعدادات + كلمات كُشفت عند
  /// الطلب)؛ الإعدادات وحدها تُحفظ محليًا، والكشف يموت مع الجلسة.
  late final TasmeeHidingController _hiding = TasmeeHidingController(
    widget.initialHidingSettings ?? const TasmeeHidingSettings(),
  );

  /// لمس المستخدم طريقة الإخفاء بنفسه؛ بعده لا يغيّر وصولُ
  /// الإعداد المحفوظ اختياره.
  bool _hidingTouched = false;

  /// إعداد إخفاء محفوظ وصل بعد بدء الجلسة: لا يقلب طريقة الإخفاء
  /// وسط التسميع، ويُعتمد عند العودة لمرحلة الاختيار.
  TasmeeHidingSettings? _pendingHidingSettings;

  /// رسالة تعذّر قراءة/حفظ طريقة الإخفاء (مفتاح نص i18n)، أو null.
  /// الاختيار يعمل في الجلسة رغم فشل الحفظ، لكن لا ندّعي حفظه.
  String? _hidingStoreErrorKey;

  /// نص الرواية اليدوية المختارة بعد تحميله، وحالة تحميله. قبل
  /// اكتماله لا يبدأ تسميع غير حفص ولا يُعرض عدّ آيات حفص مكانه.
  RiwayaData? _riwayaData;
  bool _riwayaLoading = false;
  bool _riwayaLoadFailed = false;

  /// حزمة الرواية اليدوية المطلوب تنزيلها أولًا إن غابت/تلفت؛
  /// بوابتها تظهر مكان رسالة الخطأ العامة، والتسميع لا يبدأ
  /// بنص حفص أو رواية أخرى أثناء غيابها.
  String? _riwayaPackRequiredId;
  int _riwayaLoadSeq = 0;

  /// آخر كلمة كُشفت عند الطلب في الآية الحالية، لإعلانها فورًا
  /// (بصريًا وقارئ شاشة) بدل ترك المستخدم يبحث عنها في الآية.
  String? _lastRevealedWord;
  int? _lastRevealedAyahIndex;

  TasmeeSession? _session;
  TasmeeSummary? _summary;
  Timer? _ticker;

  /// القسم مخفي خلف تبويب آخر (TickerMode مطفأ): الجلسة ومؤقتها
  /// يبقيان حيّين (المنقضي من الساعة)، بلا إعادة بناء كل نصف
  /// ثانية لشاشة لا يراها أحد.
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    // إلغاء المؤقت مخفيًا وإعادته عند العودة إن الجلسة جارية؛
    // زمن الجلسة نفسه من الساعة فلا يتأثر.
    _syncTicker();
  }

  bool _recording = false;
  String? _lastRecordingPath;
  String? _recorderMessage;
  bool _recorderBusy = false;

  /// إعدادات نفق التطوير المضبوطة محليًا إن وجدت؛ وجودها يحوّل زر
  /// التحليل إلى النفق المؤقت ويُعلن ذلك في نص الزر نفسه.
  DevEndpointSettings? _devSettings;
  bool _devBusy = false;

  /// تحليل بدأ ولم ينتهِ (يشمل قراءة إعدادات النفق قبل ضبط
  /// [_devBusy]/مرحلة المتحكم): ضغطة ثانية في هذه النافذة كانت
  /// تبني عميل نفق ثانيًا وترفع التسجيل نفسه مرتين، لأن حماية
  /// single-flight داخل عميل يُبنى كل ضغطة لا ترى الضغطة الأخرى.
  bool _analyzeInFlight = false;
  DevAnalysisResult? _devResult;
  String? _devError;
  AnalysisClientException? _devException;
  AnalysisRetryNotice? _devRetryNotice;

  /// آخر نتيجة باك إند عولجت لخطة الحفظ ورسالتها؛ برقم المهمة
  /// حتى لا تُعالج النتيجة نفسها مرتين عند إعادة البناء/الضغط.
  String? _aiPlanJobId;
  AiPlanFeedback? _aiPlanFeedback;

  /// آخر مهمة سُجّلت ملحوظاتها في الإحصاءات المحلية؛ برقم
  /// المهمة حتى لا تُسجَّل النتيجة نفسها مرتين.
  String? _errorStatsJobId;

  /// مسار تسجيل نتيجته عبر النفق غامضة قد تكون وصلت الخادم؛
  /// يُعطَّل زر التحليل له حتى تسجيل جديد/حذف، لأن عميل نفق
  /// جديدًا يُبنى كل ضغطة فلا تكفي حماية داخل العميل وحده.
  String? _devAmbiguousRecordingPath;

  /// نص السورة المختارة بعدّ الرواية المختارة، أو null إن كان
  /// نص رواية يدوية لم يُحمَّل بعد (أو فشل تحميله): عندها لا
  /// بديل من حفص أبدًا.
  TasmeeSurahText? get _selectedSurahText {
    final manual = _riwaya.manualRiwaya;
    if (manual == null) {
      return TasmeeSurahText.fromHafs(widget.data.surah(_surahNumber));
    }
    final data = _riwayaData;
    if (data == null || data.riwaya != manual) return null;
    final surah = data.surah(_surahNumber);
    return surah == null ? null : TasmeeSurahText.fromRiwaya(surah);
  }

  /// أسماء السور وعدّها لقائمة الاختيار: عدّ الرواية المختارة إن
  /// حُمّل نصها، وإلا أسماء حفص الوصفية مع عدّ غير معروف بعد
  /// (null) حتى لا يُعرض عدّ حفص على أنه عدّ الرواية.
  List<({int number, String name, String englishName, int? ayahCount})>
  get _surahOptions {
    final manual = _riwaya.manualRiwaya;
    final data = _riwayaData;
    if (manual != null && data != null && data.riwaya == manual) {
      return [
        for (final s in data.surahs)
          (
            number: s.number,
            name: s.nameAr.trim(),
            englishName: s.nameEn.trim(),
            ayahCount: s.ayahCount,
          ),
      ];
    }
    return [
      for (final s in widget.data.surahs)
        (
          number: s.number,
          name: s.name,
          englishName: s.englishName,
          ayahCount: manual == null ? s.ayahCount : null,
        ),
    ];
  }

  void _clampRangeToCount(int count) {
    _fromAyah = _fromAyah.clamp(1, count);
    _toAyah = _toAyah.clamp(_fromAyah, count);
  }

  /// اختيار رواية: غير حفص يُحمَّل نصها من الجهاز، ويُحصر النطاق
  /// بعدّها عند وصوله. فشل التحميل يبقى معلنًا ولا يُستبدل بحفص.
  void _selectRiwaya(TasmeeRiwaya riwaya, {bool touched = true}) {
    if (touched) _riwayaTouched = true;
    _riwaya = riwaya;
    _riwayaLoadFailed = false;
    _riwayaPackRequiredId = null;
    // كل اختيار يُبطل أي تحميل سابق معلّق، حتى لو عاد المستخدم
    // لرواية مخزنة أو لحفص: وصول تحميل قديم متأخرًا كان يستبدل
    // _riwayaData برواية لم تعد مختارة فيعطّل البدء بلا سبب ظاهر.
    final seq = ++_riwayaLoadSeq;
    final manual = riwaya.manualRiwaya;
    if (manual == null) {
      _riwayaLoading = false;
      _clampRangeToCount(widget.data.surah(_surahNumber).ayahCount);
      return;
    }
    final cached = _riwayaData;
    if (cached != null && cached.riwaya == manual) {
      _riwayaLoading = false;
      _clampRangeToCount(cached.surah(_surahNumber)!.ayahCount);
      return;
    }
    _riwayaLoading = true;
    unawaited(() async {
      try {
        final data =
            await (widget.riwayaDataLoader?.call(manual) ??
                RiwayaData.load(manual));
        if (!mounted || seq != _riwayaLoadSeq) return;
        setState(() {
          _riwayaData = data;
          _riwayaLoading = false;
          _riwayaLoadFailed = false;
          _riwayaPackRequiredId = null;
          if (_riwaya.manualRiwaya == manual) {
            _clampRangeToCount(data.surah(_surahNumber)!.ayahCount);
          }
        });
      } on PackRequiredException catch (e) {
        if (!mounted || seq != _riwayaLoadSeq) return;
        setState(() {
          _riwayaLoading = false;
          _riwayaLoadFailed = false;
          _riwayaPackRequiredId = e.packId;
        });
      } catch (_) {
        if (!mounted || seq != _riwayaLoadSeq) return;
        setState(() {
          _riwayaLoading = false;
          _riwayaLoadFailed = true;
          _riwayaPackRequiredId = null;
        });
      }
    }());
  }

  @override
  void didUpdateWidget(TasmeeSessionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // الافتراضي المحفوظ قد يصل بعد أول بناء (قراءة محلية): يُعتمد
    // ما لم يكن المستخدم قد اختار رواية بنفسه، وفقط في مرحلة
    // الاختيار؛ وصوله وسط جلسة لا يغيّر رواية نصٍّ يُسمَّع الآن
    // (يُعتمد عند العودة للاختيار في زر «جلسة جديدة»).
    if (!_riwayaTouched &&
        _phase == _Phase.select &&
        widget.initialRiwaya != oldWidget.initialRiwaya &&
        widget.initialRiwaya != _riwaya) {
      setState(() => _selectRiwaya(widget.initialRiwaya, touched: false));
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.recordingController?.addListener(_onControllerChanged);
    widget.analysisController?.addListener(_onControllerChanged);
    final count = widget.data.surah(_surahNumber).ayahCount;
    _fromAyah = widget.initialFromAyah.clamp(1, count);
    _toAyah = (widget.initialToAyah ?? count).clamp(_fromAyah, count);
    if (_riwaya.manualRiwaya != null) {
      // نطاق البداية بعدّ حفص مؤقتًا حتى يصل نص الرواية فيُحصر
      // بعدّها؛ لا يبدأ التسميع قبل وصوله.
      _selectRiwaya(_riwaya, touched: false);
    }
    _loadDevSettings();
    _loadHidingSettings();
  }

  Future<void> _loadHidingSettings() async {
    if (widget.initialHidingSettings != null) return;
    try {
      final settings =
          await (widget.hidingStore ?? const SharedPrefsTasmeeHidingStore())
              .load();
      if (!mounted || _hidingTouched) return;
      if (_phase == _Phase.select) {
        setState(() => _hiding.updateSettings(settings));
      } else {
        // وصل بعد بدء التسميع: لا نقلب الإخفاء وسط الجلسة.
        _pendingHidingSettings = settings;
      }
    } catch (_) {
      // تعذّر قراءة الإعداد المحلي لا يعطّل التسميع؛ يبقى الافتراضي
      // (إخفاء الآيات) هو المستخدم، مع إعلان ذلك لا صمتًا.
      if (mounted && !_hidingTouched) {
        setState(() => _hidingStoreErrorKey = 'load');
      }
    }
  }

  void _setHidingSettings(TasmeeHidingSettings settings) {
    _hidingTouched = true;
    _pendingHidingSettings = null;
    setState(() {
      _hidingStoreErrorKey = null;
      _hiding.updateSettings(settings);
      _lastRevealedWord = null;
      _lastRevealedAyahIndex = null;
      // تغيير طريقة الإخفاء وسط جلسة يعيد إخفاء الآيات المكشوفة
      // كاملة أيضًا، وإلا بقيت ظاهرة تحت طريقة إخفاء جديدة لا
      // تنطبق عليها. التقييمات والمؤقت كما هي، والكشف لا ينقص
      // شيئًا في أي ملخص.
      if (_phase == _Phase.session) _session?.hideAll();
    });
    unawaited(
      (widget.hidingStore ?? const SharedPrefsTasmeeHidingStore())
          .save(settings)
          .catchError((Object _) {
            if (mounted) {
              setState(() => _hidingStoreErrorKey = 'save');
            }
          }),
    );
  }

  /// إخفاء آية من جديد يعيدها لحالة الوضع الكاملة، فلا تبقى كلمات
  /// كُشفت عند الطلب ظاهرة تحت عنوان «مخفية».
  void _toggleRevealAt(TasmeeSession session, int index) {
    if (session.isRevealed(index)) _hiding.resetAyah(index);
    if (_lastRevealedAyahIndex == index) {
      _lastRevealedWord = null;
      _lastRevealedAyahIndex = null;
    }
    session.toggleReveal(index);
  }

  Future<DevEndpointSettings?> _loadDevSettings() async {
    if (!widget.devTunnelEnabled) {
      // خارج debug النفق غير موجود: امسح أي عنوان/مفتاح قديم من
      // نسخة debug على هذا الجهاز، ولا تقرأه ولا تستخدمه أبدًا.
      try {
        await (widget.devEndpointStore ?? const SharedPrefsDevEndpointStore())
            .clear();
      } catch (_) {
        // فشل المسح لا يفعّل النفق؛ يبقى مسار الباك إند هو المستخدم.
      }
      if (mounted && _devSettings != null) {
        setState(() => _devSettings = null);
      }
      return null;
    }
    try {
      final settings =
          await (widget.devEndpointStore ?? const SharedPrefsDevEndpointStore())
              .load();
      final configured = settings.isConfigured ? settings : null;
      if (mounted && configured != _devSettings) {
        setState(() => _devSettings = configured);
      }
      return configured;
    } catch (_) {
      // تعذّر قراءة الإعدادات المحلية لا يعطّل التسميع؛ يبقى مسار
      // الباك إند هو المستخدم.
      return null;
    }
  }

  void _clearDevOutcome({bool clearAmbiguous = false}) {
    _devResult = null;
    _devError = null;
    _devException = null;
    _devRetryNotice = null;
    if (clearAmbiguous) _devAmbiguousRecordingPath = null;
  }

  /// زر «حلّل تلاوتي»: نفق التطوير إن ضُبط محليًا، وإلا الباك إند.
  /// تُقرأ الإعدادات لحظة الضغط حتى لا يعمل الزر بعنوان قديم.
  Future<void> _analyze(
    RecordingController controller,
    TasmeeSession session,
  ) async {
    // قفل غير حفص هنا أيضًا لا في الزر وحده: جلسة رواية يدوية
    // لا تُحلَّل أبدًا حتى لا تُخطَّأ قراءة صحيحة باختلاف الرواية.
    if (!session.riwaya.aiCorrectionAvailable) return;
    if (_analyzeInFlight) return;
    _analyzeInFlight = true;
    if (mounted) setState(() {});
    try {
      await _analyzeOnce(controller, session);
    } finally {
      _analyzeInFlight = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _analyzeOnce(
    RecordingController controller,
    TasmeeSession session,
  ) async {
    final settings = await _loadDevSettings();
    if (!mounted) return;
    if (settings == null) {
      final job = await widget.analysisController?.analyzeRecording(
        filePath: controller.recordingPath!,
        surah: session.surahNumber,
        ayahStart: session.fromAyah,
        ayahEnd: session.toAyah,
      );
      // ملحوظات نتيجة باك إند مكتملة تُسجَّل في إحصاءات
      // المستخدم المحلية مرة واحدة، مستقلًا عن خطة الحفظ.
      // التجريبي وغير حفص والمكرر يرفضها error_stats.dart،
      // وفشل الحفظ المحلي لا يعطّل عرض النتيجة.
      if (job != null &&
          job.status == AnalysisJobStatus.succeeded &&
          job.jobId != _errorStatsJobId) {
        try {
          final outcome = await recordAnalysisJobToStore(
            widget.errorStatsStore ?? SharedPrefsErrorStatsStore(),
            job,
            now: DateTime.now(),
          );
          // الرسالة تظهر فقط عند تسجيل فعلي؛ المرفوض (تجريبي/
          // غير حفص/مكرر) لا يدّعي حفظًا لم يحدث.
          if (outcome.recorded) {
            _errorStatsJobId = job.jobId;
            if (mounted) setState(() {});
          }
        } catch (_) {
          // الإحصاءات تحسين محلي؛ النتيجة نفسها معروضة أصلًا.
        }
      }
      // نتيجة مكتملة جديدة تغذي خطة الحفظ المتكيفة مرة واحدة؛
      // غير المؤكد والتجريبي يُستبعدان في hifz_ai_signal.dart.
      if (job != null &&
          job.status == AnalysisJobStatus.succeeded &&
          job.jobId != _aiPlanJobId &&
          widget.onAiAnalysisResult != null) {
        _aiPlanJobId = job.jobId;
        final feedback = await widget.onAiAnalysisResult!(job);
        if (mounted) setState(() => _aiPlanFeedback = feedback);
      }
      return;
    }
    setState(() {
      _devBusy = true;
      _clearDevOutcome();
    });
    final client =
        widget.devClientFactory?.call(settings) ?? DevTunnelClient(settings);
    try {
      final result = await client.analyzeRecording(
        filePath: controller.recordingPath!,
        surah: session.surahNumber,
        ayahStart: session.fromAyah,
        ayahEnd: session.toAyah,
        onRetry: (notice) {
          if (mounted) setState(() => _devRetryNotice = notice);
        },
      );
      if (!mounted) return;
      setState(() {
        _devResult = result;
        _devRetryNotice = null;
      });
    } on AnalysisClientException catch (e) {
      if (!mounted) return;
      setState(() {
        _devException = e;
        _devRetryNotice = null;
        if (e.mayHaveReachedServer && !e.canRetryManually) {
          _devAmbiguousRecordingPath = controller.recordingPath;
        }
      });
    } on ArgumentError catch (e) {
      if (!mounted) return;
      final rawAr = e.message?.toString() ?? 'طلب تحليل غير صالح.';
      final isFile =
          rawAr.contains('حجم الصوت') ||
          rawAr.contains('ملف الصوت فارغ') ||
          rawAr.contains('ملف الصوت تالف') ||
          rawAr.contains('ملف الصوت قصير');
      final kind = isFile
          ? AnalysisErrorKind.invalidFile
          : AnalysisErrorKind.invalidRequest;
      final rawEn = localizedValidationMessageEn(rawAr);
      final rawId = localizedValidationMessageId(rawAr);
      setState(() {
        _devRetryNotice = null;
        _devException = AnalysisClientException(
          code: isFile ? 'DEV_INVALID_FILE' : 'DEV_INVALID_REQUEST',
          kind: kind,
          messageAr: '$rawAr ${analysisErrorGuidanceAr(kind: kind)}',
          messageEn:
              '${rawEn.isEmpty ? 'The analysis request is invalid.' : rawEn} '
              '${analysisErrorGuidanceEn(kind: kind)}',
          messageId:
              '${rawId.isEmpty ? 'Permintaan analisis tidak valid.' : rawId} '
              '${analysisErrorGuidanceId(kind: kind)}',
        );
      });
    } on FileSystemException {
      if (!mounted) return;
      setState(() {
        _devRetryNotice = null;
        _devException = const AnalysisClientException(
          code: 'DEV_RECORDING_NOT_FOUND',
          kind: AnalysisErrorKind.invalidFile,
          messageAr:
              'لم يُعثر على ملف التسجيل على الجهاز، فلا يوجد ما يُرفع. '
              'سجّل مجددًا؛ إعادة المحاولة كما هي لن تنجح.',
          messageEn:
              'The recording file was not found on this device, so '
              'there is nothing to upload. Record again; retrying '
              'unchanged will not work.',
          messageId:
              'Berkas rekaman tidak ditemukan di perangkat ini, jadi '
              'tidak ada yang diunggah. Rekam lagi; mencoba lagi apa '
              'adanya tidak akan berhasil.',
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _devError = context.strings.tasmeeDevError);
    } finally {
      client.close();
      if (mounted) setState(() => _devBusy = false);
    }
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  /// مكالمة/خروج من التطبيق أثناء تسجيل أو تشغيل: حفظ آمن لما
  /// كُتب ورسالة واضحة، وبلا استئناف تلقائي للميكروفون عند
  /// العودة. المسار القديم بلا متحكم يوقف تسجيله ويعلن ذلك.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    final controller = widget.recordingController;
    if (controller != null) {
      unawaited(controller.handleAppLifecycleState(state));
      return;
    }
    final recorder = widget.recorder;
    if (recorder != null && recorder.isRecording && !_recorderBusy) {
      unawaited(() async {
        final path = await recorder.stop();
        if (!mounted) return;
        setState(() {
          _recording = false;
          _lastRecordingPath = path;
          _recorderMessage = 'توقّف التسجيل بسبب مقاطعة (مكالمة أو خروج من التطبيق). ما سُجّل قبلها محفوظ على جهازك؛ يمكنك تشغيله أو تحليله أو تسجيل جديد.'
              .tr(context.language);
        });
      }());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.recordingController?.removeListener(_onControllerChanged);
    widget.analysisController?.removeListener(_onControllerChanged);
    _ticker?.cancel();
    _session?.dispose();
    super.dispose();
  }

  void _syncTicker() {
    final shouldTick =
        _visible && _phase == _Phase.session && (_session?.isRunning ?? false);
    if (shouldTick && _ticker == null) {
      _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (mounted && _visible) setState(() {});
      });
    } else if (!shouldTick) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  void _startSession() {
    final surahText = _selectedSurahText;
    // نص رواية يدوية لم يصل بعد: لا بدء بنص حفص تحت اسمها.
    if (surahText == null) return;
    _clampRangeToCount(surahText.ayahCount);
    _session?.dispose();
    final session = TasmeeSession(
      surahText: surahText,
      fromAyah: _fromAyah,
      toAyah: _toAyah,
      riwaya: _riwaya,
      sourceAttribution: _riwaya.manualRiwaya == null
          ? null
          : _riwayaData?.source.attribution,
    )..startTimer();
    _hiding.resetAll();
    setState(() {
      _session = session;
      _summary = null;
      _lastRecordingPath = null;
      _recorderMessage = null;
      _lastRevealedWord = null;
      _lastRevealedAyahIndex = null;
      _phase = _Phase.session;
    });
    _syncTicker();
  }

  Future<void> _finishSession() async {
    final session = _session;
    if (session == null) return;
    if (_recording) await _toggleRecording();
    final summary = session.finish();
    setState(() {
      _summary = summary;
      _phase = _Phase.summary;
    });
    _syncTicker();
    widget.onFinished?.call(summary);
  }

  Future<void> _toggleRecording() async {
    final recorder = widget.recorder;
    if (recorder == null || _recorderBusy) return;
    setState(() {
      _recorderBusy = true;
      _recorderMessage = null;
    });
    try {
      if (recorder.isRecording) {
        final path = await recorder.stop();
        if (!mounted) return;
        setState(() {
          _recording = false;
          _lastRecordingPath = path;
          _recorderMessage = path == null
              ? context.strings.tasmeeNoRecording
              : context.strings.fmt(
                  context.strings.tasmeeRecordingSavedTemplate,
                  {'path': path},
                );
        });
      } else {
        var permission = recorder.permission;
        if (permission != RecorderPermission.granted) {
          permission = await recorder.requestPermission();
        }
        if (!mounted) return;
        if (permission != RecorderPermission.granted) {
          setState(() {
            _recorderMessage =
                permission == RecorderPermission.permanentlyDenied
                ? context.strings.tasmeeMicDeniedForever
                : context.strings.tasmeeMicDenied;
          });
          return;
        }
        await recorder.start();
        if (!mounted) return;
        setState(() {
          _recording = true;
          _recorderMessage = context.strings.tasmeeRecordingNow;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _recording = recorder.isRecording;
        _recorderMessage = context.strings.fmt(
          context.strings.tasmeeRecordingFailedTemplate,
          {'error': '$e'},
        );
      });
    } finally {
      if (mounted) setState(() => _recorderBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: switch (_phase) {
        _Phase.select => _buildSelect(context),
        _Phase.session => _buildSession(context, _session!),
        _Phase.summary => _buildSummary(context, _summary!),
      },
    );
  }

  // --- مرحلة الاختيار ---

  Widget _buildSelect(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.strings;
    final surah = _selectedSurahText;
    final surahOption = _surahOptions[_surahNumber - 1];
    final riwayaReady = surah != null;
    // Embedded in the main screen's own scroll view: shrink-wrap and
    // never scroll independently, or the viewport gets unbounded height.
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          s.tasmeeNewSessionTitle,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          s.tasmeeSelectHint,
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        Text(
          s.tasmeeRiwaya,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final riwaya in TasmeeRiwaya.values)
              ChoiceChip(
                label: Text(riwaya.labelForLanguage(context.language)),
                selected: _riwaya == riwaya,
                onSelected: (_) => setState(() => _selectRiwaya(riwaya)),
              ),
          ],
        ),
        if (!_riwaya.aiCorrectionAvailable) ...[
          const SizedBox(height: 10),
          Text(
            s.fmt(s.tasmeeRiwayaUnavailableForTemplate, {
              'riwaya': _riwaya.labelForLanguage(context.language),
            }),
            style: TextStyle(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
          if (_riwayaLoading) ...[
            const SizedBox(height: 8),
            LiveRegionText(
              s.tasmeeRiwayaLoading,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ] else if (_riwayaPackRequiredId != null) ...[
            const SizedBox(height: 8),
            PackRequiredView(
              packId: _riwayaPackRequiredId!,
              compact: true,
              manager: widget.packManager,
              onRetry: () => setState(() => _selectRiwaya(_riwaya)),
            ),
          ] else if (_riwayaLoadFailed) ...[
            const SizedBox(height: 8),
            LiveRegionText(
              s.tasmeeRiwayaLoadError,
              style: TextStyle(color: theme.colorScheme.error, height: 1.6),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('tasmeeRiwayaRetry'),
              onPressed: () => setState(() => _selectRiwaya(_riwaya)),
              icon: const Icon(Icons.refresh),
              label: Text(s.tasmeeTryAgain),
            ),
          ],
        ],
        const SizedBox(height: 20),
        Text(
          s.tasmeeSurah,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        DropdownButton<int>(
          key: const ValueKey('tasmeeSurahDropdown'),
          isExpanded: true,
          value: _surahNumber,
          items: [
            for (final option in _surahOptions)
              DropdownMenuItem(
                value: option.number,
                child: Text(
                  s.fmt(s.tasmeeSurahOptionTemplate, {
                    'number': context.digits(option.number),
                    'name': context.language.surahName(
                      option.number,
                      option.name,
                      option.englishName,
                    ),
                    // عدّ الرواية المختارة، أو «…» قبل وصول نصها:
                    // لا يُعرض عدّ حفص على أنه عدّها.
                    'count': option.ayahCount == null
                        ? '…'
                        : context.digits(option.ayahCount!),
                  }),
                ),
              ),
          ],
          onChanged: (value) {
            if (value == null) return;
            setState(() {
              _surahNumber = value;
              final count = _selectedSurahText?.ayahCount;
              if (count != null) _clampRangeToCount(count);
            });
          },
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _ayahDropdown(
                label: s.tasmeeFromAyah,
                value: _fromAyah,
                count: surah?.ayahCount ?? _toAyah,
                enabled: riwayaReady,
                onChanged: (v) => setState(() {
                  _fromAyah = v;
                  if (_toAyah < v) _toAyah = v;
                }),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: _ayahDropdown(
                label: s.tasmeeToAyah,
                value: _toAyah,
                count: surah?.ayahCount ?? _toAyah,
                enabled: riwayaReady,
                onChanged: (v) => setState(() {
                  _toAyah = v;
                  if (_fromAyah > v) _fromAyah = v;
                }),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          s.fmt(s.tasmeeRangeSummaryTemplate, {
            'name': context.language.surahName(
              surahOption.number,
              surahOption.name,
              surahOption.englishName,
            ),
            'from': context.digits(_fromAyah),
            'to': context.digits(_toAyah),
            'count': context.digits(_toAyah - _fromAyah + 1),
          }),
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        _buildHidingControls(context),
        const SizedBox(height: 24),
        FilledButton.icon(
          key: const ValueKey('tasmeeStartSession'),
          onPressed: riwayaReady ? _startSession : null,
          icon: const Icon(Icons.play_arrow),
          label: Text(s.tasmeeStartSession),
        ),
      ],
    );
  }

  Widget _ayahDropdown({
    required String label,
    required int value,
    required int count,
    required ValueChanged<int> onChanged,
    bool enabled = true,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        DropdownButton<int>(
          isExpanded: true,
          value: value,
          items: [
            for (var i = 1; i <= count; i++)
              DropdownMenuItem(value: i, child: Text(context.digits(i))),
          ],
          onChanged: enabled
              ? (v) {
                  if (v != null) onChanged(v);
                }
              : null,
        ),
      ],
    );
  }

  /// اختيار طريقة الإخفاء التدريجي ومستوى الكلمات؛ متاح قبل بدء
  /// الجلسة وأثناءها، ويُحفظ محليًا. متاح لكل الروايات: التسميع
  /// اليدوي لا يمسّ قفل التصحيح الذكي لحفص.
  Widget _buildHidingControls(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.strings;
    final settings = _hiding.settings;
    String modeLabel(TasmeeHideMode mode) => switch (mode) {
      TasmeeHideMode.ayahs => s.tasmeeHideModeAyahs,
      TasmeeHideMode.words => s.tasmeeHideModeWords,
      TasmeeHideMode.firstWord => s.tasmeeHideModeFirstWord,
      TasmeeHideMode.firstLetters => s.tasmeeHideModeFirstLetters,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          s.tasmeeHideModeTitle,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in TasmeeHideMode.values)
              ChoiceChip(
                key: ValueKey('tasmeeHideMode-${mode.name}'),
                label: Text(modeLabel(mode)),
                selected: settings.mode == mode,
                onSelected: (_) =>
                    _setHidingSettings(settings.copyWith(mode: mode)),
              ),
          ],
        ),
        if (settings.mode == TasmeeHideMode.words) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (
                var level = TasmeeHidingSettings.minWordLevel;
                level <= TasmeeHidingSettings.maxWordLevel;
                level++
              )
                ChoiceChip(
                  key: ValueKey('tasmeeHideLevel-$level'),
                  label: Text(
                    s.fmt(s.tasmeeHideLevelChipTemplate, {
                      'level': context.digits(level),
                      'percent': context.digits(level * 25),
                    }),
                  ),
                  selected: settings.wordLevel == level,
                  onSelected: (_) =>
                      _setHidingSettings(settings.copyWith(wordLevel: level)),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Text(
          s.tasmeeHideModeNote,
          style: TextStyle(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.6,
          ),
        ),
        if (_hidingStoreErrorKey != null) ...[
          const SizedBox(height: 8),
          LiveRegionText(
            _hidingStoreErrorKey == 'save'
                ? s.tasmeeHidingSaveFailed
                : s.tasmeeHidingLoadFailed,
            style: TextStyle(color: theme.colorScheme.error, height: 1.6),
          ),
        ],
      ],
    );
  }

  /// نص الآية المقنّعة كما يسمعه قارئ الشاشة: رمز الإخفاء (•••)
  /// يصير «كلمة مخفية» والمُلمَّحة «تبدأ بـ…»، فلا تُقرأ النقاط
  /// ولا يتسرب من الكلمة أكثر مما يظهر بصريًا.
  String _maskedSemanticsLabel(BuildContext context, TasmeeMaskedAyah masked) {
    final s = context.strings;
    return masked.tokens
        .map((token) {
          if (token.hidden) return s.tasmeeHiddenWordLabel;
          if (token.hint) {
            return s.fmt(s.tasmeeHintedWordTemplate, {
              'letter': token.text.replaceAll(kTasmeeHintMask, ''),
            });
          }
          return token.text;
        })
        .join(' ');
  }

  // --- مرحلة الجلسة ---

  Widget _buildSession(BuildContext context, TasmeeSession session) {
    final theme = Theme.of(context);
    final s = context.strings;
    final ayah = session.currentAyah;
    final revealed = session.isCurrentRevealed;
    final masked = _hiding.maskedAyah(
      session.currentIndex,
      ayah.text,
      fullyRevealed: revealed,
    );
    // أشرطة الإخفاء الكامل تظهر في وضع الآيات قبل أي كشف كلمة؛
    // بعد كشف كلمة عند الطلب يظهر النص المقنّع نفسه.
    final showBars =
        !revealed &&
        _hiding.settings.mode == TasmeeHideMode.ayahs &&
        _hiding.extraRevealedFor(session.currentIndex) == 0;
    // Embedded in the main screen's own scroll view: shrink-wrap and
    // never scroll independently, or the viewport gets unbounded height.
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${context.language.surahName(session.surahNumber, session.surahName, session.surahEnglishName)} '
                '${context.digits(session.fromAyah)}–'
                '${context.digits(session.toAyah)}',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Chip(
              avatar: const Icon(Icons.timer_outlined, size: 18),
              label: Text(
                formatSessionDuration(
                  session.elapsed,
                  language: context.language,
                ),
              ),
            ),
            IconButton(
              tooltip: session.isRunning
                  ? s.tasmeePauseTimer
                  : s.tasmeeResumeTimer,
              icon: Icon(session.isRunning ? Icons.pause : Icons.play_arrow),
              onPressed: () {
                setState(() {
                  if (session.isRunning) {
                    session.pauseTimer();
                  } else {
                    session.startTimer();
                  }
                });
                _syncTicker();
              },
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          s.fmt(s.tasmeeRiwayaLineTemplate, {
            'riwaya': session.riwaya.labelForLanguage(context.language),
            'suffix': !session.riwaya.aiCorrectionAvailable
                ? s.tasmeeManualSuffix
                : _devSettings != null
                ? s.tasmeeDevTunnelSuffix
                : s.tasmeeExperimentalSuffix,
          }),
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        if (session.sourceAttribution != null) ...[
          const SizedBox(height: 4),
          Text(
            session.sourceAttribution!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: session.totalAyahs == 0
              ? 0
              : (session.completedCount + session.stumbledCount) /
                    session.totalAyahs,
        ),
        const SizedBox(height: 6),
        Text(
          s.fmt(s.tasmeeProgressLineTemplate, {
            'current': context.digits(session.currentIndex + 1),
            'total': context.digits(session.totalAyahs),
            'done': context.digits(session.completedCount),
            'stumbled': context.digits(session.stumbledCount),
          }),
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Text(
                  s.fmt(s.ayahLabelTemplate, {
                    'ayah': context.digits(ayah.ayah),
                  }),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 14),
                if (revealed) ...[
                  Directionality(
                    textDirection: TextDirection.rtl,
                    child: Text(
                      ayah.text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 26,
                        height: 1.9,
                        fontFamily: session.riwaya.fontFamily,
                      ),
                    ),
                  ),
                  // اكتملت الآية بكشف كلمة أخيرة: تُعلن الكلمة
                  // نفسها لا تختفي مع العدّاد.
                  if (_lastRevealedWord != null &&
                      _lastRevealedAyahIndex == session.currentIndex) ...[
                    const SizedBox(height: 10),
                    LiveRegionText(
                      s.fmt(s.tasmeeRevealedWordTemplate, {
                        'word': _lastRevealedWord!,
                      }),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ] else if (!showBars) ...[
                  Semantics(
                    container: true,
                    label: _maskedSemanticsLabel(context, masked),
                    child: ExcludeSemantics(
                      child: Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(
                          masked.displayText,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 26,
                            height: 1.9,
                            fontFamily: session.riwaya.fontFamily,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // آية من كلمة واحدة في وضع أول كلمة ظاهرة كاملة
                  // أصلًا: لا تلميح ولا عدّاد «٠ من ١» مضلّل.
                  if (masked.revealableWords > 0) ...[
                    const SizedBox(height: 10),
                    Text(
                      s.tasmeePartialHideHint,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    // إعلان حيّ: الكلمة المكشوفة نفسها وكم بقي،
                    // فيسمعها قارئ الشاشة فورًا دون إعادة قراءة
                    // الآية كلها للعثور على ما تغيّر.
                    LiveRegionText(
                      [
                        if (_lastRevealedWord != null &&
                            _lastRevealedAyahIndex == session.currentIndex)
                          s.fmt(s.tasmeeRevealedWordTemplate, {
                            'word': _lastRevealedWord!,
                          }),
                        s.fmt(s.tasmeeHiddenWordsTemplate, {
                          'hidden': context.digits(masked.revealableWords),
                          'total': context.digits(masked.totalWords),
                        }),
                      ].join(' — '),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ] else ...[
                  // أشرطة زخرفية؛ النص التالي وحده يصف الحالة.
                  ExcludeSemantics(
                    child: Column(
                      children: [
                        for (var i = 0; i < 3; i++) ...[
                          Container(
                            height: 20,
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withValues(
                                alpha: 0.15,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                      ],
                    ),
                  ),
                  Text(
                    s.tasmeeAyahHiddenHint,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('tasmeeRevealNextWord'),
                      onPressed: revealed || masked.revealableWords == 0
                          ? null
                          : () => setState(() {
                              _lastRevealedWord = _hiding.nextRevealableWord(
                                session.currentIndex,
                                ayah.text,
                              );
                              _lastRevealedAyahIndex = session.currentIndex;
                              _hiding.revealNextWord(
                                session.currentIndex,
                                ayah.text,
                              );
                              // اكتملت الآية كلمةً كلمة: تُسجَّل
                              // مكشوفة كاملة كأي كشف صريح.
                              if (_hiding
                                  .maskedAyah(session.currentIndex, ayah.text)
                                  .isFullyShown) {
                                session.revealAt(session.currentIndex);
                              }
                            }),
                      icon: const Icon(Icons.text_fields_outlined),
                      label: Text(s.tasmeeRevealNextWord),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('tasmeeRevealNext'),
                      onPressed: session.revealMode == RevealMode.allShown
                          ? null
                          : () => setState(() {
                              _lastRevealedWord = null;
                              _lastRevealedAyahIndex = null;
                              session.revealNext();
                            }),
                      icon: const Icon(Icons.visibility_outlined),
                      label: Text(s.tasmeeRevealNext),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => setState(
                        () => _toggleRevealAt(session, session.currentIndex),
                      ),
                      icon: Icon(
                        revealed
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      label: Text(
                        revealed ? s.tasmeeHideThis : s.tasmeeRevealThis,
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        _lastRevealedWord = null;
                        _lastRevealedAyahIndex = null;
                        session.revealAll();
                      }),
                      child: Text(s.tasmeeShowAll),
                    ),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        _lastRevealedWord = null;
                        _lastRevealedAyahIndex = null;
                        _hiding.resetAll();
                        session.hideAll();
                      }),
                      child: Text(s.tasmeeHideAll),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _buildHidingControls(context),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('tasmeeMarkCompleted'),
                onPressed: () => setState(() {
                  _lastRevealedWord = null;
                  _lastRevealedAyahIndex = null;
                  session.markCurrent(AyahMark.completed);
                }),
                icon: const Icon(Icons.check),
                label: Text(s.tasmeeMarkCompleted),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('tasmeeMarkStumbled'),
                onPressed: () => setState(() {
                  _lastRevealedWord = null;
                  _lastRevealedAyahIndex = null;
                  session.markCurrent(AyahMark.stumbled);
                }),
                icon: const Icon(Icons.replay),
                label: Text(s.tasmeeMarkStumbled),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Wrap لا Row: عند خط كبير وعرض ضيق يلتف الزر الثاني
        // لسطر تالٍ بدل overflow يخفي جزءًا من التسمية.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          runSpacing: 4,
          children: [
            TextButton.icon(
              onPressed: session.isFirst
                  ? null
                  : () => setState(() {
                      _lastRevealedWord = null;
                      _lastRevealedAyahIndex = null;
                      session.previous();
                    }),
              icon: Icon(context.language.backArrow),
              label: Text(s.tasmeePreviousAyah),
            ),
            TextButton.icon(
              onPressed: session.isLast
                  ? null
                  : () => setState(() {
                      _lastRevealedWord = null;
                      _lastRevealedAyahIndex = null;
                      session.next();
                    }),
              icon: Icon(context.language.forwardArrow),
              label: Text(s.tasmeeNextAyah),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _buildRecorderControls(context),
        const SizedBox(height: 20),
        Text(
          s.tasmeeRangeAyahs,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < session.totalAyahs; i++)
          _rangeAyahTile(context, session, i),
        const SizedBox(height: 20),
        FilledButton.icon(
          key: const ValueKey('tasmeeFinishSession'),
          onPressed: _finishSession,
          icon: const Icon(Icons.flag_outlined),
          label: Text(s.tasmeeFinishSession),
        ),
      ],
    );
  }

  /// سطر آية في قائمة النطاق: النص المقنّع بتسمية دلالية مفهومة
  /// (لا نقاط)، وزر كشف/إخفاء بتسمية تشمل رقم الآية لا «كشف» وحدها.
  Widget _rangeAyahTile(BuildContext context, TasmeeSession session, int i) {
    final s = context.strings;
    final revealed = session.isRevealed(i);
    final fullyHidden =
        !revealed &&
        _hiding.settings.mode == TasmeeHideMode.ayahs &&
        _hiding.extraRevealedFor(i) == 0;
    final masked = revealed || fullyHidden
        ? null
        : _hiding.maskedAyah(i, session.ayahAt(i).text);
    final titleText = revealed
        ? session.ayahAt(i).text
        : fullyHidden
        ? s.tasmeeAyahHidden
        : masked!.displayText;
    final ayahLabel = s.fmt(s.ayahLabelTemplate, {
      'ayah': context.digits(session.fromAyah + i),
    });
    return ListTile(
      dense: true,
      selected: i == session.currentIndex,
      leading: CircleAvatar(
        radius: 16,
        child: Text(
          context.digits(session.fromAyah + i),
          style: const TextStyle(fontSize: 13),
        ),
      ),
      title: Directionality(
        textDirection: TextDirection.rtl,
        child: masked == null
            ? Text(
                titleText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: fullyHidden
                    ? null
                    : TextStyle(fontFamily: session.riwaya.fontFamily),
              )
            : Semantics(
                container: true,
                label: _maskedSemanticsLabel(context, masked),
                child: ExcludeSemantics(
                  child: Text(
                    titleText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: session.riwaya.fontFamily),
                  ),
                ),
              ),
      ),
      subtitle: Text(switch (session.markAt(i)) {
        AyahMark.completed => s.tasmeeMarkCompleted,
        AyahMark.stumbled => s.tasmeeMarkStumbled,
        AyahMark.pending => s.tasmeeNotGraded,
      }),
      trailing: AccessibleIconButton(
        label:
            '${revealed ? s.tasmeeHideTooltip : s.tasmeeRevealTooltip}'
            ' — $ayahLabel',
        tooltip: revealed ? s.tasmeeHideTooltip : s.tasmeeRevealTooltip,
        icon: revealed
            ? Icons.visibility_outlined
            : Icons.visibility_off_outlined,
        onPressed: () => setState(() => _toggleRevealAt(session, i)),
      ),
      onTap: () => setState(() {
        _lastRevealedWord = null;
        _lastRevealedAyahIndex = null;
        session.goTo(i);
      }),
    );
  }

  Widget _buildRecorderControls(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.strings;
    final controller = widget.recordingController;
    if (controller != null) {
      return _buildControllerControls(context, controller);
    }
    final recorder = widget.recorder;
    if (recorder == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            key: const ValueKey('tasmeeRecordButton'),
            onPressed: null,
            icon: const Icon(Icons.mic_off_outlined),
            label: Text(s.tasmeeRecordRecitation),
          ),
          const SizedBox(height: 8),
          Text(
            s.tasmeeRecorderNotWired,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          key: const ValueKey('tasmeeRecordButton'),
          onPressed: _recorderBusy ? null : _toggleRecording,
          style: _recording
              ? FilledButton.styleFrom(backgroundColor: theme.colorScheme.error)
              : null,
          icon: Icon(_recording ? Icons.stop : Icons.mic),
          label: Text(
            _recording ? s.tasmeeStopRecording : s.tasmeeStartRecording,
          ),
        ),
        if (_recorderMessage != null) ...[
          const SizedBox(height: 8),
          Text(
            _recorderMessage!,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
        ],
        if (_lastRecordingPath != null && !_recording) ...[
          const SizedBox(height: 4),
          Text(
            s.fmt(s.tasmeeLastRecordingTemplate, {'path': _lastRecordingPath!}),
            textAlign: TextAlign.center,
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }

  Widget _buildControllerControls(
    BuildContext context,
    RecordingController controller,
  ) {
    final theme = Theme.of(context);
    final s = context.strings;
    final analysis = widget.analysisController;
    final session = _session;
    final ambiguousSubmission =
        _devAmbiguousRecordingPath != null &&
            _devAmbiguousRecordingPath == controller.recordingPath ||
        (analysis?.phase == AnalysisPhase.error &&
            (analysis?.error?.mayHaveReachedServer ?? false) &&
            !(analysis?.error?.canRetryManually ?? true));
    final canRetry =
        (_devException?.canRetryManually ?? false) ||
        (analysis?.canRetryManually ?? false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          key: const ValueKey('tasmeeRecordButton'),
          // لا تسجيل جديد أثناء تحليل جارٍ: بدؤه كان يصفّر حالة
          // التحليل (reset) ثم تصل نتيجة التسجيل القديم فوق
          // الجديد فتُنسب إليه، ويفتح باب تحليلين متوازيين.
          onPressed:
              controller.isBusy ||
                  _analyzeInFlight ||
                  _devBusy ||
                  (analysis?.isBusy ?? false)
              ? null
              : () async {
                  if (controller.hasLiveRecording) {
                    _lastRecordingPath = await controller.stopRecording();
                  } else {
                    await controller.startRecording();
                  }
                  // نتيجة تحليل سابقة لا تصف تسجيلًا جديدًا.
                  _clearDevOutcome(clearAmbiguous: true);
                  widget.analysisController?.reset();
                  if (mounted) setState(() {});
                },
          style: controller.hasLiveRecording
              ? FilledButton.styleFrom(backgroundColor: theme.colorScheme.error)
              : null,
          icon: Icon(controller.hasLiveRecording ? Icons.stop : Icons.mic),
          label: Text(
            controller.hasLiveRecording
                ? s.fmt(s.tasmeeStopRecordingTemplate, {
                    'duration': formatSessionDuration(
                      controller.elapsed,
                      language: context.language,
                    ),
                  })
                : s.tasmeeStartRecording,
          ),
        ),
        if (controller.hasLiveRecording) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('tasmeePauseResumeRecording'),
                onPressed: controller.isBusy
                    ? null
                    : controller.isPaused
                    ? controller.resumeRecording
                    : controller.pauseRecording,
                icon: Icon(
                  controller.isPaused ? Icons.play_arrow : Icons.pause,
                ),
                label: Text(
                  controller.isPaused
                      ? 'استئناف'.tr(context.language)
                      : 'إيقاف مؤقت'.tr(context.language),
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey('tasmeeCancelRecording'),
                onPressed: controller.isBusy
                    ? null
                    : () async {
                        await controller.cancelRecording();
                        _lastRecordingPath = null;
                        _clearDevOutcome(clearAmbiguous: true);
                        analysis?.reset();
                        if (mounted) setState(() {});
                      },
                icon: const Icon(Icons.close),
                label: Text('إلغاء التسجيل'.tr(context.language)),
              ),
            ],
          ),
        ],
        if (controller.messageFor(context.language) != null) ...[
          const SizedBox(height: 8),
          Text(
            controller.messageFor(context.language)!,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
        ],
        if (controller.hasRecording && !controller.isRecording) ...[
          if (controller.uploadPreview != null) ...[
            const SizedBox(height: 8),
            Text(
              _uploadPreviewText(context, controller.uploadPreview!),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.6,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('tasmeePlayRecording'),
                onPressed: controller.isPlaying
                    ? controller.stopPlayback
                    : controller.playRecording,
                icon: Icon(
                  controller.isPlaying ? Icons.stop : Icons.play_arrow,
                ),
                label: Text(
                  controller.isPlaying ? s.commonStop : s.tasmeePlayRecording,
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey('tasmeeDeleteRecording'),
                onPressed:
                    _analyzeInFlight || _devBusy || (analysis?.isBusy ?? false)
                    ? null
                    : () async {
                        await controller.deleteRecording();
                        _lastRecordingPath = null;
                        _clearDevOutcome(clearAmbiguous: true);
                        analysis?.reset();
                        if (mounted) setState(() {});
                      },
                icon: const Icon(Icons.delete_outline),
                label: Text(s.tasmeeDeleteRecording),
              ),
              if (analysis != null && session != null)
                FilledButton.icon(
                  key: const ValueKey('tasmeeAnalyze'),
                  onPressed:
                      analysis.isBusy ||
                          _analyzeInFlight ||
                          _devBusy ||
                          ambiguousSubmission ||
                          !session.riwaya.aiCorrectionAvailable
                      ? null
                      : () => _analyze(controller, session),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  icon: Icon(
                    canRetry
                        ? Icons.replay_outlined
                        : Icons.fact_check_outlined,
                  ),
                  label: Text(
                    canRetry
                        ? s.commonRetry
                        : _devSettings != null
                        ? s.tasmeeAnalyzeMineDev
                        : s.tasmeeAnalyzeMine,
                  ),
                ),
            ],
          ),
          if (!(session?.riwaya.aiCorrectionAvailable ?? true)) ...[
            const SizedBox(height: 8),
            Text(
              s.tasmeeAiHafsOnlyNote,
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
        if (_devBusy ||
            _devError != null ||
            _devException != null ||
            _devResult != null) ...[
          const SizedBox(height: 16),
          _buildDevOutcome(context),
        ],
        if (analysis != null && analysis.phase != AnalysisPhase.idle) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (analysis.isBusy)
                    const LinearProgressIndicator(minHeight: 6),
                  if (analysis.isBusy) const SizedBox(height: 10),
                  // الملحوظات نفسها يعرضها تقرير الأخطاء الغني أسفل
                  // هذه البطاقة؛ لا تكرار هنا ولا أكواد إنجليزية خام.
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      analysis.messageFor(context.language) ?? '',
                      style: const TextStyle(height: 1.6),
                    ),
                  ),
                  if (analysis.job?.audioDeleted == true) ...[
                    const SizedBox(height: 8),
                    Text(s.tasmeeAudioDeleted),
                  ],
                  if (_aiPlanFeedback != null &&
                      analysis.job?.jobId == _aiPlanJobId) ...[
                    const SizedBox(height: 8),
                    Semantics(
                      liveRegion: true,
                      child: Text(switch (_aiPlanFeedback!) {
                        AiPlanFeedback.recorded => s.tasmeeAiPlanRecorded,
                        AiPlanFeedback.experimentalIgnored =>
                          s.tasmeeAiPlanExperimental,
                        AiPlanFeedback.uncertainIgnored =>
                          s.tasmeeAiPlanUncertain,
                        AiPlanFeedback.notRecorded => s.tasmeeAiPlanNotRecorded,
                      }, style: const TextStyle(height: 1.6)),
                    ),
                  ],
                  if (_errorStatsJobId != null &&
                      analysis.job?.jobId == _errorStatsJobId) ...[
                    const SizedBox(height: 8),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        'حُفظت ملحوظات هذا التحليل في إحصاءاتك المحلية على جهازك.'
                            .tr(context.language),
                        style: const TextStyle(height: 1.6),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton.icon(
                        key: const ValueKey('tasmeeOpenErrorStats'),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ErrorStatsPage(
                              store: widget.errorStatsStore,
                              quran: widget.data,
                            ),
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                        icon: const Icon(Icons.insights_outlined),
                        label: Text(
                          'عرض إحصاءات ملحوظاتي'.tr(context.language),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (analysis.report != null && session != null) ...[
            const SizedBox(height: 16),
            ErrorReportView(
              report: TasmeeErrorReport.fromAnalysis(
                report: analysis.report!,
                surah: session.surahNumber,
                quran: widget.data,
                ayahStart: session.fromAyah,
                ayahEnd: session.toAyah,
              ),
              onOpenLesson: (lessonId, _) => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TajweedPage(initialLessonId: lessonId),
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }

  /// سطر معاينة التجهيز المحلي: مقاطع عند الوقفات وحجم الرفع
  /// بعد تقليم الصمت الطويل. الأصل على الجهاز لا يتغير.
  String _uploadPreviewText(BuildContext context, WavUploadPreview preview) {
    final segments = context.digits(preview.segmentCount);
    final preparedKb = context.digits((preview.preparedBytes / 1024).round());
    if (preview.savedBytes > 0) {
      final originalKb = context.digits((preview.originalBytes / 1024).round());
      return 'مقاطع عند الوقفات: {0} · حجم الرفع بعد تقليم الصمت الطويل: {1} كيلوبايت بدل {2}'
          .trf(context.language, [segments, preparedKb, originalKb]);
    }
    return 'مقاطع عند الوقفات: {0} · حجم الرفع: {1} كيلوبايت'.trf(
      context.language,
      [segments, preparedKb],
    );
  }

  /// بطاقة نتيجة نفق التطوير: ملخص رحيم، ملحوظات بأسماء عربية،
  /// وإشعار الذكاء الاصطناعي الإلزامي مع كل نتيجة.
  Widget _buildDevOutcome(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.strings;
    final result = _devResult;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.science_outlined, color: theme.colorScheme.tertiary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.tasmeeDevResultTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_devBusy) ...[
              const LinearProgressIndicator(minHeight: 6),
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _devRetryNotice?.messageFor(context.language) ??
                      s.tasmeeDevAnalyzing,
                  style: TextStyle(height: 1.6),
                ),
              ),
            ] else if (_devError != null || _devException != null)
              Semantics(
                liveRegion: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.error_outline, color: theme.colorScheme.error),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _devException?.messageFor(context.language) ??
                            _devError!,
                        style: TextStyle(
                          color: theme.colorScheme.error,
                          height: 1.6,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else if (result != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  result.errorCount == 0
                      ? s.tasmeeDevNoErrors
                      : s.fmt(s.tasmeeDevErrorsTemplate, {
                          'count': context.digits(result.errorCount),
                        }),
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
                ),
              ),
              for (final error in result.errors) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.flag_outlined,
                      size: 20,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            error.labelFor(context.language),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          if (error.expectedPhonemes.isNotEmpty ||
                              error.predictedPhonemes.isNotEmpty)
                            Text(
                              s.fmt(s.tasmeeExpectedHeardTemplate, {
                                'expected': error.expectedPhonemes,
                                'heard': error.predictedPhonemes,
                              }),
                              style: TextStyle(
                                color: theme.colorScheme.onSurfaceVariant,
                                height: 1.6,
                              ),
                            ),
                          if (error.expectedLength != error.predictedLength)
                            Text(
                              s.fmt(s.tasmeeExpectedLengthTemplate, {
                                'expected': context.digits(
                                  error.expectedLength,
                                ),
                                'heard': context.digits(error.predictedLength),
                              }),
                              style: TextStyle(
                                color: theme.colorScheme.onSurfaceVariant,
                                height: 1.6,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.person_outline,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      result.advisoryFor(context.language),
                      style: theme.textTheme.bodySmall?.copyWith(
                        height: 1.6,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  // --- مرحلة الملخص ---

  Widget _buildSummary(BuildContext context, TasmeeSummary summary) {
    final theme = Theme.of(context);
    final s = context.strings;
    // Embedded in the main screen's own scroll view: shrink-wrap and
    // never scroll independently, or the viewport gets unbounded height.
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          s.tasmeeSummaryTitle,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          s.fmt(s.tasmeeSummaryLineTemplate, {
            'name': context.language.surahName(
              summary.surahNumber,
              summary.surahName,
              summary.surahEnglishName,
            ),
            'from': context.digits(summary.fromAyah),
            'to': context.digits(summary.toAyah),
            'riwaya': summary.riwaya.labelForLanguage(context.language),
          }),
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                _summaryRow(
                  s.tasmeeSummaryRange,
                  context.digits(summary.totalAyahs),
                ),
                _summaryRow(
                  s.tasmeeSummaryCompleted,
                  context.digits(summary.completedCount),
                ),
                _summaryRow(
                  s.tasmeeSummaryStumbled,
                  context.digits(summary.stumbledCount),
                ),
                _summaryRow(
                  s.tasmeeSummaryPending,
                  context.digits(summary.pendingCount),
                ),
                _summaryRow(
                  s.tasmeeSummaryDuration,
                  formatSessionDuration(
                    summary.elapsed,
                    language: context.language,
                  ),
                ),
                if (summary.stumbledAyahNumbers.isNotEmpty)
                  _summaryRow(
                    s.tasmeeSummaryStumbledAyahs,
                    summary.stumbledAyahNumbers
                        .map(context.digits)
                        .join(context.language.listSeparator),
                  ),
              ],
            ),
          ),
        ),
        if (_lastRecordingPath != null) ...[
          const SizedBox(height: 12),
          Text(
            s.fmt(s.tasmeeRecordingFileTemplate, {'path': _lastRecordingPath!}),
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          key: const ValueKey('tasmeeNewSession'),
          onPressed: () => setState(() {
            _phase = _Phase.select;
            _summary = null;
            _lastRevealedWord = null;
            _lastRevealedAyahIndex = null;
            // افتراضيات وصلت وسط الجلسة تُعتمد الآن فقط، ما لم
            // يكن المستخدم قد اختار بنفسه.
            if (!_hidingTouched && _pendingHidingSettings != null) {
              _hiding.updateSettings(_pendingHidingSettings!);
              _pendingHidingSettings = null;
            }
            if (!_riwayaTouched && widget.initialRiwaya != _riwaya) {
              _selectRiwaya(widget.initialRiwaya, touched: false);
            }
          }),
          icon: const Icon(Icons.replay),
          label: Text(s.tasmeeNewSessionButton),
        ),
      ],
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}
