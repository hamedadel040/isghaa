/// مواقيت الصلاة المحلية لتطبيق «إصغاء» — حساب فلكي كامل على الجهاز،
/// بدون إنترنت وبدون أي حزم خارجية.
///
/// الخوارزمية (المعروفة من PrayTimes / USNO):
/// 1. موضع الشمس لليوم المطلوب: الشذوذ المتوسط (mean anomaly)، وخط الطول
///    الكسوفي (ecliptic longitude)، ومنهما المطلع المستقيم (right ascension)
///    والميل (declination) ومعادلة الوقت (equation of time).
/// 2. الظهر = منتصف النهار الشمسي: `12 − معادلة الوقت − خط الطول/15 + المنطقة الزمنية`.
/// 3. باقي المواقيت من زاوية الساعة (hour angle) عند ارتفاع الشمس المطلوب:
///    الفجر/العشاء بزاوية تحت الأفق حسب طريقة الحساب، والشروق/المغرب عند
///    ‎-0.833°‎ (انكسار الغلاف الجوي + نصف قطر قرص الشمس)، والعصر عند ارتفاع
///    يحدده معامل الظل (1 للشافعي/الجمهور، 2 للحنفي).
/// 4. تُكرَّر كل خطوة مرتين إضافيتين بموضع شمس محسوب عند الوقت التقريبي
///    نفسه، فتتقارب النتيجة لدقة حدود الدقيقة.
///
/// ملاحظات وحدود معلنة:
/// - المنطقة الزمنية تُمرَّر كإزاحة ساعات عن UTC (مثال: القاهرة شتاءً ‎+2‎
///   وصيفًا ‎+3‎ مع التوقيت الصيفي). الويدجت يأخذ إزاحة الجهاز تلقائيًا إن
///   لم تُمرَّر، فلا حاجة لمعرفة قواعد DST هنا.
/// - أم القرى: العشاء بعد المغرب بـ90 دقيقة (120 في رمضان)؛ الزيادة الرمضانية
///   لا تُطبَّق تلقائيًا لعدم وجود تقويم هجري في هذا الملف بعد.
/// - خطوط العرض العالية: إن لم تبلغ الشمس زاوية الفجر/العشاء (شفق دائم)،
///   يُستخدم بديل «نسبة الزاوية من الليل» (angle-based) المعروف: الفجر قبل
///   الشروق بـ(الزاوية/60) من مدة الليل، والعشاء بعد المغرب بالمثل.
/// - لا يُحسب أثر الارتفاع عن سطح البحر، وتُقرَّب النتائج لأقرب دقيقة؛ فقد
///   تختلف دقيقة أو دقيقتين عن الجداول الرسمية التي تضيف دقائق احتياط.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'i18n.dart';

/// الصلوات الست المعروضة (الشروق نهاية وقت الفجر، ويُعرض معها).
enum Prayer {
  fajr('الفجر', 'Fajr', 'Subuh'),
  sunrise('الشروق', 'Sunrise', 'Terbit'),
  dhuhr('الظهر', 'Dhuhr', 'Zuhur'),
  asr('العصر', 'Asr', 'Asar'),
  maghrib('المغرب', 'Maghrib', 'Magrib'),
  isha('العشاء', 'Isha', 'Isya');

  const Prayer(this.arabicName, this.englishName, this.indonesianName);

  final String arabicName;
  final String englishName;

  /// Indonesian convention: Subuh/Zuhur/Asar/Magrib/Isya.
  final String indonesianName;

  String nameFor({required bool english}) => english ? englishName : arabicName;

  String nameForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => arabicName,
    AppLanguage.en => englishName,
    AppLanguage.id => indonesianName,
  };
}

/// طريقة حساب زاويتي الفجر والعشاء.
enum CalculationMethod {
  /// الهيئة المصرية العامة للمساحة: فجر 19.5°، عشاء 17.5° (الافتراضية).
  egyptian('مصر', 'Egypt', 'Mesir', fajrAngle: 19.5, ishaAngle: 17.5),

