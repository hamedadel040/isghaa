/// مكتبة القراء (قيد البناء): ثلاثة قراء مخططون أولًا، والصوت معطّل حتى اكتمال التراخيص.
///
/// قرارات المستخدم المنفذة هنا (2026-12-18):
/// - القراء الأوائل: مشاري راشد العفاسي، محمود خليل الحصري،
///   محمد صديق المنشاوي (مرتل، حفص عن عاصم).
/// - الصوت المخطط Opus ‏24kbps، صفر صوت داخل التطبيق حاليًا.
/// - التنزيل المخطط اختياري عند التفعيل: حزمة مصحف كامل لكل قارئ (~216MB تقديريًا)
///   مقسمة سورًا، كل سورة قابلة للاستئناف والحذف والتثبيت.
/// - سقف الكاش من [AudioBudget] يسري على غير المثبّت فقط.
///
/// قيود صريحة: لا روابط بث/تنزيل حقيقية بعد، ولا تسجيلات منزّلة.
/// مصادر التسجيلات وتراخيصها خطوة تحقق قبل الإطلاق (انظر
/// `files/reciters-licensing-checklist-2026-12-18.md`)، ولذلك كل قارئ
/// هنا [LicenseStatus.unverified] والمنفذ الافتراضي
/// [UnavailableDownloadPort] يرفض أي تنزيل حتى يكتمل التحقق ويُركَّب
/// منفذ حقيقي. كل الأحجام والمدد تقديرية موسومة كذلك، وتُستبدل
/// ببيانات المانيفست الحقيقي عند تفعيل المصدر.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'audio_library.dart';
import 'i18n.dart';

/// طبقة الصوت المعتمدة لحزم القراء: Opus ‏24kbps للبث والتنزيل معًا،
/// فيبقى المصحف الكامل ~216MB بدل 288MB عند 32kbps.
const AudioTier reciterPackageTier = AudioTier.opusStream;

/// حالة التحقق من ترخيص تسجيلات قارئ.
///
/// لا يُفعَّل البث أو التنزيل لأي قارئ قبل أن تصبح [verified] بناء على
/// تحقق موثق من المصدر والإذن (قائمة التحقق في ملفات المشروع).
enum LicenseStatus {
  /// لم يُتحقق بعد من مصدر التسجيل ولا إذن البث/التنزيل.
  unverified,

  /// تحقق موثق: مصدر معروف وإذن بث وتنزيل وإسناد مطلوب معروف.
  verified,
}

/// قارئ في مكتبة «إصغاء».
class ReciterProfile {
  const ReciterProfile({
    required this.id,
    required this.name,
    required this.style,
    required this.riwaya,
    required this.licenseStatus,
    this.estimatedMushafDuration = AudioBudget.fullMushafDuration,
  });

  /// معرّف ثابت لمسارات التخزين، مثل `alafasy-murattal`.
  final String id;

  /// الاسم بالعربية كما يظهر للمستخدم.
  final String name;

  /// أسلوب التلاوة، مثل «مرتل».
  final String style;

  /// الرواية، مثل «حفص عن عاصم».
  final String riwaya;

  final LicenseStatus licenseStatus;

  /// مدة المصحف الكامل التقديرية لحساب الأحجام فقط؛ ليست قياسًا
  /// لتسجيل بعينه، وتُستبدل بمدد المانيفست الحقيقي عند التفعيل.
  final Duration estimatedMushafDuration;

  /// هل يجوز تفعيل البث/التنزيل لهذا القارئ؟
  String nameFor(AppLanguage language) => name.tr(language);

  String styleFor(AppLanguage language) => style.tr(language);

  String riwayaFor(AppLanguage language) => riwaya.tr(language);

  bool get audioEnabled => licenseStatus == LicenseStatus.verified;

  /// حجم حزمة المصحف الكامل التقديري عند [reciterPackageTier].
  int get estimatedPackageBytes =>
      estimateBytes(estimatedMushafDuration, reciterPackageTier);

