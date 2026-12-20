// SPDX-License-Identifier: AGPL-3.0-or-later
/// حدود طبقة العبادة عند انتقال التوقيت الصيفي وعبور منتصف الليل
/// ودرجة قبلة قرب الشمال: فجر غدٍ بإزاحة غدٍ، لا عرض ٣٦٠°،
/// واختيار فئة الأذكار لا يضيع عند تصفير اليوم، ونطاق صفحات
/// الصلاة في ورد رمضان لا يضخّم ورد اليوم. كلها حتمية بلا جهاز؛
/// سلوك المنصة والحساسات الفعلية خارج ما تثبته هذه الاختبارات.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hijri_page.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/qibla.dart';

void main() {
  group('إزاحة المنطقة لكل يوم في حاسبة الصلاة', () {
    // انتقال صيفي مزيّف: +٢ حتى ٢٣ أبريل، +٣ من ٢٤ أبريل.
    PrayerCalculator calculator() => PrayerCalculator(
      latitude: 30.0444,
      longitude: 31.2357,
      timezoneOffsetHours: 2,
      timezoneOffsetHoursForDate: (date) =>
          date.isBefore(DateTime(2026, 4, 24)) ? 2 : 3,
    );

    test('فجر غدٍ بعد الانتقال بإزاحة غدٍ لا بإزاحة اليوم', () {
      final next = calculator().nextPrayer(DateTime(2026, 4, 23, 23, 30));
      final expected = PrayerCalculator(
        latitude: 30.0444,
        longitude: 31.2357,
        timezoneOffsetHours: 3,
      ).calculate(DateTime(2026, 4, 24)).fajr;
      expect(next.prayer, Prayer.fajr);
      expect(next.isTomorrow, isTrue);
      expect(next.time, expected);
    });

    test('كل يوم يُحسب بإزاحته، وقيمة محلّل فاسدة تُرفض', () {
      final calc = calculator();
      expect(
        calc.calculate(DateTime(2026, 4, 23)).dhuhr,
        PrayerCalculator(
          latitude: 30.0444,
          longitude: 31.2357,
          timezoneOffsetHours: 2,
        ).calculate(DateTime(2026, 4, 23)).dhuhr,
      );
      expect(
        calc.calculate(DateTime(2026, 4, 24)).dhuhr,
        PrayerCalculator(
          latitude: 30.0444,
          longitude: 31.2357,
          timezoneOffsetHours: 3,
        ).calculate(DateTime(2026, 4, 24)).dhuhr,
      );
      final broken = PrayerCalculator(
        latitude: 30.0444,
        longitude: 31.2357,
        timezoneOffsetHours: 2,
        timezoneOffsetHoursForDate: (_) => double.nan,
      );
      expect(
        () => broken.calculate(DateTime(2026, 4, 24)),
        throwsArgumentError,
      );
    });
  });

  group('درجة القبلة المعروضة', () {
    test('359.7 تُقرَّب إلى 0 لا 360', () {
      expect(roundedBearingDegrees(359.7), 0);
      expect(roundedBearingDegrees(359.4), 359);
      expect(roundedBearingDegrees(-0.4), 0);
      expect(() => roundedBearingDegrees(double.nan), throwsArgumentError);
    });

    testWidgets('جنوب الكعبة بقليل شرقًا: العرض ٠° لا ٣٦٠°', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: QiblaPage(latitude: 10, longitude: 39.9, locationName: null),
        ),
      );
      expect(find.textContaining('٣٦٠'), findsNothing);
      expect(find.textContaining('٠°'), findsWidgets);
    });
  });

  testWidgets('أذكار: تفاعل بعد منتصف الليل يحفظ الفئة المفتوحة', (
    tester,
  ) async {
    var now = DateTime(2026, 12, 19, 23, 59);
    final store = MemoryAdhkarProgressStore();
    const data = AdhkarData(
      categories: [
        AdhkarCategory(
          id: 'morning',
          title: 'أذكار الصباح',
          items: [Dhikr(id: 'm1', text: 'نص تجريبي أول', repeat: 2)],
        ),
        AdhkarCategory(
          id: 'evening',
          title: 'أذكار المساء',
          items: [Dhikr(id: 'e1', text: 'نص تجريبي ثانٍ', repeat: 2)],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AdhkarView(data: data, store: store, clock: () => now),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('أذكار المساء'));
    await tester.pump();
    // عبور منتصف الليل والتطبيق مفتوح على فئة المساء، ثم ضغطة.
    now = DateTime(2026, 12, 20, 0, 1);
    await tester.ensureVisible(find.textContaining('اضغط للتسبيح'));
    await tester.pump();
    await tester.tap(find.textContaining('اضغط للتسبيح'));
    await tester.pump();

    final saved = await store.load();
    expect(saved?.dateKey, '2026-12-20');
    expect(saved?.selectedCategoryId, 'evening');
    expect(saved?.categories['evening']?.remaining, 1);
  });

  testWidgets('هجري: صفحات الصلاة نطاق حقيقي لا أكبر قيمة', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: HijriPage(today: DateTime(2026, 12, 18))),
    );
    await tester.scrollUntilVisible(
      find.textContaining('وردك اليومي: ٢٠–٢١ صفحة'),
      300,
    );
    // ورد اليوم ٢٠–٢١ صفحة موزعة ٤ أو ٥ بعد كل صلاة؛ عرض ٥
    // وحدها يعني ٢٥ صفحة في اليوم، أكثر من الورد نفسه.
    // الأرقام عربية مشرقية كما تعرضها الواجهة (terminology §6).
    expect(find.textContaining('نحو ٤–٥ صفحات بعد كل صلاة'), findsOneWidget);
    expect(find.textContaining('نحو ٥ صفحات بعد كل صلاة'), findsNothing);
  });
}
