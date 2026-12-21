import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';

import 'i18n.dart';
import 'mushaf_pages.dart' show quranFontFamily;
import 'quran_data.dart';
import 'design_system.dart';

// المتشابهات المستخرجة آليًا من نص المصحف المحلي (Tanzil Uthmani،
// assets/quran/quran.json عبر QuranData). لا نصوص مكتوبة يدويًا هنا:
// كل آية وكل كلمة في النتائج والفروق تأتي من البيانات المدمجة.
//
// الطريقة:
// ١) تطبيع كل آية بدون تشكيل (normalizeArabic الموجودة في
//    quran_data.dart) وتقسيمها كلمات، مع الاحتفاظ بالكلمات الأصلية
//    للعرض وإظهار الفرق.
// ٢) فهرس مقلوب (inverted index) على ثنائيات الكلمات المتجاورة
//    (word bigrams) لتوليد المرشحين فقط، بدل مقارنة الآية بكل
//    الآيات الـ٦٢٣٦. الآيات القصيرة (≤٤ كلمات) تُفهرس أيضًا
//    بكلمات مفردة ويبحث الاستعلام الطويل عن مفرداتها، والاستعلام
//    القصير يبحث في فهرس مفردات كل الآيات: آية قصيرة كلماتها
//    كلها في طويلة بلا ثنائية مشتركة درجتها فوق العتبة، وكانت
//    تضيع في الاتجاهين لأن المفردات لم تُبحث إلا من طرف واحد.
// ٣) درجة التشابه = ٠٫٧٥ × تشابه التسلسل + ٠٫٢٥ × تشابه البداية،
//    حيث تشابه التسلسل = 2·LCS/(n+m) على الكلمات المطبعة (يحترم
//    الترتيب)، وتشابه البداية = الكلمات المشتركة في أول الآيتين
//    مقسومة على طول الأقصر — لأن تشابه البدايات هو أكثر ما يربك
//    الحافظ في التسميع. الآية المطابقة تمامًا درجتها ١٫٠.
// ٤) الفرق يُستخرج من محاذاة LCS: الكلمات الموجودة هنا فقط
//    والموجودة هناك فقط، بصيغتها الأصلية من المصحف.
//
// الحجم والأداء (مقاس على البيانات المدمجة، انظر الاختبار):
// الفهرس يُبنى مرة واحدة في الذاكرة من quran.json نفسه، فلا asset
// إضافي ولا أداة توليد. ~٤٦ ألف غرام و~٧٥ ألف إحالة، وفهرس
// مفردات كل الآيات ~٧٣ ألف إحالة إضافية لا يُبحث إلا لاستعلام
// قصير (≤٤ كلمات)، والاستعلام الواحد يفحص مئات المرشحين عادة
// (لا ٦٢٣٦ آية؛ كلمة شائعة في استعلام قصير قد تجلب آلافًا
// يُصفّيها حدّ الطول قبل أي LCS).
//
// حدّ معروف: مرشح طويل لا يشارك آية طويلة أي ثنائية متجاورة
// (كلمات مشتركة بترتيب مختلف تمامًا) لن يظهر؛ عمليًا لا يصل
// لعتبة معقولة أصلًا. القصير من الطرفين مغطى بالمفردات أعلاه.

/// One ayah similar to the queried ayah.
class MutashabihMatch {
  const MutashabihMatch({
    required this.surah,
    required this.ayah,
    required this.text,
    required this.score,
    required this.sequenceSimilarity,
    required this.commonPrefixWords,
    required this.onlyInSource,
    required this.onlyInMatch,
  });

  final Surah surah;

  /// 1-based ayah number inside [surah].
  final int ayah;

  /// Full original (Uthmani) text of the matching ayah.
  final String text;

  /// Combined similarity, 0..1 (1 = identical after normalization).
  final double score;

  /// Word-sequence similarity alone: 2·LCS/(n+m), 0..1.
  final double sequenceSimilarity;

  /// Words shared at the start of both ayahs, in order.
  final int commonPrefixWords;

  /// Original words present in the queried ayah but not aligned in
  /// this match (the difference, source side). Empty when identical.
  final List<String> onlyInSource;

  /// Original words present in this match but not aligned in the
  /// queried ayah (the difference, match side). Empty when identical.
  final List<String> onlyInMatch;

  bool get isIdentical => score >= 1.0;
  int get similarityPercent => (score * 100).round();
  // أرقام مشرقية كسياسة الواجهة العربية، كما في locationLabelFor.
  String get locationLabel =>
      'سورة ${surah.name} • آية ${AppLanguage.ar.digits(ayah)}';

