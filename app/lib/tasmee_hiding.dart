// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

// الإخفاء التدريجي في التسميع اليدوي لتطبيق «إصغاء».
//
// منطق نقي حتمي بلا عشوائية وبلا ويدجت: نص الآية يأتي دائمًا من
// بيانات المصحف المحلية (Tanzil) عبر الجلسة، وهذا الملف لا يحمل أي
// نص آية. الإخفاء أداة تدرب هادئة: لا عقاب ولا مقارنة ولا تسجيل
// لعدد التلميحات في أي ملخص أو إحصاء، والكشف عند الحاجة متاح دائمًا
// كلمةً كلمة أو الآية كاملة.
//
// الأوضاع:
// - [TasmeeHideMode.ayahs]: إخفاء الآية كاملة (السلوك الأصلي).
// - [TasmeeHideMode.words]: إخفاء كلمات متزايد بمستوى ١–٤
//   (٢٥٪ ثم ٥٠٪ ثم ٧٥٪ ثم كل الكلمات) بنمط ثابت متداخل: كلمات
//   المستوى الأدنى تبقى مخفية في الأعلى، فيتقدم المستخدم على الآية
//   نفسها بلا مفاجآت.
// - [TasmeeHideMode.firstWord]: أول كلمة ظاهرة تلميحًا والباقي مخفي.
// - [TasmeeHideMode.firstLetters]: أول حرف من كل كلمة تلميحًا.
//
// الكشف عند الطلب: [TasmeeHidingController.revealNextWord] يكشف أول
// كلمة مخفية/مُلمَّحة بترتيب القراءة، مرة بعد مرة، حتى تظهر الآية.

/// وضع إخفاء الآيات/الكلمات في جلسة التسميع اليدوية.
enum TasmeeHideMode {
  /// إخفاء الآية كاملة حتى تُكشف.
  ayahs,

  /// إخفاء نسبة متزايدة من الكلمات بحسب المستوى.
  words,

  /// أول كلمة ظاهرة تلميحًا وبقية الكلمات مخفية.
  firstWord,

  /// أول حرف من كل كلمة ظاهر تلميحًا وبقية الكلمة مخفية.
  firstLetters,
}

/// إعدادات الإخفاء التدريجي المحفوظة محليًا على الجهاز.
class TasmeeHidingSettings {
  const TasmeeHidingSettings({
    this.mode = TasmeeHideMode.ayahs,
    this.wordLevel = 1,
  }) : assert(wordLevel >= minWordLevel && wordLevel <= maxWordLevel);

  static const int minWordLevel = 1;
  static const int maxWordLevel = 4;

  final TasmeeHideMode mode;

  /// مستوى إخفاء الكلمات ١–٤ (يُستخدم في وضع [TasmeeHideMode.words]).
  final int wordLevel;

  /// نسبة الكلمات المخفية في المستوى الحالي (٢٥/٥٠/٧٥/١٠٠).
  int get hiddenPercent => wordLevel * 25;

  TasmeeHidingSettings copyWith({TasmeeHideMode? mode, int? wordLevel}) {
    return TasmeeHidingSettings(
      mode: mode ?? this.mode,
      wordLevel: (wordLevel ?? this.wordLevel).clamp(
        minWordLevel,
        maxWordLevel,
      ),
    );
  }

  String encode() =>
      jsonEncode({'v': 1, 'mode': mode.name, 'level': wordLevel});

  /// فك متسامح: أي تلف أو قيمة مجهولة يعود للافتراضي الآمن
  /// (إخفاء الآيات) ولا يعطّل فتح التسميع أبدًا.
  static TasmeeHidingSettings decode(String? raw) {
    if (raw == null || raw.isEmpty || raw.length > 1024) {
      return const TasmeeHidingSettings();
    }
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) {
        return const TasmeeHidingSettings();
      }
      final mode = TasmeeHideMode.values.firstWhere(
        (m) => m.name == json['mode'],
        orElse: () => TasmeeHideMode.ayahs,
      );
      // نسخة مستقبلية بشكل مختلف لا تُفسَّر بتخمين: الافتراضي
      // الآمن. إصدار حاضر بنوع خاطئ («2» نصًا) كذلك، وغيابه
      // وحده يُتسامح معه.
      final version = json['v'];
      if (version != null && version != 1) {
        return const TasmeeHidingSettings();
      }
      final level = json['level'];
      // مستوى كسري («2.5») تلف لا اختيار: تقريبه كان يخترع
      // مستوى لم يختره المستخدم، فيعود للافتراضي كما النوع
      // الخاطئ. الصحيح المتضخم يُحصر كما كان، والحصر قبل أي
      // تقريب فلا فيض لقيمة هائلة.
      final clampedLevel = level is num && level.isFinite
          ? level.clamp(minWordLevel, maxWordLevel)
          : null;
      return TasmeeHidingSettings(
        mode: mode,
        wordLevel:
            clampedLevel != null && clampedLevel == clampedLevel.roundToDouble()
            ? clampedLevel.round()
            : 1,
      );
    } catch (_) {
      return const TasmeeHidingSettings();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is TasmeeHidingSettings &&
      other.mode == mode &&
      other.wordLevel == wordLevel;

  @override
  int get hashCode => Object.hash(mode, wordLevel);

  @override
  String toString() => 'TasmeeHidingSettings(${mode.name}, $wordLevel)';
}

