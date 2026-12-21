/// طبقة الإعدادات والخصوصية والنسخ الاحتياطي لتطبيق «إصغاء» (المنطق).
///
/// ما هنا:
/// - [AppSettings]: خط المصحف (حجم/تباعد أسطر/تباعد آيات)، سقف كاش
///   التنزيلات، طريقة حساب المواقيت ومذهب العصر — محفوظة محليًا.
///   إعدادات الإشعارات نفسها تبقى في `notifications.dart`
///   ([NotificationSettings] وبطاقتها) ولا تُكرَّر هنا.
/// - إدارة كاش التنزيلات فوق [ReciterDownloadManager] القائم: حساب
///   المستخدم/المثبّت، مسح غير المثبّت، وفرض سقف مختار فورًا.
/// - سجلّ البيانات المحلية [kLocalDataRegistry]: كل مفاتيح
///   SharedPreferences المعروفة في التطبيق، لعرض الخصوصية والنسخ
///   الاحتياطي والحذف الشامل من مصدر واحد.
/// - نسخ احتياطي مشفّر قياسيًا (صيغة v2: Argon2id لاشتقاق مفتاح
///   من كلمة مرور + XChaCha20-Poly1305 AEAD عبر حزمة `cryptography`،
///   بلا أي تشفير منزلي) بقائمة سماح صريحة وتحقق إصدار. صيغة v1
///   القديمة الصريحة (JSON + CRC32) للاستيراد فقط كمسار ترحيل مع
///   تحذير، ولا تُكتب أبدًا من جديد. توثيق الصيغة:
///   `docs/encrypted-backup-format.md`.
/// - حذف كل البيانات المحلية مع تقرير صادق بما نجح وما فشل.
///
/// حدود وربط (على المنسّق في main.dart):
/// - سقف الكاش المحفوظ هنا يجب أن يُمرَّر عند إنشاء
///   [ReciterDownloadManager] (`cacheBudgetBytes`)؛ مدير قائم لا يقبل
///   تغيير سقفه، لذلك [enforceCacheCapBytes] يفرض السقف الجديد فورًا
///   على الموجود، والتنزيلات التالية تخضع لسقف المدير حتى يُعاد إنشاؤه.
/// - بعد الاستعادة أو الحذف الشامل يجب إعادة تحميل أي حالة في الذاكرة
///   (مثل `LocalStateController.instance`) وإعادة جدولة الإشعارات؛
///   الصفحة تُعلم المنسّق عبر callbacks لهذا الغرض.
/// - النسخة الاحتياطية الجديدة مشفّرة دائمًا بكلمة مرور يختارها
///   المستخدم؛ نسيانها يعني تعذّر الاستعادة (لا استرجاع). لا تشمل
///   أبدًا عنوان/مفتاح خادم التجربة، ولا ملفات الصوت نفسها (تشمل
///   بيانات التنزيلات الوصفية فقط إن مُرّر المدير).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/painting.dart' show Color, TextStyle;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_migrations.dart'
    show
        kMigrationBackupKey,
        kSchemaMarkerKey,
        normalizeLegacyLocationValue,
        stampLegacyFamilyValue;
import 'safe_prefs.dart';
import 'trial_gate.dart';

import 'audio_library.dart';
import 'account_auth.dart' show AccountSessionStore;
import 'device_identity.dart';
import 'wird.dart' show WirdPlan;
import 'hifz_plan.dart' show HifzPlan;
import 'volunteers.dart' show VolunteersState;
import 'onboarding.dart' show OnboardingProfile;
import 'location.dart' show LocationChoice;
import 'family.dart' show FamilyState;
import 'kids.dart' show KidsState;
import 'plan_stats_sync.dart' show kPlanSyncMaxBytes;
import 'progress_sync.dart' show ProgressSyncState;
import 'focus_mode.dart' show FocusReadingSettings;
import 'mushaf_pages.dart' show quranFontFamily;
import 'notifications.dart';
import 'prayer_times.dart';
import 'progress_report_share.dart' show kProgressShareTempDirNames;
import 'reciters.dart';

// ---------------------------------------------------------------------------
// خط المصحف
// ---------------------------------------------------------------------------

/// إعدادات عرض نص المصحف: حجم الخط وتباعد الأسطر وتباعد الآيات.
///
/// الافتراضي يطابق عرض صفحات المصحف الحالي في `mushaf_pages.dart`
/// (حجم 26 وارتفاع سطر 1.95 بخط Amiri Quran) حتى لا يتغير شكل
/// التطبيق قبل أن يلمس المستخدم أي إعداد.
class MushafTextSettings {
  MushafTextSettings({
    this.fontSize = defaultFontSize,
    this.lineHeight = defaultLineHeight,
    this.ayahSpacing = defaultAyahSpacing,
  }) {
    if (fontSize < minFontSize || fontSize > maxFontSize) {
      throw ArgumentError.value(
        fontSize,
        'fontSize',
        'يجب أن يكون $minFontSize..$maxFontSize',
      );
    }
    if (lineHeight < minLineHeight || lineHeight > maxLineHeight) {
      throw ArgumentError.value(
        lineHeight,
        'lineHeight',
        'يجب أن يكون $minLineHeight..$maxLineHeight',
      );
    }
    if (ayahSpacing < minAyahSpacing || ayahSpacing > maxAyahSpacing) {
      throw ArgumentError.value(
        ayahSpacing,
        'ayahSpacing',
        'يجب أن يكون $minAyahSpacing..$maxAyahSpacing',
      );
    }
  }

  static const double defaultFontSize = 26;
  static const double minFontSize = 18;
  static const double maxFontSize = 44;

  /// مضاعف ارتفاع السطر (TextStyle.height).
  static const double defaultLineHeight = 1.95;
  static const double minLineHeight = 1.4;
  static const double maxLineHeight = 2.6;

  /// فراغ عمودي بالبكسل المنطقي بين آية والتي تليها في العرض القائمي.
  static const double defaultAyahSpacing = 8;
  static const double minAyahSpacing = 0;
  static const double maxAyahSpacing = 32;

  final double fontSize;
  final double lineHeight;
  final double ayahSpacing;

  /// نمط نص الآية جاهزًا للتطبيق على أي Text يعرض آيات.
  TextStyle ayahTextStyle({Color? color}) => TextStyle(
    fontFamily: quranFontFamily,
    fontSize: fontSize,
    height: lineHeight,
    color: color,
  );

  MushafTextSettings copyWith({
    double? fontSize,
    double? lineHeight,
    double? ayahSpacing,
  }) => MushafTextSettings(
    fontSize: fontSize ?? this.fontSize,
    lineHeight: lineHeight ?? this.lineHeight,
    ayahSpacing: ayahSpacing ?? this.ayahSpacing,
  );

  Map<String, dynamic> toJson() => {
    'fontSize': fontSize,
    'lineHeight': lineHeight,
    'ayahSpacing': ayahSpacing,
  };

  /// قراءة متسامحة: قيمة تالفة ترجع لافتراضيها، وخارج النطاق تُقصّ
  /// لحدّه، فلا تعيق بيانات قديمة فتح المصحف.
  static MushafTextSettings fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return MushafTextSettings();
    double read(String key, double fallback, double min, double max) {
      final value = json[key];
      if (value is! num || value.isNaN || value.isInfinite) return fallback;
      return value.toDouble().clamp(min, max).toDouble();
    }

    return MushafTextSettings(
      fontSize: read('fontSize', defaultFontSize, minFontSize, maxFontSize),
      lineHeight: read(
        'lineHeight',
        defaultLineHeight,
        minLineHeight,
        maxLineHeight,
      ),
      ayahSpacing: read(
        'ayahSpacing',
        defaultAyahSpacing,
        minAyahSpacing,
        maxAyahSpacing,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MushafTextSettings &&
      other.fontSize == fontSize &&
      other.lineHeight == lineHeight &&
      other.ayahSpacing == ayahSpacing;

  @override
  int get hashCode => Object.hash(fontSize, lineHeight, ayahSpacing);
}

// ---------------------------------------------------------------------------
// إعدادات التطبيق العامة
// ---------------------------------------------------------------------------

/// إعدادات «إصغاء» العامة المحفوظة محليًا في مفتاح واحد.
///
/// طريقة الحساب ومذهب العصر لم يكن لهما مخزن قبل هذه الطبقة (كانا
/// افتراضيين ثابتين في main)؛ حفظهما هنا والمنسّق يبني
/// [PrayerCalculator] بهما ويعيد جدولة الإشعارات عند تغيرهما.
class AppSettings {
  AppSettings({
    MushafTextSettings? mushafText,
    FocusReadingSettings? focusReading,
    this.cacheCapBytes = AudioBudget.defaultCacheBytes,
    this.calculationMethod = CalculationMethod.egyptian,
    this.asrMadhab = AsrMadhab.shafi,
  }) : mushafText = mushafText ?? MushafTextSettings(),
       focusReading = focusReading ?? FocusReadingSettings() {
    if (cacheCapBytes < minCacheCapBytes || cacheCapBytes > maxCacheCapBytes) {
      throw ArgumentError.value(
        cacheCapBytes,
        'cacheCapBytes',
        'يجب أن يكون بين ${formatBytes(minCacheCapBytes)} '
            'و${formatBytes(maxCacheCapBytes)}',
      );
    }
  }

  static const int minCacheCapBytes = 10 * 1024 * 1024;
  static const int maxCacheCapBytes = 4 * 1024 * 1024 * 1024;

  /// خيارات سقف الكاش المعروضة للمستخدم (بايت).
  static const List<int> cacheCapOptions = [
    50 * 1024 * 1024,
    100 * 1024 * 1024,
    AudioBudget.defaultCacheBytes,
    500 * 1024 * 1024,
    1024 * 1024 * 1024,
  ];

  final MushafTextSettings mushafText;

  /// خط وضع تركيز القراءة بملء الشاشة (`focus_mode.dart`)؛ محفوظ
  /// هنا فيدخل النسخة الاحتياطية والحذف الشامل مع بقية الإعدادات.
  final FocusReadingSettings focusReading;

  /// سقف كاش الصوت: يُفرض على غير المثبّت؛ المثبّت لا يُحذف تلقائيًا
  /// ولو تجاوز وحده السقف (اختيار صريح من المستخدم، انظر
  /// `audio_library.dart` و[ReciterDownloadManager.enforceCacheCap]).
  final int cacheCapBytes;

  final CalculationMethod calculationMethod;
  final AsrMadhab asrMadhab;

  AppSettings copyWith({
    MushafTextSettings? mushafText,
    FocusReadingSettings? focusReading,
    int? cacheCapBytes,
    CalculationMethod? calculationMethod,
    AsrMadhab? asrMadhab,
  }) => AppSettings(
    mushafText: mushafText ?? this.mushafText,
    focusReading: focusReading ?? this.focusReading,
    cacheCapBytes: cacheCapBytes ?? this.cacheCapBytes,
    calculationMethod: calculationMethod ?? this.calculationMethod,
    asrMadhab: asrMadhab ?? this.asrMadhab,
  );

  Map<String, dynamic> toJson() => {
    'v': 1,
    'mushafText': mushafText.toJson(),
    'focusReading': focusReading.toJson(),
    'cacheCapBytes': cacheCapBytes,
    'calculationMethod': calculationMethod.name,
    'asrMadhab': asrMadhab.name,
  };

  /// قراءة متسامحة بنفس مبدأ بقية مخازن التطبيق.
  static AppSettings fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return AppSettings();
    final cap = json['cacheCapBytes'];
    return AppSettings(
      mushafText: MushafTextSettings.fromJson(json['mushafText']),
      // إعدادات قديمة بلا خط تركيز: افتراضي أكبر من خط المصحف.
      focusReading: FocusReadingSettings.fromJson(json['focusReading']),
      cacheCapBytes:
          cap is int && cap >= minCacheCapBytes && cap <= maxCacheCapBytes
          ? cap
          : AudioBudget.defaultCacheBytes,
      calculationMethod: CalculationMethod.values.firstWhere(
        (m) => m.name == json['calculationMethod'],
        orElse: () => CalculationMethod.egyptian,
      ),
      asrMadhab: AsrMadhab.values.firstWhere(
        (m) => m.name == json['asrMadhab'],
        orElse: () => AsrMadhab.shafi,
      ),
    );
  }

  String encode() => jsonEncode(toJson());

  static AppSettings decode(String? raw) {
    if (raw == null || raw.isEmpty) return AppSettings();
    try {
      return fromJson(jsonDecode(raw));
    } catch (_) {
      return AppSettings();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is AppSettings &&
      other.mushafText == mushafText &&
      other.focusReading == focusReading &&
      other.cacheCapBytes == cacheCapBytes &&
      other.calculationMethod == calculationMethod &&
      other.asrMadhab == asrMadhab;

  @override
  int get hashCode => Object.hash(
    mushafText,
    focusReading,
    cacheCapBytes,
    calculationMethod,
    asrMadhab,
  );
}

/// حفظ [AppSettings] محليًا.
abstract interface class SettingsStore {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

class SharedPrefsSettingsStore implements SettingsStore {
  const SharedPrefsSettingsStore();

  static const String key = 'isghaa.settings.v1';

  @override
  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AppSettings.decode(safePrefsString(prefs, key));
  }

  @override
  Future<void> save(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    // نتيجة false تعني أن القيمة لم تصل القرص: رميها يجعل
    // المتحكم يتراجع في الذاكرة والواجهة تعلن الفشل، بدل
    // ادعاء حفظ يختفي عند إغلاق التطبيق.
    if (!await prefs.setString(key, settings.encode())) {
      throw StateError('settings save failed');
    }
  }
}

/// مخزن ذاكرة للاختبارات والمعاينة.
class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([AppSettings? initial])
    : _settings = initial ?? AppSettings();

  AppSettings _settings;
  int saveCount = 0;

  AppSettings get current => _settings;

  @override
  Future<AppSettings> load() async => AppSettings.decode(_settings.encode());

  @override
  Future<void> save(AppSettings settings) async {
    saveCount++;
    _settings = AppSettings.decode(settings.encode());
  }
}

/// حامل إعدادات التطبيق: يحمّل مرة، وكل تحديث يُحفظ ويُعلَن فورًا
/// حتى تعيد الشاشات (المصحف/المواقيت) بناء نفسها بالإعداد الجديد.
class SettingsController extends ChangeNotifier {
  SettingsController({SettingsStore? store})
    : _store = store ?? const SharedPrefsSettingsStore();

  final SettingsStore _store;
  AppSettings _settings = AppSettings();
  bool _loaded = false;

  /// تحميل جارٍ يُشارَك بين النداءات المتزامنة، وعدّاد جيل يمنع
  /// تحميلًا/إعادة قراءة بدأت قبل تحديث من دهس قيمة التحديث
  /// الأحدث عند اكتمالها متأخرة.
  Future<AppSettings>? _loading;
  int _generation = 0;

  /// حفظات متسلسلة بترتيب النداء: تحديثان سريعان (سلايدر ثم
  /// سقف كاش) لا تنتهي حفظتهما بترتيب معكوس فيبقى القرص على
  /// قيمة أقدم من الذاكرة.
  Future<void> _saveQueue = Future<void>.value();
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    // عملية غير متزامنة تكمل بعد إغلاق الصفحة المالكة لا ترمي.
    if (!_disposed) notifyListeners();
  }

  AppSettings get settings => _settings;
  bool get loaded => _loaded;

  Future<AppSettings> load() {
    if (_loaded) return Future.value(_settings);
    final loading = _loading;
    if (loading != null) return loading;
    final future = _readFromStore();
    _loading = future;
    future.then(
      (_) => _forgetLoad(future),
      onError: (_) => _forgetLoad(future),
    );
    return future;
  }

  void _forgetLoad(Future<AppSettings> future) {
    if (identical(_loading, future)) _loading = null;
  }

  Future<AppSettings> _readFromStore([int? generationAtStart]) async {
    final generation = generationAtStart ?? _generation;
    final read = await _store.load();
    // تحديث حدث أثناء القراءة أحدث منها؛ لا يدهسه اكتمالها.
    if (generation == _generation) {
      _settings = read;
      _loaded = true;
      _notify();
    }
    return _settings;
  }

  /// إعادة قراءة قسرية من المخزن (بعد استعادة نسخة أو حذف شامل).
  /// تنتظر الحفظات المدرجة أولًا حتى لا تقرأ قيمة قبل آخر تحديث،
  /// وتحديث يحدث أثناء قراءتها لا يُدهس باكتمالها.
  Future<AppSettings> reload() async {
    final generation = _generation;
    await _saveQueue;
    return _readFromStore(generation);
  }

  Future<void> update(AppSettings settings) {
    final previous = _settings;
    _generation++;
    _settings = settings;
    _loaded = true;
    _notify();
    final result = _saveQueue.then((_) => _store.save(settings));
    _saveQueue = result.then<void>((_) {}, onError: (_) {});
    return result.catchError((Object error) {
      // فشل الحفظ لا يترك الذاكرة تدّعي قيمة ليست على القرص؛
      // التراجع فقط إن لم يحدث تحديث أحدث بعد هذا.
      if (identical(_settings, settings)) {
        _settings = previous;
        _notify();
      }
      throw error;
    });
  }

  Future<void> updateMushafText(MushafTextSettings mushafText) =>
      update(_settings.copyWith(mushafText: mushafText));

  Future<void> updateFocusReading(FocusReadingSettings focusReading) =>
      update(_settings.copyWith(focusReading: focusReading));
}

// ---------------------------------------------------------------------------
// إدارة تنزيلات/كاش القراء
// ---------------------------------------------------------------------------

/// لقطة استخدام مساحة التنزيلات كما تُعرض في الإعدادات.
class CacheUsage {
  const CacheUsage({
    required this.pinnedBytes,
    required this.unpinnedBytes,
    required this.pinnedSurahs,
    required this.unpinnedSurahs,
    required this.downloadingSurahs,
    required this.clearableBytes,
    required this.clearableSurahs,
    required this.capBytes,
  });

