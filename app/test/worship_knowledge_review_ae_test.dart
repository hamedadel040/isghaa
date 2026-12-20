// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة طبقة العبادة/المعرفة (ae): ترتيب المواقيت بعد التقريب،
/// جلسات اختبار/تمارين مستحيلة البناء، عدّاد أذكار فارغ، حارس
/// إصدار مستقبلي لمخازن الورد/الإشعارات/السجل الذكي، تاريخ سبب
/// مستحيل في السجل، وتجميع فواصل آلاف مبلغ الزكاة.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/wird.dart';
import 'package:muaalem_app/zakat.dart';

QuizQuestion _question({
  List<String> options = const ['أ', 'ب'],
  int correctIndex = 0,
  int points = 10,
}) => QuizQuestion(
  id: 'q1',
  type: QuizQuestionType.surahOrder,
  difficulty: QuizDifficulty.easy,
  prompt: 'سؤال تجريبي',
  options: options,
  correctIndex: correctIndex,
  explanation: 'شرح تجريبي',
  source: 'مصدر تجريبي',
  points: points,
);

TajweedLesson _lesson(List<TajweedExercise> exercises) => TajweedLesson(
  id: 'l1',
  level: TajweedLevel.beginner,
  title: 'درس تجريبي',
  summary: 'ملخص تجريبي',
  minutes: 5,
  errorTypes: const [TajweedErrorType.nunIzhar],
  sections: const [],
  exercises: exercises,
);

TajweedExercise _exercise({
  List<String> choices = const ['أ', 'ب'],
  int correctIndex = 0,
}) => TajweedExercise(
  id: 'e1',
  kind: TajweedExerciseKind.identifyRule,
  question: 'سؤال تجريبي؟',
  surah: 1,
  ayah: 1,
  focus: 'كلمة',
  choices: choices,
  correctIndex: correctIndex,
  explanation: 'تعليل تجريبي',
  errorType: TajweedErrorType.nunIzhar,
);

