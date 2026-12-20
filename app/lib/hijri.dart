/// التقويم الهجري المحلي لتطبيق «إصغاء» — تحويل ميلادي↔هجري ومناسبات
/// وعدّ تنازلي لرمضان وورد ختمة رمضاني، كله على الجهاز بلا إنترنت
/// وبلا أي حزم خارجية. هذا الملف نقي (لا يستورد Flutter)؛ الواجهة في
/// `hijri_page.dart`.
///
/// ## الخوارزمية: الحسابي المدني (Tabular / Civil Islamic Calendar)
///
/// اخترنا الحسابي المدني لا أم القرى لسبب منهجي واضح: أم القرى تقويم
/// فلكي بجداول منشورة شهرًا بشهر (لا صيغة مغلقة تمدّها)، فتنفيذه بأمانة
/// يتطلب تضمين جدول رسمي مرخّص المصدر، وهو غير متوفر في المشروع بعد.
/// أما الحسابي المدني فصيغة حسابية مغلقة قابلة للعكس لأي سنة، وهي
/// نفسها `islamic-civil` في Unicode/ICU و«الخوارزمية الكويتية» في
/// كثير من البرمجيات.
///
/// قواعده الموثقة:
/// - المبدأ (epoch): 1 محرم 1هـ = رقم اليوم اليولياني JDN 1948440،
///   الموافق الجمعة 19 يوليو 622م بالتقويم الميلادي الاستباقي
///   (16 يوليو 622 باليولياني).
/// - الشهور تتناوب 30/29: الفردية 30 والزوجية 29، إلا ذا الحجة
///   (الشهر 12) فيصير 30 في السنة الكبيسة. فرجب ورمضان دائمًا 30
///   حسابيًا، وإن كان رمضان الواقعي 29 أو 30 بالرؤية.
/// - السنة 354 يومًا، و355 في الكبيسة. الكبيسة 11 سنة في كل دورة
///   30 سنة، مواضعها في الدورة: 2، 5، 7، 10، 13، 16، 18، 21، 24،
///   26، 29؛ أي السنة `y` كبيسة إذا `((11y + 14) mod 30) < 11`.
///   مجموع الدورة 10631 يومًا.
/// - التحويل يمر برقم اليوم اليولياني JDN (عدّ متصل للأيام):
///   `JDN = 1948440 + 354(y-1) + floor((3 + 11y)/30)
///          + ceil(29.5(m-1)) + (d-1)`
///   حيث الحد الثاني يعدّ أيام الكبس في السنوات التامة، والثالث أيام
///   الشهور التامة داخل السنة. والعكس بتقدير السنة من
///   `floor((30n + 10646)/10631)` حيث `n = JDN - 1948440` ثم تصحيح
///   بحدّي السنة والشهر (حلقات ضبط لا تتجاوز خطوة عمليًا).
/// - الميلادي→JDN بصيغة Fliegel–Van Flandern (1968) الصحيحة،
///   وJDN→ميلادي بإزاحة أيام من مرساة موثقة: 2000-01-01 = JDN 2451545.
///
/// مصادر التوثيق (اطُّلع عليها عند كتابة هذا الملف):
/// - OEIS A350539: المبدأ JDN 1948440، أطوال الشهور، دورة 10631 يومًا،
///   مواضع الكبس، وصيغة JDN العامة. https://oeis.org/A350539/internal
/// - شرح الصيغة نفسها وحدّيها: https://dashcalculator.com/calculators/hijri-calendar-converter
///   و https://www.mega-calculator.com/everyday-life/hijri-date-converter/
/// - Fliegel–Van Flandern للميلادي→JDN:
///   https://en.wikibooks.org/wiki/Algorithm_Implementation/Date_and_time/Conversion_of_a_Gregorian_date_to_a_Julian_date
/// - الفرق بين أم القرى والحسابي والرؤية:
///   https://hijriconv.app/guides/umm-al-qura-vs-tabular-vs-moon-sighting/
/// - تواريخ المناسبات الثابتة بالهجري (مع تنبيهات «على المشهور»):
///   https://thehijri.com/islamic-events/
///
/// ## حدّ الصدق: قد يفرق يومًا عن أم القرى وعن الرؤية
///
/// هذا تقويم حسابي للتنظيم والتخطيط، لا إعلان شرعي. بدايات الشهور
/// الواقعية — وخاصة رمضان وشوال وذي الحجة — تثبت بالرؤية وإعلان
/// الجهة المختصة في بلد المستخدم، وقد تتقدم أو تتأخر يومًا عن هذا
/// الحساب، وكذلك قد يفرق عن أم القرى بيوم في شهور كثيرة (مثال موثق
/// في الاختبارات: 1 محرم 1446 حسابيًا 8 يوليو 2024 بينما أم القرى
/// 7 يوليو). لذلك تقبل الدوال `offsetDays` (بسقف سنة) لتصحيح محلي ±يوم يضبطه
/// المستخدم على رؤية بلده، وتعرض الواجهة التنبيه صراحة. ويُلاحظ أن
/// اليوم الهجري شرعًا يبدأ بالمغرب، بينما هذا التحويل المدني يبدّل
/// التاريخ عند منتصف الليل المحلي.
///
/// التواريخ الميلادية المرجعة [DateTime] بتوقيت UTC عند منتصف الليل
/// (تاريخ فقط) حتى لا يعبث التوقيت الصيفي بفروق الأيام؛ والمدخلات
/// تُقرأ بسنتها وشهرها ويومها كما هي في توقيت المستخدم المحلي.
library;