  /// بايتات مثبّتة صراحة للاستخدام دون اتصال؛ لا يمسحها الكاش أبدًا.
  final int pinnedBytes;

  /// بايتات غير مثبّتة (كاش قابل للمسح/الإخلاء).
  final int unpinnedBytes;

  final int pinnedSurahs;
  final int unpinnedSurahs;

  /// سور جارٍ تنزيلها الآن (لا تُمسح أثناء التنزيل).
  final int downloadingSurahs;

  /// ما سيمسحه «مسح الكاش» فعلًا الآن: غير المثبّت عدا الجاري تنزيله.
  final int clearableBytes;
  final int clearableSurahs;

  final int capBytes;

  int get totalBytes => pinnedBytes + unpinnedBytes;

  /// نسبة المستخدم إلى السقف 0..1 للعرض (المثبّت قد يتجاوز السقف
  /// وحده باختيار المستخدم، فالنسبة تُقصّ عند 1).
  double get fractionOfCap =>
      capBytes <= 0 ? 0 : (totalBytes / capBytes).clamp(0, 1).toDouble();

  bool get overCap => totalBytes > capBytes;
}

/// حساب استخدام الكاش من حالة [ReciterDownloadManager] الحالية.
CacheUsage cacheUsageOf(
  ReciterDownloadManager manager, {
  required int capBytes,
}) {
  var pinnedBytes = 0;
  var unpinnedBytes = 0;
  var pinnedSurahs = 0;
  var unpinnedSurahs = 0;
  var downloading = 0;
  var clearableBytes = 0;
  var clearableSurahs = 0;
  for (final profile in manager.profiles) {
    for (final surah in manager.surahStates(profile.id)) {
      if (surah.state == SurahDownloadState.downloading) downloading++;
      if (surah.downloadedBytes <= 0) continue;
      if (surah.pinned) {
        pinnedBytes += surah.downloadedBytes;
        pinnedSurahs++;
      } else {
        unpinnedBytes += surah.downloadedBytes;
        unpinnedSurahs++;
        if (surah.state != SurahDownloadState.downloading) {
          clearableBytes += surah.downloadedBytes;
          clearableSurahs++;
        }
      }
    }
  }
  return CacheUsage(
    pinnedBytes: pinnedBytes,
    unpinnedBytes: unpinnedBytes,
    pinnedSurahs: pinnedSurahs,
    unpinnedSurahs: unpinnedSurahs,
    downloadingSurahs: downloading,
    clearableBytes: clearableBytes,
    clearableSurahs: clearableSurahs,
    capBytes: capBytes,
  );
}

/// نتيجة مسح/إخلاء كاش.
class CacheClearResult {
  const CacheClearResult({
    required this.freedBytes,
    required this.deletedSurahs,
    required this.skippedDownloading,
  });

  final int freedBytes;
  final int deletedSurahs;

  /// سور غير مثبّتة تُركت لأن تنزيلها جارٍ الآن.
  final int skippedDownloading;
}

/// مسح كل الكاش غير المثبّت (كاملًا وجزئيًا) مع إبقاء المثبّت كما هو.
///
/// الجاري تنزيله يُتخطى ويُبلَّغ عنه بدل إلغائه من تحت المستخدم.
Future<CacheClearResult> clearUnpinnedCache(
  ReciterDownloadManager manager,
) async {
  var freed = 0;
  var deleted = 0;
  var skipped = 0;
  for (final profile in manager.profiles) {
    for (final surah in manager.surahStates(profile.id)) {
      if (surah.pinned || surah.downloadedBytes <= 0) continue;
      if (surah.state == SurahDownloadState.downloading) {
        skipped++;
        continue;
      }
      freed += surah.downloadedBytes;
      deleted++;
      await manager.deleteSurah(profile.id, surah.surah);
    }
  }
  return CacheClearResult(
    freedBytes: freed,
    deletedSurahs: deleted,
    skippedDownloading: skipped,
  );
}

/// فرض سقف [capBytes] فورًا على الموجود: إخلاء الأقدم استخدامًا من
/// غير المثبّت حتى يناسب المجموع السقف (نفس [planEviction] التي
/// يستخدمها المدير)، والمثبّت لا يُمس ولو تجاوز وحده السقف.
///
/// هذا يكمّل سقف المدير الداخلي ولا يغيّره؛ انظر ملحوظة الربط أعلى
/// الملف عن تمرير السقف عند إنشاء المدير.
Future<CacheClearResult> enforceCacheCapBytes(
  ReciterDownloadManager manager,
  int capBytes,
) async {
  final files = <CachedAudio>[];
  final byKey = <String, SurahDownload>{};
  var skipped = 0;
  for (final profile in manager.profiles) {
    for (final surah in manager.surahStates(profile.id)) {
      if (surah.downloadedBytes <= 0) continue;
      if (surah.state == SurahDownloadState.downloading) {
        if (!surah.pinned) skipped++;
        continue;
      }
      final key = '${profile.id}/${surah.surah}';
      byKey[key] = surah;
      files.add(
        CachedAudio(
          path: key,
          bytes: surah.downloadedBytes,
          lastUsed: surah.lastUsed ?? DateTime.fromMillisecondsSinceEpoch(0),
          pinned: surah.pinned,
        ),
      );
    }
  }
  final evict = planEviction(files, budgetBytes: capBytes);
  var freed = 0;
  for (final key in evict) {
    final surah = byKey[key]!;
    freed += surah.downloadedBytes;
    await manager.deleteSurah(surah.reciterId, surah.surah);
  }
  return CacheClearResult(
    freedBytes: freed,
    deletedSurahs: evict.length,
    skippedDownloading: skipped,
  );
}

// ---------------------------------------------------------------------------
// سجلّ البيانات المحلية (خصوصية/نسخ/حذف من مصدر واحد)
// ---------------------------------------------------------------------------

/// حساسية عنصر بيانات محلية.
enum LocalDataSensitivity {
  /// تقدم/إعدادات عادية؛ تدخل النسخة الاحتياطية.
  normal,

  /// شخصية أكثر (موقع، عائلة، أطفال)؛ تدخل النسخة مع تنبيه واضح.
  personal,

  /// سرّ (مفتاح خادم التجربة وعنوانه)؛ لا يدخل النسخة أبدًا.
  secret,
}

/// نوع قيمة المفتاح في SharedPreferences كما يتوقعها مالكها.
enum LocalDataValueKind {
  jsonString,
  intValue,
  secretString,
  plainString,
  stringList,
}

/// مفتاح مفضلة أقسام درج «المجمع» (قائمة معرفات أقسام، StringList).
const String kDrawerFavoritesKey = 'isghaa.drawer_favorites.v1';

/// معرفات أقسام الدرج المعروفة التي يجوز أن تكون مفضلة، بما فيها
/// قسم خادم التجربة (يظهر في بناء debug/التجربة فقط، لكن مفضلة
/// حُفظت هناك لا تُفقد عند النسخ أو الاستعادة على بناء عادي؛
/// الدرج نفسه يرشّح ما لا يعرضه). هذه القائمة مرآة
/// `AppStrings.drawerSectionsFor(includeDev: true)` في i18n.dart،
/// واختبار في drawer_search_favorites_test.dart يفرض تطابقهما
/// حتى لا يضاف قسم جديد وينسى هنا فيُرفض من النسخ صامتًا.
const Set<String> kDrawerFavoriteSectionIds = {
  'unifiedSearch',
  'tafsir',
  'translation',
  'riwayat',
  'tajweed',
  'hadith',
  'knowledge',
  'exams',
  'localPlayer',
  'hijri',
  'zakat',
  'stats',
  'kids',
  'family',
  'circles',
  'volunteers',
  'contentPacks',
  'settings',
  'devSettings',
  'about',
};

/// القيم المعروفة لكل مفتاح stringList. أي مفتاح stringList جديد
/// بلا قائمة هنا يُرفض مغلقًا استيرادًا ويُستبعد تصديرًا حتى
/// تُضاف قيمه المعروفة، كقاعدة plainString نفسها.
const Map<String, Set<String>> _knownStringListValues = {
  kDrawerFavoritesKey: kDrawerFavoriteSectionIds,
};

/// تنقية قيمة stringList محلية على الجهاز: المعروف فقط، بلا
/// تكرار، مرتبًا. معرف قسم أزيل من الدرج أو عنصر تالف النوع أو
/// مفرط الطول يُسقط وحده ولا يُفقد بقية مفضلة المستخدم، ونوع
/// خاطئ كليًا (نص مكان قائمة) يعني لا قيمة. هذه قراءة الجهاز
/// المتسامحة؛ استيراد نسخة خارجية أصرّم (انظر
/// [_strictKnownStringList] في خدمة النسخ).
List<String>? _sanitizedKnownStringList(String key, Object? value) {
  final allowed = _knownStringListValues[key];
  if (allowed == null || value is! List) return null;
  final maxLength = allowed.fold(0, (m, id) => id.length > m ? id.length : m);
  final kept = <String>{
    for (final element in value)
      if (element is String &&
          element.length <= maxLength &&
          allowed.contains(element))
        element,
  };
  return kept.toList()..sort();
}

/// مفضلة الدرج من قيمة محفوظة أيًا كان شكلها: قائمة معرفات
/// معروفة مرتبة، وفارغة عند غياب القيمة أو تلف نوعها، فلا ينهار
/// الدرج ولا تُفقد المفضلة السليمة بسبب عنصر غريب واحد.
List<String> sanitizedDrawerFavorites(Object? value) =>
    _sanitizedKnownStringList(kDrawerFavoritesKey, value) ?? const [];

/// عنصر واحد معروف من البيانات المحلية.
class LocalDataItem {
  const LocalDataItem({
    required this.key,
    required this.titleArabic,
    required this.descriptionArabic,
    required this.titleEnglish,
    required this.descriptionEnglish,
    required this.titleIndonesian,
    required this.descriptionIndonesian,
    required this.sensitivity,
    required this.valueKind,
    this.backupEligible,
  });

  final String key;
  final String titleArabic;
  final String descriptionArabic;
  final String titleEnglish;
  final String descriptionEnglish;
  final String titleIndonesian;
  final String descriptionIndonesian;

  String titleFor({required bool english}) =>
      english ? titleEnglish : titleArabic;

  String descriptionFor({required bool english}) =>
      english ? descriptionEnglish : descriptionArabic;

  /// By UI language code ('ar'/'en'/'id').
  String titleForCode(String code) => switch (code) {
    'en' => titleEnglish,
    'id' => titleIndonesian,
    _ => titleArabic,
  };

  String descriptionForCode(String code) => switch (code) {
    'en' => descriptionEnglish,
    'id' => descriptionIndonesian,
    _ => descriptionArabic,
  };
  final LocalDataSensitivity sensitivity;
  final LocalDataValueKind valueKind;

  /// استثناء صريح من دخول النسخة الاحتياطية لعنصر غير سرّي
  /// (علامة مخطط البيانات وخانة نسخة ما قبل الترقية: إدخالهما
  /// كان يسمح لنسخة مصنوعة بخفض العلامة أو إعادة إحياء حالة
  /// قديمة). null = القاعدة العامة من [sensitivity].
  final bool? backupEligible;