  /// مدة سورة تقديرية: حصة السورة من آيات المصحف × المدة الكلية.
  /// تقدير لحساب الحجم فقط، لا يصف تلاوة فعلية.
  Duration estimatedSurahDuration(int surah) {
    _checkSurah(surah);
    final share = surahAyahCounts[surah - 1] / totalAyahCount;
    return Duration(
      seconds: (estimatedMushafDuration.inSeconds * share).round(),
    );
  }

  /// حجم سورة تقديري عند [reciterPackageTier].
  int estimatedSurahBytes(int surah) =>
      estimateBytes(estimatedSurahDuration(surah), reciterPackageTier);

  /// مسار التخزين النسبي لملف سورة (بلا مضيف/رابط: المصدر لم يُفعَّل).
  String surahPath(int surah) =>
      toLibraryReciter().surahPath(surah, reciterPackageTier);

  /// التحويل لنموذج [Reciter] في audio_library.dart، مع ملحوظة ترخيص
  /// صادقة تعكس حالة التحقق الحالية لا ادعاء إذن.
  Reciter toLibraryReciter() => Reciter(
    id: id,
    name: name,
    riwaya: riwaya,
    licenseNote: licenseStatus == LicenseStatus.verified
        ? 'تم التحقق من المصدر والإذن (انظر قائمة تحقق التراخيص)'
        : 'غير مُتحقق بعد: لا بث ولا تنزيل قبل التحقق من مصدر '
              'التسجيل وإذن البث والتنزيل',
  );

  static void _checkSurah(int surah) {
    if (surah < 1 || surah > 114) {
      throw ArgumentError.value(surah, 'surah', 'must be 1..114');
    }
  }
}

/// القراء الثلاثة الأوائل بقرار المستخدم. كلهم [LicenseStatus.unverified]
/// حتى يكتمل التحقق من المصادر والتراخيص قبل الإطلاق.
const List<ReciterProfile> kReciters = [
  ReciterProfile(
    id: 'alafasy-murattal',
    name: 'مشاري راشد العفاسي',
    style: 'مرتل',
    riwaya: 'حفص عن عاصم',
    licenseStatus: LicenseStatus.unverified,
  ),
  ReciterProfile(
    id: 'husary-murattal',
    name: 'محمود خليل الحصري',
    style: 'مرتل',
    riwaya: 'حفص عن عاصم',
    licenseStatus: LicenseStatus.unverified,
  ),
  ReciterProfile(
    id: 'minshawi-murattal',
    name: 'محمد صديق المنشاوي',
    style: 'مرتل',
    riwaya: 'حفص عن عاصم',
    licenseStatus: LicenseStatus.unverified,
  ),
];

/// أعداد آيات السور الـ114، مستخرجة من مصحف Tanzil المحلي
/// (`assets/quran/quran.json`)، مجموعها 6236. تُستخدم فقط لتوزيع
/// المدة التقديرية على السور لحساب أحجام تقديرية.
const List<int> surahAyahCounts = [
  7,
  286,
  200,
  176,
  120,
  165,
  206,
  75,
  129,
  109,
  123,
  111,
  43,
  52,
  99,
  128,
  111,
  110,
  98,
  135,
  112,
  78,
  118,
  64,
  77,
  227,
  93,
  88,
  69,
  60,
  34,
  30,
  73,
  54,
  45,
  83,
  182,
  88,
  75,
  85,
  54,
  53,
  89,
  59,
  37,
  35,
  38,
  29,
  18,
  45,
  60,
  49,
  62,
  55,
  78,
  96,
  29,
  22,
  24,
  13,
  14,
  11,
  11,
  18,
  12,
  12,
  30,
  52,
  52,
  44,
  28,
  28,
  20,
  56,
  40,
  31,
  50,
  40,
  46,
  42,
  29,
  19,
  36,
  25,
  22,
  17,
  19,
  26,
  30,
  20,
  15,
  21,
  11,
  8,
  8,
  19,
  5,
  8,
  8,
  11,
  11,
  8,
  3,
  9,
  5,
  4,
  7,
  3,
  6,
  3,
  5,
  4,
  5,
  6,
];

