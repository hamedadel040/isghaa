import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/error_report.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tajweed.dart';

// نصوص آيات وهمية قصيرة للاختبار فقط (ليست نصًا قرآنيًا): الربط
// بالكلمات يُختبر على كلمات معلومة، والنص الحقيقي يأتي في التطبيق
// من بيانات المصحف المحلية.
QuranData fakeQuran() => QuranData.parse(
  jsonEncode({
    'surahs': [
      {
        'n': 1,
        'name': 'سورة اختبار',
        'tname': 'Test',
        'ename': 'Test',
        'type': 'Meccan',
        'order': 1,
        'verses': ['أولى ثانية ثالثة رابعة خامسة', 'سادسة سابعة ثامنة'],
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

RecitationErrorReport rawError({
  int ayah = 1,
  String type = 'nun_ikhfa',
  String severity = 'medium',
  String messageAr = 'شرح تجريبي من الباك إند.',
  int? wordIndex = 2,
  bool isFake = false,
  int? surah,
  int? wordIndexInRange,
  List<String> tajweedCodes = const [],
}) => RecitationErrorReport(
  ayah: ayah,
  type: type,
  severity: severity,
  messageAr: messageAr,
  messageEn: '',
  wordIndex: wordIndex,
  isFake: isFake,
  surah: surah,
  wordIndexInRange: wordIndexInRange,
  tajweedCodes: tajweedCodes,
);

TasmeeErrorReport buildReport(
  List<RecitationErrorReport> errors, {
  bool isFake = false,
  int? ayahStart,
  int? ayahEnd,
}) => TasmeeErrorReport.fromAnalysis(
  report: AnalysisReport(
    modelName: 'test',
    isFake: isFake,
    errors: errors,
    warnings: const [],
  ),
  surah: 1,
  quran: fakeQuran(),
  ayahStart: ayahStart,
  ayahEnd: ayahEnd,
);

Future<void> pumpReport(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
  await tester.pump();
}

void main() {
  group('نموذج التقرير الغني', () {
    test('يربط الخطأ بكلمته في الآية وبدرس كوده القائم', () {
      final report = buildReport([rawError(wordIndex: 2)]);

      expect(report.ayahs, hasLength(1));
      final ayah = report.ayahs.single;
      expect(ayah.words.map((w) => w.text), [
        'أولى',
        'ثانية',
        'ثالثة',
        'رابعة',
        'خامسة',
      ]);
      expect(ayah.words[2].hasError, isTrue);
      expect(ayah.words.where((w) => w.hasError), hasLength(1));

      final error = report.errors.single;
      expect(error.wordText, 'ثالثة');
      expect(error.locatedWordIndex, 2);
      expect(error.type, TajweedErrorType.nunIkhfa);
      expect(error.typeLabelAr, TajweedErrorType.nunIkhfa.labelAr);
      expect(error.lessonId, TajweedErrorType.nunIkhfa.lessonId);
      expect(error.locationAr, contains('ثالثة'));
      expect(report.cleanWordCount, 4);
      expect(report.summaryAr, contains('٤ كلمات بلا ملحوظات'));
    });

    test('فهرس كلمة خارج النطاق يبقى ملحوظة على الآية بلا كلمة خاطئة', () {
      final report = buildReport([rawError(wordIndex: 99)]);

      final error = report.errors.single;
      expect(error.wordText, isNull);
      expect(error.locatedWordIndex, isNull);
      expect(report.ayahs.single.words.any((w) => w.hasError), isFalse);
      expect(report.hasErrors, isTrue);
    });

    test('كود غير معروف: تسمية عامة وبلا درس مخترع', () {
      final report = buildReport([rawError(type: 'future_code', wordIndex: 0)]);

      final error = report.errors.single;
      expect(error.type, isNull);
      expect(error.lessonId, isNull);
      expect(error.typeLabelAr, 'ملحوظة في التلاوة');
    });

    test('كل كود معروف له درس موجود فعلًا في بيانات الدروس القائمة', () {
      final tajweed = TajweedData.parse(
        File(tajweedAssetPath).readAsStringSync(),
      );
      for (final type in TajweedErrorType.values) {
        final report = buildReport([rawError(type: type.code, wordIndex: 0)]);
        final error = report.errors.single;
        expect(error.lessonId, type.lessonId, reason: type.code);
        expect(
          tajweed.lessonById(error.lessonId!),
          isNotNull,
          reason: '${type.code} -> ${type.lessonId}',
        );
        expect(tajweed.lessonForErrorCode(type.code), isNotNull);
      }
    });

    test('حالة بلا أخطاء: ملخص إيجابي وكل الكلمات نظيفة', () {
      final report = buildReport(const [], ayahStart: 1, ayahEnd: 2);

      expect(report.hasErrors, isFalse);
      expect(report.errorCount, 0);
      expect(report.ayahs, hasLength(2));
      expect(report.cleanWordCount, report.totalWordCount);
      expect(report.summaryAr, contains('أحسنت'));
      expect(report.summaryAr, contains('لم يرصد التحليل ملحوظات'));
    });

    test('البيانات الوهمية موسومة تجريبية في البيانات نفسها', () {
      final demo = TasmeeErrorReport.demo(quran: fakeQuran(), ayah: 1);

      expect(demo.isDemo, isTrue);
      expect(demo.isExperimental, isTrue);
      expect(demo.experimentalLabelAr, contains('تجريبية'));
      expect(demo.experimentalLabelAr, contains('ليست تصحيحًا لتلاوتك'));
      expect(demo.errors, isNotEmpty);
      for (final error in demo.errors) {
        expect(error.isExperimental, isTrue);
        expect(error.explanationAr, contains('مثال تجريبي'));
        expect(error.lessonId, isNotNull);
      }
    });

    test('تقرير موديل وهمي من الباك إند يبقى موسومًا تجريبيًا', () {
      final report = buildReport([rawError(isFake: true)], isFake: true);

      expect(report.isExperimental, isTrue);
      expect(report.isDemo, isFalse);
      expect(report.experimentalLabelAr, contains('تجريبية'));
    });
  });

  group('عقد مواضع الكلمات الموسع', () {
    Map<String, dynamic> errorJson({
      Object? position,
      bool withPosition = true,
    }) => {
      'ayah': 1,
      'type': 'nun_ikhfa',
      'severity': 'medium',
      'message_ar': 'ملحوظة للمراجعة بهدوء.',
      'message_en': 'A note to review.',
      'word_index': 2,
      'is_fake': false,
      if (withPosition) 'position': position,
    };

    test('موضع v2 يُقرأ: سورة/آية/كلمة وفهرس داخل النطاق', () {
      final error = RecitationErrorReport.fromJson(
        errorJson(
          position: {
            'surah': 1,
            'ayah': 1,
            'word_index': 2,
            'word_index_in_range': 7,
          },
        ),
      );
      expect(error.surah, 1);
      expect(error.ayah, 1);
      expect(error.wordIndex, 2);
      expect(error.wordIndexInRange, 7);
      expect(error.hasWordPosition, isTrue);

      final report = buildReport([error]);
      final located = report.errors.single;
      expect(located.wordText, 'ثالثة');
      expect(located.hasHighlightedWord, isTrue);
      expect(located.wordIndexInRange, 7);
      expect(located.locationAr, contains('السورة ١'));
      expect(located.locationAr, contains('كلمة «ثالثة»'));
    });

    test('فئة tajweed العامة مع tajweed_codes تربط الدرس والحكم', () {
      // شكل الباك إند الحقيقي: type فئة مكتبة عامة، واسم الحكم في
      // الرسالة، وكود الدرس في tajweed_codes. بلا الكود كان التقرير
      // يعرض «ملحوظة في التلاوة» بلا درس أبدًا.
      final error = RecitationErrorReport.fromJson({
        ...errorJson(withPosition: false),
        'type': 'tajweed',
        'tajweed_codes': ['nun_ikhfa', 'nun_ikhfa', 'BAD CODE!', 7],
      });
      expect(error.tajweedCodes, ['nun_ikhfa']);
      expect(error.effectiveCode, 'nun_ikhfa');

      final report = buildReport([error]);
      final located = report.errors.single;
      expect(located.type, TajweedErrorType.nunIkhfa);
      expect(located.typeLabelAr, TajweedErrorType.nunIkhfa.labelAr);
      expect(located.lessonId, TajweedErrorType.nunIkhfa.lessonId);
      expect(report.groupsByType.single.code, 'nun_ikhfa');
    });

    test('غياب الموضع (باك إند v1) يعمل بالحقول المسطحة كما قبل', () {
      final error = RecitationErrorReport.fromJson(
        errorJson(withPosition: false),
      );
      expect(error.surah, isNull);
      expect(error.wordIndexInRange, isNull);
      expect(error.wordIndex, 2);

      final report = buildReport([error]);
      expect(report.errors.single.wordText, 'ثالثة');
      expect(report.errors.single.hasHighlightedWord, isTrue);
    });

    test('موضع null أو فاسد يرجع للقديم ولا يُبرز كلمة خاطئة', () {
      for (final bad in <Object?>[
        null,
        'position',
        {'surah': 999, 'ayah': 1, 'word_index': 0},
        {'surah': 1, 'ayah': -1, 'word_index': 0},
        {'surah': 1, 'ayah': 1, 'word_index': -2},
        {'surah': 1, 'ayah': 1, 'word_index': 'x'},
        {'surah': 1, 'ayah': 1, 'word_index': 0, 'word_index_in_range': -1},
      ]) {
        final error = RecitationErrorReport.fromJson(errorJson(position: bad));
        expect(error.surah, isNull, reason: '$bad');
        expect(error.wordIndex, 2, reason: '$bad');
      }
    });

    test('موضع بلا كلمة: ملحوظة على الآية بلا إبراز مخترع', () {
      final error = RecitationErrorReport.fromJson(
        errorJson(position: {'surah': 1, 'ayah': 1, 'word_index': null}),
      );
      expect(error.hasWordPosition, isFalse);
      final report = buildReport([error]);
      expect(report.errors.single.hasHighlightedWord, isFalse);
      expect(report.ayahs.single.words.any((w) => w.hasError), isFalse);
      expect(report.hasErrors, isTrue);
    });

    test('سورة مختلفة عن التسميع: تظهر بلا إبراز في نص خاطئ', () {
      final report = buildReport([
        rawError(surah: 2, ayah: 5, wordIndex: 0),
        rawError(wordIndex: 1),
      ]);
      expect(report.errorCount, 2);
      expect(report.unlocatedErrors, hasLength(1));
      final other = report.unlocatedErrors.single;
      expect(other.surah, 2);
      expect(other.hasHighlightedWord, isFalse);
      expect(other.locationAr, contains('السورة ٢'));
      // كلمة الآية المعروضة المبرزة هي ملحوظة السورة الصحيحة فقط.
      expect(
        report.ayahs.single.words.where((w) => w.hasError).single.text,
        'ثانية',
      );
    });

    test('التجميع حسب النوع بترتيب أول ظهور، والمجهول بمجموعته', () {
      final report = buildReport([
        rawError(type: 'madd_tabii', wordIndex: 0),
        rawError(type: 'nun_ikhfa', wordIndex: 1),
        rawError(type: 'madd_tabii', wordIndex: 2),
        rawError(type: 'future_code', wordIndex: 3),
      ]);
      final groups = report.groupsByType;
      expect(groups.map((g) => g.code), [
        'madd_tabii',
        'nun_ikhfa',
        'future_code',
      ]);
      expect(groups.map((g) => g.count), [2, 1, 1]);
      expect(groups.first.labelAr, TajweedErrorType.maddTabii.labelAr);
      expect(groups.first.lessonId, TajweedErrorType.maddTabii.lessonId);
      expect(groups.last.type, isNull);
      expect(groups.last.labelAr, 'ملحوظة في التلاوة');
    });

    test('نسخة العقد: غيابها v1 ووجودها يُقرأ', () {
      Map<String, dynamic> resultJson({bool withVersion = false}) => {
        'model_name': 'm',
        'is_fake': false,
        if (withVersion) 'contract_version': 2,
        'errors': const [],
        'warnings': const [],
      };
      expect(AnalysisReport.fromJson(resultJson()).contractVersion, 1);
      expect(
        AnalysisReport.fromJson(resultJson(withVersion: true)).contractVersion,
        2,
      );
    });
  });

  group('ويدجت التقرير', () {
    testWidgets('يعرض الآية مميزة كلمتها الخاطئة بتسطير مموّج لا لون فقط، '
        'وقائمة رحيمة بزر درس يستدعي callback', (tester) async {
      String? openedLesson;
      TajweedErrorType? openedType;
      await pumpReport(
        tester,
        ErrorReportView(
          report: buildReport([rawError(wordIndex: 2)]),
          onOpenLesson: (lessonId, type) {
            openedLesson = lessonId;
            openedType = type;
          },
        ),
      );

      // RTL صريح داخل الويدجت.
      final directionality = tester.widget<Directionality>(
        find
            .ancestor(
              of: find.byType(Card).first,
              matching: find.byType(Directionality),
            )
            .first,
      );
      expect(directionality.textDirection, TextDirection.rtl);

      // الكلمة الخاطئة مسطّرة مموّجًا وعريضة، لا ملوّنة فقط.
      final richTexts = tester.widgetList<Text>(
        find.byWidgetPredicate((w) => w is Text && w.textSpan != null),
      );
      final spans = [
        for (final text in richTexts)
          ...(text.textSpan! as TextSpan).children!.cast<TextSpan>(),
      ];
      final errorSpan = spans.singleWhere((s) => s.text == 'ثالثة');
      expect(errorSpan.style?.decoration, TextDecoration.underline);
      expect(errorSpan.style?.decorationStyle, TextDecorationStyle.wavy);
      expect(errorSpan.style?.fontWeight, FontWeight.w800);
      expect(errorSpan.semanticsLabel, contains('عليها ملحوظة'));
      final cleanSpan = spans.singleWhere((s) => s.text == 'أولى');
      expect(cleanSpan.style?.decoration, isNull);

      // نوع الخطأ وشرحه وموضعه وخطورتها ظاهرة.
      expect(find.text(TajweedErrorType.nunIkhfa.labelAr), findsWidgets);
      expect(find.text('شرح تجريبي من الباك إند.'), findsOneWidget);
      expect(find.textContaining('كلمة «ثالثة»'), findsOneWidget);
      expect(find.text('تحتاج انتباهًا'), findsOneWidget);
      expect(find.textContaining('المسطّرة بخط مموّج'), findsOneWidget);

      // زر الدرس يستدعي callback بمعرف الدرس القائم.
      final lessonButton = find.widgetWithText(
        FilledButton,
        'درس: ${TajweedErrorType.nunIkhfa.labelAr}',
      );
      expect(lessonButton, findsOneWidget);
      await tester.ensureVisible(lessonButton);
      await tester.tap(lessonButton);
      await tester.pump();
      expect(openedLesson, TajweedErrorType.nunIkhfa.lessonId);
      expect(openedType, TajweedErrorType.nunIkhfa);

      // تنبيه أن الذكاء الاصطناعي ليس بديل شيخ.
      expect(find.textContaining('ليس بديلًا عن شيخ متقن'), findsOneWidget);
      // تقرير حقيقي: لا وسم تجريبي.
      expect(find.text('تجريبي'), findsNothing);
    });

    testWidgets('مجمعة حسب النوع مع رسالة رحيمة بلا ادعاء دقة، '
        'وبلا موضع كلمة دعوة لمراجعة الآية كلها', (tester) async {
      await pumpReport(
        tester,
        ErrorReportView(
          report: buildReport([
            rawError(type: 'madd_tabii', wordIndex: 0, surah: 1),
            rawError(type: 'madd_tabii', wordIndex: 1, surah: 1),
            rawError(type: 'nun_ikhfa', wordIndex: null, surah: 1),
          ]),
        ),
      );

      // عنوانا مجموعتين بعدد ملحوظات كل منهما.
      expect(find.text(TajweedErrorType.maddTabii.labelAr), findsWidgets);
      expect(find.text('٢ ملحوظة للمراجعة'), findsOneWidget);
      expect(find.text('١ ملحوظة للمراجعة'), findsWidgets);
      // موضع كامل بالسورة والكلمة للملحوظة المحددة.
      expect(
        find.textContaining('السورة ١، الآية ١ — كلمة «أولى»'),
        findsOneWidget,
      );
      // رسالة رحيمة: قد تصيب وقد تخطئ، ليست حكمًا نهائيًا.
      expect(find.textContaining('قد تصيب وقد تخطئ'), findsOneWidget);
      expect(find.textContaining('ليست حكمًا نهائيًا'), findsOneWidget);
      // بلا كلمة محددة: لا إبراز مخترع.
      expect(
        find.textContaining('لم يحدد التحليل كلمة بعينها'),
        findsOneWidget,
      );
    });

    testWidgets('بلا أخطاء: حالة إيجابية بلا قائمة ملحوظات', (tester) async {
      await pumpReport(
        tester,
        ErrorReportView(
          report: buildReport(const [], ayahStart: 1, ayahEnd: 1),
        ),
      );

      expect(find.textContaining('أحسنت'), findsWidgets);
      expect(find.textContaining('لا ملحوظات في هذا التقرير'), findsOneWidget);
      expect(find.text('ملحوظات للمراجعة'), findsNothing);
      expect(find.textContaining('ليس بديلًا عن شيخ متقن'), findsOneWidget);
    });

    testWidgets('غياب التقرير الحقيقي يعرض بيانات وهمية موسومة تجريبية', (
      tester,
    ) async {
      await pumpReport(
        tester,
        ErrorReportView(quran: fakeQuran(), demoAyah: 1),
      );

      expect(find.text('بيانات تجريبية للمعاينة'), findsOneWidget);
      expect(find.text('تجريبي'), findsOneWidget);
      expect(find.textContaining('ليست تصحيحًا لتلاوتك'), findsOneWidget);
      expect(find.textContaining('مثال تجريبي'), findsWidgets);
      expect(find.textContaining('ليس بديلًا عن شيخ متقن'), findsOneWidget);
    });

    testWidgets('غياب التقرير والمصحف معًا: حالة انتظار بلا بيانات مخترعة', (
      tester,
    ) async {
      await pumpReport(tester, const ErrorReportView());

      expect(find.textContaining('لا يوجد تقرير تحليل بعد'), findsOneWidget);
      expect(find.textContaining('ليس بديلًا عن شيخ متقن'), findsOneWidget);
    });
  });

  group('مراجعة حدود التقرير', () {
    test('نطاق آيات ضخم يُحصر بآيات السورة ولا يعلّق', () {
      final report = buildReport(const [], ayahStart: 1, ayahEnd: 1000000);
      expect(report.ayahs, hasLength(2));
    });

    test('خطأ وهمي واحد يوسم التقرير كله تجريبيًا', () {
      final report = buildReport([rawError(isFake: true)]);
      expect(report.isExperimental, isTrue);
      expect(report.experimentalLabelAr, isNotNull);
    });

    test('خطورة بحروف كبيرة ومسافات تُفهم', () {
      expect(RecitationSeverity.parse(' HIGH '), RecitationSeverity.high);
    });

    test('شرح الخادم يُنقّى من محارف الاتجاه ويُسقف طوله', () {
      final report = buildReport([
        rawError(messageAr: 'شرح\u202Eخادع${'ط' * 2000}'),
      ]);
      final explanation = report.errors.single.explanationAr;
      expect(explanation, isNot(contains('\u202E')));
      expect(explanation.length, lessThanOrEqualTo(1001));
    });

    test('معاينة بموضع خارج المصحف ترجع للفاتحة', () {
      final report = TasmeeErrorReport.demo(
        quran: fakeQuran(),
        surah: 99,
        ayah: 99,
      );
      expect(report.surah, 1);
      expect(report.ayahs.single.ayah, 2);
      expect(report.isDemo, isTrue);
    });
  });
}