  /// أم القرى (مكة): فجر 18.5°، عشاء بعد المغرب بـ90 دقيقة.
  ummAlQura(
    'أم القرى',
    'Umm al-Qura',
    'Ummul Qura',
    fajrAngle: 18.5,
    ishaMinutesAfterMaghrib: 90,
  ),

  /// رابطة العالم الإسلامي: فجر 18°، عشاء 17°.
  muslimWorldLeague(
    'رابطة العالم الإسلامي',
    'Muslim World League',
    'Liga Muslim Dunia',
    fajrAngle: 18,
    ishaAngle: 17,
  ),

  /// ISNA (أمريكا الشمالية): فجر 15°، عشاء 15°.
  isna('ISNA', 'ISNA', 'ISNA', fajrAngle: 15, ishaAngle: 15),

  /// كراتشي (جامعة العلوم الإسلامية): فجر 18°، عشاء 18°.
  karachi('كراتشي', 'Karachi', 'Karachi', fajrAngle: 18, ishaAngle: 18);

  const CalculationMethod(
    this.arabicName,
    this.englishName,
    this.indonesianName, {
    required this.fajrAngle,
    this.ishaAngle,
    this.ishaMinutesAfterMaghrib,
  });

  final String arabicName;
  final String englishName;
  final String indonesianName;

  String nameFor({required bool english}) => english ? englishName : arabicName;

  String nameForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => arabicName,
    AppLanguage.en => englishName,
    AppLanguage.id => indonesianName,
  };

  /// زاوية الشمس تحت الأفق للفجر بالدرجات.
  final double fajrAngle;

  /// زاوية الشمس تحت الأفق للعشاء بالدرجات، أو null إن كانت بمدة بعد المغرب.
  final double? ishaAngle;

  /// دقائق العشاء بعد المغرب (أم القرى)، أو null إن كانت بزاوية.
  final int? ishaMinutesAfterMaghrib;
}

/// مذهب حساب العصر (معامل طول الظل).
enum AsrMadhab {
  /// الشافعي (وهو قول الجمهور): الظل يساوي طول الشيء.
  shafi('شافعي', "Shafi'i", "Syafi'i", shadowFactor: 1),

  /// الحنفي: الظل يساوي مثلي طول الشيء، فالعصر متأخر.
  hanafi('حنفي', 'Hanafi', 'Hanafi', shadowFactor: 2);

  const AsrMadhab(
    this.arabicName,
    this.englishName,
    this.indonesianName, {
    required this.shadowFactor,
  });

  final String arabicName;
  final String englishName;
  final String indonesianName;

  String nameFor({required bool english}) => english ? englishName : arabicName;

  String nameForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => arabicName,
    AppLanguage.en => englishName,
    AppLanguage.id => indonesianName,
  };
  final int shadowFactor;
}

/// وقت صلاة واحدة: نوعها ووقتها.
class PrayerTimeEntry {
  const PrayerTimeEntry(this.prayer, this.time);

  final Prayer prayer;
  final DateTime time;
}

/// مواقيت يوم واحد. الأوقات بتوقيت الحائط المحلي للمكان المطلوب
/// (DateTime محلي بلا منطقة زمنية مرفقة؛ الإزاحة داخلة في الحساب أصلًا).
class PrayerTimes {
  const PrayerTimes({
    required this.date,
    required this.fajr,
    required this.sunrise,
    required this.dhuhr,
    required this.asr,
    required this.maghrib,
    required this.isha,
    required this.method,
    required this.madhab,
  });

  /// اليوم المحسوب له (منتصف الليل المحلي).
  final DateTime date;
  final DateTime fajr;
  final DateTime sunrise;
  final DateTime dhuhr;
  final DateTime asr;
  final DateTime maghrib;
  final DateTime isha;
  final CalculationMethod method;
  final AsrMadhab madhab;

