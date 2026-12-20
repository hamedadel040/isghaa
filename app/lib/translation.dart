import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'pack_content.dart';
import 'quran_data.dart' show hafsAyahCounts;

// طبقة بيانات ترجمات معاني القرآن عبر QuranEnc.com بشروط إعادة
// نشر المصدر (نقل حرفي بلا تعديل + إسناد الناشر والمصدر ورقم
// الإصدار + التحديث لأحدث إصدار) — انظر
// assets/translation/SOURCE.md. الطبعات المدمجة:
//   - الإنجليزية: ترجمة مركز روّاد، الإصدار 1.0.22.
//   - الإندونيسية: ترجمة وزارة الشؤون الدينية الإندونيسية،
//     الإصدار 1.0.1.
//   - التركية: ترجمة مركز روّاد، الإصدار 1.0.4.
//   - الأردية: ترجمة محمد إبراهيم جوناگڑھی بإشراف مركز روّاد،
//     الإصدار 1.1.3 (اتجاه rtl كما يعلنه المصدر).
//   - البنغالية: ترجمة مركز روّاد، الإصدار 1.1.4.
//   - الفرنسية: ترجمة Rashid Ma’ash، الإصدار 1.0.3.
//   - الإسبانية: ترجمة Muhammad Isa Garcia، الإصدار 1.0.2.
//   - الصينية: ترجمة Muhammad Makeen بمراجعة Muhammad
//     Sulaiman وخبراء لغة آخرين، الإصدار 1.0.8 (بلا حواشٍ
//     في المصدر).
//   - اليابانية: ترجمة Saeed Sato بإشراف مركز روّاد،
//     الإصدار 1.0.13.
//   - الروسية: ترجمة مركز روّاد، الإصدار 1.0.1 (غائبة عن
//     قائمة API الترجمات رغم نشرها على الموقع الرسمي وخدمتها
//     في API السور — انظر SOURCE.md).
//   - البرتغالية: ترجمة Dr. Helmi Nasr بإشراف مركز روّاد،
//     الإصدار 1.4.1.
// الترقيم ترقيم حفص نفسه (6236 آية) فيرتبط كل مدخل بآيته في
// assets/quran/quran.json سورةً وآية. الإنجليزية والإندونيسية
// (لغتا الواجهة غير العربية) مضمّنتان فيعملان دون اتصال من أول
// تثبيت؛ بقية الطبعات حزم تُنزَّل عند الطلب (pack_content.dart)
// وغياب حزمتها حالة «نزّلها أولًا» لا بديل من لغة أخرى. ملفات
// assets/ في المستودع مصدر بناء الحزم ولو لم تُضمَّن. الجلب
// والتحديث بأداة tools/fetch_quranenc_translation.py.

