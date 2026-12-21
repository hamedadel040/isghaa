// مراجعة متخصصين: أقسام المجمع (حديث/تفسير/تجويد/سيرة وأدعية
// عبر المعرفة/اختبارات) ومتابعة وصولية. بيانات تجريبية فقط —
// لا محتوى ديني من الذاكرة. اختبارات خفيفة تُشغَّل مجزأة.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/hadith_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/knowledge_page.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/quiz_page.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/tafsir_page.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/tajweed_page.dart';

TafsirData syntheticTafsir() => TafsirData.parse(
  jsonEncode({
    'source': {
      'title': 'عنوان تجريبي',
      'publisher': 'ناشر تجريبي',
      'source': 'SyntheticEnc',
      'key': 'synthetic_key',
      'version': '9.9',
      'url': 'https://example.invalid/synthetic_key',
      'attribution': 'عنوان تجريبي — SyntheticEnc — 9.9',
    },
    'surahs': [
      for (var n = 1; n <= 114; n++)
        {
          'n': n,
          'verses': [
            for (var v = 1; v <= hafsAyahCounts[n - 1]; v++)
              'تفسير تجريبي $n-$v',
          ],
        },
    ],
  }),
);

Future<SurahIndex> syntheticIndex() async => SurahIndex.parse(
  jsonEncode({
    'surahs': [
      for (var n = 1; n <= 114; n++)
        {
          'n': n,
          'name': 'اسم تجريبي $n',
          'tname': 'Synthetic $n',
          'ename': 'Synthetic $n',
          'type': 'Meccan',
          'order': n,
          'ayas': hafsAyahCounts[n - 1],
        },
    ],
  }),
);

HadithData syntheticHadith(int count) => HadithData(
  categories: [
    HadithCategory(
      id: 'a',
      title: 'مجموعة تجريبية',
      items: [
        for (var i = 1; i <= count; i++)
          Hadith(
            id: 'a-$i',
            number: i,
            text: 'نص تجريبي رقم $i فيه كلمة مميزة',
            categoryId: 'a',
            categoryTitle: 'مجموعة تجريبية',
          ),
      ],
    ),
  ],
  attribution: 'Synthetic attribution https://example.invalid/h',
  sourceName: 'Synthetic',
  sourceUrl: 'https://example.invalid/h',
  sourceLicense: 'Synthetic',
);