  DateTime timeOf(Prayer prayer) => switch (prayer) {
    Prayer.fajr => fajr,
    Prayer.sunrise => sunrise,
    Prayer.dhuhr => dhuhr,
    Prayer.asr => asr,
    Prayer.maghrib => maghrib,
    Prayer.isha => isha,
  };

  /// المواقيت الستة بترتيب اليوم.
  List<PrayerTimeEntry> get ordered => [
    for (final prayer in Prayer.values) PrayerTimeEntry(prayer, timeOf(prayer)),
  ];
}

/// الصلاة القادمة وعدّها التنازلي.
class NextPrayer {
  const NextPrayer({
    required this.prayer,
    required this.time,
    required this.isTomorrow,
  });

  final Prayer prayer;
  final DateTime time;

  /// true إن كانت فجر الغد (بعد عشاء اليوم).
  final bool isTomorrow;

  String get arabicName => prayer.arabicName;

  /// المتبقي من [now] حتى الصلاة (لا ينقص عن صفر).
  Duration remainingAt(DateTime now) {
    final diff = time.difference(now);
    return diff.isNegative ? Duration.zero : diff;
  }
}

/// حاسبة المواقيت لمكان واحد. كل المدخلات صريحة حتى تبقى قابلة للاختبار
/// بلا GPS ولا ساعة جهاز:
///
/// ```dart
/// final calc = PrayerCalculator(
///   latitude: 30.0444, longitude: 31.2357, timezoneOffsetHours: 2,
/// );
/// final today = calc.calculate(DateTime.now());
/// final next = calc.nextPrayer(DateTime.now());
/// ```
class PrayerCalculator {
  PrayerCalculator({
    required this.latitude,
    required this.longitude,
    required this.timezoneOffsetHours,
    this.method = CalculationMethod.egyptian,
    this.madhab = AsrMadhab.shafi,
  }) {
    if (latitude < -90 || latitude > 90) {
      throw ArgumentError.value(
        latitude,
        'latitude',
        'يجب أن يكون بين -90 و90',
      );
    }
    if (longitude < -180 || longitude > 180) {
      throw ArgumentError.value(
        longitude,
        'longitude',
        'يجب أن يكون بين -180 و180',
      );
    }
    if (timezoneOffsetHours < -12 || timezoneOffsetHours > 14) {
      throw ArgumentError.value(
        timezoneOffsetHours,
        'timezoneOffsetHours',
        'يجب أن يكون بين -12 و14',
      );
    }
  }

  /// خط العرض بالدرجات (شمالًا موجب).
  final double latitude;

  /// خط الطول بالدرجات (شرقًا موجب).
  final double longitude;

  /// إزاحة المنطقة الزمنية عن UTC بالساعات (تقبل كسورًا مثل 5.5).
  final double timezoneOffsetHours;

  final CalculationMethod method;
  final AsrMadhab madhab;

  static const double _sunriseSunsetAngle = -0.833;