/// مجموع آيات المصحف كما في البيانات المحلية.
const int totalAyahCount = 6236;

/// حالة تنزيل سورة واحدة لقارئ واحد.
///
/// «مثبّتة» ليست حالة هنا بل علم [SurahDownload.pinned] فوق حالة
/// «منزّلة»، لأن التثبيت يمنع الحذف التلقائي بسقف الكاش فقط.
enum SurahDownloadState {
  /// غير منزّلة (ولا بايتات جزئية محفوظة).
  notDownloaded,

  /// جارية الآن.
  downloading,

  /// متوقفة مؤقتًا وبايتاتها الجزئية محفوظة للاستئناف.
  paused,

  /// منزّلة كاملة ومتاحة دون اتصال.
  downloaded,

  /// فشلت آخر محاولة؛ البايتات الجزئية محفوظة وإعادة المحاولة تستأنف.
  failed,
}

/// لقطة حالة سورة عند قارئ: الحالة والتقدم والتثبيت.
class SurahDownload {
  const SurahDownload({
    required this.reciterId,
    required this.surah,
    required this.state,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.pinned,
    required this.attempts,
    this.lastUsed,
    this.errorMessage,
  });

  final String reciterId;

  /// رقم السورة 1..114.
  final int surah;
  final SurahDownloadState state;

  /// بايتات محفوظة على الجهاز (جزئية عند الإيقاف/الفشل).
  final int downloadedBytes;

  /// الحجم الكلي: تقديري قبل تفعيل المصدر، وحقيقي من المانيفست بعده.
  final int totalBytes;

  /// مثبّتة: لا يحذفها سقف الكاش تلقائيًا أبدًا.
  final bool pinned;

  /// عدد محاولات التنزيل التي بدأت لهذه السورة.
  final int attempts;

  /// آخر استخدام/اكتمال، لترتيب الإخلاء الأقدم أولًا (LRU).
  final DateTime? lastUsed;

  /// رسالة آخر فشل إن وجدت.
  final String? errorMessage;

  bool get isDownloaded => state == SurahDownloadState.downloaded;
  bool get isActive => state == SurahDownloadState.downloading;

  /// تقدم 0..1 (1 عند الاكتمال).
  double get progress {
    if (isDownloaded) return 1;
    if (totalBytes <= 0) return 0;
    return (downloadedBytes / totalBytes).clamp(0, 1).toDouble();
  }

  /// وصف عربي قصير للحالة كما يظهر في الواجهة.
  String get stateLabel => switch (state) {
    SurahDownloadState.notDownloaded => 'غير منزّلة',
    SurahDownloadState.downloading => 'جارٍ التنزيل',
    SurahDownloadState.paused => 'متوقفة — قابلة للاستئناف',
    SurahDownloadState.downloaded => pinned ? 'منزّلة ومثبّتة' : 'منزّلة',
    SurahDownloadState.failed => 'فشل التنزيل — أعد المحاولة',
  };

  String stateLabelFor(AppLanguage language) => stateLabel.tr(language);

  Map<String, Object?> toJson() => {
    'reciterId': reciterId,
    'surah': surah,
    // تنزيل كان جاريًا عند الحفظ يعود متوقفًا قابلًا للاستئناف.
    'state':
        (state == SurahDownloadState.downloading
                ? SurahDownloadState.paused
                : state)
            .name,
    'downloadedBytes': downloadedBytes,
    'totalBytes': totalBytes,
    'pinned': pinned,
    'attempts': attempts,
    'lastUsed': lastUsed?.toIso8601String(),
  };