  /// هل يجوز أن يدخل النسخة الاحتياطية؟ الأسرار لا، أبدًا،
  /// ولا ما استُثني صراحة بـ[backupEligible].
  bool get inBackup =>
      backupEligible ?? sensitivity != LocalDataSensitivity.secret;
}

/// كل مفاتيح SharedPreferences التي يكتبها التطبيق حاليًا، مجرودة من
/// ملفاتها المالكة (local_store/family/kids/quiz/tajweed/notifications/
/// location/hijri_page/dev_endpoint/volunteers وخطط الورد والحفظ في main).
///
/// أي مفتاح جديد يجب أن يُضاف هنا وإلا ظهر في الجرد كمجهول ولم يدخل
/// النسخة الاحتياطية (قائمة سماح، لا قائمة منع).
const List<LocalDataItem> kLocalDataRegistry = [
  LocalDataItem(
    key: SharedPrefsSettingsStore.key,
    titleArabic: 'إعدادات التطبيق',
    descriptionArabic: 'خط المصحف وخط وضع تركيز القراءة وسقف الكاش وطريقة حساب المواقيت ومذهب العصر.',
    titleEnglish: 'App settings',
    descriptionEnglish: 'Mushaf font, focus-reading font, cache cap, prayer calculation method, and Asr madhab.',
    titleIndonesian: 'Pengaturan aplikasi',
    descriptionIndonesian: 'Huruf mushaf, huruf membaca fokus, batas tembolok, metode perhitungan waktu salat, dan mazhab Asar.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.local_state.v1',
    titleArabic: 'تقدم القراءة والحفظ',
    descriptionArabic: 'آخر موضع قراءة والعلامات والآيات المعلّمة محفوظة.',
    titleEnglish: 'Reading & memorization progress',
    descriptionEnglish:
        'Last reading position, bookmarks, and ayahs marked memorized.',
    titleIndonesian: 'Kemajuan membaca & hafalan',
    descriptionIndonesian:
        'Posisi membaca terakhir, penanda, dan ayat yang ditandai sudah hafal.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.progress_sync.v1',
    titleArabic: 'حالة مزامنة التقدم',
    descriptionArabic: 'ربط حساب المزامنة الاختيارية وقواعد دمج التقدم وخطة الحفظ المنقّاة وإحصاءات النشاط اليومية ووقت آخر مزامنة، بلا كلمات مرور أو توكنات أو إشارات ذكاء اصطناعي.',
    titleEnglish: 'Progress sync state',
    descriptionEnglish: 'Optional sync account binding, merge bases for progress, the stripped memorization plan, and daily activity statistics, and last sync time, with no passwords, tokens, or AI signals.',
    titleIndonesian: 'Status sinkronisasi kemajuan',
    descriptionIndonesian: 'Ikatan akun sinkronisasi opsional, basis penggabungan kemajuan, rencana hafalan yang dibersihkan, dan statistik aktivitas harian, serta waktu sinkronisasi terakhir, tanpa kata sandi, token, atau sinyal AI.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa_wird_plan',
    titleArabic: 'خطة الورد',
    descriptionArabic: 'خطة الختمة وتقدم أيامها.',
    titleEnglish: 'Wird plan',
    descriptionEnglish: 'Khatma plan and its daily progress.',
    titleIndonesian: 'Rencana wirid',
    descriptionIndonesian: 'Rencana khataman dan kemajuan hariannya.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa_hifz_plan',
    titleArabic: 'خطة الحفظ والمراجعة',
    descriptionArabic: 'السبق والسبقي والمنزل وجدول المراجعة المتباعدة وحالة التكييف الرحيم وأيام الراحة وإشارات نتائج تسميع الذكاء الاصطناعي المؤكدة (النتيجة ورقم طلب التحليل، لمنع احتسابها مرتين).',
    titleEnglish: 'Memorization & review plan',
    descriptionEnglish: 'Sabaq, sabqi, manzil, the spaced-review schedule, gentle adaptation state, rest days, and confirmed AI tasmee result signals (outcome and analysis job id, to avoid counting a result twice).',
    titleIndonesian: 'Rencana hafalan & ulangan',
    descriptionIndonesian: 'Sabaq, sabqi, manzil, jadwal ulangan berkala, keadaan adaptasi lembut, hari istirahat, dan sinyal hasil setoran AI terkonfirmasi (hasil dan id pekerjaan analisis, untuk menghindari penghitungan hasil dua kali).',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.notification_settings.v1',
    titleArabic: 'إعدادات الإشعارات',
    descriptionArabic: 'تشغيل/إيقاف كل صلاة ووقت تذكير الورد والتذكيرات الهادئة وساعات هدوئها وعدم الإزعاج داخل التطبيق (جدوله وكتمه أثناء التركيز).',
    titleEnglish: 'Notification settings',
    descriptionEnglish: 'On/off for each prayer, the daily wird reminder time, the gentle smart reminders with their quiet hours, and in-app do not disturb (its schedule and muting during focus mode).',
    titleIndonesian: 'Pengaturan notifikasi',
    descriptionIndonesian: 'Nyala/mati untuk setiap salat, waktu pengingat wirid harian, pengingat cerdas lembut dengan jam tenangnya, dan jangan ganggu dalam aplikasi (jadwalnya dan pembisuan selama mode fokus).',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.smart_reminder_ledger.v1',
    titleArabic: 'سجلّ التذكيرات الهادئة',
    descriptionArabic: 'أسباب التذكيرات الذكية المجدولة وأوقاتها، لمنع تكرار السبب نفسه وحساب سقف اليوم.',
    titleEnglish: 'Gentle reminder ledger',
    descriptionEnglish: 'Smart-reminder reasons and their scheduled times, to avoid repeats and enforce the daily cap.',
    titleIndonesian: 'Catatan pengingat lembut',
    descriptionIndonesian: 'Alasan pengingat cerdas dan waktu terjadwalnya, untuk menghindari pengulangan dan menegakkan batas harian.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.location_choice.v1',
    titleArabic: 'الموقع المختار',
    descriptionArabic: 'إحداثيات مقربة (~100 متر) أو مدينة مختارة، لمواقيت الصلاة والقبلة فقط.',
    titleEnglish: 'Chosen location',
    descriptionEnglish: 'Approximate coordinates (~100 m) or a chosen city, for prayer times and qibla only.',
    titleIndonesian: 'Lokasi pilihan',
    descriptionIndonesian: 'Koordinat perkiraan (~100 m) atau kota pilihan, hanya untuk waktu salat dan kiblat.',
    sensitivity: LocalDataSensitivity.personal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.hijri.offset_days.v1',
    titleArabic: 'تصحيح التاريخ الهجري',
    descriptionArabic: 'إزاحة ±يوم لاختلاف رؤية الهلال.',
    titleEnglish: 'Hijri date correction',
    descriptionEnglish: 'A ±1 day offset for moon-sighting differences.',
    titleIndonesian: 'Koreksi tanggal Hijriah',
    descriptionIndonesian: 'Geseran ±1 hari untuk perbedaan rukyat.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.intValue,
  ),
  LocalDataItem(
    key: 'isghaa.family.v1',
    titleArabic: 'العائلة المحلية',
    descriptionArabic: 'أفراد العائلة وتقدم كل فرد على هذا الجهاز.',
    titleEnglish: 'Local family',
    descriptionEnglish:
        'Family members and each member\'s progress on this device.',
    titleIndonesian: 'Keluarga lokal',
    descriptionIndonesian:
        'Anggota keluarga dan kemajuan setiap anggota di perangkat ini.',
    sensitivity: LocalDataSensitivity.personal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.kids.v1',
    titleArabic: 'وضع الأطفال',
    descriptionArabic:
        'ملف الطفل وقفل الوالدين (بصمة الرقم السري مملّحة، لا الرقم نفسه).',
    titleEnglish: 'Kids mode',
    descriptionEnglish: 'Child profile and parent lock (a salted PIN fingerprint, not the PIN itself).',
    titleIndonesian: 'Mode anak',
    descriptionIndonesian: 'Profil anak dan kunci orang tua (sidik jari PIN bergaram, bukan PIN itu sendiri).',
    sensitivity: LocalDataSensitivity.personal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.quiz_history.v1',
    titleArabic: 'نتائج الاختبارات',
    descriptionArabic: 'سجل نتائج اختبارات الحفظ والمتشابهات.',
    titleEnglish: 'Quiz results',
    descriptionEnglish:
        'History of memorization and mutashabihat quiz results.',
    titleIndonesian: 'Hasil kuis',
    descriptionIndonesian: 'Riwayat hasil kuis hafalan dan mutasyabihat.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.tajweed_progress.v1',
    titleArabic: 'تقدم دروس التجويد',
    descriptionArabic: 'الدروس المكتملة ونتائج تدريباتها.',
    titleEnglish: 'Tajweed lesson progress',
    descriptionEnglish: 'Completed lessons and their exercise results.',
    titleIndonesian: 'Kemajuan pelajaran tajwid',
    descriptionIndonesian: 'Pelajaran yang selesai dan hasil latihannya.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.adhkar_progress.v1',
    titleArabic: 'موضع عدّادات الأذكار اليوم',
    descriptionArabic: 'الفئة المختارة وموضع عدّاد كل فئة أذكار بدأتها اليوم، لاستئناف التسبيح بعد إغلاق التطبيق؛ يبدأ عدًّا جديدًا في يوم جديد.',
    titleEnglish: "Today's adhkar counter positions",
    descriptionEnglish: 'The selected category and counter position of each adhkar category you started today, so counting resumes after the app closes; a new day starts fresh.',
    titleIndonesian: 'Posisi penghitung zikir hari ini',
    descriptionIndonesian: 'Kategori terpilih dan posisi penghitung tiap kategori zikir yang Anda mulai hari ini, agar hitungan berlanjut setelah aplikasi ditutup; hari baru mulai dari awal.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.error_stats.v1',
    titleArabic: 'إحصاءات ملحوظات التسميع',
    descriptionArabic: 'سجلّ ملحوظات التسميع الشخصي على هذا الجهاز: نوع كل ملحوظة وسورتها وآيتها وتاريخها ومصدرها (تحليل حقيقي لحفص أو علامة يدوية) وجلسات التحليل المسجلة، لإحصاءات التقدم وروابط دروس التجويد. لا يُرسل لأي خادم.',
    titleEnglish: 'Recitation note statistics',
    descriptionEnglish: 'Your personal recitation-note log on this device: each note\'s kind, surah, ayah, date, and source (real Hafs analysis or a manual mark), plus recorded analysis sessions, for progress statistics and tajweed lesson links. Never sent to any server.',
    titleIndonesian: 'Statistik catatan bacaan',
    descriptionIndonesian: 'Log catatan bacaan pribadi Anda di perangkat ini: jenis setiap catatan, surah, ayat, tanggal, dan sumbernya (analisis Hafs sebenarnya atau tanda manual), ditambah sesi analisis yang tercatat, untuk statistik kemajuan dan tautan pelajaran tajwid. Tidak pernah dikirim ke server mana pun.',
    sensitivity: LocalDataSensitivity.personal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.volunteers.v1',
    titleArabic: 'المعلمون المتطوعون والحجوزات',
    descriptionArabic:
        'سجلات جلسات المتطوعين وحجوزاتها المحلية على هذا الجهاز (لا بث بعد).',
    titleEnglish: 'Volunteer teachers & bookings',
    descriptionEnglish: 'Local volunteer-session records and bookings on this device (no live broadcast yet).',
    titleIndonesian: 'Guru sukarelawan & pemesanan',
    descriptionIndonesian: 'Catatan sesi sukarelawan lokal dan pemesanannya di perangkat ini (belum ada siaran langsung).',
    sensitivity: LocalDataSensitivity.personal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.language.v1',
    titleArabic: 'لغة الواجهة',
    descriptionArabic:
        'اختيار لغة واجهة التطبيق (العربية أو الإنجليزية أو الإندونيسية).',
    titleEnglish: 'Interface language',
    descriptionEnglish:
        'Your chosen app interface language (Arabic, English, or Indonesian).',
    titleIndonesian: 'Bahasa antarmuka',
    descriptionIndonesian: 'Bahasa antarmuka aplikasi pilihan Anda (Arab, Inggris, atau Indonesia).',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.plainString,
  ),
  LocalDataItem(
    key: 'isghaa.theme.v1',
    titleArabic: 'ثيم الواجهة',
    descriptionArabic:
        'اختيار ثيم التطبيق (فجر/ليل/ورق/تباين عالٍ/تباين عالٍ داكن).',
    titleEnglish: 'Interface theme',
    descriptionEnglish: 'Your chosen app theme (Dawn/Night/Paper/High contrast/Dark high contrast).',
    titleIndonesian: 'Tema antarmuka',
    descriptionIndonesian: 'Tema aplikasi pilihan Anda (Fajar/Malam/Kertas/Kontras tinggi/Kontras tinggi gelap).',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.plainString,
  ),
  LocalDataItem(
    key: kDrawerFavoritesKey,
    titleArabic: 'أقسام المجمع المفضلة',
    descriptionArabic:
        'معرفات أقسام درج المجمع التي علّمتها بالنجمة للوصول السريع.',
    titleEnglish: 'Favorite complex sections',
    descriptionEnglish:
        'IDs of the complex drawer sections you starred for quick access.',
    titleIndonesian: 'Bagian kompleks favorit',
    descriptionIndonesian:
        'ID bagian laci kompleks yang Anda beri bintang untuk akses cepat.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.stringList,
  ),
  LocalDataItem(
    key: 'isghaa.circles.v1',
    titleArabic: 'حلقات الحفظ المحلية',
    descriptionArabic: 'أسماء الحلقات وأعضاؤها وسجل إنجازهم على هذا الجهاز.',
    titleEnglish: 'Local memorization circles',
    descriptionEnglish:
        'Circle names, members, and their achievement log on this device.',
    titleIndonesian: 'Halaqah hafalan lokal',
    descriptionIndonesian:
        'Nama halaqah, anggota, dan log pencapaiannya di perangkat ini.',
    sensitivity: LocalDataSensitivity.personal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.stats_log.v1',
    titleArabic: 'سجل نشاط الإحصاءات',
    descriptionArabic: 'أحداث نشاط مؤرخة (جلسات وورد ومراجعات) لتقارير التقدم.',
    titleEnglish: 'Statistics activity log',
    descriptionEnglish:
        'Dated activity events (sessions, wird, reviews) for progress reports.',
    titleIndonesian: 'Log aktivitas statistik',
    descriptionIndonesian: 'Peristiwa aktivitas bertanggal (sesi, wirid, ulangan) untuk laporan kemajuan.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.onboarding.v1',
    titleArabic: 'ترحيب أول فتح',
    descriptionArabic:
        'علامة أن بطاقة الترحيب والإعداد الاختياري ظهرت وتم تخطيها أو إنهاؤها.',
    titleEnglish: 'First-open welcome',
    descriptionEnglish: 'Marker that the welcome and optional setup card was seen and skipped or finished.',
    titleIndonesian: 'Sambutan pembuka pertama',
    descriptionIndonesian: 'Penanda bahwa kartu sambutan dan pengaturan opsional telah dilihat dan dilewati atau diselesaikan.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.plainString,
  ),
  LocalDataItem(
    key: 'isghaa.onboarding_profile.v1',
    titleArabic: 'اختيارات الإعداد الأول',
    descriptionArabic: 'هدف الحفظ والمستوى والرواية الافتراضية والورد المختارة في الإعداد الاختياري.',
    titleEnglish: 'First-setup choices',
    descriptionEnglish: 'Memorization goal, level, default riwaya, and wird chosen in the optional setup.',
    titleIndonesian: 'Pilihan pengaturan pertama',
    descriptionIndonesian: 'Target hafalan, tingkat, riwayat bawaan, dan wirid yang dipilih dalam pengaturan opsional.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.tasmee_hiding.v1',
    titleArabic: 'طريقة إخفاء التسميع',
    descriptionArabic:
        'وضع الإخفاء التدريجي في التسميع اليدوي ومستوى إخفاء الكلمات.',
    titleEnglish: 'Tasmee hiding method',
    descriptionEnglish:
        'Gradual hiding mode in manual tasmee and the word-hiding level.',
    titleIndonesian: 'Metode menyembunyikan setoran',
    descriptionIndonesian: 'Mode penyembunyian bertahap dalam setoran manual dan tingkat penyembunyian kata.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.jsonString,
  ),
  LocalDataItem(
    key: 'isghaa.tasmee_session.v1',
    titleArabic: 'جلسة تسميع جارية قابلة للاستئناف',
    descriptionArabic: 'لقطة جلسة التسميع اليدوية الجارية على هذا الجهاز (رواية ونطاق وتقييم وكلمات مكشوفة وزمن) لاستئنافها بعد إغلاق التطبيق؛ تُمسح عند إنهاء الجلسة ولا تدخل النسخة الاحتياطية.',
    titleEnglish: 'In-progress tasmee session for resume',
    descriptionEnglish: 'Snapshot of the manual tasmee session in progress on this device (riwaya, range, marks, revealed words, elapsed) so it can resume after the app closes; cleared when the session finishes and never in backups.',
    titleIndonesian: 'Sesi setoran berjalan untuk dilanjutkan',
    descriptionIndonesian: 'Potret sesi setoran manual yang sedang berjalan di perangkat ini (riwayat, rentang, penilaian, kata terungkap, waktu) agar dapat dilanjutkan setelah aplikasi ditutup; dihapus saat sesi selesai dan tidak masuk cadangan.',
    sensitivity: LocalDataSensitivity.personal,
    valueKind: LocalDataValueKind.jsonString,
    backupEligible: false,
  ),
  LocalDataItem(
    key: 'isghaa.dev_endpoint.base_url.v1',
    titleArabic: 'عنوان خادم تجربة التحليل',
    descriptionArabic: 'عنوان خادم تحليل التجربة المؤقت الذي أدخلته بنفسك. سرّي: لا يدخل النسخة الاحتياطية.',
    titleEnglish: 'Trial analysis server address',
    descriptionEnglish: 'Address of the temporary trial analysis server you entered yourself. Secret: never in backups.',
    titleIndonesian: 'Alamat server analisis uji',
    descriptionIndonesian: 'Alamat server analisis uji sementara yang Anda masukkan sendiri. Rahasia: tidak pernah dalam cadangan.',
    sensitivity: LocalDataSensitivity.secret,
    valueKind: LocalDataValueKind.secretString,
  ),
  LocalDataItem(
    key: 'isghaa.dev_endpoint.api_key.v1',
    titleArabic: 'مفتاح خادم تجربة التحليل (قديم)',
    descriptionArabic: 'موضع قديم لمفتاح خادم التجربة في التفضيلات؛ يُرحَّل لمخزن المنصة الآمن ويُمسح من هنا. سرّي: لا يدخل النسخة الاحتياطية أبدًا.',
    titleEnglish: 'Trial analysis server key (legacy)',
    descriptionEnglish: 'Legacy preferences slot for the trial server key; migrated to platform secure storage and cleared from here. Secret: never in backups.',
    titleIndonesian: 'Kunci server analisis uji (lama)',
    descriptionIndonesian: 'Slot preferensi lama untuk kunci server uji; dipindahkan ke penyimpanan aman platform dan dihapus dari sini. Rahasia: tidak pernah dalam cadangan.',
    sensitivity: LocalDataSensitivity.secret,
    valueKind: LocalDataValueKind.secretString,
  ),
  LocalDataItem(
    key: kTrialEndpointApiKeyStorageKey,
    titleArabic: 'مفتاح خادم تجربة التحليل',
    descriptionArabic: 'مفتاح بوابة خادم تجربة التحليل المؤقت في مخزن المنصة الآمن. سرّي: لا يدخل النسخة الاحتياطية أبدًا ويُمسح مع حذف كل البيانات أو خارج بوابة التجربة.',
    titleEnglish: 'Trial analysis server key',
    descriptionEnglish: 'Gate key for the temporary trial analysis server, in platform secure storage. Secret: never in backups; wiped by delete-all or outside the trial gate.',
    titleIndonesian: 'Kunci server analisis uji',
    descriptionIndonesian: 'Kunci gerbang server analisis uji sementara, di penyimpanan aman platform. Rahasia: tidak pernah dalam cadangan; dihapus oleh hapus-semua atau di luar gerbang uji.',
    sensitivity: LocalDataSensitivity.secret,
    valueKind: LocalDataValueKind.secretString,
  ),
  LocalDataItem(
    key: kTrialDeviceIdentityStorageKey,
    titleArabic: 'هوية جهاز خادم التجربة',
    descriptionArabic: 'هوية جهاز مجهولة منفصلة لخادم تجربة التحليل في مخزن المنصة الآمن، لا تُقدَّم لخادم الإنتاج. سرّية: لا تدخل النسخة الاحتياطية أبدًا وتُمسح مع حذف كل البيانات.',
    titleEnglish: 'Trial server device identity',
    descriptionEnglish: 'Separate anonymous device identity for the trial analysis server, in platform secure storage; never presented to the production server. Secret: never in backups; wiped by delete-all.',
    titleIndonesian: 'Identitas perangkat server uji',
    descriptionIndonesian: 'Identitas perangkat anonim terpisah untuk server analisis uji, di penyimpanan aman platform; tidak pernah diberikan ke server produksi. Rahasia: tidak pernah dalam cadangan; dihapus oleh hapus-semua.',
    sensitivity: LocalDataSensitivity.secret,
    valueKind: LocalDataValueKind.secretString,
  ),
  LocalDataItem(
    key: 'isghaa.password_reset_pkce.v1',
    titleArabic: 'مُتحقق استعادة كلمة المرور',
    descriptionArabic: 'مُتحقق PKCE مؤقت في مخزن المنصة الآمن لاستعادة كلمة المرور. سرّي: لا يدخل النسخة الاحتياطية أبدًا ويُمسح بعد الاستخدام أو الانتهاء.',
    titleEnglish: 'Password-reset verifier',
    descriptionEnglish: 'Temporary PKCE verifier in platform secure storage for password recovery. Secret: never in backups, cleared after use or expiry.',
    titleIndonesian: 'Verifikator pemulihan kata sandi',
    descriptionIndonesian: 'Verifikator PKCE sementara di penyimpanan aman platform untuk pemulihan kata sandi. Rahasia: tidak pernah dalam cadangan, dihapus setelah dipakai atau kedaluwarsa.',
    sensitivity: LocalDataSensitivity.secret,
    valueKind: LocalDataValueKind.secretString,
  ),
  LocalDataItem(
    key: kSchemaMarkerKey,
    titleArabic: 'إصدار مخطط البيانات المحلية',
    descriptionArabic: 'رقم إصدار شكل البيانات المحفوظة على الجهاز، لترقيتها بأمان عند تحديث التطبيق. لا يدخل النسخة الاحتياطية ولا يُستعاد منها.',
    titleEnglish: 'Local data schema version',
    descriptionEnglish: 'Version number of the on-device data layout, used to upgrade it safely when the app updates. Never in backups and never restored from one.',
    titleIndonesian: 'Versi skema data lokal',
    descriptionIndonesian: 'Nomor versi tata letak data di perangkat, untuk meningkatkannya dengan aman saat aplikasi diperbarui. Tidak pernah dalam cadangan dan tidak dipulihkan darinya.',
    sensitivity: LocalDataSensitivity.normal,
    valueKind: LocalDataValueKind.intValue,
    backupEligible: false,
  ),
  LocalDataItem(
    key: kMigrationBackupKey,
    titleArabic: 'نسخة ما قبل ترقية البيانات',
    descriptionArabic: 'نسخة تلقائية من بياناتك المحلية تُحفظ على الجهاز قبل ترقية شكلها عند تحديث التطبيق، للتراجع الآمن إن فشلت الترقية. لا تدخل النسخة الاحتياطية ولا تغادر الجهاز.',
    titleEnglish: 'Pre-upgrade data copy',
    descriptionEnglish: 'An automatic on-device copy of your local data taken before its layout is upgraded when the app updates, for safe rollback if the upgrade fails. Never in backups and never leaves the device.',
    titleIndonesian: 'Salinan data sebelum peningkatan',
    descriptionIndonesian: 'Salinan otomatis data lokal Anda di perangkat yang diambil sebelum tata letaknya ditingkatkan saat aplikasi diperbarui, untuk pengembalian aman jika peningkatan gagal. Tidak pernah dalam cadangan dan tidak meninggalkan perangkat.',
    sensitivity: LocalDataSensitivity.personal,
    valueKind: LocalDataValueKind.jsonString,
    backupEligible: false,
  ),
  LocalDataItem(
    key: 'isghaa.pre_restore_safety.v1',
    titleArabic: 'نسخة أمان قبل الاسترجاع',
    descriptionArabic: 'نسخة تلقائية من بياناتك المحلية تُحفظ على الجهاز قبل أي استرجاع يدوي، للتراجع إن فشل الاسترجاع أو غيّرت رأيك بعده. لا تدخل النسخة الاحتياطية ولا تغادر الجهاز، ويمكن حذفها من صفحة الاسترجاع اليدوي.',
    titleEnglish: 'Pre-restore safety copy',
    descriptionEnglish: 'An automatic on-device copy of your local data taken before any manual restore, so you can undo if the restore fails or you change your mind afterwards. Never in backups and never leaves the device; you can delete it from the manual restore page.',
    titleIndonesian: 'Salinan pengaman sebelum pemulihan',
    descriptionIndonesian: 'Salinan otomatis data lokal Anda di perangkat yang diambil sebelum pemulihan manual apa pun, agar Anda dapat membatalkannya jika pemulihan gagal atau Anda berubah pikiran sesudahnya. Tidak pernah dalam cadangan dan tidak meninggalkan perangkat; Anda dapat menghapusnya dari halaman pemulihan manual.',
    sensitivity: LocalDataSensitivity.personal,
    valueKind: LocalDataValueKind.jsonString,
    backupEligible: false,
  ),
];

LocalDataItem? localDataItemForKey(String key) {
  for (final item in kLocalDataRegistry) {
    if (item.key == key) return item;
  }
  return null;
}

/// سطر في جرد الخصوصية: عنصر معروف وحالته الفعلية على الجهاز.
class LocalDataInventoryEntry {
  const LocalDataInventoryEntry({
    required this.item,
    required this.present,
    required this.approxBytes,
  });

