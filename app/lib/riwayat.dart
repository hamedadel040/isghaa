import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'pack_content.dart';

// طبقة بيانات روايات ورش وقالون عن نافع والدوري عن أبي عمرو
// (قراءة يدوية فقط): نص مجمع الملك فهد لطباعة المصحف الشريف
// (KFGQPC) Uthmanic Data وخطوطه، دون أي تعديل — ورش وقالون
// الإصدار 0.10، والدوري الإصدار 0.09. انظر
// assets/riwayat/SOURCE.md للترخيص (استخدام/نسخ/توزيع مجانًا،
// دون بيع أو تعديل، مع الإسناد).
//
// التصحيح بالذكاء الاصطناعي لحفص فقط: هذه الطبقة للقراءة اليدوية،
// ولا تُمرَّر نصوصها إلى نموذج التصحيح أبدًا، حتى لا تُخطَّأ قراءة
// صحيحة برواية أخرى. ترقيم الآيات هنا بعدّ الرواية نفسها (ورش
// وقالون 6214 آية، والدوري 6217) ويختلف عن ترقيم حفص في مواضع،
// فلا يُربط رقم آية هنا برقمها في حفص ولا برقمها في رواية أخرى.
//
// النصوص والخطوط غير مضمّنة في التطبيق (حزم عند الطلب،
// ملفات assets/ مصدر بنائها في المستودع): القراءة من حزمة
// الرواية المنزلة إن وُجدت مثبتة سليمة بإصدار الكتالوج (نصًا
// وخطًا محمّلًا ديناميكيًا)، وغيابها/تلفها حالة «نزّلها أولًا»
// مهيكلة لا نص حفص ولا رواية أخرى بديلًا (pack_content.dart).

/// عدد آيات كل سورة بعدّ ورش وقالون (متطابقان في بيانات
/// المجمع بالمشروع، مجموعه 6214)؛ مشتق آليًا من ملفي
/// `assets/riwayat/warsh.json` و`qaloon.json` ويحرسه اختبار
/// ضدهما. فحص المجموع وحده لا يمنع انزياح آية بين سورتين.
const _warshQaloonAyahCounts = <int>[
  7,
  285,
  200,
  175,
  122,
  167,
  206,
  76,
  130,
  109,
  121,
  111,
  44,
  54,
  99,
  128,
  110,
  105,
  99,
  134,
  111,
  76,
  119,
  62,
  77,
  226,
  95,
  88,
  69,
  59,
  33,
  30,
  73,
  54,
  46,
  82,
  182,
  86,
  72,
  84,
  53,
  50,
  89,
  56,
  36,
  34,
  39,
  29,
  18,
  45,
  60,
  47,
  61,
  55,
  77,
  99,
  28,
  21,
  24,
  13,
  14,
  11,
  11,
  18,
  12,
  12,
  31,
  52,
  52,
  44,
  30,
  28,
  18,
  55,
  39,
  31,
  50,
  40,
  45,
  42,
  29,
  19,
  36,
  25,
  22,
  17,
  19,
  26,
  32,
  20,
  15,
  21,
  11,
  8,
  8,
  20,
  5,
  8,
  9,
  11,
  10,
  8,
  3,
  9,
  5,
  5,
  6,
  3,
  6,
  3,
  5,
  4,
  5,
  6,
];

/// عدد آيات كل سورة بعدّ الدوري (مجموعه 6217)، مشتق آليًا من
/// `assets/riwayat/doori.json` ويحرسه اختبار ضده.
const _dooriAyahCounts = <int>[
  7,
  285,
  200,
  175,
  122,
  167,
  206,
  76,
  130,
  109,
  122,
  111,
  44,
  54,
  99,
  128,
  110,
  105,
  98,
  134,
  111,
  76,
  119,
  62,
  77,
  227,
  95,
  88,
  69,
  60,
  33,
  30,
  73,
  54,
  45,
  82,
  182,
  86,
  72,
  84,
  53,
  50,
  89,
  56,
  36,
  34,
  39,
  29,
  18,
  45,
  60,
  47,
  61,
  55,
  77,
  99,
  28,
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
  30,
  28,
  20,
  56,
  39,
  31,
  50,
  40,
  45,
  42,
  29,
  19,
  36,
  25,
  22,
  16,
  19,
  26,
  32,
  20,
  16,
  21,
  11,
  8,
  8,
  20,
  5,
  8,
  8,
  11,
  10,
  8,
  3,
  9,
  5,
  5,
  6,
  3,
  6,
  3,
  5,
  4,
  5,
  6,
];