  factory SurahDownload.fromJson(Map<String, Object?> json) {
    final state = SurahDownloadState.values.byName(json['state']! as String);
    return SurahDownload(
      reciterId: json['reciterId']! as String,
      surah: json['surah']! as int,
      state: state == SurahDownloadState.downloading
          ? SurahDownloadState.paused
          : state,
      downloadedBytes: json['downloadedBytes']! as int,
      totalBytes: json['totalBytes']! as int,
      pinned: json['pinned']! as bool,
      attempts: json['attempts']! as int,
      lastUsed: switch (json['lastUsed']) {
        final String s => DateTime.parse(s),
        _ => null,
      },
    );
  }
}

/// حدث تقدم من منفذ التنزيل: بايتات محفوظة حتى الآن من الكل.
class DownloadProgress {
  const DownloadProgress({
    required this.downloadedBytes,
    required this.totalBytes,
  });

  final int downloadedBytes;
  final int totalBytes;
}

/// يُرمى عند محاولة تنزيل قبل تفعيل مصدر التسجيلات والتحقق من تراخيصها.
class ReciterAudioUnavailableException implements Exception {
  const ReciterAudioUnavailableException([
    this.message =
        'بث وتنزيل تلاوات القراء غير مفعّلين بعد: '
        'يُفعَّلان بعد التحقق من مصادر التسجيلات وتراخيصها قبل الإطلاق.',
  ]);

  final String message;

  @override
  String toString() => message;
}

/// منفذ التنزيل المجرد: الحد الفاصل بين منطق المكتبة وأي مصدر فعلي.
///
/// التنفيذ الحقيقي (عند تفعيل مصدر مرخّص) يجلب [remotePath] النسبي من
/// التخزين/CDN ويكتب على الجهاز مستأنفًا من [resumeFromBytes]، ويبث
/// أحداث [DownloadProgress] حتى الاكتمال أو الخطأ. الاختبارات تستبدله
/// بمنفذ وهمي، والافتراضي الحالي [UnavailableDownloadPort] يرفض دائمًا.
abstract interface class DownloadPort {
  /// ينزّل ملفًا مستأنفًا من [resumeFromBytes] بايت محفوظة، ويبث التقدم.
  /// إلغاء الاشتراك في البث يوقف التنزيل ويُبقي البايتات الجزئية.
  Stream<DownloadProgress> download({
    required String remotePath,
    required int resumeFromBytes,
    required int totalBytes,
  });

  /// يحذف الملف المحلي المقابل لـ[remotePath] (كاملًا أو جزئيًا).
  Future<void> delete(String remotePath);
}

/// المنفذ الافتراضي قبل التحقق من التراخيص: يرفض كل تنزيل صراحة،
/// فلا توجد روابط وهمية «تعمل». الحذف لا شيء فيه لأنه لا ملفات أصلًا.
class UnavailableDownloadPort implements DownloadPort {
  const UnavailableDownloadPort();

  @override
  Stream<DownloadProgress> download({
    required String remotePath,
    required int resumeFromBytes,
    required int totalBytes,
  }) => Stream.error(const ReciterAudioUnavailableException());

  @override
  Future<void> delete(String remotePath) async {}
}

/// مدير تنزيلات القراء: سورة/مصحف كامل، إيقاف واستئناف، حذف، تثبيت،
/// تقدم لكل سورة وإجمالي، وفرض سقف الكاش على غير المثبّت.
///
/// الحالة في الذاكرة هنا مع تسلسل JSON جاهز ([toJson]/[restore]) ليربطه
/// المنسق بالتخزين المحلي؛ لا شبكة ولا ملفات في هذا الملف نفسه.
class ReciterDownloadManager extends ChangeNotifier {
  ReciterDownloadManager({
    required this._port,
    List<ReciterProfile> profiles = kReciters,
    this._cacheBudgetBytes = AudioBudget.defaultCacheBytes,
    this._downloadsEnabled = true,
    DateTime Function()? clock,
  }) : _profiles = {for (final p in profiles) p.id: p},
       _clock = clock ?? DateTime.now;

