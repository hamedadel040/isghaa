/// أنشطة وضع الأطفال المولّدة آليًا من البيانات المحلية الموثقة فقط.
///
/// لماذا لا قصص هنا؟ محتوى «المعرفة» القائم (سيرة ابن حبان وقصص
/// الأنبياء لابن كثير، انظر assets/knowledge/SOURCE.md) نصوص كلاسيكية
/// كاملة بلغة عصرها وبأسانيد ومناقشات، ووسيط طول الباب آلاف الحروف؛
/// ليست مكيّفة للأطفال كما هي، وتبسيطها يعني إعادة كتابة نص ديني —
/// وهو ممنوع في هذا المشروع. لذلك اكتفينا بأنشطة مولّدة آليًا من
/// بيانات المصحف المحلي (Tanzil) والأذكار المحلية (حصن المسلم عبر
/// OpenDua) دون اختراع أي محتوى: كل كلمة وآية وذكر معروض منقول
/// حرفيًا من الـasset، والاختيار آلي بمعايير ميكانيكية معلنة
/// (قِصَر النص وعدد التكرار) لا بمعنى أو فضل مدّعى. التفاصيل
/// والحدود في docs/kids-activities.md.
///
/// كل الدوال نقية وحتمية لseed معيّن: نفس المدخلات تعطي نفس النشاط،
/// فتثبت الاختبارات وإعادة المحاولة. لا شبكة ولا حسابات ولا مقارنة
/// ولا عقاب؛ النجوم تُمنح مرة واحدة لكل محتوى مكتمل ولا تنقص أبدًا
/// (انظر KidsProfile.completeActivity في kids.dart).
library;

import 'adhkar.dart';
import 'kids.dart';
import 'quran_data.dart';

enum KidsActivityKind {
  /// أي كلمة تبدأ بهذا الحرف؟ (حروف)
  letterStart,

  /// ابحث عن نفس الكلمة (مطابقة بصرية لكلمات المصحف)
  wordFind,

  /// كم كلمة في الآية؟ (عدّ كلمات آية حقيقية)
  wordCount,

  /// رتّب كلمات الآية (ترتيب كلمات آية قصيرة حقيقية)
  ayahOrder,

  /// عدّاد ذكر قصير من الأذكار المحلية بعدد تكراره في المصدر
  dhikrCount,

  /// ما الكلمة الناقصة في وسط الآية؟
  missingWord,

  /// ما نهاية الآية؟ (بدايتها معروضة)
  ayahEnding,

  /// ذاكرة كلمات: أي كلمة كانت في الآية بعد إخفائها بطلب الطفل؟
  wordMemory,

  /// كم مرة تظهر هذه الكلمة في السورة القصيرة كلها؟
  repeatedWord,

  /// رتّب آيات سورة قصيرة كاملة
  surahOrder,
}

/// نشاط اختيار من متعدد مولّد من كلمات/آيات السور القصار.
class KidsChoiceActivity {
  const KidsChoiceActivity({
    required this.id,
    required this.kind,
    required this.prompt,
    required this.options,
    required this.correctIndex,
    required this.surahNumber,
    required this.surahName,
    required this.ayah,
    this.promptWord,
  });

  /// معرّف ثابت للمحتوى نفسه (لا للseed)، فلا تتكرر نجمة المحتوى
  /// الواحد مهما تغيّر ترتيب الخيارات.
  final String id;
  final KidsActivityKind kind;

  /// الحرف أو الكلمة أو نص الآية كما في المصحف المحلي.
  final String prompt;
  final List<String> options;
  final int correctIndex;

  /// مصدر المحتوى لعرضه على ولي الأمر/الطفل بشفافية.
  /// [ayah] صفر يعني أن المحتوى من السورة كلها لا آية بعينها.
  final int surahNumber;
  final String surahName;
  final int ayah;

