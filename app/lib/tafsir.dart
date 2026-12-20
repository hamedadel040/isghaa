import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'quran_data.dart' show hafsAyahCounts;

// طبقة بيانات التفسير: «التفسير الميسر» (مجمع الملك فهد لطباعة المصحف
// الشريف) عبر QuranEnc.com، الإصدار 1.0.1، بشروط إعادة نشر المصدر
// (نقل حرفي بلا تعديل + إسناد الناشر والمصدر ورقم الإصدار) —
// انظر assets/tafsir/SOURCE.md. كل شيء يعمل من الـasset المدمج، بلا شبكة.
// ملاحظة للدمج: سجّل الـasset في pubspec.yaml:
//   - assets/tafsir/tafsir_muyassar.json

const tafsirAssetPath = 'assets/tafsir/tafsir_muyassar.json';

/// بيانات مصدر التفسير كما في ملف البيانات، لعرض الإسناد شرطًا
/// من شروط إعادة النشر.
class TafsirSource {
  const TafsirSource({
    required this.title,
    required this.publisher,
    required this.source,
    required this.key,
    required this.version,
    required this.url,
    required this.attribution,
  });

  final String title;
  final String publisher;
  final String source;
  final String key;
  final String version;
  final String url;

  /// سطر الإسناد الجاهز للعرض مع كل تفسير.
  final String attribution;

  /// شروط QuranEnc لإعادة النشر تفرض إسناد الناشر والمصدر
  /// ورقم الإصدار؛ نقص أي حقل أو غيابه عن سطر الإسناد الظاهر
  /// يوقف التحميل بدل عرض تفسير بلا إسناد مكتمل.
  factory TafsirSource.fromJson(Map<String, dynamic> json) {
    String req(String key) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('tafsir source missing "$key"');
      }
      return value;
    }

    final source = TafsirSource(
      title: req('title'),
      publisher: req('publisher'),
      source: req('source'),
      key: req('key'),
      version: req('version'),
      url: req('url'),
      attribution: req('attribution'),
    );
    if (!source.url.startsWith('https://') ||
        !source.url.contains(source.key)) {
      throw FormatException('tafsir source url/key mismatch: ${source.url}');
    }
    for (final marker in [source.title, source.source, source.version]) {
      if (!source.attribution.contains(marker)) {
        throw FormatException(
          'tafsir attribution missing "$marker" (publisher/source/version '
          'attribution is a republication term)',
        );
      }
    }
    return source;
  }
}

/// التفسير كاملًا مربوطًا بالسورة والآية (ترقيم حفص، 1-based،
/// نفس ترقيم assets/quran/quran.json).
class TafsirData {
  TafsirData._(this.source, this._surahs);

  final TafsirSource source;

  /// نصوص التفسير لكل سورة بترتيب آياتها؛ الفهرس 0 = السورة 1.
  final List<List<String>> _surahs;

  static TafsirData? _cached;

  /// مصدر [_cached]: الـbundle الذي قُرئ منه. كاش حزمة محقونة
  /// (seam اختبار/معاينة) كان يُقدَّم لنداء افتراضي لاحق كأنه
  /// asset التطبيق، والعكس: نداء بحزمة أخرى يأخذ كاش الافتراضي
  /// ولا يقرأ حزمته أصلًا. الكاش صالح لمصدره وحده.
  static AssetBundle? _cachedSource;

  /// تحميل جارٍ يُشارَك بين النداءات المتزامنة على المسار
  /// الافتراضي: بدونه كل نداء قبل اكتمال الأول يحلّل 2.53MB
  /// نسخةً إضافية. [bundle] محقون seam اختبار فلا يُشارَك.
  /// و[_generation] يرتفع عند الإخلاء حتى لا يعيد تحميلٌ بدأ
  /// قبله ملءَ الكاش بعد ضغط الذاكرة.
  static Future<TafsirData>? _loading;
  static var _generation = 0;

  static Future<TafsirData> load({AssetBundle? bundle}) {
    final source = bundle ?? rootBundle;
    if (_cached != null && identical(_cachedSource, source)) {
      return Future.value(_cached);
    }
    if (bundle != null) return _load(bundle, _generation);
    final loading = _loading;
    if (loading != null) return loading;
    final future = _load(rootBundle, _generation);
    _loading = future;
    future.then((_) => _forget(future), onError: (_) => _forget(future));
    return future;
  }

