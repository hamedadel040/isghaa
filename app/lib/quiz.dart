import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'adhkar.dart';
import 'hadith.dart' hide normalizeArabic;
import 'tafsir.dart';
import 'quran_data.dart';
import 'i18n.dart';

// طبقة المسابقات والاختبارات في «إصغاء».
//
// كل الأسئلة مولّدة حتميًا (ببذرة) من البيانات المحلية القائمة فقط:
// المصحف (QuranData) والأذكار (AdhkarData) والأحاديث (HadithData)
// والتفسير الميسر (TafsirData). لا أسئلة فقه أو فتاوى،
// ولا أي محتوى مخترع: كل إجابة وشرحها مأخوذان من نص الآية/الذكر أو
// من بيانات السورة في المصحف المحلي، ويُذكر مصدر كل سؤال صراحة.
//
// النتائج محلية على الجهاز فقط (أفضل نتائج + تاريخ جلسات المستخدم
// نفسه)، بلا مقارنة مع أي شخص آخر وبلا ترتيب مهين.

enum QuizDifficulty {
  easy('سهل', points: 10, timerSeconds: 60),
  medium('متوسط', points: 20, timerSeconds: 45),
  hard('صعب', points: 30, timerSeconds: 30);

  const QuizDifficulty(
    this.label, {
    required this.points,
    required this.timerSeconds,
  });

  final String label;

  String labelFor(AppLanguage language) => label.tr(language);

  /// نقاط السؤال الصحيح (على الصواب فقط، لا على السرعة).
  final int points;

  /// المؤقت الافتراضي لكل سؤال عند تفعيله.
  final int timerSeconds;
}

enum QuizQuestionType {
  ayahCompletion('إكمال آية'),
  ayahSurah('آية من أي سورة؟'),
  surahType('مكية أم مدنية؟'),
  surahOrder('ترتيب السورة'),
  surahStartJuz('جزء بداية السورة'),
  surahAyahCount('عدد آيات السورة'),
  dhikrCompletion('إكمال ذكر'),
  dhikrRepeat('عدد تكرار الذكر'),
  hadithCompletion('إكمال حديث'),
  hadithCollection('الحديث من أي مجموعة؟'),
  ayahMeaning('معنى الآية');

  const QuizQuestionType(this.label);

  final String label;

  String labelFor(AppLanguage language) => label.tr(language);

  static const quranTypes = {
    QuizQuestionType.ayahCompletion,
    QuizQuestionType.ayahSurah,
  };

  static const surahTypes = {
    QuizQuestionType.surahType,
    QuizQuestionType.surahOrder,
    QuizQuestionType.surahStartJuz,
    QuizQuestionType.surahAyahCount,
  };

  static const adhkarTypes = {
    QuizQuestionType.dhikrCompletion,
    QuizQuestionType.dhikrRepeat,
  };

  static const hadithTypes = {
    QuizQuestionType.hadithCompletion,
    QuizQuestionType.hadithCollection,
  };

  static const meaningTypes = {QuizQuestionType.ayahMeaning};
}

class QuizQuestion {
  const QuizQuestion({
    required this.id,
    required this.type,
    required this.difficulty,
    required this.prompt,
    required this.options,
    required this.correctIndex,
    required this.explanation,
    required this.source,
    required this.points,
    this.quote,
    this.surahNumber,
    this.ayahNumber,
    this.categoryId,
    this.dhikrId,
    this.hadithId,
    this.promptLocalized,
    this.optionsLocalized,
    this.explanationLocalized,
    this.sourceLocalized,
  });

  /// معرّف ثابت للسؤال داخل الجلسة (لمنع التكرار وللاختبارات).
  final String id;
  final QuizQuestionType type;
  final QuizDifficulty difficulty;

  /// نص السؤال، مثل «أكمل الآية:» أو «كم عدد آيات سورة الكهف؟».
  final String prompt;

  /// نص الآية/الذكر المعروض مع السؤال إن وجد.
  final String? quote;

  final List<String> options;
  final int correctIndex;

  /// شرح الإجابة، مصدره البيانات المحلية نفسها.
  final String explanation;

  /// مصدر السؤال، مثل «سورة البقرة، الآية 255 — المصحف المحلي».
  final String source;

  final int points;

  // موضوع السؤال في البيانات (للتحقق والربط لاحقًا بالمصحف/الأذكار).
  final int? surahNumber;
  final int? ayahNumber;
  final String? categoryId;
  final String? dhikrId;
  final String? hadithId;

  // Localized renderings of the interface chrome around the
  // question (prompt/explanation/source/options), built by the
  // generator from the same local data. The Arabic fields above stay
  // the source form (determinism/tests); the ayah/dhikr [quote]
  // itself is religious content and stays Arabic RTL in every UI
  // language. Null in hand-built questions (tests): the Arabic
  // field is then shown as-is.
  final String Function(AppLanguage)? promptLocalized;
  final List<String> Function(AppLanguage)? optionsLocalized;
  final String Function(AppLanguage)? explanationLocalized;
  final String Function(AppLanguage)? sourceLocalized;

  String promptFor(AppLanguage language) =>
      promptLocalized?.call(language) ?? prompt;
  List<String> optionsFor(AppLanguage language) =>
      optionsLocalized?.call(language) ?? options;
  String explanationFor(AppLanguage language) =>
      explanationLocalized?.call(language) ?? explanation;
  String sourceFor(AppLanguage language) =>
      sourceLocalized?.call(language) ?? source;

  String get correctOption => options[correctIndex];
  String correctOptionFor(AppLanguage language) =>
      optionsFor(language)[correctIndex];
  bool isCorrect(int optionIndex) => optionIndex == correctIndex;
}

/// مولّد أسئلة حتمي قابل للبذر.
///
/// نفس البذرة + نفس المعطيات = نفس الأسئلة بنفس الترتيب والاختيارات،
/// على أي منصة (مولّد أرقام خاص بنا، لا يعتمد على تنفيذ Random).
/// استدعاء [generate] مرة ثانية على نفس المولّد يكمل التسلسل فيعطي
/// أسئلة مختلفة؛ أنشئ مولّدًا جديدًا بنفس البذرة لإعادة الإنتاج.
class QuizGenerator {
  QuizGenerator({
    required this.quran,
    required this.adhkar,
    this.hadith,
    this.tafsir,
    required int seed,
  }) : _rng = _Rng(seed);

  final QuranData quran;
  final AdhkarData adhkar;
  final HadithData? hadith;
  final TafsirData? tafsir;
  final _Rng _rng;

  // فهارس تُبنى مرة واحدة لكل نسخة بيانات وتُشارك بين الجلسات.
  static final Expando<_QuranIndex> _quranIndexes = Expando();
  static final Expando<_AdhkarIndex> _adhkarIndexes = Expando();

  _QuranIndex get _qi => _quranIndexes[quran] ??= _QuranIndex(quran);
  _AdhkarIndex get _ai => _adhkarIndexes[adhkar] ??= _AdhkarIndex(adhkar);

  /// يولّد [count] سؤالًا بلا تكرار للموضوع نفسه داخل الجلسة،
  /// موزعة بالتناوب على [types] (الافتراضي: كل الأنواع).
  ///
  /// قد يعيد أقل من [count] فقط إن استُنفدت الموضوعات المتاحة
  /// (لا يحدث عمليًا مع البيانات الكاملة وcount <= 50).
  List<QuizQuestion> generate({
    required int count,
    required QuizDifficulty difficulty,
    Set<QuizQuestionType>? types,
  }) {
    if (count < 1 || count > 50) {
      throw ArgumentError.value(count, 'count', 'must be 1..50');
    }
    final allowed = types ?? QuizQuestionType.values.toSet();
    if (allowed.isEmpty) {
      throw ArgumentError.value(types, 'types', 'must not be empty');
    }
    // ترتيب الأنواع ثابت (ترتيب الـenum) ثم يُخلط بالبذرة، حتى لا
    // يؤثر ترتيب إدخال الـSet على الحتمية.
    final cycle = [
      for (final t in QuizQuestionType.values)
        if (allowed.contains(t)) t,
    ];
    _rng.shuffle(cycle);

    final questions = <QuizQuestion>[];
    final usedSubjects = <String>{};
    var cursor = 0;
    while (questions.length < count) {
      var progressed = false;
      for (var step = 0; step < cycle.length; step++) {
        final type = cycle[(cursor + step) % cycle.length];
        final question = _tryGenerate(type, difficulty, usedSubjects);
        if (question != null) {
          questions.add(question);
          cursor = (cursor + step + 1) % cycle.length;
          progressed = true;
          break;
        }
      }
      if (!progressed) break; // استُنفدت الموضوعات المتاحة.
    }
    return questions;
  }