/// رمز إخفاء الكلمة: ثابت الطول عمدًا حتى لا يسرّب طول الكلمة.
const String kTasmeeWordMask = '•••';

/// رمز بقية الكلمة بعد حرف التلميح.
const String kTasmeeHintMask = '••';

bool _isArabicLetter(int rune) =>
    (rune >= 0x0621 && rune <= 0x064A) || // ء–ي
    (rune >= 0x066E && rune <= 0x06D3); // حروف موسعة وٱ–ۓ

bool _isCombiningMark(int rune) =>
    (rune >= 0x064B && rune <= 0x065F) || // تشكيل
    rune == 0x0640 || // تطويل
    rune == 0x0670 || // ألف خنجرية
    (rune >= 0x06D6 && rune <= 0x06ED); // علامات وقف ملتصقة

/// هل الرمز كلمة قرآنية؟ علامات الوقف المستقلة في بيانات Tanzil
/// (ۚ ۖ ۗ ۙ ۘ ۩ ۛ ۜ) ليست كلمات: لا تُحسب ولا تُخفى، وتبقى ظاهرة
/// كما هي في المصحف.
bool isTasmeeWordToken(String token) => token.runes.any(_isArabicLetter);

/// أول حرف من الكلمة مع تشكيله الملتصق به (مثل «بِ» من «بِسْمِ»)،
/// تلميحًا لا يكشف بقية الكلمة. كلمة بلا حرف عربي تعود كما هي.
String tasmeeFirstLetterHint(String word) {
  final runes = word.runes.toList();
  final start = runes.indexWhere(_isArabicLetter);
  if (start < 0) return word;
  var end = start + 1;
  while (end < runes.length && _isCombiningMark(runes[end])) {
    end++;
  }
  return String.fromCharCodes(runes.sublist(start, end));
}

/// عدد الكلمات المخفية في [wordCount] كلمة عند [level] (١–٤):
/// ربع/نصف/ثلاثة أرباع/الكل، مقربًا لأعلى حتى يخفي المستوى الأول
/// كلمة واحدة على الأقل في الآية القصيرة.
int tasmeeHiddenWordCount(int wordCount, int level) {
  if (wordCount <= 0) return 0;
  final clamped = level.clamp(
    TasmeeHidingSettings.minWordLevel,
    TasmeeHidingSettings.maxWordLevel,
  );
  if (clamped >= TasmeeHidingSettings.maxWordLevel) return wordCount;
  return (wordCount * clamped / 4).ceil().clamp(1, wordCount);
}

int _bitReversedPriority(int index) {
  // أولوية حتمية متباعدة (van der Corput): عكس بتات (index+1) في
  // ١٢ بتًا يعطي ترتيبًا ثابتًا تنتشر فيه الكلمات المخفية على الآية
  // كلها، ومجموعات المستويات متداخلة بالبناء (الأدنى جزء من الأعلى).
  var value = index + 1;
  var reversed = 0;
  for (var bit = 0; bit < 12; bit++) {
    reversed = (reversed << 1) | (value & 1);
    value >>= 1;
  }
  return reversed;
}