  final LocalDataItem item;
  final bool present;

  /// حجم تقريبي للقيمة المحفوظة (بايتات UTF-8 للنصوص).
  final int approxBytes;
}

/// جرد ما هو محفوظ فعلًا الآن + مفاتيح `isghaa*` غير المعروفة للسجلّ
/// (تظهر للمنسّق ليضيفها، ولا تدخل النسخة الاحتياطية).
class LocalDataInventory {
  const LocalDataInventory({required this.entries, required this.unknownKeys});

  final List<LocalDataInventoryEntry> entries;
  final List<String> unknownKeys;

  int get presentCount => entries.where((e) => e.present).length;

  int get totalApproxBytes => entries.fold(0, (sum, e) => sum + e.approxBytes);
}

int _approxValueBytes(Object? value) => switch (value) {
  final String s => utf8.encode(s).length,
  final List<String> list => list.fold(
    0,
    (sum, s) => sum + utf8.encode(s).length,
  ),
  null => 0,
  _ => 8,
};

/// جرد الخصوصية المعروض. إدخالا خادم التجربة (السرّيان) يظهران
/// في بناء debug/التجربة فقط: في النسخة العادية لا وجود للخادم في
/// الواجهة أصلًا، وأي عنوان/مفتاح قديم على الجهاز يُمسح ذاتيًا من
/// مسار التسميع/المخزن ويبقى خارج النسخة الاحتياطية وداخل الحذف
/// الشامل عبر [kLocalDataRegistry] نفسه (لا يتغير هنا).
/// [includeDevSecrets] seam اختبارات لمحاكاة النسخة العادية؛
/// الإنتاج لا يمرّره.
LocalDataInventory inventoryLocalData(
  SharedPreferences prefs, {
  bool includeDevSecrets = kDevTunnelEnabled,
}) {
  final keys = prefs.getKeys();
  return LocalDataInventory(
    entries: [
      for (final item in kLocalDataRegistry)
        if (includeDevSecrets || !item.key.startsWith('isghaa.dev_endpoint.'))
          LocalDataInventoryEntry(
            item: item,
            present: keys.contains(item.key),
            // حجم السرّ نفسه معلومة لا تُعرض؛ صفر هنا مقصود.
            approxBytes: item.sensitivity == LocalDataSensitivity.secret
                ? 0
                : _approxValueBytes(prefs.get(item.key)),
          ),
    ],
    unknownKeys: [
      for (final key in keys)
        if (key.startsWith('isghaa') && localDataItemForKey(key) == null) key,
    ]..sort(),
  );
}

// ---------------------------------------------------------------------------
// النسخ الاحتياطي والاستعادة
// ---------------------------------------------------------------------------

/// صنف رفض النسخة، حتى تفرّق الواجهة بين طلب كلمة المرور وبقية الأخطاء
/// دون تحليل نص الرسالة.
enum BackupErrorKind {
  /// ملف تالف/غير صالح/محتوى غير مسموح.
  invalid,

  /// نسخة مشفّرة ولم تُمرَّر كلمة مرور بعد.
  needsPassword,

  /// كلمة مرور خاطئة أو ملف مشفّر تالف/معدَّل — لا يمكن التمييز
  /// بينهما عمدًا (فشل تحقق AEAD واحد)، ولا يُسرَّب أي تفصيل.
  wrongPasswordOrCorrupt,

  /// كلمة مرور التصدير أقصر من الحد الأدنى.
  weakPassword,

  /// إصدار/طريقة تشفير أحدث مما تعرفه هذه النسخة من التطبيق.
  unsupportedVersion,

  /// تعذّر حفظ نسخة الأمان قبل الاسترجاع؛ أُلغي قبل لمس أي شيء.
  safetyCopyFailed,

  /// فشل الاسترجاع في المنتصف وتم التراجع كاملًا من نسخة الأمان.
  restoreRolledBack,

  /// فشل الاسترجاع وفشل التراجع التلقائي؛ نسخة الأمان باقية
  /// للتراجع اليدوي.
  restoreRollbackFailed,
}

/// رفض نسخة احتياطية تالفة/غير صالحة، برسالة عربية للمستخدم.
/// لا يُكتب أي شيء في التخزين قبل نجاح التحقق كاملًا.
class BackupException implements Exception {
  const BackupException(
    this.messageArabic, [
    this.messageEnglish,
    this.kind = BackupErrorKind.invalid,
  ]);

  final String messageArabic;
  final String? messageEnglish;
  final BackupErrorKind kind;

  String messageFor({required bool english}) =>
      english ? (messageEnglish ?? messageArabic) : messageArabic;

  /// By UI language code. Indonesian is keyed by the exact Arabic
  /// source message in [kBackupMessagesIndonesian] (gettext-style,
  /// like the UI maps); interpolated messages (backup version, item
  /// title) are matched by their fixed Arabic frame and rebuilt
  /// with the Indonesian item title. A scan test fails if a throw
  /// site's Arabic message has no Indonesian entry.
  String messageForCode(String code) {
    if (code == 'en') return messageEnglish ?? messageArabic;
    if (code != 'id') return messageArabic;
    final direct = kBackupMessagesIndonesian[messageArabic];
    if (direct != null) return direct;
    final versionMatch = RegExp(r'إصدار النسخة (\d+)')
        .firstMatch(messageArabic);
    if (messageArabic.startsWith('هذه النسخة من إصدار أحدث') &&
        versionMatch != null) {
      return 'Cadangan ini dari versi aplikasi yang lebih baru '
          '(versi cadangan ${versionMatch.group(1)}); perbarui '
          'aplikasi terlebih dahulu. Tidak ada yang dipulihkan.';
    }
    for (final item in kLocalDataRegistry) {
      if (messageArabic == 'النسخة تالفة عند «${item.titleArabic}».') {
        return 'Cadangan rusak pada "${item.titleIndonesian}".';
      }
      if (messageArabic.startsWith('عنصر «${item.titleArabic}»')) {
        return 'Item "${item.titleIndonesian}" dari versi aplikasi '
            'yang lebih baru; perbarui aplikasi terlebih dahulu. '
            'Tidak ada yang dipulihkan.';
      }
    }
    return messageArabic;
  }

  @override
  String toString() => messageArabic;
}

/// Indonesian backup-error messages keyed by exact Arabic source.
/// Interpolated frames are handled in [BackupException.messageForCode].
const Map<String, String> kBackupMessagesIndonesian = {
  'كلمة مرور النسخة قصيرة: ٨ أحرف على الأقل.':
      'Kata sandi cadangan terlalu pendek: setidaknya 8 karakter.',
  'إصدار النسخة غير مفهوم؛ لم يُستعد أي شيء.':
      'Versi cadangan tidak dipahami; tidak ada yang dipulihkan.',
  'هذه النسخة مشفّرة؛ أدخل كلمة مرورها للاستعادة.':
      'Cadangan ini terenkripsi; masukkan kata sandinya untuk memulihkan.',
  'النسخة فارغة؛ الصق محتوى ملف النسخة كاملًا.':
      'Cadangan kosong; tempel isi berkas cadangan secara utuh.',
  'الملف أكبر من أن يكون نسخة إصغاء صالحة.':
      'Berkas terlalu besar untuk menjadi cadangan Isghaa yang valid.',
  'بياناتك أكبر من أن تدخل نسخة احتياطية واحدة قابلة للاسترجاع؛ لم يُنتج ملف.': 'Data Anda terlalu besar untuk muat dalam satu cadangan yang dapat dipulihkan; tidak ada berkas yang dibuat.',
  'الملف تالف أو ليس JSON صالحًا؛ لم يُستعد أي شيء.':
      'Berkas rusak atau bukan JSON yang valid; tidak ada yang dipulihkan.',
  'الملف ليس نسخة احتياطية من إصغاء.': 'Berkas ini bukan cadangan Isghaa.',
  'كلمة مرور النسخة غير صحيحة أو الملف تالف/معدَّل. لم يُستعد أي شيء وبقيت بياناتك كما هي.': 'Kata sandi cadangan salah atau berkas rusak/diubah. Tidak ada yang dipulihkan dan data Anda tidak berubah.',
  'الملف تالف: ترويسة تشفير ناقصة. لم يُستعد أي شيء.':
      'Berkas rusak: tajuk enkripsi tidak lengkap. Tidak ada yang dipulihkan.',
  'الملف تالف: ترويسة تشفير غير صالحة. لم يُستعد أي شيء.':
      'Berkas rusak: tajuk enkripsi tidak valid. Tidak ada yang dipulihkan.',
  'الملف تالف: لا ترويسة تشفير فيه. لم يُستعد أي شيء.':
      'Berkas rusak: tidak ada tajuk enkripsi. Tidak ada yang dipulihkan.',
  'طريقة تشفير هذه النسخة غير مدعومة في هذه النسخة من التطبيق.':
      'Metode enkripsi cadangan ini tidak didukung oleh versi aplikasi ini.',
  'الملف تالف: معاملات اشتقاق ناقصة. لم يُستعد أي شيء.': 'Berkas rusak: parameter penurunan kunci hilang. Tidak ada yang dipulihkan.',
  'الملف تالف: معاملات اشتقاق خارج الحدود الآمنة. لم يُستعد أي شيء.': 'Berkas rusak: parameter penurunan kunci di luar batas aman. Tidak ada yang dipulihkan.',
  'الملف تالف: أطوال ترويسة تشفير غير صالحة. لم يُستعد أي شيء.': 'Berkas rusak: panjang tajuk enkripsi tidak valid. Tidak ada yang dipulihkan.',
  'النسخة تالفة: لا بيانات فيها.': 'Cadangan rusak: tidak mengandung data.',
  'تعذّرت كتابة البيانات المستعادة على الجهاز؛ قد تكون الاستعادة جزئية. لم يُعلن نجاح.': 'Tidak dapat menulis data yang dipulihkan di perangkat; pemulihan mungkin sebagian. Keberhasilan tidak diklaim.',
  'النسخة تالفة: عناصر أكثر مما يعرفه التطبيق.':
      'Cadangan rusak: lebih banyak item daripada yang dikenal aplikasi.',
  'النسخة تحتوي عنصرًا غير مسموح به؛ رُفضت كلها ولم يُستعد أي شيء.': 'Cadangan mengandung item yang tidak diizinkan; ditolak seluruhnya dan tidak ada yang dipulihkan.',
  'النسخة تحتوي عنصرًا غير مسموح به.':
      'Cadangan mengandung item yang tidak diizinkan.',
  'بصمة سلامة النسخة لا تطابق محتواها؛ الملف تالف أو معدّل. لم يُستعد أي شيء.': 'Checksum integritas cadangan tidak cocok dengan isinya; berkas rusak atau diubah. Tidak ada yang dipulihkan.',
  'النسخة تالفة عند بيانات التنزيلات.': 'Cadangan rusak pada data unduhan.',
  'تعذّر حفظ نسخة أمان من بياناتك الحالية، فأُلغي الاسترجاع قبل لمس أي شيء.': 'Salinan pengaman data Anda saat ini tidak dapat disimpan, sehingga pemulihan dibatalkan sebelum menyentuh apa pun.',
  'بياناتك الحالية أكبر من أن تُحفظ نسخة أمان منها على الجهاز، فأُلغي الاسترجاع قبل لمس أي شيء.': 'Data Anda saat ini terlalu besar untuk menyimpan salinan pengamannya di perangkat ini, sehingga pemulihan dibatalkan sebelum menyentuh apa pun.',
  'فشل الاسترجاع في المنتصف، فأُعيدت بياناتك السابقة كاملة من نسخة الأمان. لم يضع شيء.': 'Pemulihan gagal di tengah jalan, sehingga data Anda sebelumnya dikembalikan sepenuhnya dari salinan pengaman. Tidak ada yang hilang.',
  'فشل التراجع في المنتصف، فأُعيدت حالتك قبل التراجع كاملة. لم يضع شيء.': 'Pembatalan gagal di tengah jalan, sehingga keadaan Anda sebelum pembatalan dikembalikan sepenuhnya. Tidak ada yang hilang.',
  'فشل استرجاع نسخة ما قبل الترقية في المنتصف، فأُعيدت بياناتك السابقة كاملة من نسخة الأمان. لم يضع شيء.': 'Memulihkan salinan sebelum peningkatan gagal di tengah jalan, sehingga data Anda sebelumnya dikembalikan sepenuhnya dari salinan pengaman. Tidak ada yang hilang.',
  'فشل الاسترجاع وفشل التراجع التلقائي أيضًا. نسخة الأمان ما تزال محفوظة على الجهاز؛ جرّب التراجع اليدوي من صفحة الاسترجاع ولا تحذف بيانات التطبيق.': 'Pemulihan gagal dan pengembalian otomatis juga gagal. Salinan pengaman masih ada di perangkat ini; coba pembatalan manual di halaman pemulihan dan jangan hapus data aplikasi.',
  'لا توجد نسخة أمان صالحة للتراجع إليها. لم يُغيَّر أي شيء.': 'Tidak ada salinan pengaman yang valid untuk dibatalkan. Tidak ada yang diubah.',
  'لا توجد نسخة ما قبل ترقية صالحة لاسترجاعها. لم يُغيَّر أي شيء.': 'Tidak ada salinan sebelum peningkatan yang valid untuk dipulihkan. Tidak ada yang diubah.',
  'بيانات هذا الجهاز من إصدار أحدث من التطبيق؛ حدّث التطبيق أولًا. لم يُلمس أي شيء.': 'Data perangkat ini dari versi aplikasi yang lebih baru; perbarui aplikasi terlebih dahulu. Tidak ada yang disentuh.',
  'علامة إصدار البيانات على الجهاز تالفة؛ لم يُلمس أي شيء حتى لا تضيع بياناتك.': 'Penanda versi data di perangkat ini rusak; tidak ada yang disentuh agar data Anda tidak hilang.',
  'نسخة ما قبل الترقية هذه لترقية أحدث مما يدعمه هذا التطبيق؛ حدّث التطبيق أولًا. لم يُلمس أي شيء.': 'Salinan sebelum peningkatan ini untuk peningkatan yang lebih baru daripada yang didukung aplikasi ini; perbarui aplikasi terlebih dahulu. Tidak ada yang disentuh.',
};

/// نسخة احتياطية مُتحقق منها وجاهزة للتطبيق بعد تأكيد المستخدم.
class ParsedBackup {
  const ParsedBackup({
    required this.version,
    required this.exportedAt,
    required this.entries,
    required this.downloads,
    this.encrypted = false,
  });

