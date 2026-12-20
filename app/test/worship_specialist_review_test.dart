// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة متخصص عبادة/صلاة/أذكار/قبلة/إشعارات: عيوب وُجدت
/// وأُصلحت في هذه المراجعة، كل اختبار يثبت سلوكًا كان مكسورًا قبلها:
/// تصحيح رؤية الهلال لا يصل لتمديد عشاء أم القرى في رمضان، بحث
/// المدن حرفي يرفض كتابات شائعة، تسمية موقع القبلة الافتراضية
/// عربية في واجهة إنجليزية، وإعادة الأذكار المكتملة مخفية في أيقونة.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hijri.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/qibla.dart';

void main() {
  group('تصحيح الرؤية يصل لعشاء أم القرى في رمضان', () {
    PrayerCalculator makkah({int hijriOffsetDays = 0}) => PrayerCalculator(
      latitude: kaabaLatitude,
      longitude: kaabaLongitude,
      timezoneOffsetHours: 3,
      method: CalculationMethod.ummAlQura,
      hijriOffsetDays: hijriOffsetDays,
    );

    Duration ishaAfterMaghrib(PrayerCalculator calc, DateTime day) {
      final times = calc.calculate(day);
      return times.isha.difference(times.maghrib);
    }

    test('رمضان بدأ قبل الحسابي بيوم: التمديد يبدأ معه لا بعده', () {
      final firstRamadan = const HijriDate(1448, 9, 1).toGregorian();
      final dayBefore = DateTime(
        firstRamadan.year,
        firstRamadan.month,
        firstRamadan.day - 1,
      );
      // بلا تصحيح: اليوم قبل رمضان الحسابي فالعشاء 90.
      expect(
        ishaAfterMaghrib(makkah(), dayBefore),
        const Duration(minutes: 90),
      );
      // رؤية بلد المستخدم قدّمت رمضان يومًا (+1): اليوم نفسه
      // 1 رمضان عنده فالعشاء 120.
      expect(
        ishaAfterMaghrib(makkah(hijriOffsetDays: 1), dayBefore),
        const Duration(minutes: 120),
      );
    });

    test('رمضان تأخر عن الحسابي بيوم: لا تمديد قبل بدايته الفعلية', () {
      final firstRamadan = const HijriDate(1448, 9, 1).toGregorian();
      expect(
        ishaAfterMaghrib(makkah(), firstRamadan),
        const Duration(minutes: 120),
      );
      expect(
        ishaAfterMaghrib(makkah(hijriOffsetDays: -1), firstRamadan),
        const Duration(minutes: 90),
      );
      // ونهاية الشهر بالمثل: أول شوال حسابيًا ما زال رمضان عنده.
      final firstShawwal = const HijriDate(1448, 10, 1).toGregorian();
      expect(
        ishaAfterMaghrib(makkah(hijriOffsetDays: -1), firstShawwal),
        const Duration(minutes: 120),
      );
    });

    test('التصحيح يصل لحاسبة الإشعارات لكل يوم', () {
      final firstRamadan = const HijriDate(1448, 9, 1).toGregorian();
      final dayBefore = DateTime(
        firstRamadan.year,
        firstRamadan.month,
        firstRamadan.day - 1,
      );
      final calcForDate = deviceCalculatorForDate(
        latitude: kaabaLatitude,
        longitude: kaabaLongitude,
        method: CalculationMethod.ummAlQura,
        offsetHoursForDate: (_) => 3,
        hijriOffsetDays: 1,
      );
      final times = calcForDate(dayBefore).calculate(dayBefore);
      expect(
        times.isha.difference(times.maghrib),
        const Duration(minutes: 120),
      );
    });

    test('تغيّر التصحيح وحده سبب لإعادة جدولة الإشعارات', () {
      final at = DateTime(2026, 12, 20, 10);
      final last = RescheduleFingerprint(
        at: at,
        timezoneOffset: const Duration(hours: 3),
        permissionGranted: true,
        language: AppLanguage.ar,
        hijriOffsetDays: 0,
      );
      expect(
        rescheduleReason(
          last: last,
          now: at.add(const Duration(hours: 1)),
          timezoneOffset: const Duration(hours: 3),
          permissionGranted: true,
          language: AppLanguage.ar,
          hijriOffsetDays: 1,
        ),
        NotificationRescheduleReason.hijriOffsetChanged,
      );
      // نفس التصحيح: لا عمل.
      expect(
        rescheduleReason(
          last: last,
          now: at.add(const Duration(hours: 1)),
          timezoneOffset: const Duration(hours: 3),
          permissionGranted: true,
          language: AppLanguage.ar,
          hijriOffsetDays: 0,
        ),
        isNull,
      );
    });

    test('تصحيح متضخم يُرفض لا ينقل رمضان صامتًا', () {
      expect(() => makkah(hijriOffsetDays: 367), throwsArgumentError);
      expect(() => makkah(hijriOffsetDays: -367), throwsArgumentError);
    });
  });

  group('بحث المدن متسامح مع صور الكتابة', () {
    test('ة/ه وهمزات وي/ى وتشكيل', () {
      expect(searchKnownCities('القاهره').single.id, 'cairo');
      expect(searchKnownCities('مكه').single.id, 'makkah');
      expect(searchKnownCities('اسكندريه').single.id, 'alexandria');
      expect(searchKnownCities('المدينه المنوره').single.id, 'madinah');
      expect(searchKnownCities('القَاهِرَة').single.id, 'cairo');
      expect(searchKnownCities('السعوديه').length, greaterThan(1));
    });

    test('علامات لاتينية مطوية', () {
      expect(searchKnownCities('turkiye').single.id, 'istanbul');
      expect(searchKnownCities('Türkiye').single.id, 'istanbul');
    });

    test('بحث لا يطابق شيئًا يبقى فارغًا', () {
      expect(searchKnownCities('مدينة غير موجودة إطلاقًا'), isEmpty);
    });
  });

  testWidgets('قبلة: التسمية الافتراضية مترجمة في الواجهة الإنجليزية', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AppLanguageScope(language: AppLanguage.en, child: QiblaPage()),
      ),
    );
    expect(
      find.text('Cairo (default until location is linked)'),
      findsOneWidget,
    );
    expect(find.textContaining('القاهرة (افتراضيًا'), findsNothing);
  });

  testWidgets('أذكار مكتملة: زر إعادة صريح يعيد العدّاد في اليوم نفسه', (
    tester,
  ) async {
    const data = AdhkarData(
      categories: [
        AdhkarCategory(
          id: 'after_prayer',
          title: 'أذكار بعد الصلاة',
          items: [Dhikr(id: 'a1', text: 'ذكر بعد الصلاة', repeat: 1)],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AdhkarView(
              data: data,
              store: MemoryAdhkarProgressStore(),
              clock: () => DateTime(2026, 12, 20, 13),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.textContaining('اضغط للتسبيح'));
    await tester.pump();
    // مكتملة، وزر الإعادة الصريح ظاهر بنصه لا أيقونة وحدها:
    // أذكار بعد الصلاة تُعاد بعد كل صلاة في اليوم نفسه.
    final restart = find.byKey(const ValueKey('adhkar-restart-finished'));
    expect(restart, findsOneWidget);
    expect(find.text('إعادة تعيين'), findsOneWidget);
    await tester.ensureVisible(restart);
    await tester.pump();
    await tester.tap(restart);
    await tester.pump();
    expect(find.textContaining('اضغط للتسبيح'), findsOneWidget);
    expect(restart, findsNothing);
  });
}