  /// كلمة السؤال نفسها حرفيًا من المصحف حين يحتاجها نص السؤال
  /// (نشاط عدّ الكلمة المتكررة)، وإلا null.
  final String? promptWord;

  String get correctOption => options[correctIndex];
  bool isCorrect(int index) => index == correctIndex;
}

/// نشاط ترتيب كلمات آية قصيرة حقيقية.
class KidsOrderActivity {
  const KidsOrderActivity({
    required this.id,
    required this.words,
    required this.shuffledIndices,
    required this.surahNumber,
    required this.surahName,
    required this.ayah,
  });

  final String id;

  /// كلمات الآية بترتيبها الصحيح كما في المصحف المحلي.
  final List<String> words;

  /// ترتيب العرض المبعثر (مؤشرات في [words]، فيتعامل مع الكلمات
  /// المكررة بلا التباس).
  final List<int> shuffledIndices;

  final int surahNumber;
  final String surahName;
  final int ayah;

  /// هل تسلسل المؤشرات المختارة يعيد نص الآية؟ الكلمات المتماثلة
  /// قابلة للتبادل، فالمقارنة على الكلمات لا على المؤشرات.
  bool isCorrectOrder(List<int> selected) {
    if (selected.length != words.length) return false;
    if (selected.toSet().length != selected.length) return false;
    for (var i = 0; i < words.length; i++) {
      final index = selected[i];
      if (index < 0 || index >= words.length) return false;
      if (words[index] != words[i]) return false;
    }
    return true;
  }
}

/// نشاط ترتيب آيات سورة قصيرة كاملة (٣–٥ آيات متمايزة النص).
class KidsSurahOrderActivity {
  const KidsSurahOrderActivity({
    required this.id,
    required this.ayahs,
    required this.shuffledIndices,
    required this.surahNumber,
    required this.surahName,
  });

  final String id;

  /// نصوص آيات السورة بترتيبها الصحيح كما في المصحف المحلي.
  final List<String> ayahs;

  /// ترتيب العرض المبعثر (مؤشرات في [ayahs]).
  final List<int> shuffledIndices;

  final int surahNumber;
  final String surahName;

  bool isCorrectOrder(List<int> selected) {
    if (selected.length != ayahs.length) return false;
    if (selected.toSet().length != selected.length) return false;
    for (var i = 0; i < ayahs.length; i++) {
      final index = selected[i];
      if (index < 0 || index >= ayahs.length) return false;
      if (ayahs[index] != ayahs[i]) return false;
    }
    return true;
  }
}

/// ذكر قصير مختار آليًا من الأذكار المحلية لنشاط العدّ.
class KidsDhikrActivity {
  const KidsDhikrActivity({required this.dhikr, required this.categoryTitle});

  final Dhikr dhikr;
  final String categoryTitle;

  String get id => 'dhikr:${dhikr.id}';
}

/// أقصى كلمات للذكر في نشاط الأطفال (معيار ميكانيكي معلن).
const kidsDhikrMaxWords = 8;

/// أقصى عدد تكرار في المصدر ليدخل الذكر نشاط الأطفال، حتى يستطيع
/// الطفل إتمامه بلا ضغط. لا نغيّر عدد التكرار أبدًا: من تجاوز الحد
/// يُستبعد من النشاط ويبقى في قسم الأذكار كما هو.
const kidsDhikrMaxRepeat = 10;

/// الأذكار القصيرة من البيانات المحلية: نصها وعدد تكرارها ومرجعها
/// كما في المصدر حرفيًا، مكررات الفئات (صباح/مساء) تُدمج بمعرّفها.
List<KidsDhikrActivity> kidsShortAdhkar(AdhkarData data) {
  final seen = <String>{};
  final result = <KidsDhikrActivity>[];
  for (final category in data.categories) {
    for (final dhikr in category.items) {
      // Filter before deduping: the same id can appear in two
      // categories (morning/evening) with different repeats, and an
      // ineligible first copy must not hide an eligible later one.
      if (dhikr.repeat < 1 || dhikr.repeat > kidsDhikrMaxRepeat) continue;
      if (splitAyahWords(dhikr.text).length > kidsDhikrMaxWords) continue;
      if (!seen.add(dhikr.id)) continue;
      result.add(
        KidsDhikrActivity(dhikr: dhikr, categoryTitle: category.title),
      );
    }
  }
  return result;
}

