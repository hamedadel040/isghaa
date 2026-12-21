import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hijri.dart';
import 'package:muaalem_app/hijri_page.dart';

// قيم مرجعية موثقة الاتجاه (لا مولّدة من الكود نفسه):
// - المبدأ: 1 محرم 1هـ = JDN 1948440 = 19 يوليو 622م ميلاديًا استباقيًا
//   (OEIS A350539).
// - 1 رمضان 1445 = الاثنين 11 مارس 2024 و1 شوال 1445 = 10 أبريل 2024:
//   قرار المحكمة العليا السعودية وإعلانات أم القرى لذلك العام، ويوافقها
//   الحسابي المدني في هذين الشهرين.
// - 1 محرم 1446 حسابيًا JDN 2460500 = 8 يوليو 2024 (المثال المحسوب في
//   توثيق الصيغة)، بينما أم القرى 7 يوليو: شاهد فرق اليوم المحتمل.
// - 22 رجب 1448 حسابيًا = 1 يناير 2027، و1 رمضان 1448 حسابيًا =
//   8 فبراير 2027 (أمثلة منشورة للتقويم الحسابي المدني).
void main() {
  group('تحويل موثق الاتجاهين', () {
    test('المبدأ: 1 محرم 1هـ ↔ 19 يوليو 622م وJDN 1948440', () {
      expect(hijriToJdn(const HijriDate(1, 1, 1)), 1948440);
      expect(hijriFromJdn(1948440), const HijriDate(1, 1, 1));
      expect(const HijriDate(1, 1, 1).toGregorian(), DateTime.utc(622, 7, 19));
      expect(
        hijriFromGregorian(DateTime(622, 7, 19)),
        const HijriDate(1, 1, 1),
      );
    });

    test('رمضان وعيد الفطر 1445 كما أُعلنا رسميًا', () {
      expect(
        hijriFromGregorian(DateTime(2024, 3, 11)),
        const HijriDate(1445, 9, 1),
      );
      expect(
        const HijriDate(1445, 9, 1).toGregorian(),
        DateTime.utc(2024, 3, 11),
      );
      expect(
        hijriFromGregorian(DateTime(2024, 4, 10)),
        const HijriDate(1445, 10, 1),
      );
      expect(
        const HijriDate(1445, 10, 1).toGregorian(),
        DateTime.utc(2024, 4, 10),
      );
    });

    test('1 محرم 1446 حسابيًا 8 يوليو 2024 (يفرق يومًا عن أم القرى)', () {
      expect(hijriToJdn(const HijriDate(1446, 1, 1)), 2460500);
      expect(
        const HijriDate(1446, 1, 1).toGregorian(),
        DateTime.utc(2024, 7, 8),
      );
      expect(
        hijriFromGregorian(DateTime(2024, 7, 8)),
        const HijriDate(1446, 1, 1),
      );
      // 7 يوليو (أم القرى) هو 30 ذي الحجة 1445 حسابيًا لأنها كبيسة.
      expect(
        hijriFromGregorian(DateTime(2024, 7, 7)),
        const HijriDate(1445, 12, 30),
      );
    });

    test('أمثلة حسابية منشورة: 1448هـ', () {
      expect(
        hijriFromGregorian(DateTime(2027, 1, 1)),
        const HijriDate(1448, 7, 22),
      );
      expect(
        const HijriDate(1448, 7, 22).toGregorian(),
        DateTime.utc(2027, 1, 1),
      );
      expect(
        const HijriDate(1448, 9, 1).toGregorian(),
        DateTime.utc(2027, 2, 8),
      );
      expect(
        hijriFromGregorian(DateTime(2027, 2, 8)),
        const HijriDate(1448, 9, 1),
      );
    });

    test('مرساة JDN: 2000-01-01 = 2451545', () {
      expect(gregorianToJdn(2000, 1, 1), 2451545);
      expect(gregorianFromJdn(2451545), DateTime.utc(2000, 1, 1));
    });

    test('ذهاب وعودة بلا فقد على ثلاث سنوات ميلادية كاملة', () {
      var day = DateTime.utc(2024, 1, 1);
      final end = DateTime.utc(2027, 1, 1);
      while (day.isBefore(end)) {
        final hijri = hijriFromGregorian(day);
        expect(hijri.toGregorian(), day, reason: '$day ↔ $hijri');
        day = day.add(const Duration(days: 1));
      }
    });

    test('ذهاب وعودة هجري على عيّنة من قرن هجري', () {
      for (var year = 1400; year <= 1500; year += 7) {
        for (var month = 1; month <= 12; month++) {
          for (final day in [1, 15, hijriDaysInMonth(year, month)]) {
            final hijri = HijriDate(year, month, day);
            expect(hijriFromGregorian(hijri.toGregorian()), hijri);
          }
        }
      }
    });
  });

  group('حدود الشهور والسنوات', () {
    test('أطوال الشهور تتناوب 30/29 ورمضان 30 حسابيًا دائمًا', () {
      for (var month = 1; month <= 11; month++) {
        expect(hijriDaysInMonth(1446, month), month.isOdd ? 30 : 29);
      }
      expect(hijriDaysInMonth(1446, 9), 30);
      expect(hijriDaysInMonth(1447, 9), 30);
    });

    test('آخر صفر 29 يليه 1 ربيع الأول، وآخر محرم 30 يليه 1 صفر', () {
      expect(
        const HijriDate(1446, 2, 29).addDays(1),
        const HijriDate(1446, 3, 1),
      );
      expect(
        const HijriDate(1446, 1, 30).addDays(1),
        const HijriDate(1446, 2, 1),
      );
      expect(
        const HijriDate(1446, 3, 1).addDays(-1),
        const HijriDate(1446, 2, 29),
      );
    });

    test('30 رمضان حسابيًا يليه 1 شوال (عيد الفطر)', () {
      expect(
        const HijriDate(1448, 9, 30).addDays(1),
        const HijriDate(1448, 10, 1),
      );
      expect(
        const HijriDate(1448, 9, 30).toGregorian(),
        DateTime.utc(2027, 3, 9),
      );
    });

    test('ذو الحجة 30 في الكبيسة فقط، وحدّ السنة سليم', () {
      // 1445 كبيسة و1446 ليست كبيسة في الدورة الحسابية.
      expect(isHijriLeapYear(1445), isTrue);
      expect(isHijriLeapYear(1446), isFalse);
      expect(hijriDaysInMonth(1445, 12), 30);
      expect(hijriDaysInMonth(1446, 12), 29);
      expect(
        const HijriDate(1445, 12, 30).addDays(1),
        const HijriDate(1446, 1, 1),
      );
      expect(
        const HijriDate(1446, 12, 29).addDays(1),
        const HijriDate(1447, 1, 1),
      );
      expect(isValidHijriDate(1446, 12, 30), isFalse);
      expect(
        () => const HijriDate(1446, 12, 30).toGregorian(),
        throwsArgumentError,
      );
    });

    test('مواضع الكبس في دورة الثلاثين ومجموعها 10631 يومًا', () {
      final leaps = [
        for (var y = 1; y <= 30; y++)
          if (isHijriLeapYear(y)) y,
      ];
      expect(leaps, [2, 5, 7, 10, 13, 16, 18, 21, 24, 26, 29]);
      var total = 0;
      for (var y = 1441; y <= 1470; y++) {
        total += hijriDaysInYear(y);
      }
      expect(total, 10631);
    });

    test('تواريخ غير صالحة تُرفض في الاتجاهين', () {
      expect(() => HijriDate.validated(1448, 13, 1), throwsArgumentError);
      expect(() => HijriDate.validated(1448, 2, 30), throwsArgumentError);
      expect(() => HijriDate.validated(0, 1, 1), throwsArgumentError);
      expect(() => gregorianToJdn(2024, 2, 30), throwsArgumentError);
      expect(() => gregorianToJdn(2023, 2, 29), throwsArgumentError);
      expect(gregorianToJdn(2024, 2, 29), gregorianToJdn(2024, 2, 28) + 1);
      expect(
        () => hijriFromGregorian(DateTime(622, 7, 18)),
        throwsArgumentError,
      );
    });

    test('تصحيح الرؤية ±يوم متعاكس الاتجاهين بلا كسر', () {
      final date = DateTime(2024, 3, 11);
      expect(
        hijriFromGregorian(date, offsetDays: -1),
        const HijriDate(1445, 8, 29),
      );
      expect(
        hijriFromGregorian(date, offsetDays: 1),
        const HijriDate(1445, 9, 2),
      );
      // إن بدأ رمضان محليًا بعد الحساب بيوم صار 1 رمضان عندك 12 مارس.
      expect(
        const HijriDate(1445, 9, 1).toGregorian(offsetDays: -1),
        DateTime.utc(2024, 3, 12),
      );
      expect(
        hijriFromGregorian(
          const HijriDate(1445, 9, 1).toGregorian(offsetDays: -1),
          offsetDays: -1,
        ),
        const HijriDate(1445, 9, 1),
      );
    });
  });

  group('المناسبات والعد التنازلي', () {
    test('مناسبة اليوم تُحسب بصفر وتتصدر القائمة', () {
      final next = nextOccasion(DateTime(2024, 3, 11));
      expect(next.occasion.name, 'بداية رمضان');
      expect(next.daysUntil, 0);
      expect(
        occasionsOn(const HijriDate(1445, 9, 1)).single.name,
        'بداية رمضان',
      );
    });

    test('القادمة بعد رمضان: تحري ليلة القدر ثم عيد الفطر', () {
      final upcoming = upcomingOccasions(DateTime(2024, 3, 12), count: 2);
      expect(upcoming[0].occasion.name, 'تحري ليلة القدر');
      expect(upcoming[0].daysUntil, 25);
      expect(upcoming[1].occasion.name, 'عيد الفطر');
      expect(upcoming[1].daysUntil, 29);
      expect(upcoming[1].gregorianDate, DateTime.utc(2024, 4, 10));
    });

    test('العبور لحدّ السنة: بعد عيد الأضحى تأتي رأس السنة', () {
      // 11 ذي الحجة 1448 حسابيًا.
      final from = const HijriDate(1448, 12, 11).toGregorian();
      final next = nextOccasion(from);
      expect(next.occasion.name, 'رأس السنة الهجرية');
      expect(next.hijriDate, const HijriDate(1449, 1, 1));
      // ذو الحجة 1448 تسعة وعشرون حسابيًا: 18 يومًا متبقية + 1.
      expect(next.daysUntil, 19);
    });

    test('قائمة المناسبات مرتبة هجريًا وتواريخها صالحة كل عام', () {
      for (var i = 1; i < islamicOccasions.length; i++) {
        final a = islamicOccasions[i - 1];
        final b = islamicOccasions[i];
        expect(
          a.month < b.month || (a.month == b.month && a.day < b.day),
          isTrue,
        );
      }
      for (final occasion in islamicOccasions) {
        expect(
          isValidHijriDate(1446, occasion.month, occasion.day),
          isTrue,
          reason: occasion.name,
        );
      }
    });

    test('عدّ رمضان من 18 ديسمبر 2026: 52 يومًا حتى 8 فبراير 2027', () {
      final countdown = ramadanCountdown(DateTime(2026, 12, 18));
      expect(countdown.isRamadan, isFalse);
      expect(countdown.hijriYear, 1448);
      expect(countdown.daysUntilStart, 52);
      expect(countdown.startGregorian, DateTime.utc(2027, 2, 8));
      expect(countdownLabelArabic(52), 'بعد ٥٢ يومًا');
    });

    test('قبل رمضان بيوم، وأول يوم، وآخر يوم، وبعد العيد', () {
      final before = ramadanCountdown(DateTime(2027, 2, 7));
      expect(before.daysUntilStart, 1);
      expect(countdownLabelArabic(before.daysUntilStart), 'غدًا');

      final first = ramadanCountdown(DateTime(2027, 2, 8));
      expect(first.isRamadan, isTrue);
      expect(first.dayOfRamadan, 1);
      expect(first.daysRemainingIncludingToday, 30);
      expect(first.daysUntilStart, 0);

      final last = ramadanCountdown(DateTime(2027, 3, 9));
      expect(last.isRamadan, isTrue);
      expect(last.dayOfRamadan, 30);
      expect(last.daysRemainingIncludingToday, 1);

      final afterEid = ramadanCountdown(DateTime(2027, 3, 10));
      expect(afterEid.isRamadan, isFalse);
      expect(afterEid.hijriYear, 1449);
      expect(afterEid.startGregorian, DateTime.utc(2028, 1, 28));
      expect(afterEid.daysUntilStart, 324);
    });

    test('صياغة العدّ عربيًا', () {
      expect(countdownLabelArabic(0), 'اليوم');
      expect(countdownLabelArabic(1), 'غدًا');
      expect(countdownLabelArabic(2), 'بعد يومين');
      expect(countdownLabelArabic(5), 'بعد ٥ أيام');
      expect(countdownLabelArabic(10), 'بعد ١٠ أيام');
      expect(countdownLabelArabic(11), 'بعد ١١ يومًا');
    });
  });

  group('ورد رمضان', () {
    test('ختمة على 30 يومًا: 604 صفحات، 20 أو 21 صفحة لليوم، بلا فجوات', () {
      final plan = RamadanWirdPlan.suggest(days: 30, khatmas: 1);
      expect(plan.entries.length, 30);
      expect(plan.totalPages, 604);
      expect(plan.minPagesPerDay, 20);
      expect(plan.maxPagesPerDay, 21);
      expect(plan.averageJuzPerDay, 1);
      var sum = 0;
      for (var i = 0; i < plan.entries.length; i++) {
        final day = plan.entries[i];
        sum += day.pages;
        expect(day.endPage - day.startPage + 1, day.pages);
        if (i > 0) {
          expect(day.startPage, plan.entries[i - 1].endPage + 1);
        }
      }
      expect(sum, 604);
      expect(plan.entries.first.startPage, 1);
      expect(plan.entries.last.endPage, 604);
    });

    test('ختمة على 29 يومًا إن ثبت الشهر تسعة وعشرين', () {
      final plan = RamadanWirdPlan.suggest(days: 29);
      expect(plan.entries.length, 29);
      expect(plan.entries.fold<int>(0, (s, d) => s + d.pages), 604);
      expect(plan.entries.last.endPage, 604);
      expect(plan.maxPagesPerDay, 21);
    });

    test('ختمتان: الصفحات تتجدد ورقم الختمة يظهر', () {
      final plan = RamadanWirdPlan.suggest(days: 30, khatmas: 2);
      expect(plan.totalPages, 1208);
      expect(plan.entries.fold<int>(0, (s, d) => s + d.pages), 1208);
      expect(plan.entries.first.startKhatma, 1);
      expect(plan.entries.last.endKhatma, 2);
      expect(plan.entries.last.endPage, 604);
      expect(plan.averageJuzPerDay, 2);
    });

    test('التوزيع على الصلوات الخمس يجمع صفحات اليوم', () {
      expect(splitPagesPerPrayer(20), [4, 4, 4, 4, 4]);
      expect(splitPagesPerPrayer(21), [5, 4, 4, 4, 4]);
      final plan = RamadanWirdPlan.suggest(days: 30);
      for (final day in plan.entries) {
        expect(day.pagesPerPrayer.fold<int>(0, (a, b) => a + b), day.pages);
      }
    });

    test('الاقتراح أثناء رمضان يوزّع على المتبقي شاملًا اليوم', () {
      // 16 رمضان 1448 حسابيًا: المتبقي 15 يومًا.
      final plan = RamadanWirdPlan.forDate(DateTime(2027, 2, 23));
      expect(plan.days, 15);
      expect(plan.entries.fold<int>(0, (s, d) => s + d.pages), 604);
      final before = RamadanWirdPlan.forDate(
        DateTime(2026, 12, 18),
        daysIfBefore: 29,
      );
      expect(before.days, 29);
    });

    test('مدخلات ورد غير صالحة تُرفض', () {
      expect(() => RamadanWirdPlan.suggest(days: 0), throwsArgumentError);
      expect(() => RamadanWirdPlan.suggest(days: 31), throwsArgumentError);
      expect(() => RamadanWirdPlan.suggest(khatmas: 0), throwsArgumentError);
    });
  });

  group('الواجهة', () {
    testWidgets('البطاقة تعرض اليوم والمناسبة وعدّ رمضان والتنبيه', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: HijriCard(today: DateTime(2026, 12, 18))),
        ),
      );
      expect(find.text('٨ رجب ١٤٤٨ هـ'), findsOneWidget);
      // التاريخ الميلادي العربي بأرقام مشرقية كالهجري، لا غربية.
      expect(find.text('الجمعة ١٨ ديسمبر ٢٠٢٦ م'), findsOneWidget);
      expect(find.textContaining('الإسراء والمعراج'), findsOneWidget);
      expect(find.textContaining('رمضان ١٤٤٨ هـ بعد ٥٢ يومًا'), findsOneWidget);
      expect(find.textContaining('قد يفرق يومًا عن أم القرى'), findsOneWidget);
    });

    testWidgets('الصفحة تعرض التاريخ والورد والتنبيه، والتصحيح يعمل', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(home: HijriPage(today: DateTime(2026, 12, 18))),
      );
      expect(find.text('التقويم الهجري'), findsOneWidget);
      expect(find.text('٨ رجب ١٤٤٨ هـ'), findsOneWidget);

      // تصحيح الرؤية إعداد أسفل الصفحة بعد المناسبات والورد.
      await tester.scrollUntilVisible(find.text('-١'), 300);
      await tester.ensureVisible(find.text('-١'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('-١'));
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, 4000));
      await tester.pumpAndSettle();
      expect(find.text('٧ رجب ١٤٤٨ هـ'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.textContaining('وردك اليومي: ٢٠–٢١ صفحة (نحو ١٫٠ جزء)'),
        300,
      );
      expect(
        find.textContaining('وردك اليومي: ٢٠–٢١ صفحة (نحو ١٫٠ جزء)'),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        find.textContaining('لا بهذا الحساب'),
        300,
      );
      expect(find.textContaining('لا بهذا الحساب'), findsOneWidget);
    });
  });

  group('مراجعة حدود الهجري', () {
    test('تصحيح رؤية متجاوز سنة يُرفض', () {
      expect(
        () => hijriFromGregorian(DateTime(2026, 12, 18), offsetDays: 367),
        throwsArgumentError,
      );
      expect(
        () => const HijriDate(1448, 1, 1).toGregorian(offsetDays: -367),
        throwsArgumentError,
      );
    });

    test('قيم فيضية تُرفض بدل لفّ صامت أو تعليق', () {
      expect(() => hijriFromJdn(1 << 62), throwsArgumentError);
      expect(
        () => hijriToJdn(const HijriDate(2000000000, 1, 1)),
        throwsArgumentError,
      );
      expect(() => gregorianFromJdn(1 << 62), throwsArgumentError);
      expect(
        () => upcomingOccasions(DateTime(2026, 12, 18), count: 1101),
        throwsArgumentError,
      );
      expect(() => RamadanWirdPlan.suggest(khatmas: 1001), throwsArgumentError);
    });

    test('اسم شهر غير صالح يرمي ArgumentError لا RangeError', () {
      expect(() => const HijriDate(1448, 13, 1).monthName, throwsArgumentError);
    });

    test('أرقام عربية مشرقية في التسميات العربية، غربية في en/id', () {
      expect(
        formatGregorianArabic(DateTime(2026, 12, 18)),
        'الجمعة ١٨ ديسمبر ٢٠٢٦ م',
      );
      expect(
        formatGregorianForCode(DateTime(2026, 12, 18), 'en'),
        'Friday, 18 December 2026',
      );
      expect(
        formatGregorianForCode(DateTime(2026, 12, 18), 'id'),
        'Jumat, 18 Desember 2026',
      );
      const occasion = IslamicOccasion(name: 'x', month: 9, day: 27);
      expect(occasion.hijriLabel, '٢٧ رمضان');
      expect(occasion.hijriLabelFor(true), '27 Ramadan');
      expect(occasion.hijriLabelForCode('id'), '27 Ramadan');
    });

    test('ميلادي استباقي قبل -4800 متسق ذهابًا وعودة عبر JDN', () {
      final jdn = gregorianToJdn(-5000, 3, 1);
      expect(gregorianToJdn(-5000, 2, 28) + 1, jdn);
      expect(gregorianFromJdn(jdn), DateTime.utc(-5000, 3, 1));
    });
  });
}