/// Arabic-Indic digits (٠١٢٣) for Arabic date/countdown labels
/// (terminology §6). Local copy: this file stays pure Dart and
/// must not import i18n.dart (which imports Flutter).
String _arabicDigits(int value) {
  const digits = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
  return '$value'.replaceAllMapped(
    RegExp(r'[0-9]'),
    (m) => digits[int.parse(m.group(0)!)],
  );
}

/// رقم اليوم اليولياني لمبدأ التقويم: 1 محرم 1هـ.
const int hijriEpochJdn = 1948440;

/// مرساة موثقة لعكس JDN إلى ميلادي: 2000-01-01 = JDN 2451545.
const int _anchorJdn = 2451545;
final DateTime _anchorGregorian = DateTime.utc(2000, 1, 1);

/// أسماء الشهور الهجرية بالترتيب (الفهرس 0 = محرم).
const List<String> hijriMonthNames = [
  'محرم',
  'صفر',
  'ربيع الأول',
  'ربيع الآخر',
  'جمادى الأولى',
  'جمادى الآخرة',
  'رجب',
  'شعبان',
  'رمضان',
  'شوال',
  'ذو القعدة',
  'ذو الحجة',
];

/// أسماء الشهور الميلادية بالعربية (الفهرس 0 = يناير).
const List<String> gregorianMonthNamesArabic = [
  'يناير',
  'فبراير',
  'مارس',
  'أبريل',
  'مايو',
  'يونيو',
  'يوليو',
  'أغسطس',
  'سبتمبر',
  'أكتوبر',
  'نوفمبر',
  'ديسمبر',
];

/// أسماء أيام الأسبوع بالعربية بمفتاح [DateTime.weekday] (1=الاثنين).
const List<String> weekdayNamesArabic = [
  '',
  'الاثنين',
  'الثلاثاء',
  'الأربعاء',
  'الخميس',
  'الجمعة',
  'السبت',
  'الأحد',
];

/// Hijri month names in English (transliterated), index 0 = Muharram.
/// This file stays pure Dart, so localized formatters take an [english]
/// flag instead of the UI language enum; the page maps its language to it.
const List<String> hijriMonthNamesEnglish = [
  'Muharram',
  'Safar',
  "Rabi' al-awwal",
  "Rabi' al-thani",
  'Jumada al-ula',
  'Jumada al-akhirah',
  'Rajab',
  "Sha'ban",
  'Ramadan',
  'Shawwal',
  "Dhu al-Qa'dah",
  'Dhu al-Hijjah',
];

/// Gregorian month names in English (index 0 = January).
const List<String> gregorianMonthNamesEnglish = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// Hijri month names in Indonesian (standard Kemenag spelling),
/// index 0 = Muharam.
const List<String> hijriMonthNamesIndonesian = [
  'Muharam',
  'Safar',
  'Rabiulawal',
  'Rabiulakhir',
  'Jumadilawal',
  'Jumadilakhir',
  'Rajab',
  'Syaban',
  'Ramadan',
  'Syawal',
  'Zulkaidah',
  'Zulhijah',
];

/// Gregorian month names in Indonesian (index 0 = Januari).
const List<String> gregorianMonthNamesIndonesian = [
  'Januari',
  'Februari',
  'Maret',
  'April',
  'Mei',
  'Juni',
  'Juli',
  'Agustus',
  'September',
  'Oktober',
  'November',
  'Desember',
];

/// Weekday names in Indonesian keyed by [DateTime.weekday]
/// (1 = Senin).
const List<String> weekdayNamesIndonesian = [
  '',
  'Senin',
  'Selasa',
  'Rabu',
  'Kamis',
  'Jumat',
  'Sabtu',
  'Minggu',
];