class _Rng {
  _Rng(int seed) : _seed = seed & 0x7fffffff;

  int _seed;

  int next(int bound) {
    _seed = (_seed * 1103515245 + 12345) & 0x7fffffff;
    return _seed % bound;
  }

  void shuffle<T>(List<T> list) {
    for (var i = list.length - 1; i > 0; i--) {
      final j = next(i + 1);
      final tmp = list[i];
      list[i] = list[j];
      list[j] = tmp;
    }
  }
}

class _WordEntry {
  const _WordEntry(this.word, this.surah, this.ayah);

  final String word;
  final Surah surah;
  final int ayah;

  String get normalized => normalizeArabic(word);
  String get firstLetter {
    final normalized = this.normalized;
    return normalized.isEmpty
        ? ''
        : String.fromCharCode(normalized.runes.first);
  }
}

/// كلمات السور القصار من المصحف المحلي، مدمجة المكرر منها بعد
/// التطبيع (للبحث والمطابقة فقط؛ العرض دائمًا بالنص الأصلي).
List<_WordEntry> _wordPool(QuranData data) {
  final seen = <String>{};
  final pool = <_WordEntry>[];
  for (final surah in kidsSurahs(data)) {
    for (var ayah = 1; ayah <= surah.ayahCount; ayah++) {
      for (final word in splitAyahWords(kidsAyahText(data, surah, ayah))) {
        final entry = _WordEntry(word, surah, ayah);
        if (entry.normalized.length < 2) continue;
        if (seen.add(entry.normalized)) pool.add(entry);
      }
    }
  }
  return pool;
}

KidsChoiceActivity? _choice({
  required String id,
  required KidsActivityKind kind,
  required String prompt,
  required String correct,
  required List<String> distractors,
  required Surah surah,
  required int ayah,
  required _Rng rng,
  String? promptWord,
}) {
  if (distractors.length < 2) return null;
  final options = [correct, distractors[0], distractors[1]];
  rng.shuffle(options);
  return KidsChoiceActivity(
    id: id,
    kind: kind,
    prompt: prompt,
    options: options,
    correctIndex: options.indexOf(correct),
    surahNumber: surah.number,
    surahName: surah.name,
    ayah: ayah,
    promptWord: promptWord,
  );
}

/// «أي كلمة تبدأ بحرف …؟» — كلمة واحدة فقط من الخيارات تبدأ بالحرف
/// (بعد التطبيع)، والباقي كلمات حقيقية من السور القصار لا تبدأ به.
KidsChoiceActivity? letterStartActivity(QuranData data, {required int seed}) {
  final pool = _wordPool(data);
  if (pool.length < 3) return null;
  final rng = _Rng(seed * 31 + 7);
  final target = pool[rng.next(pool.length)];
  final letter = target.firstLetter;
  if (letter.isEmpty) return null;
  final others = [
    for (final entry in pool)
      if (entry.firstLetter != letter) entry,
  ];
  rng.shuffle(others);
  return _choice(
    id: 'letter:${target.surah.number}:${target.ayah}:${target.normalized}',
    kind: KidsActivityKind.letterStart,
    prompt: letter,
    correct: target.word,
    distractors: [for (final e in others.take(2)) e.word],
    surah: target.surah,
    ayah: target.ayah,
    rng: rng,
  );
}