  QuizQuestion? _tryGenerate(
    QuizQuestionType type,
    QuizDifficulty difficulty,
    Set<String> usedSubjects,
  ) {
    // بيانات ضيقة/فارغة (كل السور أطول من سقف المستوى، أو لا
    // أذكار): النوع يُتخطى لنوع آخر بدل انهيار بدء الاختبار
    // باختيار من قائمة فارغة، كما في مشتتات النطاق الضيق.
    if (QuizQuestionType.adhkarTypes.contains(type)) {
      if (_ai.entries.isEmpty) return null;
    } else if (QuizQuestionType.hadithTypes.contains(type)) {
      if (hadith == null || hadith!.totalCount < 4) return null;
    } else if (type == QuizQuestionType.ayahMeaning) {
      if (tafsir == null || _surahPool(difficulty).isEmpty) return null;
    } else if (_surahPool(difficulty).isEmpty) {
      return null;
    }
    for (var attempt = 0; attempt < 80; attempt++) {
      final question = switch (type) {
        QuizQuestionType.ayahCompletion => _ayahCompletion(difficulty),
        QuizQuestionType.ayahSurah => _ayahSurah(difficulty),
        QuizQuestionType.surahType => _surahType(difficulty),
        QuizQuestionType.surahOrder => _surahOrder(difficulty),
        QuizQuestionType.surahStartJuz => _surahStartJuz(difficulty),
        QuizQuestionType.surahAyahCount => _surahAyahCount(difficulty),
        QuizQuestionType.dhikrCompletion => _dhikrCompletion(difficulty),
        QuizQuestionType.dhikrRepeat => _dhikrRepeat(difficulty),
        QuizQuestionType.hadithCompletion => _hadithCompletion(difficulty),
        QuizQuestionType.hadithCollection => _hadithCollection(difficulty),
        QuizQuestionType.ayahMeaning => _ayahMeaning(difficulty),
      };
      if (question == null) continue;
      if (!usedSubjects.add(_subjectOf(question))) continue;
      return question;
    }
    return null;
  }

  /// موضوع واحد لا يتكرر في الجلسة ولو اختلف نوع السؤال عنه.
  String _subjectOf(QuizQuestion q) => switch (q.type) {
    QuizQuestionType.ayahCompletion ||
    QuizQuestionType.ayahSurah => 'ayah:${q.surahNumber}:${q.ayahNumber}',
    QuizQuestionType.surahType ||
    QuizQuestionType.surahOrder ||
    QuizQuestionType.surahStartJuz ||
    QuizQuestionType.surahAyahCount => 'surah:${q.surahNumber}',
    QuizQuestionType.dhikrCompletion ||
    QuizQuestionType.dhikrRepeat => 'dhikr:${q.id.split(':').last}',
    QuizQuestionType.hadithCompletion ||
    QuizQuestionType.hadithCollection => 'hadith:${q.hadithId}',
    QuizQuestionType.ayahMeaning => 'meaning:${q.surahNumber}:${q.ayahNumber}',
  };

  // ------------------------------------------------------------------
  // مساعدات اختيار
  // ------------------------------------------------------------------

  /// سور قصيرة نسبيًا للمستوى السهل (الأقرب للحفظ عادة)، وتتسع
  /// الدائرة مع الصعوبة. هذا اختيار تربوي في التوليد، لا حكم شرعي.
  List<Surah> _surahPool(QuizDifficulty difficulty) {
    final maxAyahs = switch (difficulty) {
      QuizDifficulty.easy => 50,
      QuizDifficulty.medium => 120,
      QuizDifficulty.hard => 286,
    };
    return [
      for (final s in quran.surahs)
        // سورة بلا آيات (بيانات مصغرة/تالفة) لا تصنع سؤال آية
        // ولا عدد آيات؛ اختيارها كان ينهار عند nextInt(0).
        if (s.ayahCount >= 1 && s.ayahCount <= maxAyahs) s,
    ];
  }

  Surah _pickSurah(QuizDifficulty difficulty) =>
      _rng.pick(_surahPool(difficulty));

  (Surah, int) _pickAyah(QuizDifficulty difficulty) {
    final surah = _pickSurah(difficulty);
    return (surah, _rng.nextInt(surah.ayahCount) + 1);
  }

  /// Surah display name in [language] (same convention as the
  /// mushaf/tasmee screens via AppLanguage.surahName).
  String _surahName(AppLanguage language, Surah surah) =>
      language.surahName(surah.number, surah.name, surah.englishName);

  /// Options re-rendered per language from the shuffled Arabic
  /// [options]: [render] maps each Arabic option to its localized
  /// form, preserving order and therefore correctIndex.
  List<String> Function(AppLanguage) _optionsLocalized(
    List<String> options,
    String Function(AppLanguage, String) render,
  ) =>
      (language) => [for (final o in options) render(language, o)];

  /// يبني الاختيارات مخلوطة ويعيد (options, correctIndex).
  (List<String>, int) _options(String correct, List<String> distractors) {
    final options = [correct, ...distractors];
    _rng.shuffle(options);
    return (options, options.indexOf(correct));
  }

  /// مشتتات رقمية حول [correct] داخل [min]..[max]؛ تقترب مع الصعوبة.
  ///
  /// الإزاحات تُخلط بالبذرة داخل نطاق الصعوبة: نمط ثابت (مثل +١٠،
  /// −١٠، +٢٠ دائمًا) يجعل موضع الإجابة الصحيحة بين الأرقام
  /// المرتبة قابلًا للتخمين بلا معرفة، وهو ظلم في القياس.
  List<String> _numericDistractors(
    int correct, {
    required int min,
    required int max,
    required QuizDifficulty difficulty,
    String Function(int)? format,
  }) {
    final offsets = switch (difficulty) {
      QuizDifficulty.easy => [5, -5, 10, -10, 15, -15, 20, -20],
      QuizDifficulty.medium => [2, -2, 3, -3, 5, -5, 8, -8, 10, -10],
      QuizDifficulty.hard => [1, -1, 2, -2, 3, -3],
    };
    _rng.shuffle(offsets);
    final values = <int>{};
    for (final offset in offsets) {
      final value = correct + offset;
      if (value >= min && value <= max && value != correct) {
        values.add(value);
      }
      if (values.length == 3) break;
    }
    // احتياط عند الحدود (مثل الجزء 1 أو 30): املأ بأقرب قيم صالحة.
    var step = 1;
    while (values.length < 3 && step <= max - min) {
      for (final value in [correct + step, correct - step]) {
        if (value >= min && value <= max && value != correct) {
          values.add(value);
        }
        if (values.length == 3) break;
      }
      step++;
    }
    final fmt = format ?? (int v) => '$v';
    return [for (final v in values) fmt(v)];
  }

  // ------------------------------------------------------------------
  // أسئلة الآيات
  // ------------------------------------------------------------------

  QuizQuestion? _ayahCompletion(QuizDifficulty difficulty) {
    final maxWords = switch (difficulty) {
      QuizDifficulty.easy => 14,
      QuizDifficulty.medium => 22,
      QuizDifficulty.hard => 32,
    };
    final (surah, ayah) = _pickAyah(difficulty);
    final text = surah.verses[ayah - 1];
    final words = _displayWords(text);
    if (words.length < 6 || words.length > maxWords) return null;

    final promptCount = (words.length * 0.55).round().clamp(
      3,
      words.length - 3,
    );
    final promptWords = words.sublist(0, promptCount);
    final tailWords = words.sublist(promptCount);
    final shownTail = tailWords.length > 10
        ? [...tailWords.sublist(0, 10), '…']
        : tailWords;
    final correct = shownTail.join(' ');

    // منع اللبس: إن وُجدت آية أخرى تبدأ بنفس المعروض وتكملتها مختلفة،
    // فالسؤال ملتبس ويُرفض.
    final promptNorm = _normalizedWords(promptWords.join(' '));
    final tailNorm = _normalizedWords(tailWords.join(' '));
    for (final (otherSurah, otherAyah) in _qi.sharingPrefix(promptNorm)) {
      if (otherSurah == surah.number && otherAyah == ayah) continue;
      final otherWords = _qi.normalizedWords(otherSurah, otherAyah);
      if (!_startsWith(otherWords, promptNorm)) continue;
      final otherTail = otherWords.sublist(promptNorm.length);
      if (!_listEquals(otherTail, tailNorm)) return null;
    }

    final rawDistractors = _ayahTailDistractors(
      correct: correct,
      tailLength: shownTail.where((w) => w != '…').length,
      difficulty: difficulty,
      sameSurah: surah,
    );
    if (rawDistractors.length < 3) return null;
    // إن قُصّت الإجابة الصحيحة بـ«…» قُصّت المشتتات مثلها، وإلا
    // صارت العلامة وحدها دليلًا على الصواب بلا حفظ.
    final distractors = tailWords.length > 10
        ? [for (final d in rawDistractors) '$d …']
        : rawDistractors;

    final (options, correctIndex) = _options(correct, distractors);
    return QuizQuestion(
      id: 'ayahCompletion:${surah.number}:$ayah:$promptCount',
      type: QuizQuestionType.ayahCompletion,
      difficulty: difficulty,
      prompt: 'أكمل الآية:',
      quote: '${promptWords.join(' ')} …',
      options: options,
      correctIndex: correctIndex,
      explanation: 'الآية كاملة: «$text» — سورة ${surah.name}، الآية $ayah.',
      source: 'سورة ${surah.name}، الآية $ayah — المصحف المحلي',
      promptLocalized: (language) => 'أكمل الآية:'.tr(language),
      explanationLocalized: (language) =>
          'الآية كاملة: «{0}» — سورة {1}، الآية {2}.'.trf(language, [
            text,
            _surahName(language, surah),
            ayah,
          ]),
      sourceLocalized: (language) => 'سورة {0}، الآية {1} — المصحف المحلي'.trf(
        language,
        [_surahName(language, surah), ayah],
      ),
      points: difficulty.points,
      surahNumber: surah.number,
      ayahNumber: ayah,
    );
  }