  /// [locationLabel] in the UI language (surah name convention and
  /// digits follow the language; Arabic stays the source form).
  String locationLabelFor(AppLanguage language) => 'سورة {0} • آية {1}'.trf(
    language,
    [language.surahName(surah.number, surah.name, surah.englishName), ayah],
  );
}

class _AyahWords {
  const _AyahWords(this.surahIndex, this.ayah, this.normalized);

  final int surahIndex;
  final int ayah;

  /// Normalized words (tokens that normalize to nothing, e.g.
  /// standalone pause marks, are dropped). Original tokens are not
  /// stored for all 6236 ayahs; the diff re-tokenizes the few
  /// returned ayahs from their text, with identical alignment.
  final List<String> normalized;
}

/// (original, normalized) parallel word lists for one ayah text.
(List<String>, List<String>) _tokenize(String text) {
  final original = <String>[];
  final normalized = <String>[];
  for (final token in text.split(RegExp(r'\s+'))) {
    final word = normalizeArabic(token);
    if (word.isEmpty) continue;
    original.add(token);
    normalized.add(word);
  }
  return (original, normalized);
}

MutashabihatIndex _buildIndex(QuranData data) => MutashabihatIndex.build(data);

/// In-memory mutashabihat index over the bundled mushaf text.
///
/// Build once (lazily, e.g. first time the tasmee/progress screen
/// needs it) and reuse: [MutashabihatIndex.load] caches the instance.
class MutashabihatIndex {
  MutashabihatIndex._(
    this._data,
    this._ayahs,
    this._offsets,
    this._grams,
    this._wordPostings,
  );

  final QuranData _data;
  final List<_AyahWords> _ayahs;

  /// Global ayah index of each surah's first ayah.
  final List<int> _offsets;

  /// Bigram (or short-ayah unigram) -> global ayah indexes.
  final Map<String, List<int>> _grams;

  /// Every normalized word -> global ayah indexes, searched only
  /// for short queries (<=4 words): a long match sharing no bigram
  /// with a short query is otherwise invisible however high its
  /// score, and a short match is found from a long query through
  /// the short-ayah unigrams in [_grams].
  final Map<String, List<int>> _wordPostings;

  static MutashabihatIndex? _cached;

  /// تحميل جارٍ يُشارَك بين النداءات المتزامنة: بدونه نداءان
  /// معًا يبنيان الفهرس مرتين (أحدهما في isolate خلفي) ويعيدان
  /// نسختين مختلفتين. و[_generation] يرتفع عند الإخلاء حتى لا
  /// يعيد بناءٌ بدأ قبل ضغط الذاكرة ملءَ الكاش بعده، كما في
  /// QuranData/RiwayaData؛ المتصلون به يتلقون الفهرس عاديًا.
  static Future<MutashabihatIndex>? _loading;
  static var _generation = 0;

  static Future<MutashabihatIndex> load() => _sharedLoad(background: false);

  /// إخلاء عند ضغط الذاكرة: الفهرس يُعاد بناؤه عند الحاجة
  /// التالية، ومن يحتفظ بمرجع له لا يتأثر.
  static void releaseCache() {
    _generation++;
    _cached = null;
  }

  /// Like [load], but builds the index in a background isolate so
  /// first use never blocks the UI thread (build is a few hundred
  /// milliseconds on a desktop; more on a low-end phone). Prefer
  /// this at the wiring point, with a loading state.
  static Future<MutashabihatIndex> loadInBackground() =>
      _sharedLoad(background: true);

  static Future<MutashabihatIndex> _sharedLoad({required bool background}) {
    final cached = _cached;
    if (cached != null) return Future.value(cached);
    final loading = _loading;
    if (loading != null) return loading;
    final future = _load(background: background, generation: _generation);
    _loading = future;
    future.then((_) => _forget(future), onError: (_) => _forget(future));
    return future;
  }

  static void _forget(Future<MutashabihatIndex> future) {
    if (identical(_loading, future)) _loading = null;
  }

  static Future<MutashabihatIndex> _load({
    required bool background,
    required int generation,
  }) async {
    final data = await QuranData.load();
    final built = background
        ? await compute(_buildIndex, data)
        : MutashabihatIndex.build(data);
    if (generation == _generation) _cached = built;
    return built;
  }

  factory MutashabihatIndex.build(QuranData data) {
    final ayahs = <_AyahWords>[];
    final offsets = <int>[];
    final grams = <String, List<int>>{};
    final wordPostings = <String, List<int>>{};
    // Intern normalized words: the same word occurs thousands of
    // times, so share one String instance per distinct word.
    final interned = <String, String>{};
    for (var s = 0; s < data.surahs.length; s++) {
      offsets.add(ayahs.length);
      final verses = data.surahs[s].verses;
      for (var i = 0; i < verses.length; i++) {
        final normalized = [
          for (final word in _tokenize(verses[i]).$2)
            interned.putIfAbsent(word, () => word),
        ];
        final global = ayahs.length;
        ayahs.add(_AyahWords(s, i + 1, normalized));
        for (final gram in _gramsOf(normalized)) {
          (grams[gram] ??= []).add(global);
        }
        for (final word in normalized.toSet()) {
          (wordPostings[word] ??= []).add(global);
        }
      }
    }
    return MutashabihatIndex._(data, ayahs, offsets, grams, wordPostings);
  }