/// طبعة ترجمة مدمجة من QuranEnc.com.
enum TranslationEdition {
  english(
    key: 'english_rwwad',
    languageCode: 'en',
    label: 'English',
    assetPath: 'assets/translation/english_rwwad.json',
    isRtl: false,
    isBundled: true,
  ),
  indonesian(
    key: 'indonesian_affairs',
    languageCode: 'id',
    label: 'Bahasa Indonesia',
    assetPath: 'assets/translation/indonesian_affairs.json',
    isRtl: false,
    isBundled: true,
  ),
  turkish(
    key: 'turkish_rwwad',
    languageCode: 'tr',
    label: 'Türkçe',
    assetPath: 'assets/translation/turkish_rwwad.json',
    isRtl: false,
  ),
  urdu(
    key: 'urdu_junagarhi',
    languageCode: 'ur',
    label: 'اردو',
    assetPath: 'assets/translation/urdu_junagarhi.json',
    isRtl: true,
    fontFamily: urduFontFamily,
    // رموز لا يحملها النستعليق (أرقام لاتينية في الحواشي مثلًا)
    // تسقط لخط نسخ عربي بدل مربعات.
    fontFamilyFallback: ['Noto Naskh Arabic'],
    // النستعليق متراكب عموديًا وصغير بصريًا: تكبير وارتفاع سطر
    // واسع حتى لا يُقصّ أو تتداخل أسطره.
    textSizeBump: 2,
    textLineHeight: 2.3,
  ),
  bengali(
    key: 'bengali_rwwad',
    languageCode: 'bn',
    label: 'বাংলা',
    assetPath: 'assets/translation/bengali_rwwad.json',
    isRtl: false,
    fontFamily: bengaliFontFamily,
    // الخط المدمج يحمل الكتلة البنغالية وبعض علامات الترقيم
    // فقط (لا فواصل/أقواس لاتينية ولا عربي — انظر
    // assets/fonts/SOURCE.md)، فما خارجه يسقط لخطوط نظام
    // بنغالية ثم نسخ عربي لمقتطفات الحواشي العربية.
    fontFamilyFallback: [
      'Noto Sans Bengali',
      'Kohinoor Bangla',
      'Hind Siliguri',
      'Noto Naskh Arabic',
      'Roboto',
    ],
    // صعود/هبوط الخط نحو 0.92/0.41 من حجمه، وحروف مركّبة
    // متراكبة: ارتفاع 1.6 يمنع قصّها دون تباعد مفرط.
    textLineHeight: 1.6,
  ),
  french(
    key: 'french_rashid',
    languageCode: 'fr',
    label: 'Français',
    assetPath: 'assets/translation/french_rashid.json',
    isRtl: false,
  ),
  spanish(
    key: 'spanish_garcia',
    languageCode: 'es',
    label: 'Español',
    assetPath: 'assets/translation/spanish_garcia.json',
    isRtl: false,
  ),
  chinese(
    key: 'chinese_suliman',
    languageCode: 'zh',
    label: '中文',
    assetPath: 'assets/translation/chinese_suliman.json',
    isRtl: false,
    // لا خط صيني مدمج (حجمه كبير): تفضيل خطوط نظام صينية
    // مبسطة للتشكيل الصحيح، وخط الثيم أساسًا لبقية الرموز.
    fontFamilyFallback: [
      'Noto Sans CJK SC',
      'Noto Sans SC',
      'PingFang SC',
      'Microsoft YaHei',
      'Noto Naskh Arabic',
    ],
  ),
  japanese(
    key: 'japanese_saeedsato',
    languageCode: 'ja',
    label: '日本語',
    assetPath: 'assets/translation/japanese_saeedsato.json',
    isRtl: false,
    // لا خط ياباني مدمج (حجمه كبير): تفضيل خطوط نظام يابانية
    // لأشكال الكانجي اليابانية الصحيحة (لا الصينية)، وخط
    // الثيم أساسًا لبقية الرموز.
    fontFamilyFallback: [
      'Noto Sans CJK JP',
      'Noto Sans JP',
      'Hiragino Sans',
      'Yu Gothic',
      'Meiryo',
      'Noto Naskh Arabic',
    ],
  ),
  russian(
    key: 'russian_rwwad',
    languageCode: 'ru',
    label: 'Русский',
    assetPath: 'assets/translation/russian_rwwad.json',
    isRtl: false,
    // لا خط روسي مدمج: خط الثيم/النظام يحمل السيريلية،
    // والسقوط لنسخ عربي لمقتطفات عربية في بعض الحواشي.
    fontFamilyFallback: ['Noto Naskh Arabic'],
  ),
  portuguese(
    key: 'portuguese_nasr',
    languageCode: 'pt',
    label: 'Português',
    assetPath: 'assets/translation/portuguese_nasr.json',
    isRtl: false,
    // لا خط برتغالي مدمج: خط الثيم يحمل اللاتينية بعلاماتها،
    // والسقوط لنسخ عربي لمقتطفات عربية في حاشيتين.
    fontFamilyFallback: ['Noto Naskh Arabic'],
  );

  const TranslationEdition({
    required this.key,
    required this.languageCode,
    required this.label,
    required this.assetPath,
    required this.isRtl,
    this.isBundled = false,
    this.fontFamily,
    this.fontFamilyFallback,
    this.textSizeBump = 0,
    this.textLineHeight,
  });

