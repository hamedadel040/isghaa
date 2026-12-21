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
/// - أم القرى: العشاء بعد المغرب بـ90 دقيقة، و120 في رمضان. يُعرف
///   رمضان من التقويم الهجري الحسابي المدني (`hijri.dart`) لتاريخ
///   اليوم نفسه مع تصحيح الرؤية المحلية الذي يضبطه المستخدم في
///   صفحة الهجري ([PrayerCalculator.hijriOffsetDays])، فيبدأ/ينتهي
///   التمديد مع رمضان كما يراه بلده لا مع الحسابي وحده عند حدّي
///   الشهر. بلا تصحيح ممرَّر يبقى الحسابي وحده.
/// - خطوط العرض العالية: إن لم تبلغ الشمس زاوية الفجر/العشاء (شفق دائم)،
///   يُستخدم بديل «نسبة الزاوية من الليل» (angle-based) المعروف: الفجر قبل
///   الشروق بـ(الزاوية/60) من مدة الليل، والعشاء بعد المغرب بالمثل،
///   ويُعلَّم الوقت المعني تقديريًا في [PrayerTimes] لتنبّه الواجهة.
/// - النهار/الليل القطبي (لا شروق ولا غروب أصلًا هذا اليوم): لا توجد
///   مواقيت فلكية محلية، فتُحسب المواقيت تقديريًا عند خط عرض 48° بنفس
///   خط الطول والطريقة، وتُعلَّم كلها تقديرية ([PrayerTimes.polarEstimated])
///   مع تنبيه صريح في الواجهة لمراجعة جدول/مسجد محلي؛ هذا تقدير حسابي
///   معلن، لا اعتماد شرعي ولا ادعاء أنه المعتمد في ذلك المكان.
/// - خط التاريخ: أماكن مثل ساموا (خط طول ‎-171‎ وإزاحة ‎+13‎) تجعل
///   منتصف النهار الخام خارج [0,24)؛ تُزاح مواقيت اليوم كله بمضاعفات
///   24 ساعة حتى يقع الظهر داخل اليوم، وإلا ظهرت مواقيت الغد باسم اليوم.
/// - لا يُحسب أثر الارتفاع عن سطح البحر، وتُقرَّب النتائج لأقرب دقيقة؛ فقد
///   تختلف دقيقة أو دقيقتين عن الجداول الرسمية التي تضيف دقائق احتياط.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'hijri.dart';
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

  /// أم القرى (مكة): فجر 18.5°، عشاء بعد المغرب بـ90 دقيقة
  /// (120 في رمضان).
  ummAlQura(
    'أم القرى',
    'Umm al-Qura',
    'Ummul Qura',
    fajrAngle: 18.5,
    ishaMinutesAfterMaghrib: 90,
    ramadanIshaMinutesAfterMaghrib: 120,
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
  karachi('كراتشي', 'Karachi', 'Karachi', fajrAngle: 18, ishaAngle: 18),

  /// إندونيسيا (Kemenag): فجر 20°، عشاء 18°.
  indonesiaKemenag(
    'إندونيسيا (Kemenag)',
    'Indonesia (Kemenag)',
    'Indonesia (Kemenag)',
    fajrAngle: 20,
    ishaAngle: 18,
  ),

  /// ماليزيا (JAKIM): فجر 20°، عشاء 18°.
  malaysiaJakim(
    'ماليزيا (JAKIM)',
    'Malaysia (JAKIM)',
    'Malaysia (JAKIM)',
    fajrAngle: 20,
    ishaAngle: 18,
  ),

  /// تركيا (Diyanet): فجر 18°، عشاء 17°.
  turkeyDiyanet(
    'تركيا (Diyanet)',
    'Türkiye (Diyanet)',
    'Turki (Diyanet)',
    fajrAngle: 18,
    ishaAngle: 17,
  ),

  /// الإمارات: فجر 18.2°، عشاء 18.2°.
  uae('الإمارات', 'UAE', 'Uni Emirat Arab', fajrAngle: 18.2, ishaAngle: 18.2),

  /// الكويت: فجر 18°، عشاء 17.5°.
  kuwait('الكويت', 'Kuwait', 'Kuwait', fajrAngle: 18, ishaAngle: 17.5),

  /// قطر: فجر 18°، عشاء بعد المغرب بـ90 دقيقة.
  qatar('قطر', 'Qatar', 'Qatar', fajrAngle: 18, ishaMinutesAfterMaghrib: 90),

  /// سنغافورة: فجر 20°، عشاء 18°.
  singapore('سنغافورة', 'Singapore', 'Singapura', fajrAngle: 20, ishaAngle: 18),

  /// فرنسا (UOIF): فجر 12°، عشاء 12° (زاوية مخففة لخطوط العرض العالية).
  france(
    'فرنسا (UOIF)',
    'France (UOIF)',
    'Prancis (UOIF)',
    fajrAngle: 12,
    ishaAngle: 12,
  );

  const CalculationMethod(
    this.arabicName,
    this.englishName,
    this.indonesianName, {
    required this.fajrAngle,
    this.ishaAngle,
    this.ishaMinutesAfterMaghrib,
    this.ramadanIshaMinutesAfterMaghrib,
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

  /// دقائق العشاء بعد المغرب في رمضان إن اختلفت عن بقية السنة
  /// (أم القرى: 120)، أو null فتبقى [ishaMinutesAfterMaghrib].
  final int? ramadanIshaMinutesAfterMaghrib;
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
    this.fajrEstimated = false,
    this.asrEstimated = false,
    this.ishaEstimated = false,
    this.polarEstimated = false,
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

  /// الفجر ببديل نسبة الزاوية من الليل (الشمس لا تبلغ زاويته اليوم).
  final bool fajrEstimated;

  /// العصر تقديري (الشمس لا تبلغ ارتفاع ظله اليوم؛ وُضع منتصف
  /// ما بين الظهر والمغرب بدل وقت مستحيل/مساوٍ للظهر أو بعد المغرب).
  final bool asrEstimated;

  /// العشاء ببديل نسبة الزاوية من الليل.
  final bool ishaEstimated;

  /// نهار/ليل قطبي: لا شروق ولا غروب اليوم، فالمواقيت كلها تقديرية
  /// محسوبة عند خط عرض 48° (انظر توثيق الملف) لا مواقيت محلية فعلية.
  final bool polarEstimated;

  /// هل أي وقت معروض تقديري لا فلكي مباشر؟
  bool get isEstimated =>
      polarEstimated || fajrEstimated || asrEstimated || ishaEstimated;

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
    this.timezoneOffsetHoursForDate,
    this.hijriOffsetDays = 0,
  }) {
    // isFinite أولًا: مقارنات NaN كلها false فكان يمرّ ثم ينهار الحساب.
    if (!latitude.isFinite || latitude < -90 || latitude > 90) {
      throw ArgumentError.value(
        latitude,
        'latitude',
        'يجب أن يكون بين -90 و90',
      );
    }
    if (!longitude.isFinite || longitude < -180 || longitude > 180) {
      throw ArgumentError.value(
        longitude,
        'longitude',
        'يجب أن يكون بين -180 و180',
      );
    }
    if (!timezoneOffsetHours.isFinite ||
        timezoneOffsetHours < -12 ||
        timezoneOffsetHours > 14) {
      throw ArgumentError.value(
        timezoneOffsetHours,
        'timezoneOffsetHours',
        'يجب أن يكون بين -12 و14',
      );
    }
    // نفس سقف hijri.dart لتصحيح الرؤية: أيام معدودة لا سنة كاملة
    // تنقل رمضان لشهر آخر صامتة.
    if (hijriOffsetDays < -366 || hijriOffsetDays > 366) {
      throw ArgumentError.value(
        hijriOffsetDays,
        'hijriOffsetDays',
        'تصحيح الرؤية أيام معدودة، لا يتجاوز سنة',
      );
    }
  }

  /// خط العرض بالدرجات (شمالًا موجب).
  final double latitude;

  /// خط الطول بالدرجات (شرقًا موجب).
  final double longitude;

  /// إزاحة المنطقة الزمنية عن UTC بالساعات (تقبل كسورًا مثل 5.5).
  /// تُستخدم لكل يوم ما لم يُمرَّر [timezoneOffsetHoursForDate].
  final double timezoneOffsetHours;

  /// إزاحة كل يوم على حدة إن اختلفت داخل النطاق المحسوب (انتقال
  /// التوقيت الصيفي بين اليوم وغدٍ): بدونه كان فجر غدٍ المعروض
  /// مساء يوم ما قبل الانتقال يُحسب بإزاحة اليوم فينزاح ساعة عن
  /// وقته الفعلي وعدّه التنازلي، بينما الإشعارات صحيحة. تُستدعى
  /// بتاريخ اليوم المطلوب (منتصف ليله المحلي) وتُتحقق قيمتها
  /// كالإزاحة الثابتة.
  final double Function(DateTime date)? timezoneOffsetHoursForDate;

  double _offsetFor(DateTime day) {
    final offset = timezoneOffsetHoursForDate?.call(day) ?? timezoneOffsetHours;
    if (!offset.isFinite || offset < -12 || offset > 14) {
      throw ArgumentError.value(
        offset,
        'timezoneOffsetHoursForDate',
        'يجب أن يكون بين -12 و14',
      );
    }
    return offset;
  }

  final CalculationMethod method;
  final AsrMadhab madhab;

  /// تصحيح الرؤية المحلية (±يوم عادة) بنفس معنى
  /// `hijriFromGregorian(offsetDays:)`: يُضاف للتاريخ الميلادي قبل
  /// تحديد الشهر الهجري، فيحكم تمديد عشاء أم القرى في رمضان
  /// (90 ← 120 دقيقة) عند حدّي الشهر. لا أثر له في بقية الطرق.
  final int hijriOffsetDays;

  /// خط الطول مكافئًا (بمضاعفات 360°) قرب خط زوال المنطقة الزمنية.
  /// ساموا خط طولها ‎-171‎ وإزاحتها ‎+13‎ (خط زوال ‎195‎): بلا هذا
  /// التطبيع يقع الظهر الخام عند 36 ساعة ويُقيَّم موضع الشمس بيوم
  /// مختلف عن اليوم المعروض؛ به يصير خط الطول الفعّال ‎189‎ والظهر
  /// داخل اليوم وموضع الشمس عند لحظته الصحيحة.
  double _effectiveLongitudeFor(double offsetHours) {
    var lon = longitude;
    while (lon - 15 * offsetHours > 180) {
      lon -= 360;
    }
    while (lon - 15 * offsetHours <= -180) {
      lon += 360;
    }
    return lon;
  }

  static const double _sunriseSunsetAngle = -0.833;

  /// مواقيت اليوم الذي يقع فيه [date] (يُستخدم تاريخه فقط).
  PrayerTimes calculate(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    final local = _dayHours(day, latitude);
    if (local != null) return _toTimes(day, local, polarEstimated: false);
    // نهار/ليل قطبي: لا شروق ولا غروب اليوم عند خط العرض هذا، فأي
    // «وقت» محلي مختلق (شروق=مغرب=ظهر كما كان التثبيت القديم ينتج)
    // كذبٌ على المستخدم. البديل المعلن: نفس الحساب عند خط عرض 48°
    // بنفس خط الطول/الطريقة/المذهب، معلَّمًا تقديريًا بالكامل.
    final cappedLatitude = latitude.isNegative ? -48.0 : 48.0;
    final estimated = _dayHours(day, cappedLatitude);
    // عند 48° الشمس تشرق وتغرب كل يوم من السنة، فلا يرجع null.
    return _toTimes(day, estimated!, polarEstimated: true);
  }

  PrayerTimes _toTimes(
    DateTime day,
    _DayHours hours, {
    required bool polarEstimated,
  }) {
    // خط التاريخ: إزاحة اليوم كله بمضاعفات 24 حتى يقع الظهر في
    // [0,24). بدونها ساموا/كيريباتي/تشاتام تظهر مواقيتها بعد يوم
    // كامل (ظهر 36:25) والعدّ التنازلي والإشعارات تنكسر.
    final shift = -24 * (hours.dhuhr / 24).floor();
    // بناء بوقت الحائط لا بإضافة Duration لمنتصف الليل: في يوم
    // انتقال التوقيت الصيفي إضافة 5 ساعات لمنتصف الليل تعطي
    // 6 صباحًا حائطيًا، فينزاح كل وقت بعد الانتقال ساعة كاملة.
    // مُنشئ DateTime بتجاوز الدقائق يطبّع التاريخ ويحفظ الحائط.
    DateTime at(double h) =>
        DateTime(day.year, day.month, day.day, 0, ((h + shift) * 60).round());
    // التقريب لأقرب دقيقة قد يساوي وقتين متتاليين رغم ترتيبهما
    // الخام الصارم: شتاء خطوط العرض العالية يقع العصر بعد الظهر
    // بثوانٍ فيُعرضان الدقيقة نفسها ويتزامن إشعاراهما. الترتيب
    // الصارم بعد التقريب بدفع اللاحق دقيقة واحدة عند التصادم
    // فقط، داخل حدود دقة العرض المعلنة (دقيقة أو دقيقتين).
    final rounded = [
      at(hours.fajr),
      at(hours.sunrise),
      at(hours.dhuhr),
      at(hours.asr),
      at(hours.maghrib),
      at(hours.isha),
    ];
    for (var i = 1; i < rounded.length; i++) {
      if (!rounded[i].isAfter(rounded[i - 1])) {
        final prev = rounded[i - 1];
        rounded[i] = DateTime(
          prev.year,
          prev.month,
          prev.day,
          prev.hour,
          prev.minute + 1,
        );
      }
    }
    return PrayerTimes(
      date: day,
      fajr: rounded[0],
      sunrise: rounded[1],
      dhuhr: rounded[2],
      asr: rounded[3],
      maghrib: rounded[4],
      isha: rounded[5],
      method: method,
      madhab: madhab,
      fajrEstimated: hours.fajrEstimated,
      asrEstimated: hours.asrEstimated,
      ishaEstimated: hours.ishaEstimated,
      polarEstimated: polarEstimated,
    );
  }

  /// ساعات اليوم الخام عند [lat]، أو null إن لم تشرق الشمس أو لم
  /// تغرب اليوم (قطبي) فلا يوم محلي أصلًا.
  _DayHours? _dayHours(DateTime day, double lat) {
    final offsetHours = _offsetFor(day);
    // اليوم اليولياني عند منتصف الليل المحلي (بتوقيت UTC).
    final baseJulian =
        _julianDay(day.year, day.month, day.day) - offsetHours / 24;

    final sunrise = _timeAtAltitudeOrNull(
      baseJulian,
      lat,
      _sunriseSunsetAngle,
      morning: true,
      guessHours: 6,
      offsetHours: offsetHours,
    );
    final maghrib = _timeAtAltitudeOrNull(
      baseJulian,
      lat,
      _sunriseSunsetAngle,
      morning: false,
      guessHours: 18,
      offsetHours: offsetHours,
    );
    if (sunrise == null || maghrib == null || maghrib <= sunrise) {
      return null;
    }
    final dhuhr = _solarNoon(
      baseJulian,
      guessHours: 12,
      offsetHours: offsetHours,
    );
    if (dhuhr <= sunrise || dhuhr >= maghrib) return null;

    // العصر: إن لم تبلغ الشمس ارتفاع ظله (شتاء خطوط عالية) فالبديل
    // المعلن منتصف الظهر–المغرب معلَّمًا تقديريًا، لا تثبيت عند الظهر
    // أو بعد المغرب كما كان clamp يفعل.
    var asrEstimated = false;
    var asr = _asrTimeOrNull(
      baseJulian,
      lat,
      guessHours: dhuhr + 3,
      offsetHours: offsetHours,
    );
    if (asr == null || asr <= dhuhr || asr >= maghrib) {
      asr = dhuhr + (maghrib - dhuhr) / 2;
      asrEstimated = true;
    }

    // مدة الليل لبديل خطوط العرض العالية.
    final nightHours = 24 - (maghrib - sunrise);

    var fajrEstimated = false;
    var fajr = _timeAtAltitudeOrNull(
      baseJulian,
      lat,
      -method.fajrAngle,
      morning: true,
      guessHours: 5,
      offsetHours: offsetHours,
    );
    if (fajr == null) {
      fajr = sunrise - (method.fajrAngle / 60) * nightHours;
      fajrEstimated = true;
    }

    var ishaEstimated = false;
    final double isha;
    // تمديد رمضان (أم القرى 90 ← 120) بتاريخ اليوم الحسابي مع
    // تصحيح الرؤية المحلية؛ ما قبل مبدأ التقويم الهجري (بعد
    // التصحيح) لا رمضان فيه فلا تمديد ولا استثناء.
    final ramadanMinutes = method.ramadanIshaMinutesAfterMaghrib;
    final ishaMinutes =
        ramadanMinutes != null &&
            gregorianToJdn(day.year, day.month, day.day) + hijriOffsetDays >=
                hijriEpochJdn &&
            hijriFromGregorian(day, offsetDays: hijriOffsetDays).month == 9
        ? ramadanMinutes
        : method.ishaMinutesAfterMaghrib;
    if (ishaMinutes != null) {
      isha = maghrib + ishaMinutes / 60;
    } else {
      final ishaAngle = method.ishaAngle!;
      final byAngle = _timeAtAltitudeOrNull(
        baseJulian,
        lat,
        -ishaAngle,
        morning: false,
        guessHours: 19.5,
        offsetHours: offsetHours,
      );
      if (byAngle == null) {
        isha = maghrib + (ishaAngle / 60) * nightHours;
        ishaEstimated = true;
      } else {
        isha = byAngle;
      }
    }

    // حارس أخير: ترتيب صارم وإلا فاليوم غير صالح للعرض كما هو.
    final ordered = [fajr, sunrise, dhuhr, asr, maghrib, isha];
    for (var i = 1; i < ordered.length; i++) {
      if (!ordered[i].isFinite || ordered[i] <= ordered[i - 1]) return null;
    }
    return _DayHours(
      fajr: fajr,
      sunrise: sunrise,
      dhuhr: dhuhr,
      asr: asr,
      maghrib: maghrib,
      isha: isha,
      fajrEstimated: fajrEstimated,
      asrEstimated: asrEstimated,
      ishaEstimated: ishaEstimated,
    );
  }

  /// أول وقت قادم بعد [now]؛ وبعد العشاء يكون فجر الغد.
  ///
  /// الشروق داخل التسلسل افتراضيًا لأنه نهاية وقت الفجر، ويمكن استبعاده
  /// بـ[includeSunrise] = false فيكون القادم بعد الفجر هو الظهر.
  /// عشاء الأمس إن وقع بعد منتصف الليل (خطوط عالية صيفًا) يبقى مرشحًا
  /// قادمًا بعد منتصف الليل، لكن القادم هو الأقرب زمنيًا دائمًا:
  /// بعشاءٍ ثابت المدة بعد المغرب (أم القرى/قطر) وليلة قصيرة جدًا قد
  /// يقع عشاء الأمس *بعد* فجر اليوم، فمسح أمس أولًا كان يقفز فوق
  /// الفجر الأقرب ويعدّ للعشاء. لذلك تُجمع مرشحات أمس واليوم وغدٍ
  /// ويُختار أقربها بعد [now].
  NextPrayer nextPrayer(DateTime now, {bool includeSunrise = true}) {
    // تواريخ تقويمية لا ±24 ساعة: حول انتقال التوقيت الصيفي اليوم
    // 23 أو 25 ساعة، فطرح Duration قد يقفز فوق أمس كله أو يكرره.
    PrayerTimeEntry? nearest;
    for (final dayOffset in const [-1, 0, 1]) {
      final times = calculate(
        DateTime(now.year, now.month, now.day + dayOffset),
      );
      for (final entry in times.ordered) {
        if (!includeSunrise && entry.prayer == Prayer.sunrise) continue;
        if (!entry.time.isAfter(now)) continue;
        // تعادل دقيقة واحدة: الأسبق في ترتيب الأيام/الصلوات يكسب.
        if (nearest == null || entry.time.isBefore(nearest.time)) {
          nearest = entry;
        }
      }
    }
    // غدٌ فيه دائمًا مواقيت بعد الآن، فلا يبقى nearest فارغًا.
    final entry = nearest!;
    return NextPrayer(
      prayer: entry.prayer,
      time: entry.time,
      isTomorrow:
          entry.time.day != now.day ||
          entry.time.month != now.month ||
          entry.time.year != now.year,
    );
  }

  /// منتصف النهار الشمسي بالساعات المحلية، مكررًا عند الوقت التقريبي.
  double _solarNoon(
    double baseJulian, {
    required double guessHours,
    required double offsetHours,
  }) {
    var t = guessHours;
    for (var i = 0; i < 3; i++) {
      final sun = _sunPosition(baseJulian + t / 24);
      t =
          12 -
          sun.equationOfTimeHours -
          _effectiveLongitudeFor(offsetHours) / 15 +
          offsetHours;
    }
    return t;
  }

  /// وقت بلوغ الشمس [altitudeDeg] (سالب تحت الأفق) عند خط عرض [lat]،
  /// أو null إن لم تبلغه في هذا اليوم أصلًا (خطوط عرض عالية/قطبية).
  double? _timeAtAltitudeOrNull(
    double baseJulian,
    double lat,
    double altitudeDeg, {
    required bool morning,
    required double guessHours,
    required double offsetHours,
  }) {
    var t = guessHours;
    for (var i = 0; i < 3; i++) {
      final sun = _sunPosition(baseJulian + t / 24);
      final noon =
          12 -
          sun.equationOfTimeHours -
          _effectiveLongitudeFor(offsetHours) / 15 +
          offsetHours;
      final cosHourAngle =
          (_sinDeg(altitudeDeg) - _sinDeg(sun.declinationDeg) * _sinDeg(lat)) /
          (_cosDeg(sun.declinationDeg) * _cosDeg(lat));
      // هامش عددي ضئيل فقط؛ ما عداه «لا تبلغه الشمس» بصدق لا clamp.
      if (!cosHourAngle.isFinite ||
          cosHourAngle < -1 - 1e-9 ||
          cosHourAngle > 1 + 1e-9) {
        return null;
      }
      final hourAngleHours = _acosDeg(cosHourAngle.clamp(-1.0, 1.0)) / 15;
      t = morning ? noon - hourAngleHours : noon + hourAngleHours;
    }
    return t.isFinite ? t : null;
  }

  /// وقت العصر، أو null إن لم تبلغ الشمس ارتفاع الظل اليوم.
  double? _asrTimeOrNull(
    double baseJulian,
    double lat, {
    required double guessHours,
    required double offsetHours,
  }) {
    var t = guessHours;
    for (var i = 0; i < 3; i++) {
      final sun = _sunPosition(baseJulian + t / 24);
      // ارتفاع الشمس حين يساوي الظلُّ المعاملَ مضافًا لظل الزوال.
      // المقام غير الموجب يعني |خط العرض − الميل| تجاوز 90° تقريبًا:
      // صيغة الظل تنقلب إشارتها وتنتج عصرًا قبل الظهر/بعد المغرب.
      final denominator =
          madhab.shadowFactor + _tanDeg((lat - sun.declinationDeg).abs());
      if (!denominator.isFinite || denominator <= 0) return null;
      final altitudeDeg = _atanDeg(1 / denominator);
      final noon =
          12 -
          sun.equationOfTimeHours -
          _effectiveLongitudeFor(offsetHours) / 15 +
          offsetHours;
      final cosHourAngle =
          (_sinDeg(altitudeDeg) - _sinDeg(sun.declinationDeg) * _sinDeg(lat)) /
          (_cosDeg(sun.declinationDeg) * _cosDeg(lat));
      if (!cosHourAngle.isFinite ||
          cosHourAngle < -1 - 1e-9 ||
          cosHourAngle > 1 + 1e-9) {
        return null;
      }
      t = noon + _acosDeg(cosHourAngle.clamp(-1.0, 1.0)) / 15;
    }
    return t.isFinite ? t : null;
  }
}