/// «ابحث عن نفس الكلمة» — مطابقة بصرية: خيار واحد يطابق الكلمة
/// المعروضة، والباقي كلمات حقيقية مختلفة من السور القصار.
KidsChoiceActivity? wordFindActivity(QuranData data, {required int seed}) {
  final pool = _wordPool(data);
  if (pool.length < 3) return null;
  final rng = _Rng(seed * 37 + 11);
  final target = pool[rng.next(pool.length)];
  final others = [
    for (final entry in pool)
      if (entry.normalized != target.normalized) entry,
  ];
  rng.shuffle(others);
  return _choice(
    id: 'find:${target.surah.number}:${target.ayah}:${target.normalized}',
    kind: KidsActivityKind.wordFind,
    prompt: target.word,
    correct: target.word,
    distractors: [for (final e in others.take(2)) e.word],
    surah: target.surah,
    ayah: target.ayah,
    rng: rng,
  );
}

/// «كم كلمة في هذه الآية؟» — عدّ كلمات آية حقيقية من السور القصار.
KidsChoiceActivity? wordCountActivity(QuranData data, {required int seed}) {
  final rng = _Rng(seed * 41 + 13);
  final candidates = <({Surah surah, int ayah, String text, int count})>[];
  for (final surah in kidsSurahs(data)) {
    for (var ayah = 1; ayah <= surah.ayahCount; ayah++) {
      final text = kidsAyahText(data, surah, ayah);
      final count = splitAyahWords(text).length;
      if (count >= 2 && count <= 9) {
        candidates.add((surah: surah, ayah: ayah, text: text, count: count));
      }
    }
  }
  if (candidates.isEmpty) return null;
  final picked = candidates[rng.next(candidates.length)];
  // Vary where the correct count sits among the options, so it is
  // not always the smallest number.
  final patterns = <List<int>>[
    [picked.count + 1, picked.count + 2],
    if (picked.count > 2) [picked.count - 1, picked.count + 1],
    if (picked.count > 3) [picked.count - 2, picked.count - 1],
  ];
  final distractors = patterns[rng.next(patterns.length)];
  final options = [picked.count, ...distractors].map((n) => '$n').toList();
  rng.shuffle(options);
  return KidsChoiceActivity(
    id: 'count:${picked.surah.number}:${picked.ayah}',
    kind: KidsActivityKind.wordCount,
    prompt: picked.text,
    options: options,
    correctIndex: options.indexOf('${picked.count}'),
    surahNumber: picked.surah.number,
    surahName: picked.surah.name,
    ayah: picked.ayah,
  );
}

/// «رتّب كلمات الآية» — آية قصيرة (٣–٦ كلمات) من السور القصار،
/// كلماتها مبعثرة حتميًا وبترتيب عرض مختلف عن الصحيح متى أمكن.
KidsOrderActivity? ayahOrderActivity(QuranData data, {required int seed}) {
  final rng = _Rng(seed * 43 + 17);
  final candidates = <({Surah surah, int ayah, List<String> words})>[];
  for (final surah in kidsSurahs(data)) {
    for (var ayah = 1; ayah <= surah.ayahCount; ayah++) {
      final words = splitAyahWords(kidsAyahText(data, surah, ayah));
      if (words.length >= 3 && words.length <= 6) {
        candidates.add((surah: surah, ayah: ayah, words: words));
      }
    }
  }
  if (candidates.isEmpty) return null;
  final picked = candidates[rng.next(candidates.length)];
  final indices = [for (var i = 0; i < picked.words.length; i++) i];
  rng.shuffle(indices);
  bool sameSequence(List<int> order) =>
      [for (final i in order) picked.words[i]].join(' ') ==
      picked.words.join(' ');
  if (sameSequence(indices)) {
    // تدوير واحد يكسر التطابق إلا إن كانت كل الكلمات متماثلة.
    indices.add(indices.removeAt(0));
  }
  return KidsOrderActivity(
    id: 'order:${picked.surah.number}:${picked.ayah}',
    words: picked.words,
    shuffledIndices: indices,
    surahNumber: picked.surah.number,
    surahName: picked.surah.name,
    ayah: picked.ayah,
  );
}