  /// الإعداد الإنتاجي الحالي: القراء الثلاثة، منفذ رافض، وتنزيلات
  /// معطلة حتى يكتمل التحقق من تراخيص التسجيلات ويُركَّب مصدر حقيقي.
  factory ReciterDownloadManager.production() => ReciterDownloadManager(
    port: const UnavailableDownloadPort(),
    downloadsEnabled: false,
  );

  final DownloadPort _port;
  final Map<String, ReciterProfile> _profiles;
  final int _cacheBudgetBytes;
  final bool _downloadsEnabled;
  final DateTime Function() _clock;

  final Map<String, _Entry> _entries = {};
  final Map<String, StreamSubscription<DownloadProgress>> _active = {};
  final Map<String, Completer<void>> _waiters = {};
  final Set<String> _stopQueueFor = {};

  List<ReciterProfile> get profiles => _profiles.values.toList();

  /// هل التنزيل مفعّل أصلًا؟ خطأ حتى التحقق من التراخيص وتركيب مصدر.
  bool get downloadsEnabled => _downloadsEnabled;

  /// سقف الكاش المفروض على غير المثبّت (بايت).
  int get cacheBudgetBytes => _cacheBudgetBytes;

  ReciterProfile profile(String reciterId) {
    final p = _profiles[reciterId];
    if (p == null) throw ArgumentError.value(reciterId, 'reciterId');
    return p;
  }

  static String _key(String reciterId, int surah) => '$reciterId/$surah';

  _Entry _entry(String reciterId, int surah) {
    final p = profile(reciterId);
    ReciterProfile._checkSurah(surah);
    return _entries.putIfAbsent(
      _key(reciterId, surah),
      () => _Entry(
        reciterId: reciterId,
        surah: surah,
        totalBytes: p.estimatedSurahBytes(surah),
      ),
    );
  }

  /// لقطة حالة سورة (غير منزّلة افتراضيًا إن لم تُلمس).
  SurahDownload surahState(String reciterId, int surah) =>
      _entry(reciterId, surah).snapshot();

  /// حالات سور قارئ الـ114 بالترتيب.
  List<SurahDownload> surahStates(String reciterId) => [
    for (var s = 1; s <= 114; s++) surahState(reciterId, s),
  ];

  /// عدد السور المنزّلة كاملة لقارئ.
  int downloadedSurahCount(String reciterId) =>
      surahStates(reciterId)
          .where((e) => e.state == SurahDownloadState.downloaded)
          .length;

  /// بايتات محفوظة على الجهاز لقارئ (كاملة وجزئية).
  int storedBytes(String reciterId) =>
      surahStates(reciterId).fold(0, (sum, e) => sum + e.downloadedBytes);

  /// إجمالي بايتات محفوظة لكل القراء.
  int get totalStoredBytes =>
      profiles.fold(0, (sum, p) => sum + storedBytes(p.id));

  /// تقدم قارئ 0..1: المحفوظ ÷ حجم الحزمة التقديري.
  double reciterProgress(String reciterId) {
    final total = profile(reciterId).estimatedPackageBytes;
    if (total <= 0) return 0;
    return (storedBytes(reciterId) / total).clamp(0, 1).toDouble();
  }

  /// تقدم المكتبة كلها 0..1 عبر القراء كلهم.
  double get overallProgress {
    final total = profiles.fold(0, (sum, p) => sum + p.estimatedPackageBytes);
    if (total <= 0) return 0;
    return (totalStoredBytes / total).clamp(0, 1).toDouble();
  }

  /// هل يحتاج تنزيل بهذا الحجم تنبيه Wi-Fi/تأكيدًا؟ (عتبة audio_library)
  bool needsWifiWarning(int bytes) => needsWifiConfirmation(bytes);

