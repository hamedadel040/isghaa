// حواف طبقة الصلاة والقبلة: خط التاريخ، خطوط العرض العالية والقطبية،
// الإحداثيات الحدودية وغير المنتهية، السفر وتغير الموقع، ونقطة
// مقابلة الكعبة والقطبين. القيم المرجعية فلكية معروفة بهوامش معلنة،
// لا ادعاء مطابقة لجدول رسمي ولا اعتماد شرعي لأي تقدير.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/qibla.dart';

PrayerCalculator calc(
  double lat,
  double lon,
  double tz, {
  CalculationMethod method = CalculationMethod.egyptian,
  AsrMadhab madhab = AsrMadhab.shafi,
}) => PrayerCalculator(
  latitude: lat,
  longitude: lon,
  timezoneOffsetHours: tz,
  method: method,
  madhab: madhab,
);

void expectStrictlyOrdered(PrayerTimes times, String label) {
  final ordered = times.ordered;
  for (var i = 1; i < ordered.length; i++) {
    expect(
      ordered[i].time.isAfter(ordered[i - 1].time),
      isTrue,
      reason:
          '$label: ${ordered[i].prayer.arabicName} ${ordered[i].time} '
          'يجب أن يلي ${ordered[i - 1].prayer.arabicName} '
          '${ordered[i - 1].time}',
    );
  }
}