// --- أنشطة إضافية: نفس القاعدة، بيانات محلية حرفيًا فقط، وإجابة
// صحيحة واحدة تثبت آليًا (تُستبعد أي مشتتات قد تصنع نصًا حقيقيًا
// آخر أو تطابق الإجابة بعد التطبيع). ---

typedef _KidsAyah = ({Surah surah, int ayah, String text, List<String> words});

List<_KidsAyah> _kidsAyahs(QuranData data) => [
  for (final surah in kidsSurahs(data))
    for (var ayah = 1; ayah <= surah.ayahCount; ayah++)
      (
        surah: surah,
        ayah: ayah,
        text: kidsAyahText(data, surah, ayah),
        words: splitAyahWords(kidsAyahText(data, surah, ayah)),
      ),
];

/// «ما الكلمة الناقصة؟» — كلمة وسطى واحدة مخفية من آية قصيرة
/// (٤–٨ كلمات). الكلمة المخفية لا تتكرر في الآية، والمشتتات كلمات
/// حقيقية من السور القصار لا تظهر في الآية ولا تُكملها إلى أي آية
/// حقيقية أخرى في السور القصار، فالإجابة واحدة آليًا.
KidsChoiceActivity? missingWordActivity(QuranData data, {required int seed}) {
  final rng = _Rng(seed * 47 + 19);
  final ayahs = _kidsAyahs(data);
  final realAyahs = {for (final a in ayahs) normalizeArabic(a.text)};
  final candidates = <({_KidsAyah ayah, int index})>[];
  for (final ayah in ayahs) {
    if (ayah.words.length < 4 || ayah.words.length > 8) continue;
    final normalized = [for (final w in ayah.words) normalizeArabic(w)];
    for (var i = 1; i < ayah.words.length - 1; i++) {
      if (normalized[i].length < 2) continue;
      if (normalized.where((w) => w == normalized[i]).length != 1) continue;
      candidates.add((ayah: ayah, index: i));
    }
  }
  if (candidates.isEmpty) return null;
  final picked = candidates[rng.next(candidates.length)];
  final words = picked.ayah.words;
  final correct = words[picked.index];
  final inAyah = {for (final w in words) normalizeArabic(w)};
  final pool = _wordPool(data);
  rng.shuffle(pool);
  final distractors = <String>[];
  for (final entry in pool) {
    if (distractors.length == 2) break;
    if (inAyah.contains(entry.normalized)) continue;
    final rebuilt = [...words]..[picked.index] = entry.word;
    if (realAyahs.contains(normalizeArabic(rebuilt.join(' ')))) continue;
    distractors.add(entry.word);
  }
  final prompt = ([...words]..[picked.index] = '…').join(' ');
  return _choice(
    id: 'missing:${picked.ayah.surah.number}:${picked.ayah.ayah}:${picked.index}',
    kind: KidsActivityKind.missingWord,
    prompt: prompt,
    correct: correct,
    distractors: distractors,
    surah: picked.ayah.surah,
    ayah: picked.ayah.ayah,
    rng: rng,
  );
}