  /// بايتات متبقية لتنزيل مصحف قارئ كاملًا (لتنبيه Wi-Fi وحجم الحزمة).
  int remainingPackageBytes(String reciterId) {
    var remaining = 0;
    for (final e in surahStates(reciterId)) {
      if (!e.isDownloaded) remaining += e.totalBytes - e.downloadedBytes;
    }
    return remaining;
  }

  /// ينزّل سورة واحدة (أو يستأنفها من بايتاتها الجزئية، أو يعيد محاولة
  /// فاشلة). يكتمل المستقبل عند الاكتمال أو الإيقاف أو الفشل؛ الفشل
  /// يُسجَّل في الحالة ولا يُرمى، لتعرضه الواجهة مع زر إعادة محاولة.
  ///
  /// يرمي [ReciterAudioUnavailableException] إن كانت التنزيلات معطلة
  /// (قبل التحقق من التراخيص) أو القارئ غير مرخّص بعد.
  Future<void> downloadSurah(String reciterId, int surah, {bool pin = false}) {
    final p = profile(reciterId);
    if (!_downloadsEnabled || !p.audioEnabled) {
      throw const ReciterAudioUnavailableException();
    }
    final entry = _entry(reciterId, surah);
    if (entry.state == SurahDownloadState.downloaded) {
      return Future.value();
    }
    final key = _key(reciterId, surah);
    final existing = _waiters[key];
    if (existing != null) return existing.future;

    final waiter = Completer<void>();
    _waiters[key] = waiter;
    // التثبيت قبل البدء حتى لا يخلي سقف الكاش السورة فور اكتمالها
    // قبل أن يثبّتها المستدعي (حزمة كاملة أكبر من السقف الافتراضي).
    if (pin) entry.pinned = true;
    entry
      ..state = SurahDownloadState.downloading
      ..errorMessage = null
      ..attempts += 1;
    notifyListeners();

    _active[key] = _port
        .download(
          remotePath: p.surahPath(surah),
          resumeFromBytes: entry.downloadedBytes,
          totalBytes: entry.totalBytes,
        )
        .listen(
          (progress) {
            entry
              ..downloadedBytes = progress.downloadedBytes
              ..totalBytes = progress.totalBytes;
            notifyListeners();
          },
          onError: (Object error) {
            entry
              ..state = SurahDownloadState.failed
              ..errorMessage = error.toString();
            _finish(key, waiter);
          },
          onDone: () {
            if (entry.state == SurahDownloadState.downloading) {
              entry
                ..state = SurahDownloadState.downloaded
                ..downloadedBytes = entry.totalBytes
                ..lastUsed = _clock();
              _finish(key, waiter);
              enforceCacheCap();
            } else {
              _finish(key, waiter);
            }
          },
          cancelOnError: true,
        );
    return waiter.future;
  }

  void _finish(String key, Completer<void> waiter) {
    _active.remove(key);
    _waiters.remove(key);
    if (!waiter.isCompleted) waiter.complete();
    notifyListeners();
  }

  /// يوقف تنزيل سورة جارٍ ويُبقي بايتاتها الجزئية للاستئناف لاحقًا.
  Future<void> pauseSurah(String reciterId, int surah) async {
    final key = _key(reciterId, surah);
    final entry = _entry(reciterId, surah);
    final sub = _active.remove(key);
    if (sub == null) return;
    entry.state = SurahDownloadState.paused;
    await sub.cancel();
    final waiter = _waiters.remove(key);
    if (waiter != null && !waiter.isCompleted) waiter.complete();
    notifyListeners();
  }

  /// يستأنف سورة متوقفة/فاشلة من بايتاتها المحفوظة (نفس [downloadSurah]).
  Future<void> resumeSurah(String reciterId, int surah) =>
      downloadSurah(reciterId, surah);

  /// يعيد محاولة سورة فاشلة مستأنفًا من بايتاتها المحفوظة.
  Future<void> retrySurah(String reciterId, int surah) =>
      downloadSurah(reciterId, surah);