void main() {
  group('خط التاريخ (إزاحة موجبة كبيرة مع خط طول غربي)', () {
    // ساموا وكيريباتي وتشاتام: منتصف النهار الخام يتجاوز 36 ساعة،
    // وكان يعرض مواقيت الغد باسم اليوم.
    final places = <(String, double, double, double)>[
      ('Apia', -13.8507, -171.7514, 13),
      ('Kiritimati', 1.8721, -157.4278, 14),
      ('Chatham', -43.95, -176.5, 12.75),
      ('Nukuʻalofa', -21.1393, -175.2018, 13),
    ];
    for (final (name, lat, lon, tz) in places) {
      test('$name: الظهر داخل اليوم والترتيب صارم', () {
        final times = calc(lat, lon, tz).calculate(DateTime(2026, 12, 21));
        expect(times.dhuhr.day, 21, reason: '$name dhuhr ${times.dhuhr}');
        expect(times.dhuhr.hour, inInclusiveRange(11, 13));
        expect(times.fajr.day, 21);
        expectStrictlyOrdered(times, name);
      });
    }

    test('الجهة الأخرى من الخط: هونولولو وأوكلاند في يومهما', () {
      final honolulu = calc(
        21.3099,
        -157.8581,
        -10,
      ).calculate(DateTime(2026, 12, 21));
      expect(honolulu.dhuhr.hour, inInclusiveRange(12, 13));
      expectStrictlyOrdered(honolulu, 'Honolulu');
      final auckland = calc(
        -36.8485,
        174.7633,
        13,
      ).calculate(DateTime(2026, 12, 21));
      expect(auckland.dhuhr.day, 21);
      expectStrictlyOrdered(auckland, 'Auckland');
    });

    test('خط طول 180 و-180 نفس المكان بنفس الإزاحة', () {
      final east = calc(0, 180, 12).calculate(DateTime(2026, 3, 20));
      final west = calc(0, -180, 12).calculate(DateTime(2026, 3, 20));
      // فرع اليوم قد يختلف بلا معنى فيزيائي؛ قارن ساعة الحائط.
      for (final prayer in Prayer.values) {
        expect(
          east.timeOf(prayer).hour * 60 + east.timeOf(prayer).minute,
          west.timeOf(prayer).hour * 60 + west.timeOf(prayer).minute,
          reason: prayer.arabicName,
        );
      }
    });
  });

  group('خطوط عرض عالية وقطبية', () {
    test('لندن منتصف الصيف: شروق/مغرب معروفان وفجر/عشاء تقديريان', () {
      final times = calc(51.5074, -0.1278, 1).calculate(DateTime(2026, 6, 21));
      expect(times.sunrise.hour, 4);
      expect(times.sunrise.minute, inInclusiveRange(35, 55));
      expect(times.maghrib.hour, 21);
      expect(times.maghrib.minute, inInclusiveRange(10, 30));
      expect(times.fajrEstimated, isTrue);
      expect(times.ishaEstimated, isTrue);
      expect(times.polarEstimated, isFalse);
      expectStrictlyOrdered(times, 'London');
    });

    test('ريكيافيك: مغرب بعد منتصف الليل وعشاء الأمس هو القادم بعده', () {
      final c = calc(64.1466, -21.9426, 0);
      final times = c.calculate(DateTime(2026, 6, 21));
      expectStrictlyOrdered(times, 'Reykjavik');
      expect(times.maghrib.day, 22);
      // 00:01 من 22 يونيو: مغرب/عشاء 21 يونيو لم يقعا بعد.
      final next = c.nextPrayer(DateTime(2026, 6, 22, 0, 1));
      expect(next.time.isAfter(DateTime(2026, 6, 22, 0, 1)), isTrue);
      expect(next.prayer, Prayer.maghrib);
    });

    test('عشاء ثابت المدة بعد فجر الغد: القادم هو الأقرب لا الأمس أولًا', () {
      // خط عرض 65 صيفًا: الليل نحو ساعتين، فعشاء أم القرى
      // (مغرب + 90 دقيقة) يقع بعد فجر اليوم التالي المحسوب
      // تقديريًا. مسح أمس قبل اليوم كان يقفز فوق الفجر الأقرب.
      final c = calc(65, 0, 0, method: CalculationMethod.ummAlQura);
      final yesterday = c.calculate(DateTime(2026, 6, 20));
      final today = c.calculate(DateTime(2026, 6, 21));
      expect(
        yesterday.isha.isAfter(today.fajr),
        isTrue,
        reason: 'isha ${yesterday.isha} fajr ${today.fajr}',
      );
      expect(yesterday.isha.day, 21);
      expect(today.fajr.day, 21);

      // قبل الفجر بدقائق: القادم الفجر لا عشاء الأمس الأبعد.
      final beforeFajr = today.fajr.subtract(const Duration(minutes: 10));
      final next = c.nextPrayer(beforeFajr);
      expect(next.prayer, Prayer.fajr);
      expect(next.time, today.fajr);

      // بعد الفجر وقبل العشاء: القادم عشاء الأمس نفسه.
      final afterFajr = today.fajr.add(const Duration(minutes: 1));
      final thenIsha = c.nextPrayer(afterFajr);
      expect(thenIsha.prayer, Prayer.isha);
      expect(thenIsha.time, yesterday.isha);

      // مساء 20 يونيو بعد المغرب: فجر الغد أقرب من عشاء اليوم.
      final evening = yesterday.maghrib.add(const Duration(minutes: 30));
      final eveningNext = c.nextPrayer(evening);
      expect(eveningNext.prayer, Prayer.fajr);
      expect(eveningNext.time, today.fajr);
      expect(eveningNext.isTomorrow, isTrue);
    });

    test('ترومسو صيفًا وشتاءً: قطبي معلّم وترتيب صارم لا أوقات متساوية', () {
      for (final date in [DateTime(2026, 6, 21), DateTime(2026, 12, 21)]) {
        final times = calc(69.6492, 18.9553, 2).calculate(date);
        expect(times.polarEstimated, isTrue, reason: '$date');
        expect(times.isEstimated, isTrue);
        expectStrictlyOrdered(times, 'Tromso $date');
        expect(times.dhuhr.day, date.day);
      }
    });

    test('القطبان ومحطات قطبية: لا انهيار ولا وقت مستحيل', () {
      final cases = <(double, double, double, DateTime)>[
        (90, 0, 0, DateTime(2026, 6, 21)),
        (90, 45, 3, DateTime(2026, 12, 21)),
        (-90, 0, 12, DateTime(2026, 12, 21)),
        (-90, 0, 12, DateTime(2026, 6, 21)),
        (82.5018, -62.3481, -4, DateTime(2026, 6, 21)), // Alert
        (-77.8419, 166.6863, 13, DateTime(2026, 12, 21)), // McMurdo
        (78.2232, 15.6267, 2, DateTime(2026, 1, 15)), // Longyearbyen
      ];
      for (final (lat, lon, tz, date) in cases) {
        final times = calc(lat, lon, tz).calculate(date);
        expect(times.polarEstimated, isTrue, reason: '$lat $date');
        expectStrictlyOrdered(times, 'polar $lat $date');
      }
    });

    test('مسح شبكي واسع: ترتيب صارم دائمًا ولا NaN', () {
      for (var lat = -90.0; lat <= 90; lat += 7.5) {
        for (var lon = -180.0; lon <= 180; lon += 30) {
          final tz = (lon / 15).round().clamp(-12, 14).toDouble();
          for (final date in [
            DateTime(2026, 1, 15),
            DateTime(2026, 4, 15),
            DateTime(2026, 7, 15),
            DateTime(2026, 10, 15),
          ]) {
            for (final madhab in AsrMadhab.values) {
              final times = calc(lat, lon, tz, madhab: madhab).calculate(date);
              expectStrictlyOrdered(times, 'lat=$lat lon=$lon $date $madhab');
              expect(
                times.dhuhr.day,
                date.day,
                reason: 'dhuhr lat=$lat lon=$lon $date',
              );
            }
          }
        }
      }
    });

    test('عصر الشتاء العالي لا يتجاوز المغرب ولا يساوي الظهر', () {
      for (var lat = 55.0; lat <= 70; lat += 2.5) {
        final times = calc(lat, 20, 1).calculate(DateTime(2026, 12, 21));
        expect(times.asr.isAfter(times.dhuhr), isTrue, reason: 'lat $lat');
        expect(times.asr.isBefore(times.maghrib), isTrue, reason: 'lat $lat');
      }
    });
  });

  group('مدخلات غير منتهية وحدودية', () {
    test('NaN ولانهاية تُرفض في الحاسبة والقبلة', () {
      for (final bad in [
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(() => calc(bad, 0, 0), throwsArgumentError);
        expect(() => calc(0, bad, 0), throwsArgumentError);
        expect(() => calc(0, 0, bad), throwsArgumentError);
        expect(
          () => qiblaBearingDegrees(latitude: bad, longitude: 0),
          throwsArgumentError,
        );
        expect(
          () => qiblaDistanceKm(latitude: 0, longitude: bad),
          throwsArgumentError,
        );
        expect(() => cardinalDirectionArabic(bad), throwsArgumentError);
        expect(
          () => signedTurnToQibla(headingDegrees: bad, bearingDegrees: 10),
          throwsArgumentError,
        );
      }
    });

    test('حدود الإزاحة الزمنية: -12 و+14 مقبولتان وما بعدهما مرفوض', () {
      expect(() => calc(0, -180, -12), returnsNormally);
      expect(() => calc(0, 180, 14), returnsNormally);
      expect(() => calc(0, 0, -12.01), throwsArgumentError);
      expect(() => calc(0, 0, 14.01), throwsArgumentError);
      // كسور الإزاحة (نيبال +5:45، تشاتام +12:45) تعمل.
      final kathmandu = calc(
        27.7172,
        85.3240,
        5.75,
      ).calculate(DateTime(2026, 12, 21));
      expectStrictlyOrdered(kathmandu, 'Kathmandu');
      expect(kathmandu.dhuhr.hour, 12);
    });

    test('بوصلة NaN تُعامل كغياب حساس', () async {
      expect(
        await const FixedCompassPort(double.nan).headingStream.first,
        isNull,
      );
      final manual = ManualCompassPort(double.infinity);
      expect(manual.headingDegrees, isNull);
      manual.setHeading(double.nan);
      expect(manual.headingDegrees, isNull);
      await manual.dispose();
    });
  });

  group('طرق حساب إضافية', () {
    test('كل الطرق مرتبة في مدنها والزوايا في الاتجاه المتوقع', () {
      final date = DateTime(2026, 12, 21);
      for (final method in CalculationMethod.values) {
        final times = calc(30.0444, 31.2357, 2, method: method).calculate(date);
        expectStrictlyOrdered(times, method.name);
      }
      // Kemenag/Singapore فجر 20 أبكر من مصر 19.5؛ فرنسا 12 متأخر جدًا.
      final kemenag = calc(
        -6.2088,
        106.8456,
        7,
        method: CalculationMethod.indonesiaKemenag,
      ).calculate(date);
      final egyptianJakarta = calc(-6.2088, 106.8456, 7).calculate(date);
      expect(kemenag.fajr.isBefore(egyptianJakarta.fajr), isTrue);
      expect(kemenag.isha.isAfter(egyptianJakarta.isha), isTrue);
      final france = calc(
        48.8566,
        2.3522,
        2,
        method: CalculationMethod.france,
      ).calculate(DateTime(2026, 6, 21));
      final mwlParis = calc(
        48.8566,
        2.3522,
        2,
        method: CalculationMethod.muslimWorldLeague,
      ).calculate(DateTime(2026, 6, 21));
      expect(france.fajr.isAfter(mwlParis.fajr), isTrue);
      // قطر: عشاء بعد المغرب 90 دقيقة كأم القرى.
      final qatar = calc(
        25.2854,
        51.5310,
        3,
        method: CalculationMethod.qatar,
      ).calculate(date);
      expect(qatar.isha.difference(qatar.maghrib), const Duration(minutes: 90));
    });
  });

  group('قبلة حدودية', () {
    test('نقطة مقابلة الكعبة والقطبان والكعبة: لا اتجاه ذا معنى', () {
      final antipode = calculateQibla(
        latitude: -kaabaLatitude,
        longitude: kaabaLongitude - 180,
      );
      expect(antipode.isBearingUndefined, isTrue);
      expect(antipode.distanceKm, closeTo(20015, 5));
      expect(
        calculateQibla(latitude: 90, longitude: 0).isBearingUndefined,
        isTrue,
      );
      expect(
        calculateQibla(latitude: -90, longitude: 120).isBearingUndefined,
        isTrue,
      );
      expect(
        calculateQibla(
          latitude: kaabaLatitude,
          longitude: kaabaLongitude,
        ).isBearingUndefined,
        isTrue,
      );
      expect(
        calculateQibla(
          latitude: 30.0444,
          longitude: 31.2357,
        ).isBearingUndefined,
        isFalse,
      );
    });

    test('اتجاهات معروفة عبر خط التاريخ ونصف الكرة الجنوبي', () {
      // أوكلاند نحو 261°، سيدني نحو 278°، كيب تاون نحو 23°،
      // بوينس آيرس نحو 76° (دائرة عظمى إلى الكعبة).
      expect(
        qiblaBearingDegrees(latitude: -36.8485, longitude: 174.7633),
        closeTo(261, 2),
      );
      expect(
        qiblaBearingDegrees(latitude: -33.8688, longitude: 151.2093),
        closeTo(278, 2),
      );
      expect(
        qiblaBearingDegrees(latitude: -33.9249, longitude: 18.4241),
        closeTo(23, 2),
      );
      expect(
        qiblaBearingDegrees(latitude: -34.6037, longitude: -58.3816),
        closeTo(76, 2),
      );
      // 180 و-180 يعطيان الاتجاه نفسه.
      expect(
        qiblaBearingDegrees(latitude: 0, longitude: 180),
        closeTo(qiblaBearingDegrees(latitude: 0, longitude: -180), 1e-9),
      );
      // مسح: الاتجاه دائمًا في [0,360) والمسافة في [0,20015].
      for (var lat = -90.0; lat <= 90; lat += 15) {
        for (var lon = -180.0; lon <= 180; lon += 15) {
          final r = calculateQibla(latitude: lat, longitude: lon);
          expect(r.bearingDegrees, inInclusiveRange(0, 360));
          expect(r.bearingDegrees.isFinite, isTrue);
          expect(r.distanceKm, inInclusiveRange(0, 20016));
        }
      }
    });
  });

  group('سفر وتغير موقع (ويدجت)', () {
    testWidgets('تغير الإحداثيات يحدّث المواقيت فورًا', (tester) async {
      Widget card(double lat, double lon, double tz, String name) =>
          MaterialApp(
            home: Scaffold(
              body: PrayerTimesCard(
                latitude: lat,
                longitude: lon,
                timezoneOffsetHours: tz,
                locationName: name,
                clock: () => DateTime(2026, 12, 21, 10),
              ),
            ),
          );
      await tester.pumpWidget(card(30.0444, 31.2357, 2, 'القاهرة'));
      expect(find.textContaining('القاهرة'), findsOneWidget);
      final cairoDhuhr = find.textContaining('11:');
      expect(cairoDhuhr, findsWidgets);
      // سفر إلى ساموا عبر خط التاريخ: لا مواقيت غد ولا انهيار.
      await tester.pumpWidget(card(-13.8507, -171.7514, 13, 'ساموا'));
      expect(find.textContaining('ساموا'), findsOneWidget);
      expect(find.textContaining('القادمة'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('إحداثيات NaN: رسالة صادقة لا انهيار', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PrayerTimesCard(latitude: double.nan, longitude: 0),
          ),
        ),
      );
      expect(find.textContaining('تعذّر حساب المواقيت'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('قطبي: تنبيه التقدير ظاهر مع المواقيت', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrayerTimesCard(
              latitude: 69.6492,
              longitude: 18.9553,
              timezoneOffsetHours: 2,
              clock: () => DateTime(2026, 6, 21, 10),
            ),
          ),
        ),
      );
      expect(find.textContaining('نهار/ليل قطبي'), findsOneWidget);
      expect(find.text('الفجر'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('قبلة NaN ونقطة المقابلة: رسائل صادقة', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: QiblaPage(latitude: double.nan, longitude: 0)),
      );
      expect(find.textContaining('تعذّر حساب القبلة'), findsOneWidget);
      await tester.pumpWidget(
        const MaterialApp(
          home: QiblaPage(
            latitude: -kaabaLatitude,
            longitude: kaabaLongitude - 180,
          ),
        ),
      );
      expect(find.textContaining('لا اتجاه واحدًا ذا معنى'), findsOneWidget);
    });
  });
}