  /// تكملات مشتتة من نهايات آيات حقيقية أخرى، بطول قريب من الصحيحة.
  /// في المستوى الصعب تُفضَّل آيات من السورة نفسها.
  List<String> _ayahTailDistractors({
    required String correct,
    required int tailLength,
    required QuizDifficulty difficulty,
    required Surah sameSurah,
  }) {
    final correctNorm = normalizeArabic(correct.replaceAll('…', ''));
    final result = <String>[];
    final seen = <String>{correctNorm};
    for (var attempt = 0; attempt < 200 && result.length < 3; attempt++) {
      final Surah surah;
      final int ayah;
      if (difficulty == QuizDifficulty.hard && attempt < 80) {
        surah = sameSurah;
        ayah = _rng.nextInt(surah.ayahCount) + 1;
      } else {
        (surah, ayah) = _pickAyah(difficulty);
      }
      final words = _displayWords(surah.verses[ayah - 1]);
      if (words.length < tailLength + 2) continue;
      final tail = words.sublist(words.length - tailLength).join(' ');
      if (!seen.add(normalizeArabic(tail))) continue;
      result.add(tail);
    }
    return result;
  }

  QuizQuestion? _ayahSurah(QuizDifficulty difficulty) {
    final maxWords = switch (difficulty) {
      QuizDifficulty.easy => 10,
      QuizDifficulty.medium => 16,
      QuizDifficulty.hard => 28,
    };
    final (surah, ayah) = _pickAyah(difficulty);
    final text = surah.verses[ayah - 1];
    final words = _displayWords(text);
    if (words.length < 3 || words.length > maxWords) return null;
    // آية تتكرر بنصها في سور أخرى تجعل السؤال ملتبسًا.
    if (_qi.surahsContaining(text).length > 1) return null;

    final distractors = <String>[];
    final seen = <int>{surah.number};
    for (var attempt = 0; attempt < 100 && distractors.length < 3; attempt++) {
      final int number;
      if (difficulty == QuizDifficulty.hard) {
        // سور مجاورة في المصحف أصعب تمييزًا.
        number = surah.number + _rng.pick([-3, -2, -1, 1, 2, 3, 4, -4]);
        if (number < 1 || number > quran.surahs.length) continue;
      } else {
        number = _pickSurah(difficulty).number;
      }
      if (!seen.add(number)) continue;
      distractors.add('سورة ${quran.surah(number).name}');
    }
    if (distractors.length < 3) return null;

    final (options, correctIndex) = _options('سورة ${surah.name}', distractors);
    return QuizQuestion(
      id: 'ayahSurah:${surah.number}:$ayah',
      type: QuizQuestionType.ayahSurah,
      difficulty: difficulty,
      prompt: 'هذه الآية من أي سورة؟',
      quote: text,
      options: options,
      correctIndex: correctIndex,
      explanation:
          'هذه الآية $ayah من سورة ${surah.name}، '
          'وهي في الجزء ${quran.juzOf(surah.number, ayah)}.',
      source: 'سورة ${surah.name}، الآية $ayah — المصحف المحلي',
      promptLocalized: (language) => 'هذه الآية من أي سورة؟'.tr(language),
      optionsLocalized: _optionsLocalized(options, (language, option) {
        final name = option.replaceFirst('سورة ', '');
        final match = quran.surahs.where((x) => x.name == name);
        return 'سورة {0}'.trf(language, [
          match.isEmpty ? name : _surahName(language, match.first),
        ]);
      }),
      explanationLocalized: (language) =>
          'هذه الآية {0} من سورة {1}، وهي في الجزء {2}.'.trf(language, [
            ayah,
            _surahName(language, surah),
            quran.juzOf(surah.number, ayah),
          ]),
      sourceLocalized: (language) => 'سورة {0}، الآية {1} — المصحف المحلي'.trf(
        language,
        [_surahName(language, surah), ayah],
      ),
      points: difficulty.points,
      surahNumber: surah.number,
      ayahNumber: ayah,
    );
  }

  // ------------------------------------------------------------------
  // أسئلة موضع السورة وبياناتها
  // ------------------------------------------------------------------

  QuizQuestion _surahType(QuizDifficulty difficulty) {
    final surah = _pickSurah(difficulty);
    final (options, correctIndex) = _options(surah.typeLabel, [
      surah.isMeccan ? 'مدنية' : 'مكية',
    ]);
    return QuizQuestion(
      id: 'surahType:${surah.number}',
      type: QuizQuestionType.surahType,
      difficulty: difficulty,
      prompt: 'سورة ${surah.name}: هل هي مكية أم مدنية؟',
      options: options,
      correctIndex: correctIndex,
      explanation:
          'سورة ${surah.name} سورة ${surah.typeLabel} كما في بيانات '
          'المصحف المحلي، وترتيبها في المصحف ${surah.number}، '
          'وترتيب نزولها ${surah.revelationOrder}.',
      source: 'بيانات سورة ${surah.name} — المصحف المحلي',
      promptLocalized: (language) => 'سورة {0}: هل هي مكية أم مدنية؟'.trf(
        language,
        [_surahName(language, surah)],
      ),
      optionsLocalized: _optionsLocalized(
        options,
        (language, option) => option.tr(language),
      ),
      explanationLocalized: (language) => 'سورة {0} سورة {1} كما في بيانات المصحف المحلي، وترتيبها في المصحف {2}، وترتيب نزولها {3}.'
          .trf(language, [
            _surahName(language, surah),
            surah.typeLabel.tr(language),
            surah.number,
            surah.revelationOrder,
          ]),
      sourceLocalized: (language) => 'بيانات سورة {0} — المصحف المحلي'.trf(
        language,
        [_surahName(language, surah)],
      ),
      // اختياران فقط، فنقاطها نصف نقاط السؤال الرباعي.
      points: difficulty.points ~/ 2,
      surahNumber: surah.number,
    );
  }

  QuizQuestion? _surahOrder(QuizDifficulty difficulty) {
    final surah = _pickSurah(difficulty);
    final distractors = _numericDistractors(
      surah.number,
      min: 1,
      max: quran.surahs.length,
      difficulty: difficulty,
    );
    // نطاق أضيق من أربعة قيم (بيانات مصغرة/تالفة) لا يصنع سؤالًا
    // رباعيًا؛ إرجاع سؤال بخيار أو خيارين كان يرفضه حارس الجلسة
    // فينهار بدء الاختبار بدل تخطي النوع لنوع آخر.
    if (distractors.length < 3) return null;
    final (options, correctIndex) = _options('${surah.number}', distractors);
    return QuizQuestion(
      id: 'surahOrder:${surah.number}',
      type: QuizQuestionType.surahOrder,
      difficulty: difficulty,
      prompt: 'ما ترتيب سورة ${surah.name} في المصحف؟',
      options: options,
      correctIndex: correctIndex,
      explanation:
          'سورة ${surah.name} هي السورة رقم ${surah.number} في المصحف، '
          'وعدد آياتها ${surah.ayahCount}، وهي ${surah.typeLabel}.',
      source: 'بيانات سورة ${surah.name} — المصحف المحلي',
      promptLocalized: (language) => 'ما ترتيب سورة {0} في المصحف؟'.trf(
        language,
        [_surahName(language, surah)],
      ),
      optionsLocalized: _optionsLocalized(
        options,
        (language, option) => language.digits(option),
      ),
      explanationLocalized: (language) =>
          'سورة {0} هي السورة رقم {1} في المصحف، وعدد آياتها {2}، وهي {3}.'.trf(
            language,
            [
              _surahName(language, surah),
              surah.number,
              surah.ayahCount,
              surah.typeLabel.tr(language),
            ],
          ),
      sourceLocalized: (language) => 'بيانات سورة {0} — المصحف المحلي'.trf(
        language,
        [_surahName(language, surah)],
      ),
      points: difficulty.points,
      surahNumber: surah.number,
    );
  }