  /// ينزّل مصحف قارئ كاملًا سورةً سورة بالترتيب، متخطيًا المنزّلة.
  ///
  /// [pin] افتراضيًا صحيح: من طلب المصحف كاملًا للاستخدام دون اتصال
  /// تُثبَّت سوره فلا يمسحها سقف الكاش (الحزمة ~216MB فوق سقف 200MB
  /// الافتراضي). فشل سورة لا يوقف الباقي؛ تُعاد محاولتها منفردة.
  /// [pauseReciter] يوقف الجارية ويمنع بدء سور جديدة.
  Future<void> downloadFullMushaf(String reciterId, {bool pin = true}) async {
    profile(reciterId);
    _stopQueueFor.remove(reciterId);
    for (var surah = 1; surah <= 114; surah++) {
      if (_stopQueueFor.contains(reciterId)) break;
      final entry = _entry(reciterId, surah);
      if (entry.state == SurahDownloadState.downloaded) {
        if (pin && !entry.pinned) entry.pinned = true;
        continue;
      }
      await downloadSurah(reciterId, surah, pin: pin);
    }
    _stopQueueFor.remove(reciterId);
    notifyListeners();
  }

  /// يوقف تنزيل قارئ: الجارية تُوقَف قابلة للاستئناف، ولا تبدأ سور جديدة.
  Future<void> pauseReciter(String reciterId) async {
    _stopQueueFor.add(reciterId);
    for (var surah = 1; surah <= 114; surah++) {
      if (_active.containsKey(_key(reciterId, surah))) {
        await pauseSurah(reciterId, surah);
      }
    }
  }

  /// هل يوجد تنزيل جارٍ لقارئ؟
  bool isDownloading(String reciterId) =>
      _active.keys.any((k) => k.startsWith('$reciterId/'));

  /// يثبّت سورة أو يفك تثبيتها. المثبّتة لا يحذفها سقف الكاش تلقائيًا؛
  /// الحذف اليدوي الصريح ما زال ممكنًا دائمًا.
  void setPinned(String reciterId, int surah, bool pinned) {
    _entry(reciterId, surah).pinned = pinned;
    notifyListeners();
  }

  /// يحذف سورة (كاملة أو جزئية) حذفًا يدويًا صريحًا، مثبّتة كانت أم لا.
  Future<void> deleteSurah(String reciterId, int surah) async {
    final p = profile(reciterId);
    final entry = _entry(reciterId, surah);
    await pauseSurah(reciterId, surah);
    if (entry.downloadedBytes > 0 ||
        entry.state == SurahDownloadState.downloaded) {
      await _port.delete(p.surahPath(surah));
    }
    entry.reset();
    notifyListeners();
  }

  /// يحذف كل سور قارئ المنزّلة/الجزئية.
  Future<void> deleteReciter(String reciterId) async {
    await pauseReciter(reciterId);
    _stopQueueFor.remove(reciterId);
    for (var surah = 1; surah <= 114; surah++) {
      await deleteSurah(reciterId, surah);
    }
  }

  /// يحذف كل ما نزّله المستخدم لكل القراء.
  Future<void> deleteAll() async {
    for (final p in profiles) {
      await deleteReciter(p.id);
    }
  }