  /// مفتاح الطبعة عند QuranEnc.com كما في بيانات المصدر.
  final String key;
  final String languageCode;

  /// اسم اللغة بلغتها، لعرضه في مبدّل اللغة.
  final String label;

  /// مسار ملف المصدر في المستودع؛ للمضمّنة هو الـasset نفسه،
  /// ولغيرها مصدر بناء حزمتها واسم ملفها داخلها فقط.
  final String assetPath;

  /// مضمّنة في التطبيق (en/id لغتا الواجهة) فتعمل دون اتصال
  /// من أول تثبيت ويرجع إليها عند غياب/تلف الحزمة؛ غيرها
  /// تُقرأ من حزمتها المنزلة فقط وغيابها «نزّلها أولًا».
  final bool isBundled;

  /// حزمة المحتوى المنزلة المقابلة لهذه الطبعة في الكتالوج
  /// (translation-<رمز اللغة>)، واسم ملفها داخل الحزمة هو اسم
  /// ملف الـasset نفسه. اختبار ربط يتحقق أن كل طبعة تقابل حزمة
  /// موجودة بملف مطابق، فلا ينكسر الربط صامتًا عند إضافة طبعة.
  String get packId => 'translation-$languageCode';
  String get packFileName => assetPath.split('/').last;

  /// اتجاه نص الترجمة كما يعلنه المصدر؛ لا يُخمَّن من اللغة.
  final bool isRtl;

  /// خط مدمج مخصص لنص هذه الطبعة إن احتاجت خطًا بعينه
  /// (الأردية: Nastaliq، البنغالية: Noto Sans Bengali)، وnull
  /// لبقية الطبعات فتأخذ خط الثيم. يُطبَّق على نص الترجمة
  /// وحواشيها واسم لغتها فقط، لا على سطر الإسناد اللاتيني
  /// ولا على واجهة التطبيق.
  final String? fontFamily;

  /// خطوط سقوط لرموز خارج الخط المدمج (ترقيم لاتيني أو
  /// مقتطفات عربية في الحواشي مثلًا).
  final List<String>? fontFamilyFallback;

  /// تكبير حجم نص الطبعة فوق حجم نمط الثيم لخط صغير بصريًا
  /// (النستعليق)، وصفر لغيره.
  final double textSizeBump;

  /// ارتفاع سطر نص الطبعة المناسب لمقاييس خطها المدمج، وnull
  /// لطبعة بلا خط مدمج فتأخذ ارتفاع نمط الثيم كما هو.
  final double? textLineHeight;
}

/// خط النستعليق المدمج لنص الأردية (Noto Nastaliq Urdu 3.009،
/// SIL OFL 1.1 — المصدر والبصمة في assets/fonts/SOURCE.md).
const urduFontFamily = 'NotoNastaliqUrdu';

/// خط البنغالية المدمج لنص الترجمة البنغالية (Noto Sans
/// Bengali 3.011، SIL OFL 1.1 — المصدر والبصمة في
/// assets/fonts/SOURCE.md).
const bengaliFontFamily = 'NotoSansBengali';

/// مسار الطبعة الإنجليزية (الافتراضية) — للتوافق مع المستدعين
/// القدامى؛ الجديد يستخدم [TranslationEdition.assetPath].
const translationAssetPath = 'assets/translation/english_rwwad.json';

/// بيانات مصدر الترجمة، لعرض الإسناد شرطًا من شروط إعادة النشر.
class TranslationSource {
  const TranslationSource({
    required this.title,
    required this.publisher,
    required this.source,
    required this.key,
    required this.version,
    required this.url,
    required this.attribution,
    this.languageCode,
    this.direction,
  });

  final String title;
  final String publisher;
  final String source;
  final String key;
  final String version;
  final String url;