/// فهارس الكلمات المخفية (0-based بترتيب القراءة) في آية من
/// [wordCount] كلمة عند [level]. حتمية تمامًا: المدخلات نفسها تعطي
/// المجموعة نفسها في كل جلسة وجهاز.
Set<int> tasmeeHiddenWordIndices(int wordCount, int level) {
  final count = tasmeeHiddenWordCount(wordCount, level);
  if (count == 0) return const {};
  final order = [for (var i = 0; i < wordCount; i++) i]
    ..sort((a, b) {
      final byPriority = _bitReversedPriority(a)
          .compareTo(_bitReversedPriority(b));
      return byPriority != 0 ? byPriority : a.compareTo(b);
    });
  return order.take(count).toSet();
}

/// رمز واحد في عرض الآية بعد الإخفاء.
class TasmeeDisplayToken {
  const TasmeeDisplayToken({
    required this.text,
    required this.isWord,
    this.hidden = false,
    this.hint = false,
  });

  /// النص المعروض: الكلمة نفسها، أو [kTasmeeWordMask]، أو حرف
  /// التلميح متبوعًا بـ[kTasmeeHintMask]، أو علامة وقف كما هي.
  final String text;

  /// كلمة قرآنية (لا علامة وقف مستقلة).
  final bool isWord;

  /// الكلمة مخفية كاملة خلف رمز الإخفاء.
  final bool hidden;

  /// الكلمة مُلمَّحة بأول حرف فقط.
  final bool hint;
}

/// نتيجة إخفاء آية واحدة: رموز العرض وعدّادات وصفية فقط
/// (لا نتيجة ولا مقارنة؛ العدّ ليعرف المستخدم كم بقي مخفيًا).
class TasmeeMaskedAyah {
  const TasmeeMaskedAyah({
    required this.tokens,
    required this.totalWords,
    required this.hiddenWords,
    required this.hintedWords,
  });

  final List<TasmeeDisplayToken> tokens;
  final int totalWords;

  /// كلمات مخفية كاملة الآن.
  final int hiddenWords;

  /// كلمات ظاهرة بأول حرف فقط الآن.
  final int hintedWords;

  int get shownWords => totalWords - hiddenWords - hintedWords;

  /// كلمات لم تظهر كاملة بعد (مخفية أو مُلمَّحة): ما يمكن كشفه
  /// تباعًا بزر «اكشف الكلمة التالية».
  int get revealableWords => hiddenWords + hintedWords;

  bool get isFullyShown => revealableWords == 0;
  bool get isFullyHidden => totalWords > 0 && hiddenWords == totalWords;

  /// نص العرض الكامل بمسافات مفردة، للبطاقة وقائمة الآيات.
  String get displayText => tokens.map((t) => t.text).join(' ');
}

/// يخفي [ayahText] (من بيانات المصحف المحلية) بحسب [settings]،
/// مع كشف أول [extraRevealedWords] كلمة مخفية/مُلمَّحة بترتيب
/// القراءة (كشف تدريجي عند الطلب). [fullyRevealed] يتجاوز الإخفاء
/// كله (آية كشفها المستخدم كاملة).
TasmeeMaskedAyah maskTasmeeAyah(
  String ayahText,
  TasmeeHidingSettings settings, {
  int extraRevealedWords = 0,
  bool fullyRevealed = false,
}) {
  final rawTokens = ayahText
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList();
  final wordCount = rawTokens.where(isTasmeeWordToken).length;

  // حالة كل كلمة بترتيب القراءة قبل الكشف الإضافي: 0 ظاهرة،
  // 1 مُلمَّحة، 2 مخفية.
  final states = List<int>.filled(wordCount, 0);
  if (!fullyRevealed && wordCount > 0) {
    switch (settings.mode) {
      case TasmeeHideMode.ayahs:
        states.fillRange(0, wordCount, 2);
      case TasmeeHideMode.words:
        for (final i in tasmeeHiddenWordIndices(
          wordCount,
          settings.wordLevel,
        )) {
          states[i] = 2;
        }
      case TasmeeHideMode.firstWord:
        states.fillRange(1, wordCount, 2);
      case TasmeeHideMode.firstLetters:
        // كلمة من حرف واحد (صٓ/قٓ/نٓ في أوائل السور) تلميحُها هو
        // الكلمة كاملة، فتظهر كما هي ولا تُحسب «لم تظهر بعد» ولا
        // تحتاج كشفًا يعيد عرض الحرف نفسه.
        final words = rawTokens.where(isTasmeeWordToken).toList();
        for (var i = 0; i < wordCount; i++) {
          states[i] = tasmeeFirstLetterHint(words[i]) == words[i] ? 0 : 1;
        }
    }
    // الكشف عند الطلب بترتيب القراءة، لا بترتيب أولوية الإخفاء:
    // المستخدم يسمّع من أول الآية فيكشف ما يحتاجه حيث وصل.
    var remaining = extraRevealedWords.clamp(0, wordCount);
    for (var i = 0; i < wordCount && remaining > 0; i++) {
      if (states[i] != 0) {
        states[i] = 0;
        remaining--;
      }
    }
  }

  final tokens = <TasmeeDisplayToken>[];
  var wordIndex = 0;
  var hidden = 0;
  var hinted = 0;
  for (final raw in rawTokens) {
    if (!isTasmeeWordToken(raw)) {
      tokens.add(TasmeeDisplayToken(text: raw, isWord: false));
      continue;
    }
    final state = states[wordIndex++];
    switch (state) {
      case 2:
        hidden++;
        tokens.add(
          const TasmeeDisplayToken(
            text: kTasmeeWordMask,
            isWord: true,
            hidden: true,
          ),
        );
      case 1:
        hinted++;
        tokens.add(
          TasmeeDisplayToken(
            text: '${tasmeeFirstLetterHint(raw)}$kTasmeeHintMask',
            isWord: true,
            hint: true,
          ),
        );
      default:
        tokens.add(TasmeeDisplayToken(text: raw, isWord: true));
    }
  }
  return TasmeeMaskedAyah(
    tokens: List.unmodifiable(tokens),
    totalWords: wordCount,
    hiddenWords: hidden,
    hintedWords: hinted,
  );
}