/// ساعات يوم خام قبل التحويل إلى [DateTime] وإزاحة خط التاريخ.
class _DayHours {
  const _DayHours({
    required this.fajr,
    required this.sunrise,
    required this.dhuhr,
    required this.asr,
    required this.maghrib,
    required this.isha,
    required this.fajrEstimated,
    required this.asrEstimated,
    required this.ishaEstimated,
  });

  final double fajr;
  final double sunrise;
  final double dhuhr;
  final double asr;
  final double maghrib;
  final double isha;
  final bool fajrEstimated;
  final bool asrEstimated;
  final bool ishaEstimated;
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

/// تنسيق وقت بصيغة 12 ساعة عربية: `٥:١٢ ص` / `٦:٢١ م` (أرقام
/// عربية مشرقية كسياسة الواجهة العربية، terminology §6؛ الوقت
/// ليس من استثناءات الأرقام الغربية).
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
  final text = '$hour:$minute $suffix';
  // نص جاهز يمرّ حرفيًا عبر fmt/trf فلا يُوطَّن تلقائيًا؛
  // التوطين هنا حتى لا تسرّب الأرقام الغربية إلى البطاقة
  // والإشعارات العربية.
  return isEnglish ? text : AppLanguage.ar.digits(text);
}

/// تنسيق عدّ تنازلي: `1:23:45` (ساعات:دقائق:ثوانٍ)، وبأرقام
/// عربية مشرقية عند تمرير لغة الواجهة العربية.
String formatCountdown(Duration duration, {AppLanguage? language}) {
  final total = duration.isNegative ? Duration.zero : duration;
  final hours = total.inHours;
  final minutes = (total.inMinutes % 60).toString().padLeft(2, '0');
  final seconds = (total.inSeconds % 60).toString().padLeft(2, '0');
  final text = '$hours:$minutes:$seconds';
  return language == null ? text : language.digits(text);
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
    this.hijriOffsetDays = 0,
    this.locationName,
    this.palette,
    this.clock,
    this.bellEnabled,
    this.onBellChanged,
  });

  final double latitude;
  final double longitude;

  /// null = إزاحة منطقة جهاز المستخدم الزمنية الآن.
  final double? timezoneOffsetHours;
  final CalculationMethod method;
  final AsrMadhab madhab;

  /// تصحيح الرؤية المحلية لتمديد عشاء أم القرى في رمضان؛
  /// انظر [PrayerCalculator.hijriOffsetDays].
  final int hijriOffsetDays;
  final String? locationName;
  final PrayerTimesPalette? palette;

  /// ساعة بديلة للاختبار؛ الافتراضي ساعة الجهاز.
  final DateTime Function()? clock;

  /// جرس كل صلاة في قائمتها كما في ختمة: حالة التنبيه لكل
  /// صلاة وتبديلها من صفها نفسه. غيابهما يخفي الأجراس.
  final Map<Prayer, bool>? bellEnabled;
  final void Function(Prayer prayer, bool enabled)? onBellChanged;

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

    final PrayerCalculator calculator;
    try {
      calculator = PrayerCalculator(
        latitude: widget.latitude,
        longitude: widget.longitude,
        timezoneOffsetHours:
            widget.timezoneOffsetHours ?? _now.timeZoneOffset.inMinutes / 60,
        // بلا إزاحة مثبتة: إزاحة ظهر كل يوم مطلوب، ففجر غدٍ بعد
        // انتقال التوقيت الصيفي الليلة يُعرض ويُعدّ بإزاحته هو لا
        // بإزاحة اليوم (نفس ما تفعله الإشعارات بـcalculatorForDate).
        timezoneOffsetHoursForDate: widget.timezoneOffsetHours != null
            ? null
            : (date) =>
                  DateTime(
                    date.year,
                    date.month,
                    date.day,
                    12,
                  ).timeZoneOffset.inMinutes /
                  60,
        method: widget.method,
        madhab: widget.madhab,
        hijriOffsetDays: widget.hijriOffsetDays,
      );
    } on ArgumentError {
      // إحداثيات غير صالحة (NaN/خارج الحدود): رسالة صادقة بدل انهيار
      // الواجهة أو مواقيت مختلقة.
      return Directionality(
        textDirection: context.language.textDirection,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.accent.withValues(alpha: 0.35)),
          ),
          child: Text(
            'تعذّر حساب المواقيت: الإحداثيات غير صالحة. اختر مدينة أو صحّح خطي العرض والطول.'
                .tr(context.language),
            style: TextStyle(color: palette.text, fontSize: 15),
          ),
        ),
      );
    }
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
                        'countdown': formatCountdown(
                          remaining,
                          language: context.language,
                        ),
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
            if (times.isEstimated) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, color: palette.primary, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      (times.polarEstimated
                              ? 'الشمس لا تشرق أو لا تغرب اليوم في هذا المكان (نهار/ليل قطبي)، فالمواقيت المعروضة تقديرية محسوبة عند خط عرض 48°. راجع جدول أو مسجدًا محليًا لما يُعمل به عندكم.'
                              : 'بعض المواقيت تقديرية اليوم لأن الشمس لا تبلغ زاوية الفجر/العشاء أو ارتفاع العصر في خط العرض هذا (حُسبت بنسبة من الليل/منتصف النهار). راجع جدولًا محليًا عند الحاجة.')
                          .tr(context.language),
                      style: TextStyle(color: palette.muted, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ],
            for (final entry in times.ordered)
              _PrayerRow(
                bellEnabled: widget.bellEnabled?[entry.prayer],
                onBellChanged: widget.onBellChanged == null
                    ? null
                    : (enabled) => widget.onBellChanged!(entry.prayer, enabled),
                entry: entry,
                // الوقت نفسه لا الاسم وحده: بعد منتصف الليل في خطوط
                // عالية قد يكون القادم مغرب/عشاء الأمس، فلا تُميَّز
                // صلاة اليوم التي تحمل الاسم نفسه بعد ساعات.
                isNext: entry.prayer == next.prayer && entry.time == next.time,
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
    this.bellEnabled,
    this.onBellChanged,
  });

  final PrayerTimeEntry entry;
  final bool isNext;
  final PrayerTimesPalette palette;
  final bool? bellEnabled;
  final ValueChanged<bool>? onBellChanged;

  @override
  Widget build(BuildContext context) {
    final color = isNext ? palette.primary : palette.text;
    final row = Container(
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
          if (bellEnabled != null && onBellChanged != null)
            IconButton(
              key: ValueKey('prayer-bell-${entry.prayer.name}'),
              tooltip: entry.prayer.nameForLanguage(context.language),
              icon: Icon(
                bellEnabled!
                    ? Icons.notifications_active
                    : Icons.notifications_off_outlined,
                size: 20,
                color: bellEnabled! ? palette.primary : palette.muted,
              ),
              onPressed: () => onBellChanged!(!bellEnabled!),
            ),
        ],
      ),
    );
    if (!isNext) return row;
    // مع جرس قابل للضغط لا تُستثنى دلالات الصف كلها وإلا
    // اختفى الجرس عن قارئ الشاشة في صف الصلاة القادمة وحده.
    if (bellEnabled != null && onBellChanged != null) return row;
    // التمييز كان لونًا وخطًا عريضًا وأيقونة مستثناة دلاليًا،
    // فصف القادمة عند قارئ الشاشة كأي صف. التسمية بنفس قالب
    // بانر «القادمة» المترجم، بلا نص جديد.
    final s = context.strings;
    return Semantics(
      container: true,
      label: s.fmt(s.prayerNextTemplate, {
        'name': entry.prayer.nameForLanguage(context.language),
        'tomorrow': '',
        'time': formatPrayerTime(entry.time, language: context.language),
      }),
      child: ExcludeSemantics(child: row),
    );
  }
}
