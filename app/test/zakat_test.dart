import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/zakat.dart';
import 'package:muaalem_app/zakat_page.dart';

void main() {
  group('calculateZakat', () {
    test('below nisab: no zakat in this simple estimate', () {
      final result = calculateZakat(wealth: 5000, nisab: 10000);
      expect(result.reachesNisab, isFalse);
      expect(result.zakatDue, 0);
      expect(result.wealth, 5000);
      expect(result.nisab, 10000);
    });

    test('exactly at nisab: zakat is due at 2.5%', () {
      final result = calculateZakat(wealth: 10000, nisab: 10000);
      expect(result.reachesNisab, isTrue);
      expect(result.zakatDue, 250);
    });

    test('above nisab: 2.5% of the whole entered wealth', () {
      final result = calculateZakat(wealth: 100000, nisab: 10000);
      expect(result.reachesNisab, isTrue);
      expect(result.zakatDue, 2500);
    });

    test('zero wealth is valid and below any positive nisab', () {
      final result = calculateZakat(wealth: 0, nisab: 10000);
      expect(result.reachesNisab, isFalse);
      expect(result.zakatDue, 0);
    });

    test('negative wealth is rejected', () {
      expect(
        () => calculateZakat(wealth: -1, nisab: 10000),
        throwsArgumentError,
      );
    });

    test('zero or negative nisab is rejected', () {
      expect(() => calculateZakat(wealth: 1000, nisab: 0), throwsArgumentError);
      expect(
        () => calculateZakat(wealth: 1000, nisab: -500),
        throwsArgumentError,
      );
    });

    test('NaN and infinite inputs are rejected', () {
      expect(
        () => calculateZakat(wealth: double.nan, nisab: 10000),
        throwsArgumentError,
      );
      expect(
        () => calculateZakat(wealth: 1000, nisab: double.infinity),
        throwsArgumentError,
      );
    });
  });

  group('nisabFromGoldPrice (user-entered price only)', () {
    test('multiplies the entered gram price by adjustable grams', () {
      // أرقام اختبار اصطناعية فقط، ليست سعر ذهب حقيقيًا.
      expect(nisabFromGoldPrice(goldPricePerGram: 100), 8500);
      expect(nisabFromGoldPrice(goldPricePerGram: 100, grams: 50), 5000);
    });

    test('zero/negative price or grams are rejected', () {
      expect(
        () => nisabFromGoldPrice(goldPricePerGram: 0),
        throwsArgumentError,
      );
      expect(
        () => nisabFromGoldPrice(goldPricePerGram: -10),
        throwsArgumentError,
      );
      expect(
        () => nisabFromGoldPrice(goldPricePerGram: 100, grams: 0),
        throwsArgumentError,
      );
    });
  });

  group('parseAmount', () {
    test('parses plain, grouped, and decimal amounts', () {
      expect(parseAmount('100000'), 100000);
      expect(parseAmount('100,000'), 100000);
      expect(parseAmount('12.5'), 12.5);
      expect(parseAmount('12,5'), 12.5);
      expect(parseAmount('  2500  '), 2500);
    });

    test('parses Arabic-Indic digits and Arabic decimal separator', () {
      expect(parseAmount('١٠٠٠٠٠'), 100000);
      expect(parseAmount('١٢٫٥'), 12.5);
    });

    test('keeps a leading minus so validation can report it', () {
      expect(parseAmount('-500'), -500);
    });

    test('rejects empty and invalid text', () {
      expect(parseAmount(''), isNull);
      expect(parseAmount('   '), isNull);
      expect(parseAmount('abc'), isNull);
      expect(parseAmount('1,2,3'), isNull);
    });
  });

  group('formatAmount', () {
    test('groups thousands and trims useless decimals', () {
      expect(formatAmount(2500), '2,500');
      expect(formatAmount(1234567.5), '1,234,567.5');
      expect(formatAmount(0), '0');
      expect(formatAmount(85), '85');
    });
  });

  group('documented limits and inheritance stance', () {
    test('zakat limits state it is not a fatwa and name excluded wealth', () {
      final joined = zakatLimitations.join(' ');
      expect(joined, contains('ليس فتوى'));
      expect(joined, contains('عروض التجارة'));
      expect(joined, contains('الديون'));
      expect(joined, contains('عالم'));
    });

    test('inheritance lists document complexity and review needs', () {
      expect(inheritanceComplexity.join(' '), contains('الحجب'));
      expect(inheritanceComplexity.join(' '), contains('العول'));
      expect(inheritanceShariaReviewChecklist, isNotEmpty);
      expect(inheritanceTechnicalReviewChecklist, isNotEmpty);
      expect(
        inheritanceShariaReviewChecklist.join(' '),
        contains('مراجعة عالم'),
      );
      expect(inheritanceTechnicalReviewChecklist.join(' '), contains('كسور'));
    });
  });

  group('ZakatPage widget', () {
    Future<void> pumpPage(WidgetTester tester) async {
      // سطح طويل حتى تظهر كل البطاقات دون تمرير في الاختبار.
      tester.view.physicalSize = const Size(900, 4200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: ZakatPage()));
      await tester.pumpAndSettle();
    }

    Future<void> tapCalculate(WidgetTester tester) async {
      final button = find.byKey(const ValueKey('zakat-calculate-button'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('shows disclaimer and no inheritance calculator', (
      tester,
    ) async {
      await pumpPage(tester);
      // التنبيه المختصر ظاهر قبل أي طيّ.
      expect(find.textContaining('ليست فتوى'), findsWidgets);
      expect(find.textContaining('راجع عالمًا'), findsWidgets);
      // الحدود والميراث تفصيل مطوي يُفتح عند الطلب.
      for (final tile in find.byType(ExpansionTile).evaluate()) {
        await tester.tap(find.byWidget(tile.widget));
        await tester.pumpAndSettle();
      }

      final noCalculator = find.byKey(
        const ValueKey('inheritance-no-calculator'),
      );
      expect(noCalculator, findsOneWidget);
      expect(find.textContaining('لا توجد حاسبة ميراث'), findsWidgets);
      expect(find.textContaining('مراجعة شرعية'), findsWidgets);
      expect(find.textContaining('مراجعة تقنية'), findsWidgets);
    });

    testWidgets('above nisab shows the 2.5% estimate', (tester) async {
      await pumpPage(tester);
      await tester.enterText(
        find.byKey(const ValueKey('zakat-wealth-field')),
        '100000',
      );
      await tester.enterText(
        find.byKey(const ValueKey('zakat-nisab-field')),
        '10000',
      );
      await tapCalculate(tester);
      expect(find.byKey(const ValueKey('zakat-result')), findsOneWidget);
      expect(find.textContaining('بلغ مالك النصاب'), findsOneWidget);
      expect(find.textContaining('٢٬٥٠٠'), findsWidgets);
      // النصاب المضبوط ظاهر في النتيجة بأرقام الواجهة العربية.
      expect(find.textContaining('النصاب المضبوط: ١٠٬٠٠٠'), findsOneWidget);
    });

    testWidgets('below nisab and zero wealth show no zakat', (tester) async {
      await pumpPage(tester);
      await tester.enterText(
        find.byKey(const ValueKey('zakat-wealth-field')),
        '5000',
      );
      await tester.enterText(
        find.byKey(const ValueKey('zakat-nisab-field')),
        '10000',
      );
      await tapCalculate(tester);
      expect(find.textContaining('دون النصاب'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('zakat-wealth-field')),
        '0',
      );
      await tapCalculate(tester);
      expect(find.textContaining('دون النصاب'), findsOneWidget);
    });

    testWidgets('negative wealth shows a clear error, no result', (
      tester,
    ) async {
      await pumpPage(tester);
      await tester.enterText(
        find.byKey(const ValueKey('zakat-wealth-field')),
        '-500',
      );
      await tester.enterText(
        find.byKey(const ValueKey('zakat-nisab-field')),
        '10000',
      );
      await tapCalculate(tester);
      expect(find.byKey(const ValueKey('zakat-error')), findsOneWidget);
      expect(find.textContaining('لا يكون سالبًا'), findsOneWidget);
      expect(find.byKey(const ValueKey('zakat-result')), findsNothing);
    });

    testWidgets('gold-price mode derives nisab from entered price', (
      tester,
    ) async {
      await pumpPage(tester);
      await tester.enterText(
        find.byKey(const ValueKey('zakat-wealth-field')),
        '100000',
      );
      final goldSegment = find.text('بسعر الذهب');
      await tester.ensureVisible(goldSegment);
      await tester.pumpAndSettle();
      await tester.tap(goldSegment);
      await tester.pumpAndSettle();
      // سعر اصطناعي للاختبار فقط: 100 × 85 جرامًا = نصاب 8,500.
      await tester.enterText(
        find.byKey(const ValueKey('zakat-gold-price-field')),
        '100',
      );
      await tapCalculate(tester);
      expect(find.textContaining('بلغ مالك النصاب'), findsOneWidget);
      expect(find.textContaining('٢٬٥٠٠'), findsWidgets);
      // النصاب المشتق من سعر الجرام (100 × 85) ظاهر للمستخدم،
      // لا رقم خفي بُني عليه التقدير.
      expect(find.textContaining('النصاب المضبوط: ٨٬٥٠٠'), findsOneWidget);
    });

    testWidgets('Indonesian amounts: dot thousands in, dot grouping out', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 4200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: AppLanguageScope(language: AppLanguage.id, child: ZakatPage()),
        ),
      );
      await tester.pumpAndSettle();
      // «100.000» بالإندونيسية مئة ألف، لا مئة.
      await tester.enterText(
        find.byKey(const ValueKey('zakat-wealth-field')),
        '100.000',
      );
      await tester.enterText(
        find.byKey(const ValueKey('zakat-nisab-field')),
        '10.000',
      );
      await tapCalculate(tester);
      expect(find.byKey(const ValueKey('zakat-result')), findsOneWidget);
      expect(find.textContaining('2.500'), findsWidgets);
    });

    testWidgets('error follows a UI language switch while page stays alive', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 4200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Widget app(AppLanguage language) => MaterialApp(
        home: AppLanguageScope(language: language, child: const ZakatPage()),
      );
      await tester.pumpWidget(app(AppLanguage.ar));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('zakat-wealth-field')),
        '-500',
      );
      await tester.enterText(
        find.byKey(const ValueKey('zakat-nisab-field')),
        '10000',
      );
      await tapCalculate(tester);
      expect(find.textContaining('لا يكون سالبًا'), findsOneWidget);
      await tester.pumpWidget(app(AppLanguage.en));
      await tester.pumpAndSettle();
      expect(find.textContaining('لا يكون سالبًا'), findsNothing);
      expect(find.byKey(const ValueKey('zakat-error')), findsOneWidget);
    });
  });

  group('مراجعة حدود الزكاة', () {
    test('نصاب يفيض إلى ما لا نهاية يُرفض', () {
      expect(
        () => nisabFromGoldPrice(goldPricePerGram: 1e308, grams: 85),
        throwsArgumentError,
      );
    });

    test('parseAmount يرفض الترميز العلمي والإشارة الموجبة', () {
      expect(parseAmount('1e5'), isNull);
      expect(parseAmount('+500'), isNull);
      expect(parseAmount('Infinity'), isNull);
      expect(parseAmount('.5'), 0.5);
      expect(parseAmount('9' * 65), isNull);
    });

    test('parseAmount بوضع النقطة فاصل آلاف (إندونيسي) لا يصغّر المبلغ', () {
      expect(parseAmount('100.000', dotThousands: true), 100000);
      expect(parseAmount('1.500.000,50', dotThousands: true), 1500000.5);
      expect(parseAmount('12,5', dotThousands: true), 12.5);
      expect(parseAmount('100000', dotThousands: true), 100000);
      // مجموعة غير منتظمة تُرفض ولا تُخمَّن عشرية.
      expect(parseAmount('85.5', dotThousands: true), isNull);
      expect(parseAmount('1.00.000', dotThousands: true), isNull);
      // الوضع الافتراضي باقٍ كما هو للعربية/الإنجليزية.
      expect(parseAmount('100.000'), 100);
    });

    test('formatAmount عند 1e21 نظيف والسالب المقرّب لصفر بلا إشارة', () {
      expect(formatAmount(1e21), '1e+21');
      expect(formatAmount(-0.001), '0');
      expect(formatAmount(-2500), '-2,500');
    });
  });
}