  static void _forget(Future<TafsirData> future) {
    if (identical(_loading, future)) _loading = null;
  }

  static Future<TafsirData> _load(AssetBundle assets, int generation) async {
    final raw = await assets.loadString(tafsirAssetPath);
    try {
      final data = parse(raw);
      if (generation == _generation) {
        _cached = data;
        _cachedSource = assets;
      }
      return data;
    } finally {
      // النص الخام (2.53MB) لا يبقى في كاش الـbundle بعد التحليل؛
      // النسخة المحللة في _cached هي المرجع الوحيد.
      assets.evict(tafsirAssetPath);
    }
  }

  /// إخلاء عند ضغط الذاكرة: يُعاد التحليل من الـasset عند
  /// الفتح التالي، والصفحة المفتوحة تحتفظ بمرجعها.
  static void releaseCache() {
    _generation++;
    _cached = null;
    _cachedSource = null;
  }

  @visibleForTesting
  static void clearCacheForTesting() {
    _generation++;
    _cached = null;
    _cachedSource = null;
    _loading = null;
  }

  /// يحلّل ملف البيانات ويتحقق من سلامة بنيته: 114 سورة مرقمة
  /// بالتتابع، ومداخل كل سورة بعدد آياتها بعدّ حفص نفسه
  /// ([hafsAyahCounts])، وكل مدخل نص غير فارغ. فحص المجموع
  /// وحده لا يكفي: زيادة مدخل في سورة ونقصه في أخرى يبقي
  /// المجموع 6236 وينزاح التفسير عن آيته. يرمي
  /// [FormatException] عند أي خلل حتى لا يُعرض تفسير منسوب
  /// لآية غير آيته.
  static TafsirData parse(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('tafsir data is not an object');
    }
    final rawSource = decoded['source'];
    if (rawSource is! Map<String, dynamic>) {
      throw const FormatException('tafsir data missing source block');
    }
    final source = TafsirSource.fromJson(rawSource);
    final entries = decoded['surahs'];
    if (entries is! List || entries.length != 114) {
      throw FormatException(
        'tafsir data must hold 114 surahs, found '
        '${entries is List ? entries.length : entries.runtimeType}',
      );
    }
    final surahs = <List<String>>[];
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry is! Map<String, dynamic> || entry['n'] != i + 1) {
        throw FormatException(
          'tafsir surah out of order at index $i: '
          'n=${entry is Map ? entry['n'] : entry.runtimeType}',
        );
      }
      final rawVerses = entry['verses'];
      if (rawVerses is! List ||
          rawVerses.length != hafsAyahCounts[i] ||
          rawVerses.any((v) => v is! String || v.trim().isEmpty)) {
        throw FormatException(
          'tafsir surah ${i + 1} must hold ${hafsAyahCounts[i]} '
          'entries, found '
          '${rawVerses is List ? rawVerses.length : rawVerses.runtimeType}',
        );
      }
      surahs.add(List.unmodifiable(rawVerses.cast<String>()));
    }
    return TafsirData._(source, List.unmodifiable(surahs));
  }

  int get surahCount => _surahs.length;

  int get totalEntries => _surahs.fold(0, (sum, verses) => sum + verses.length);

  /// عدد مداخل التفسير في سورة (يساوي عدد آياتها)، أو 0 لسورة
  /// خارج 1..114.
  int ayahCount(int surah) =>
      (surah < 1 || surah > _surahs.length) ? 0 : _surahs[surah - 1].length;

  /// نص تفسير آية بعينها حرفيًا كما في المصدر، أو null إن كان
  /// المرجع خارج النطاق (سورة خارج 1..114 أو آية خارج سورتها).
  /// لا يُرجع نصًا بديلًا أو مختصرًا أبدًا.
  String? tafsirFor(int surah, int ayah) {
    if (surah < 1 || surah > _surahs.length) return null;
    final verses = _surahs[surah - 1];
    if (ayah < 1 || ayah > verses.length) return null;
    return verses[ayah - 1];
  }

  bool hasTafsir(int surah, int ayah) => tafsirFor(surah, ayah) != null;

  /// تفسير سورة كاملة بترتيب الآيات، أو قائمة فارغة لسورة خارج النطاق.
  List<String> surahTafsir(int surah) =>
      (surah < 1 || surah > _surahs.length) ? const [] : _surahs[surah - 1];
}
