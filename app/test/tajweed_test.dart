import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/tajweed_page.dart';

// الـasset لم يُسجَّل في pubspec بعد (يسجّله المنسق)، فتُقرأ البيانات هنا
// من الملفات مباشرة وتُحلَّل بنفس parse التي يستخدمها التحميل.
TajweedData loadTajweed() =>
    TajweedData.parse(File(tajweedAssetPath).readAsStringSync());

QuranData loadQuran() =>
    QuranData.parse(File('assets/quran/quran.json').readAsStringSync());

void main() {
  group('بيانات الدروس', () {
    test('12 درسًا موزعة على المستويات الثلاثة وتغطي الموضوعات الستة', () {
      final data = loadTajweed();
      expect(data.lessons.length, 12);
      for (final level in TajweedLevel.values) {
        expect(data.lessonsOf(level).length, 4, reason: level.labelAr);
      }
      final ids = data.lessons.map((lesson) => lesson.id).toSet();
      expect(ids.length, 12);
      // الموضوعات المطلوبة: نون/تنوين، ميم، مدود، مخارج، صفات، وقف وابتداء.
      for (final required in [
        'nun-izhar-idgham',
        'nun-iqlab-ikhfa',
        'meem-sakinah',
        'madd-asli',
        'madd-muttasil-munfasil',
        'madd-lazim-arid-leen',
        'makharij',
        'sifat-1',
        'sifat-2',
        'waqf-types',
        'waqf-how',
      ]) {
        expect(ids, contains(required));
      }
      expect(data.attribution, contains('تحفة الأطفال'));
      expect(data.attribution, contains('الجزرية'));
    });

    test('كل مثال وتمرين مرجعه صحيح وموضع تركيزه داخل نص الآية المحلي', () {
      final data = loadTajweed();
      final quran = loadQuran();
      var examples = 0;
      var exercises = 0;
      for (final lesson in data.lessons) {
        expect(lesson.sections, isNotEmpty, reason: lesson.id);
        expect(
          lesson.exercises.length,
          greaterThanOrEqualTo(3),
          reason: lesson.id,
        );
        expect(lesson.errorTypes, isNotEmpty, reason: lesson.id);
        for (final section in lesson.sections) {
          expect(section.body.trim(), isNotEmpty, reason: lesson.id);
          for (final example in section.examples) {
            examples++;
            final surah = quran.surah(example.surah);
            expect(
              example.ayah,
              inInclusiveRange(1, surah.ayahCount),
              reason: '${lesson.id} ${example.surah}:${example.ayah}',
            );
            expect(
              surah.verses[example.ayah - 1],
              contains(example.focus),
              reason:
                  '${lesson.id} تركيز «${example.focus}» '
                  'في ${example.surah}:${example.ayah}',
            );
          }
        }
        for (final exercise in lesson.exercises) {
          exercises++;
          expect(exercise.choices.length, 4, reason: exercise.id);
          expect(exercise.choices.toSet().length, 4, reason: exercise.id);
          expect(
            exercise.correctIndex,
            inInclusiveRange(0, 3),
            reason: exercise.id,
          );
          expect(exercise.explanation.trim(), isNotEmpty, reason: exercise.id);
          // تمرين الدرس يعالج نوع خطأ من أنواع الدرس نفسه.
          expect(
            lesson.errorTypes,
            contains(exercise.errorType),
            reason: exercise.id,
          );
          final surah = quran.surah(exercise.surah);
          expect(
            surah.verses[exercise.ayah - 1],
            contains(exercise.focus),
            reason:
                '${exercise.id} تركيز «${exercise.focus}» '
                'في ${exercise.surah}:${exercise.ayah}',
          );
        }
      }
      expect(examples, greaterThanOrEqualTo(40));
      expect(exercises, 48);
    });

    test('تمارين المد موجودة بنوعها في دروس المدود', () {
      final data = loadTajweed();
      for (final id in [
        'madd-asli',
        'madd-muttasil-munfasil',
        'madd-lazim-arid-leen',
      ]) {
        final lesson = data.lessonById(id)!;
        expect(
          lesson.exercises.every(
            (exercise) => exercise.kind == TajweedExerciseKind.maddType,
          ),
          isTrue,
          reason: id,
        );
      }
    });
  });

  group('ربط أخطاء التسميع بالدروس', () {
    test('كل نوع خطأ له درس أساسي موجود ويعالجه فعلًا', () {
      final data = loadTajweed();
      for (final type in TajweedErrorType.values) {
        final lesson = data.lessonById(type.lessonId);
        expect(lesson, isNotNull, reason: type.code);
        expect(lesson!.errorTypes, contains(type), reason: type.code);
        expect(
          data.lessonsForErrorType(type).first.id,
          type.lessonId,
          reason: type.code,
        );
      }
    });

    test('كود خطأ من تقرير التسميع يوجه للدرس، والمجهول يعيد null', () {
      final data = loadTajweed();
      expect(data.lessonForErrorCode('nun_ikhfa')?.id, 'nun-iqlab-ikhfa');
      expect(data.lessonForErrorCode('madd_lazim')?.id, 'madd-lazim-arid-leen');
      expect(data.lessonForErrorCode('meem_ikhfa_shafawi')?.id, 'meem-sakinah');
      expect(data.lessonForErrorCode('waqf')?.id, 'waqf-types');
      expect(data.lessonForErrorCode('unknown_code'), isNull);
      expect(TajweedErrorType.fromCode(''), isNull);
    });

    test('أكواد أنواع الأخطاء فريدة وثابتة الصيغة', () {
      final codes = TajweedErrorType.values.map((type) => type.code).toList();
      expect(codes.toSet().length, codes.length);
      for (final code in codes) {
        expect(code, matches(RegExp(r'^[a-z_]+$')), reason: code);
      }
    });
  });

  group('جلسة التمارين', () {
    test('إجابة فورية، لا تغيير بعد الإجابة، وملخص الأخطاء', () {
      final lesson = loadTajweed().lessonById('nun-izhar-idgham')!;
      final quiz = TajweedQuizSession(lesson);
      expect(quiz.finished, isFalse);
      expect(quiz.next(), isFalse); // لا انتقال قبل الإجابة

      final first = lesson.exercises.first;
      final wrong = (first.correctIndex + 1) % first.choices.length;
      final result = quiz.answer(wrong);
      expect(result, isNotNull);
      expect(result!.isCorrect, isFalse);
      expect(quiz.answer(first.correctIndex), isNull); // لا تغيير
      expect(quiz.answer(99), isNull);
      expect(quiz.missedErrorTypes, [first.errorType]);
      expect(quiz.next(), isTrue);

      while (!quiz.finished) {
        quiz.answer(quiz.current.correctIndex);
        if (!quiz.finished) expect(quiz.next(), isTrue);
      }
      expect(quiz.correctCount, quiz.total - 1);
      expect(quiz.fraction, closeTo(0.75, 0.001));
      expect(quiz.next(), isFalse);

      quiz.reset();
      expect(quiz.index, 0);
      expect(quiz.results, isEmpty);
      expect(quiz.finished, isFalse);
    });

    test('إجابة صحيحة كاملة تعطي كسرًا واحدًا', () {
      final lesson = loadTajweed().lessonById('madd-asli')!;
      final quiz = TajweedQuizSession(lesson);
      while (!quiz.finished) {
        expect(quiz.answer(quiz.current.correctIndex)!.isCorrect, isTrue);
        quiz.next();
      }
      expect(quiz.fraction, 1);
      expect(quiz.missedErrorTypes, isEmpty);
    });
  });

  group('التقدم المحلي', () {
    test('تسجيل محاولة يكمّل الدرس ويحتفظ بأفضل نتيجة', () {
      final progress = TajweedProgress();
      expect(progress.isCompleted('meem-sakinah'), isFalse);
      progress.recordAttempt('meem-sakinah', 3, 4);
      expect(progress.isCompleted('meem-sakinah'), isTrue);
      expect(progress.of('meem-sakinah').bestCorrect, 3);
      progress.recordAttempt('meem-sakinah', 2, 4);
      expect(progress.of('meem-sakinah').bestCorrect, 3); // لا تتراجع
      expect(progress.of('meem-sakinah').attempts, 2);
      progress.recordAttempt('meem-sakinah', 4, 4);
      expect(progress.of('meem-sakinah').bestFraction, 1);
    });

    test('حفظ وقراءة عبر واجهة التخزين، وبيانات تالفة لا تكسر شيئًا', () async {
      final store = MemoryTajweedProgressStore();
      final progress = await store.load();
      progress.recordAttempt('makharij', 4, 4);
      await store.save(progress);
      expect(store.saveCount, 1);
      final loaded = await store.load();
      expect(loaded.isCompleted('makharij'), isTrue);
      expect(loaded.of('makharij').bestCorrect, 4);

      expect(TajweedProgress.decode(null).lessons, isEmpty);
      expect(TajweedProgress.decode('ليس json').lessons, isEmpty);
      expect(TajweedProgress.decode('{"lessons": 5}').lessons, isEmpty);
      // مدخل تالف داخل بيانات سليمة يُتجاهل وحده.
      final mixed = TajweedProgress.decode(
        '{"v":1,"lessons":{"a":{"completed":true,"bestCorrect":1,'
        '"bestTotal":2,"attempts":1},"b":"تالف"}}',
      );
      expect(mixed.lessons.keys, ['a']);
    });

    test('نسبة إتمام الدروس كلها', () {
      final data = loadTajweed();
      final progress = TajweedProgress();
      expect(progress.completedFraction(data), 0);
      for (final lesson in data.lessonsOf(TajweedLevel.beginner)) {
        progress.recordAttempt(lesson.id, 4, 4);
      }
      expect(progress.completedCount(data), 4);
      expect(progress.completedFraction(data), closeTo(1 / 3, 0.001));
    });
  });

  group('الواجهة', () {
    testWidgets('قائمة الدروس بالمستويات وفتح درس وتمرين بإجابة فورية', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryTajweedProgressStore();
      await tester.pumpWidget(
        MaterialApp(
          home: TajweedPage(
            data: loadTajweed(),
            quran: loadQuran(),
            store: store,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('دروس التجويد'), findsOneWidget);
      expect(find.text('مبتدئ'), findsOneWidget);
      expect(find.text('متوسط'), findsOneWidget);
      expect(find.text('متقدم'), findsOneWidget);
      expect(
        find.text('النون الساكنة والتنوين: الإظهار والإدغام'),
        findsOneWidget,
      );

      await tester.tap(find.text('أحكام الميم الساكنة'));
      await tester.pump();
      expect(find.text('الإخفاء الشفوي'), findsWidgets);
      // نص المثال يأتي من المصحف المحلي مع مرجعه.
      expect(find.textContaining('الفيل ٤'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.textContaining('ابدأ التمارين'),
        300,
      );
      await tester.tap(find.textContaining('ابدأ التمارين'));
      await tester.pump();
      expect(find.textContaining('ما حكم الميم الساكنة'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('إخفاء شفوي'), 200);
      await tester.tap(find.text('إخفاء شفوي'));
      await tester.pump();
      expect(find.textContaining('إجابة صحيحة'), findsOneWidget);
      expect(find.text('التمرين التالي'), findsOneWidget);
    });

    testWidgets('إنهاء التمارين يحفظ التقدم في التخزين', (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryTajweedProgressStore();
      final data = loadTajweed();
      await tester.pumpWidget(
        MaterialApp(
          home: TajweedPage(
            data: data,
            quran: loadQuran(),
            store: store,
            initialLessonId: 'meem-sakinah',
          ),
        ),
      );
      await tester.pump();
      expect(find.text('أحكام الميم الساكنة'), findsOneWidget);

      final lesson = data.lessonById('meem-sakinah')!;
      await tester.scrollUntilVisible(
        find.textContaining('ابدأ التمارين'),
        300,
      );
      await tester.tap(find.textContaining('ابدأ التمارين'));
      await tester.pump();
      for (var i = 0; i < lesson.exercises.length; i++) {
        final correct =
            lesson.exercises[i].choices[lesson.exercises[i].correctIndex];
        await tester.scrollUntilVisible(find.text(correct), 200);
        await tester.tap(find.text(correct));
        await tester.pump();
        if (i < lesson.exercises.length - 1) {
          await tester.scrollUntilVisible(find.text('التمرين التالي'), 200);
          await tester.tap(find.text('التمرين التالي'));
          await tester.pump();
        }
      }
      await tester.scrollUntilVisible(find.textContaining('نتيجتك'), 200);
      expect(find.textContaining('نتيجتك: ٤ من ٤'), findsOneWidget);
      expect(store.saveCount, 1);
      final progress = await store.load();
      expect(progress.isCompleted('meem-sakinah'), isTrue);
      expect(progress.of('meem-sakinah').bestCorrect, 4);
    });
  });
}