  /// رمز لغة الترجمة واتجاهها كما في بيانات المصدر؛ قد يغيبان في
  /// ملفات أقدم (الطبعة الإنجليزية الأولى) فيُؤخذان من الطبعة.
  final String? languageCode;
  final String? direction;

  /// سطر الإسناد الجاهز للعرض مع كل ترجمة.
  final String attribution;

  /// شروط QuranEnc لإعادة النشر تفرض إسناد الناشر والمصدر ورقم
  /// الإصدار؛ نقص أي حقل أو غياب العنوان/المصدر/الإصدار عن سطر
  /// الإسناد الظاهر يوقف التحليل بدل عرض ترجمة بلا إسناد مكتمل
  /// (نفس قاعدة التفسير). الأنواع الشاذة [FormatException] لا
  /// TypeError من cast، حتى يلتقطها رجوع الحزمة للمضمّن بوصفها
  /// بيانات تالفة لا خطأ برمجيًا.
  factory TranslationSource.fromJson(Map<String, dynamic> json) {
    String req(String key) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('translation source missing "$key"');
      }
      return value;
    }

    String? opt(String key) {
      final value = json[key];
      if (value == null) return null;
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('translation source bad "$key"');
      }
      return value;
    }

    final source = TranslationSource(
      title: req('title'),
      publisher: req('publisher'),
      source: req('source'),
      key: req('key'),
      version: req('version'),
      url: req('url'),
      attribution: req('attribution'),
      languageCode: opt('languageCode'),
      direction: opt('direction'),
    );
    if (!source.url.startsWith('https://') ||
        !source.url.contains(source.key)) {
      throw FormatException(
        'translation source url/key mismatch: ${source.url}',
      );
    }
    // اتجاه غير rtl/ltr (تلف بيانات) لا يمر بوصفه ltr ضمنيًا
    // لمجرد أنه ليس rtl.
    if (source.direction != null &&
        source.direction != 'rtl' &&
        source.direction != 'ltr') {
      throw FormatException(
        'translation source bad direction: ${source.direction}',
      );
    }
    for (final marker in [source.title, source.source, source.version]) {
      if (!source.attribution.contains(marker)) {
        throw FormatException(
          'translation attribution missing "$marker" (publisher/source/'
          'version attribution is a republication term)',
        );
      }
    }
    return source;
  }
}

/// ترجمة آية واحدة وحواشيها كما في المصدر حرفيًا.
class AyahTranslation {
  const AyahTranslation({required this.text, required this.footnotes});

  final String text;

  /// حواشي المصدر (قد تكون فارغة)، منقولة حرفيًا بلا حذف.
  final String footnotes;

  bool get hasFootnotes => footnotes.trim().isNotEmpty;
}

/// الترجمة كاملة مربوطة بالسورة والآية (ترقيم حفص، 1-based).
class TranslationData {
  TranslationData._(this.edition, this.source, this._surahs, this.origin);

  final TranslationEdition edition;
  final TranslationSource source;

  /// من أين قُرئت هذه النسخة فعلًا: حزمة منزلة متحقق منها أم
  /// الـasset المضمّن (غياب/تلف/إصدار أقدم من الحزمة).
  final ContentOrigin origin;
  final List<List<AyahTranslation>> _surahs;

  static final Map<TranslationEdition, TranslationData> _cache = {};

  /// تحميلات جارية تُشارَك بين النداءات المتزامنة لنفس المفتاح
  /// على المسار الافتراضي: بدونها كل نداء قبل اكتمال الأول
  /// يقرأ الحزمة/الـasset ويحلّل حتى 5.9MB نسخةً إضافية. حقن
  /// [bundle]/[packSource] seam اختبار فلا يُشارَك. و[_generation]
  /// يرتفع عند الإخلاء حتى لا يعيد تحميلٌ بدأ قبله ملءَ الكاش.
  static final Map<TranslationEdition, Future<TranslationData>> _loading = {};
  static var _generation = 0;