/// Weekday names in English keyed by [DateTime.weekday] (1 = Monday).
const List<String> weekdayNamesEnglish = [
  '',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// تاريخ هجري حسابي مدني (سنة/شهر/يوم). المنشئ الثابت لا يتحقق؛
/// استخدم [HijriDate.validated] أو [isValidHijriDate] عند إدخال خارجي،
/// ودوال التحويل نفسها ترفض التواريخ غير الصالحة.
class HijriDate implements Comparable<HijriDate> {
  const HijriDate(this.year, this.month, this.day);

  factory HijriDate.validated(int year, int month, int day) {
    if (!isValidHijriDate(year, month, day)) {
      throw ArgumentError('تاريخ هجري غير صالح: $year/$month/$day');
    }
    return HijriDate(year, month, day);
  }

  final int year;
  final int month;
  final int day;

  String get monthName {
    if (month < 1 || month > 12) {
      throw ArgumentError.value(month, 'month', 'الشهر بين 1 و12');
    }
    return hijriMonthNames[month - 1];
  }

  String monthNameFor(bool english) {
    if (month < 1 || month > 12) {
      throw ArgumentError.value(month, 'month', 'الشهر بين 1 و12');
    }
    return english ? hijriMonthNamesEnglish[month - 1] : monthName;
  }

  /// Month name by UI language code ('ar'/'en'/'id'); unknown codes
  /// fall back to Arabic, matching the app language fallback.
  String monthNameForCode(String code) {
    if (month < 1 || month > 12) {
      throw ArgumentError.value(month, 'month', 'الشهر بين 1 و12');
    }
    return switch (code) {
      'en' => hijriMonthNamesEnglish[month - 1],
      'id' => hijriMonthNamesIndonesian[month - 1],
      _ => monthName,
    };
  }

  bool get isLeapYear => isHijriLeapYear(year);
  int get daysInMonth => hijriDaysInMonth(year, month);
  int get daysInYear => hijriDaysInYear(year);

  /// رقم اليوم داخل السنة الهجرية (1-based).
  int get dayOfYear => hijriToJdn(this) - hijriToJdn(HijriDate(year, 1, 1)) + 1;

  /// «٨ رجب ١٤٤٨ هـ» (Arabic-Indic digits, terminology §6).
  String formatArabic() =>
      '${_arabicDigits(day)} $monthName '
      '${_arabicDigits(year)} هـ';

  /// [formatArabic], or "8 Rajab 1448 AH" in English.
  String formatFor(bool english) =>
      english ? '$day ${monthNameFor(true)} $year AH' : formatArabic();

  /// By UI language code: Arabic as [formatArabic], English
  /// "8 Rajab 1448 AH", Indonesian "8 Rajab 1448 H".
  String formatForCode(String code) => switch (code) {
    'en' => '$day ${monthNameForCode(code)} $year AH',
    'id' => '$day ${monthNameForCode(code)} $year H',
    _ => formatArabic(),
  };

  /// التاريخ الميلادي المقابل (UTC، تاريخ فقط).
  ///
  /// [offsetDays] تصحيح الرؤية المحلية بنفس معنى [hijriFromGregorian]:
  /// إن بدأ الشهر محليًا بعد الحساب بيوم فمرّر -1 فيتأخر المقابل
  /// الميلادي للمناسبة يومًا كما ينبغي.
  DateTime toGregorian({int offsetDays = 0}) =>
      gregorianFromHijri(this, offsetDays: offsetDays);

  HijriDate addDays(int days) => hijriFromJdn(hijriToJdn(this) + days);

  /// فرق الأيام بين هذا التاريخ و[other] (موجب إن كان هذا لاحقًا).
  int differenceInDays(HijriDate other) => hijriToJdn(this) - hijriToJdn(other);

  @override
  int compareTo(HijriDate other) {
    final byYear = year.compareTo(other.year);
    if (byYear != 0) return byYear;
    final byMonth = month.compareTo(other.month);
    if (byMonth != 0) return byMonth;
    return day.compareTo(other.day);
  }

  bool operator <(HijriDate other) => compareTo(other) < 0;
  bool operator <=(HijriDate other) => compareTo(other) <= 0;
  bool operator >(HijriDate other) => compareTo(other) > 0;
  bool operator >=(HijriDate other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      other is HijriDate &&
      other.year == year &&
      other.month == month &&
      other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() => 'HijriDate($year, $month, $day)';
}

/// هل السنة الهجرية [year] كبيسة (٣٥٥ يومًا) في الحسابي المدني؟
bool isHijriLeapYear(int year) {
  if (year < 1) {
    throw ArgumentError.value(year, 'year', 'السنة الهجرية تبدأ من 1');
  }
  return ((11 * year + 14) % 30) < 11;
}

int hijriDaysInYear(int year) => isHijriLeapYear(year) ? 355 : 354;

/// أيام الشهر الهجري حسابيًا: الفردي 30، الزوجي 29، وذو الحجة 30
/// في الكبيسة فقط. رمضان (9) دائمًا 30 حسابيًا.
int hijriDaysInMonth(int year, int month) {
  if (month < 1 || month > 12) {
    throw ArgumentError.value(month, 'month', 'الشهر بين 1 و12');
  }
  if (month == 12) return isHijriLeapYear(year) ? 30 : 29;
  return month.isOdd ? 30 : 29;
}

bool isValidHijriDate(int year, int month, int day) =>
    year >= 1 &&
    month >= 1 &&
    month <= 12 &&
    day >= 1 &&
    day <= hijriDaysInMonth(year, month);

/// التاريخ الهجري → رقم اليوم اليولياني، بالصيغة الموثقة أعلى الملف.
int hijriToJdn(HijriDate date) {
  if (!isValidHijriDate(date.year, date.month, date.day)) {
    throw ArgumentError('تاريخ هجري غير صالح: $date');
  }
  // حماية فيض الأعداد الصحيحة: سنة فلكية تلفّ الحساب بصمت.
  if (date.year > 1000000000) {
    throw ArgumentError.value(date.year, 'year', 'خارج النطاق المدعوم');
  }
  // ceil(29.5 * (m-1)) بحساب صحيح: (59*(m-1) + 1) ~/ 2.
  final daysBeforeMonth = (59 * (date.month - 1) + 1) ~/ 2;
  return hijriEpochJdn +
      354 * (date.year - 1) +
      (3 + 11 * date.year) ~/ 30 +
      daysBeforeMonth +
      date.day -
      1;
}

/// رقم اليوم اليولياني → التاريخ الهجري (عكس [hijriToJdn]).
HijriDate hijriFromJdn(int jdn) {
  if (jdn < hijriEpochJdn) {
    throw ArgumentError.value(jdn, 'jdn', 'قبل مبدأ التقويم الهجري');
  }
  if (jdn > hijriEpochJdn + 354 * 1000000000) {
    throw ArgumentError.value(jdn, 'jdn', 'خارج النطاق المدعوم');
  }
  final n = jdn - hijriEpochJdn;
  var year = (30 * n + 10646) ~/ 10631;
  // ضبط بحدّي السنة: التقدير دقيق أو بعيد بخطوة على الأكثر.
  while (hijriToJdn(HijriDate(year + 1, 1, 1)) <= jdn) {
    year++;
  }
  while (hijriToJdn(HijriDate(year, 1, 1)) > jdn) {
    year--;
  }
  var remaining = jdn - hijriToJdn(HijriDate(year, 1, 1)); // 0-based
  var month = 1;
  while (remaining >= hijriDaysInMonth(year, month)) {
    remaining -= hijriDaysInMonth(year, month);
    month++;
  }
  return HijriDate(year, month, remaining + 1);
}

/// هل السنة الميلادية كبيسة بقاعدة غريغوري؟
bool isGregorianLeapYear(int year) =>
    year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);

int gregorianDaysInMonth(int year, int month) {
  if (month < 1 || month > 12) {
    throw ArgumentError.value(month, 'month', 'الشهر بين 1 و12');
  }
  const lengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  if (month == 2 && isGregorianLeapYear(year)) return 29;
  return lengths[month - 1];
}

/// التاريخ الميلادي → JDN بصيغة Fliegel–Van Flandern الصحيحة.
/// يقبل التقويم الميلادي الاستباقي؛ ويرفض التواريخ غير الموجودة
/// (مثل 30 فبراير) بدل تطبيعها صامتًا كما يفعل [DateTime].
int gregorianToJdn(int year, int month, int day) {
  if (month < 1 ||
      month > 12 ||
      day < 1 ||
      day > gregorianDaysInMonth(year, month)) {
    throw ArgumentError('تاريخ ميلادي غير صالح: $year/$month/$day');
  }
  if (year > 1000000000 || year < -1000000000) {
    throw ArgumentError.value(year, 'year', 'خارج النطاق المدعوم');
  }
  final a = (14 - month) ~/ 12;
  final y = year + 4800 - a;
  final m = month + 12 * a - 3;
  // قسمة أرضية لا مقتطعة: صيغة Fliegel–Van Flandern تفترضها،
  // وبدونها تنكسر السنوات الاستباقية قبل -4800 حيث y سالب.
  int floorDiv(int a, int b) => a >= 0 ? a ~/ b : -((-a + b - 1) ~/ b);
  return day +
      (153 * m + 2) ~/ 5 +
      365 * y +
      floorDiv(y, 4) -
      floorDiv(y, 100) +
      floorDiv(y, 400) -
      32045;
}

/// JDN → تاريخ ميلادي (UTC منتصف الليل) بإزاحة من المرساة الموثقة.
///
/// يرفض ما خارج نطاق [DateTime] المدعوم بدل فيض مدة صامت.
DateTime gregorianFromJdn(int jdn) {
  const minJdn = -97000000;
  const maxJdn = 102000000;
  if (jdn < minJdn || jdn > maxJdn) {
    throw ArgumentError.value(jdn, 'jdn', 'خارج نطاق DateTime المدعوم');
  }
  return _anchorGregorian.add(Duration(days: jdn - _anchorJdn));
}

/// ميلادي → هجري حسابي مدني. تُقرأ سنة [date] وشهره ويومه كما هي
/// (توقيته المحلي)، ويُتجاهل وقت اليوم.
///
/// [offsetDays] تصحيح رؤية محلية يُضاف إلى التاريخ الميلادي قبل
/// التحويل: إن بدأ الشهر في بلدك بعد الحساب بيوم فاليوم الهجري عندك
/// أقل بيوم، فمرّر -1؛ وإن بدأ قبله بيوم فمرّر +1. القيم العملية
/// -1/0/+1 فقط؛ ويُرفض ما تجاوز سنة كاملة حمايةً من فيض/خطأ إدخال.
HijriDate hijriFromGregorian(DateTime date, {int offsetDays = 0}) {
  _requireOffset(offsetDays);
  final jdn = gregorianToJdn(date.year, date.month, date.day) + offsetDays;
  return hijriFromJdn(jdn);
}

void _requireOffset(int offsetDays) {
  if (offsetDays > 366 || offsetDays < -366) {
    throw ArgumentError.value(
      offsetDays,
      'offsetDays',
      'تصحيح الرؤية أيام معدودة، لا يتجاوز سنة',
    );
  }
}

/// هجري → ميلادي (UTC، تاريخ فقط). [offsetDays] بنفس معنى
/// [hijriFromGregorian]، فيُطرح هنا حتى يبقى الاتجاهان متعاكسين
/// تمامًا عند نفس التصحيح.
DateTime gregorianFromHijri(HijriDate date, {int offsetDays = 0}) {
  _requireOffset(offsetDays);
  return gregorianFromJdn(hijriToJdn(date) - offsetDays);
}

/// «الجمعة ١٨ ديسمبر ٢٠٢٦ م» لتاريخ ميلادي (أرقام عربية مشرقية
/// كالتاريخ الهجري، terminology §6؛ كانت غربية فاختلطت الصفحتان).
String formatGregorianArabic(DateTime date, {bool withWeekday = true}) {
  final base =
      '${_arabicDigits(date.day)} ${gregorianMonthNamesArabic[date.month - 1]} '
      '${_arabicDigits(date.year)} م';
  return withWeekday ? '${weekdayNamesArabic[date.weekday]} $base' : base;
}

/// [formatGregorianArabic], or "Friday, 18 December 2026" in English.
String formatGregorianFor(
  DateTime date,
  bool english, {
  bool withWeekday = true,
}) {
  if (!english) return formatGregorianArabic(date, withWeekday: withWeekday);
  final base =
      '${date.day} ${gregorianMonthNamesEnglish[date.month - 1]} ${date.year}';
  return withWeekday ? '${weekdayNamesEnglish[date.weekday]}, $base' : base;
}

/// By UI language code; Indonesian: "Jumat, 18 Desember 2026".
String formatGregorianForCode(
  DateTime date,
  String code, {
  bool withWeekday = true,
}) {
  if (code == 'en') {
    return formatGregorianFor(date, true, withWeekday: withWeekday);
  }
  if (code != 'id') {
    return formatGregorianArabic(date, withWeekday: withWeekday);
  }
  final base =
      '${date.day} ${gregorianMonthNamesIndonesian[date.month - 1]} '
      '${date.year}';
  return withWeekday ? '${weekdayNamesIndonesian[date.weekday]}, $base' : base;
}

/// عبارة عدّ عربية سليمة الصياغة: «اليوم» / «غدًا» / «بعد يومين» /
/// «بعد ٥ أيام» / «بعد ٥٢ يومًا» (أرقام عربية مشرقية).
String countdownLabelArabic(int daysUntil) {
  if (daysUntil < 0) {
    throw ArgumentError.value(daysUntil, 'daysUntil', 'لا يكون سالبًا');
  }
  return switch (daysUntil) {
    0 => 'اليوم',
    1 => 'غدًا',
    2 => 'بعد يومين',
    >= 3 && <= 10 => 'بعد ${_arabicDigits(daysUntil)} أيام',
    _ => 'بعد ${_arabicDigits(daysUntil)} يومًا',
  };
}

/// [countdownLabelArabic], or "today" / "tomorrow" / "in N days".
String countdownLabelFor(int daysUntil, bool english) {
  if (!english) return countdownLabelArabic(daysUntil);
  if (daysUntil < 0) {
    throw ArgumentError.value(daysUntil, 'daysUntil', 'لا يكون سالبًا');
  }
  return switch (daysUntil) {
    0 => 'today',
    1 => 'tomorrow',
    _ => 'in $daysUntil days',
  };
}

/// By UI language code; Indonesian: "hari ini" / "besok" /
/// "dalam N hari".
String countdownLabelForCode(int daysUntil, String code) {
  if (code == 'en') return countdownLabelFor(daysUntil, true);
  if (code != 'id') return countdownLabelArabic(daysUntil);
  if (daysUntil < 0) {
    throw ArgumentError.value(daysUntil, 'daysUntil', 'لا يكون سالبًا');
  }
  return switch (daysUntil) {
    0 => 'hari ini',
    1 => 'besok',
    _ => 'dalam $daysUntil hari',
  };
}

/// مناسبة إسلامية ثابتة بالشهر واليوم الهجريين كل عام.
///
/// [note] تنبيه منهجي قصير حيث يلزم (خلاف في التحديد، أو أن الليلة
/// تُتحرى ولا تُجزم)؛ لا تُعرض المناسبة كحكم شرعي.
class IslamicOccasion {
  const IslamicOccasion({
    required this.name,
    required this.month,
    required this.day,
    this.note,
    this.nameEn,
    this.noteEn,
    this.nameId,
    this.noteId,
  });

  final String name;
  final int month;
  final int day;
  final String? note;

  /// English rendering of [name]/[note], carrying the same caveats.
  final String? nameEn;
  final String? noteEn;

  /// Indonesian rendering, same caveats (Idulfitri/Iduladha,
  /// Lailatulqadar, Asyura in standard Indonesian spelling).
  final String? nameId;
  final String? noteId;

  String nameFor(bool english) => english ? (nameEn ?? name) : name;

  String? noteFor(bool english) => english ? (noteEn ?? note) : note;

  String nameForCode(String code) => switch (code) {
    'en' => nameEn ?? name,
    'id' => nameId ?? name,
    _ => name,
  };

  String? noteForCode(String code) => switch (code) {
    'en' => noteEn ?? note,
    'id' => noteId ?? note,
    _ => note,
  };

  String get hijriLabel => hijriLabelFor(false);

  String hijriLabelFor(bool english) {
    if (month < 1 || month > 12) {
      throw ArgumentError.value(month, 'month', 'الشهر بين 1 و12');
    }
    final monthName = english
        ? hijriMonthNamesEnglish[month - 1]
        : hijriMonthNames[month - 1];
    return english ? '$day $monthName' : '${_arabicDigits(day)} $monthName';
  }

  String hijriLabelForCode(String code) {
    if (month < 1 || month > 12) {
      throw ArgumentError.value(month, 'month', 'الشهر بين 1 و12');
    }
    final monthName = switch (code) {
      'en' => hijriMonthNamesEnglish[month - 1],
      'id' => hijriMonthNamesIndonesian[month - 1],
      _ => hijriMonthNames[month - 1],
    };
    return code == 'en' || code == 'id'
        ? '$day $monthName'
        : '${_arabicDigits(day)} $monthName';
  }

  @override
  bool operator ==(Object other) =>
      other is IslamicOccasion &&
      other.name == name &&
      other.month == month &&
      other.day == day;

  @override
  int get hashCode => Object.hash(name, month, day);

  @override
  String toString() => 'IslamicOccasion($name, $hijriLabel)';
}

/// المناسبات الثابتة مرتبة هجريًا. التواريخ على المشهور حيث يوجد
/// خلاف معروف في التحديد، والملاحظة تقول ذلك صراحة.
const List<IslamicOccasion> islamicOccasions = [
  IslamicOccasion(
    name: 'رأس السنة الهجرية',
    month: 1,
    day: 1,
    nameEn: 'Islamic New Year',
    nameId: 'Tahun Baru Islam',
  ),
  IslamicOccasion(
    name: 'يوم عاشوراء',
    nameEn: 'Day of Ashura',
    nameId: 'Hari Asyura',
    month: 1,
    day: 10,
    note: 'يُستحب صيامه ويُصام معه التاسع',
    noteEn: 'Fasting it is recommended, along with the ninth',
    noteId: 'Disunahkan berpuasa padanya, beserta tanggal sembilan',
  ),
  IslamicOccasion(
    name: 'المولد النبوي',
    nameEn: 'Prophet\'s Birthday (Mawlid)',
    nameId: 'Maulid Nabi',
    month: 3,
    day: 12,
    note: 'على المشهور؛ في تحديد اليوم خلاف بين المؤرخين',
    noteEn: 'By the well-known view; historians differ on the exact day',
    noteId: 'Menurut pendapat yang masyhur; para sejarawan berbeda tentang hari pastinya',
  ),
  IslamicOccasion(
    name: 'الإسراء والمعراج',
    nameEn: 'Isra and Mi\'raj',
    nameId: 'Isra Mikraj',
    month: 7,
    day: 27,
    note: 'على المشهور؛ في تحديد الليلة خلاف بين المؤرخين',
    noteEn: 'By the well-known view; historians differ on the exact night',
    noteId: 'Menurut pendapat yang masyhur; para sejarawan berbeda tentang malam pastinya',
  ),
  IslamicOccasion(
    name: 'نصف شعبان',
    nameEn: 'Mid-Sha\'ban',
    nameId: 'Nisfu Syaban',
    month: 8,
    day: 15,
    note: 'مناسبة تقويمية؛ لا نعرض أعمالًا مخصوصة لها، وفضل الليلة وأعمالها محل خلاف بين العلماء',
    noteEn: 'A calendar marker; we show no specific acts for it, and the virtue of the night and its acts are disputed among scholars',
    noteId: 'Penanda kalender; kami tidak menampilkan amalan khusus untuknya, dan keutamaan malam serta amalannya diperselisihkan para ulama',
  ),
  IslamicOccasion(
    name: 'بداية رمضان',
    nameEn: 'Start of Ramadan',
    nameId: 'Awal Ramadan',
    month: 9,
    day: 1,
    note: 'يثبت بالرؤية وإعلان الجهة المختصة في بلدك',
    noteEn: 'Established by moon sighting and the official announcement in your country',
    noteId: 'Ditetapkan dengan rukyat dan pengumuman resmi di negara Anda',
  ),
  IslamicOccasion(
    name: 'تحري ليلة القدر',
    nameEn: 'Seeking Laylat al-Qadr',
    nameId: 'Mencari Lailatulqadar',
    month: 9,
    day: 27,
    note: 'تُتحرى في الوتر من العشر الأواخر، وليلة ٢٧ أرجاها عند كثير من العلماء لا جزمًا',
    noteEn: 'Sought on the odd nights of the last ten; the 27th is the most hoped-for according to many scholars, not a certainty',
    noteId: 'Dicari pada malam ganjil sepuluh terakhir; malam ke-27 paling diharapkan menurut banyak ulama, bukan kepastian',
  ),
  IslamicOccasion(
    name: 'عيد الفطر',
    nameEn: 'Eid al-Fitr',
    nameId: 'Idulfitri',
    month: 10,
    day: 1,
    note: 'يثبت بالرؤية وإعلان الجهة المختصة في بلدك',
    noteEn: 'Established by moon sighting and the official announcement in your country',
    noteId: 'Ditetapkan dengan rukyat dan pengumuman resmi di negara Anda',
  ),
  IslamicOccasion(
    name: 'بداية عشر ذي الحجة',
    month: 12,
    day: 1,
    nameEn: 'Start of the Ten Days of Dhu al-Hijjah',
    nameId: 'Awal sepuluh hari Zulhijah',
  ),
  IslamicOccasion(
    name: 'يوم عرفة',
    nameEn: 'Day of Arafah',
    nameId: 'Hari Arafah',
    month: 12,
    day: 9,
    note: 'يُستحب صيامه لغير الحاج',
    noteEn: 'Fasting it is recommended for non-pilgrims',
    noteId: 'Disunahkan berpuasa padanya bagi yang tidak berhaji',
  ),
  IslamicOccasion(
    name: 'عيد الأضحى',
    nameEn: 'Eid al-Adha',
    nameId: 'Iduladha',
    month: 12,
    day: 10,
    note: 'يثبت بثبوت ذي الحجة وإعلان الجهة المختصة',
    noteEn: 'Established by the sighting of Dhu al-Hijjah and the official announcement',
    noteId: 'Ditetapkan dengan penetapan Zulhijah dan pengumuman resmi',
  ),
];

/// مناسبة قادمة محسوبة لسنة هجرية بعينها مع مقابلها الميلادي.
class UpcomingOccasion {
  const UpcomingOccasion({
    required this.occasion,
    required this.hijriDate,
    required this.gregorianDate,
    required this.daysUntil,
  });

  final IslamicOccasion occasion;
  final HijriDate hijriDate;

  /// المقابل الميلادي (UTC، تاريخ فقط) بعد تصحيح الرؤية إن مُرّر.
  final DateTime gregorianDate;

  /// أيام من تاريخ البدء حتى المناسبة؛ 0 تعني اليوم.
  final int daysUntil;
}

/// المناسبات القادمة من [from] شاملة مناسبة اليوم إن وجدت، مرتبة
/// بالأقرب، عابرة حدّ السنة الهجرية عند الحاجة.
List<UpcomingOccasion> upcomingOccasions(
  DateTime from, {
  int count = 5,
  int offsetDays = 0,
}) {
  if (count < 1 || count > 1100) {
    throw ArgumentError.value(
      count,
      'count',
      'بين مناسبة واحدة و1100 (نحو قرن من المناسبات)',
    );
  }
  final today = hijriFromGregorian(from, offsetDays: offsetDays);
  final results = <UpcomingOccasion>[];
  var year = today.year;
  while (results.length < count) {
    for (final occasion in islamicOccasions) {
      final date = HijriDate(year, occasion.month, occasion.day);
      final daysUntil = date.differenceInDays(today);
      if (daysUntil < 0) continue;
      results.add(
        UpcomingOccasion(
          occasion: occasion,
          hijriDate: date,
          gregorianDate: date.toGregorian(offsetDays: offsetDays),
          daysUntil: daysUntil,
        ),
      );
      if (results.length == count) break;
    }
    year++;
  }
  return results;
}

/// أقرب مناسبة قادمة (أو مناسبة اليوم).
UpcomingOccasion nextOccasion(DateTime from, {int offsetDays = 0}) =>
    upcomingOccasions(from, count: 1, offsetDays: offsetDays).first;

/// مناسبات اليوم الهجري نفسه إن وافقه شيء من القائمة.
List<IslamicOccasion> occasionsOn(HijriDate date) => [
  for (final occasion in islamicOccasions)
    if (occasion.month == date.month && occasion.day == date.day) occasion,
];

/// حالة العدّ التنازلي لرمضان من تاريخ ميلادي.
///
/// إن كنا داخل رمضان: [isRamadan] صحيحة، و[daysUntilStart] صفر،
/// و[dayOfRamadan] رقم اليوم، و[daysRemainingIncludingToday] ما بقي
/// من الشهر الحسابي شاملًا اليوم. وإلا فهي أيام حتى 1 رمضان القادم.
/// [ramadanLengthDays] طول رمضان الحسابي (30 دائمًا في المدني)؛
/// الواقعي قد يكون 29 بالرؤية، فلا يُبنى عليه إفطار ولا صوم.
class RamadanCountdown {
  const RamadanCountdown({
    required this.isRamadan,
    required this.hijriYear,
    required this.startGregorian,
    required this.daysUntilStart,
    required this.dayOfRamadan,
    required this.daysRemainingIncludingToday,
    required this.ramadanLengthDays,
  });

  final bool isRamadan;

  /// سنة رمضان المقصود (الحالي إن كنا فيه، وإلا القادم).
  final int hijriYear;

  /// 1 رمضان ميلاديًا (UTC، تاريخ فقط) بعد تصحيح الرؤية إن مُرّر.
  final DateTime startGregorian;

  final int daysUntilStart;
  final int? dayOfRamadan;
  final int? daysRemainingIncludingToday;
  final int ramadanLengthDays;
}

RamadanCountdown ramadanCountdown(DateTime from, {int offsetDays = 0}) {
  final today = hijriFromGregorian(from, offsetDays: offsetDays);
  if (today.month == 9) {
    final length = hijriDaysInMonth(today.year, 9);
    return RamadanCountdown(
      isRamadan: true,
      hijriYear: today.year,
      startGregorian: HijriDate(
        today.year,
        9,
        1,
      ).toGregorian(offsetDays: offsetDays),
      daysUntilStart: 0,
      dayOfRamadan: today.day,
      daysRemainingIncludingToday: length - today.day + 1,
      ramadanLengthDays: length,
    );
  }
  final year = today.month < 9 ? today.year : today.year + 1;
  final start = HijriDate(year, 9, 1);
  return RamadanCountdown(
    isRamadan: false,
    hijriYear: year,
    startGregorian: start.toGregorian(offsetDays: offsetDays),
    daysUntilStart: start.differenceInDays(today),
    dayOfRamadan: null,
    daysRemainingIncludingToday: null,
    ramadanLengthDays: hijriDaysInMonth(year, 9),
  );
}

/// ورد يوم واحد من خطة ختمة رمضان: نطاق صفحات متصل داخل المصحف،
/// مع رقم الختمة إن تجاوزت الخطة ختمة واحدة.
class RamadanWirdDay {
  const RamadanWirdDay({
    required this.dayIndex,
    required this.startPage,
    required this.endPage,
    required this.startKhatma,
    required this.endKhatma,
    required this.pages,
  });

  /// رقم اليوم داخل الخطة (1-based).
  final int dayIndex;

  /// صفحتا البداية والنهاية داخل المصحف الواحد (1..[mushafPages]).
  final int startPage;
  final int endPage;

  /// رقم الختمة عند البداية والنهاية (1-based).
  final int startKhatma;
  final int endKhatma;

  /// عدد صفحات ورد هذا اليوم.
  final int pages;

  /// توزيع صفحات اليوم على الصلوات الخمس تقريبًا بالتساوي
  /// (الفجر، الظهر، العصر، المغرب، العشاء)؛ مجموعها [pages].
  List<int> get pagesPerPrayer => splitPagesPerPrayer(pages);
}

/// تقسيم [pages] على خمس صلوات بأحجام تختلف بواحدة على الأكثر.
List<int> splitPagesPerPrayer(int pages) {
  if (pages < 0) {
    throw ArgumentError.value(pages, 'pages', 'لا يكون سالبًا');
  }
  final base = pages ~/ 5;
  final extra = pages % 5;
  return [for (var i = 0; i < 5; i++) base + (i < extra ? 1 : 0)];
}

/// اقتراح ورد رمضاني: تقسيم ختمة (أو أكثر) على أيام رمضان بالتساوي
/// على صفحات المصحف المدني (604 صفحات في بيانات التطبيق المدمجة).
///
/// [days] عدد أيام التوزيع: 30 لرمضان كامل حسابيًا، أو 29 إن ثبت
/// الشهر 29، أو ما تبقى من الشهر إن بدأت في أثنائه. الخطة اقتراح
/// تنظيمي لا التزام؛ وترتبط بخطة الورد العامة في `wird.dart` عند
/// الدمج إن أراد المنسق حفظها وتتبع إنجازها.
class RamadanWirdPlan {
  RamadanWirdPlan._({
    required this.days,
    required this.khatmas,
    required this.mushafPages,
    required this.entries,
  });

  factory RamadanWirdPlan.suggest({
    int days = 30,
    int khatmas = 1,
    int mushafPages = 604,
  }) {
    if (days < 1 || days > 30) {
      throw ArgumentError.value(days, 'days', 'أيام رمضان بين 1 و30');
    }
    if (khatmas < 1 || khatmas > 1000) {
      throw ArgumentError.value(khatmas, 'khatmas', 'بين ختمة و1000 ختمة');
    }
    if (mushafPages < 1 || mushafPages > 100000) {
      throw ArgumentError.value(
        mushafPages,
        'mushafPages',
        'بين صفحة و100000 صفحة',
      );
    }
    final totalPages = mushafPages * khatmas;
    if (days > totalPages) {
      throw ArgumentError.value(days, 'days', 'أكثر من صفحات الخطة');
    }
    final base = totalPages ~/ days;
    final extra = totalPages % days;
    final entries = <RamadanWirdDay>[];
    var position = 1; // موضع عام 1-based عبر كل الختمات.
    for (var i = 0; i < days; i++) {
      final pages = base + (i < extra ? 1 : 0);
      final end = position + pages - 1;
      entries.add(
        RamadanWirdDay(
          dayIndex: i + 1,
          startPage: (position - 1) % mushafPages + 1,
          endPage: (end - 1) % mushafPages + 1,
          startKhatma: (position - 1) ~/ mushafPages + 1,
          endKhatma: (end - 1) ~/ mushafPages + 1,
          pages: pages,
        ),
      );
      position = end + 1;
    }
    return RamadanWirdPlan._(
      days: days,
      khatmas: khatmas,
      mushafPages: mushafPages,
      entries: entries,
    );
  }

  /// اقتراح مناسب لتاريخ اليوم: إن كنا في رمضان وُزّعت الختمة على
  /// ما تبقى منه شاملًا اليوم، وإلا على 30 يومًا (أو [daysIfBefore]
  /// إن أراد المستخدم الاحتياط لشهر 29).
  factory RamadanWirdPlan.forDate(
    DateTime from, {
    int khatmas = 1,
    int mushafPages = 604,
    int daysIfBefore = 30,
    int offsetDays = 0,
  }) {
    final countdown = ramadanCountdown(from, offsetDays: offsetDays);
    final days = countdown.isRamadan
        ? countdown.daysRemainingIncludingToday!
        : daysIfBefore;
    return RamadanWirdPlan.suggest(
      days: days,
      khatmas: khatmas,
      mushafPages: mushafPages,
    );
  }

  final int days;
  final int khatmas;
  final int mushafPages;
  final List<RamadanWirdDay> entries;

  int get totalPages => mushafPages * khatmas;
  int get minPagesPerDay =>
      entries.map((e) => e.pages).reduce((a, b) => a < b ? a : b);
  int get maxPagesPerDay =>
      entries.map((e) => e.pages).reduce((a, b) => a > b ? a : b);
  double get averagePagesPerDay => totalPages / days;

  /// أجزاء اليوم الواحد تقريبًا (الجزء 30 جزءًا في الختمة).
  double get averageJuzPerDay => 30 * khatmas / days;
}