/// «ما نهاية الآية؟» — بداية آية قصيرة (أول كلمتين أو ثلاث) ونهايتها
/// الحقيقية بين نهايات آيات حقيقية أخرى. البداية لا تتكرر في أي آية
/// أخرى من السور القصار، ولا تصنع أي نهاية مشتتة مع البداية آية
/// حقيقية، فالإجابة واحدة آليًا.
KidsChoiceActivity? ayahEndingActivity(QuranData data, {required int seed}) {
  final rng = _Rng(seed * 53 + 23);
  final ayahs = _kidsAyahs(data);
  final realAyahs = {for (final a in ayahs) normalizeArabic(a.text)};
  String prefixOf(_KidsAyah a, int k) =>
      a.words.take(k).map(normalizeArabic).join(' ');
  final candidates = <({_KidsAyah ayah, int prefixWords})>[];
  for (final ayah in ayahs) {
    if (ayah.words.length < 5 || ayah.words.length > 9) continue;
    for (final k in const [2, 3]) {
      if (ayah.words.length - k < 2) continue;
      final prefix = prefixOf(ayah, k);
      final sharing = ayahs
          .where((a) => a.words.length > k && prefixOf(a, k) == prefix)
          .length;
      if (sharing == 1) candidates.add((ayah: ayah, prefixWords: k));
    }
  }
  if (candidates.isEmpty) return null;
  final picked = candidates[rng.next(candidates.length)];
  final k = picked.prefixWords;
  final prefixWords = picked.ayah.words.take(k).toList();
  final correct = picked.ayah.words.skip(k).join(' ');
  final endings = <String>{};
  for (final ayah in ayahs) {
    if (ayah.words.length < k + 2 || ayah.words.length > k + 6) continue;
    endings.add(ayah.words.skip(k).join(' '));
  }
  final pool = endings.toList();
  rng.shuffle(pool);
  final distractors = <String>[];
  final seenNormalized = {normalizeArabic(correct)};
  for (final ending in pool) {
    if (distractors.length == 2) break;
    if (!seenNormalized.add(normalizeArabic(ending))) continue;
    final rebuilt = [...prefixWords, ...splitAyahWords(ending)].join(' ');
    if (realAyahs.contains(normalizeArabic(rebuilt))) continue;
    distractors.add(ending);
  }
  return _choice(
    id: 'ending:${picked.ayah.surah.number}:${picked.ayah.ayah}:$k',
    kind: KidsActivityKind.ayahEnding,
    prompt: '${prefixWords.join(' ')} …',
    correct: correct,
    distractors: distractors,
    surah: picked.ayah.surah,
    ayah: picked.ayah.ayah,
    rng: rng,
  );
}

/// «ذاكرة الكلمات» — آية قصيرة (٣–٧ كلمات) تُعرض أولًا، والطفل وحده
/// يقرر متى تُخفى (لا مؤقت)، ثم يختار كلمة كانت فيها. خيار واحد فقط
/// يظهر في الآية (بعد التطبيع)، والمشتتات كلمات حقيقية من السور
/// القصار لا تظهر فيها. يستطيع الطفل إعادة إظهار الآية بلا عقاب.
KidsChoiceActivity? wordMemoryActivity(QuranData data, {required int seed}) {
  final rng = _Rng(seed * 59 + 29);
  final candidates = [
    for (final ayah in _kidsAyahs(data))
      if (ayah.words.length >= 3 && ayah.words.length <= 7) ayah,
  ];
  if (candidates.isEmpty) return null;
  final picked = candidates[rng.next(candidates.length)];
  final usable = [
    for (final word in picked.words)
      if (normalizeArabic(word).length >= 2) word,
  ];
  if (usable.isEmpty) return null;
  final correct = usable[rng.next(usable.length)];
  final inAyah = {for (final w in picked.words) normalizeArabic(w)};
  final pool = _wordPool(data);
  rng.shuffle(pool);
  final distractors = <String>[];
  for (final entry in pool) {
    if (distractors.length == 2) break;
    if (inAyah.contains(entry.normalized)) continue;
    distractors.add(entry.word);
  }
  return _choice(
    id: 'memory:${picked.surah.number}:${picked.ayah}:${normalizeArabic(correct)}',
    kind: KidsActivityKind.wordMemory,
    prompt: picked.text,
    correct: correct,
    distractors: distractors,
    surah: picked.surah,
    ayah: picked.ayah,
    rng: rng,
  );
}