/// الروايات المتاحة للقراءة اليدوية في هذه الطبقة.
enum Riwaya {
  warsh(
    'ورش عن نافع',
    'Warsh from Nafi',
    'Warsy dari Nafi',
    assetPath: 'assets/riwayat/warsh.json',
    fontFamily: 'KFGQPCWarsh',
    expectedAyahs: 6214,
    ayahCounts: _warshQaloonAyahCounts,
  ),
  qaloon(
    'قالون عن نافع',
    'Qalun from Nafi',
    'Qalun dari Nafi',
    assetPath: 'assets/riwayat/qaloon.json',
    fontFamily: 'KFGQPCQaloon',
    expectedAyahs: 6214,
    ayahCounts: _warshQaloonAyahCounts,
  ),
  doori(
    'الدوري عن أبي عمرو',
    'al-Duri from Abu Amr',
    'ad-Duri dari Abu Amr',
    assetPath: 'assets/riwayat/doori.json',
    fontFamily: 'KFGQPCDoori',
    expectedAyahs: 6217,
    ayahCounts: _dooriAyahCounts,
  );

  const Riwaya(
    this.label,
    this.englishLabel,
    this.indonesianLabel, {
    required this.assetPath,
    required this.fontFamily,
    required this.expectedAyahs,
    required this.ayahCounts,
  });

  final String label;
  final String englishLabel;
  final String indonesianLabel;

  /// مسار ملف المصدر في المستودع (مصدر بناء الحزمة واسم
  /// ملف نصها داخلها)؛ غير مضمّن في التطبيق.
  final String assetPath;

  /// الروايات حزم عند الطلب كلها: قراءة يدوية اختيارية،
  /// وحفص المضمّن هو الأساس دون اتصال.
  bool get isBundled => false;

  /// حزمة المحتوى المنزلة المقابلة لهذه الرواية في الكتالوج
  /// (riwaya-<الاسم>)، واسم ملف نصها داخل الحزمة هو اسم ملف
  /// الـasset نفسه. اختبار ربط يتحقق أن كل رواية تقابل حزمة
  /// موجودة بملف وخط مطابقين.
  String get packId => 'riwaya-$name';
  String get packFileName => assetPath.split('/').last;

  /// اسم الرواية بلغة الواجهة (كود نصي حتى يبقى ملف البيانات بلا i18n).
  String labelForCode(String code) => switch (code) {
    'en' => englishLabel,
    'id' => indonesianLabel,
    _ => label,
  };

  /// خط المجمع الخاص بالرواية؛ النص مضبوط عليه ولا يُعرض بخط حفص.
  final String fontFamily;

  /// مجموع الآيات بعدّ هذه الرواية في بيانات المجمع؛ يتحقق منه
  /// التحليل حتى لا يُعرض نص ناقص أو مخلوط برواية أخرى.
  final int expectedAyahs;

  /// عدد آيات كل سورة بعدّ هذه الرواية نفسه؛ يتحقق منه التحليل
  /// سورةً سورة حتى لا تنزاح آية عن سورتها مع سلامة المجموع.
  final List<int> ayahCounts;

  /// التصحيح الذكي لحفص فقط حاليًا؛ هذه الروايات قراءة يدوية.
  bool get aiCorrectionAvailable => false;
}

/// بيانات مصدر نص الرواية، لعرض الإسناد شرطًا من شروط المجمع.
class RiwayaSource {
  const RiwayaSource({
    required this.title,
    required this.publisher,
    required this.key,
    required this.version,
    required this.url,
    required this.fontFamily,
    required this.attribution,
  });

  final String title;
  final String publisher;
  final String key;
  final String version;
  final String url;
  final String fontFamily;
  final String attribution;

  factory RiwayaSource.fromJson(Map<String, dynamic> json) {
    String field(String name) {
      final value = json[name];
      if (value is String && value.trim().isNotEmpty) return value;
      throw FormatException('riwaya source.$name: expected non-empty string');
    }

    return RiwayaSource(
      title: field('title'),
      publisher: field('publisher'),
      key: field('key'),
      version: field('version'),
      url: field('url'),
      fontFamily: field('fontFamily'),
      attribution: field('attribution'),
    );
  }
}

class RiwayaSurah {
  const RiwayaSurah({
    required this.number,
    required this.nameAr,
    required this.nameEn,
    required this.verses,
  });

  final int number;

  /// اسم السورة كما في بيانات المجمع.
  final String nameAr;
  final String nameEn;

  /// نصوص الآيات حرفيًا كما في المصدر (تشمل علامة رقم الآية في
  /// آخر كل آية كما أصدرها المجمع)، بترتيب آيات الرواية.
  final List<String> verses;

  int get ayahCount => verses.length;
}