  /// مواقيت اليوم الذي يقع فيه [date] (يُستخدم تاريخه فقط).
  PrayerTimes calculate(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    // اليوم اليولياني عند منتصف الليل المحلي (بتوقيت UTC).
    final baseJulian =
        _julianDay(day.year, day.month, day.day) - timezoneOffsetHours / 24;

    final sunrise = _timeAtAltitude(
      baseJulian,
      _sunriseSunsetAngle,
      morning: true,
      guessHours: 6,
    );
    final maghrib = _timeAtAltitude(
      baseJulian,
      _sunriseSunsetAngle,
      morning: false,
      guessHours: 18,
    );
    final dhuhr = _solarNoon(baseJulian, guessHours: 12);
    final asr = _asrTime(baseJulian, guessHours: dhuhr + 3);

    // مدة الليل لبديل خطوط العرض العالية (من مغرب اليوم لشروقه التالي تقريبًا).
    final nightHours = 24 - (maghrib - sunrise);

    var fajr = _timeAtAltitudeOrNull(
      baseJulian,
      -method.fajrAngle,
      morning: true,
      guessHours: 5,
    );
    fajr ??= sunrise - (method.fajrAngle / 60) * nightHours;

    final double isha;
    final ishaMinutes = method.ishaMinutesAfterMaghrib;
    if (ishaMinutes != null) {
      isha = maghrib + ishaMinutes / 60;
    } else {
      final ishaAngle = method.ishaAngle!;
      isha =
          _timeAtAltitudeOrNull(
            baseJulian,
            -ishaAngle,
            morning: false,
            guessHours: 19.5,
          ) ??
          maghrib + (ishaAngle / 60) * nightHours;
    }

    DateTime at(double hours) =>
        day.add(Duration(minutes: (hours * 60).round()));

    return PrayerTimes(
      date: day,
      fajr: at(fajr),
      sunrise: at(sunrise),
      dhuhr: at(dhuhr),
      asr: at(asr),
      maghrib: at(maghrib),
      isha: at(isha),
      method: method,
      madhab: madhab,
    );
  }

  /// أول وقت قادم بعد [now]؛ وبعد العشاء يكون فجر الغد.
  ///
  /// الشروق داخل التسلسل افتراضيًا لأنه نهاية وقت الفجر، ويمكن استبعاده
  /// بـ[includeSunrise] = false فيكون القادم بعد الفجر هو الظهر.
  NextPrayer nextPrayer(DateTime now, {bool includeSunrise = true}) {
    final today = calculate(now);
    for (final entry in today.ordered) {
      if (!includeSunrise && entry.prayer == Prayer.sunrise) continue;
      if (entry.time.isAfter(now)) {
        return NextPrayer(
          prayer: entry.prayer,
          time: entry.time,
          isTomorrow: false,
        );
      }
    }
    final tomorrow = calculate(now.add(const Duration(days: 1)));
    return NextPrayer(
      prayer: Prayer.fajr,
      time: tomorrow.fajr,
      isTomorrow: true,
    );
  }

  /// منتصف النهار الشمسي بالساعات المحلية، مكررًا عند الوقت التقريبي.
  double _solarNoon(double baseJulian, {required double guessHours}) {
    var t = guessHours;
    for (var i = 0; i < 3; i++) {
      final sun = _sunPosition(baseJulian + t / 24);
      t = 12 - sun.equationOfTimeHours - longitude / 15 + timezoneOffsetHours;
    }
    return t;
  }

  /// وقت بلوغ الشمس [altitudeDeg] (سالب تحت الأفق)، أو null إن لم تبلغه
  /// في هذا اليوم أصلًا (خطوط عرض عالية).
  double? _timeAtAltitudeOrNull(
    double baseJulian,
    double altitudeDeg, {
    required bool morning,
    required double guessHours,
  }) {
    var t = guessHours;
    for (var i = 0; i < 3; i++) {
      final sun = _sunPosition(baseJulian + t / 24);
      final noon =
          12 - sun.equationOfTimeHours - longitude / 15 + timezoneOffsetHours;
      final cosHourAngle =
          (_sinDeg(altitudeDeg) -
              _sinDeg(sun.declinationDeg) * _sinDeg(latitude)) /
          (_cosDeg(sun.declinationDeg) * _cosDeg(latitude));
      if (cosHourAngle < -1 || cosHourAngle > 1) return null;
      final hourAngleHours = _acosDeg(cosHourAngle) / 15;
      t = morning ? noon - hourAngleHours : noon + hourAngleHours;
    }
    return t;
  }