  /// تحميل كسول لطبعة واحدة عند فتحها فقط: من حزمتها المنزلة
  /// إن وُجدت مثبتة سليمة بإصدار الكتالوج (بصمة متحقق منها وخط
  /// محمّل، انظر [PackContentSource.readPackText])، وإلا رجوع
  /// آمن للـasset المضمّن للمضمّنة (en/id) عند غياب الحزمة أو
  /// تلفها أو فشل تحليل نصها، و[PackRequiredException] لغير
  /// المضمّنة حتى تعرض الواجهة تنزيل حزمتها بحجمها. الكاش
  /// يحتفظ بأحدث طبعة محللة فقط (كل طبعة
  /// نحو 1MB خامًا) بدل تراكم كل الطبعات في الذاكرة؛ الصفحة
  /// المفتوحة تحتفظ بمرجعها، وإعادة فتح طبعة مُخلاة تعيد
  /// قراءتها. [bundle] محقون يعني بيئة اختبار/معاينة فلا تُقرأ
  /// حزمة إلا إن حُقن [packSource] صراحة معه.
  static Future<TranslationData> load(
    TranslationEdition edition, {
    AssetBundle? bundle,
    PackContentSource? packSource,
  }) {
    final cached = _cache[edition];
    if (cached != null) return Future.value(cached);
    if (bundle != null || packSource != null) {
      return _load(
        edition,
        bundle: bundle,
        packSource: packSource,
        generation: _generation,
      );
    }
    final loading = _loading[edition];
    if (loading != null) return loading;
    final future = _load(edition, generation: _generation);
    _loading[edition] = future;
    future.then(
      (_) => _forget(edition, future),
      onError: (_) => _forget(edition, future),
    );
    return future;
  }

  static void _forget(
    TranslationEdition edition,
    Future<TranslationData> future,
  ) {
    if (identical(_loading[edition], future)) _loading.remove(edition);
  }

  static Future<TranslationData> _load(
    TranslationEdition edition, {
    AssetBundle? bundle,
    PackContentSource? packSource,
    required int generation,
  }) async {
    final source =
        packSource ?? (bundle == null ? PackContentSource.shared : null);
    if (source != null) {
      final packText = await source.readPackText(
        edition.packId,
        edition.packFileName,
      );
      if (packText != null) {
        try {
          final data = parse(
            packText,
            edition: edition,
            origin: ContentOrigin.downloadedPack,
          );
          if (generation == _generation) {
            _cache
              ..clear()
              ..[edition] = data;
          }
          return data;
        } catch (_) {
          // نص حزمة لا يصلح للعرض رغم بصمته (خلل نشر مثلًا):
          // رجوع للمضمّن إن وُجد بدل صفحة خطأ، ولا يُعرض
          // الناقص؛ وغير المضمّنة «نزّلها أولًا» أدناه.
        }
      }
    }
    if (bundle == null && !edition.isBundled) {
      // غير مضمّنة ولا حزمة سليمة: حالة مهيكلة لا محاولة قراءة
      // asset غير موجود ولا بديل من طبعة أخرى. [bundle] محقون
      // seam اختبار يزوّد الملفات صراحة فيُقرأ منه كما كان.
      throw PackRequiredException(edition.packId);
    }
    final assets = bundle ?? rootBundle;
    final raw = await assets.loadString(edition.assetPath);
    try {
      final data = parse(raw, edition: edition);
      if (generation == _generation) {
        _cache
          ..clear()
          ..[edition] = data;
      }
      return data;
    } finally {
      assets.evict(edition.assetPath);
    }
  }

  @visibleForTesting
  static int get cachedCountForTesting => _cache.length;

  /// إخلاء عند ضغط الذاكرة: الطبعة المحللة الوحيدة المحتجزة
  /// (الأردية وحدها نحو 5.9MB خامًا) تُسقط ويُعاد تحميلها عند
  /// الفتح التالي؛ الصفحة المفتوحة تحتفظ بمرجعها.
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