/// نص رواية كاملة مربوطًا بالسورة والآية بترقيم الرواية نفسها
/// (1-based).
class RiwayaData {
  RiwayaData._(this.riwaya, this.source, this.surahs, this.origin);

  final Riwaya riwaya;
  final RiwayaSource source;

  /// من أين قُرئت هذه النسخة فعلًا: حزمة منزلة متحقق منها أم
  /// الـasset المضمّن (غياب/تلف/إصدار أقدم من الحزمة).
  final ContentOrigin origin;
  final List<RiwayaSurah> surahs;

  static final Map<Riwaya, RiwayaData> _cache = {};

  /// تحميلات جارية تُشارَك بين النداءات المتزامنة لنفس المفتاح
  /// على المسار الافتراضي: بدونها كل نداء قبل اكتمال الأول
  /// يقرأ الحزمة/الـasset ويحلّل نحو 1.5MB نسخةً إضافية. حقن
  /// [bundle]/[packSource] seam اختبار فلا يُشارَك. و[_generation]
  /// يرتفع عند الإخلاء حتى لا يعيد تحميلٌ بدأ قبله ملءَ الكاش.
  static final Map<Riwaya, Future<RiwayaData>> _loading = {};
  static var _generation = 0;

  /// تحميل كسول لرواية واحدة عند فتحها فقط: من حزمتها المنزلة
  /// إن وُجدت مثبتة سليمة بإصدار الكتالوج (بصمة متحقق منها وخط
  /// الرواية محمّل من الحزمة)، وغيابها أو تلفها أو فشل تحليل
  /// نصها [PackRequiredException] تعرض الواجهة به تنزيل
  /// الحزمة بحجمها — ولا يُعرض نص حفص أو رواية أخرى بديلًا
  /// أبدًا، ولا نص الرواية بخط غير خطها. الكاش يحتفظ بأحدث
  /// رواية محللة فقط (كل رواية نحو 1.5MB خامًا): التنقل بين
  /// الروايات الثلاث لا يراكمها كلها في الذاكرة، والصفحة
  /// المفتوحة تحتفظ بمرجعها فلا تتأثر بإخلاء الكاش. [bundle]
  /// محقون يعني بيئة اختبار/معاينة فلا تُقرأ حزمة إلا إن حُقن
  /// [packSource] صراحة معه.
  static Future<RiwayaData> load(
    Riwaya riwaya, {
    AssetBundle? bundle,
    PackContentSource? packSource,
  }) {
    // حقن الاختبار/المعاينة يتجاوز الكاش قراءة وكتابة: كاش
    // الإنتاج لا يخفي بيانات محقونة، وبيانات محقونة لا تلوثه.
    if (bundle != null || packSource != null) {
      return _load(
        riwaya,
        bundle: bundle,
        packSource: packSource,
        generation: _generation,
        cacheResult: false,
      );
    }
    final cached = _cache[riwaya];
    if (cached != null) return Future.value(cached);
    final loading = _loading[riwaya];
    if (loading != null) return loading;
    final future = _load(riwaya, generation: _generation);
    _loading[riwaya] = future;
    future.then(
      (_) => _forget(riwaya, future),
      onError: (_) => _forget(riwaya, future),
    );
    return future;
  }

  static void _forget(Riwaya riwaya, Future<RiwayaData> future) {
    if (identical(_loading[riwaya], future)) _loading.remove(riwaya);
  }

  static Future<RiwayaData> _load(
    Riwaya riwaya, {
    AssetBundle? bundle,
    PackContentSource? packSource,
    required int generation,
    bool cacheResult = true,
  }) async {
    final source =
        packSource ?? (bundle == null ? PackContentSource.shared : null);
    if (source != null) {
      final packText = await source.readPackText(
        riwaya.packId,
        riwaya.packFileName,
      );
      if (packText != null) {
        try {
          final data = parse(
            riwaya,
            packText,
            origin: ContentOrigin.downloadedPack,
          );
          if (cacheResult && generation == _generation) {
            _cache
              ..clear()
              ..[riwaya] = data;
          }
          return data;
        } catch (_) {
          // نص حزمة لا يصلح للعرض رغم بصمته: «نزّلها أولًا»
          // أدناه بدل صفحة خطأ أو نص رواية أخرى.
        }
      }
    }
    if (bundle == null && !riwaya.isBundled) {
      // لا حزمة سليمة ولا مضمّن: حالة مهيكلة لا قراءة asset
      // غير موجود. [bundle] محقون seam اختبار يزوّد الملفات
      // صراحة فيُقرأ منه كما كان.
      throw PackRequiredException(riwaya.packId);
    }
    final assets = bundle ?? rootBundle;
    final raw = await assets.loadString(riwaya.assetPath);
    try {
      final data = parse(riwaya, raw);
      if (cacheResult && generation == _generation) {
        _cache
          ..clear()
          ..[riwaya] = data;
      }
      return data;
    } finally {
      assets.evict(riwaya.assetPath);
    }
  }