  double _timeAtAltitude(
    double baseJulian,
    double altitudeDeg, {
    required bool morning,
    required double guessHours,
  }) {
    final t = _timeAtAltitudeOrNull(
      baseJulian,
      altitudeDeg,
      morning: morning,
      guessHours: guessHours,
    );
    if (t != null) return t;
    // شمس لا تشرق/لا تغرب هذا اليوم (قطبي): نثبّت عند الأفق بدل الانهيار،
    // والواجهة تعرض ما ينتج؛ الأماكن القطبية خارج نطاق الاستخدام المقصود.
    final sun = _sunPosition(baseJulian + guessHours / 24);
    final noon =
        12 - sun.equationOfTimeHours - longitude / 15 + timezoneOffsetHours;
    final cosHourAngle =
        ((_sinDeg(altitudeDeg) -
                    _sinDeg(sun.declinationDeg) * _sinDeg(latitude)) /
                (_cosDeg(sun.declinationDeg) * _cosDeg(latitude)))
            .clamp(-1.0, 1.0);
    final hourAngleHours = _acosDeg(cosHourAngle) / 15;
    return morning ? noon - hourAngleHours : noon + hourAngleHours;
  }

  double _asrTime(double baseJulian, {required double guessHours}) {
    var t = guessHours;
    for (var i = 0; i < 3; i++) {
      final sun = _sunPosition(baseJulian + t / 24);
      // ارتفاع الشمس حين يساوي الظلُّ المعاملَ مضافًا لظل الزوال.
      final altitudeDeg = _atanDeg(
        1 /
            (madhab.shadowFactor +
                _tanDeg((latitude - sun.declinationDeg).abs())),
      );
      final noon =
          12 - sun.equationOfTimeHours - longitude / 15 + timezoneOffsetHours;
      final cosHourAngle =
          ((_sinDeg(altitudeDeg) -
                      _sinDeg(sun.declinationDeg) * _sinDeg(latitude)) /
                  (_cosDeg(sun.declinationDeg) * _cosDeg(latitude)))
              .clamp(-1.0, 1.0);
      t = noon + _acosDeg(cosHourAngle) / 15;
    }
    return t;
  }
}

class _SunPosition {
  const _SunPosition(this.declinationDeg, this.equationOfTimeHours);

  final double declinationDeg;
  final double equationOfTimeHours;
}

/// موضع الشمس عند يوم يولياني [julianDay] (بتوقيت UTC).
_SunPosition _sunPosition(double julianDay) {
  final d = julianDay - 2451545.0; // أيام منذ J2000
  final meanAnomaly = _fixAngle(357.529 + 0.98560028 * d);
  final meanLongitude = _fixAngle(280.459 + 0.98564736 * d);
  final eclipticLongitude = _fixAngle(
    meanLongitude +
        1.915 * _sinDeg(meanAnomaly) +
        0.020 * _sinDeg(2 * meanAnomaly),
  );
  final obliquity = 23.439 - 0.00000036 * d;
  final rightAscensionHours = _fixHour(
    _atan2Deg(
          _cosDeg(obliquity) * _sinDeg(eclipticLongitude),
          _cosDeg(eclipticLongitude),
        ) /
        15,
  );
  final declination = _asinDeg(_sinDeg(obliquity) * _sinDeg(eclipticLongitude));
  var equationOfTime = meanLongitude / 15 - rightAscensionHours;
  equationOfTime = _fixHour(equationOfTime + 12) - 12; // إلى المجال [-12, 12)
  return _SunPosition(declination, equationOfTime);
}

/// اليوم اليولياني عند 00:00 UTC من التاريخ الميلادي.
double _julianDay(int year, int month, int day) {
  var y = year;
  var m = month;
  if (m <= 2) {
    y -= 1;
    m += 12;
  }
  final a = y ~/ 100;
  final b = 2 - a + a ~/ 4;
  return (365.25 * (y + 4716)).floor() +
      (30.6001 * (m + 1)).floor() +
      day +
      b -
      1524.5;
}

double _fixAngle(double angle) => angle - 360 * (angle / 360).floor();
double _fixHour(double hour) => hour - 24 * (hour / 24).floor();

