import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'text_preview.dart';

// Local Quran data layer. Text: Tanzil Uthmani v1.1 (CC BY 3.0),
// see assets/quran/SOURCE.md. Everything loads from the bundled asset;
// no network is needed.

/// Bundled mushaf asset, shared with the unified-search background
/// builder (which reads the raw text and parses it off the UI isolate).
const quranAssetPath = 'assets/quran/quran.json';

/// عدد آيات كل سورة بعدّ حفص (مجموعه 6236)، مطابق لبيانات
/// Tanzil المضمّنة ويحرسه اختبار ضدها. التعريف الوحيد الذي
/// تتحقق به طبقات مرتبطة بترقيم حفص (تفسير/ترجمات/مواضع محفوظة)
/// من أن مداخل كل سورة بعدد آياتها نفسه، فلا ينزاح مدخل عن
/// آيته إن زاد عدد سورة ونقص أخرى وبقي المجموع سليمًا.
const hafsAyahCounts = <int>[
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

// فحوص نوع صريحة لبيانات المصحف: ملف تالف/مخلوط يجب أن يفشل
// عند التحليل بـ[FormatException] واضحة، لا أن يتسرب نوع خاطئ
// (cast كسول لقائمة الآيات مثلًا) فينهار البحث أو القارئ لاحقًا
// بعيدًا عن السبب، ولا أن تُعرض آية ناقصة كأنها سليمة.
Map<String, dynamic> _jsonMap(String raw, String what) =>
    _jsonMapValue(jsonDecode(raw), what);

Map<String, dynamic> _jsonMapValue(Object? value, String what) {
  if (value is Map<String, dynamic>) return value;
  throw FormatException('$what: expected a JSON object');
}

List<dynamic> _jsonList(Object? value, String what) {
  if (value is List<dynamic>) return value;
  throw FormatException('$what: expected a JSON list');
}

String _jsonString(Object? value, String what) {
  if (value is String && value.trim().isNotEmpty) return value;
  throw FormatException('$what: expected a non-empty string');
}

int _jsonInt(Object? value, String what) {
  if (value is int) return value;
  throw FormatException('$what: expected an integer');
}

/// نوع السورة كما في بيانات تنزيل تمامًا: قيمة أخرى تلف لا
/// «مدنية» افتراضيًا، وإلا عُرضت سورة مكية مدنيةً صامتًا.
bool _jsonIsMeccan(Object? value, String what) {
  if (value == 'Meccan') return true;
  if (value == 'Medinan') return false;
  throw FormatException('$what: unknown surah type value');
}

/// ترتيب النزول ١..١١٤؛ خارجه تلف لا رقم يُعرض في القارئ
/// والاختبارات كأنه حقيقة.
int _jsonRevelationOrder(Object? value, String what) {
  final order = _jsonInt(value, what);
  if (order < 1 || order > 114) {
    throw FormatException('$what: revelation order must be 1..114');
  }
  return order;
}

class Surah {
  const Surah({
    required this.number,
    required this.name,
    required this.transliteration,
    required this.englishName,
    required this.isMeccan,
    required this.revelationOrder,
    required this.verses,
  });

  final int number;
  final String name;
  final String transliteration;
  final String englishName;
  final bool isMeccan;
  final int revelationOrder;
  final List<String> verses;

  int get ayahCount => verses.length;
  String get typeLabel => isMeccan ? 'مكية' : 'مدنية';
}

/// بيانات سورة وصفية فقط، بلا نص الآيات: ما تحتاجه شاشة البدء
/// (اسم السورة وعدد آياتها) دون تحليل المصحف كاملًا.
class SurahMeta {
  const SurahMeta({
    required this.number,
    required this.name,
    required this.transliteration,
    required this.englishName,
    required this.isMeccan,
    required this.revelationOrder,
    required this.ayahCount,
  });

  final int number;
  final String name;
  final String transliteration;
  final String englishName;
  final bool isMeccan;
  final int revelationOrder;
  final int ayahCount;
}

/// فهرس سور مضغوط (`assets/quran/surah_index.json`، نحو 15KB مقابل
/// 1.39MB للمصحف كاملًا) مشتق آليًا من بيانات Tanzil الوصفية نفسها
/// بأداة `tools/build_surah_index.py`؛ انظر `assets/quran/SOURCE.md`.
/// شاشة البدء تقرأه بدل تحليل كل الآيات لمجرد عرض اسم سورة،
/// والنص الكامل يُحمَّل كسولًا عند فتح القارئ فعلًا.
class SurahIndex {
  SurahIndex._(this.surahs);

  final List<SurahMeta> surahs;

  static SurahIndex? _cached;

  /// تحميل جارٍ يُشارَك بين النداءات المتزامنة: بدونه كل نداء
  /// قبل اكتمال الأول يقرأ الـasset ويحلّله نسخةً إضافية.
  static Future<SurahIndex>? _loading;

  static Future<SurahIndex> load() {
    if (_cached != null) return Future.value(_cached);
    final loading = _loading;
    if (loading != null) return loading;
    final future = _load();
    _loading = future;
    future.then((_) => _forget(future), onError: (_) => _forget(future));
    return future;
  }

  static void _forget(Future<SurahIndex> future) {
    if (identical(_loading, future)) _loading = null;
  }

  /// للاختبارات: تحميل بدأ في منطقة زمن وهمي لاختبار سابق قد
  /// لا يكتمل أبدًا في الاختبار التالي فيعلّق كل من يشاركه.
  static void clearCacheForTesting() {
    _cached = null;
    _loading = null;
  }

  static Future<SurahIndex> _load() async {
    final raw = await rootBundle.loadString('assets/quran/surah_index.json');
    try {
      return _cached = parse(raw);
    } finally {
      // لا نحتفظ بالنص الخام في كاش rootBundle بعد التحليل؛
      // النسخة المحللة في _cached هي ما يُستخدم.
      rootBundle.evict('assets/quran/surah_index.json');
    }
  }

  static SurahIndex parse(String raw) {
    final json = _jsonMap(raw, 'surah_index');
    final entries = _jsonList(json['surahs'], 'surah_index.surahs');
    final seenOrders = <int>{};
    final surahs = <SurahMeta>[
      for (var i = 0; i < entries.length; i++)
        () {
          final s = _jsonMapValue(entries[i], 'surah_index.surahs[$i]');
          final ayahCount = _jsonInt(s['ayas'], 'surah_index ayas');
          // العدد بعدّ حفص نفسه: فهرس منزاح العدد (سورة زادت
          // وأخرى نقصت) تلف لا رقم يُعرض أو تُبنى عليه ملاحة
          // تفسير، ولو بقي المجموع سليمًا.
          if (i >= hafsAyahCounts.length || ayahCount != hafsAyahCounts[i]) {
            throw FormatException(
              'surah_index: surah ${i + 1} ayas $ayahCount != '
              '${i < hafsAyahCounts.length ? hafsAyahCounts[i] : 'none'}',
            );
          }
          final order = _jsonRevelationOrder(s['order'], 'surah_index order');
          if (!seenOrders.add(order)) {
            throw FormatException(
              'surah_index: duplicate revelation order $order',
            );
          }
          return SurahMeta(
            number: _jsonInt(s['n'], 'surah_index n'),
            name: _jsonString(s['name'], 'surah_index name'),
            transliteration: _jsonString(s['tname'], 'surah_index tname'),
            englishName: _jsonString(s['ename'], 'surah_index ename'),
            isMeccan: _jsonIsMeccan(s['type'], 'surah_index type'),
            revelationOrder: order,
            ayahCount: ayahCount,
          );
        }(),
    ];
    if (surahs.length != 114 ||
        surahs.asMap().entries.any((e) => e.value.number != e.key + 1)) {
      throw const FormatException('surah_index: expected surahs 1..114');
    }
    return SurahIndex._(List.unmodifiable(surahs));
  }

  SurahMeta surah(int number) {
    if (number < 1 || number > surahs.length) {
      throw ArgumentError.value(number, 'number', 'must be 1..114');
    }
    return surahs[number - 1];
  }
}

class AyahRef {
  const AyahRef({required this.surah, required this.ayah, required this.text});

  final Surah surah;

  /// 1-based ayah number inside the surah.
  final int ayah;
  final String text;
}

class QuranData {
  QuranData._(this.surahs, this._juzStarts, this._pageStarts, this._offsets);

  final List<Surah> surahs;

  /// Global ayah index (0-based) where each juz/page starts.
  final List<int> _juzStarts;
  final List<int> _pageStarts;

  /// Global ayah index of each surah's first ayah.
  final List<int> _offsets;

  static QuranData? _cached;

  /// تحميل جارٍ يُشارَك بين النداءات المتزامنة (قارئ + بحث +
  /// متشابهات قد تطلبه معًا): بدونه كل نداء قبل اكتمال الأول
  /// يحلّل 1.39MB نسخةً إضافية بذاكرة عابرة مضاعفة.
  static Future<QuranData>? _loading;

  /// يرتفع عند الإخلاء حتى لا يعيد تحميلٌ بدأ قبله ملءَ الكاش
  /// بعد إشارة ضغط الذاكرة؛ المتصلون به يتلقون البيانات عاديًا.
  static var _generation = 0;

  static Future<QuranData> load() {
    if (_cached != null) return Future.value(_cached);
    final loading = _loading;
    if (loading != null) return loading;
    final future = _load(_generation);
    _loading = future;
    future.then((_) => _forget(future), onError: (_) => _forget(future));
    return future;
  }

  static void _forget(Future<QuranData> future) {
    if (identical(_loading, future)) _loading = null;
  }

  static Future<QuranData> _load(int generation) async {
    final raw = await rootBundle.loadString(quranAssetPath);
    try {
      final data = parse(raw);
      if (generation == _generation) _cached = data;
      return data;
    } finally {
      rootBundle.evict(quranAssetPath);
    }
  }

  /// إخلاء عند ضغط الذاكرة: يُسقط المرجع الثابت والمشتقات
  /// (النصوص المطبّعة/المطوية، نسختان إضافيتان من نص المصحف)
  /// حتى لو بقيت صفحة مفتوحة تحتفظ بالبيانات نفسها؛ البحث
  /// التالي يعيد بناء المشتقات كسولًا، وإعادة الفتح تعيد التحليل
  /// من الـasset. فهرس السور الصغير (نحو 13KB) يبقى لشاشة البدء.
  static void releaseCache() {
    _generation++;
    _cached?.releaseDerivedCaches();
    _cached = null;
  }

  /// للاختبارات: كفهرس السور — تحميل معلّق من منطقة اختبار
  /// سابق لا يُشارَك، وإلا علّق فتح التسميع في الاختبار التالي.
  static void clearCacheForTesting() {
    _generation++;
    _cached = null;
    _loading = null;
  }

  /// إسقاط نسخ البحث المشتقة وحدها دون نص الآيات الأصلي.
  void releaseDerivedCaches() {
    _normalizedVerses = null;
    _normalizedSurahNames = null;
    _foldedSurahNames = null;
    _dictationFoldedVerses = null;
  }

  /// يحلّل بيانات المصحف ويتحقق من سلامتها البنيوية: سور مرقمة
  /// بالتتابع من 1، آيات نصية غير فارغة، وبدايات أجزاء/صفحات
  /// مراجع صالحة متزايدة بصرامة تبدأ من أول آية. أي خلل
  /// [FormatException] عند التحليل بدل انهيار أو إجابة خاطئة
  /// لاحقًا. (لا يُشترط 114 سورة هنا: اختبارات تبني مصحفًا
  /// مصغرًا؛ لكن مصحفًا كاملًا بـ114 سورة يُتحقق من عدّ آيات
  /// كل سورة فيه بعدّ حفص سورةً سورة كما في فهرس السور
  /// والروايات، فلا تنزاح آية عن سورتها إن زاد عدّ سورة ونقص
  /// أخرى وبقي المجموع وبدايات الصفحات سليمة الشكل.)
  static QuranData parse(String raw) {
    final json = _jsonMap(raw, 'quran');
    final entries = _jsonList(json['surahs'], 'quran.surahs');
    if (entries.isEmpty) {
      throw const FormatException('quran.surahs: expected at least one surah');
    }
    final surahs = <Surah>[];
    final offsets = <int>[];
    final seenOrders = <int>{};
    var offset = 0;
    for (var i = 0; i < entries.length; i++) {
      final s = _jsonMapValue(entries[i], 'quran.surahs[$i]');
      final number = _jsonInt(s['n'], 'quran surah n');
      if (number != i + 1) {
        throw FormatException(
          'quran: surah out of order at index $i: n=$number',
        );
      }
      final rawVerses = _jsonList(s['verses'], 'quran surah $number verses');
      if (rawVerses.isEmpty) {
        throw FormatException('quran: surah $number has no verses');
      }
      final verses = List<String>.unmodifiable([
        for (var v = 0; v < rawVerses.length; v++)
          _jsonString(rawVerses[v], 'quran surah $number verse ${v + 1}'),
      ]);
      if (entries.length == hafsAyahCounts.length &&
          verses.length != hafsAyahCounts[i]) {
        throw FormatException(
          'quran: surah $number ayas ${verses.length} != '
          '${hafsAyahCounts[i]} (Hafs count)',
        );
      }
      final order = _jsonRevelationOrder(s['order'], 'quran surah order');
      if (!seenOrders.add(order)) {
        throw FormatException('quran: duplicate revelation order $order');
      }
      offsets.add(offset);
      offset += verses.length;
      surahs.add(
        Surah(
          number: number,
          name: _jsonString(s['name'], 'quran surah name'),
          transliteration: _jsonString(s['tname'], 'quran surah tname'),
          englishName: _jsonString(s['ename'], 'quran surah ename'),
          isMeccan: _jsonIsMeccan(s['type'], 'quran surah type'),
          revelationOrder: order,
          verses: verses,
        ),
      );
    }

    List<int> starts(String key) {
      final pairs = _jsonList(json[key], 'quran.$key');
      if (pairs.isEmpty) {
        throw FormatException('quran.$key: expected at least one start');
      }
      final result = <int>[];
      for (var i = 0; i < pairs.length; i++) {
        final pair = _jsonList(pairs[i], 'quran.$key[$i]');
        if (pair.length != 2) {
          throw FormatException('quran.$key[$i]: expected [surah, ayah]');
        }
        final surahNumber = _jsonInt(pair[0], 'quran.$key surah');
        final ayah = _jsonInt(pair[1], 'quran.$key ayah');
        if (surahNumber < 1 ||
            surahNumber > surahs.length ||
            ayah < 1 ||
            ayah > surahs[surahNumber - 1].ayahCount) {
          throw FormatException(
            'quran.$key[$i]: invalid reference $surahNumber:$ayah',
          );
        }
        final global = offsets[surahNumber - 1] + ayah - 1;
        if (result.isEmpty && global != 0) {
          throw FormatException('quran.$key: first start must be 1:1');
        }
        if (result.isNotEmpty && global <= result.last) {
          throw FormatException('quran.$key: starts must strictly increase');
        }
        result.add(global);
      }
      return List<int>.unmodifiable(result);
    }

    return QuranData._(
      List<Surah>.unmodifiable(surahs),
      starts('juzStarts'),
      starts('pageStarts'),
      List<int>.unmodifiable(offsets),
    );
  }

  int get totalAyahs => _offsets.last + surahs.last.ayahCount;

  Surah surah(int number) {
    if (number < 1 || number > surahs.length) {
      throw ArgumentError.value(
        number,
        'number',
        'must be 1..${surahs.length}',
      );
    }
    return surahs[number - 1];
  }

  int _globalIndex(int surahNumber, int ayah) {
    final surah = this.surah(surahNumber);
    if (ayah < 1 || ayah > surah.ayahCount) {
      throw ArgumentError.value(
        ayah,
        'ayah',
        'must be 1..${surah.ayahCount} for surah $surahNumber',
      );
    }
    return _offsets[surahNumber - 1] + ayah - 1;
  }

  int _sectionOf(List<int> starts, int globalIndex) {
    var lo = 0, hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (starts[mid] <= globalIndex) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo + 1;
  }

  /// Juz (1-30) containing the given ayah.
  int juzOf(int surahNumber, int ayah) =>
      _sectionOf(_juzStarts, _globalIndex(surahNumber, ayah));

  /// Madina Mushaf page (1-604) containing the given ayah.
  int pageOf(int surahNumber, int ayah) =>
      _sectionOf(_pageStarts, _globalIndex(surahNumber, ayah));

  int get juzCount => _juzStarts.length;

  /// Number of Madina Mushaf pages (604 in the bundled data).
  int get pageCount => _pageStarts.length;

  /// (surahNumber, ayah) at a 0-based global ayah index.
  (int, int) _refAt(int global) {
    var lo = 0, hi = surahs.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (_offsets[mid] <= global) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return (lo + 1, global - _offsets[lo] + 1);
  }

  /// First ayah of juz [juz] (1-30) as (surahNumber, ayah).
  (int, int) juzStart(int juz) {
    if (juz < 1 || juz > juzCount) {
      throw ArgumentError.value(juz, 'juz', 'must be 1..$juzCount');
    }
    return _refAt(_juzStarts[juz - 1]);
  }

  /// First ayah of Madina Mushaf page [page] (1-604)
  /// as (surahNumber, ayah), per the Tanzil page metadata.
  (int, int) pageStart(int page) {
    _checkPage(page);
    return _refAt(_pageStarts[page - 1]);
  }

  void _checkPage(int page) {
    if (page < 1 || page > pageCount) {
      throw ArgumentError.value(page, 'page', 'must be 1..$pageCount');
    }
  }

  /// Every ayah that starts on Madina Mushaf page [page] (1-604), in
  /// mushaf order, each with its complete text.
  ///
  /// Boundaries are ayah-level, exactly as the Tanzil metadata gives
  /// them: a page holds the ayahs from its own start up to (not
  /// including) the next page's start. An ayah is never split — if a
  /// long ayah beginning near the end of a printed page continues onto
  /// the following printed page, it is shown complete here, on the
  /// page where it starts.
  List<AyahRef> pageAyahs(int page) {
    _checkPage(page);
    final start = _pageStarts[page - 1];
    final end = page < pageCount ? _pageStarts[page] : totalAyahs;
    return [
      for (var global = start; global < end; global++)
        () {
          final (surahNumber, ayah) = _refAt(global);
          final surah = surahs[surahNumber - 1];
          return AyahRef(
            surah: surah,
            ayah: ayah,
            text: surah.verses[ayah - 1],
          );
        }(),
    ];
  }

  /// نص كل آية مطبّعًا، يُحسب كسولًا عند أول بحث ويُخزَّن: قبل
  /// ذلك كان كل بحث (كل ضغطة في حقل المصحف) يعيد تطبيع 6236 آية.
  /// لا يُحسب عند التحميل حتى لا يدفع بدء التشغيل ثمنه.
  List<String>? _normalizedVerses;

  List<String> get _normalized => _normalizedVerses ??= [
    for (final surah in surahs)
      for (final verse in surah.verses) normalizeArabic(verse),
  ];

  List<String>? _normalizedSurahNames;

  /// آيات مطوية صوتيًا ([foldArabicForDictation])، تُحسب كسولًا
  /// عند أول بحث تقريبي فقط فلا يدفع بدء التشغيل ولا البحث الحرفي
  /// ثمنها.
  List<String>? _dictationFoldedVerses;

  List<String> get _dictationFolded => _dictationFoldedVerses ??= [
    for (final verse in _normalized) foldNormalizedArabicForDictation(verse),
  ];

  /// Diacritic-insensitive Arabic search over ayah text.
  /// Returns at most [limit] matches, in mushaf order.
  ///
  /// إن لم توجد مطابقة حرفية أصلًا، يقع البحث على مطابقة تقريبية
  /// لما يشبه نطق الاستعلام كما يُكتب بالأذن أو يُملى بلوحة مفاتيح
  /// النظام (انظر [foldArabicForDictation] وdocs/voice-search.md).
  /// هذه ليست تعرّفًا على الكلام: التطبيق لا يسجّل ولا يفرّغ صوتًا.
  /// لمعرفة هل النتائج تقريبية (لإعلام المستخدم) استخدم
  /// [searchDetailed].
  List<AyahRef> search(String query, {int limit = 50}) =>
      searchDetailed(query, limit: limit).results;

  /// مرجع آية صريح «سورة:آية» (2:255 أو ٢:٢٥٥ أو 2/255):
  /// صيغة لا لبس فيها، فلا تُبحث كنص آية (لا نتيجة) ولا
  /// تُقرّب صوتيًا. مرجع خارج المصحف لا نتيجة، لا أقرب آية.
  static final _ayahReferencePattern = RegExp(r'^([0-9]+)\s*[:/]\s*([0-9]+)$');

  /// كـ[search] مع بيان هل النتائج تقريبية صوتيًا لا حرفية، وهل
  /// قُصّت عند [limit] وبقيت نتائج أخرى ([AyahSearchOutcome.truncated])
  /// حتى لا تقدّم الواجهة العدد المعروض كأنه العدد الكلي.
  /// حدّ غير موجب يعني لا نتائج، لا نتيجة واحدة. مرجع صريح
  /// «2:255» يعيد تلك الآية وحدها مطابقةً حرفية.
  AyahSearchOutcome searchDetailed(String query, {int limit = 50}) {
    if (limit <= 0) return AyahSearchOutcome.empty;
    final reference = _ayahReferencePattern.firstMatch(
      _westernDigits(query.trim()),
    );
    if (reference != null) {
      final surahPart = reference.group(1)!;
      final ayahPart = reference.group(2)!;
      // أرقام متضخمة مرجع مستحيل، لا فيض تحليل.
      if (surahPart.length > 9 || ayahPart.length > 9) {
        return AyahSearchOutcome.empty;
      }
      final surahNumber = int.parse(surahPart);
      final ayah = int.parse(ayahPart);
      if (surahNumber < 1 ||
          surahNumber > surahs.length ||
          ayah < 1 ||
          ayah > surahs[surahNumber - 1].ayahCount) {
        return AyahSearchOutcome.empty;
      }
      final surah = surahs[surahNumber - 1];
      return AyahSearchOutcome(
        results: [
          AyahRef(surah: surah, ayah: ayah, text: surah.verses[ayah - 1]),
        ],
        approximate: false,
      );
    }
    final needle = normalizeArabic(query);
    if (needle.length < 2) return AyahSearchOutcome.empty;
    final normalized = _normalized;
    final results = <AyahRef>[];
    for (var s = 0; s < surahs.length; s++) {
      final surah = surahs[s];
      final offset = _offsets[s];
      for (var i = 0; i < surah.verses.length; i++) {
        if (normalized[offset + i].contains(needle)) {
          if (results.length >= limit) {
            return AyahSearchOutcome(
              results: results,
              approximate: false,
              truncated: true,
            );
          }
          results.add(
            AyahRef(surah: surah, ayah: i + 1, text: surah.verses[i]),
          );
        }
      }
    }
    if (results.isNotEmpty) {
      return AyahSearchOutcome(results: results, approximate: false);
    }
    final approximate = _approximateSearch(needle, limit);
    return AyahSearchOutcome(
      results: approximate.$1,
      approximate: true,
      truncated: approximate.$2,
    );
  }

  /// مطابقة تقريبية بعد فشل الحرفية: العبارة مطوية صوتيًا داخل
  /// الآية مطوية، أو بلا مسافات في الطرفين (إملاء يلصق «الحمدلله»
  /// أو يفصل «إن شاء الله»). بترتيب المصحف، وبحد [limit].
  ///
  /// حرّاس ضد الإغراق: عبارة مطوية أقصر من 3 حروف بلا مسافات لا
  /// تُبحث تقريبيًا («قل» مطوية «ال» تطابق كل شيء)، وكلمة واحدة لا
  /// يغيّرها الطيّ ولا حذف المسافات لا تُعاد (الحرفية فشلت بها
  /// أصلًا فإعادتها مسح عبثي).
  (List<AyahRef>, bool) _approximateSearch(String needle, int limit) {
    final foldedNeedle = foldNormalizedArabicForDictation(needle);
    final joinedNeedle = foldedNeedle.replaceAll(' ', '');
    if (joinedNeedle.length < 3) return (const [], false);
    if (!needle.contains(' ') && foldedNeedle == needle) {
      return (const [], false);
    }
    final folded = _dictationFolded;
    // جدول فشل KMP يُبنى مرة للبحث كله؛ بدونه كان كل آية تُنسخ
    // بلا مسافات (`replaceAll`) في كل بحث تقريبي: 6236 تخصيصًا
    // لمسح واحد. الفحص أدناه يبحث في الآية متخطيًا مسافاتها،
    // وهو حرفيًا `verse.replaceAll(' ', '').contains(joinedNeedle)`
    // بلا نسخ، وبزمن خطي حتى مع التداخلات.
    final failure = _kmpFailureTable(joinedNeedle);
    final results = <AyahRef>[];
    for (var s = 0; s < surahs.length; s++) {
      final surah = surahs[s];
      final offset = _offsets[s];
      for (var i = 0; i < surah.verses.length; i++) {
        final verse = folded[offset + i];
        // فحص الاحتواء الحرفي للعبارة المطوية زائد: إن احتوتها
        // الآية بمسافاتها احتوت صورتها الملتصقة حتمًا، ففحص
        // الملتصقة وحده يكافئ الفحصين معًا بمسح واحد.
        if (_containsIgnoringSpaces(verse, joinedNeedle, failure)) {
          if (results.length >= limit) return (results, true);
          results.add(
            AyahRef(surah: surah, ayah: i + 1, text: surah.verses[i]),
          );
        }
      }
    }
    return (results, false);
  }

  /// جدول فشل KMP لنمط [pattern] (وحدات ترميز).
  static List<int> _kmpFailureTable(String pattern) {
    final failure = List<int>.filled(pattern.length, 0);
    var matched = 0;
    for (var i = 1; i < pattern.length; i++) {
      while (matched > 0 &&
          pattern.codeUnitAt(i) != pattern.codeUnitAt(matched)) {
        matched = failure[matched - 1];
      }
      if (pattern.codeUnitAt(i) == pattern.codeUnitAt(matched)) matched++;
      failure[i] = matched;
    }
    return failure;
  }

  /// هل يحوي [verse] بعد حذف مسافاته (U+0020 فقط) النمط
  /// [joinedNeedle]؟ مسح KMP متخطيًا المسافات، بلا تخصيص نسخة
  /// من الآية. يكافئ `verse.replaceAll(' ', '').contains(...)`
  /// تمامًا بما فيه التداخلات الجزئية.
  static bool _containsIgnoringSpaces(
    String verse,
    String joinedNeedle,
    List<int> failure,
  ) {
    var matched = 0;
    for (var i = 0; i < verse.length; i++) {
      final unit = verse.codeUnitAt(i);
      if (unit == 0x20) continue;
      while (matched > 0 && unit != joinedNeedle.codeUnitAt(matched)) {
        matched = failure[matched - 1];
      }
      if (unit == joinedNeedle.codeUnitAt(matched)) matched++;
      if (matched == joinedNeedle.length) return true;
    }
    return false;
  }

  List<String>? _foldedSurahNames;

  /// Surahs whose Arabic, transliterated or English name (or number,
  /// Western or Arabic-Indic digits) matches [query].
  ///
  /// استعلام فارغ يعيد الفهرس كله؛ استعلام رموز/تشكيل فقط لا
  /// يطابق شيئًا (كان يعيد السور كلها فيبدو البحث معطّلًا).
  /// «سورة البقرة» و«سورة ٢» و«surah 2» و«Surah Al-Baqara» تُفهم،
  /// واللاتيني يُطوى (fatiha تطابق Al-Faatiha وbaqarah تطابق
  /// Al-Baqara وcow تطابق The Cow). اسم ورقم معًا («البقرة ٢»)
  /// يجب أن يطابقا معًا، فلا يُتجاهل أحدهما صامتًا.
  ///
  /// [alsoMatchNames] أسماء عرض إضافية موازية لترتيب السور يمررها
  /// المستدعي من طبقة الواجهة (الأسماء الإندونيسية المعروضة مثل
  /// Asy-Syams/At-Taubah، إملاؤها يختلف عن النقحرة في البيانات
  /// Ash-Shams/At-Tawba فلا يجدها البحث بدونها). طبقة البيانات
  /// نفسها لا تعرف لغات الواجهة.
  List<Surah> searchSurahs(
    String query, {
    List<String> alsoMatchNames = const [],
  }) {
    if (query.trim().isEmpty) return surahs;
    // رقم ملتصق بالاسم بلا مسافة («البقرة2»/«baqara2»/«surah2»)
    // كما يكتبه كثيرون: يُفصل عند حدّ الرقم/الحرف فيعمل فصل
    // الرقم عن الاسم أدناه كما في الصورة ذات المسافة، بدل أن
    // يفسد الرقم مطابقة الاسم فلا نتيجة أصلًا.
    query = _splitGluedSurahNumber(query);
    var needle = normalizeArabic(query);
    if (needle == 'سوره') return surahs;
    if (needle.startsWith('سوره ')) needle = needle.substring(5);
    // رقم أخير بعد الاسم أو وحده («سورة ٢»/«البقرة ٢»/«٢»):
    // يُفصل عن الاسم بدل أن يفسد مطابقته. رقم متضخم لا يطابق
    // شيئًا (-1) بدل فيض تحليل.
    int? number;
    var needleTokens = needle.split(' ');
    if (needleTokens.isNotEmpty && _isDigitToken(needleTokens.last)) {
      number = _digitTokenValue(needleTokens.last);
      needleTokens = needleTokens.sublist(0, needleTokens.length - 1);
    } else if (needleTokens.length > 1 && _isDigitToken(needleTokens.first)) {
      // «٢ البقرة» كما في فهرس مرقّم.
      number = _digitTokenValue(needleTokens.first);
      needleTokens = needleTokens.sublist(1);
    }
    // الإبرة العربية من التوكنات العربية وحدها: «البقرة cow»
    // اسم عربي واسم لاتيني، وبقاء cow داخل الإبرة كان يفسد
    // مطابقة الاسم العربي فيعتمد البحث على اللاتيني وحده.
    // لا حرف عربيًا في الاستعلام: لا مطابقة أسماء عربية (رموز
    // مثل «---» كانت تبقى إبرة غير فارغة لا تطابق ولا تُرفض).
    // كلمة «سورة» بادئة أينما وقعت («٢ سورة»/«البقرة سورة» كما
    // «سورة ٢»): بقاؤها داخل الإبرة كان يفسد المطابقة فلا نتيجة
    // لاستعلام مفهوم تمامًا. لا اسم سورة يحويها فحذفها آمن.
    needle = needleTokens
        .where(
          (token) =>
              token != 'سوره' &&
              token.codeUnits.any((u) => u >= 0x0621 && u <= 0x064A),
        )
        .join(' ');
    // اللاتيني كلمات: بادئة surah/sura/surat تُحذف كما تُحذف
    // «سورة»، ورقم أخير يُفصل كما في العربي («surah 2»).
    final latinWords = query
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    // بادئة surah/sura/surat أينما وقعت («2 surah»/«baqara
    // surah» كما «surah 2»)، لا أولًا فقط.
    if (latinWords.any(const {'surah', 'sura', 'surat'}.contains)) {
      if (latinWords.length == 1 && number == null && needle.isEmpty) {
        return surahs;
      }
      latinWords.removeWhere(const {'surah', 'sura', 'surat'}.contains);
    }
    if (latinWords.isNotEmpty && _isDigitToken(latinWords.last)) {
      number ??= _digitTokenValue(latinWords.last);
      latinWords.removeLast();
    } else if (latinWords.length > 1 && _isDigitToken(latinWords.first)) {
      number ??= _digitTokenValue(latinWords.first);
      latinWords.removeAt(0);
    }
    // رقم آخر مختلف بقي في الاستعلام («2 3»/«surah 2 3»): رقمان
    // متناقضان لا نتيجة، لا تجاهل صامت لأولهما فيُفتح ما لم
    // يُطلب. تكرار الرقم نفسه («2 2»/«البقرة 2 cow» حيث يبقى
    // الرقم في التوكنات العربية ويُستخرج من اللاتينية) ليس تناقضًا،
    // ويُحذف من كلمات اللاتيني حتى لا يبقى إبرة اسم رقمية.
    bool hasContradictoryNumber(Iterable<String> tokens) => tokens.any(
      (token) => _isDigitToken(token) && _digitTokenValue(token) != number,
    );
    if (number != null &&
        (hasContradictoryNumber(needleTokens) ||
            hasContradictoryNumber(latinWords))) {
      return const [];
    }
    if (number != null) {
      latinWords.removeWhere(
        (token) => _isDigitToken(token) && _digitTokenValue(token) == number,
      );
    }
    final latin = _foldLatinName(latinWords.join(' '));
    if (needle.isEmpty && latin.isEmpty && number == null) return const [];
    final names = _normalizedSurahNames ??= [
      for (final s in surahs) normalizeArabic(s.name),
    ];
    final folded = _foldedSurahNames ??= [
      for (final s in surahs)
        '${_foldLatinName(s.transliteration)} ${_foldLatinName(s.englishName)}',
    ];
    // أسماء العرض الإضافية تُطوى عند كل بحث (114 اسمًا فقط) بدل
    // كاش ثانٍ قد يخلط قوائم مختلفة بين المستدعين.
    final alsoFolded = alsoMatchNames.isEmpty
        ? const <String>[]
        : [for (final name in alsoMatchNames) _foldLatinName(name)];
    final hasName = needle.isNotEmpty || latin.isNotEmpty;
    return [
      for (var i = 0; i < surahs.length; i++)
        if ((() {
          // اسم عربي واسم لاتيني معًا يجب أن يصفا السورة نفسها:
          // «الفاتحة baqara» اسمان متناقضان لا نتيجتان، كما في
          // اسم ورقم معًا. الاسم الواحد وحده يكفي كالمعتاد.
          final arabicMatch = needle.isEmpty || names[i].contains(needle);
          final latinMatch =
              latin.isEmpty ||
              folded[i].contains(latin) ||
              (i < alsoFolded.length && alsoFolded[i].contains(latin));
          final nameMatch = arabicMatch && latinMatch;
          // اسم ورقم معًا: كلاهما. رقم وحده أو اسم وحده: أيهما.
          return number == null
              ? nameMatch
              : hasName
              ? nameMatch && surahs[i].number == number
              : surahs[i].number == number;
        })())
          surahs[i],
    ];
  }
}

/// Strips tashkeel/Quranic marks and unifies letter forms so a plain
/// query like "الحمد لله" matches the Uthmani text.
String normalizeArabic(String input) {
  // طيّ المسافات داخل الحلقة (مسافة معلّقة تُكتب فقط إن تبعها
  // حرف) بدل نسخة ثانية كاملة بـRegExp ثم trim: تُطبَّع 6236
  // آية لبناء فهرس البحث. والحلقة على وحدات الترميز لا runes:
  // الحذف والتوحيد والمسافات كلها في BMP، وأزواج السوروجيت
  // تمر كما هي فيخرج النص نفسه. التكافؤ مع الصورة القديمة
  // مثبّت في الاختبارات على المصحف كله وحالات حدّية.
  final buffer = StringBuffer();
  var pendingSpace = false;
  for (var i = 0; i < input.length; i++) {
    final rune = input.codeUnitAt(i);
    // Tanween, harakat, shadda, sukun, maddah/hamza marks above
    // and below (U+0653..U+0655, U+0674), dagger alef, tatweel,
    // and Quranic annotation marks. Without U+0653 a plain query
    // missed verses whose Uthmani spelling carries it.
    if ((rune >= 0x064B && rune <= 0x0655) ||
        rune == 0x0670 ||
        rune == 0x0674 ||
        rune == 0x0640 ||
        (rune >= 0x06D6 && rune <= 0x06ED)) {
      continue;
    }
    if (isWhitespaceCodeUnit(rune)) {
      if (buffer.isNotEmpty) pendingSpace = true;
      continue;
    }
    if (pendingSpace) {
      buffer.writeCharCode(0x20);
      pendingSpace = false;
    }
    buffer.writeCharCode(switch (rune) {
      // ٱ آ أ إ وألفات الهمزة العالية -> ا
      0x0671 ||
      0x0622 ||
      0x0623 ||
      0x0625 ||
      0x0672 ||
      0x0673 ||
      0x0675 => 0x0627,
      0x0649 || 0x0626 || 0x06CC || 0x06D2 || 0x0677 => 0x064A, // ى ئ ی ے -> ي
      0x0629 || 0x06BE || 0x06C1 => 0x0647, // ة ھ ہ -> ه
      0x0624 || 0x0676 => 0x0648, // ؤ -> و
      0x06A9 => 0x0643, // ک فارسية -> ك
      _ => rune,
    });
  }
  return buffer.toString();
}

final _whitespaceRun = RegExp(r'\s+');

/// طيّ اسم سورة لاتيني للمطابقة المتسامحة: حروف وأرقام صغيرة
/// فقط، تكرار الحرف نفسه يُضغط (aa/ee في النقحرة العلمية)،
/// وh أخيرة تُسقط (baqarah/fatihah كما يكتبها كثيرون).
/// يُطبَّق على الاسم والاستعلام معًا.
String _foldLatinName(String input) {
  final buffer = StringBuffer();
  var previous = 0;
  final lowered = input
      .toLowerCase()
      .replaceAll('ee', 'i')
      .replaceAll('oo', 'u');
  for (final unit in lowered.codeUnits) {
    final isAlnum =
        (unit >= 0x61 && unit <= 0x7A) || (unit >= 0x30 && unit <= 0x39);
    if (!isAlnum || unit == previous) continue;
    buffer.writeCharCode(unit);
    previous = unit;
  }
  var folded = buffer.toString();
  if (folded.length > 3 && folded.endsWith('h')) {
    folded = folded.substring(0, folded.length - 1);
  }
  return folded;
}

/// يفصل رقمًا ملتصقًا بحرف عربي/لاتيني بمسافة («البقرة2» ←
/// «البقرة 2»، و«2baqara» ← «2 baqara») حتى يفصله بحث السور
/// عن الاسم. أسماء السور لا تحوي أرقامًا فلا يمسّ اسمًا مشروعًا،
/// والمرجع «2:255» بلا حرف فلا يتغير.
String _splitGluedSurahNumber(String input) {
  bool isDigit(int u) =>
      (u >= 0x30 && u <= 0x39) ||
      (u >= 0x0660 && u <= 0x0669) ||
      (u >= 0x06F0 && u <= 0x06F9);
  // التشكيل الملتصق بالحرف الأخير («البقرةً2») حرفٌ لغرض الفصل،
  // وإلا بقي الرقم داخل الإبرة بعد حذف التشكيل بالتطبيع.
  bool isLetter(int u) =>
      (u >= 0x41 && u <= 0x5A) ||
      (u >= 0x61 && u <= 0x7A) ||
      (u >= 0x0621 && u <= 0x065F) ||
      u == 0x0670 ||
      (u >= 0x066E && u <= 0x06D3 && !isDigit(u)) ||
      (u >= 0x06D6 && u <= 0x06ED);
  final buffer = StringBuffer();
  var previous = 0;
  for (final unit in input.codeUnits) {
    if (previous != 0 &&
        ((isDigit(previous) && isLetter(unit)) ||
            (isLetter(previous) && isDigit(unit)))) {
      buffer.writeCharCode(0x20);
    }
    buffer.writeCharCode(unit);
    previous = unit;
  }
  return buffer.toString();
}

/// هل التوكن أرقام فقط (غربية أو عربية مشرقية/فارسية)؟
bool _isDigitToken(String token) =>
    token.isNotEmpty &&
    _westernDigits(token).codeUnits.every((u) => u >= 0x30 && u <= 0x39);

/// قيمة توكن رقمي، أو -1 إن تضخم حتى لا يطابق سورة ولا يفيض.
int _digitTokenValue(String token) {
  final western = _westernDigits(token);
  if (western.length > 9) return -1;
  return int.parse(western);
}

/// أرقام عربية مشرقية/فارسية إلى غربية؛ غير الأرقام يبقى كما
/// هو فيفشل تحليله رقمًا عند المستدعي.
String _westernDigits(String input) => String.fromCharCodes([
  for (final unit in input.codeUnits)
    if (unit >= 0x0660 && unit <= 0x0669)
      0x30 + unit - 0x0660
    else if (unit >= 0x06F0 && unit <= 0x06F9)
      0x30 + unit - 0x06F0
    else
      unit,
]);

/// حصيلة بحث آيات: النتائج، وهل هي تقريبية صوتيًا (لا حرفية)
/// حتى تُعلم الواجهة المستخدم بدل تقديمها كمطابقة مؤكدة.
class AyahSearchOutcome {
  const AyahSearchOutcome({
    required this.results,
    required this.approximate,
    this.truncated = false,
  });

  static const empty = AyahSearchOutcome(results: [], approximate: false);

  final List<AyahRef> results;
  final bool approximate;

  /// توجد نتائج أخرى بعد الحد المعروض؛ العدد المعروض ليس الكلي.
  final bool truncated;
}

/// طيّ صوتي لما يشبه النطق كما يُكتب بالأذن أو يخرج من إملاء
/// لوحة مفاتيح النظام، فوق تطبيع [normalizeArabic]: توحيد الحروف
/// التي يخلط بينها السمع واللهجة المصرية خاصة — ذ/ظ ← ز، ث/ص ← س،
/// ض ← د، ط ← ت — وحذف ما لا يُسمع أو لا يثبت إملاؤه: الهمزة
/// المفردة ء («شيء» تُسمع «شي»)، والقاف (نطق مصري همزي)، والألف
/// الطويلة الوسطى (الرسم العثماني يكتبها خنجرية تُحذف بالتطبيع:
/// ٱلْعَٰلَمِينَ وٱلصِّرَٰطَ وٱلرَّحْمَٰنِ، والإملاء يكتبها ألفًا
/// كاملة: العالمين والصراط والرحمان، فلا يلتقيان إلا بحذفها من
/// الطرفين). الطيّ يطبَّق على الاستعلام والنص معًا فلا يهم أي
/// الصورتين كتب المستخدم.
///
/// حدوده صريحة: هذا تخمين إملائي لا تعرّف على الكلام، ويُستخدم
/// فقط بعد فشل المطابقة الحرفية، ونتائجه تُوسم تقريبية. انظر
/// docs/voice-search.md لسبب غياب بحث صوتي حقيقي.
String foldArabicForDictation(String input) =>
    foldNormalizedArabicForDictation(normalizeArabic(input));

/// [foldArabicForDictation] على نص مطبّع أصلًا بـ[normalizeArabic]
/// أو ما يعادلها، بلا إعادة تطبيع (لبناء فهارس الطيّ من نصوص
/// مطبّعة جاهزة).
String foldNormalizedArabicForDictation(String normalized) {
  final buffer = StringBuffer();
  final units = normalized.codeUnits;
  var previous = 0;
  for (var i = 0; i < units.length; i++) {
    final rune = units[i];
    // ألف طويلة وسطى (قبلها حرف عربي): خنجرية في العثماني وكاملة
    // في الإملائي، فتُحذف من الطرفين. ألف أول الكلمة تبقى، وألف
    // «ال» التعريف بعد حرف ملتصق (و ف ب ك ل: والحكيم/بالحكيم)
    // تبقى وإلا انكسرت الكلمة (ولحكيم) ولم تعد تحوي «الحكيم».
    // الاستثناء لسياق «ال» وحده (ألف تليها لام ثم حرفان على
    // الأقل من الكلمة): ألف كتاب/باب/فاز/والد طويلة وسطى تُحذف
    // كغيرها، وإبقاؤها لمجرد الحرف السابق كان يمنع التقاء
    // الإملاء (كتب) بالنص (كتاب).
    final isDefiniteAlef =
        (previous == 0x0648 || // و
            previous == 0x0641 || // ف
            previous == 0x0628 || // ب
            previous == 0x0643 || // ك
            previous == 0x0644) && // ل
        i + 3 < units.length &&
        units[i + 1] == 0x0644 && // لام «ال»
        units[i + 2] != 0x20 &&
        units[i + 3] != 0x20;
    final medialAlef =
        rune == 0x0627 &&
        previous >= 0x0621 &&
        previous <= 0x064A &&
        !isDefiniteAlef;
    previous = rune;
    if (medialAlef) continue;
    switch (rune) {
      case 0x0621 || 0x0642: // ء ق: همزة مفردة وقاف مصرية لا تثبتان
        continue;
      case 0x0630 || 0x0638: // ذ ظ ← ز
        buffer.writeCharCode(0x0632);
      case 0x062B || 0x0635: // ث ص ← س
        buffer.writeCharCode(0x0633);
      case 0x0636: // ض ← د
        buffer.writeCharCode(0x062F);
      case 0x0637: // ط ← ت
        buffer.writeCharCode(0x062A);
      default:
        buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

/// قاعدة عدّ كلمات الآية المشتركة بين التطبيق والباك إند — التعريف
/// الوحيد لمواضع التظليل (`word_index` 0-based داخل الآية).
///
/// الكلمة = توكن مفصول بمسافات يحوي حرفًا واحدًا على الأقل
/// (Unicode `\p{L}` هنا، و`str.isalpha` في
/// `backend/app/word_alignment.py: build_word_boundaries`).
/// تبعًا لذلك:
///
/// - علامات الوقف المنفصلة (ۖ ۗ ۘ ۙ ۚ ۛ ۜ) ورمز السجدة (۩)
///   توكنات عرض فقط: تُعرض في موضعها ولا تأخذ فهرس كلمة، فلا
///   ينزاح تظليل ما بعدها. (في بيانات Tanzil المحلية 4379 توكنًا
///   كهذا في 2652 آية؛ عدّها كلمات كان يزيح التظليل.)
/// - الألف الخنجرية (ٰ U+0670) والتطويل (ـ U+0640) والعلامات
///   الملتصقة بالكلمة لا تقسمها ولا تضيف كلمة؛ الكلمة الملتصقة
///   بحرف عطف/جر كلمة واحدة كما هي مكتوبة.
/// - توكن أرقام فقط (رقم آية مثلًا) ليس كلمة؛ أرقام الآيات لا
///   تدخل نص الآية أصلًا في بيانات Tanzil وتُعرض منفصلة.
///
/// الفهارس قابلة للمقارنة بين الطرفين فقط إذا عُدّ نص الآية نفسه؛
/// عينات المطابقة المشتركة في
/// `backend/tests/fixtures/word_count_samples.json` يقرؤها اختبار
/// Flutter واختبار pytest معًا.
final _letterPattern = RegExp(r'\p{L}', unicode: true);

/// هل هذا التوكن كلمة تأخذ فهرسًا، أم علامة عرض فقط؟
bool isAyahWordToken(String token) => _letterPattern.hasMatch(token);

/// كل توكنات الآية بترتيب العرض، بما فيها علامات الوقف والسجدة.
List<String> ayahDisplayTokens(String text) => [
  for (final token in text.split(_whitespaceRun))
    if (token.isNotEmpty) token,
];

/// كلمات الآية فقط بترتيب فهارسها (0-based) كما يعدّها الباك إند.
List<String> ayahWordTokens(String text) => [
  for (final token in ayahDisplayTokens(text))
    if (isAyahWordToken(token)) token,
];