void main() {
  group('التفسير: تنقل ووصولية', () {
    testWidgets('منتقي السورة ينقل لسورة أخرى ويعيد الآية للأولى', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TafsirPage(
            surah: 1,
            ayah: 2,
            data: syntheticTafsir(),
            surahIndex: syntheticIndex,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('تفسير تجريبي 1-2'), findsOneWidget);
      // عدّاد موطّن الأرقام وبتسمية دلالية حية.
      expect(find.text('٢ / ٧'), findsOneWidget);
      expect(find.bySemanticsLabel('الآية ٢ من ٧'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tafsirSurahPicker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('٢ — اسم تجريبي 2').last);
      await tester.pumpAndSettle();
      expect(find.text('تفسير تجريبي 2-1'), findsOneWidget);
      expect(find.text('١ / ٢٨٦'), findsOneWidget);
    });

    testWidgets('أسهم السابق/التالي تنعكس مع اتجاه الواجهة', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AppLanguageScope(
            language: AppLanguage.en,
            child: TafsirPage(
              surah: 1,
              ayah: 1,
              data: syntheticTafsir(),
              surahIndex: syntheticIndex,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // إنجليزي LTR: السابق لليسار والتالي لليمين (كانا ثابتين RTL).
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
      expect(find.byIcon(Icons.arrow_forward), findsOneWidget);
      expect(find.text('1 / 7'), findsOneWidget);
    });
  });

  group('الحديث: بحث ووصولية', () {
    testWidgets('بحث بتسمية وزر مسح وعدّاد نتائج حي وقائمة كسولة', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: HadithPage(dataLoader: () async => syntheticHadith(60)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ListView), findsOneWidget);
      // كسولة: آخر بطاقة غير مبنية قبل التمرير.
      expect(find.textContaining('الحديث ٦٠'), findsNothing);

      await tester.enterText(find.byType(TextField), 'مميزة');
      await tester.pumpAndSettle();
      expect(find.byTooltip('مسح البحث'), findsOneWidget);
      expect(find.text('نتائج البحث: ٦٠'), findsOneWidget);
      final semantics = tester.getSemantics(find.text('نتائج البحث: ٦٠'));
      expect(semantics.flagsCollection.isLiveRegion, isTrue);

      await tester.tap(find.byTooltip('مسح البحث'));
      await tester.pumpAndSettle();
      expect(find.textContaining('نتائج البحث'), findsNothing);
    });

    testWidgets('لا نتائج: رسالة حية لقارئ الشاشة', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: HadithPage(dataLoader: () async => syntheticHadith(3)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'غيرموجودة');
      await tester.pumpAndSettle();
      final semantics = tester.getSemantics(
        find.text('لا نتائج مطابقة لبحثك.'),
      );
      expect(semantics.flagsCollection.isLiveRegion, isTrue);
    });
  });

  group('المعرفة: سيرة وأدعية ووصولية', () {
    testWidgets('عنوان المدخل عنوان دلالي وملاحظة عربية RTL', (tester) async {
      final item = KnowledgeItem(
        id: 'x-1',
        title: 'عنوان تجريبي',
        text: 'نص تجريبي',
        sectionId: 'duas',
        sectionTitle: 'قسم تجريبي',
        note: 'ملاحظة عربية تجريبية بالكامل بلا أي كلمات أجنبية هنا',
        reference: 'مرجع تجريبي',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: KnowledgeDetailPage(item: item, attribution: 'Synthetic'),
        ),
      );
      await tester.pumpAndSettle();
      final heading = tester.getSemantics(find.text('عنوان تجريبي'));
      expect(heading.flagsCollection.isHeader, isTrue);
      final noteDirection = Directionality.of(
        tester.element(find.textContaining('ملاحظة عربية')),
      );
      expect(noteDirection, TextDirection.rtl);
    });

    testWidgets('رقم المدخل في القسم بأرقام عربية', (tester) async {
      final section = KnowledgeSection(
        id: 'seera',
        title: 'قسم تجريبي',
        status: KnowledgeSectionStatus.available,
        attribution: 'Synthetic',
        items: [
          for (var i = 1; i <= 3; i++)
            KnowledgeItem(
              id: 'x-$i',
              title: 'مدخل تجريبي $i',
              text: 'نص تجريبي',
              sectionId: 'seera',
              sectionTitle: 'قسم تجريبي',
            ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(home: KnowledgeSectionPage(section: section)),
      );
      await tester.pumpAndSettle();
      expect(find.text('٣'), findsOneWidget);
      expect(find.text('3'), findsNothing);
    });
  });

  group('التجويد: وصولية', () {
    TajweedData syntheticData() => TajweedData(
      attribution: 'Synthetic attribution',
      lessons: [
        TajweedLesson(
          id: 'l1',
          level: TajweedLevel.beginner,
          title: 'درس تجريبي',
          summary: 'ملخص تجريبي',
          minutes: 5,
          errorTypes: const [TajweedErrorType.nunIzhar],
          sections: const [
            TajweedSection(
              title: 'قسم تجريبي',
              body: 'شرح تجريبي',
              examples: [
                TajweedExample(surah: 1, ayah: 1, focus: 'كلمة', note: ''),
              ],
            ),
          ],
          exercises: const [
            TajweedExercise(
              id: 'e1',
              kind: TajweedExerciseKind.identifyRule,
              question: 'سؤال تجريبي؟',
              surah: 1,
              ayah: 1,
              focus: 'كلمة',
              choices: ['خيار أول', 'خيار ثانٍ'],
              correctIndex: 0,
              explanation: 'شرح تجريبي',
              errorType: TajweedErrorType.nunIzhar,
            ),
          ],
        ),
      ],
    );

    QuranData syntheticQuran() => QuranData.parse(
      jsonEncode({
        'surahs': [
          {
            'n': 1,
            'name': 'سورة تجريبية',
            'tname': 'Synthetic',
            'ename': 'Synthetic',
            'type': 'Meccan',
            'order': 1,
            'verses': ['نص فيه كلمة مميزة للاختبار'],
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

    testWidgets('إكمال الدرس نص ظاهر وشيفرون باتجاه القراءة', (tester) async {
      // getSemantics/bySemanticsLabel يحتاجان شجرة دلالات مبنية.
      final handle = tester.ensureSemantics();
      final progress = TajweedProgress()..recordAttempt('l1', 1, 1);
      await tester.pumpWidget(
        MaterialApp(
          home: TajweedPage(
            data: syntheticData(),
            quran: syntheticQuran(),
            store: MemoryTajweedProgressStore(progress),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('مكتمل'), findsOneWidget);
      // عربي RTL: شيفرون التقدم لليسار.
      expect(find.byIcon(Icons.chevron_right), findsWidgets);
      expect(find.byIcon(Icons.arrow_forward_ios), findsNothing);
      final bar = tester.getSemantics(
        find.bySemanticsLabel('تقدم دروس التجويد'),
      );
      expect(bar.value, contains('٪'));
      handle.dispose();
    });

    testWidgets('موضع الحكم مسمّى نصيًا واختيار التمرين معلن بعد الإجابة', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: TajweedPage(
            data: syntheticData(),
            quran: syntheticQuran(),
            store: MemoryTajweedProgressStore(),
            initialLessonId: 'l1',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('موضع الحكم: كلمة'), findsOneWidget);
      await tester.tap(find.textContaining('ابدأ التمارين'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('خيار ثانٍ'));
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('خيار أول — الإجابة الصحيحة'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('خيار ثانٍ — إجابتك'), findsOneWidget);
      final feedback = tester.getSemantics(
        find.textContaining('إجابة غير صحيحة'),
      );
      expect(feedback.flagsCollection.isLiveRegion, isTrue);
      handle.dispose();
    });
  });

  group('خط كبير 200% بلا فيض', () {
    Future<void> pumpScaled(WidgetTester tester, Widget home) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: home,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    testWidgets('تفسير وحديث ومعرفة عند 320dp و200%', (tester) async {
      await pumpScaled(
        tester,
        TafsirPage(
          surah: 1,
          ayah: 1,
          data: syntheticTafsir(),
          surahIndex: syntheticIndex,
        ),
      );
      await pumpScaled(
        tester,
        HadithPage(dataLoader: () async => syntheticHadith(5)),
      );
      await pumpScaled(
        tester,
        KnowledgeDetailPage(
          item: KnowledgeItem(
            id: 'x-1',
            title: 'عنوان تجريبي طويل نسبيًا للاختبار',
            text: 'نص تجريبي',
            sectionId: 'seera',
            sectionTitle: 'قسم تجريبي',
            reference: 'مرجع تجريبي طويل نسبيًا للاختبار عند خط كبير',
          ),
          attribution: 'Synthetic attribution',
        ),
      );
    });
  });

  group('الاختبارات: وصولية', () {
    testWidgets('عناوين إعداد دلالية وخيار معلن بعد الإجابة وتغذية حية', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final quran = QuranData.parse(
        jsonEncode({
          'surahs': [
            for (var n = 1; n <= 8; n++)
              {
                'n': n,
                'name': 'سورة تجريبية $n',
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
      const adhkar = AdhkarData(
        categories: [
          AdhkarCategory(
            id: 'synthetic',
            title: 'قسم تجريبي',
            items: [
              Dhikr(id: 'd1', text: 'نص تجريبي أول كامل هنا', repeat: 3),
              Dhikr(id: 'd2', text: 'نص تجريبي ثانٍ كامل هنا', repeat: 7),
              Dhikr(id: 'd3', text: 'نص تجريبي ثالث كامل هنا', repeat: 10),
              Dhikr(id: 'd4', text: 'نص تجريبي رابع كامل هنا', repeat: 33),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: QuizPage(
            store: MemoryQuizScoreStore(),
            quranLoader: () async => quran,
            adhkarLoader: () async => adhkar,
            // بلا حقنهما تُقرأ الأصول الحقيقية داخل منطقة الزمن
            // الوهمي فلا يكتمل التحميل ويعلّق pumpAndSettle.
            hadithLoader: () async => syntheticHadith(8),
            tafsirLoader: () async => syntheticTafsir(),
            seedFactory: () => 7,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final heading = tester.getSemantics(find.text('المستوى'));
      expect(heading.flagsCollection.isHeader, isTrue);
      // رقائق عدد الأسئلة بأرقام عربية.
      expect(find.text('١٠'), findsOneWidget);

      await tester.tap(find.byKey(const Key('quiz-start')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quiz-option-0')), findsOneWidget);
      await tester.tap(find.byKey(const Key('quiz-option-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quiz-feedback')), findsOneWidget);
      // الصواب/الاختيار معلنان نصيًا لا أيقونة ولونًا فقط.
      expect(find.bySemanticsLabel(RegExp('الإجابة الصحيحة')), findsWidgets);
      expect(find.bySemanticsLabel(RegExp('إجابتك')), findsWidgets);
      handle.dispose();
    });
  });
}