  static Set<String> _gramsOf(List<String> words) {
    final grams = <String>{
      for (var i = 0; i + 1 < words.length; i++)
        '${words[i]}\u0001${words[i + 1]}',
    };
    // Short ayahs have few/no bigrams; index their single words too
    // so a one-word difference still finds them.
    if (words.length <= 4) {
      grams.addAll(words.map((w) => '\u0002$w'));
    }
    return grams;
  }

  /// Index size, for documentation/tests: distinct grams indexed.
  int get gramCount => _grams.length;

  /// Index size: total ayah references across all grams.
  int get postingCount =>
      _grams.values.fold(0, (sum, list) => sum + list.length);

  /// Index size: ayah references across the all-ayah word index
  /// searched for short queries only.
  int get wordPostingCount =>
      _wordPostings.values.fold(0, (sum, list) => sum + list.length);

  int get ayahCount => _ayahs.length;

  /// Ayahs similar to ([surahNumber], [ayah]), best first.
  ///
  /// [threshold] is the minimum combined score (0..1); the default
  /// 0.55 keeps refrains and near-duplicates while excluding ayahs
  /// that merely share common phrases. At most [limit] matches are
  /// returned. The queried ayah itself is always excluded; matches
  /// inside the same surah are included (repeated refrains matter).
  List<MutashabihMatch> similarTo(
    int surahNumber,
    int ayah, {
    double threshold = 0.55,
    int limit = 20,
  }) {
    if (surahNumber < 1 || surahNumber > _data.surahs.length) {
      throw ArgumentError.value(
        surahNumber,
        'surahNumber',
        'must be 1..${_data.surahs.length}',
      );
    }
    if (ayah < 1 || ayah > _data.surahs[surahNumber - 1].ayahCount) {
      throw ArgumentError.value(ayah, 'ayah', 'out of range for surah');
    }
    if (threshold.isNaN || threshold < 0 || threshold > 1) {
      throw ArgumentError.value(threshold, 'threshold', 'must be 0..1');
    }
    if (limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'must be at least 1');
    }
    // Cap returned matches (and thus diff work) at a sane display
    // bound, whatever the caller asks for.
    final effectiveLimit = limit > 200 ? 200 : limit;
    final source = _ayahs[_offsets[surahNumber - 1] + ayah - 1];
    final a = source.normalized;
    if (a.isEmpty) return const [];

    // Candidate generation from shared grams, plus word-level
    // candidates whenever either side is short: short ayahs are
    // unigram-indexed in _grams (found from a long query by its
    // own words), and a short query searches every ayah's words.
    final candidates = <int>{};
    for (final gram in _gramsOf(a)) {
      final postings = _grams[gram];
      if (postings == null) continue;
      candidates.addAll(postings);
    }
    for (final word in a.toSet()) {
      final shortPostings = _grams['\u0002$word'];
      if (shortPostings != null) candidates.addAll(shortPostings);
      if (a.length <= 4) {
        final wordPostings = _wordPostings[word];
        if (wordPostings != null) candidates.addAll(wordPostings);
      }
    }
    candidates.remove(_offsets[surahNumber - 1] + ayah - 1);

    final scored = <(double, double, int, int)>[]; // score, seq, prefix, global
    for (final global in candidates) {
      final b = _ayahs[global].normalized;
      if (b.isEmpty) continue;
      // Upper bound before paying for LCS: even a perfect prefix
      // cannot lift a very different length over the threshold.
      final lengthBound =
          0.75 *
              2 *
              (a.length < b.length ? a.length : b.length) /
              (a.length + b.length) +
          0.25;
      if (lengthBound < threshold) continue;
      final seq = 2 * _lcsLength(a, b) / (a.length + b.length);
      var prefix = 0;
      final minLen = a.length < b.length ? a.length : b.length;
      while (prefix < minLen && a[prefix] == b[prefix]) {
        prefix++;
      }
      final score = 0.75 * seq + 0.25 * (prefix / minLen);
      if (score >= threshold) scored.add((score, seq, prefix, global));
    }
    scored.sort((x, y) {
      final byScore = y.$1.compareTo(x.$1);
      return byScore != 0 ? byScore : x.$4.compareTo(y.$4);
    });