  /// يحلّل ملف البيانات ويتحقق من سلامته: مفتاح المصدر يطابق
  /// الطبعة المطلوبة، و114 سورة مرقمة بالتتابع مداخل كل منها
  /// بعدد آياتها بعدّ حفص نفسه ([hafsAyahCounts]؛ المجموع
  /// وحده لا يمنع انزياح مدخل بين سورتين)، ولا ترجمة فارغة.
  /// يرمي [FormatException] عند أي خلل حتى لا تُعرض ترجمة
  /// منسوبة لآية غير آيتها أو لغة غير لغتها.
  static TranslationData parse(
    String raw, {
    TranslationEdition edition = TranslationEdition.english,
    ContentOrigin origin = ContentOrigin.bundled,
  }) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('translation data is not an object');
    }
    final json = decoded;
    final rawSource = json['source'];
    if (rawSource is! Map<String, dynamic>) {
      throw const FormatException('translation data missing source block');
    }
    final source = TranslationSource.fromJson(rawSource);
    if (source.key != edition.key) {
      throw FormatException(
        'translation data key ${source.key} does not match ${edition.key}',
      );
    }
    if (source.languageCode != null &&
        source.languageCode != edition.languageCode) {
      throw FormatException(
        'translation language ${source.languageCode} does not match '
        '${edition.languageCode}',
      );
    }
    if (source.direction != null &&
        (source.direction == 'rtl') != edition.isRtl) {
      throw FormatException(
        'translation direction ${source.direction} does not match '
        'edition ${edition.key}',
      );
    }
    final entries = json['surahs'];
    if (entries is! List || entries.length != 114) {
      throw FormatException(
        'translation data must hold 114 surahs, found '
        '${entries is List ? entries.length : entries.runtimeType}',
      );
    }
    final surahs = <List<AyahTranslation>>[];
    var total = 0;
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry is! Map<String, dynamic> || entry['n'] != i + 1) {
        throw FormatException(
          'translation surah out of order at index $i: '
          'n=${entry is Map ? entry['n'] : entry.runtimeType}',
        );
      }
      final rawVerses = entry['verses'];
      if (rawVerses is! List) {
        throw FormatException('translation surah ${i + 1} has no verses');
      }
      final verses = <AyahTranslation>[];
      for (final v in rawVerses) {
        if (v is! Map<String, dynamic>) {
          throw FormatException('translation surah ${i + 1} bad entry');
        }
        final text = v['t'];
        final footnotes = v['f'];
        if (text is! String || text.trim().isEmpty || footnotes is! String) {
          throw FormatException('translation surah ${i + 1} has empty entry');
        }
        verses.add(AyahTranslation(text: text, footnotes: footnotes));
      }
      if (verses.length != hafsAyahCounts[i]) {
        throw FormatException(
          'translation surah ${i + 1} must hold ${hafsAyahCounts[i]} '
          'entries, found ${verses.length}',
        );
      }
      total += verses.length;
      surahs.add(List.unmodifiable(verses));
    }
    if (total != 6236) {
      throw FormatException(
        'translation data must hold 6236 entries, found $total',
      );
    }
    return TranslationData._(
      edition,
      source,
      List.unmodifiable(surahs),
      origin,
    );
  }

  int get surahCount => _surahs.length;

  int get totalEntries => _surahs.fold(0, (sum, verses) => sum + verses.length);

  int ayahCount(int surah) =>
      (surah < 1 || surah > _surahs.length) ? 0 : _surahs[surah - 1].length;

  /// ترجمة آية بعينها حرفيًا، أو null خارج النطاق. لا يُرجع بديلًا.
  AyahTranslation? translationFor(int surah, int ayah) {
    if (surah < 1 || surah > _surahs.length) return null;
    final verses = _surahs[surah - 1];
    if (ayah < 1 || ayah > verses.length) return null;
    return verses[ayah - 1];
  }

  /// ترجمة سورة كاملة بترتيب الآيات، أو قائمة فارغة خارج النطاق.
  List<AyahTranslation> surahTranslation(int surah) =>
      (surah < 1 || surah > _surahs.length) ? const [] : _surahs[surah - 1];
}