  @visibleForTesting
  static int get cachedCountForTesting => _cache.length;

  /// إخلاء عند ضغط الذاكرة: الرواية المحللة الوحيدة المحتجزة
  /// تُسقط ويُعاد تحميلها عند الفتح التالي.
  static void releaseCache() {
    _generation++;
    _cache.clear();
  }

  @visibleForTesting
  static void clearCacheForTesting() {
    _generation++;
    _cache.clear();
    _loading.clear();
  }

  /// يحلّل ملف البيانات ويتحقق من سلامته: 114 سورة مرقمة بالتتابع،
  /// آيات كل منها بعددها بعدّ الرواية نفسها ([Riwaya.ayahCounts])
  /// ومجموعها [Riwaya.expectedAyahs]، ولا آية فارغة. يرمي
  /// [FormatException] عند أي خلل.
  static RiwayaData parse(
    Riwaya riwaya,
    String raw, {
    ContentOrigin origin = ContentOrigin.bundled,
  }) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('riwaya data: expected a JSON object');
    }
    final json = decoded;
    final rawSource = json['source'];
    if (rawSource is! Map<String, dynamic>) {
      throw const FormatException('riwaya data.source: expected an object');
    }
    final source = RiwayaSource.fromJson(rawSource);
    if (source.key != riwaya.name) {
      throw FormatException(
        'riwaya data key ${source.key} does not match ${riwaya.name}',
      );
    }
    // النص مضبوط على خط روايته: بيانات تعلن خطًا آخر مخلوطة أو
    // تالفة، وعرضها بخط الرواية المعلنة يفسد رسمها.
    if (source.fontFamily != riwaya.fontFamily) {
      throw FormatException(
        'riwaya ${riwaya.name} data font ${source.fontFamily} does not '
        'match ${riwaya.fontFamily}',
      );
    }
    final entries = json['surahs'];
    if (entries is! List<dynamic> || entries.length != 114) {
      throw FormatException(
        'riwaya data must hold 114 surahs, found '
        '${entries is List ? entries.length : entries.runtimeType}',
      );
    }
    final surahs = <RiwayaSurah>[];
    var total = 0;
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry is! Map<String, dynamic>) {
        throw FormatException('riwaya surah ${i + 1}: expected an object');
      }
      if (entry['n'] != i + 1) {
        throw FormatException(
          'riwaya surah out of order at index $i: n=${entry['n']}',
        );
      }
      final rawVerses = entry['verses'];
      if (rawVerses is! List<dynamic> ||
          rawVerses.length != riwaya.ayahCounts[i]) {
        throw FormatException(
          'riwaya ${riwaya.name} surah ${i + 1} must hold '
          '${riwaya.ayahCounts[i]} ayahs, found '
          '${rawVerses is List ? rawVerses.length : rawVerses.runtimeType}',
        );
      }
      final verses = <String>[
        for (final verse in rawVerses)
          if (verse is String && verse.trim().isNotEmpty)
            verse
          else
            throw FormatException(
              'riwaya surah ${i + 1} has a non-text or empty verse',
            ),
      ];
      final nameAr = entry['nameAr'];
      final nameEn = entry['nameEn'];
      if (nameAr is! String ||
          nameAr.trim().isEmpty ||
          nameEn is! String ||
          nameEn.trim().isEmpty) {
        throw FormatException('riwaya surah ${i + 1} has empty names');
      }
      total += verses.length;
      surahs.add(
        RiwayaSurah(
          number: i + 1,
          nameAr: nameAr,
          nameEn: nameEn,
          verses: List.unmodifiable(verses),
        ),
      );
    }
    if (total != riwaya.expectedAyahs) {
      throw FormatException(
        'riwaya ${riwaya.name} data must hold ${riwaya.expectedAyahs} '
        'ayahs, found $total',
      );
    }
    return RiwayaData._(riwaya, source, List.unmodifiable(surahs), origin);
  }

  int get totalAyahs => surahs.fold(0, (sum, s) => sum + s.ayahCount);

  RiwayaSurah? surah(int number) =>
      (number < 1 || number > surahs.length) ? null : surahs[number - 1];

  /// نص آية بترقيم الرواية حرفيًا، أو null خارج النطاق. لا يُرجع
  /// نص حفص ولا أي بديل أبدًا.
  String? ayahText(int surah, int ayah) {
    final s = this.surah(surah);
    if (s == null || ayah < 1 || ayah > s.ayahCount) return null;
    return s.verses[ayah - 1];
  }
}
