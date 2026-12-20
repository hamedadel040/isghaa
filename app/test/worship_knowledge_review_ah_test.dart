// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة طبقة العبادة/المعرفة/المجمع (ah): إصدار مستقبلي لمخزن
/// الموقع، اقتطاع تسمية بلا كسر سوروجيت، تواريخ مستحيلة في سجل
/// الاختبارات والسجل الذكي، فشل حفظ الورد/التجويد/تصحيح الرؤية
/// يُعلن ولا يصعد ولا يضاعف إحصاء، وأرقام تكرار الأذكار بلغة
/// الواجهة.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hijri_page.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/tajweed_page.dart';
import 'package:muaalem_app/wird.dart';

class _ThrowingTajweedStore implements TajweedProgressStore {
  @override
  Future<TajweedProgress> load() async => TajweedProgress();

  @override
  Future<void> save(TajweedProgress progress) async =>
      throw StateError('disk full');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('مخزن الموقع', () {
    Map<String, dynamic> manualJson() => {
      'latitude': 30.0,
      'longitude': 31.0,
      'source': 'manual',
      'labelArabic': 'مكان',
    };

    test('إصدار مستقبلي معلن يُرفض وغياب الحقل وحده متسامح', () {
      expect(LocationChoice.fromJson({...manualJson(), 'v': 2}), isNull);
      expect(LocationChoice.fromJson({...manualJson(), 'v': '1'}), isNull);
      expect(LocationChoice.fromJson({...manualJson(), 'v': 1}), isNotNull);
      expect(LocationChoice.fromJson(manualJson()), isNotNull);
    });

    test('اقتطاع التسمية لا يكسر زوج سوروجيت عند الحد', () {
      final label = '${'أ' * 79}😀زائد';
      final choice = LocationChoice.fromJson({
        ...manualJson(),
        'labelArabic': label,
      });
      expect(choice, isNotNull);
      expect(choice!.labelArabic.length, 79);
      expect(choice.labelArabic, 'أ' * 79);
    });
  });

  group('تواريخ مستحيلة لا تُطبَّع', () {
    Map<String, dynamic> recordJson(String finishedAt) => {
      'finishedAt': finishedAt,
      'difficulty': 'easy',
      'questionCount': 10,
      'correctCount': 5,
      'score': 50,
      'maxScore': 100,
    };

    test('سجل اختبار بتاريخ/ساعة مستحيلة يُرفض والسليم يبقى', () {
      expect(
        QuizResultRecord.fromJson(recordJson('2026-02-31T10:00:00.000')),
        isNull,
      );
      expect(
        QuizResultRecord.fromJson(recordJson('2026-01-01T25:00:00.000')),
        isNull,
      );
      expect(
        QuizResultRecord.fromJson(recordJson('2026-01-01T10:00:00.000')),
        isNotNull,
      );
      expect(QuizResultRecord.fromJson(recordJson('ليس تاريخًا')), isNull);
    });

    test('قيمة تسليم مستحيلة في السجل الذكي تُسقط وحدها', () {
      final ledger = SmartReminderLedger.decode(
        '{"v":1,"entries":{'
        '"review:2026-02-28":"2026-02-31T10:00:00.000",'
        '"wirdBehind:2026-02-28":"2026-02-28T17:00:00.000"}}',
      );
      expect(ledger.entries.keys, ['wirdBehind:2026-02-28']);
    });
  });

  testWidgets('تصحيح رؤية لم يُحفظ يتراجع ولا يختلف عن القرص', (tester) async {
    const channel = MethodChannel('plugins.flutter.io/shared_preferences');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getAll' => <String, Object>{},
        'setInt' => false,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      MaterialApp(home: HijriPage(today: DateTime(2026, 12, 20))),
    );
    await tester.pump();
    final plusChip = find.widgetWithText(ChoiceChip, '+١');
    expect(plusChip, findsOneWidget);
    await tester.tap(plusChip);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final chip = tester.widget<ChoiceChip>(plusChip);
    expect(chip.selected, isFalse);
    expect(find.textContaining('تعذّر الحفظ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('أرقام تكرار الأذكار بأرقام لغة الواجهة', (tester) async {
    final data = AdhkarData(
      categories: [
        AdhkarCategory(
          id: 'morning',
          title: 'أذكار الصباح',
          items: [Dhikr(id: 'd1', text: 'ذكر تجريبي', repeat: 33)],
        ),
      ],
      attribution: 'مصدر تجريبي',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AdhkarView(data: data, store: MemoryAdhkarProgressStore()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('×٣٣'), findsOneWidget);
    expect(find.text('×33'), findsNothing);
  });

  testWidgets('فشل حفظ الورد يُعلن ولا يُسجَّل إحصاء الإنجاز', (tester) async {
    final quran = QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    final index = WirdMushafIndex.fromData(quran);
    final plan = WirdPlan.byDuration(
      index: index,
      days: 30,
      startDate: DateTime(2026, 12, 20),
    );
    var statsRecorded = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WirdPage(
              data: quran,
              plan: plan,
              today: DateTime(2026, 12, 20),
              onPlanChanged: (_) async => throw StateError('disk full'),
              onCompleteToday: (_) async => statsRecorded = true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('أنجزت ورد اليوم'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(statsRecorded, isFalse);
    expect(find.textContaining('تعذّر الحفظ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('فشل حفظ تقدم التجويد يُعلن ولا يصعد خطأً', (tester) async {
    final quran = QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    final lesson = TajweedLesson(
      id: 'lesson-1',
      level: TajweedLevel.beginner,
      title: 'درس تجريبي',
      summary: 'ملخص',
      minutes: 1,
      errorTypes: const [TajweedErrorType.nunIzhar],
      sections: const [TajweedSection(title: 'قسم', body: 'شرح', examples: [])],
      exercises: const [
        TajweedExercise(
          id: 'ex-1',
          kind: TajweedExerciseKind.identifyRule,
          question: 'سؤال تجريبي؟',
          surah: 112,
          ayah: 1,
          focus: '',
          choices: ['خيار أول', 'خيار ثانٍ'],
          correctIndex: 0,
          explanation: 'شرح الإجابة',
          errorType: TajweedErrorType.nunIzhar,
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TajweedPage(
          data: TajweedData(lessons: [lesson], attribution: 'إسناد تجريبي'),
          quran: quran,
          store: _ThrowingTajweedStore(),
          initialLessonId: 'lesson-1',
        ),
      ),
    );
    await tester.pump();
    final start = find.textContaining('ابدأ التمارين');
    await tester.scrollUntilVisible(start, 200);
    await tester.tap(start);
    await tester.pump();
    final choice = find.text('خيار أول');
    await tester.scrollUntilVisible(choice, 200);
    await tester.tap(choice);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('تعذّر الحفظ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