  QuizQuestion? _surahStartJuz(QuizDifficulty difficulty) {
    final surah = _pickSurah(difficulty);
    final juz = quran.juzOf(surah.number, 1);
    final distractors = _numericDistractors(
      juz,
      min: 1,
      max: quran.juzCount,
      difficulty: difficulty,
      format: (v) => 'الجزء $v',
    );
    if (distractors.length < 3) return null;
    final (options, correctIndex) = _options('الجزء $juz', distractors);
    return QuizQuestion(
      id: 'surahStartJuz:${surah.number}',
      type: QuizQuestionType.surahStartJuz,
      difficulty: difficulty,
      prompt: 'في أي جزء تبدأ سورة ${surah.name}؟',
      options: options,
      correctIndex: correctIndex,
      explanation:
          'تبدأ سورة ${surah.name} في الجزء $juz، '
          'وهي السورة رقم ${surah.number} في المصحف.',
      source: 'بيانات سورة ${surah.name} — المصحف المحلي',
      promptLocalized: (language) => 'في أي جزء تبدأ سورة {0}؟'.trf(language, [
        _surahName(language, surah),
      ]),
      optionsLocalized: _optionsLocalized(
        options,
        (language, option) => 'الجزء {0}'.trf(language, [
          int.parse(option.replaceFirst('الجزء ', '')),
        ]),
      ),
      explanationLocalized: (language) =>
          'تبدأ سورة {0} في الجزء {1}، وهي السورة رقم {2} في المصحف.'.trf(
            language,
            [_surahName(language, surah), juz, surah.number],
          ),
      sourceLocalized: (language) => 'بيانات سورة {0} — المصحف المحلي'.trf(
        language,
        [_surahName(language, surah)],
      ),
      points: difficulty.points,
      surahNumber: surah.number,
    );
  }

  QuizQuestion? _surahAyahCount(QuizDifficulty difficulty) {
    final surah = _pickSurah(difficulty);
    final distractors = _numericDistractors(
      surah.ayahCount,
      min: 1,
      max: 286,
      difficulty: difficulty,
    );
    if (distractors.length < 3) return null;
    final (options, correctIndex) = _options('${surah.ayahCount}', distractors);
    return QuizQuestion(
      id: 'surahAyahCount:${surah.number}',
      type: QuizQuestionType.surahAyahCount,
      difficulty: difficulty,
      prompt: 'كم عدد آيات سورة ${surah.name}؟',
      options: options,
      correctIndex: correctIndex,
      explanation:
          'عدد آيات سورة ${surah.name} هو ${surah.ayahCount} آية '
          'كما في المصحف المحلي، وهي ${surah.typeLabel}.',
      source: 'بيانات سورة ${surah.name} — المصحف المحلي',
      promptLocalized: (language) =>
          'كم عدد آيات سورة {0}؟'.trf(language, [_surahName(language, surah)]),
      optionsLocalized: _optionsLocalized(
        options,
        (language, option) => language.digits(option),
      ),
      explanationLocalized: (language) =>
          'عدد آيات سورة {0} هو {1} آية كما في المصحف المحلي، وهي {2}.'.trf(
            language,
            [
              _surahName(language, surah),
              surah.ayahCount,
              surah.typeLabel.tr(language),
            ],
          ),
      sourceLocalized: (language) => 'بيانات سورة {0} — المصحف المحلي'.trf(
        language,
        [_surahName(language, surah)],
      ),
      points: difficulty.points,
      surahNumber: surah.number,
    );
  }

  // ------------------------------------------------------------------
  // أسئلة الأذكار
  // ------------------------------------------------------------------

  QuizQuestion? _dhikrCompletion(QuizDifficulty difficulty) {
    final maxWords = switch (difficulty) {
      QuizDifficulty.easy => 32,
      QuizDifficulty.medium => 48,
      QuizDifficulty.hard => 90,
    };
    // الاختيار من المؤهلة مباشرة: الأذكار الفريدة قليلة نسبيًا،
    // والاختيار العشوائي من الكل يهدر المحاولات على القصيرة جدًا.
    final pool = _ai.withWordCount(8, maxWords);
    if (pool.isEmpty) return null;
    final entry = _rng.pick(pool);
    final words = _displayWords(entry.dhikr.text);

    final promptCount = (words.length ~/ 2).clamp(4, 12);
    if (words.length - promptCount < 3) return null;
    final promptWords = words.sublist(0, promptCount);
    final tailWords = words.sublist(promptCount);
    final shownTail = tailWords.length > 8
        ? [...tailWords.sublist(0, 8), '…']
        : tailWords;
    final correct = shownTail.join(' ');

    // منع اللبس مع ذكر آخر يبدأ بنفس المعروض ويكملته مختلفة.
    final promptNorm = _normalizedWords(promptWords.join(' '));
    final tailNorm = _normalizedWords(tailWords.join(' '));
    for (final other in _ai.entries) {
      if (identical(other.dhikr, entry.dhikr)) continue;
      final otherWords = _normalizedWords(other.dhikr.text);
      if (!_startsWith(otherWords, promptNorm)) continue;
      final otherTail = otherWords.sublist(promptNorm.length);
      if (!_listEquals(otherTail, tailNorm)) return null;
    }

    final tailLength = shownTail.where((w) => w != '…').length;
    final correctNorm = normalizeArabic(correct.replaceAll('…', ''));
    final rawDistractors = <String>[];
    final seen = <String>{correctNorm};
    for (
      var attempt = 0;
      attempt < 200 && rawDistractors.length < 3;
      attempt++
    ) {
      final other = _rng.pick(_ai.entries);
      final otherWords = _displayWords(other.dhikr.text);
      if (otherWords.length < tailLength + 2) continue;
      final tail = otherWords.sublist(otherWords.length - tailLength).join(' ');
      if (!seen.add(normalizeArabic(tail))) continue;
      rawDistractors.add(tail);
    }
    if (rawDistractors.length < 3) return null;
    // «…» على كل الخيارات أو لا شيء: علامة القص وحدها لا تدل على
    // الصواب (انظر إكمال الآية).
    final distractors = tailWords.length > 8
        ? [for (final d in rawDistractors) '$d …']
        : rawDistractors;

    final (options, correctIndex) = _options(correct, distractors);
    final reference = entry.dhikr.reference;
    return QuizQuestion(
      id: 'dhikrCompletion:${_textKey(entry.dhikr.text)}',
      type: QuizQuestionType.dhikrCompletion,
      difficulty: difficulty,
      prompt: 'أكمل الذكر من «${entry.category.title}»:',
      quote: '${promptWords.join(' ')} …',
      options: options,
      correctIndex: correctIndex,
      explanation:
          'الذكر من «${entry.category.title}»'
          '${reference == null ? '' : ' ($reference)'}: '
          '«${_excerpt(entry.dhikr.text, 40)}»',
      source:
          '${entry.category.title}'
          '${reference == null ? '' : ' — $reference'} — الأذكار المحلية',
      promptLocalized: (language) => 'أكمل الذكر من «{0}»:'.trf(language, [
        entry.category.title.tr(language),
      ]),
      explanationLocalized: (language) =>
          'الذكر من «{0}»{1}: «{2}»'.trf(language, [
            entry.category.title.tr(language),
            reference == null ? '' : ' ($reference)',
            _excerpt(entry.dhikr.text, 40),
          ]),
      sourceLocalized: (language) => '{0}{1} — الأذكار المحلية'.trf(language, [
        entry.category.title.tr(language),
        reference == null ? '' : ' — $reference',
      ]),
      points: difficulty.points,
      categoryId: entry.category.id,
      dhikrId: entry.dhikr.id,
    );
  }