double _sinDeg(double deg) => math.sin(deg * math.pi / 180);
double _cosDeg(double deg) => math.cos(deg * math.pi / 180);
double _tanDeg(double deg) => math.tan(deg * math.pi / 180);
double _asinDeg(double x) => math.asin(x) * 180 / math.pi;
double _acosDeg(double x) => math.acos(x) * 180 / math.pi;
double _atanDeg(double x) => math.atan(x) * 180 / math.pi;
double _atan2Deg(double y, double x) => math.atan2(y, x) * 180 / math.pi;

/// تنسيق وقت بصيغة 12 ساعة عربية: `5:12 ص` / `6:21 م`.
/// English: `5:12 AM`. Indonesian convention is 24-hour with a dot
/// separator: `05.12` / `18.21` (no AM/PM suffix).
String formatPrayerTime(
  DateTime time, {
  bool english = false,
  AppLanguage? language,
}) {
  final minute = time.minute.toString().padLeft(2, '0');
  if (language == AppLanguage.id) {
    final hour = time.hour.toString().padLeft(2, '0');
    return '$hour.$minute';
  }
  final isEnglish = language != null ? language == AppLanguage.en : english;
  final suffix = isEnglish
      ? (time.hour < 12 ? 'AM' : 'PM')
      : (time.hour < 12 ? 'ص' : 'م');
  var hour = time.hour % 12;
  if (hour == 0) hour = 12;
  return '$hour:$minute $suffix';
}

/// تنسيق عدّ تنازلي: `1:23:45` (ساعات:دقائق:ثوانٍ).
String formatCountdown(Duration duration) {
  final total = duration.isNegative ? Duration.zero : duration;
  final hours = total.inHours;
  final minutes = (total.inMinutes % 60).toString().padLeft(2, '0');
  final seconds = (total.inSeconds % 60).toString().padLeft(2, '0');
  return '$hours:$minutes:$seconds';
}

/// ألوان بسيطة للويدجت، تُبنى من Palette التطبيق عند الربط،
/// وإن لم تُمرَّر أُخذت من ثيم Material الحالي.
class PrayerTimesPalette {
  const PrayerTimesPalette({
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
  });

  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;
}

/// بطاقة مواقيت اليوم عربيًا RTL مع الصلاة القادمة وعدّاد حي كل ثانية.
///
/// الربط في قسم العبادة (مثال القاهرة):
/// ```dart
/// PrayerTimesCard(latitude: 30.0444, longitude: 31.2357, locationName: 'القاهرة')
/// ```
/// وإن أردت ألوان Palette التطبيق مرّر [palette] مبنية منها؛ وبدونها تُستخدم
/// ألوان الثيم. المنطقة الزمنية افتراضيًا إزاحة جهاز المستخدم الحالية
/// (تشمل التوقيت الصيفي)، ويمكن تثبيتها بـ[timezoneOffsetHours].
class PrayerTimesCard extends StatefulWidget {
  const PrayerTimesCard({
    super.key,
    required this.latitude,
    required this.longitude,
    this.timezoneOffsetHours,
    this.method = CalculationMethod.egyptian,
    this.madhab = AsrMadhab.shafi,
    this.locationName,
    this.palette,
    this.clock,
  });

  final double latitude;
  final double longitude;

  /// null = إزاحة منطقة جهاز المستخدم الزمنية الآن.
  final double? timezoneOffsetHours;
  final CalculationMethod method;
  final AsrMadhab madhab;
  final String? locationName;
  final PrayerTimesPalette? palette;

  /// ساعة بديلة للاختبار؛ الافتراضي ساعة الجهاز.
  final DateTime Function()? clock;

  @override
  State<PrayerTimesCard> createState() => _PrayerTimesCardState();
}

class _PrayerTimesCardState extends State<PrayerTimesCard> {
  Timer? _timer;
  late DateTime _now;

