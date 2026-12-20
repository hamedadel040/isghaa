import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/prayer_times.dart';

// القاهرة: إحداثيات وسط المدينة، والمنطقة الزمنية شتاءً UTC+2
// (صيفًا +3 مع التوقيت الصيفي، ويمررها المستدعي أو الجهاز).
PrayerCalculator cairo({
  CalculationMethod method = CalculationMethod.egyptian,
  AsrMadhab madhab = AsrMadhab.shafi,
}) => PrayerCalculator(
  latitude: 30.0444,
  longitude: 31.2357,
  timezoneOffsetHours: 2,
  method: method,
  madhab: madhab,
);

void expectNear(DateTime actual, int hour, int minute, int toleranceMinutes) {
  final expectedMinutes = hour * 60 + minute;
  final actualMinutes = actual.hour * 60 + actual.minute;
  expect(
    (actualMinutes - expectedMinutes).abs(),
    lessThanOrEqualTo(toleranceMinutes),
    reason:
        'expected ~$hour:${minute.toString().padLeft(2, '0')} '
        '±$toleranceMinutes min, got ${formatPrayerTime(actual)}',
  );
}

void main() {
  group('ترتيب المواقيت', () {
    test('المواقيت الستة مرتبة تصاعديًا في القاهرة عبر فصول السنة', () {
      for (final date in [
        DateTime(2026, 1, 15),
        DateTime(2026, 4, 15),
        DateTime(2026, 7, 15),
        DateTime(2026, 12, 18),
      ]) {
        final times = cairo().calculate(date);
        final ordered = times.ordered;
        for (var i = 1; i < ordered.length; i++) {
          expect(
            ordered[i].time.isAfter(ordered[i - 1].time),
            isTrue,
            reason:
                '$date: ${ordered[i].prayer.arabicName} يجب أن يلي '
                '${ordered[i - 1].prayer.arabicName}',
          );
        }
      }
    });

    test('الترتيب يصمد في مكة بطريقة أم القرى', () {
      final makkah = PrayerCalculator(
        latitude: 21.4225,
        longitude: 39.8262,
        timezoneOffsetHours: 3,
        method: CalculationMethod.ummAlQura,
      );
      final ordered = makkah.calculate(DateTime(2026, 12, 18)).ordered;
      for (var i = 1; i < ordered.length; i++) {
        expect(ordered[i].time.isAfter(ordered[i - 1].time), isTrue);
      }
    });
  });

  group('طرق الحساب والمذهب', () {
    final date = DateTime(2026, 12, 18);

    test('تغيير الطريقة يغيّر الفجر والعشاء في الاتجاه المتوقع من الزوايا', () {
      final egyptian = cairo().calculate(date); // 19.5 / 17.5
      final mwl = cairo(method: CalculationMethod.muslimWorldLeague)
          .calculate(date); // 18 / 17
      final isna = cairo(method: CalculationMethod.isna).calculate(date);
      final karachi = cairo(method: CalculationMethod.karachi)
          .calculate(date); // 18 / 18

      // زاوية فجر أكبر = فجر أبكر.
      expect(egyptian.fajr.isBefore(mwl.fajr), isTrue);
      expect(mwl.fajr.isBefore(isna.fajr), isTrue);
      // زاوية عشاء أكبر = عشاء متأخر.
      expect(karachi.isha.isAfter(egyptian.isha), isTrue);
      expect(egyptian.isha.isAfter(mwl.isha), isTrue);
      expect(mwl.isha.isAfter(isna.isha), isTrue);
      // الشروق والظهر والمغرب لا تتأثر بالطريقة.
      expect(egyptian.sunrise, mwl.sunrise);
      expect(egyptian.dhuhr, isna.dhuhr);
      expect(egyptian.maghrib, karachi.maghrib);
    });

    test('أم القرى: العشاء بعد المغرب بـ90 دقيقة تمامًا', () {
      final times = cairo(method: CalculationMethod.ummAlQura).calculate(date);
      expect(times.isha.difference(times.maghrib), const Duration(minutes: 90));
    });

    test('العصر الحنفي متأخر بوضوح عن الشافعي وباقي المواقيت ثابتة', () {
      final shafi = cairo().calculate(date);
      final hanafi = cairo(madhab: AsrMadhab.hanafi).calculate(date);
      expect(
        hanafi.asr.difference(shafi.asr),
        greaterThan(const Duration(minutes: 20)),
      );
      expect(hanafi.fajr, shafi.fajr);
      expect(hanafi.maghrib, shafi.maghrib);
      expect(hanafi.isha, shafi.isha);
    });
  });

  group('الصلاة القادمة والعد التنازلي', () {
    final calc = cairo();

    test('قبل الفجر: القادمة فجر اليوم نفسه', () {
      final now = DateTime(2026, 12, 18, 3);
      final next = calc.nextPrayer(now);
      expect(next.prayer, Prayer.fajr);
      expect(next.isTomorrow, isFalse);
      expect(next.time, calc.calculate(now).fajr);
      expect(next.remainingAt(now), next.time.difference(now));
      expect(next.remainingAt(now), greaterThan(Duration.zero));
    });

    test('بعد العشاء: القادمة فجر الغد', () {
      final now = DateTime(2026, 12, 18, 23, 30);
      final next = calc.nextPrayer(now);
      expect(next.prayer, Prayer.fajr);
      expect(next.isTomorrow, isTrue);
      expect(next.time.day, 19);
      expect(next.time, calc.calculate(DateTime(2026, 12, 19)).fajr);
      expect(next.remainingAt(now).inHours, inInclusiveRange(5, 7));
    });

    test('بين الفجر والشروق: الشروق قادمًا، أو الظهر عند استبعاده', () {
      final times = calc.calculate(DateTime(2026, 12, 18));
      final now = times.fajr.add(const Duration(minutes: 10));
      expect(calc.nextPrayer(now).prayer, Prayer.sunrise);
      expect(calc.nextPrayer(now, includeSunrise: false).prayer, Prayer.dhuhr);
    });

    test('عند وقت الصلاة نفسه ينتقل العد لما بعدها ولا يصير سالبًا', () {
      final times = calc.calculate(DateTime(2026, 12, 18));
      final next = calc.nextPrayer(times.dhuhr);
      expect(next.prayer, Prayer.asr);
      expect(next.remainingAt(times.dhuhr), greaterThan(Duration.zero));
      expect(
        NextPrayer(
          prayer: Prayer.fajr,
          time: DateTime(2025),
          isTomorrow: false,
        ).remainingAt(DateTime(2026)),
        Duration.zero,
      );
    });
  });

  group('عينة القاهرة بتاريخ معروف (مقارنة اتجاه بحدود تقريبية معلنة)', () {
    // ليست مقارنة بجدول رسمي ولا ادعاء دقة مطلقة: قيم شتوية متوقعة تقريبًا
    // للقاهرة منتصف ديسمبر (فجر ~5:12، شروق ~6:45، ظهر ~11:52، عصر ~2:40،
    // مغرب ~4:58، عشاء ~6:21) بهامش ±10 دقائق يمسك أي خطأ اتجاه/إشارة/
    // منطقة زمنية دون تثبيت دقيقة بعينها.
    test('18 ديسمبر 2026، مصر/شافعي، UTC+2', () {
      final times = cairo().calculate(DateTime(2026, 12, 18));
      expectNear(times.fajr, 5, 12, 10);
      expectNear(times.sunrise, 6, 45, 10);
      expectNear(times.dhuhr, 11, 52, 10);
      expectNear(times.asr, 14, 40, 10);
      expectNear(times.maghrib, 16, 58, 10);
      expectNear(times.isha, 18, 21, 10);
    });
  });

  group('مدخلات وتنسيق', () {
    test('إحداثيات خارج النطاق تُرفض', () {
      expect(
        () => PrayerCalculator(
          latitude: 91,
          longitude: 0,
          timezoneOffsetHours: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => PrayerCalculator(
          latitude: 0,
          longitude: 181,
          timezoneOffsetHours: 0,
        ),
        throwsArgumentError,
      );
    });

    test('تنسيق الوقت والعد التنازلي عربيًا', () {
      expect(formatPrayerTime(DateTime(2026, 1, 1, 5, 12)), '٥:١٢ ص');
      expect(formatPrayerTime(DateTime(2026, 1, 1, 18, 21)), '٦:٢١ م');
      expect(formatPrayerTime(DateTime(2026, 1, 1, 12, 5)), '١٢:٠٥ م');
      expect(
        formatCountdown(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );
    });
  });

  testWidgets('الويدجت يعرض المواقيت والقادمة بعدّاد، RTL عربي', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PrayerTimesCard(
            latitude: 30.0444,
            longitude: 31.2357,
            timezoneOffsetHours: 2,
            locationName: 'القاهرة',
            clock: () => DateTime(2026, 12, 18, 10),
          ),
        ),
      ),
    );

    expect(find.textContaining('مواقيت الصلاة — القاهرة'), findsOneWidget);
    for (final name in [
      'الفجر',
      'الشروق',
      'الظهر',
      'العصر',
      'المغرب',
      'العشاء',
    ]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    // الساعة 10 صباحًا شتاءً: القادمة الظهر، والعدّاد ظاهر.
    expect(find.textContaining('القادمة: الظهر'), findsOneWidget);
    expect(find.textContaining('متبقي'), findsOneWidget);

    // إزالة الويدجت تلغي مؤقّت العدّاد.
    await tester.pumpWidget(const SizedBox());
  });
}