  /// إصدار صيغة الملف الخارجي: 2 للمشفّرة الحالية، 1 للقديمة الصريحة.
  final int version;

  /// هل فُكّت هذه النسخة من ملف مشفّر (v2)؟ false تعني ملف v1 قديمًا
  /// صريحًا قُبل للترحيل فقط، ويجب تحذير المستخدم قبل الاستعادة.
  final bool encrypted;

  bool get legacyPlaintext => !encrypted;
  final DateTime? exportedAt;

  /// مفتاح ← قيمة (String لJSON أو int)، كلها من قائمة السماح.
  final Map<String, Object> entries;

  /// بيانات تنزيلات وصفية (بلا ملفات صوت) إن وُجدت في النسخة.
  final List<Map<String, Object?>> downloads;

  /// ملخص عربي لعرضه قبل الاستعادة.
  String get summaryArabic => summaryFor(english: false);

  String summaryFor({required bool english}) =>
      summaryForCode(english ? 'en' : 'ar');

  String summaryForCode(String code) {
    final english = code == 'en';
    final indonesian = code == 'id';
    final when = exportedAt == null
        ? (english
              ? 'unknown time'
              : indonesian
              ? 'waktu tidak diketahui'
              : 'وقت غير معروف')
        : '${exportedAt!.year}-${exportedAt!.month.toString().padLeft(2, '0')}'
              '-${exportedAt!.day.toString().padLeft(2, '0')}';
    final titles = [
      for (final key in entries.keys)
        localDataItemForKey(key)?.titleForCode(code) ?? key,
    ];
    if (indonesian) {
      return '${legacyPlaintext ? 'Peringatan: ini cadangan lama tanpa enkripsi; siapa pun yang memiliki berkasnya dapat membacanya. Setelah memulihkan, buat cadangan terenkripsi baru dan hapus berkas lama. ' : ''}'
          'Cadangan bertanggal $when, berisi ${entries.length} item: '
          '${titles.join(', ')}'
          '${downloads.isEmpty ? '' : ', ditambah data ${downloads.length} surah terunduh (hanya metadata)'}'
          '. Pemulihan mengganti data ini di perangkat.';
    }
    if (english) {
      return '${legacyPlaintext ? 'Warning: this is an old unencrypted backup; anyone who had the file could read it. After restoring, create a new encrypted backup and delete the old file. ' : ''}'
          'Backup dated $when, containing ${entries.length} items: '
          '${titles.join(', ')}'
          '${downloads.isEmpty ? '' : ', plus data for ${downloads.length} downloaded surahs (metadata only)'}'
          '. Restoring replaces this data on the device.';
    }
    return '${legacyPlaintext ? 'تحذير: هذه نسخة قديمة غير مشفّرة؛ أي شخص وصل إليه الملف كان يستطيع قراءته. بعد الاستعادة أنشئ نسخة مشفّرة جديدة واحذف الملف القديم. ' : ''}'
        'نسخة بتاريخ $when، فيها ${entries.length} عنصرًا: '
        '${titles.join('، ')}'
        '${downloads.isEmpty ? '' : '، وبيانات ${downloads.length} سورة منزّلة (وصفية فقط)'}'
        '. الاستعادة تستبدل هذه البيانات على الجهاز.';
  }
}

/// نتيجة تطبيق استعادة.
class RestoreReport {
  const RestoreReport({
    required this.restoredKeys,
    required this.removedKeys,
    required this.downloadsRestored,
    required this.downloadsSkipped,
  });

  final List<String> restoredKeys;

  /// مفاتيح مؤهلة للنسخ كانت على الجهاز وليست في النسخة فأُزيلت
  /// (الاستعادة استبدال كامل لحالة النسخ، لا دمج).
  final List<String> removedKeys;

  final int downloadsRestored;