/// الكلمة التي سيكشفها [TasmeeHidingController.revealNextWord]
/// تاليًا (أول مخفية/مُلمَّحة بترتيب القراءة)، أو null إن ظهرت
/// الآية كاملة. تُستخدم لإعلان الكلمة المكشوفة لقارئ الشاشة فور
/// كشفها بدل إجباره على إعادة قراءة الآية كلها للعثور عليها.
String? tasmeeNextRevealableWord(
  String ayahText,
  TasmeeHidingSettings settings, {
  int extraRevealedWords = 0,
}) {
  final masked = maskTasmeeAyah(
    ayahText,
    settings,
    extraRevealedWords: extraRevealedWords,
  );
  final words = ayahText
      .split(RegExp(r'\s+'))
      .where(isTasmeeWordToken)
      .toList();
  var wordIndex = 0;
  for (final token in masked.tokens) {
    if (!token.isWord) continue;
    if (token.hidden || token.hint) return words[wordIndex];
    wordIndex++;
  }
  return null;
}

/// حالة الإخفاء داخل جلسة واحدة: الإعدادات + كلمات كُشفت عند
/// الطلب لكل آية (بفهرسها داخل النطاق). لا يُحفظ شيء من هذا في
/// ملخص أو إحصاء؛ يموت مع الجلسة.
class TasmeeHidingController {
  TasmeeHidingController([this._settings = const TasmeeHidingSettings()]);

  TasmeeHidingSettings _settings;
  final Map<int, int> _extraByAyah = {};

  /// كاش تقنيع لكل آية: قائمة النطاق قد تحمل مئات الآيات، ومؤقت
  /// الجلسة يعيد بناء الواجهة كل نصف ثانية؛ بلا كاش يُعاد تقنيع
  /// النطاق كله (فرز أولويات لكل آية) مع كل نبضة مؤقت. يُبطَل
  /// عند تغيير الإعدادات أو كشف كلمة أو إعادة ضبط آية.
  final Map<int, ({String text, bool fullyRevealed, TasmeeMaskedAyah masked})>
  _maskedCache = {};

  TasmeeHidingSettings get settings => _settings;

  /// تغيير الوضع/المستوى يبدأ الكشف الإضافي من الصفر، حتى يكون
  /// أثر الاختيار واضحًا ومتوقعًا.
  void updateSettings(TasmeeHidingSettings settings) {
    if (settings == _settings) return;
    _settings = settings;
    _extraByAyah.clear();
    _maskedCache.clear();
  }

  int extraRevealedFor(int ayahIndex) => _extraByAyah[ayahIndex] ?? 0;

  /// لقطة الكلمات المكشوفة عند الطلب لكل آية، لحفظ جلسة قابلة
  /// للاستئناف على الجهاز. لا تدخل ملخصًا ولا إحصاء.
  Map<int, int> get extraRevealedSnapshot =>
      Map.unmodifiable(Map.of(_extraByAyah));