  /// يفرض سقف الكاش: يخلي الأقدم استخدامًا من غير المثبّت حتى يناسب
  /// المجموع السقف، والمثبّت لا يُمس ولو تجاوز وحده السقف (اختيار
  /// صريح من المستخدم). يُستدعى تلقائيًا بعد كل تنزيل مكتمل.
  ///
  /// يعيد مفاتيح ما أُخلي (`reciterId/surah`) للعرض/الاختبار.
  List<String> enforceCacheCap() {
    final files = <CachedAudio>[];
    final byPath = <String, _Entry>{};
    for (final entry in _entries.values) {
      if (entry.downloadedBytes <= 0) continue;
      if (entry.state == SurahDownloadState.downloading) continue;
      final key = _key(entry.reciterId, entry.surah);
      byPath[key] = entry;
      files.add(
        CachedAudio(
          path: key,
          bytes: entry.downloadedBytes,
          lastUsed: entry.lastUsed ?? DateTime.fromMillisecondsSinceEpoch(0),
          pinned: entry.pinned,
        ),
      );
    }
    final evict = planEviction(files, budgetBytes: _cacheBudgetBytes);
    for (final key in evict) {
      final entry = byPath[key]!;
      // إخلاء تلقائي: حذف الملف عبر المنفذ دون انتظار، وتصفير الحالة.
      unawaited(_port.delete(profile(entry.reciterId).surahPath(entry.surah)));
      entry.reset();
    }
    if (evict.isNotEmpty) notifyListeners();
    return evict;
  }

  /// تسلسل الحالة لحفظها محليًا (يربطه المنسق بالتخزين).
  List<Map<String, Object?>> toJson() => [
    for (final e in _entries.values)
      if (e.downloadedBytes > 0 || e.pinned) e.snapshot().toJson(),
  ];

  /// استعادة حالة محفوظة؛ الجاري عند الحفظ يعود متوقفًا للاستئناف.
  /// عنصر تالف/خارج الحدود يُتخطى وحده ولا يرمي في منتصف القائمة
  /// تاركًا تطبيقًا جزئيًا صامتًا بلا إشعار.
  /// يرجع عدد العناصر المطبقة فعلًا (المجهول/التالف يُتخطى ولا
  /// يُحسب مستعادًا في تقارير النسخة الاحتياطية).
  int restore(List<Map<String, Object?>> json) {
    var applied = 0;
    for (final item in json.take(114 * 16)) {
      final SurahDownload saved;
      try {
        saved = SurahDownload.fromJson(item);
      } catch (_) {
        continue;
      }
      if (!_profiles.containsKey(saved.reciterId)) continue;
      if (saved.surah < 1 ||
          saved.surah > 114 ||
          saved.downloadedBytes < 0 ||
          saved.totalBytes < 0 ||
          saved.downloadedBytes > 2 * 1024 * 1024 * 1024 ||
          saved.totalBytes > 2 * 1024 * 1024 * 1024 ||
          saved.attempts < 0 ||
          saved.attempts > 10000) {
        continue;
      }
      final entry = _entry(saved.reciterId, saved.surah);
      entry
        ..state = saved.state
        ..downloadedBytes = saved.downloadedBytes
        ..totalBytes = saved.totalBytes
        ..pinned = saved.pinned
        ..attempts = saved.attempts
        ..lastUsed = saved.lastUsed;
      applied++;
    }
    notifyListeners();
    return applied;
  }

  @override
  void dispose() {
    for (final sub in _active.values) {
      unawaited(sub.cancel());
    }
    _active.clear();
    super.dispose();
  }
}

/// حالة داخلية قابلة للتعديل؛ تُعرَض خارجيًا كلقطات [SurahDownload].
class _Entry {
  _Entry({
    required this.reciterId,
    required this.surah,
    required this.totalBytes,
  });

  final String reciterId;
  final int surah;
  SurahDownloadState state = SurahDownloadState.notDownloaded;
  int downloadedBytes = 0;
  int totalBytes;
  bool pinned = false;
  int attempts = 0;
  DateTime? lastUsed;
  String? errorMessage;

  SurahDownload snapshot() => SurahDownload(
    reciterId: reciterId,
    surah: surah,
    state: state,
    downloadedBytes: downloadedBytes,
    totalBytes: totalBytes,
    pinned: pinned,
    attempts: attempts,
    lastUsed: lastUsed,
    errorMessage: errorMessage,
  );

  void reset() {
    state = SurahDownloadState.notDownloaded;
    downloadedBytes = 0;
    pinned = false;
    errorMessage = null;
    lastUsed = null;
  }
}