  /// بيانات تنزيلات في النسخة لم تُستعد لعدم تمرير مدير تنزيلات.
  final int downloadsSkipped;
}

/// نسخ احتياطي/استعادة لكل الحالة المحلية المؤهلة في ملف واحد.
///
/// الصيغة الحالية v2 (الوحيدة التي يكتبها التصدير)، موثقة كاملة في
/// `docs/encrypted-backup-format.md`:
///   مفتاح = Argon2id(كلمة المرور، ملح عشوائي 16 بايت، m/t/p في الملف)
///   نص مشفّر = XChaCha20-Poly1305 AEAD (nonce عشوائي 24 بايت،
///              وسم تحقق 16 بايت) عبر حزمة `cryptography` القياسية
///   AAD يربط كل حقول الترويسة (الصيغة/الإصدار/KDF/الشفرة/المعاملات/
///   الملح/nonce) فأي عبث بالترويسة يُفشل التحقق.
/// الحمولة المشفّرة هي كائن v1 نفسه (entries/downloads/checksum)
/// فيُعاد استخدام تحقق قائمة السماح كاملًا بعد فك التشفير؛ CRC32
/// داخلها كشف تلف إضافي فقط، والسلامة الأمنية من وسم AEAD.
///
/// الصيغة v1 القديمة الصريحة (JSON مكشوف) للاستيراد فقط كترحيل:
/// تُقبل مع تحذير صريح في ملخص الاستعادة، ولا تُكتب أبدًا من جديد؛
/// إعادة التصدير بعد استعادتها ترقّيها إلى v2 مشفّرة.
///
/// الأمان: قائمة سماح من [kLocalDataRegistry] — أي مفتاح سرّي أو
/// مجهول داخل الحمولة يرفض الملف كله، فلا يمكن حقن مفتاح نفق أو
/// قيمة غريبة عبر نسخة مصنوعة. كلمة مرور خاطئة وملف معدَّل/تالف
/// يعطيان الخطأ نفسه ([BackupErrorKind.wrongPasswordOrCorrupt])
/// ولا يُكتب أي شيء قبل نجاح فك التشفير والتحقق كاملًا وتأكيد
/// المستخدم في الواجهة. معاملات Argon2 المقروءة من ملف غير موثوق
/// محصورة بحدود آمنة قبل أي اشتقاق، فلا يستطيع ملف مصنع إرهاق
/// الجهاز (DoS) بمعاملات ضخمة.
class LocalBackupService {
  LocalBackupService({
    Future<SharedPreferences> Function()? prefsProvider,
    DateTime Function()? clock,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
       _clock = clock ?? DateTime.now;

  static const String format = 'isghaa-backup';

  /// إصدار الصيغة الذي يكتبه التصدير الحالي (مشفّر).
  static const int currentVersion = 2;

  /// إصدار الصيغة القديمة الصريحة: استيراد/ترحيل فقط.
  static const int legacyVersion = 1;

  static const String kdfName = 'argon2id';
  static const String cipherName = 'xchacha20-poly1305';

  /// الحد الأدنى لطول كلمة مرور النسخة (نفس حد تصدير العائلة).
  static const int minPasswordLength = 8;

  /// معاملات Argon2id للتصدير الجديد: توصية OWASP الأولى
  /// (19 MiB، تكراران، توازٍ 1)، نفس معاملات تصدير العائلة.
  /// تُحفظ في ترويسة الملف وتُربط في AAD، فيمكن رفعها مستقبلًا
  /// دون كسر ملفات أقدم. الأداء على أجهزة ضعيفة لم يُقَس بعد
  /// (انظر حدود `docs/encrypted-backup-format.md`).
  static const int argon2MemoryKiB = 19 * 1024;
  static const int argon2Iterations = 2;
  static const int argon2Parallelism = 1;
  static const int argon2HashLength = 32;

  // حدود آمنة لمعاملات مقروءة من ملف غير موثوق: سقف حاصل الذاكرة×
  // التكرارات يحدّ عمل الاشتقاق الكلي، والأرضيات ترفض معاملات
  // واهية لا ينتجها أي تصدير حقيقي من التطبيق.
  static const int _minArgon2MemoryKiB = 8 * 1024;
  static const int _maxArgon2MemoryKiB = 64 * 1024;
  static const int _maxArgon2Iterations = 10;
  static const int _maxArgon2Parallelism = 4;
  static const int _maxArgon2WorkKiBPasses = 128 * 1024;
  static const int _saltLength = 16;
  static const int _nonceLength = 24; // XChaCha20 nonce
  static const int _macLength = 16; // Poly1305 tag

  /// حد حجم ملف الاستعادة المقبول (الحالة المحلية كلها أصغر بكثير).
  static const int maxBackupChars = 10 * 1024 * 1024;

  final Future<SharedPreferences> Function() _prefsProvider;
  final DateTime Function() _clock;

  /// AAD قانوني يربط كل حقل ترويسة يؤثر في فك التشفير.
  static List<int> _aad({
    required int memoryKiB,
    required int iterations,
    required int parallelism,
    required List<int> salt,
    required List<int> nonce,
  }) => utf8.encode(
    '$format|$currentVersion|$kdfName'
    '|m=$memoryKiB,t=$iterations,p=$parallelism,h=$argon2HashLength'
    '|$cipherName|salt=${base64Encode(salt)}|nonce=${base64Encode(nonce)}',
  );

  static Future<SecretKey> _deriveKey(
    String password,
    List<int> salt, {
    required int memoryKiB,
    required int iterations,
    required int parallelism,
  }) async {
    final passwordKey = SecretKey(utf8.encode(password));
    try {
      return await Argon2id(
        parallelism: parallelism,
        memory: memoryKiB,
        iterations: iterations,
        hashLength: argon2HashLength,
      ).deriveKey(secretKey: passwordKey, nonce: salt);
    } finally {
      passwordKey.destroy();
    }
  }

  /// تصدير الحالة المؤهلة الحالية نسخةً مشفّرة v2 بكلمة [password].
  ///
  /// هذا هو التصدير الوحيد؛ لا يوجد مسار تصدير صريح. [manager]
  /// اختياري: إن مُرّر أُضيفت بيانات التنزيلات الوصفية (حالات
  /// السور والتثبيت) لا ملفات الصوت نفسها. [random] seam اختبارات
  /// فقط؛ الإنتاج يستخدم [Random.secure] دائمًا، وملح وnonce
  /// جديدان في كل تصدير.
  Future<String> exportJson({
    required String password,
    ReciterDownloadManager? manager,
    Random? random,
  }) async {
    if (password.length < minPasswordLength) {
      throw const BackupException(
        'كلمة مرور النسخة قصيرة: ٨ أحرف على الأقل.',
        'The backup password is too short: at least 8 characters.',
        BackupErrorKind.weakPassword,
      );
    }
    final prefs = await _prefsProvider();
    final entries = <String, Object?>{};
    for (final item in kLocalDataRegistry) {
      if (!item.inBackup) continue;
      final value = prefs.get(item.key);
      if (value == null) continue;
      // قيمة تالفة على الجهاز (نوع خاطئ، JSON مقطوع، قيمة خارج
      // الحدود، محتوى يرفضه مخزنه) لا تدخل النسخة: إدخالها كان
      // ينتج نسخة ترفضها الاستعادة كلها فلا يُستعاد حتى السليم.
      // ما يدخل هو الشكل المطبّع الذي تقبله الاستعادة حرفيًا.
      final exportValue = _exportableValue(item, value);
      if (exportValue == null) continue;
      entries[item.key] = {
        'type': switch (item.valueKind) {
          LocalDataValueKind.intValue => 'int',
          LocalDataValueKind.stringList => 'stringList',
          _ => 'string',
        },
        'value': exportValue,
      };
    }
    // بيانات تنزيلات خارج حدود الاستعادة تُستبعد وحدها، كالعناصر
    // التالفة أعلاه، بدل إنتاج نسخة ترفضها الاستعادة كلها.
    final downloads = [
      for (final entry in manager?.toJson() ?? const <Map<String, Object?>>[])
        if (_isValidDownload(entry)) entry,
    ];
    if (entries.isEmpty && downloads.isEmpty) {
      // نسخة فارغة لا تستعيد شيئًا بل تستبدل بيانات الجهاز
      // بالعدم عند تطبيقها؛ لا تُنتج أصلًا.
      throw const BackupException(
        'النسخة تالفة: لا بيانات فيها.',
        'The backup is corrupt: it contains no data.',
      );
    }
    // الحمولة الداخلية بصيغة v1 نفسها؛ تُشفَّر كاملة ولا تظهر أبدًا
    // في الملف المصدَّر.
    final payload = <String, Object?>{
      'format': format,
      'version': legacyVersion,
      'app': 'إصغاء',
      'exportedAt': _clock().toUtc().toIso8601String(),
      'entries': entries,
      'downloads': downloads,
      'checksum': _checksum(entries, downloads),
    };
    final rng = random ?? Random.secure();
    final salt = [for (var i = 0; i < _saltLength; i++) rng.nextInt(256)];
    final nonce = [for (var i = 0; i < _nonceLength; i++) rng.nextInt(256)];
    final key = await _deriveKey(
      password,
      salt,
      memoryKiB: argon2MemoryKiB,
      iterations: argon2Iterations,
      parallelism: argon2Parallelism,
    );
    try {
      final box = await Xchacha20.poly1305Aead().encrypt(
        utf8.encode(jsonEncode(payload)),
        secretKey: key,
        nonce: nonce,
        aad: _aad(
          memoryKiB: argon2MemoryKiB,
          iterations: argon2Iterations,
          parallelism: argon2Parallelism,
          salt: salt,
          nonce: nonce,
        ),
      );
      final envelope = <String, Object?>{
        'format': format,
        'version': currentVersion,
        'app': 'إصغاء',
        'encryption': {
          'kdf': kdfName,
          'cipher': cipherName,
          'argon2': {
            'memoryKiB': argon2MemoryKiB,
            'iterations': argon2Iterations,
            'parallelism': argon2Parallelism,
            'hashLength': argon2HashLength,
          },
          'salt': base64Encode(salt),
          'nonce': base64Encode(nonce),
        },
        'mac': base64Encode(box.mac.bytes),
        'data': base64Encode(box.cipherText),
      };
      final exported = const JsonEncoder.withIndent('  ').convert(envelope);
      if (exported.length > maxBackupChars) {
        // نسخة أكبر من حد الاستعادة ملف ميت: إعلان صريح الآن
        // أهون من اكتشافه عند الحاجة للاسترجاع.
        throw const BackupException(
          'بياناتك أكبر من أن تدخل نسخة احتياطية واحدة قابلة للاسترجاع؛ لم يُنتج ملف.',
          'Your data is too large for a single restorable backup file; '
              'no file was produced.',
        );
      }
      return exported;
    } finally {
      key.destroy();
    }
  }

  /// هل يبدو هذا النص نسخة مشفّرة v2 تحتاج كلمة مرور؟ فحص ترويسة
  /// فقط للواجهة (لتطلب كلمة المرور قبل المحاولة)؛ التحقق الكامل في
  /// [parseAsync]، وأي نص تالف يعيد false هنا ثم يُرفض هناك.
  static bool isEncryptedBackup(String raw) {
    // فحص الترويسة لا يفكّ JSON ضخمًا قبل حد الحجم الذي يفرضه
    // parseAsync؛ نص فوق الحد ليس نسخة صالحة أصلًا وسيُرفض هناك
    // برسالة الحجم الصريحة.
    if (raw.length > maxBackupChars) return false;
    try {
      final decoded = jsonDecode(raw.trim());
      return decoded is Map<String, dynamic> &&
          decoded['format'] == format &&
          decoded['version'] == currentVersion;
    } catch (_) {
      return false;
    }
  }

  /// تحقق كامل من نص نسخة (مشفّرة v2 بكلمة [password]، أو قديمة
  /// صريحة v1 للترحيل) دون كتابة أي شيء. يرمي [BackupException]
  /// عند كلمة خاطئة/تلف/عبث/إصدار أحدث/محتوى غير مسموح، فتبقى
  /// بيانات الجهاز كما هي تمامًا.
  Future<ParsedBackup> parseAsync(String raw, {String? password}) async {
    final decoded = _decodeEnvelope(raw);
    final version = decoded['version'];
    if (version == legacyVersion) {
      return _parsePlaintextPayload(
        decoded,
        outerVersion: legacyVersion,
        encrypted: false,
      );
    }
    if (version is int && version > currentVersion) {
      throw BackupException(
        'هذه النسخة من إصدار أحدث من التطبيق (إصدار النسخة $version)؛ '
            'حدّث التطبيق أولًا. لم يُستعد أي شيء.',
        'This backup is from a newer app version (backup version $version); '
            'update the app first. Nothing was restored.',
        BackupErrorKind.unsupportedVersion,
      );
    }
    if (version != currentVersion) {
      throw const BackupException(
        'إصدار النسخة غير مفهوم؛ لم يُستعد أي شيء.',
        'The backup version is not understood; nothing was restored.',
      );
    }
    if (password == null || password.isEmpty) {
      throw const BackupException(
        'هذه النسخة مشفّرة؛ أدخل كلمة مرورها للاستعادة.',
        'This backup is encrypted; enter its password to restore.',
        BackupErrorKind.needsPassword,
      );
    }
    final payload = await _decryptPayload(decoded, password);
    return _parsePlaintextPayload(
      payload,
      outerVersion: currentVersion,
      encrypted: true,
    );
  }

  /// تحقق متزامن من نسخة قديمة صريحة v1 فقط (مسار الترحيل).
  /// النسخة المشفّرة v2 تُرفض هنا بـ[BackupErrorKind.needsPassword]
  /// وعلى المستدعي استخدام [parseAsync] بكلمة المرور.
  ParsedBackup parse(String raw) {
    final decoded = _decodeEnvelope(raw);
    if (decoded['version'] == currentVersion) {
      throw const BackupException(
        'هذه النسخة مشفّرة؛ أدخل كلمة مرورها للاستعادة.',
        'This backup is encrypted; enter its password to restore.',
        BackupErrorKind.needsPassword,
      );
    }
    return _parsePlaintextPayload(
      decoded,
      outerVersion: legacyVersion,
      encrypted: false,
    );
  }

  /// فك غلاف JSON الخارجي والتحقق من الحجم والصيغة، بلا أي اشتقاق
  /// مفتاح أو كتابة. بنية تالفة تُرفض قبل لمس كلمة المرور.
  Map<String, dynamic> _decodeEnvelope(String raw) {
    if (raw.trim().isEmpty) {
      throw const BackupException(
        'النسخة فارغة؛ الصق محتوى ملف النسخة كاملًا.',
        'The backup is empty; paste the full backup file contents.',
      );
    }
    if (raw.length > maxBackupChars) {
      throw const BackupException(
        'الملف أكبر من أن يكون نسخة إصغاء صالحة.',
        'The file is too large to be a valid Isghaa backup.',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw const BackupException(
        'الملف تالف أو ليس JSON صالحًا؛ لم يُستعد أي شيء.',
        'The file is corrupt or not valid JSON; nothing was restored.',
      );
    }
    if (decoded is! Map<String, dynamic> || decoded['format'] != format) {
      throw const BackupException(
        'الملف ليس نسخة احتياطية من إصغاء.',
        'The file is not an Isghaa backup.',
      );
    }
    return decoded;
  }

  static const _wrongOrCorrupt = BackupException(
    'كلمة مرور النسخة غير صحيحة أو الملف تالف/معدَّل. لم يُستعد أي شيء '
        'وبقيت بياناتك كما هي.',
    'The backup password is wrong or the file is corrupt/modified. '
        'Nothing was restored and your data is unchanged.',
    BackupErrorKind.wrongPasswordOrCorrupt,
  );

  List<int> _decodeBase64Field(Object? value) {
    if (value is! String) {
      throw const BackupException(
        'الملف تالف: ترويسة تشفير ناقصة. لم يُستعد أي شيء.',
        'The file is corrupt: incomplete encryption header. '
            'Nothing was restored.',
      );
    }
    try {
      return base64Decode(value);
    } on FormatException {
      throw const BackupException(
        'الملف تالف: ترويسة تشفير غير صالحة. لم يُستعد أي شيء.',
        'The file is corrupt: invalid encryption header. '
            'Nothing was restored.',
      );
    }
  }

  /// فك تشفير حمولة v2 بعد حصر كل معاملات الترويسة بحدود آمنة.
  /// أي فشل تحقق AEAD (كلمة خاطئة أو عبث بأي بايت) يعطي الخطأ
  /// نفسه ولا يعيد أي نص صريح جزئي.
  Future<Map<String, dynamic>> _decryptPayload(
    Map<String, dynamic> envelope,
    String password,
  ) async {
    final encryption = envelope['encryption'];
    if (encryption is! Map<String, dynamic>) {
      throw const BackupException(
        'الملف تالف: لا ترويسة تشفير فيه. لم يُستعد أي شيء.',
        'The file is corrupt: no encryption header. Nothing was restored.',
      );
    }
    if (encryption['kdf'] != kdfName || encryption['cipher'] != cipherName) {
      throw const BackupException(
        'طريقة تشفير هذه النسخة غير مدعومة في هذه النسخة من التطبيق.',
        'This backup\'s encryption method is not supported by this '
            'app version.',
        BackupErrorKind.unsupportedVersion,
      );
    }
    final params = encryption['argon2'];
    if (params is! Map<String, dynamic>) {
      throw const BackupException(
        'الملف تالف: معاملات اشتقاق ناقصة. لم يُستعد أي شيء.',
        'The file is corrupt: missing key-derivation parameters. '
            'Nothing was restored.',
      );
    }
    final memoryKiB = params['memoryKiB'];
    final iterations = params['iterations'];
    final parallelism = params['parallelism'];
    final hashLength = params['hashLength'];
    if (memoryKiB is! int ||
        iterations is! int ||
        parallelism is! int ||
        (hashLength != null && hashLength != argon2HashLength) ||
        memoryKiB < _minArgon2MemoryKiB ||
        memoryKiB > _maxArgon2MemoryKiB ||
        iterations < 1 ||
        iterations > _maxArgon2Iterations ||
        parallelism < 1 ||
        parallelism > _maxArgon2Parallelism ||
        memoryKiB * iterations > _maxArgon2WorkKiBPasses) {
      throw const BackupException(
        'الملف تالف: معاملات اشتقاق خارج الحدود الآمنة. لم يُستعد أي شيء.',
        'The file is corrupt: key-derivation parameters outside safe '
            'bounds. Nothing was restored.',
      );
    }
    final salt = _decodeBase64Field(encryption['salt']);
    final nonce = _decodeBase64Field(encryption['nonce']);
    final mac = _decodeBase64Field(envelope['mac']);
    final ciphertext = _decodeBase64Field(envelope['data']);
    if (salt.length != _saltLength ||
        nonce.length != _nonceLength ||
        mac.length != _macLength ||
        ciphertext.isEmpty) {
      throw const BackupException(
        'الملف تالف: أطوال ترويسة تشفير غير صالحة. لم يُستعد أي شيء.',
        'The file is corrupt: invalid encryption header lengths. '
            'Nothing was restored.',
      );
    }
    final key = await _deriveKey(
      password,
      salt,
      memoryKiB: memoryKiB,
      iterations: iterations,
      parallelism: parallelism,
    );
    final List<int> plaintext;
    try {
      plaintext = await Xchacha20.poly1305Aead().decrypt(
        SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
        aad: _aad(
          memoryKiB: memoryKiB,
          iterations: iterations,
          parallelism: parallelism,
          salt: salt,
          nonce: nonce,
        ),
      );
    } on SecretBoxAuthenticationError {
      throw _wrongOrCorrupt;
    } finally {
      key.destroy();
    }
    final Object? payload;
    try {
      payload = jsonDecode(utf8.decode(plaintext));
    } on FormatException {
      // نجح تحقق AEAD، فهذا خلل منتج لا خطأ مستخدم؛ رفض آمن عام.
      throw _wrongOrCorrupt;
    }
    if (payload is! Map<String, dynamic> || payload['format'] != format) {
      throw _wrongOrCorrupt;
    }
    return payload;
  }

  /// تحقق الحمولة الصريحة (v1 قديمة، أو داخلية بعد فك v2) بقائمة
  /// السماح وبصمة CRC32، دون كتابة أي شيء.
  ParsedBackup _parsePlaintextPayload(
    Map<String, dynamic> decoded, {
    required int outerVersion,
    required bool encrypted,
  }) {
    final version = decoded['version'];
    if (version is! int || version < 1) {
      throw const BackupException(
        'إصدار النسخة غير مفهوم؛ لم يُستعد أي شيء.',
        'The backup version is not understood; nothing was restored.',
      );
    }
    if (version > legacyVersion) {
      throw BackupException(
        'هذه النسخة من إصدار أحدث من التطبيق (إصدار النسخة $version)؛ '
            'حدّث التطبيق أولًا. لم يُستعد أي شيء.',
        'This backup is from a newer app version (backup version $version); '
            'update the app first. Nothing was restored.',
        BackupErrorKind.unsupportedVersion,
      );
    }
    final rawEntries = decoded['entries'];
    if (rawEntries is! Map<String, dynamic>) {
      throw const BackupException(
        'النسخة تالفة: لا بيانات فيها.',
        'The backup is corrupt: it contains no data.',
      );
    }
    if (rawEntries.length > kLocalDataRegistry.length) {
      throw const BackupException(
        'النسخة تالفة: عناصر أكثر مما يعرفه التطبيق.',
        'The backup is corrupt: more items than the app knows.',
      );
    }
    final entries = <String, Object>{};
    final typedEntries = <String, Object?>{};
    for (final entry in rawEntries.entries) {
      final item = localDataItemForKey(entry.key);
      if (item == null || !item.inBackup) {
        // مفتاح سرّي أو مجهول: رفض الملف كله لا تجاهل العنصر،
        // حتى لا تُحقن أسرار/قيم غريبة عبر نسخة مصنوعة.
        throw const BackupException(
          'النسخة تحتوي عنصرًا غير مسموح به؛ رُفضت كلها ولم يُستعد أي شيء.',
          'The backup contains a disallowed item; it was rejected entirely and nothing was restored.',
        );
      }
      final wrapper = entry.value;
      if (wrapper is! Map<String, dynamic>) {
        throw BackupException(
          'النسخة تالفة عند «${item.titleArabic}».',
          'The backup is corrupt at "${item.titleEnglish}".',
        );
      }
      final type = wrapper['type'];
      final value = wrapper['value'];
      switch (item.valueKind) {
        case LocalDataValueKind.intValue:
          if (type != 'int' || value is! int || value < -2 || value > 2) {
            throw BackupException(
              'النسخة تالفة عند «${item.titleArabic}».',
              'The backup is corrupt at "${item.titleEnglish}".',
            );
          }
          entries[entry.key] = value;
        case LocalDataValueKind.jsonString:
          if (type != 'string' || value is! String) {
            throw BackupException(
              'النسخة تالفة عند «${item.titleArabic}».',
              'The backup is corrupt at "${item.titleEnglish}".',
            );
          }
          Object? inner;
          try {
            inner = jsonDecode(value);
          } catch (_) {
            throw BackupException(
              'النسخة تالفة عند «${item.titleArabic}».',
              'The backup is corrupt at "${item.titleEnglish}".',
            );
          }
          if (inner is! Map<String, dynamic>) {
            throw BackupException(
              'النسخة تالفة عند «${item.titleArabic}».',
              'The backup is corrupt at "${item.titleEnglish}".',
            );
          }
          // إصدار داخلي أحدث مما يعرفه هذا التطبيق: رفض صريح بدل
          // استعادة تُفرّغ المخزن بصمت عند أول قراءة/حفظ.
          final innerVersion = inner['v'];
          if (innerVersion is int &&
              innerVersion > _knownInnerVersionCeiling(entry.key)) {
            throw BackupException(
              'عنصر «${item.titleArabic}» من إصدار أحدث من التطبيق؛ '
                  'حدّث التطبيق أولًا. لم يُستعد أي شيء.',
              'The "${item.titleEnglish}" item is from a newer app '
                  'version; update the app first. Nothing was restored.',
              BackupErrorKind.unsupportedVersion,
            );
          }
          // حدود بنيوية ودلالية قبل أي كتابة: بصمة سليمة لا تعني
          // محتوى سليمًا (نسخة مصنوعة ببصمة صحيحة ممكنة في v1،
          // ومحتوى v2 قد يكون من جهاز تالف). المخازن الصارمة
          // تُتحقق بقواعدها نفسها، والمتسامحة تُنقَذ جزئيًا عند
          // القراءة لكن ضمن حدود حجم/بنية تمنع DoS.
          if (!_isBoundedInnerJson(inner, key: entry.key) ||
              !_isSemanticallyValidEntry(entry.key, value)) {
            throw BackupException(
              'النسخة تالفة عند «${item.titleArabic}».',
              'The backup is corrupt at "${item.titleEnglish}".',
            );
          }
          // تطبيع الموقع عند الاستيراد أيضًا: لا يُكتب نص دقيق
          // خام على الجهاز ليعود في التصدير التالي (انظر التصدير).
          entries[entry.key] = switch (entry.key) {
            'isghaa.location_choice.v1' => LocationChoice.decode(
              value,
            )!.encode(),
            'isghaa.family.v1' => stampLegacyFamilyValue(value),
            _ => value,
          };
        case LocalDataValueKind.plainString:
          // قيمة نصية بسيطة: لا تُقبل إلا القيم المعروفة لكل
          // مفتاح (لغة/ثيم/علامة ترحيب)، حتى لا تُحقن قيم غريبة
          // عبر نسخة مصنوعة. أي مفتاح plainString جديد بلا قائمة
          // هنا يُرفض مغلقًا حتى تُضاف قيمه المعروفة.
          if (type != 'string' ||
              value is! String ||
              !(_knownPlainValues[item.key]?.contains(value) ?? false)) {
            throw BackupException(
              'النسخة تالفة عند «${item.titleArabic}».',
              'The backup is corrupt at "${item.titleEnglish}".',
            );
          }
          entries[entry.key] = value;
        case LocalDataValueKind.stringList:
          // قائمة معرفات معروفة فقط، بلا تكرار وبحدّ عدد القيم
          // المعروفة نفسها: معرف غريب أو مكرر أو عنصر غير نصي أو
          // قائمة متضخمة في ملف خارجي ترفض النسخة كلها، كقيم
          // plainString الغريبة، حتى لا تُحقن قيم عبر نسخة
          // مصنوعة. الترتيب وحده يُطبَّع (الكاتب الشرعي يرتّب،
          // ونسخة غير مرتبة سليمة المحتوى لا تستحق الرفض).
          final strict = type == 'stringList'
              ? _strictKnownStringList(entry.key, value)
              : null;
          if (strict == null) {
            throw BackupException(
              'النسخة تالفة عند «${item.titleArabic}».',
              'The backup is corrupt at "${item.titleEnglish}".',
            );
          }
          entries[entry.key] = strict;
        case LocalDataValueKind.secretString:
          // لا يصل هنا: inBackup خطأ للأسرار ورُفضت أعلاه.
          throw const BackupException(
            'النسخة تحتوي عنصرًا غير مسموح به.',
            'The backup contains a disallowed item.',
          );
      }
      typedEntries[entry.key] = {'type': type, 'value': value};
    }
    final downloads = _parseDownloads(decoded['downloads']);
    if (entries.isEmpty && downloads.isEmpty) {
      // نسخة بلا أي عنصر: تطبيقها استبدال كامل بالعدم يمسح
      // بيانات سليمة، لا استعادة. تُرفض قبل أي كتابة.
      throw const BackupException(
        'النسخة تالفة: لا بيانات فيها.',
        'The backup is corrupt: it contains no data.',
      );
    }
    final checksum = decoded['checksum'];
    if (checksum is! String || checksum != _checksum(typedEntries, downloads)) {
      throw const BackupException(
        'بصمة سلامة النسخة لا تطابق محتواها؛ الملف تالف أو معدّل. '
            'لم يُستعد أي شيء.',
        'The backup integrity checksum does not match its contents; the file is corrupt or modified. Nothing was restored.',
      );
    }
    final exportedAtRaw = decoded['exportedAt'];
    return ParsedBackup(
      version: outerVersion,
      encrypted: encrypted,
      exportedAt: exportedAtRaw is String
          ? DateTime.tryParse(exportedAtRaw)?.toLocal()
          : null,
      entries: Map.unmodifiable(entries),
      downloads: downloads,
    );
  }

  /// حدود بنية JSON الداخلي لعنصر نسخة: عمق/عقد/قوائم/نصوص
  /// محصورة بسقوف واسعة فوق أي حالة حقيقية للمخازن الحالية.
  /// استثناء واحد: حالة مزامنة التقدم تحمل خطة قانونية كاملة
  /// كنص واحد داخلها بسقف مزامنة معلن (٤MB)، فحدّ النص العام
  /// كان يستبعدها من التصدير صامتًا متى كبرت الخطة ويرفض نسخة
  /// تحملها. سقفها هنا سقف المزامنة نفسه، وبقية الحدود كما هي.
  static bool _isBoundedInnerJson(Object? root, {required String key}) {
    final maxStringLength = key == 'isghaa.progress_sync.v1'
        ? kPlanSyncMaxBytes
        : 10000;
    var nodes = 0;
    bool visit(Object? value, int depth) {
      if (++nodes > 200000 || depth > 12) return false;
      return switch (value) {
        final Map<String, dynamic> map =>
          map.length <= 10000 &&
              map.entries.every(
                (e) => e.key.length <= 256 && visit(e.value, depth + 1),
              ),
        final List<dynamic> list =>
          list.length <= 60000 && list.every((e) => visit(e, depth + 1)),
        final String s => s.length <= maxStringLength,
        _ => true,
      };
    }

    return visit(root, 0);
  }

  /// تحقق دلالي للمخازن ذات القواعد الصارمة/الثوابت: قبولها هنا
  /// يضمن أن الاستعادة لا تُعلن نجاحًا ثم تُفرّغ عند أول قراءة.
  static bool _isSemanticallyValidEntry(String key, String value) {
    try {
      return switch (key) {
        'isghaa.family.v1' => _familyStrictOk(value),
        // ملف الطفل وقفل الوالدين: نسخة مصنوعة مشوّهة كانت
        // تستبدل السليم ثم تُنقَذ فارغة عند أول قراءة.
        'isghaa.kids.v1' => KidsState.isValidEncoded(value),
        // حالة مزامنة مشوّهة كانت تُستعاد «بنجاح» ثم تفشل
        // مغلقة عند أول مزامنة وتفرض إعادة ضبط.
        'isghaa.progress_sync.v1' =>
          ProgressSyncState.decodeStrict(value) != null,
        'isghaa.volunteers.v1' =>
          VolunteersState.fromJsonStrict(jsonDecode(value)) != null,
        'isghaa_wird_plan' => WirdPlan.decode(value) != null,
        'isghaa_hifz_plan' => HifzPlan.isValidJson(jsonDecode(value)),
        'isghaa.onboarding_profile.v1' =>
          OnboardingProfile.decode(value) != null,
        'isghaa.location_choice.v1' => LocationChoice.decode(value) != null,
        // مخازن صارمة الإصدار (decode يرجع فارغًا إن لم يكن
        // v==1 أو غابت قائمتها): قبولها هنا كان يستبدل بيانات
        // سليمة ثم يفرّغها بصمت عند أول قراءة، كالمخازن الصارمة
        // أعلاه تمامًا.
        'isghaa.circles.v1' => _strictVersionListOk(value, ['circles']),
        'isghaa.stats_log.v1' => _strictVersionListOk(value, ['entries']),
        'isghaa.error_stats.v1' => _strictVersionListOk(value, [
          'records',
          'sessions',
        ]),
        _ => true,
      };
    } catch (_) {
      return false;
    }
  }

  /// شكل مخزن صارم الإصدار: `v==1` وقوائمه الأساسية قوائم فعلًا.
  /// محتوى العناصر نفسه يُنقَذ جزئيًا عند القراءة كالمعتاد.
  static bool _strictVersionListOk(String value, List<String> listKeys) {
    final inner = jsonDecode(value);
    return inner is Map<String, dynamic> &&
        inner['v'] == 1 &&
        listKeys.every((key) => inner[key] is List);
  }

  static bool _familyStrictOk(String value) {
    try {
      // عائلة قديمة بلا v شكل legacy موثق يقبله القارئ المحلي؛
      // ختمها قبل الفحص الصارم حتى لا تُرفض نسخة قديمة كاملة
      // ولا تُستبعد العائلة صامتًا من تصدير جديد.
      FamilyState.decodeStrict(stampLegacyFamilyValue(value));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// أعلى إصدار داخلي (`v`) يعرفه هذا التطبيق لكل مفتاح.
  /// الأصل 1، وحالة مزامنة التقدم تكتب v2 شرعيًا
  /// (`ProgressSyncState.currentVersion`)؛ سقف موحّد 1 كان
  /// يستبعدها من التصدير صامتًا ويرفض نسخة تحملها كاملة.
  /// أي مخزن يرفع إصداره الداخلي يجب أن يرفع سقفه هنا معه.
  static int _knownInnerVersionCeiling(String key) =>
      key == 'isghaa.progress_sync.v1' ? 2 : 1;

  /// القيم النصية البسيطة المعروفة لكل مفتاح (لغة/ثيم/علامة
  /// ترحيب). أي مفتاح plainString جديد بلا قائمة هنا يُرفض مغلقًا
  /// استيرادًا ويُستبعد تصديرًا حتى تُضاف قيمه المعروفة.
  static const Map<String, Set<String>> _knownPlainValues = {
    'isghaa.language.v1': {'ar', 'en', 'id'},
    'isghaa.theme.v1': {'dawn', 'night', 'paper', 'contrast', 'contrastDark'},
    'isghaa.onboarding.v1': {'seen'},
  };

  /// تحقق صارم لقائمة stringList واردة من ملف خارجي: قائمة
  /// فعلًا، عددها لا يتجاوز عدد القيم المعروفة، كل عنصر نص معروف
  /// ضمن حدّ طول أطول قيمة معروفة، وبلا تكرار. يرجع القائمة
  /// مرتبة غير قابلة للتعديل، أو null عند أي مخالفة (ومفتاح بلا
  /// قائمة معروفة يُرفض مغلقًا). حدّ العدد يُفحص قبل المرور على
  /// العناصر حتى لا تُرهق قائمة مصنوعة ضخمة التحقق.
  static List<String>? _strictKnownStringList(String key, Object? value) {
    final allowed = _knownStringListValues[key];
    if (allowed == null || value is! List || value.length > allowed.length) {
      return null;
    }
    final maxLength = allowed.fold(0, (m, id) => id.length > m ? id.length : m);
    final seen = <String>{};
    for (final element in value) {
      if (element is! String ||
          element.length > maxLength ||
          !allowed.contains(element) ||
          !seen.add(element)) {
        return null;
      }
    }
    return List<String>.unmodifiable(seen.toList()..sort());
  }

  /// الشكل الذي يدخل النسخة من قيمة محلية، أو null إن كانت
  /// تالفة فتُستبعد وحدها. مرآة تحقق [_parsePlaintextPayload]
  /// للعنصر الواحد مع تطبيعات التصدير، حتى لا ينتج التصدير
  /// نسخة ترفضها الاستعادة كلها بسبب عنصر تالف واحد على الجهاز:
  /// موقع دقيق قديم يُقرَّب، عائلة بلا v تُختم، ومفضلة فيها
  /// معرف قسم مزال أو تكرار تُنقّى للمعروف بدل إسقاطها كلها
  /// (استعادتها كانت ستمسح مفضلة سليمة من الجهاز). قائمة
  /// مفضلة فارغة صراحة تدخل كما هي: هي حالة شرعية تستعيد
  /// «لا مفضلة»، وغيابها وحده كان يمسحها أيضًا بالاستبدال
  /// الكامل لكنه يجعل نسخة المفضلة-فقط فارغة مرفوضة.
  static Object? _exportableValue(LocalDataItem item, Object value) {
    switch (item.valueKind) {
      case LocalDataValueKind.intValue:
        return value is int && value >= -2 && value <= 2 ? value : null;
      case LocalDataValueKind.plainString:
        return value is String &&
                (_knownPlainValues[item.key]?.contains(value) ?? false)
            ? value
            : null;
      case LocalDataValueKind.stringList:
        return _sanitizedKnownStringList(item.key, value);
      case LocalDataValueKind.jsonString:
        if (value is! String) return null;
        Object? inner;
        try {
          inner = jsonDecode(value);
        } catch (_) {
          return null;
        }
        if (inner is! Map<String, dynamic>) return null;
        final innerVersion = inner['v'];
        if (innerVersion is int &&
            innerVersion > _knownInnerVersionCeiling(item.key)) {
          return null;
        }
        if (!_isBoundedInnerJson(inner, key: item.key) ||
            !_isSemanticallyValidEntry(item.key, value)) {
          return null;
        }
        return switch (item.key) {
          // موقع جهاز دقيق من إصدار أقدم يُقرَّب قبل دخول النسخة:
          // القراءة وحدها كانت تقرّبه في العرض بينما النص الخام
          // الدقيق يبقى محفوظًا ويتسرّب في كل تصدير.
          'isghaa.location_choice.v1' => LocationChoice.decode(value)!.encode(),
          // عائلة قديمة بلا v تُختم قبل دخول النسخة فلا تعود
          // شكلًا legacy عند الاستعادة على جهاز آخر.
          'isghaa.family.v1' => stampLegacyFamilyValue(value),
          _ => value,
        };
      case LocalDataValueKind.secretString:
        return null;
    }
  }

  /// حدود عنصر تنزيلات واحد، مشتركة بين الاستيراد (رفض) والتصدير
  /// (استبعاد العنصر وحده) حتى لا ينتج التصدير نسخة ميتة.
  static bool _isValidDownload(Map<String, Object?> map) {
    try {
      final parsed = SurahDownload.fromJson(map);
      return parsed.surah >= 1 &&
          parsed.surah <= 114 &&
          parsed.reciterId.isNotEmpty &&
          parsed.reciterId.length <= 128 &&
          parsed.downloadedBytes >= 0 &&
          parsed.downloadedBytes <= 2 * 1024 * 1024 * 1024 &&
          parsed.totalBytes >= 0 &&
          parsed.totalBytes <= 2 * 1024 * 1024 * 1024 &&
          parsed.attempts >= 0 &&
          parsed.attempts <= 10000;
    } catch (_) {
      return false;
    }
  }

  List<Map<String, Object?>> _parseDownloads(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List<dynamic> || raw.length > 114 * 16) {
      throw const BackupException('النسخة تالفة عند بيانات التنزيلات.');
    }
    final downloads = <Map<String, Object?>>[];
    for (final entry in raw) {
      if (entry is! Map<String, dynamic>) {
        throw const BackupException('النسخة تالفة عند بيانات التنزيلات.');
      }
      final map = Map<String, Object?>.from(entry);
      if (!_isValidDownload(map)) {
        throw const BackupException('النسخة تالفة عند بيانات التنزيلات.');
      }
      downloads.add(map);
    }
    return downloads;
  }

  /// تطبيق نسخة مُتحقق منها: استبدال كامل للمفاتيح المؤهلة للنسخ.
  ///
  /// الأسرار والمفاتيح المجهولة على الجهاز لا تُمس. بعد التطبيق على
  /// المنسّق إعادة تحميل الحالة في الذاكرة وإعادة جدولة الإشعارات.
  Future<RestoreReport> apply(
    ParsedBackup backup, {
    ReciterDownloadManager? manager,
  }) async {
    final prefs = await _prefsProvider();
    // الكتابة قبل الإزالة: فشل كتابة في المنتصف لا يكون قد مسح
    // بعدُ مفاتيح سليمة غائبة من النسخة. ونتائج bool تُفحص:
    // تجاهلها كان يعلن استعادة ناجحة لم تحدث. التطبيق ما يزال
    // تسلسليًا (حدّ موثق)، فالفشل قد يترك تطبيقًا جزئيًا —
    // لكنه يُعلن فشلًا صريحًا لا نجاحًا كاذبًا.
    for (final entry in backup.entries.entries) {
      // نسخة قديمة قد تحمل أشكال ما قبل ترقية المخطط (إحداثيات
      // موقع جهاز دقيقة، عائلة بلا v): تُطبَّع عند الكتابة نفسها
      // حتى لا تعود إلى القرص بعد أن أصلحتها الترقية، وعلامة
      // المخطط لا تُلمس هنا أصلًا (ليست في قائمة النسخ).
      final Object value = switch ((entry.key, entry.value)) {
        ('isghaa.location_choice.v1', final String v) =>
          normalizeLegacyLocationValue(v),
        ('isghaa.family.v1', final String v) => stampLegacyFamilyValue(v),
        // ParsedBackup مبنية برمجيًا بلا مرور بالتحقق لا تكتب
        // معرفات غريبة: المفضلة تُنقّى للمعروف عند الكتابة أيضًا.
        (kDrawerFavoritesKey, final List<dynamic> v) =>
          sanitizedDrawerFavorites(v),
        (kDrawerFavoritesKey, _) => throw StateError(
          'drawer favorites entry is not a list',
        ),
        _ => entry.value,
      };
      final ok = value is int
          ? await prefs.setInt(entry.key, value)
          : value is List<String>
          ? await prefs.setStringList(entry.key, value)
          : await prefs.setString(entry.key, value as String);
      if (!ok) {
        throw const BackupException(
          'تعذّرت كتابة البيانات المستعادة على الجهاز؛ قد تكون الاستعادة جزئية. لم يُعلن نجاح.',
          'Could not write the restored data on the device; the restore may be partial. No success was claimed.',
        );
      }
    }
    final removed = <String>[];
    for (final item in kLocalDataRegistry) {
      if (!item.inBackup) continue;
      if (!backup.entries.containsKey(item.key) &&
          prefs.containsKey(item.key)) {
        if (!await prefs.remove(item.key)) {
          throw const BackupException(
            'تعذّرت كتابة البيانات المستعادة على الجهاز؛ قد تكون الاستعادة جزئية. لم يُعلن نجاح.',
            'Could not write the restored data on the device; the restore may be partial. No success was claimed.',
          );
        }
        removed.add(item.key);
      }
    }
    var downloadsRestored = 0;
    var downloadsSkipped = 0;
    if (backup.downloads.isNotEmpty) {
      if (manager == null) {
        downloadsSkipped = backup.downloads.length;
      } else {
        // restore يتخطى قارئًا مجهولًا/عنصرًا تالفًا وحده؛ العدد
        // المعلن هو ما طُبّق فعلًا لا طول القائمة.
        downloadsRestored = manager.restore(backup.downloads);
        downloadsSkipped = backup.downloads.length - downloadsRestored;
      }
    }
    return RestoreReport(
      restoredKeys: backup.entries.keys.toList(),
      removedKeys: removed,
      downloadsRestored: downloadsRestored,
      downloadsSkipped: downloadsSkipped,
    );
  }

  /// بصمة CRC32 فوق تمثيل قانوني (مفاتيح مرتبة) للبيانات.
  /// كشف تلف/قصّ فقط، ليست توقيعًا أمنيًا.
  static String _checksum(
    Map<String, Object?> entries,
    List<Map<String, Object?>> downloads,
  ) {
    final sortedKeys = entries.keys.toList()..sort();
    final canonical = jsonEncode({
      'entries': {for (final k in sortedKeys) k: entries[k]},
      'downloads': downloads,
    });
    return _crc32(utf8.encode(canonical)).toRadixString(16).padLeft(8, '0');
  }

  static int _crc32(List<int> bytes) {
    var crc = 0xFFFFFFFF;
    for (final byte in bytes) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
      }
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}

// ---------------------------------------------------------------------------
// حذف كل البيانات المحلية
// ---------------------------------------------------------------------------

/// تقرير حذف شامل صادق: ما حُذف وما فشل (لا نجاح صامت جزئي).
class WipeReport {
  const WipeReport({
    required this.prefsKeysRemoved,
    required this.downloadsDeleted,
    required this.notificationsCancelled,
    required this.filesDeleted,
    this.deviceIdentityCleared = false,
    this.accountSessionCleared = false,
    required this.errorsArabic,
    required this.warningsArabic,
    this.errorsEnglish = const [],
    this.warningsEnglish = const [],
    this.errorsIndonesian = const [],
    this.warningsIndonesian = const [],
  });

  final int prefsKeysRemoved;
  final bool downloadsDeleted;
  final int notificationsCancelled;

  /// ملفات/مجلدات حُذفت (تسجيلات، ملف تصدير عائلة، ملف نسخة).
  final int filesDeleted;

  /// هل مُسحت هوية الجهاز (رمز التحليل) من المخزن الآمن؟
  final bool deviceIdentityCleared;

  /// هل مُسحت جلسة الحساب الاختياري (توكنا الدخول) من المخزن
  /// الآمن؟ المسح محلي فقط؛ الحساب نفسه على الخادم لا يُحذف
  /// بهذا (حذف الحساب خادميًا تدفق مستقل في قسم الحساب)،
  /// ويُمسح معها مُتحقق PKCE لطلب استعادة معلّق إن وُجد.
  final bool accountSessionCleared;

  /// أخطاء عربية لكل خطوة فشلت؛ فارغة = لا فشل.
  final List<String> errorsArabic;

  /// ما لم يُحذف لأنه غير مربوط بهذه الشاشة أصلًا (مدير تنزيلات أو
  /// منفذ إشعارات غير ممرَّر)؛ يظهر للمستخدم ولا يُدّعى حذفه.
  final List<String> warningsArabic;
  final List<String> errorsEnglish;
  final List<String> warningsEnglish;
  final List<String> errorsIndonesian;
  final List<String> warningsIndonesian;

  bool get complete => errorsArabic.isEmpty && warningsArabic.isEmpty;

  String get summaryArabic => summaryFor(english: false);

  String summaryFor({required bool english}) =>
      summaryForCode(english ? 'en' : 'ar');

  String summaryForCode(String code) {
    final canceledCount = notificationsCancelled;
    if (code == 'id') {
      final done =
          'Menghapus $prefsKeysRemoved item pengaturan/kemajuan dan '
          '$filesDeleted berkas/folder'
          '${canceledCount > 0 ? ', dan membatalkan notifikasi terjadwal' : ''}'
          '${downloadsDeleted ? ', dan menghapus unduhan qari' : ''}'
          '${deviceIdentityCleared ? ', dan menghapus token identitas perangkat anonim dari penyimpanan aman' : ''}'
          '${accountSessionCleared ? ', dan menghapus sesi akun opsional dari penyimpanan aman' : ''}.';
      final problems = [
        if (errorsIndonesian.isNotEmpty)
          'Langkah yang gagal: ${errorsIndonesian.join('; ')}',
        ...warningsIndonesian,
      ];
      return problems.isEmpty ? done : '$done\n${problems.join('\n')}';
    }
    if (code == 'en') {
      final done =
          'Deleted $prefsKeysRemoved settings/progress items and '
          '$filesDeleted files/folders'
          '${canceledCount > 0 ? ', and canceled scheduled notifications' : ''}'
          '${downloadsDeleted ? ', and deleted reciter downloads' : ''}'
          '${deviceIdentityCleared ? ', and cleared the anonymous device identity token from secure storage' : ''}'
          '${accountSessionCleared ? ', and cleared the optional account session from secure storage' : ''}.';
      final problems = [
        if (errorsEnglish.isNotEmpty)
          'Failed steps: ${errorsEnglish.join('; ')}',
        ...warningsEnglish,
      ];
      return problems.isEmpty ? done : '$done\n${problems.join('\n')}';
    }
    final done =
        'حُذف $prefsKeysRemoved عنصر إعدادات/تقدم و$filesDeleted '
        'ملفًا/مجلدًا'
        '${canceledCount > 0 ? ' وأُلغيت الإشعارات المجدولة' : ''}'
        '${downloadsDeleted ? ' وحُذفت تنزيلات القراء' : ''}'
        '${deviceIdentityCleared ? ' ومُسح توكن هوية الجهاز المجهولة من المخزن الآمن' : ''}'
        '${accountSessionCleared ? ' ومُسحت جلسة الحساب الاختياري من المخزن الآمن' : ''}.';
    final problems = [
      if (errorsArabic.isNotEmpty) 'فشلت خطوات: ${errorsArabic.join('؛ ')}',
      ...warningsArabic,
    ];
    return problems.isEmpty ? done : '$done\n${problems.join('\n')}';
  }
}

/// مجلدات مستندات التطبيق التي يملكها التطبيق ويشملها «حذف كل
/// البيانات»: تسجيلات التلاوة، الصوت المستورد للمشغل المحلي،
/// الدروس المحلية، وحزم المحتوى المنزلة (ملفاتها ومانيفستها).
/// أي مجلد مستندات جديد يجب أن يُضاف هنا وإلا بقي بعد الحذف
/// الشامل (يحرسه اختبار سجلّ الخصوصية).
const List<String> kWipedDocumentDirs = [
  'recordings',
  'audio',
  'lessons',
  'content_packs',
];

/// حذف كل البيانات المحلية: هوية الجهاز وجلسة الحساب الاختياري
/// من المخزن الآمن، إشعارات
/// مجدولة، تنزيلات قراء، مجلدات [kWipedDocumentDirs] وملفا
/// التصدير/النسخة في مستندات التطبيق، ونسخة تقرير PDF المؤقتة
/// لمشاركة النظام في ذاكرة التطبيق المؤقتة
/// ([kProgressShareTempDirNames])، وكل مفاتيح SharedPreferences
/// (بما فيها الأسرار والمفاتيح غير المعروفة).
///
/// كل خطوة مستقلة: فشل واحدة لا يوقف الباقي ويظهر في التقرير.
/// بعد الحذف على المنسّق إعادة تحميل الحالة في الذاكرة (مثل
/// `LocalStateController`) حتى لا تعود بيانات محذوفة من الذاكرة.
Future<WipeReport> wipeAllLocalData({
  Future<SharedPreferences> Function()? prefsProvider,
  ReciterDownloadManager? manager,
  NotificationPort? notificationPort,
  Future<Directory> Function()? documentsDirectory,
  Future<Directory> Function()? temporaryDirectory,
  DateTime Function()? clock,
  DeviceTokenStore? deviceTokenStore,
  AccountSessionStore? accountSessionStore,
}) async {
  final errors = <String>[];
  final errorsEn = <String>[];
  final errorsId = <String>[];
  final warnings = <String>[
    if (notificationPort == null)
      'الإشعارات المجدولة لم تُلغَ لأن منفذها غير مربوط بهذه الشاشة.',
    if (manager == null)
      'تنزيلات القراء لم تُحذف لأن مديرها غير مربوط بهذه الشاشة.',
    if (deviceTokenStore == null) 'هوية الجهاز (رمز التحليل في المخزن الآمن) لم تُمسح لأن مخزنها غير مربوط بهذه الشاشة.',
    if (accountSessionStore == null) 'جلسة الحساب الاختياري (في المخزن الآمن) لم تُمسح لأن مخزنها غير مربوط بهذه الشاشة.',
  ];
  final warningsEn = <String>[
    if (notificationPort == null) 'Scheduled notifications were not canceled because their port is not connected to this screen.',
    if (manager == null) 'Reciter downloads were not deleted because their manager is not connected to this screen.',
    if (deviceTokenStore == null) 'The device identity (analysis token in secure storage) was not cleared because its store is not connected to this screen.',
    if (accountSessionStore == null) 'The optional account session (in secure storage) was not cleared because its store is not connected to this screen.',
  ];
  final warningsId = <String>[
    if (notificationPort == null) 'Notifikasi terjadwal tidak dibatalkan karena portnya tidak terhubung ke layar ini.',
    if (manager == null) 'Unduhan qari tidak dihapus karena pengelolanya tidak terhubung ke layar ini.',
    if (deviceTokenStore == null) 'Identitas perangkat (token analisis di penyimpanan aman) tidak dihapus karena penyimpanannya tidak terhubung ke layar ini.',
    if (accountSessionStore == null) 'Sesi akun opsional (di penyimpanan aman) tidak dihapus karena penyimpanannya tidak terhubung ke layar ini.',
  ];
  var notificationsCancelled = 0;
  var downloadsDeleted = false;
  var filesDeleted = 0;
  var prefsKeysRemoved = 0;
  var deviceIdentityCleared = false;
  var accountSessionCleared = false;

  // هوية الجهاز أولًا: توكنها سر في مخزن المنصة الآمن لا في
  // SharedPreferences، فمسح مفاتيح prefs وحده كان يتركه حيًا بعد
  // «حذف كل البيانات». المسح يرفع عدّاد الإبطال فيبطل نسخة عميل
  // التحليل في الذاكرة أيضًا (device_identity.dart).
  if (deviceTokenStore != null) {
    try {
      await deviceTokenStore.clear();
      deviceIdentityCleared = true;
    } catch (_) {
      errors.add('تعذّر مسح هوية الجهاز من المخزن الآمن');
      errorsEn.add('Could not clear the device identity from secure storage');
      errorsId.add(
        'Tidak dapat menghapus identitas perangkat dari penyimpanan aman',
      );
    }
  }

  // جلسة الحساب الاختياري بالمثل: توكناها في المخزن الآمن لا في
  // SharedPreferences. المسح يرفع عدّاد إبطال الجلسة فيبطل نسخة
  // متحكم الحساب في الذاكرة أيضًا (account_auth.dart). هذا مسح
  // محلي فقط؛ الحساب على الخادم يبقى (حذفه خادميًا تدفق مستقل في قسم الحساب).
  if (accountSessionStore != null) {
    try {
      await accountSessionStore.clear();
      accountSessionCleared = true;
    } catch (_) {
      errors.add('تعذّر مسح جلسة الحساب الاختياري من المخزن الآمن');
      errorsEn.add(
        'Could not clear the optional account session from secure storage',
      );
      errorsId.add(
        'Tidak dapat menghapus sesi akun opsional dari penyimpanan aman',
      );
    }
  }

  if (notificationPort != null) {
    try {
      for (final id in managedNotificationIds((clock ?? DateTime.now)())) {
        await notificationPort.cancel(id);
        notificationsCancelled++;
      }
    } catch (_) {
      errors.add('تعذّر إلغاء كل الإشعارات المجدولة');
      errorsEn.add('Could not cancel all scheduled notifications');
      errorsId.add('Tidak dapat membatalkan semua notifikasi terjadwal');
    }
  }

  if (manager != null) {
    try {
      await manager.deleteAll();
      downloadsDeleted = true;
    } catch (_) {
      errors.add('تعذّر حذف كل تنزيلات القراء');
      errorsEn.add('Could not delete all reciter downloads');
      errorsId.add('Tidak dapat menghapus semua unduhan qari');
    }
  }

  try {
    final docs =
        await (documentsDirectory ?? getApplicationDocumentsDirectory)();
    // مجلدات التطبيق كلها (تسجيلات، صوت مستورد، دروس محلية، حزم
    // محتوى)، وملفا تصدير العائلة والنسخة الاحتياطية: بيانات
    // شخصية/مختارة لا يجب أن تبقى بعد «حذف الكل».
    for (final name in kWipedDocumentDirs) {
      final dir = Directory('${docs.path}/$name');
      if (await dir.exists()) {
        await dir.delete(recursive: true);
        filesDeleted++;
      }
    }
    for (final name in const [
      'isghaa-family-export.json',
      'isghaa-backup.json',
    ]) {
      final file = File('${docs.path}/$name');
      if (await file.exists()) {
        await file.delete();
        filesDeleted++;
      }
    }
    // تقرير PDF الذي يقع في المستندات عند تعذّر منتقي حفظ النظام
    // (progress_report_export.dart): غير مشفر وقد يضم بيانات
    // عائلة، فلا يبقى بعد «حذف الكل» لمجرد أن اسمه مؤرخ.
    final progressPdf = RegExp(r'^isghaa-progress-\d{8}\.pdf$');
    await for (final entity in docs.list()) {
      if (entity is File &&
          progressPdf.hasMatch(entity.uri.pathSegments.last)) {
        await entity.delete();
        filesDeleted++;
      }
    }
  } catch (_) {
    errors.add('تعذّر حذف ملفات التسجيلات/التصدير من الجهاز');
    errorsEn.add('Could not delete recording/export files from the device');
    errorsId.add('Tidak dapat menghapus berkas rekaman/ekspor dari perangkat');
  }

  try {
    // نسخة تقرير PDF المؤقتة التي تكتبها مشاركة النظام في ذاكرة
    // التطبيق المؤقتة: غير مشفرة وقد تتضمن بيانات عائلة بطلب
    // المستخدم، فلا تبقى بعد «حذف كل البيانات» بحجة أنها مؤقتة.
    final temp = await (temporaryDirectory ?? getTemporaryDirectory)();
    // مجلدنا ومجلد نسخة الحزمة على أندرويد معًا.
    for (final name in kProgressShareTempDirNames) {
      final shareDir = Directory('${temp.path}/$name');
      if (await shareDir.exists()) {
        await shareDir.delete(recursive: true);
        filesDeleted++;
      }
    }
  } catch (_) {
    errors.add('تعذّر حذف نسخة تقرير PDF المؤقتة من ذاكرة التطبيق المؤقتة');
    errorsEn.add(
      'Could not delete the temporary PDF report copy from the app cache',
    );
    errorsId.add(
      'Tidak dapat menghapus salinan sementara laporan PDF dari tembolok aplikasi',
    );
  }

  try {
    final prefs = await (prefsProvider ?? SharedPreferences.getInstance)();
    final keys = prefs.getKeys().toList();
    var removeFailed = false;
    for (final key in keys) {
      // نتيجة false تعني بقاء المفتاح: لا يُحسب محذوفًا ويظهر
      // الفشل في التقرير بدل نجاح كاذب.
      if (await prefs.remove(key)) {
        prefsKeysRemoved++;
      } else {
        removeFailed = true;
      }
    }
    if (removeFailed) {
      throw StateError('prefs remove returned false');
    }
  } catch (_) {
    errors.add('تعذّر حذف الإعدادات والتقدم المحفوظ');
    errorsEn.add('Could not delete saved settings and progress');
    errorsId.add('Tidak dapat menghapus pengaturan dan kemajuan tersimpan');
  }

  return WipeReport(
    prefsKeysRemoved: prefsKeysRemoved,
    downloadsDeleted: downloadsDeleted,
    notificationsCancelled: notificationsCancelled,
    filesDeleted: filesDeleted,
    deviceIdentityCleared: deviceIdentityCleared,
    accountSessionCleared: accountSessionCleared,
    errorsArabic: errors,
    warningsArabic: warnings,
    errorsEnglish: errorsEn,
    warningsEnglish: warningsEn,
    errorsIndonesian: errorsId,
    warningsIndonesian: warningsId,
  );
}