void main() {
  group('الصلاة: الترتيب الصارم يبقى بعد التقريب للدقيقة', () {
    test('شتاء خط عرض عالٍ: العصر لا يساوي الظهر المعروض', () {
      // عند 69° في 15 يناير يقع العصر الخام بعد الظهر بثوانٍ،
      // فكان التقريب يعرضهما الدقيقة نفسها (12:10) ويزامن
      // إشعاريهما، رغم حارس الترتيب على الساعات الخام.
      final times = PrayerCalculator(
        latitude: 69,
        longitude: -180,
        timezoneOffsetHours: -12,
      ).calculate(DateTime(2026, 1, 15));
      final ordered = times.ordered.map((e) => e.time).toList();
      for (var i = 1; i < ordered.length; i++) {
        expect(
          ordered[i].isAfter(ordered[i - 1]),
          isTrue,
          reason: '${times.ordered[i].prayer} بعد سابقه: $ordered',
        );
      }
      expect(times.asr.isAfter(times.dhuhr), isTrue);
      expect(times.asr.difference(times.dhuhr).inMinutes, 1);
    });
  });

  group('الاختبارات: جلسة مستحيلة البناء تُرفض صراحة', () {
    test('نقاط صفرية: سجلّها كان يضيع من التاريخ بعد الحفظ', () {
      expect(() => QuizSession([_question(points: 0)]), throwsArgumentError);
    });

    test('خيار مكرر أو فارغ يجعل الصواب ملتبسًا', () {
      expect(
        () => QuizSession([
          _question(options: const ['أ', 'أ']),
        ]),
        throwsArgumentError,
      );
      expect(
        () => QuizSession([
          _question(options: const ['أ', '  ']),
        ]),
        throwsArgumentError,
      );
      // السليم يمر كما كان.
      expect(QuizSession([_question()]).total, 1);
    });
  });

  group('التجويد: جلسة تمارين مستحيلة تُرفض لا تنهار في الإصدار', () {
    test('درس بلا تمارين', () {
      expect(() => TajweedQuizSession(_lesson(const [])), throwsArgumentError);
    });

    test('مؤشر صواب خارج الخيارات أو خيار مكرر/فارغ', () {
      expect(
        () => TajweedQuizSession(_lesson([_exercise(correctIndex: 5)])),
        throwsArgumentError,
      );
      expect(
        () => TajweedQuizSession(
          _lesson([
            _exercise(choices: const ['أ', 'أ']),
          ]),
        ),
        throwsArgumentError,
      );
      expect(
        () => TajweedQuizSession(
          _lesson([
            _exercise(choices: const ['أ', '']),
          ]),
        ),
        throwsArgumentError,
      );
      expect(TajweedQuizSession(_lesson([_exercise()])).total, 1);
    });
  });

  group('الأذكار: عدّاد فئة فارغة يرفض صراحة', () {
    test('لا StateError على items.first', () {
      expect(() => DhikrCounter(const []), throwsArgumentError);
      expect(
        () => DhikrCounter.restored(
          const [],
          const AdhkarCategoryProgress(index: 0, remaining: 1),
        ),
        throwsArgumentError,
      );
    });
  });

  group('مخازن الطبقة: إصدار مستقبلي معلن لا يُقرأ كالحالي', () {
    test('سجل التذكيرات الذكية', () {
      final v2 = SmartReminderLedger.decode(
        '{"v":2,"entries":{"review:2026-12-20":"2026-12-20T17:00:00"}}',
      );
      expect(v2.entries, isEmpty);
      // بلا حقل إصدار (بيانات أقدم) يبقى مقبولًا كما كان.
      final legacy = SmartReminderLedger.decode(
        '{"entries":{"review:2026-12-20":"2026-12-20T17:00:00"}}',
      );
      expect(legacy.entries, hasLength(1));
    });

    test('تاريخ سبب مستحيل لا يكتم تذكيرًا مشروعًا بسقف اليوم', () {
      final ledger = SmartReminderLedger.decode(
        '{"v":1,"entries":{'
        '"review:2026-02-31":"2026-12-20T08:00:00",'
        '"wirdBehind:2026-13-01":"2026-12-20T09:00:00",'
        '"review:2026-12-20":"2026-12-20T10:00:00"}}',
      );
      expect(ledger.entries.keys, ['review:2026-12-20']);
      expect(
        ledger.firedCountOn(DateTime(2026, 12, 20), DateTime(2026, 12, 20, 12)),
        1,
      );
    });

    test('إعدادات الإشعارات', () {
      final v2 = NotificationSettings.decode('{"v":2,"wirdHour":7}');
      expect(v2.wirdHour, NotificationSettings().wirdHour);
      // غياب الحقل (إصلاح متسامح لبيانات أقدم) باقٍ.
      expect(NotificationSettings.fromJson({'wirdHour': 7}).wirdHour, 7);
      expect(NotificationSettings.decode('{"v":1,"wirdHour":7}').wirdHour, 7);
    });

    test('خطة الورد', () {
      // خطة سليمة الشكل لكن بإصدار مستقبلي: تُرفض كلها بدل
      // قراءة شكل قد يعني عكس الحقول.
      Map<String, dynamic> planJson(int version) => {
        'v': version,
        'mode': 'durationDays',
        'value': 1,
        'startDate': '2026-12-20',
        'completedDays': 0,
        'days': [
          {
            'day': 1,
            'start': {'surah': 1, 'ayah': 1},
            'end': {'surah': 114, 'ayah': 6},
            'startPage': 1,
            'endPage': 604,
            'startGlobal': 0,
            'endGlobal': 6235,
          },
        ],
      };
      expect(WirdPlan.decode(jsonEncode(planJson(1))), isNotNull);
      expect(WirdPlan.decode(jsonEncode(planJson(2))), isNull);
    });
  });

  group('الزكاة: فواصل آلاف المسافة منتظمة فقط', () {
    test('تجميع سليم يمر، وغير المنتظم يُرفض لا يُخمَّن', () {
      expect(parseAmount('100 000'), 100000);
      expect(parseAmount('1 000 000.50'), 1000000.5);
      expect(parseAmount('100 000,5'), 100000.5);
      expect(parseAmount('١٠٠ ٠٠٠'), 100000);
      expect(parseAmount('100٬000'), 100000);
      expect(parseAmount('100_000'), 100000);
      expect(parseAmount('12 34'), isNull);
      expect(parseAmount('1_0'), isNull);
      expect(parseAmount('1234 567'), isNull);
      expect(parseAmount('100 00'), isNull);
      expect(parseAmount('1.5 0'), isNull);
      // وضع النقطة فاصل آلاف (إندونيسي) مع مسافة وكسر بفاصلة.
      expect(parseAmount('100 000,50', dotThousands: true), 100000.5);
      expect(parseAmount('12 34,50', dotThousands: true), isNull);
    });
  });
}
