import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hadith.dart' hide normalizeArabic;
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/quiz_page.dart';

// الأسئلة تُتحقق منها مقابل البيانات المحلية الحقيقية نفسها:
// المصحف والأذكار كما في الـassets، لا بيانات وهمية.
late final QuranData quran;
late final AdhkarData adhkar;
late final HadithData hadith;
late final TafsirData tafsir;
late final Map<String, Set<int>> surahsByNormalizedAyah;

List<String> normWords(String text) => [
  for (final w in normalizeArabic(text.replaceAll('…', '')).split(' '))
    if (w.isNotEmpty) w,
];

bool isPrefix(List<String> words, List<String> prefix) {
  if (words.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (words[i] != prefix[i]) return false;
  }
  return true;
}

Dhikr dhikrOf(QuizQuestion q) =>
    adhkar.category(q.categoryId!).items.firstWhere((d) => d.id == q.dhikrId);

QuizGenerator generator(int seed) => QuizGenerator(
  quran: quran,
  adhkar: adhkar,
  hadith: hadith,
  tafsir: tafsir,
  seed: seed,
);

/// تحقق كامل من سؤال واحد مقابل مصدره في البيانات المحلية.
void verifyQuestion(QuizQuestion q) {
  expect(q.prompt.trim(), isNotEmpty, reason: q.id);
  expect(q.explanation.trim(), isNotEmpty, reason: q.id);
  expect(q.source.trim(), isNotEmpty, reason: q.id);
  expect(q.points, greaterThan(0), reason: q.id);
  expect(q.correctIndex, inInclusiveRange(0, q.options.length - 1));
  // لا اختيار مكرر (بعد إزالة التشكيل) حتى لا توجد إجابتان صحيحتان.
  final normalizedOptions = q.options.map(normalizeArabic).toSet();
  expect(normalizedOptions.length, q.options.length, reason: q.id);

  switch (q.type) {
    case QuizQuestionType.ayahCompletion:
      final surah = quran.surah(q.surahNumber!);
      final ayahWords = normWords(surah.verses[q.ayahNumber! - 1]);
      final shown = [...normWords(q.quote!), ...normWords(q.correctOption)];
      expect(isPrefix(ayahWords, shown), isTrue, reason: q.id);
      expect(q.options.length, 4);
    case QuizQuestionType.ayahSurah:
      final surah = quran.surah(q.surahNumber!);
      expect(q.quote, surah.verses[q.ayahNumber! - 1]);
      expect(q.correctOption, 'سورة ${surah.name}');
      // الآية لا ترد بنصها في سورة أخرى، فلا لبس في الإجابة.
      expect(surahsByNormalizedAyah[normalizeArabic(q.quote!)]!.length, 1);
      expect(q.options.length, 4);
    case QuizQuestionType.surahType:
      final surah = quran.surah(q.surahNumber!);
      expect(q.correctOption, surah.typeLabel);
      expect(q.options.toSet(), {'مكية', 'مدنية'});
    case QuizQuestionType.surahOrder:
      expect(int.parse(q.correctOption), q.surahNumber);
      expect(q.options.length, 4);
    case QuizQuestionType.surahStartJuz:
      expect(q.correctOption, 'الجزء ${quran.juzOf(q.surahNumber!, 1)}');
      expect(q.options.length, 4);
    case QuizQuestionType.surahAyahCount:
      expect(int.parse(q.correctOption), quran.surah(q.surahNumber!).ayahCount);
      expect(q.options.length, 4);
    case QuizQuestionType.dhikrCompletion:
      final dhikr = dhikrOf(q);
      final shown = [...normWords(q.quote!), ...normWords(q.correctOption)];
      expect(isPrefix(normWords(dhikr.text), shown), isTrue, reason: q.id);
      expect(q.options.length, 4);
    case QuizQuestionType.hadithCompletion:
      final item = hadith.byId(q.hadithId!)!;
      final shown = [...normWords(q.quote!), ...normWords(q.correctOption)];
      expect(
        isPrefix(normWords(item.displayText), shown),
        isTrue,
        reason: q.id,
      );
      expect(q.source, contains(item.categoryTitle));
      expect(q.source, contains(hadith.attribution));
      expect(q.options.length, 4);
    case QuizQuestionType.hadithCollection:
      final item = hadith.byId(q.hadithId!)!;
      expect(q.correctOption, item.categoryTitle);
      expect(
        isPrefix(normWords(item.displayText), normWords(q.quote!)),
        isTrue,
        reason: q.id,
      );
      expect(q.source, contains(hadith.attribution));
      expect(q.options.length, 2);
    case QuizQuestionType.ayahMeaning:
      final surah = quran.surah(q.surahNumber!);
      expect(q.quote, surah.verses[q.ayahNumber! - 1]);
      final meaning = tafsir.tafsirFor(q.surahNumber!, q.ayahNumber!)!;
      expect(
        isPrefix(normWords(meaning), normWords(q.correctOption)),
        isTrue,
        reason: q.id,
      );
      expect(q.source, contains(tafsir.source.attribution));
      expect(q.options.length, 4);
    case QuizQuestionType.dhikrRepeat:
      final dhikr = dhikrOf(q);
      expect(int.parse(q.correctOption), dhikr.repeat);
      // كل الاختيارات قيم تكرار واردة فعلًا في بيانات الأذكار.
      final repeatValues = {
        for (final c in adhkar.categories)
          for (final d in c.items) d.repeat,
      };
      for (final option in q.options) {
        expect(repeatValues, contains(int.parse(option)), reason: q.id);
      }
      expect(q.options.length, 4);
  }
}