/// «كم مرة تظهر الكلمة في السورة؟» — سورة قصيرة كاملة (٣–٥ آيات،
/// ٢٤ كلمة فأقل) معروضة حرفيًا، وكلمة تتكرر فيها بصورتها نفسها
/// مرتين فأكثر ولا توجد لها صورة أخرى بعد التطبيع، فالعدّ البصري
/// لا يلتبس. خيارات العدد أرقام فقط.
KidsChoiceActivity? repeatedWordActivity(QuranData data, {required int seed}) {
  final rng = _Rng(seed * 61 + 31);
  final candidates =
      <({Surah surah, List<String> texts, String word, int count})>[];
  for (final surah in kidsSurahs(data)) {
    if (surah.ayahCount < 3 || surah.ayahCount > 5) continue;
    final texts = [
      for (var ayah = 1; ayah <= surah.ayahCount; ayah++)
        kidsAyahText(data, surah, ayah),
    ];
    final words = [for (final text in texts) ...splitAyahWords(text)];
    if (words.length > 24) continue;
    final exact = <String, int>{};
    final normalizedCounts = <String, int>{};
    for (final word in words) {
      exact[word] = (exact[word] ?? 0) + 1;
      final normalized = normalizeArabic(word);
      normalizedCounts[normalized] = (normalizedCounts[normalized] ?? 0) + 1;
    }
    for (final entry in exact.entries) {
      final normalized = normalizeArabic(entry.key);
      if (entry.value < 2 || normalized.length < 2) continue;
      if (normalizedCounts[normalized] != entry.value) continue;
      candidates.add((
        surah: surah,
        texts: texts,
        word: entry.key,
        count: entry.value,
      ));
    }
  }
  if (candidates.isEmpty) return null;
  final picked = candidates[rng.next(candidates.length)];
  final patterns = <List<int>>[
    [picked.count + 1, picked.count + 2],
    [picked.count - 1, picked.count + 1],
    if (picked.count > 3) [picked.count - 2, picked.count - 1],
  ];
  final distractors = patterns[rng.next(patterns.length)];
  final options = [picked.count, ...distractors].map((n) => '$n').toList();
  rng.shuffle(options);
  return KidsChoiceActivity(
    id: 'repeat:${picked.surah.number}:${normalizeArabic(picked.word)}',
    kind: KidsActivityKind.repeatedWord,
    prompt: picked.texts.join('\n'),
    options: options,
    correctIndex: options.indexOf('${picked.count}'),
    surahNumber: picked.surah.number,
    surahName: picked.surah.name,
    ayah: 0,
    promptWord: picked.word,
  );
}

/// «رتّب آيات السورة» — سورة قصيرة كاملة (٣–٥ آيات) كل آياتها
/// متمايزة النص بعد التطبيع (سورة فيها آية مكررة النص تُستبعد، فلا
/// ترتيبين صحيحين)، مبعثرة حتميًا وبترتيب عرض مختلف عن الصحيح.
KidsSurahOrderActivity? surahOrderActivity(
  QuranData data, {
  required int seed,
}) {
  final rng = _Rng(seed * 67 + 37);
  final candidates = <({Surah surah, List<String> ayahs})>[];
  for (final surah in kidsSurahs(data)) {
    if (surah.ayahCount < 3 || surah.ayahCount > 5) continue;
    final ayahs = [
      for (var ayah = 1; ayah <= surah.ayahCount; ayah++)
        kidsAyahText(data, surah, ayah),
    ];
    if (ayahs.map(normalizeArabic).toSet().length != ayahs.length) continue;
    candidates.add((surah: surah, ayahs: ayahs));
  }
  if (candidates.isEmpty) return null;
  final picked = candidates[rng.next(candidates.length)];
  final indices = [for (var i = 0; i < picked.ayahs.length; i++) i];
  rng.shuffle(indices);
  if ([for (final i in indices) picked.ayahs[i]].join('\n') ==
      picked.ayahs.join('\n')) {
    indices.add(indices.removeAt(0));
  }
  return KidsSurahOrderActivity(
    id: 'surahorder:${picked.surah.number}',
    ayahs: picked.ayahs,
    shuffledIndices: indices,
    surahNumber: picked.surah.number,
    surahName: picked.surah.name,
  );
}