    return [
      for (final (score, seq, prefix, global) in scored.take(effectiveLimit))
        () {
          final match = _ayahs[global];
          final (onlySource, onlyMatch) = _diff(source, match);
          return MutashabihMatch(
            surah: _data.surahs[match.surahIndex],
            ayah: match.ayah,
            text: _data.surahs[match.surahIndex].verses[match.ayah - 1],
            score: score,
            sequenceSimilarity: seq,
            commonPrefixWords: prefix,
            onlyInSource: onlySource,
            onlyInMatch: onlyMatch,
          );
        }(),
    ];
  }

  static int _lcsLength(List<String> a, List<String> b) {
    var prev = List<int>.filled(b.length + 1, 0);
    for (final wordA in a) {
      final cur = List<int>.filled(b.length + 1, 0);
      for (var j = 0; j < b.length; j++) {
        cur[j + 1] = wordA == b[j]
            ? prev[j] + 1
            : (prev[j + 1] > cur[j] ? prev[j + 1] : cur[j]);
      }
      prev = cur;
    }
    return prev[b.length];
  }

  /// Words not aligned by an LCS alignment, original wording, in
  /// ayah order: (only in source, only in match).
  (List<String>, List<String>) _diff(_AyahWords source, _AyahWords match) {
    final a = source.normalized;
    final b = match.normalized;
    final sourceOriginal = _tokenize(
      _data.surahs[source.surahIndex].verses[source.ayah - 1],
    ).$1;
    final matchOriginal = _tokenize(
      _data.surahs[match.surahIndex].verses[match.ayah - 1],
    ).$1;
    // Full DP table for backtracking; ayahs are at most ~128 words
    // and this runs only for the few matches actually returned.
    final dp = List.generate(
      a.length + 1,
      (_) => List<int>.filled(b.length + 1, 0),
    );
    for (var i = 1; i <= a.length; i++) {
      for (var j = 1; j <= b.length; j++) {
        dp[i][j] = a[i - 1] == b[j - 1]
            ? dp[i - 1][j - 1] + 1
            : (dp[i - 1][j] > dp[i][j - 1] ? dp[i - 1][j] : dp[i][j - 1]);
      }
    }
    final onlySource = <String>[];
    final onlyMatch = <String>[];
    var i = a.length, j = b.length;
    while (i > 0 || j > 0) {
      if (i > 0 && j > 0 && a[i - 1] == b[j - 1]) {
        i--;
        j--;
      } else if (j > 0 && (i == 0 || dp[i][j - 1] >= dp[i - 1][j])) {
        onlyMatch.add(matchOriginal[j - 1]);
        j--;
      } else {
        onlySource.add(sourceOriginal[i - 1]);
        i--;
      }
    }
    return (onlySource.reversed.toList(), onlyMatch.reversed.toList());
  }
}

/// Ready-to-drop list of mutashabihat for the tasmee/progress
/// screens: location, similarity percent, ayah text, and the word
/// difference. [onTap] receives the match (e.g. to jump in the
/// mushaf). Styling follows the ambient Material theme. The list
/// shrink-wraps and does not scroll itself: place it inside the
/// screen's own scrollable (e.g. a ListView/Column in a scroll view).
class MutashabihatList extends StatelessWidget {
  const MutashabihatList({
    super.key,
    required this.matches,
    this.onTap,
    this.emptyLabel,
  });

  final List<MutashabihMatch> matches;
  final void Function(MutashabihMatch match)? onTap;
  final String? emptyLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.strings;
    if (matches.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Text(
          emptyLabel ?? s.mutashabihatEmpty,
          style: theme.textTheme.bodyMedium,
        ),
      );
    }
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: matches.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final match = matches[index];
        final diff = match.isIdentical
            ? s.mutashabihatIdentical
            : [
                if (match.onlyInSource.isNotEmpty)
                  s.fmt(s.mutashabihatHereTemplate, {
                    'words': match.onlyInSource.join(' '),
                  }),
                if (match.onlyInMatch.isNotEmpty)
                  s.fmt(s.mutashabihatThereTemplate, {
                    'words': match.onlyInMatch.join(' '),
                  }),
              ].join(' • ');
        return ListTile(
          onTap: onTap == null ? null : () => onTap!(match),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  s.surahAyah(
                    context.language.surahName(
                      match.surah.number,
                      match.surah.name,
                      match.surah.englishName,
                    ),
                    match.ayah,
                  ),
                ),
              ),
              Chip(
                label: Text(s.percentLabel('${match.similarityPercent}')),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text(
                  match.text,
                  style: const TextStyle(
                    fontFamily: quranFontFamily,
                    fontSize: 20,
                    height: 1.8,
                  ),
                ),
              ),
              if (diff.isNotEmpty) Text(diff, style: theme.textTheme.bodySmall),
            ],
          ),
        );
      },
    );
  }
}