QuizQuestion manualQuestion({int points = 20, int correctIndex = 1}) =>
    QuizQuestion(
      id: 'manual:$points:$correctIndex',
      type: QuizQuestionType.surahOrder,
      difficulty: QuizDifficulty.medium,
      prompt: 'سؤال يدوي للاختبار؟',
      options: const ['1', '2', '3', '4'],
      correctIndex: correctIndex,
      explanation: 'شرح',
      source: 'مصدر',
      points: points,
      surahNumber: 2,
    );

void main() {
  setUpAll(() {
    quran = QuranData.parse(File('assets/quran/quran.json').readAsStringSync());
    adhkar = AdhkarData.parse(File(adhkarAssetPath).readAsStringSync());
    hadith = HadithData.parse(File(hadithAssetPath).readAsStringSync());
    tafsir = TafsirData.parse(File(tafsirAssetPath).readAsStringSync());
    surahsByNormalizedAyah = {};
    for (final surah in quran.surahs) {
      for (final verse in surah.verses) {
        (surahsByNormalizedAyah[normalizeArabic(verse)] ??= {}).add(
          surah.number,
        );
      }
    }
  });

  group('generation correctness', () {
    for (final type in QuizQuestionType.values) {
      test('every $type question matches the local data', () {
        for (final difficulty in QuizDifficulty.values) {
          final questions = generator(1000 + type.index)
              .generate(count: 8, difficulty: difficulty, types: {type});
          expect(questions.length, 8, reason: '$type/$difficulty');
          for (final q in questions) {
            expect(q.type, type);
            expect(q.difficulty, difficulty);
            verifyQuestion(q);
          }
        }
      });
    }

    test('mixed session covers several types and all verify', () {
      final questions = generator(42)
          .generate(count: 20, difficulty: QuizDifficulty.medium);
      expect(questions.length, 20);
      expect(
        questions.map((q) => q.type).toSet().length,
        greaterThanOrEqualTo(6),
      );
      questions.forEach(verifyQuestion);
    });

    test('scoped generation stays inside the requested types', () {
      final adhkarOnly = generator(5).generate(
        count: 10,
        difficulty: QuizDifficulty.easy,
        types: QuizQuestionType.adhkarTypes,
      );
      expect(
        adhkarOnly.every((q) => QuizQuestionType.adhkarTypes.contains(q.type)),
        isTrue,
      );
      adhkarOnly.forEach(verifyQuestion);
    });

    test('scoped hadith and meaning generation stays in scope', () {
      final hadithOnly = generator(11).generate(
        count: 10,
        difficulty: QuizDifficulty.hard,
        types: QuizQuestionType.hadithTypes,
      );
      expect(hadithOnly.length, 10);
      expect(
        hadithOnly.every((q) => QuizQuestionType.hadithTypes.contains(q.type)),
        isTrue,
      );
      hadithOnly.forEach(verifyQuestion);
      final meaningsOnly = generator(12).generate(
        count: 10,
        difficulty: QuizDifficulty.easy,
        types: QuizQuestionType.meaningTypes,
      );
      expect(meaningsOnly.length, 10);
      meaningsOnly.forEach(verifyQuestion);
    });

    test('بيانات مصغرة بجزء واحد: لا سؤال بخيار واحد ينهار بالجلسة', () {
      // مصحف اصطناعي بجزء واحد و٦ سور: سؤال «جزء البداية» لا
      // مشتتات له أصلًا، فكان يُولَّد بخيار وحيد يرفضه حارس
      // QuizSession فينهار بدء الاختبار (فشل CI 50659199984).
      final mini = QuranData.parse(
        jsonEncode({
          'surahs': [
            for (var n = 1; n <= 6; n++)
              {
                'n': n,
                'name': 'تجريبية $n',
                'tname': 'Synthetic $n',
                'ename': 'Synthetic $n',
                'type': n.isOdd ? 'Meccan' : 'Medinan',
                'order': n,
                'verses': [
                  for (var v = 1; v <= 6; v++)
                    'كلمات تجريبية فريدة للسورة $n والموضع $v هنا تمامًا',
                ],
              },
          ],
          'juzStarts': [
            [1, 1],
          ],
          'pageStarts': [
            [1, 1],
          ],
        }),
      );
      final gen = QuizGenerator(quran: mini, adhkar: adhkar, seed: 7);
      expect(
        gen.generate(
          count: 4,
          difficulty: QuizDifficulty.easy,
          types: {QuizQuestionType.surahStartJuz},
        ),
        isEmpty,
      );
      final mixed = QuizGenerator(
        quran: mini,
        adhkar: adhkar,
        seed: 7,
      ).generate(count: 10, difficulty: QuizDifficulty.easy);
      expect(mixed, isNotEmpty);
      expect(
        mixed.every((q) => q.options.length >= 2),
        isTrue,
        reason: mixed.map((q) => q.id).join(','),
      );
      // الجلسة تُبنى بلا رمي: لا سؤال مولّد يخالف حارسها.
      expect(() => QuizSession(mixed), returnsNormally);
    });

    test('rejects invalid count and empty types', () {
      expect(
        () => generator(1).generate(count: 0, difficulty: QuizDifficulty.easy),
        throwsArgumentError,
      );
      expect(
        () =>
            generator(1)
                .generate(count: 5, difficulty: QuizDifficulty.easy, types: {}),
        throwsArgumentError,
      );
    });
  });

  group('determinism and no repeats', () {
    String fingerprint(List<QuizQuestion> questions) => questions
        .map(
          (q) =>
              '${q.id}|${q.prompt}|${q.quote}|'
              '${q.options.join('/')} |${q.correctIndex}',
        )
        .join('\n');

    test('same seed reproduces identical questions', () {
      final a = generator(42)
          .generate(count: 20, difficulty: QuizDifficulty.hard);
      final b = generator(42)
          .generate(count: 20, difficulty: QuizDifficulty.hard);
      expect(fingerprint(a), fingerprint(b));
    });

    test('different seed gives a different session', () {
      final a = generator(42)
          .generate(count: 20, difficulty: QuizDifficulty.hard);
      final b = generator(43)
          .generate(count: 20, difficulty: QuizDifficulty.hard);
      expect(fingerprint(a), isNot(fingerprint(b)));
    });

    test('no repeated subject inside a session, every difficulty', () {
      for (final difficulty in QuizDifficulty.values) {
        final questions = generator(777)
            .generate(count: 20, difficulty: difficulty);
        expect(questions.map((q) => q.id).toSet().length, 20);
        // سورة واحدة لا تُسأل عنها مرتين بأسئلة بيانات السورة.
        final metadataSurahs = [
          for (final q in questions)
            if (QuizQuestionType.surahTypes.contains(q.type)) q.surahNumber,
        ];
        expect(metadataSurahs.toSet().length, metadataSurahs.length);
        // ولا آية واحدة مرتين بأسئلة الآيات.
        final ayahs = [
          for (final q in questions)
            if (QuizQuestionType.quranTypes.contains(q.type))
              '${q.surahNumber}:${q.ayahNumber}',
        ];
        expect(ayahs.toSet().length, ayahs.length);
      }
    });

    test('points follow difficulty (half for two-option questions)', () {
      for (final difficulty in QuizDifficulty.values) {
        final questions = generator(9)
            .generate(count: 16, difficulty: difficulty);
        for (final q in questions) {
          expect(
            q.points,
            q.type == QuizQuestionType.surahType ||
                    q.type == QuizQuestionType.hadithCollection
                ? difficulty.points ~/ 2
                : difficulty.points,
          );
        }
      }
      expect(QuizDifficulty.easy.timerSeconds, 60);
      expect(QuizDifficulty.medium.timerSeconds, 45);
      expect(QuizDifficulty.hard.timerSeconds, 30);
    });
  });

  group('session scoring', () {
    test('correct, wrong, timeout, double answer, and finish', () {
      final session = QuizSession([
        manualQuestion(),
        manualQuestion(),
        manualQuestion(),
      ]);
      // لا تقدم قبل الإجابة.
      expect(session.next(), isTrue);
      expect(session.index, 0);

      final correct = session.answer(1);
      expect(correct!.correct, isTrue);
      expect(correct.earnedPoints, 20); // نقاط السؤال كاملة
      // إجابة ثانية لا تُحتسب.
      expect(session.answer(0), isNull);
      expect(session.score, 20);

      expect(session.next(), isTrue);
      final wrong = session.answer(0);
      expect(wrong!.correct, isFalse);
      expect(wrong.earnedPoints, 0);

      expect(session.next(), isTrue);
      final timedOut = session.timeout();
      expect(timedOut!.timedOut, isTrue);
      expect(timedOut.chosenIndex, isNull);
      expect(timedOut.correctIndex, 1);

      expect(session.next(), isFalse);
      expect(session.isFinished, isTrue);
      expect(session.answer(1), isNull);
      expect(session.correctCount, 1);
      expect(session.score, 20);
      expect(session.maxScore, 60);
      expect(session.percent, closeTo(1 / 3, 0.001));

      final record = session.toRecord(
        DateTime(2026, 12, 18, 21),
        duration: const Duration(seconds: 90),
      );
      expect(record.questionCount, 3);
      expect(record.correctCount, 1);
      expect(record.score, 20);
      expect(record.durationSeconds, 90);
      expect(record.difficulty, QuizDifficulty.medium);
    });

    test('out-of-range choice is refused, not counted wrong', () {
      final session = QuizSession([manualQuestion()]);
      expect(session.answer(-1), isNull);
      expect(session.answer(4), isNull);
      expect(session.currentAnswered, isFalse);
      expect(session.score, 0);
      // والسؤال ما زال قابلًا للإجابة بعدها.
      expect(session.answer(1)!.correct, isTrue);
    });

    test('invalid timer and recording an unfinished session are refused', () {
      expect(
        () => QuizSession([manualQuestion()], secondsPerQuestion: 0),
        throwsArgumentError,
      );
      expect(
        () => QuizSession([manualQuestion()], secondsPerQuestion: -5),
        throwsArgumentError,
      );
      final session = QuizSession([manualQuestion(), manualQuestion()]);
      session.answer(1);
      // نتيجة جزئية لا تُسجَّل في التاريخ كجلسة كاملة.
      expect(() => session.toRecord(DateTime(2026, 12, 18)), throwsStateError);
    });

    test('points are for correctness only, never for speed', () {
      // مؤقت مفعّل أو لا: الصواب بنقاط السؤال كاملة دائمًا، فلا
      // يُظلم البطيء المتقن ولا تُكافأ العجلة. وبهذا لا تتجاوز
      // النتيجة maxScore أبدًا، فيبقى سجل التاريخ قابلًا للقراءة.
      final timed = QuizSession([
        manualQuestion(points: 20),
      ], secondsPerQuestion: 40);
      expect(timed.answer(1)!.earnedPoints, 20);
      expect(timed.score, lessThanOrEqualTo(timed.maxScore));
      final untimed = QuizSession([manualQuestion(points: 20)]);
      expect(untimed.answer(1)!.earnedPoints, 20);
      expect(
        QuizSession([manualQuestion(points: 20)]).answer(0)!.earnedPoints,
        0,
      );
    });
  });

  group('fairness and content boundaries', () {
    test('truncation ellipsis never marks the correct option alone', () {
      // إن قُصّت الإجابة الصحيحة بـ«…» وجب قصّ كل الخيارات، وإلا
      // دلّت العلامة وحدها على الصواب بلا حفظ.
      var truncatedSeen = 0;
      for (var seed = 0; seed < 60; seed++) {
        final questions = generator(seed).generate(
          count: 10,
          difficulty: QuizDifficulty.hard,
          types: {
            QuizQuestionType.ayahCompletion,
            QuizQuestionType.dhikrCompletion,
          },
        );
        for (final q in questions) {
          final marked = q.options.where((o) => o.endsWith('…')).length;
          expect(
            marked == 0 || marked == q.options.length,
            isTrue,
            reason: '${q.id}: $marked/${q.options.length} marked',
          );
          if (marked > 0) truncatedSeen++;
        }
      }
      // الحارس لا يكون فارغًا: وُجدت فعلًا أسئلة مقصوصة.
      expect(truncatedSeen, greaterThan(0));
    });

    test('correct option position is roughly uniform', () {
      final counts = [0, 0, 0, 0];
      var total = 0;
      for (var seed = 0; seed < 40; seed++) {
        for (final q in generator(
          seed * 13 + 1,
        ).generate(count: 20, difficulty: QuizDifficulty.medium)) {
          if (q.options.length != 4) continue;
          counts[q.correctIndex]++;
          total++;
        }
      }
      expect(total, greaterThan(400));
      for (final count in counts) {
        expect(count / total, inInclusiveRange(0.15, 0.35), reason: '$counts');
      }
    });

    test('numeric correct value is not at a fixed rank among options', () {
      // نمط إزاحات ثابت كان يجعل الصواب دائمًا في موضع رقمي بعينه
      // (مثل ثاني أصغر قيمة) فيُخمَّن بلا معرفة.
      final ranks = <int>{};
      for (var seed = 0; seed < 40; seed++) {
        for (final q in generator(seed * 7 + 3).generate(
          count: 8,
          difficulty: QuizDifficulty.easy,
          types: {QuizQuestionType.surahAyahCount},
        )) {
          final values = q.options.map(int.parse).toList()..sort();
          ranks.add(values.indexOf(int.parse(q.correctOption)));
        }
      }
      expect(ranks.length, greaterThanOrEqualTo(3), reason: '$ranks');
    });

    test(
      'questions come only from local documented content, no fatwa topics',
      () {
        // حدود المحتوى: أحد عشر نوعًا مولّدًا من البيانات المحلية
        // الموثقة فقط، ومصدر كل سؤال مصرّح به، ولا موضوعات فقه/فتوى.
        expect(QuizQuestionType.values.length, 11);
        for (var seed = 0; seed < 10; seed++) {
          for (final difficulty in QuizDifficulty.values) {
            for (final q in generator(
              seed,
            ).generate(count: 20, difficulty: difficulty)) {
              expect(
                q.source.contains('المصحف المحلي') ||
                    q.source.contains('الأذكار المحلية') ||
                    q.source.contains(hadith.attribution) ||
                    q.source.contains(tafsir.source.attribution),
                isTrue,
                reason: '${q.id}: ${q.source}',
              );
              for (final banned in [
                'فتوى',
                'فقه',
                'حلال',
                'حرام',
                'حكم شرعي',
              ]) {
                expect(q.prompt.contains(banned), isFalse, reason: q.id);
              }
            }
          }
        }
      },
    );

    test('encouragement never shames, whatever the score', () {
      for (final percent in [0.0, 0.1, 0.3, 0.5, 0.7, 0.9, 1.0]) {
        final message = QuizHistory.encouragementFor(percent);
        for (final banned in ['فشل', 'خسر', 'ضعيف', 'عار', 'عقاب', 'خصم']) {
          expect(message.contains(banned), isFalse, reason: message);
        }
      }
    });
  });

  group('local history', () {
    QuizResultRecord record(
      int score, {
      QuizDifficulty difficulty = QuizDifficulty.medium,
      int correct = 5,
      int total = 10,
      int? maxScore,
      DateTime? at,
    }) => QuizResultRecord(
      finishedAt: at ?? DateTime(2026, 12, 18),
      difficulty: difficulty,
      questionCount: total,
      correctCount: correct,
      score: score,
      // حد أقصى واقعي لنقاط المستوى (السؤال بنقاطه أو نصفها).
      maxScore: maxScore ?? total * difficulty.points,
    );

    test('best overall and per difficulty, recent order', () {
      final history = QuizHistory()
        ..add(record(100, at: DateTime(2026, 12, 16)))
        ..add(
          record(
            150,
            difficulty: QuizDifficulty.hard,
            correct: 6,
            maxScore: 210,
            at: DateTime(2026, 12, 17),
          ),
        )
        ..add(
          record(120, correct: 7, maxScore: 160, at: DateTime(2026, 12, 18)),
        );
      expect(history.totalSessions, 3);
      expect(history.best()!.score, 150);
      expect(history.best(difficulty: QuizDifficulty.medium)!.score, 120);
      expect(history.best(difficulty: QuizDifficulty.easy), isNull);
      expect(history.recent(2).map((r) => r.score), [120, 150]);
    });

    test('caps stored sessions and round-trips through JSON', () {
      final history = QuizHistory();
      for (var i = 0; i < 105; i++) {
        history.add(
          record(100, at: DateTime(2026, 1, 1).add(Duration(days: i))),
        );
      }
      expect(history.totalSessions, QuizHistory.maxRecords);
      expect(history.recent(1).single.score, 100); // الأحدث يبقى

      final restored = QuizHistory.decode(history.encode());
      expect(restored.totalSessions, history.totalSessions);
      expect(restored.best()!.score, history.best()!.score);
      expect(
        restored.recent(1).single.finishedAt,
        history.recent(1).single.finishedAt,
      );
    });

    test('corrupt stored data decodes to an empty history', () {
      expect(QuizHistory.decode(null).isEmpty, isTrue);
      expect(QuizHistory.decode('').isEmpty, isTrue);
      expect(QuizHistory.decode('ليس json').isEmpty, isTrue);
      expect(
        QuizHistory.decode('{"records":[{"score":"x"},42]}').isEmpty,
        isTrue,
      );
    });

    test('far-future stored record is dropped, not poisoning order', () {
      final poisoned = record(200, at: DateTime(9999, 1, 1)).toJson();
      expect(QuizResultRecord.fromJson(poisoned), isNull);
      final history = QuizHistory.decode(
        jsonEncode({
          'v': 1,
          'records': [poisoned],
        }),
      );
      expect(history.isEmpty, isTrue);
    });

    test('memory store persists a copy', () async {
      final store = MemoryQuizScoreStore();
      expect((await store.load()).isEmpty, isTrue);
      final history = QuizHistory()..add(record(100));
      await store.save(history);
      history.add(record(10)); // تعديل لاحق لا يمس المخزن
      final loaded = await store.load();
      expect(loaded.totalSessions, 1);
      expect(loaded.best()!.score, 100);
      expect(store.saveCount, 1);
    });

    test('encouragement is positive at every level', () {
      for (final percent in [0.0, 0.3, 0.5, 0.7, 0.9, 1.0]) {
        expect(QuizHistory.encouragementFor(percent), isNotEmpty);
      }
    });

    test('encouragement has en/id renderings for the result page', () {
      // صفحة النتيجة تمرّر الرسالة على .tr؛ بلا ترجمة في القاموس
      // تعود عربية في واجهتَي en/id.
      for (final percent in [0.0, 0.5, 0.7, 0.9]) {
        final arabic = QuizHistory.encouragementFor(percent);
        expect(arabic.tr(AppLanguage.en), isNot(arabic), reason: arabic);
        expect(arabic.tr(AppLanguage.id), isNot(arabic), reason: arabic);
      }
    });
  });

  testWidgets('full RTL flow: setup, answer with feedback, result saved', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = MemoryQuizScoreStore();
    await tester.pumpWidget(
      MaterialApp(
        home: QuizPage(
          store: store,
          quranLoader: () async => quran,
          adhkarLoader: () async => adhkar,
          hadithLoader: () async => hadith,
          tafsirLoader: () async => tafsir,
          seedFactory: () => 7,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('المسابقات والاختبارات'), findsOneWidget);
    expect(find.byKey(const Key('quiz-start')), findsOneWidget);

    await tester.tap(find.byKey(const Key('quiz-start')));
    await tester.pumpAndSettle();

    // الجلسة الافتراضية 10 أسئلة: أجب ثم انتقل حتى النتيجة.
    for (var i = 0; i < 12; i++) {
      if (find.byKey(const Key('quiz-result')).evaluate().isNotEmpty) break;
      expect(find.byKey(const Key('quiz-option-0')), findsOneWidget);
      await tester.tap(find.byKey(const Key('quiz-option-0')));
      await tester.pumpAndSettle();
      // تغذية راجعة فورية بالشرح والمصدر.
      expect(find.byKey(const Key('quiz-feedback')), findsOneWidget);
      expect(find.textContaining('المصدر:'), findsOneWidget);
      await tester.tap(find.byKey(const Key('quiz-next')));
      await tester.pumpAndSettle();
    }

    expect(find.byKey(const Key('quiz-result')), findsOneWidget);
    expect(find.text('النتيجة'), findsOneWidget);
    expect(find.byKey(const Key('quiz-again')), findsOneWidget);

    final history = await store.load();
    expect(history.totalSessions, 1);
    expect(history.recent(1).single.questionCount, 10);
    expect(store.saveCount, 1);
  });

  testWidgets('timer expiry shows the correct answer as feedback', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: QuizPage(
          store: MemoryQuizScoreStore(),
          quranLoader: () async => quran,
          adhkarLoader: () async => adhkar,
          hadithLoader: () async => hadith,
          tafsirLoader: () async => tafsir,
          seedFactory: () => 11,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quiz-start')));
    await tester.pump();
    expect(find.textContaining('ثانية'), findsWidgets);

    // المستوى المتوسط: 45 ثانية لكل سؤال.
    await tester.pump(const Duration(seconds: 46));
    expect(find.byKey(const Key('quiz-feedback')), findsOneWidget);
    expect(find.textContaining('انتهى الوقت'), findsOneWidget);
    expect(find.byKey(const Key('quiz-next')), findsOneWidget);
  });

  testWidgets('question timer pauses while the page is hidden', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Widget app({required bool visible}) => MaterialApp(
      home: TickerMode(
        enabled: visible,
        child: QuizPage(
          store: MemoryQuizScoreStore(),
          quranLoader: () async => quran,
          adhkarLoader: () async => adhkar,
          hadithLoader: () async => hadith,
          tafsirLoader: () async => tafsir,
          seedFactory: () => 11,
        ),
      ),
    );
    await tester.pumpWidget(app(visible: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quiz-start')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1)); // تبقى 44 ثانية

    // إخفاء الصفحة (قسم آخر في درج المجمع) دقيقة كاملة:
    // لا ينتهي وقت السؤال والمستخدم غائب عنها.
    await tester.pumpWidget(app(visible: false));
    await tester.pump(const Duration(seconds: 60));
    expect(find.byKey(const Key('quiz-feedback')), findsNothing);

    await tester.pumpWidget(app(visible: true));
    await tester.pump(const Duration(seconds: 43));
    expect(find.byKey(const Key('quiz-feedback')), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const Key('quiz-feedback')), findsOneWidget);
    expect(find.textContaining('انتهى الوقت'), findsOneWidget);
  });
}