  /// يستعيد كلمات مكشوفة من لقطة جلسة سابقة؛ قيم تالفة (فهرس
  /// سالب/عدد غير موجب) تُتجاهل، والزائد عن كلمات الآية يُحصر
  /// عند التقنيع نفسه.
  void restoreExtraRevealed(Map<int, int> extraByAyah) {
    _extraByAyah
      ..clear()
      ..addEntries(extraByAyah.entries.where((e) => e.key >= 0 && e.value > 0));
    _maskedCache.clear();
  }

  TasmeeMaskedAyah maskedAyah(
    int ayahIndex,
    String ayahText, {
    bool fullyRevealed = false,
  }) {
    final cached = _maskedCache[ayahIndex];
    if (cached != null &&
        cached.text == ayahText &&
        cached.fullyRevealed == fullyRevealed) {
      return cached.masked;
    }
    final masked = maskTasmeeAyah(
      ayahText,
      _settings,
      extraRevealedWords: extraRevealedFor(ayahIndex),
      fullyRevealed: fullyRevealed,
    );
    _maskedCache[ayahIndex] = (
      text: ayahText,
      fullyRevealed: fullyRevealed,
      masked: masked,
    );
    return masked;
  }

  /// الكلمة التي سيكشفها [revealNextWord] تاليًا في هذه الآية.
  String? nextRevealableWord(int ayahIndex, String ayahText) =>
      tasmeeNextRevealableWord(
        ayahText,
        _settings,
        extraRevealedWords: extraRevealedFor(ayahIndex),
      );

  bool canRevealMore(int ayahIndex, String ayahText) =>
      maskedAyah(ayahIndex, ayahText).revealableWords > 0;

  /// يكشف الكلمة المخفية/المُلمَّحة التالية بترتيب القراءة في آية
  /// [ayahIndex]. يعيد false إن لم يبقَ ما يُكشف. لا حدّ ولا عقاب:
  /// الكشف متاح حتى تظهر الآية كاملة.
  bool revealNextWord(int ayahIndex, String ayahText) {
    if (!canRevealMore(ayahIndex, ayahText)) return false;
    _extraByAyah[ayahIndex] = extraRevealedFor(ayahIndex) + 1;
    _maskedCache.remove(ayahIndex);
    return true;
  }

  /// إعادة آية لحالتها المخفية بحسب الوضع (عند إخفائها من جديد).
  void resetAyah(int ayahIndex) {
    _extraByAyah.remove(ayahIndex);
    _maskedCache.remove(ayahIndex);
  }

  void resetAll() {
    _extraByAyah.clear();
    _maskedCache.clear();
  }
}

// --- حفظ الإعدادات محليًا ---

/// مخزن إعدادات الإخفاء التدريجي. المفتاح مسجل في سجلّ البيانات
/// المحلية (`kLocalDataRegistry` في settings.dart) فيدخل النسخة
/// الاحتياطية ويشمله الحذف الشامل.
abstract interface class TasmeeHidingStore {
  Future<TasmeeHidingSettings> load();
  Future<void> save(TasmeeHidingSettings settings);
}

class SharedPrefsTasmeeHidingStore implements TasmeeHidingStore {
  const SharedPrefsTasmeeHidingStore();

  static const String key = 'isghaa.tasmee_hiding.v1';

  @override
  Future<TasmeeHidingSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return TasmeeHidingSettings.decode(safePrefsString(prefs, key));
  }

  @override
  Future<void> save(TasmeeHidingSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    // false = لم تصل القرص: تُرمى فتعلن شاشة التسميع تعذّر
    // الحفظ (مسار _hidingStoreErrorKey القائم) بدل اختيار
    // إخفاء يختفي صامتًا عند إعادة الفتح.
    if (!await prefs.setString(key, settings.encode())) {
      throw StateError('tasmee hiding settings save failed');
    }
  }
}

/// مخزن ذاكرة للاختبارات والمعاينات.
class MemoryTasmeeHidingStore implements TasmeeHidingStore {
  MemoryTasmeeHidingStore([this._settings = const TasmeeHidingSettings()]);

  TasmeeHidingSettings _settings;
  int saveCount = 0;

  @override
  Future<TasmeeHidingSettings> load() async => _settings;

  @override
  Future<void> save(TasmeeHidingSettings settings) async {
    saveCount++;
    _settings = settings;
  }
}