  /// القسم مخفي خلف تبويب آخر (TickerMode مطفأ): لا إعادة بناء
  /// كل ثانية لعدّاد لا يراه أحد؛ الوقت يُقرأ من الساعة عند العودة.
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == _visible && (_timer != null) == visible) return;
    _visible = visible;
    if (visible) {
      _now = _readClock();
      _startTimer();
    } else {
      // إلغاء لا تخطي: لا مؤقت يعمل خلف تبويب آخر أصلًا.
      _timer?.cancel();
      _timer = null;
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = _readClock());
    });
  }

  DateTime _readClock() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _now = _readClock();
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette =
        widget.palette ??
        PrayerTimesPalette(
          surface: scheme.surface,
          primary: scheme.primary,
          accent: scheme.secondary,
          text: scheme.onSurface,
          muted: scheme.onSurfaceVariant,
        );

    final calculator = PrayerCalculator(
      latitude: widget.latitude,
      longitude: widget.longitude,
      timezoneOffsetHours:
          widget.timezoneOffsetHours ?? _now.timeZoneOffset.inMinutes / 60,
      method: widget.method,
      madhab: widget.madhab,
    );
    final times = calculator.calculate(_now);
    final next = calculator.nextPrayer(_now);
    final remaining = next.remainingAt(_now);

    final s = context.strings;
    return Directionality(
      textDirection: context.language.textDirection,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: palette.accent.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.schedule, color: palette.primary, size: 20),
                const SizedBox(width: 8),
                // Expanded/Flexible بدل Spacer: عند تكبير الخط يلتف
                // النص بدل أن يفيض الصف أفقيًا خارج البطاقة.
                Expanded(
                  child: Text(
                    widget.locationName == null
                        ? s.worshipPrayerTimes
                        : s.fmt(s.prayerTitleWithLocationTemplate, {
                            'location': widget.locationName!,
                          }),
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    widget.method.nameForLanguage(context.language),
                    textAlign: TextAlign.end,
                    style: TextStyle(color: palette.muted, fontSize: 13),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: palette.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      s.fmt(s.prayerNextTemplate, {
                        'name': next.prayer.nameForLanguage(context.language),
                        'tomorrow': next.isTomorrow
                            ? s.prayerTomorrowSuffix
                            : '',
                        'time': formatPrayerTime(
                          next.time,
                          language: context.language,
                        ),
                      }),
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      s.fmt(s.prayerRemainingTemplate, {
                        'countdown': formatCountdown(remaining),
                      }),
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: palette.primary,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            for (final entry in times.ordered)
              _PrayerRow(
                entry: entry,
                isNext: !next.isTomorrow && entry.prayer == next.prayer,
                palette: palette,
              ),
          ],
        ),
      ),
    );
  }
}

class _PrayerRow extends StatelessWidget {
  const _PrayerRow({
    required this.entry,
    required this.isNext,
    required this.palette,
  });

  final PrayerTimeEntry entry;
  final bool isNext;
  final PrayerTimesPalette palette;

  @override
  Widget build(BuildContext context) {
    final color = isNext ? palette.primary : palette.text;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: isNext
            ? palette.accent.withValues(alpha: 0.16)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          // أيقونة الصلاة التالية بـprimary لا accent الخام: على خلفية
          // accent الشفافة يهبط الذهبي في dawn تحت 3:1 كعنصر رسومي.
          ExcludeSemantics(
            child: Icon(
              isNext ? Icons.notifications_active : Icons.circle_outlined,
              size: 16,
              color: isNext ? palette.primary : palette.muted,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              entry.prayer.nameForLanguage(context.language),
              style: TextStyle(
                color: color,
                fontSize: 15,
                fontWeight: isNext ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              formatPrayerTime(entry.time, language: context.language),
              textAlign: TextAlign.end,
              style: TextStyle(
                color: color,
                fontSize: 15,
                fontWeight: isNext ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