  QuizQuestion? _dhikrRepeat(QuizDifficulty difficulty) {
    final entry = _rng.pick(_ai.entries);
    final words = _displayWords(entry.dhikr.text);
    if (words.isEmpty) return null;
    final excerptWords = words.length > 10 ? words.sublist(0, 10) : words;
    final excerptNorm = _normalizedWords(excerptWords.join(' '));

    // إن بدأ ذكر آخر بنفس المعروض وعدد تكراره مختلف، فالسؤال ملتبس.
    for (final other in _ai.entries) {
      if (identical(other.dhikr, entry.dhikr)) continue;
      if (other.dhikr.repeat == entry.dhikr.repeat) continue;
      if (_startsWith(_normalizedWords(other.dhikr.text), excerptNorm)) {
        return null;
      }
    }

    // مشتتات من قيم التكرار الواردة فعلًا في بيانات الأذكار.
    final values =
        _ai.repeatValues.where((v) => v != entry.dhikr.repeat).toList()..sort(
          (a, b) => (a - entry.dhikr.repeat).abs().compareTo(
            (b - entry.dhikr.repeat).abs(),
          ),
        );
    if (values.length < 3) return null;
    // اختيار عشوائي بالبذرة داخل نطاق قربٍ بحسب الصعوبة، لا أقرب
    // ثلاث قيم دائمًا: النمط الثابت يجعل موضع الصواب بين الأرقام
    // المرتبة قابلًا للتخمين (انظر _numericDistractors).
    final pool = switch (difficulty) {
      QuizDifficulty.hard => values.take(6).toList(),
      QuizDifficulty.medium => values,
      QuizDifficulty.easy => values.sublist(
        values.length > 6 ? values.length - 6 : 0,
      ),
    };
    _rng.shuffle(pool);
    final chosen = pool.take(3).toSet();
    for (final v in values) {
      if (chosen.length >= 3) break;
      chosen.add(v);
    }
    if (chosen.length < 3) return null;

    final (options, correctIndex) = _options('${entry.dhikr.repeat}', [
      for (final v in chosen) '$v',
    ]);
    final reference = entry.dhikr.reference;
    return QuizQuestion(
      id: 'dhikrRepeat:${_textKey(entry.dhikr.text)}',
      type: QuizQuestionType.dhikrRepeat,
      difficulty: difficulty,
      prompt: 'كم مرة يُكرَّر هذا الذكر في «${entry.category.title}»؟',
      quote: '${excerptWords.join(' ')}${words.length > 10 ? ' …' : ''}',
      options: options,
      correctIndex: correctIndex,
      explanation:
          'عدد تكرار هذا الذكر في «${entry.category.title}» '
          'هو ${entry.dhikr.repeat}'
          '${reference == null ? '' : ' ($reference)'}.',
      source:
          '${entry.category.title}'
          '${reference == null ? '' : ' — $reference'} — الأذكار المحلية',
      promptLocalized: (language) => 'كم مرة يُكرَّر هذا الذكر في «{0}»؟'.trf(
        language,
        [entry.category.title.tr(language)],
      ),
      optionsLocalized: _optionsLocalized(
        options,
        (language, option) => language.digits(option),
      ),
      explanationLocalized: (language) =>
          'عدد تكرار هذا الذكر في «{0}» هو {1}{2}.'.trf(language, [
            entry.category.title.tr(language),
            entry.dhikr.repeat,
            reference == null ? '' : ' ($reference)',
          ]),
      sourceLocalized: (language) => '{0}{1} — الأذكار المحلية'.trf(language, [
        entry.category.title.tr(language),
        reference == null ? '' : ' — $reference',
      ]),
      points: difficulty.points,
      categoryId: entry.category.id,
      dhikrId: entry.dhikr.id,
    );
  }

  // ------------------------------------------------------------------
  // أسئلة الأحاديث ومعاني الآيات
  // ------------------------------------------------------------------

  QuizQuestion? _hadithCompletion(QuizDifficulty difficulty) {
    final data = hadith!;
    final promptWordsCount = switch (difficulty) {
      QuizDifficulty.easy => 14,
      QuizDifficulty.medium => 10,
      QuizDifficulty.hard => 7,
    };
    final item = _rng.pick(data.all);
    final words = _textWords(item.displayText);
    if (words.length < promptWordsCount + 6) return null;
    final promptWords = words.sublist(0, promptWordsCount);
    final tailWords = words.sublist(promptWordsCount);
    final shownTail = tailWords.sublist(0, 8);
    final correct = '${shownTail.join(' ')} …';
    final promptNorm = _normalizedWords(promptWords.join(' '));
    // لا سؤال ملتبس: بداية معروضة مشتركة مع حديث آخر وتكملة مختلفة.
    for (final other in data.all) {
      if (other.id == item.id) continue;
      final otherWords = _normalizedWords(other.displayText);
      if (!_startsWith(otherWords, promptNorm)) continue;
      final otherTail = otherWords.sublist(promptNorm.length);
      if (!_startsWith(otherTail, _normalizedWords(shownTail.join(' ')))) {
        return null;
      }
    }
    final distractors = <String>[];
    final seen = {normalizeArabic(correct)};
    for (var attempt = 0; attempt < 200 && distractors.length < 3; attempt++) {
      final other = _rng.pick(data.all);
      if (other.id == item.id) continue;
      final otherWords = _textWords(other.displayText);
      if (otherWords.length < 16) continue;
      final start = difficulty == QuizDifficulty.hard
          ? promptWordsCount
          : _rng.nextInt(otherWords.length - 8);
      if (start + 8 > otherWords.length) continue;
      final tail = '${otherWords.sublist(start, start + 8).join(' ')} …';
      if (!seen.add(normalizeArabic(tail))) continue;
      distractors.add(tail);
    }
    if (distractors.length < 3) return null;
    final (options, correctIndex) = _options(correct, distractors);
    return QuizQuestion(
      id: 'hadithCompletion:${item.id}',
      type: QuizQuestionType.hadithCompletion,
      difficulty: difficulty,
      prompt: 'أكمل الحديث:',
      quote: '${promptWords.join(' ')} …',
      options: options,
      correctIndex: correctIndex,
      explanation:
          'الحديث رقم ${item.number} من «${item.categoryTitle}»: '
          '«${_excerpt(item.displayText, 45)}»',
      source:
          '${item.categoryTitle}، الحديث ${item.number} — ${data.attribution}',
      promptLocalized: (language) => 'أكمل الحديث:'.tr(language),
      explanationLocalized: (language) =>
          'الحديث رقم {0} من «{1}»: «{2}»'.trf(language, [
            item.number,
            item.categoryTitle.tr(language),
            _excerpt(item.displayText, 45),
          ]),
      sourceLocalized: (language) => '{0}، الحديث {1} — {2}'.trf(language, [
        item.categoryTitle.tr(language),
        item.number,
        data.attribution,
      ]),
      points: difficulty.points,
      categoryId: item.categoryId,
      hadithId: item.id,
    );
  }

  QuizQuestion? _hadithCollection(QuizDifficulty difficulty) {
    final data = hadith!;
    if (data.categories.length < 2) return null;
    final item = _rng.pick(data.all);
    final excerptWords = switch (difficulty) {
      QuizDifficulty.easy => 20,
      QuizDifficulty.medium => 14,
      QuizDifficulty.hard => 9,
    };
    final words = _textWords(item.displayText);
    if (words.length < excerptWords) return null;
    final quote = '${words.sublist(0, excerptWords).join(' ')} …';
    // بداية مشتركة بين المجموعتين تجعل النسبة ملتبسة.
    final quoteNorm = _normalizedWords(quote.replaceAll('…', ''));
    for (final other in data.all) {
      if (other.categoryId == item.categoryId) continue;
      if (_startsWith(_normalizedWords(other.displayText), quoteNorm)) {
        return null;
      }
    }
    final titles = [for (final c in data.categories) c.title];
    final (options, correctIndex) = _options(item.categoryTitle, [
      for (final title in titles)
        if (title != item.categoryTitle) title,
    ]);
    return QuizQuestion(
      id: 'hadithCollection:${item.id}',
      type: QuizQuestionType.hadithCollection,
      difficulty: difficulty,
      prompt: 'هذا الحديث من أي مجموعة؟',
      quote: quote,
      options: options,
      correctIndex: correctIndex,
      explanation: 'هذا الحديث رقم ${item.number} من «${item.categoryTitle}».',
      source:
          '${item.categoryTitle}، الحديث ${item.number} — ${data.attribution}',
      promptLocalized: (language) => 'هذا الحديث من أي مجموعة؟'.tr(language),
      optionsLocalized: _optionsLocalized(
        options,
        (language, option) => option.tr(language),
      ),
      explanationLocalized: (language) => 'هذا الحديث رقم {0} من «{1}».'.trf(
        language,
        [item.number, item.categoryTitle.tr(language)],
      ),
      sourceLocalized: (language) => '{0}، الحديث {1} — {2}'.trf(language, [
        item.categoryTitle.tr(language),
        item.number,
        data.attribution,
      ]),
      // مجموعتان محليتان فقط، فنقاطه نصف السؤال الرباعي كسؤال مكية/مدنية.
      points: difficulty.points ~/ 2,
      categoryId: item.categoryId,
      hadithId: item.id,
    );
  }

