import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'text_preview.dart';

// Local Quran data layer. Text: Tanzil Uthmani v1.1 (CC BY 3.0),
// see assets/quran/SOURCE.md. Everything loads from the bundled asset;
// no network is needed.

/// Bundled mushaf asset, shared with the unified-search background
/// builder (which reads the raw text and parses it off the UI isolate).
const quranAssetPath = 'assets/quran/quran.json';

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
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final surahs = <SurahMeta>[
      for (final entry in json['surahs'] as List<dynamic>)
        () {
          final s = entry as Map<String, dynamic>;
          return SurahMeta(
            number: s['n'] as int,
            name: s['name'] as String,
            transliteration: s['tname'] as String,
            englishName: s['ename'] as String,
            isMeccan: s['type'] == 'Meccan',
            revelationOrder: s['order'] as int,
            ayahCount: s['ayas'] as int,
          );
        }(),
    ];
    if (surahs.length != 114 ||
        surahs.asMap().entries.any((e) => e.value.number != e.key + 1)) {
      throw const FormatException('surah_index: expected surahs 1..114');
    }
    return SurahIndex._(List.unmodifiable(surahs));
  }

  SurahMeta surah(int number) => surahs[number - 1];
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

  /// إسقاط نسخ البحث المشتقة وحدها دون نص الآيات الأصلي.
  void releaseDerivedCaches() {
    _normalizedVerses = null;
    _normalizedSurahNames = null;
    _dictationFoldedVerses = null;
  }

  static QuranData parse(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final surahs = <Surah>[];
    final offsets = <int>[];
    var offset = 0;
    for (final entry in json['surahs'] as List<dynamic>) {
      final s = entry as Map<String, dynamic>;
      final verses = (s['verses'] as List<dynamic>).cast<String>();
      offsets.add(offset);
      offset += verses.length;
      surahs.add(
        Surah(
          number: s['n'] as int,
          name: s['name'] as String,
          transliteration: s['tname'] as String,
          englishName: s['ename'] as String,
          isMeccan: s['type'] == 'Meccan',
          revelationOrder: s['order'] as int,
          verses: verses,
        ),
      );
    }

    List<int> starts(String key) => [
      for (final pair in json[key] as List<dynamic>)
        offsets[((pair as List<dynamic>)[0] as int) - 1] + (pair[1] as int) - 1,
    ];

    return QuranData._(
      surahs,
      starts('juzStarts'),
      starts('pageStarts'),
      offsets,
    );
  }

  int get totalAyahs => _offsets.last + surahs.last.ayahCount;

  Surah surah(int number) => surahs[number - 1];

  int _globalIndex(int surahNumber, int ayah) =>
      _offsets[surahNumber - 1] + ayah - 1;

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
  (int, int) juzStart(int juz) => _refAt(_juzStarts[juz - 1]);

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

  /// كـ[search] مع بيان هل النتائج تقريبية صوتيًا لا حرفية.
  AyahSearchOutcome searchDetailed(String query, {int limit = 50}) {
    final needle = normalizeArabic(query);
    if (needle.length < 2) return AyahSearchOutcome.empty;
    final normalized = _normalized;
    final results = <AyahRef>[];
    for (var s = 0; s < surahs.length; s++) {
      final surah = surahs[s];
      final offset = _offsets[s];
      for (var i = 0; i < surah.verses.length; i++) {
        if (normalized[offset + i].contains(needle)) {
          results.add(
            AyahRef(surah: surah, ayah: i + 1, text: surah.verses[i]),
          );
          if (results.length >= limit) {
            return AyahSearchOutcome(results: results, approximate: false);
          }
        }
      }
    }
    if (results.isNotEmpty) {
      return AyahSearchOutcome(results: results, approximate: false);
    }
    return AyahSearchOutcome(
      results: _approximateSearch(needle, limit),
      approximate: true,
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
  List<AyahRef> _approximateSearch(String needle, int limit) {
    final foldedNeedle = foldNormalizedArabicForDictation(needle);
    final joinedNeedle = foldedNeedle.replaceAll(' ', '');
    if (joinedNeedle.length < 3) return const [];
    if (!needle.contains(' ') && foldedNeedle == needle) return const [];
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
          results.add(
            AyahRef(surah: surah, ayah: i + 1, text: surah.verses[i]),
          );
          if (results.length >= limit) return results;
        }
      }
    }
    return results;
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

  /// Surahs whose Arabic or transliterated name matches [query].
  List<Surah> searchSurahs(String query) {
    final needle = normalizeArabic(query);
    if (needle.isEmpty) return surahs;
    final latin = query.trim().toLowerCase();
    final names = _normalizedSurahNames ??= [
      for (final s in surahs) normalizeArabic(s.name),
    ];
    return [
      for (var i = 0; i < surahs.length; i++)
        if (names[i].contains(needle) ||
            surahs[i].transliteration.toLowerCase().contains(latin) ||
            '${surahs[i].number}' == latin)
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
    // Tanween, harakat, shadda, sukun, dagger alef, tatweel,
    // and Quranic annotation marks.
    if ((rune >= 0x064B && rune <= 0x0652) ||
        rune == 0x0670 ||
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
      0x0671 || 0x0622 || 0x0623 || 0x0625 => 0x0627, // ٱ آ أ إ -> ا
      0x0649 || 0x0626 => 0x064A, // ى ئ -> ي
      0x0629 => 0x0647, // ة -> ه
      0x0624 => 0x0648, // ؤ -> و
      _ => rune,
    });
  }
  return buffer.toString();
}

final _whitespaceRun = RegExp(r'\s+');

/// حصيلة بحث آيات: النتائج، وهل هي تقريبية صوتيًا (لا حرفية)
/// حتى تُعلم الواجهة المستخدم بدل تقديمها كمطابقة مؤكدة.
class AyahSearchOutcome {
  const AyahSearchOutcome({required this.results, required this.approximate});

  static const empty = AyahSearchOutcome(results: [], approximate: false);

  final List<AyahRef> results;
  final bool approximate;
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
  var previous = 0;
  for (final rune in normalized.codeUnits) {
    // ألف طويلة وسطى (قبلها حرف عربي): خنجرية في العثماني وكاملة
    // في الإملائي، فتُحذف من الطرفين. ألف أول الكلمة تبقى، وألف
    // «ال» بعد حرف ملتصق (و ف ب ك ل: والحكيم/بالحكيم) تبقى وإلا
    // انكسرت الكلمة (ولحكيم) ولم تعد تحوي «الحكيم».
    final medialAlef =
        rune == 0x0627 &&
        previous >= 0x0621 &&
        previous <= 0x064A &&
        previous != 0x0648 && // و
        previous != 0x0641 && // ف
        previous != 0x0628 && // ب
        previous != 0x0643 && // ك
        previous != 0x0644; // ل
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