  QuizQuestion? _ayahMeaning(QuizDifficulty difficulty) {
    final data = tafsir!;
    final (surah, ayah) = _pickAyah(difficulty);
    final ayahText = surah.verses[ayah - 1];
    final ayahWords = _displayWords(ayahText);
    final maxAyahWords = switch (difficulty) {
      QuizDifficulty.easy => 18,
      QuizDifficulty.medium => 26,
      QuizDifficulty.hard => 40,
    };
    if (ayahWords.length < 3 || ayahWords.length > maxAyahWords) return null;
    // آية مكررة بنصها قد يختلف تفسيرها بموضعها؛ لا لبس.
    if (_qi.surahsContaining(ayahText).length > 1) return null;
    final meaning = data.tafsirFor(surah.number, ayah);
    if (meaning == null) return null;
    final excerptWords = switch (difficulty) {
      QuizDifficulty.easy => 22,
      QuizDifficulty.medium => 18,
      QuizDifficulty.hard => 14,
    };
    String excerptOf(String text) => _excerpt(text, excerptWords);
    final correct = excerptOf(meaning);
    final distractors = <String>[];
    final seen = {normalizeArabic(correct)};
    for (var attempt = 0; attempt < 240 && distractors.length < 3; attempt++) {
      final Surah otherSurah;
      final int otherAyah;
      if (difficulty == QuizDifficulty.hard && attempt < 140) {
        otherSurah = surah;
        otherAyah = _rng.nextInt(surah.ayahCount) + 1;
      } else {
        (otherSurah, otherAyah) = _pickAyah(difficulty);
      }
      if (otherSurah.number == surah.number && otherAyah == ayah) continue;
      final otherMeaning = data.tafsirFor(otherSurah.number, otherAyah);
      if (otherMeaning == null) continue;
      final excerpt = excerptOf(otherMeaning);
      if (!seen.add(normalizeArabic(excerpt))) continue;
      distractors.add(excerpt);
    }
    if (distractors.length < 3) return null;
    final (options, correctIndex) = _options(correct, distractors);
    return QuizQuestion(
      id: 'ayahMeaning:${surah.number}:$ayah',
      type: QuizQuestionType.ayahMeaning,
      difficulty: difficulty,
      prompt: 'ما معنى هذه الآية؟',
      quote: ayahText,
      options: options,
      correctIndex: correctIndex,
      explanation:
          'معنى الآية $ayah من سورة ${surah.name} في التفسير الميسر: '
          '«${_excerpt(meaning, 55)}»',
      source: 'سورة ${surah.name}، الآية $ayah — ${data.source.attribution}',
      promptLocalized: (language) => 'ما معنى هذه الآية؟'.tr(language),
      explanationLocalized: (language) =>
          'معنى الآية {0} من سورة {1} في التفسير الميسر: «{2}»'.trf(language, [
            ayah,
            _surahName(language, surah),
            _excerpt(meaning, 55),
          ]),
      sourceLocalized: (language) => 'سورة {0}، الآية {1} — {2}'.trf(language, [
        _surahName(language, surah),
        ayah,
        data.source.attribution,
      ]),
      points: difficulty.points,
      surahNumber: surah.number,
      ayahNumber: ayah,
    );
  }
}

// --------------------------------------------------------------------
// جلسة ونقاط
// --------------------------------------------------------------------

class QuizAnswerOutcome {
  const QuizAnswerOutcome({
    required this.correct,
    required this.earnedPoints,
    required this.chosenIndex,
    required this.correctIndex,
    required this.timedOut,
  });

  final bool correct;

  /// النقاط المكتسبة: نقاط السؤال كاملة عند الصواب، وصفر عند غيره.
  final int earnedPoints;

  /// null عند انتهاء الوقت دون إجابة.
  final int? chosenIndex;
  final int correctIndex;
  final bool timedOut;
}

/// جلسة مسابقة واحدة: أسئلة مرتبة، إجابة فورية، نقاط، ومؤقت اختياري.
///
/// النقاط على الصواب فقط، لا مكافأة سرعة: سرعة القراءة تختلف
/// باختلاف الناس وظروفهم، ومكافأتها تظلم البطيء المتقن وتدفع
/// لعجلة لا تناسب التلاوة. المؤقت الاختياري لتنظيم الوقت وحده.
class QuizSession {
  QuizSession(List<QuizQuestion> questions, {this.secondsPerQuestion})
    // نسخة دفاعية غير قابلة للتعديل: تعديل قائمة المتصل بعد
    // البناء كان يبدّل الأسئلة تحت النتائج المسجلة أو يفرّغها
    // فينهار current/maxScore وسط الجلسة.
    : questions = List.unmodifiable(questions) {
    if (questions.isEmpty || questions.length > 1000) {
      throw ArgumentError.value(
        questions,
        'questions',
        'must be 1..1000 questions',
      );
    }
    // سؤال مبني يدويًا بخيارات فارغة أو مؤشر صواب خارجها أو
    // نقاط سالبة كان ينهار عند العرض/الإجابة أو يسمّم النتيجة؛
    // الرفض هنا صريح قبل بدء الجلسة. نقاط صفرية كذلك: سجلّ
    // جلسة حدّها الأقصى صفر يرفضه QuizResultRecord.fromJson
    // فيضيع من التاريخ صامتًا بعد الحفظ. وخيار مكرر/فارغ يجعل
    // الصواب ملتبسًا (نصان متماثلان أحدهما «خطأ») كما في
    // تمارين التجويد.
    // وبنفس حدّ إعادة التحميل: السجلّ يحمل مستوى واحدًا (الأول)
    // ونقاط كل سؤال مولّد هي نقاط مستواه أو نصفها، فجلسة
    // مختلطة المستويات أو بنقاط أخرى (٧ أو ضخمة تفيض المجموع)
    // كان سجلّها يُرفض عند فكّ التاريخ فيضيع صامتًا؛ تُرفض هنا
    // قبل أن يلعبها المستخدم أصلًا. وعدد الأسئلة فوق ١٠٠٠
    // كذلك حدّ fromJson نفسه.
    final difficulty = questions.first.difficulty;
    for (final question in questions) {
      if (question.options.length < 2 ||
          question.options.any((option) => option.trim().isEmpty) ||
          question.options.toSet().length != question.options.length ||
          question.correctIndex < 0 ||
          question.correctIndex >= question.options.length ||
          question.difficulty != difficulty ||
          (question.points != difficulty.points &&
              question.points != difficulty.points ~/ 2)) {
        throw ArgumentError.value(
          question.id,
          'questions',
          'invalid options/correctIndex/points/difficulty',
        );
      }
    }
    if (secondsPerQuestion != null &&
        (secondsPerQuestion! <= 0 || secondsPerQuestion! > 86400)) {
      throw ArgumentError.value(
        secondsPerQuestion,
        'secondsPerQuestion',
        'must be 1..86400 when set',
      );
    }
  }

  final List<QuizQuestion> questions;

  /// null يعني بلا مؤقت.
  final int? secondsPerQuestion;

  int _index = 0;
  final List<QuizAnswerOutcome> _outcomes = [];

  int get index => _index;
  int get total => questions.length;
  bool get isFinished => _index >= questions.length;
  QuizQuestion get current => questions[_index];
  bool get currentAnswered => _outcomes.length > _index;
  List<QuizAnswerOutcome> get outcomes => List.unmodifiable(_outcomes);

  int get score => _outcomes.fold(0, (sum, o) => sum + o.earnedPoints);

  /// مجموع نقاط الأسئلة (الحد الأقصى الممكن).
  int get maxScore => questions.fold(0, (sum, q) => sum + q.points);

  int get correctCount => _outcomes.where((o) => o.correct).length;
  double get percent => total == 0 ? 0 : correctCount / total;

  /// يجيب عن السؤال الحالي. يعيد null إن انتهت الجلسة أو سبقت
  /// الإجابة عن هذا السؤال (لا تُحتسب إجابة ثانية) أو كان
  /// الاختيار خارج خيارات السؤال (لا يُحتسب خطأً ويقفل السؤال،
  /// كما في جلسة تمارين التجويد).
  QuizAnswerOutcome? answer(int optionIndex) {
    if (isFinished || currentAnswered) return null;
    if (optionIndex < 0 || optionIndex >= current.options.length) {
      return null;
    }
    final question = current;
    final correct = question.isCorrect(optionIndex);
    final earned = correct ? question.points : 0;
    final outcome = QuizAnswerOutcome(
      correct: correct,
      earnedPoints: earned,
      chosenIndex: optionIndex,
      correctIndex: question.correctIndex,
      timedOut: false,
    );
    _outcomes.add(outcome);
    return outcome;
  }

  /// انتهاء وقت السؤال الحالي دون إجابة: صفر نقاط، ويظهر الصواب.
  QuizAnswerOutcome? timeout() {
    if (isFinished || currentAnswered) return null;
    final outcome = QuizAnswerOutcome(
      correct: false,
      earnedPoints: 0,
      chosenIndex: null,
      correctIndex: current.correctIndex,
      timedOut: true,
    );
    _outcomes.add(outcome);
    return outcome;
  }

  /// الانتقال للسؤال التالي (بعد الإجابة فقط).
  /// يعيد true إن بقي سؤال آخر.
  bool next() {
    if (isFinished || !currentAnswered) return !isFinished;
    _index++;
    return !isFinished;
  }

  /// سجل الجلسة المنتهية لحفظه في التاريخ المحلي. جلسة لم تنتهِ
  /// لا تُسجَّل: نتيجتها الجزئية بمقام أسئلتها كلها تسمّم التاريخ
  /// وأفضل نتيجة كأنها جلسة كاملة.
  QuizResultRecord toRecord(DateTime finishedAt, {Duration? duration}) {
    if (!isFinished) {
      throw StateError('لا يُسجَّل إلا جلسة منتهية');
    }
    return QuizResultRecord(
      finishedAt: finishedAt,
      difficulty: questions.first.difficulty,
      questionCount: total,
      correctCount: correctCount,
      score: score,
      maxScore: maxScore,
      durationSeconds: duration?.inSeconds,
    );
  }
}

// --------------------------------------------------------------------
// سجل النتائج المحلي (أفضل نتائج + تاريخ، للمستخدم وحده)
// --------------------------------------------------------------------

class QuizResultRecord {
  const QuizResultRecord({
    required this.finishedAt,
    required this.difficulty,
    required this.questionCount,
    required this.correctCount,
    required this.score,
    required this.maxScore,
    this.durationSeconds,
  });

  final DateTime finishedAt;
  final QuizDifficulty difficulty;
  final int questionCount;
  final int correctCount;
  final int score;
  final int maxScore;
  final int? durationSeconds;

  double get percent => questionCount == 0 ? 0 : correctCount / questionCount;

  Map<String, dynamic> toJson() => {
    'finishedAt': finishedAt.toIso8601String(),
    'difficulty': difficulty.name,
    'questionCount': questionCount,
    'correctCount': correctCount,
    'score': score,
    'maxScore': maxScore,
    'durationSeconds': durationSeconds,
  };

  static QuizResultRecord? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final finishedAt = _parseRecordDate(json['finishedAt']);
    final difficulty = QuizDifficulty.values
        .where((d) => d.name == json['difficulty'])
        .firstOrNull;
    final questionCount = json['questionCount'];
    final correctCount = json['correctCount'];
    final score = json['score'];
    final maxScore = json['maxScore'];
    if (finishedAt == null ||
        // تاريخ مستحيل/مستقبلي بعيد (سنة 9999 مثلًا) يسمّم
        // ترتيب «الأحدث» وأفضل نتيجة للأبد؛ سجل جلسة حقيقية
        // داخل هذا النطاق حتمًا.
        finishedAt.year < 2000 ||
        finishedAt.year > 2100 ||
        difficulty == null ||
        questionCount is! int ||
        correctCount is! int ||
        score is! int ||
        maxScore is! int ||
        questionCount < 1 ||
        questionCount > 1000 ||
        correctCount < 0 ||
        correctCount > questionCount ||
        score < 0 ||
        maxScore <= 0 ||
        score > maxScore ||
        // تركيبات مستحيلة من جلسة حقيقية (النقاط على الصواب
        // فقط): صفر صواب بنقاط، أو صواب كامل دون الحد الأقصى،
        // سجل مصنع يسمّم «أفضل نتيجة».
        (correctCount == 0 && score != 0) ||
        (correctCount == questionCount && score != maxScore) ||
        maxScore > 1000000) {
      return null;
    }
    // نقاط كل سؤال مولّد هي نقاط المستوى أو نصفها (نوع بنصف
    // النقاط)، فالنتيجة والحد الأقصى مقيدان بعدد الأسئلة
    // والصحيح منها ومضاعفات النصف؛ سجل فاسد بنقاط مستحيلة
    // كان يتصدّر «أفضل نتيجة» رغم إجابة صحيحة واحدة.
    final half = difficulty.points ~/ 2;
    final wrongCount = questionCount - correctCount;
    if (score % half != 0 ||
        maxScore % half != 0 ||
        score < correctCount * half ||
        score > correctCount * difficulty.points ||
        maxScore < questionCount * half ||
        maxScore > questionCount * difficulty.points ||
        maxScore - score < wrongCount * half ||
        maxScore - score > wrongCount * difficulty.points) {
      return null;
    }
    final duration = json['durationSeconds'];
    return QuizResultRecord(
      finishedAt: finishedAt,
      difficulty: difficulty,
      questionCount: questionCount,
      correctCount: correctCount,
      score: score,
      maxScore: maxScore,
      durationSeconds: duration is int && duration >= 0 && duration <= 86400
          ? duration
          : null,
    );
  }

  /// تاريخ إنهاء بصيغة الحفظ وحدها (ISO كامل): `tryParse` كان
  /// يطبّع تاريخًا مستحيلًا (2026-02-31 ← 3 مارس، وساعة 25 ←
  /// اليوم التالي) فيدخل سجل مصنع بترتيب «أحدث» لم يحدث،
  /// ويقبل أنواعًا غير نصية بعد تحويلها نصًا.
  static DateTime? _parseRecordDate(Object? raw) {
    if (raw is! String || raw.length > 64) return null;
    final match = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d{1,6})?)?(Z|[+-]\d{2}:?\d{2})?$',
    ).firstMatch(raw);
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.parse(match.group(6) ?? '0');
    final probe = DateTime.utc(year, month, day, hour, minute, second);
    if (probe.year != year ||
        probe.month != month ||
        probe.day != day ||
        probe.hour != hour ||
        probe.minute != minute ||
        probe.second != second ||
        !_isRealUtcOffset(match.group(7))) {
      return null;
    }
    return DateTime.tryParse(raw);
  }
}

/// إزاحة منطقة زمنية واقعية (-12:00..+14:00): `tryParse` يطبّع
/// ‎+99:99‎ إلى أيام سابقة صامتًا، فيُحسب الطابع في يوم لم يقع فيه.
bool _isRealUtcOffset(String? offset) {
  if (offset == null || offset == 'Z') return true;
  final sign = offset.startsWith('-') ? -1 : 1;
  final digits = offset.substring(1).replaceAll(':', '');
  final minutes =
      sign *
      (int.parse(digits.substring(0, 2)) * 60 + int.parse(digits.substring(2)));
  return int.parse(digits.substring(2)) <= 59 &&
      minutes >= -12 * 60 &&
      minutes <= 14 * 60;
}

/// تاريخ جلسات المستخدم على هذا الجهاز، الأحدث أولًا، بحد أقصى
/// [maxRecords] جلسة. لا مقارنة مع أي شخص آخر.
class QuizHistory {
  QuizHistory([List<QuizResultRecord>? records])
    : _records = ([...?records]
        ..sort((a, b) => b.finishedAt.compareTo(a.finishedAt))) {
    // السقف يطبق على البناء أيضًا لا على add فقط: decode من بيانات
    // متضخمة لا يحتفظ بآلاف السجلات.
    if (_records.length > maxRecords) {
      _records.removeRange(maxRecords, _records.length);
    }
  }

  static const maxRecords = 100;

  final List<QuizResultRecord> _records;

  List<QuizResultRecord> get records => List.unmodifiable(_records);
  bool get isEmpty => _records.isEmpty;
  int get totalSessions => _records.length;

  List<QuizResultRecord> recent(int count) =>
      count <= 0 ? const [] : _records.take(count).toList();

  /// أفضل نتيجة (بالنقاط، ثم بالنسبة) عمومًا أو لمستوى بعينه.
  QuizResultRecord? best({QuizDifficulty? difficulty}) {
    QuizResultRecord? best;
    for (final record in _records) {
      if (difficulty != null && record.difficulty != difficulty) continue;
      if (best == null ||
          record.score > best.score ||
          (record.score == best.score && record.percent > best.percent)) {
        best = record;
      }
    }
    return best;
  }

  void add(QuizResultRecord record) {
    _records.insert(0, record);
    _records.sort((a, b) => b.finishedAt.compareTo(a.finishedAt));
    if (_records.length > maxRecords) {
      _records.removeRange(maxRecords, _records.length);
    }
  }

  String encode() => jsonEncode({
    'v': 1,
    'records': [for (final r in _records) r.toJson()],
  });

  static QuizHistory decode(String? raw) {
    if (raw == null || raw.isEmpty) return QuizHistory();
    try {
      final decoded = jsonDecode(raw);
      // إصدار غير معروف لا يُقرأ كأنه الحالي، كبقية المخازن
      // الصارمة: شكل مستقبلي مختلف كان يُنقَذ جزئيًا بصمت.
      if (decoded is! Map<String, dynamic> || decoded['v'] != 1) {
        return QuizHistory();
      }
      final rawRecords = decoded['records'];
      if (rawRecords is! List) return QuizHistory();
      return QuizHistory([
        for (final entry in rawRecords.take(maxRecords * 20))
          ?QuizResultRecord.fromJson(entry),
      ]);
    } catch (_) {
      // بيانات محلية تالفة لا يجب أن تمنع فتح المسابقات.
      return QuizHistory();
    }
  }

  /// رسالة تشجيع إيجابية دائمًا، مهما كانت النتيجة.
  static String encouragementFor(double percent) {
    if (percent >= 0.9) {
      return 'ما شاء الله، أداء ممتاز! واصل التثبيت والمراجعة.';
    }
    if (percent >= 0.7) {
      return 'أحسنت! تقدّم واضح، والمراجعة القصيرة تثبّته.';
    }
    if (percent >= 0.5) {
      return 'بداية طيبة! راجع ما فاتك وستتحسن النتيجة سريعًا.';
    }
    return 'كل محاولة خطوة في الحفظ. راجع الآيات والأذكار ثم حاول مرة أخرى.';
  }
}

/// واجهة تخزين النتائج القابلة للدمج: التنفيذ الافتراضي
/// SharedPreferences محلي، ويمكن استبداله لاحقًا بقاعدة بيانات
/// أو مزامنة حساب اختيارية دون لمس الواجهة أو المنطق.
abstract interface class QuizScoreStore {
  Future<QuizHistory> load();
  Future<void> save(QuizHistory history);
}

class SharedPrefsQuizScoreStore implements QuizScoreStore {
  static const _key = 'isghaa.quiz_history.v1';

  @override
  Future<QuizHistory> load() async {
    final prefs = await SharedPreferences.getInstance();
    return QuizHistory.decode(safePrefsString(prefs, _key));
  }

  @override
  Future<void> save(QuizHistory history) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key, history.encode())) {
      throw StateError('quiz history save failed');
    }
  }
}

/// مخزن في الذاكرة للاختبارات والمعاينة.
class MemoryQuizScoreStore implements QuizScoreStore {
  MemoryQuizScoreStore([QuizHistory? initial])
    : _history = QuizHistory.decode((initial ?? QuizHistory()).encode());

  QuizHistory _history;
  int saveCount = 0;

  @override
  Future<QuizHistory> load() async => QuizHistory.decode(_history.encode());

  @override
  Future<void> save(QuizHistory history) async {
    saveCount++;
    _history = QuizHistory.decode(history.encode());
  }
}

// --------------------------------------------------------------------
// داخلي: مولّد أرقام حتمي وفهارس نصية
// --------------------------------------------------------------------

/// xorshift32: تسلسل واحد ثابت لنفس البذرة على كل المنصات.
class _Rng {
  _Rng(int seed)
    : _state = (seed & 0xFFFFFFFF) == 0 ? 0x9E3779B9 : seed & 0xFFFFFFFF;

  int _state;

  int _next() {
    var x = _state;
    x ^= (x << 13) & 0xFFFFFFFF;
    x ^= x >> 17;
    x ^= (x << 5) & 0xFFFFFFFF;
    return _state = x & 0xFFFFFFFF;
  }

  int nextInt(int bound) {
    assert(bound > 0);
    // رفض القيم الزائدة حتى لا تنحاز النتيجة لبقايا القسمة.
    final limit = 0x100000000 - (0x100000000 % bound);
    var value = _next();
    while (value >= limit) {
      value = _next();
    }
    return value % bound;
  }

  T pick<T>(List<T> items) => items[nextInt(items.length)];

  void shuffle<T>(List<T> items) {
    for (var i = items.length - 1; i > 0; i--) {
      final j = nextInt(i + 1);
      final tmp = items[i];
      items[i] = items[j];
      items[j] = tmp;
    }
  }
}

class _QuranIndex {
  _QuranIndex(QuranData quran) {
    for (final surah in quran.surahs) {
      final surahWords = <List<String>>[];
      for (var i = 0; i < surah.verses.length; i++) {
        final text = surah.verses[i];
        final words = _normalizedWords(text);
        surahWords.add(words);
        (_textToSurahs[normalizeArabic(text)] ??= {}).add(surah.number);
        if (words.length >= 3) {
          (_prefix3[words.sublist(0, 3).join(' ')] ??= []).add((
            surah.number,
            i + 1,
          ));
        }
      }
      _words.add(surahWords);
    }
  }

  final List<List<List<String>>> _words = [];
  final Map<String, Set<int>> _textToSurahs = {};
  final Map<String, List<(int, int)>> _prefix3 = {};

  List<String> normalizedWords(int surahNumber, int ayah) =>
      _words[surahNumber - 1][ayah - 1];

  Set<int> surahsContaining(String ayahText) =>
      _textToSurahs[normalizeArabic(ayahText)] ?? const {};

  /// آيات تشارك أول ثلاث كلمات مع المعروض (مرشحات اللبس).
  List<(int, int)> sharingPrefix(List<String> promptNorm) {
    if (promptNorm.length < 3) return const [];
    return _prefix3[promptNorm.sublist(0, 3).join(' ')] ?? const [];
  }
}

class _AdhkarEntry {
  const _AdhkarEntry(this.category, this.dhikr);
  final AdhkarCategory category;
  final Dhikr dhikr;
}

class _AdhkarIndex {
  _AdhkarIndex(AdhkarData adhkar)
    : entries = [
        for (final category in adhkar.categories)
          for (final dhikr in category.items) _AdhkarEntry(category, dhikr),
      ],
      repeatValues = {
        for (final category in adhkar.categories)
          for (final dhikr in category.items) dhikr.repeat,
      }.toList()..sort();

  final List<_AdhkarEntry> entries;

  /// قيم التكرار الواردة فعلًا في البيانات، مرتبة.
  final List<int> repeatValues;

  /// أذكار عدد كلمات عرضها بين [min] و[max].
  List<_AdhkarEntry> withWordCount(int min, int max) => [
    for (final entry in entries)
      if (_displayWords(entry.dhikr.text).length case final count
          when count >= min && count <= max)
        entry,
  ];
}

/// كلمات العرض: رموز فيها حرف عربي، دون علامات الوقف المنفصلة (ۚ ۖ...).
List<String> _displayWords(String text) => [
  for (final token in text.split(RegExp(r'\s+')))
    if (token.runes.any(
      (r) =>
          (r >= 0x0621 && r <= 0x064A) ||
          (r >= 0x066E && r <= 0x06D3) ||
          (r >= 0x06FA && r <= 0x06FC) ||
          r == 0x06FF,
    ))
      token,
];

List<String> _normalizedWords(String text) => [
  for (final word in normalizeArabic(text).split(' '))
    if (word.isNotEmpty) word,
];

bool _startsWith(List<String> words, List<String> prefix) {
  if (words.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (words[i] != prefix[i]) return false;
  }
  return true;
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _excerpt(String text, int maxWords) {
  final words = _displayWords(text);
  if (words.length <= maxWords) return text;
  return '${words.sublist(0, maxWords).join(' ')} …';
}

/// مفتاح ثابت لنص الذكر (FNV-1a) حتى لا يتكرر الذكر نفسه في الجلسة
/// ولو ورد في فئتين (صباح/مساء).
String _textKey(String text) {
  var hash = 0x811C9DC5;
  for (final rune in normalizeArabic(text).runes) {
    hash ^= rune;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16);
}

/// كلمات نص حديث/تفسير كما هي بفواصل المسافات، بلا إسقاط رموز
/// الترقيم والأرقام كما يفعل [_displayWords] المصمم لعلامات وقف المصحف.
List<String> _textWords(String text) => [
  for (final token in text.split(RegExp(r'\s+')))
    if (token.isNotEmpty) token,
];
