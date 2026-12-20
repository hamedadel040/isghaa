/// الموقع الفعلي الاختياري لمواقيت الصلاة والقبلة في تطبيق «إصغاء».
///
/// المبادئ:
/// - الموقع **اختياري تمامًا**: لا يُطلب إذن الموقع إلا عندما يضغط
///   المستخدم بنفسه زر «استخدام موقعي الحالي» في [LocationPickerCard]
///   (أو يستدعي المنسّق [LocationPort.requestCurrentLocation] صراحة).
///   لا شيء في هذا الملف يطلب الإذن عند الإنشاء أو عند فتح الشاشة.
/// - البديل دائمًا متاح بلا إذن: اختيار مدينة من [knownCities]
///   بإحداثيات مركزها التقريبية، أو إدخال خط عرض/طول يدويًا مع تحقق حدود.
/// - الخصوصية: تُطلب دقة متوسطة فقط (تكفي للمواقيت والقبلة)، ويبقى
///   الاختيار على الجهاز في التخزين المحلي، ولا يُرسَل لأي خادم من هذا
///   الملف. رفض الإذن لا يعطّل شيئًا؛ يرجع التطبيق للاختيار اليدوي/المدينة
///   أو الافتراضي (القاهرة) كما في [resolveLocation].
/// - الحفظ: [LocationChoice] يُحوَّل إلى JSON ([LocationChoice.encode])
///   قابل للحفظ لاحقًا داخل `LocalStore`، ويُحفظ الآن فعليًا عبر
///   [SharedPrefsLocationChoiceStore] بمفتاح مستقل حتى لا نلمس
///   `local_store.dart`.
///
/// الربط المقترح في `main.dart` (لا يُعدَّل من هنا):
/// ```dart
/// import 'location.dart';
/// // داخل حالة WorshipPage أو والدها:
/// LocationChoice _location = LocationChoice.defaultCairo;
/// // في البناء:
/// PrayerTimesCard(
///   latitude: _location.latitude,
///   longitude: _location.longitude,
///   locationName: _location.displayLabel,
///   palette: ...,
/// ),
/// LocationPickerCard(
///   initialChoice: _location,
///   store: SharedPrefsLocationChoiceStore(),
///   onChanged: (choice) => setState(() => _location = choice),
/// ),
/// // وعند فتح القبلة:
/// QiblaPage(
///   latitude: _location.latitude,
///   longitude: _location.longitude,
///   locationName: _location.displayLabel,
/// )
/// ```
library;

import 'dart:async';
import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'i18n.dart';
import 'prayer_times.dart';
import 'qibla.dart';

// ---------------------------------------------------------------------------
// الإحداثيات والتحقق
// ---------------------------------------------------------------------------

/// إحداثيات جغرافية مُتحقق من حدودها: خط عرض [-90, 90] وخط طول
/// [-180, 180]، وقيم منتهية (لا NaN ولا لانهاية).
class GeoCoordinates {
  const GeoCoordinates._(this.latitude, this.longitude);

  /// يبني إحداثيات أو يرمي [ArgumentError] برسالة عربية عند تجاوز الحدود.
  factory GeoCoordinates(double latitude, double longitude) {
    final error = coordinateErrorArabic(latitude, longitude);
    if (error != null) {
      throw ArgumentError(error);
    }
    return GeoCoordinates._(latitude, longitude);
  }

  /// نسخة بلا استثناء: null عند أي قيمة خارج الحدود أو غير منتهية.
  static GeoCoordinates? tryCreate(double latitude, double longitude) =>
      coordinateErrorArabic(latitude, longitude) == null
      ? GeoCoordinates._(latitude, longitude)
      : null;

  /// خط العرض بالدرجات (شمالًا موجب).
  final double latitude;

  /// خط الطول بالدرجات (شرقًا موجب).
  final double longitude;

  Map<String, dynamic> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
  };

  static GeoCoordinates? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final latitude = json['latitude'];
    final longitude = json['longitude'];
    if (latitude is! num || longitude is! num) return null;
    return tryCreate(latitude.toDouble(), longitude.toDouble());
  }

  @override
  bool operator ==(Object other) =>
      other is GeoCoordinates &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);

  @override
  String toString() =>
      'GeoCoordinates(${latitude.toStringAsFixed(4)}, '
      '${longitude.toStringAsFixed(4)})';
}

/// رسالة خطأ عربية إن كانت الإحداثيات غير صالحة، أو null إن كانت صالحة.
String? coordinateErrorArabic(double latitude, double longitude) {
  if (!latitude.isFinite || latitude < -90 || latitude > 90) {
    return 'خط العرض يجب أن يكون رقمًا بين -90 و90';
  }
  if (!longitude.isFinite || longitude < -180 || longitude > 180) {
    return 'خط الطول يجب أن يكون رقمًا بين -180 و180';
  }
  return null;
}

String? coordinateErrorEnglish(double latitude, double longitude) {
  if (!latitude.isFinite || latitude < -90 || latitude > 90) {
    return 'Latitude must be a number between -90 and 90';
  }
  if (!longitude.isFinite || longitude < -180 || longitude > 180) {
    return 'Longitude must be a number between -180 and 180';
  }
  return null;
}

String? coordinateErrorIndonesian(double latitude, double longitude) {
  if (!latitude.isFinite || latitude < -90 || latitude > 90) {
    return 'Lintang harus berupa angka antara -90 dan 90';
  }
  if (!longitude.isFinite || longitude < -180 || longitude > 180) {
    return 'Bujur harus berupa angka antara -180 dan 180';
  }
  return null;
}

/// نتيجة تحليل إدخال يدوي: إحداثيات صالحة أو رسالة خطأ عربية واضحة.
class ManualCoordinatesResult {
  const ManualCoordinatesResult._({
    this.coordinates,
    this.errorArabic,
    this.errorEnglish,
    this.errorIndonesian,
  });

  final GeoCoordinates? coordinates;
  final String? errorArabic;
  final String? errorEnglish;
  final String? errorIndonesian;

  String? errorFor({required bool english}) =>
      english ? (errorEnglish ?? errorArabic) : errorArabic;

  String? errorForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => errorArabic,
    AppLanguage.en => errorEnglish ?? errorArabic,
    AppLanguage.id => errorIndonesian ?? errorArabic,
  };

  bool get isValid => coordinates != null;
}

/// يحلّل خطي العرض والطول من نص المستخدم.
///
/// يقبل: الأرقام العربية المشرقية (٠-٩) والمغربية، الفاصلة العشرية
/// (`,` أو `٫`)، علامة الدرجة `°`، وحرف الاتجاه اللاتيني الاختياري
/// (N/S لخط العرض، E/W لخط الطول) فيحدد الإشارة. أي تجاوز للحدود أو
/// نص غير رقمي يرجع برسالة عربية بدل الاستثناء.
ManualCoordinatesResult parseManualCoordinates(
  String latitudeText,
  String longitudeText,
) {
  final latitude = _parseCoordinateText(
    latitudeText,
    positiveHemisphere: 'N',
    negativeHemisphere: 'S',
  );
  if (latitude == null) {
    return const ManualCoordinatesResult._(
      errorArabic: 'خط العرض غير مفهوم؛ أدخله رقمًا مثل 30.0444',
      errorEnglish: 'Latitude is not understood; enter a number like 30.0444',
      // Indonesian decimal comma is accepted by the parser too.
      errorIndonesian: 'Lintang tidak dipahami; masukkan angka seperti 30,0444',
    );
  }
  final longitude = _parseCoordinateText(
    longitudeText,
    positiveHemisphere: 'E',
    negativeHemisphere: 'W',
  );
  if (longitude == null) {
    return const ManualCoordinatesResult._(
      errorArabic: 'خط الطول غير مفهوم؛ أدخله رقمًا مثل 31.2357',
      errorEnglish: 'Longitude is not understood; enter a number like 31.2357',
      errorIndonesian: 'Bujur tidak dipahami; masukkan angka seperti 31,2357',
    );
  }
  final error = coordinateErrorArabic(latitude, longitude);
  if (error != null) {
    return ManualCoordinatesResult._(
      errorArabic: error,
      errorEnglish: coordinateErrorEnglish(latitude, longitude),
      errorIndonesian: coordinateErrorIndonesian(latitude, longitude),
    );
  }
  return ManualCoordinatesResult._(
    coordinates: GeoCoordinates._(latitude, longitude),
  );
}

double? _parseCoordinateText(
  String raw, {
  required String positiveHemisphere,
  required String negativeHemisphere,
}) {
  var text = raw.trim();
  if (text.isEmpty || text.length > 32) return null;

  // حرف الاتجاه اختياري واحد فقط في البداية أو النهاية، ويفرض
  // الإشارة. حذفه من أي موضع كان يحوّل «3N0» إلى 30 صامتًا،
  // وحرف ثانٍ/داخلي إدخال ملتبس يُرفض لا يُخمَّن.
  double? hemisphereSign;
  final upper = text.toUpperCase();
  for (final (letter, sign) in [
    (positiveHemisphere, 1.0),
    (negativeHemisphere, -1.0),
  ]) {
    if (upper.startsWith(letter)) {
      hemisphereSign = sign;
      text = text.substring(letter.length).trim();
      break;
    }
    if (upper.endsWith(letter)) {
      hemisphereSign = sign;
      text = text.substring(0, text.length - letter.length).trim();
      break;
    }
  }
  // علامة درجة واحدة في النهاية («33.86° S» بعد نزع الحرف).
  if (text.endsWith('°')) {
    text = text.substring(0, text.length - 1).trim();
  }
  if (text.isEmpty) return null;

  final buffer = StringBuffer();
  for (final rune in text.runes) {
    if (rune >= 0x660 && rune <= 0x669) {
      buffer.writeCharCode(0x30 + rune - 0x660); // ٠-٩
    } else if (rune >= 0x6F0 && rune <= 0x6F9) {
      buffer.writeCharCode(0x30 + rune - 0x6F0); // ۰-۹
    } else if (rune == 0x66B || rune == 0x2C) {
      buffer.write('.'); // ٫ أو فاصلة عشرية
    } else if (rune == 0x2212) {
      buffer.write('-'); // علامة ناقص رياضية
    } else {
      buffer.writeCharCode(rune);
    }
  }
  final normalized = buffer.toString();
  // صورة عشرية صريحة فقط: لا ترميز علمي («3e1» كانت تصير 30)
  // ولا مسافات/درجات داخلية («3 0»/«3°0» كانت تصير 30) ولا
  // حروف متبقية؛ ما يقبله double.tryParse أوسع مما تعنيه خانة
  // إحداثي، والتحويل الصامت هنا موقع آخر لا خطأ إدخال ظاهر.
  if (!RegExp(r'^[+-]?(\d+(\.\d*)?|\.\d+)$').hasMatch(normalized)) {
    return null;
  }
  final value = double.tryParse(normalized);
  if (value == null || !value.isFinite) return null;
  return hemisphereSign == null ? value : value.abs() * hemisphereSign;
}

// ---------------------------------------------------------------------------
// اختيار الموقع وحفظه
// ---------------------------------------------------------------------------

/// مصدر اختيار الموقع.
enum LocationSource {
  /// إحداثيات الجهاز بعد إذن صريح من المستخدم.
  device('موقع الجهاز', 'Device location', 'Lokasi perangkat'),

  /// مدينة مختارة من القائمة.
  city('مدينة مختارة', 'Chosen city', 'Kota pilihan'),

  /// إحداثيات أدخلها المستخدم يدويًا.
  manual('إحداثيات يدوية', 'Manual coordinates', 'Koordinat manual'),

  /// الافتراضي (القاهرة) قبل أي اختيار.
  defaultCity('افتراضي', 'Default', 'Bawaan');

  const LocationSource(this.arabicName, this.englishName, this.indonesianName);

  final String arabicName;
  final String englishName;
  final String indonesianName;

  String nameFor({required bool english}) => english ? englishName : arabicName;

  String nameForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => arabicName,
    AppLanguage.en => englishName,
    AppLanguage.id => indonesianName,
  };
}

/// اختيار موقع واحد صالح لمواقيت الصلاة والقبلة، قابل للحفظ JSON.
class LocationChoice {
  const LocationChoice({
    required this.coordinates,
    required this.source,
    required this.labelArabic,
    this.cityId,
    this.updatedAt,
  });

  /// الافتراضي الحالي في التطبيق: القاهرة، بنفس إحداثيات
  /// `prayer_times.dart` و`qibla.dart` حتى لا يتغير السلوك قبل الاختيار.
  static final LocationChoice defaultCairo = LocationChoice(
    coordinates: GeoCoordinates(30.0444, 31.2357),
    source: LocationSource.defaultCity,
    labelArabic: 'القاهرة (افتراضيًا حتى تختار موقعك)',
    cityId: 'cairo',
  );

  factory LocationChoice.fromCity(KnownCity city, {DateTime? now}) =>
      LocationChoice(
        coordinates: city.coordinates,
        source: LocationSource.city,
        labelArabic: city.arabicName,
        cityId: city.id,
        updatedAt: now,
      );

  factory LocationChoice.manual(
    GeoCoordinates coordinates, {
    String? labelArabic,
    DateTime? now,
  }) => LocationChoice(
    coordinates: coordinates,
    source: LocationSource.manual,
    labelArabic: labelArabic ?? 'إحداثيات يدوية',
    updatedAt: now,
  );

  /// إحداثيات الجهاز تُقرَّب لثلاث خانات عشرية (~100 متر) قبل الحفظ:
  /// دقة تكفي تمامًا لمواقيت الصلاة والقبلة، ولا نخزّن موقعًا أدق
  /// مما تحتاجه الميزة.
  factory LocationChoice.device(GeoCoordinates coordinates, {DateTime? now}) =>
      LocationChoice(
        coordinates: GeoCoordinates(
          double.parse(coordinates.latitude.toStringAsFixed(3)),
          double.parse(coordinates.longitude.toStringAsFixed(3)),
        ),
        source: LocationSource.device,
        labelArabic: 'موقعي الحالي',
        updatedAt: now,
      );

  final GeoCoordinates coordinates;
  final LocationSource source;

  /// اسم يعرض للمستخدم (مدينة، أو «موقعي الحالي»، أو «إحداثيات يدوية»).
  final String labelArabic;

  /// معرّف المدينة من [knownCities] إن كان المصدر مدينة/افتراضيًا.
  final String? cityId;

  /// وقت الاختيار (لإظهار قِدم موقع الجهاز مثلًا)؛ اختياري.
  final DateTime? updatedAt;

  double get latitude => coordinates.latitude;
  double get longitude => coordinates.longitude;

  /// التسمية المعروضة بجانب المواقيت/القبلة.
  String get displayLabel => labelArabic;

  String displayLabelFor({required bool english}) =>
      displayLabelForLanguage(english ? AppLanguage.en : AppLanguage.ar);

  String displayLabelForLanguage(AppLanguage language) {
    if (language == AppLanguage.ar) return labelArabic;
    // اسم المدينة لمصدر مدينة/افتراضي فقط: موقع جهاز/يدوي يحمل
    // cityId قديمًا كان يُعرض «Cairo» بالإنجليزية بينما تسميته
    // العربية «موقعي الحالي» ومواقيته لغير القاهرة.
    final city =
        source == LocationSource.city || source == LocationSource.defaultCity
        ? knownCityById(cityId)
        : null;
    if (city != null) {
      final name = city.nameForLanguage(language);
      if (source != LocationSource.defaultCity) return name;
      return language == AppLanguage.id
          ? '$name (bawaan sampai Anda memilih lokasi)'
          : '$name (default until you choose your location)';
    }
    return switch ((language, source)) {
      (AppLanguage.id, LocationSource.device) => 'Lokasi saya saat ini',
      (AppLanguage.id, LocationSource.manual) => 'Koordinat manual',
      (_, LocationSource.device) => 'My current location',
      (_, LocationSource.manual) => 'Manual coordinates',
      _ => labelArabic,
    };
  }

  Map<String, dynamic> toJson() => {
    'v': 1,
    'latitude': latitude,
    'longitude': longitude,
    'source': source.name,
    'labelArabic': labelArabic,
    'cityId': cityId,
    'updatedAt': updatedAt?.toIso8601String(),
  };

  /// استعادة متسامحة: أي JSON تالف أو إحداثيات خارج الحدود ترجع null
  /// بدل أن تعطّل فتح التطبيق (نفس مبدأ `LocalState.decode`).
  static LocationChoice? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    // إصدار مستقبلي معلن لا يُقرأ كأنه الحالي، كبقية مخازن
    // الطبقة الصارمة؛ غياب الحقل وحده يُتسامح معه لبيانات
    // أقدم. كان هذا المخزن وحده بلا فحص، فشكل v2 مختلف كان
    // يُفسَّر بتخمين ويحرّك المواقيت والقبلة صامتًا.
    if (json.containsKey('v') && json['v'] != 1) return null;
    final coordinates = GeoCoordinates.fromJson(json);
    if (coordinates == null) return null;
    final source = LocationSource.values.firstWhere(
      (s) => s.name == json['source'],
      orElse: () => LocationSource.manual,
    );
    final label = json['labelArabic'];
    final rawCityId = json['cityId'];
    final cityId = rawCityId is String && rawCityId.length <= 64
        ? rawCityId
        : null;
    final updatedAtRaw = json['updatedAt'];
    // مصدر مدينة/افتراضي عقدُه أن الإحداثيات إحداثيات تلك
    // المدينة بعينها: محفوظٌ بمعرّف القاهرة وإحداثيات مدينة
    // أخرى كان يعرض اسم القاهرة فوق مواقيت وقبلة غيرها.
    // المدينة المعروفة تُفرض إحداثياتها الحالية (يحفظ الاختيار
    // إن دُقّقت إحداثياتها بين إصدارين)، والمجهولة تُرفض كلها
    // فيرجع المنسّق للافتراضي الصريح.
    KnownCity? city;
    if (source == LocationSource.city || source == LocationSource.defaultCity) {
      city = knownCityById(cityId);
      if (city == null) return null;
    }
    // خصوصية عند الترحيل: موقع جهاز دقيق من نسخة/إصدار أقدم يُقرَّب
    // لثلاث خانات (~100م) عند القراءة، كما عند الحفظ الجديد.
    final effectiveCoordinates = city != null
        ? city.coordinates
        : source == LocationSource.device
        ? GeoCoordinates(
            double.parse(coordinates.latitude.toStringAsFixed(3)),
            double.parse(coordinates.longitude.toStringAsFixed(3)),
          )
        : coordinates;
    return LocationChoice(
      coordinates: effectiveCoordinates,
      source: source,
      // تسمية المدينة من بياناتها لا من المحفوظ، وإلا اسم مدينة
      // فوق مواقيت أخرى. الافتراضي وحده يحتفظ بتنبيهه الصريح.
      labelArabic: city != null
          ? (source == LocationSource.defaultCity
                ? '${city.arabicName} (افتراضيًا حتى تختار موقعك)'
                : city.arabicName)
          : label is String && label.trim().isNotEmpty
          ? _truncateLabel(label)
          : source.arabicName,
      // معرّف مدينة مع مصدر جهاز/يدوي بقايا لا معنى لها؛
      // إسقاطه يمنع تسمية وبحث مدينة لم يخترها المستخدم.
      cityId:
          source == LocationSource.city || source == LocationSource.defaultCity
          ? cityId
          : null,
      updatedAt: _parseUpdatedAt(updatedAtRaw),
    );
  }

  /// نص JSON واحد، جاهز للحفظ في `LocalStore` لاحقًا أو أي مخزن نصي.
  String encode() => jsonEncode(toJson());

  static LocationChoice? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LocationChoice &&
      other.coordinates == coordinates &&
      other.source == source &&
      other.labelArabic == labelArabic &&
      other.cityId == cityId;

  @override
  int get hashCode => Object.hash(coordinates, source, labelArabic, cityId);

  @override
  String toString() => 'LocationChoice($labelArabic, $coordinates, $source)';
}

/// طابع تحديث بصيغة الحفظ وحدها: `tryParse` وحده كان يطبّع
/// تاريخًا مستحيلًا (٢٠٢٦-٠٢-٣١ ← ٣ مارس) وإزاحة مستحيلة
/// (+99:99) فيُحفظ الطابع المزاح عند الحفظ التالي كأنه حقيقي.
/// المستحيل يسقط وحده إلى null؛ الاختيار نفسه لا يُرفض لطابع.
DateTime? _parseUpdatedAt(Object? raw) {
  if (raw is! String || raw.length > 64) return null;
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d{1,6})?)?(Z|[+-]\d{2}:?\d{2})?$',
  ).firstMatch(raw);
  if (match == null) return null;
  final parts = [for (var i = 1; i <= 5; i++) int.parse(match.group(i)!)];
  final second = int.parse(match.group(6) ?? '0');
  final probe = DateTime.utc(
    parts[0],
    parts[1],
    parts[2],
    parts[3],
    parts[4],
    second,
  );
  final offset = match.group(7);
  var offsetOk = offset == null || offset == 'Z';
  if (!offsetOk) {
    final sign = offset.startsWith('-') ? -1 : 1;
    final digits = offset.substring(1).replaceAll(':', '');
    final minutes =
        sign *
        (int.parse(digits.substring(0, 2)) * 60 +
            int.parse(digits.substring(2)));
    offsetOk =
        int.parse(digits.substring(2)) <= 59 &&
        minutes >= -12 * 60 &&
        minutes <= 14 * 60;
  }
  if (probe.year != parts[0] ||
      probe.month != parts[1] ||
      probe.day != parts[2] ||
      probe.hour != parts[3] ||
      probe.minute != parts[4] ||
      probe.second != second ||
      !offsetOk) {
    return null;
  }
  return DateTime.tryParse(raw);
}

/// اقتطاع تسمية محفوظة لثمانين وحدة ترميز دون قطع زوج سوروجيت
/// (حرف خارج BMP عند الحد كان يترك نصف حرف مشوّهًا في العرض).
String _truncateLabel(String label) {
  if (label.length <= 80) return label;
  var cut = 80;
  final unit = label.codeUnitAt(cut - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) cut--;
  return label.substring(0, cut);
}

/// تحويل الاختيار مباشرة لحاسبة المواقيت والقبلة دون نسخ أرقام في الواجهة.
extension LocationChoiceCalculators on LocationChoice {
  PrayerCalculator prayerCalculator({
    required double timezoneOffsetHours,
    CalculationMethod method = CalculationMethod.egyptian,
    AsrMadhab madhab = AsrMadhab.shafi,
    int hijriOffsetDays = 0,
  }) => PrayerCalculator(
    latitude: latitude,
    longitude: longitude,
    timezoneOffsetHours: timezoneOffsetHours,
    method: method,
    madhab: madhab,
    hijriOffsetDays: hijriOffsetDays,
  );

  QiblaResult qibla() =>
      calculateQibla(latitude: latitude, longitude: longitude);
}

/// مخزن اختيار الموقع محليًا.
abstract interface class LocationChoiceStore {
  Future<LocationChoice?> load();
  Future<void> save(LocationChoice choice);
  Future<void> clear();
}

/// حفظ فعلي على الجهاز عبر SharedPreferences، بمفتاح مستقل عن
/// `LocalState` حتى يبقى الدمج في `LocalStore` قرارًا لاحقًا للمنسّق.
class SharedPrefsLocationChoiceStore implements LocationChoiceStore {
  const SharedPrefsLocationChoiceStore();

  static const String storageKey = 'isghaa.location_choice.v1';

  /// سلسلة كتابات مشتركة بين كل النسخ (بطاقة العبادة وبطاقة
  /// الإعدادات وإعادة الجدولة من التخزين): كتابتان متزامنتان لا
  /// تصلان القرص خارج ترتيبهما، وقراءة بعد كتابة بدأت تنتظرها
  /// فلا ترجع بالموقع القديم.
  static Future<void> _tail = Future<void>.value();

  Future<void> _enqueue(Future<void> Function() write) {
    final run = _tail.then((_) => write());
    _tail = run.catchError((_) {});
    return run;
  }

  @override
  Future<LocationChoice?> load() async {
    await _tail;
    final prefs = await SharedPreferences.getInstance();
    return LocationChoice.decode(safePrefsString(prefs, storageKey));
  }

  @override
  Future<void> save(LocationChoice choice) => _enqueue(() async {
    final prefs = await SharedPreferences.getInstance();
    // false = لم تصل القرص: تُرمى كبقية مخازن الطبقة، وإلا
    // أُعيدت جدولة الإشعارات من التخزين بالموقع القديم بينما
    // تعرض الواجهة الجديد، وعاد الاختيار عند الفتح التالي.
    if (!await prefs.setString(storageKey, choice.encode())) {
      throw StateError('location choice save failed');
    }
  });

  @override
  Future<void> clear() => _enqueue(() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(storageKey)) {
      throw StateError('location choice clear failed');
    }
  });
}

/// مخزن ذاكرة للاختبارات والمعاينة.
class MemoryLocationChoiceStore implements LocationChoiceStore {
  MemoryLocationChoiceStore([LocationChoice? initial]) : _choice = initial;

  LocationChoice? _choice;
  int saveCount = 0;

  @override
  Future<LocationChoice?> load() async =>
      LocationChoice.decode(_choice?.encode());

  @override
  Future<void> save(LocationChoice choice) async {
    saveCount++;
    _choice = LocationChoice.decode(choice.encode());
  }

  @override
  Future<void> clear() async => _choice = null;
}

// ---------------------------------------------------------------------------
// مدن معروفة بإحداثيات مركزها التقريبية
// ---------------------------------------------------------------------------

/// مدينة في قائمة الاختيار اليدوي. الإحداثيات تقريبية لمركز المدينة،
/// وهي دقة كافية لمواقيت الصلاة واتجاه القبلة (فروق داخل المدينة
/// ثوانٍ/أجزاء درجة)، وليست بديلًا عن موقع الجهاز لمن أراد أدق.
class KnownCity {
  const KnownCity({
    required this.id,
    required this.arabicName,
    required this.countryArabic,
    required this.englishName,
    required this.countryEnglish,
    required this.coordinates,
  });

  final String id;
  final String arabicName;
  final String countryArabic;
  final String englishName;
  final String countryEnglish;
  final GeoCoordinates coordinates;

  String get displayName => '$arabicName — $countryArabic';

  String displayNameFor({required bool english}) =>
      english ? '$englishName — $countryEnglish' : displayName;

  String nameFor({required bool english}) => english ? englishName : arabicName;

  /// Indonesian city/country names; every [knownCities] entry must
  /// have both (pinned by test/i18n_indonesian_test.dart).
  String get indonesianName => kIndonesianCityNames[id] ?? englishName;
  String get countryIndonesian =>
      kIndonesianCountryNames[countryEnglish] ?? countryEnglish;

  String nameForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => arabicName,
    AppLanguage.en => englishName,
    AppLanguage.id => indonesianName,
  };

  String displayNameForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => displayName,
    AppLanguage.en => '$englishName — $countryEnglish',
    AppLanguage.id => '$indonesianName — $countryIndonesian',
  };
}

/// Indonesian names for the [knownCities] ids.
const Map<String, String> kIndonesianCityNames = {
  'cairo': 'Kairo',
  'giza': 'Giza',
  'alexandria': 'Iskandariah',
  'mansoura': 'Mansurah',
  'tanta': 'Tanta',
  'zagazig': 'Zagazig',
  'ismailia': 'Ismailiyah',
  'port-said': 'Port Said',
  'suez': 'Suez',
  'damietta': 'Damietta',
  'fayoum': 'Fayyum',
  'beni-suef': 'Beni Suef',
  'minya': 'Minya',
  'asyut': 'Asyut',
  'sohag': 'Sohag',
  'luxor': 'Luxor',
  'aswan': 'Aswan',
  'hurghada': 'Hurghada',
  'sharm-el-sheikh': 'Sharm El Sheikh',
  'makkah': 'Mekah',
  'madinah': 'Madinah',
  'riyadh': 'Riyadh',
  'jeddah': 'Jeddah',
  'dubai': 'Dubai',
  'abu-dhabi': 'Abu Dhabi',
  'doha': 'Doha',
  'kuwait-city': 'Kota Kuwait',
  'amman': 'Amman',
  'jerusalem': 'Yerusalem',
  'damascus': 'Damaskus',
  'beirut': 'Beirut',
  'baghdad': 'Bagdad',
  'khartoum': 'Khartoum',
  'tripoli': 'Tripoli',
  'tunis': 'Tunis',
  'algiers': 'Aljir',
  'rabat': 'Rabat',
  'casablanca': 'Casablanca',
  'istanbul': 'Istanbul',
  'jakarta': 'Jakarta',
  'kuala-lumpur': 'Kuala Lumpur',
  'london': 'London',
  'paris': 'Paris',
  'new-york': 'New York',
};

/// Indonesian country names keyed by the English country name used
/// in [knownCities].
const Map<String, String> kIndonesianCountryNames = {
  'Egypt': 'Mesir',
  'Saudi Arabia': 'Arab Saudi',
  'UAE': 'Uni Emirat Arab',
  'Qatar': 'Qatar',
  'Kuwait': 'Kuwait',
  'Jordan': 'Yordania',
  'Palestine': 'Palestina',
  'Syria': 'Suriah',
  'Lebanon': 'Lebanon',
  'Iraq': 'Irak',
  'Sudan': 'Sudan',
  'Libya': 'Libia',
  'Tunisia': 'Tunisia',
  'Algeria': 'Aljazair',
  'Morocco': 'Maroko',
  'Türkiye': 'Turki',
  'Indonesia': 'Indonesia',
  'Malaysia': 'Malaysia',
  'United Kingdom': 'Inggris',
  'France': 'Prancis',
  'USA': 'Amerika Serikat',
};

KnownCity _city(
  String id,
  String name,
  String country,
  String englishName,
  String countryEnglish,
  double latitude,
  double longitude,
) => KnownCity(
  id: id,
  arabicName: name,
  countryArabic: country,
  englishName: englishName,
  countryEnglish: countryEnglish,
  coordinates: GeoCoordinates(latitude, longitude),
);

/// مدن مصر أولًا (جمهور التطبيق الأول) ثم مدن عربية وإسلامية وعالمية
/// شائعة. القائمة ثابتة محلية: بلا إنترنت وبلا خدمة خرائط.
final List<KnownCity> knownCities = List.unmodifiable([
  _city('cairo', 'القاهرة', 'مصر', 'Cairo', 'Egypt', 30.0444, 31.2357),
  _city('giza', 'الجيزة', 'مصر', 'Giza', 'Egypt', 30.0131, 31.2089),
  _city(
    'alexandria',
    'الإسكندرية',
    'مصر',
    'Alexandria',
    'Egypt',
    31.2001,
    29.9187,
  ),
  _city('mansoura', 'المنصورة', 'مصر', 'Mansoura', 'Egypt', 31.0409, 31.3785),
  _city('tanta', 'طنطا', 'مصر', 'Tanta', 'Egypt', 30.7865, 31.0004),
  _city('zagazig', 'الزقازيق', 'مصر', 'Zagazig', 'Egypt', 30.5877, 31.5020),
  _city(
    'ismailia',
    'الإسماعيلية',
    'مصر',
    'Ismailia',
    'Egypt',
    30.5965,
    32.2715,
  ),
  _city('port-said', 'بورسعيد', 'مصر', 'Port Said', 'Egypt', 31.2653, 32.3019),
  _city('suez', 'السويس', 'مصر', 'Suez', 'Egypt', 29.9668, 32.5498),
  _city('damietta', 'دمياط', 'مصر', 'Damietta', 'Egypt', 31.4175, 31.8144),
  _city('fayoum', 'الفيوم', 'مصر', 'Fayoum', 'Egypt', 29.3084, 30.8428),
  _city('beni-suef', 'بني سويف', 'مصر', 'Beni Suef', 'Egypt', 29.0661, 31.0994),
  _city('minya', 'المنيا', 'مصر', 'Minya', 'Egypt', 28.1099, 30.7503),
  _city('asyut', 'أسيوط', 'مصر', 'Asyut', 'Egypt', 27.1809, 31.1837),
  _city('sohag', 'سوهاج', 'مصر', 'Sohag', 'Egypt', 26.5570, 31.6948),
  _city('luxor', 'الأقصر', 'مصر', 'Luxor', 'Egypt', 25.6872, 32.6396),
  _city('aswan', 'أسوان', 'مصر', 'Aswan', 'Egypt', 24.0889, 32.8998),
  _city('hurghada', 'الغردقة', 'مصر', 'Hurghada', 'Egypt', 27.2579, 33.8116),
  _city(
    'sharm-el-sheikh',
    'شرم الشيخ',
    'مصر',
    'Sharm El Sheikh',
    'Egypt',
    27.9158,
    34.3300,
  ),
  _city(
    'makkah',
    'مكة المكرمة',
    'السعودية',
    'Makkah',
    'Saudi Arabia',
    21.4225,
    39.8262,
  ),
  _city(
    'madinah',
    'المدينة المنورة',
    'السعودية',
    'Madinah',
    'Saudi Arabia',
    24.4672,
    39.6111,
  ),
  _city(
    'riyadh',
    'الرياض',
    'السعودية',
    'Riyadh',
    'Saudi Arabia',
    24.7136,
    46.6753,
  ),
  _city(
    'jeddah',
    'جدة',
    'السعودية',
    'Jeddah',
    'Saudi Arabia',
    21.4858,
    39.1925,
  ),
  _city('dubai', 'دبي', 'الإمارات', 'Dubai', 'UAE', 25.2048, 55.2708),
  _city(
    'abu-dhabi',
    'أبو ظبي',
    'الإمارات',
    'Abu Dhabi',
    'UAE',
    24.4539,
    54.3773,
  ),
  _city('doha', 'الدوحة', 'قطر', 'Doha', 'Qatar', 25.2854, 51.5310),
  _city(
    'kuwait-city',
    'مدينة الكويت',
    'الكويت',
    'Kuwait City',
    'Kuwait',
    29.3759,
    47.9774,
  ),
  _city('amman', 'عمّان', 'الأردن', 'Amman', 'Jordan', 31.9539, 35.9106),
  _city(
    'jerusalem',
    'القدس',
    'فلسطين',
    'Jerusalem',
    'Palestine',
    31.7683,
    35.2137,
  ),
  _city('damascus', 'دمشق', 'سوريا', 'Damascus', 'Syria', 33.5138, 36.2765),
  _city('beirut', 'بيروت', 'لبنان', 'Beirut', 'Lebanon', 33.8938, 35.5016),
  _city('baghdad', 'بغداد', 'العراق', 'Baghdad', 'Iraq', 33.3152, 44.3661),
  _city(
    'khartoum',
    'الخرطوم',
    'السودان',
    'Khartoum',
    'Sudan',
    15.5007,
    32.5599,
  ),
  _city('tripoli', 'طرابلس', 'ليبيا', 'Tripoli', 'Libya', 32.8872, 13.1913),
  _city('tunis', 'تونس', 'تونس', 'Tunis', 'Tunisia', 36.8065, 10.1815),
  _city('algiers', 'الجزائر', 'الجزائر', 'Algiers', 'Algeria', 36.7538, 3.0588),
  _city('rabat', 'الرباط', 'المغرب', 'Rabat', 'Morocco', 33.9716, -6.8498),
  _city(
    'casablanca',
    'الدار البيضاء',
    'المغرب',
    'Casablanca',
    'Morocco',
    33.5731,
    -7.5898,
  ),
  _city(
    'istanbul',
    'إسطنبول',
    'تركيا',
    'Istanbul',
    'Türkiye',
    41.0082,
    28.9784,
  ),
  _city(
    'jakarta',
    'جاكرتا',
    'إندونيسيا',
    'Jakarta',
    'Indonesia',
    -6.2088,
    106.8456,
  ),
  _city(
    'kuala-lumpur',
    'كوالالمبور',
    'ماليزيا',
    'Kuala Lumpur',
    'Malaysia',
    3.1390,
    101.6869,
  ),
  _city(
    'london',
    'لندن',
    'بريطانيا',
    'London',
    'United Kingdom',
    51.5074,
    -0.1278,
  ),
  _city('paris', 'باريس', 'فرنسا', 'Paris', 'France', 48.8566, 2.3522),
  _city('new-york', 'نيويورك', 'أمريكا', 'New York', 'USA', 40.7128, -74.0060),
]);

KnownCity? knownCityById(String? id) {
  if (id == null) return null;
  for (final city in knownCities) {
    if (city.id == id) return city;
  }
  return null;
}

/// بحث بالاسم أو الدولة بكل اللغات الثلاث؛ نص فارغ يعيد القائمة
/// كلها. المطابقة متسامحة مع صور الكتابة الشائعة: «القاهره» و«مكه»
/// و«اسكندريه» تجد مدنها (ة/ه، همزات الألف، ي/ى، تشكيل وتطويل)،
/// و«turkiye» تجد Türkiye (طيّ علامات اللاتينية) — بحث حرفي كان
/// يرجع قائمة فارغة لكتابة صحيحة المعنى فيظن المستخدم مدينته غائبة.
List<KnownCity> searchKnownCities(String query) {
  final needle = _foldCitySearch(query.trim());
  if (needle.isEmpty) return knownCities;
  return [
    for (final city in knownCities)
      if (_foldCitySearch(city.arabicName).contains(needle) ||
          _foldCitySearch(city.countryArabic).contains(needle) ||
          _foldCitySearch(city.englishName).contains(needle) ||
          _foldCitySearch(city.countryEnglish).contains(needle) ||
          _foldCitySearch(city.indonesianName).contains(needle) ||
          _foldCitySearch(city.countryIndonesian).contains(needle))
        city,
  ];
}

/// طيّ صور الحروف لبحث المدن فقط (لا يغيّر أي اسم معروض):
/// عربيًا تُحذف الحركات والتطويل وتُوحَّد ة→ه، ى→ي، إ/أ/آ→ا،
/// ؤ→و، ئ→ي؛ ولاتينيًا تُطوى العلامات الشائعة لحروفها المجردة.
String _foldCitySearch(String text) {
  const latinFold = {
    'à': 'a',
    'á': 'a',
    'â': 'a',
    'ä': 'a',
    'ã': 'a',
    'å': 'a',
    'è': 'e',
    'é': 'e',
    'ê': 'e',
    'ë': 'e',
    'ì': 'i',
    'í': 'i',
    'î': 'i',
    'ï': 'i',
    'ı': 'i',
    'ò': 'o',
    'ó': 'o',
    'ô': 'o',
    'ö': 'o',
    'õ': 'o',
    'ù': 'u',
    'ú': 'u',
    'û': 'u',
    'ü': 'u',
    'ç': 'c',
    'ş': 's',
    'ğ': 'g',
    'ñ': 'n',
    'ÿ': 'y',
  };
  final buffer = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    // حركات عربية (064B–0652، 0670) وتطويل (0640): تُحذف.
    if ((rune >= 0x064B && rune <= 0x0652) ||
        rune == 0x0670 ||
        rune == 0x0640) {
      continue;
    }
    final char = String.fromCharCode(rune);
    buffer.write(switch (char) {
      'ة' => 'ه',
      'ى' => 'ي',
      'إ' || 'أ' || 'آ' => 'ا',
      'ؤ' => 'و',
      'ئ' => 'ي',
      _ => latinFold[char] ?? char,
    });
  }
  return buffer.toString();
}

// ---------------------------------------------------------------------------
// منفذ موقع الجهاز (يُستدعى بفعل المستخدم فقط)
// ---------------------------------------------------------------------------

/// سبب تعذّر موقع الجهاز، برسالة عربية وإرشاد للبديل اليدوي.
enum LocationFailureReason {
  permissionDenied(
    'لم يُمنح إذن الموقع',
    'لا مشكلة؛ اختر مدينتك من القائمة أو أدخل الإحداثيات يدويًا بالأسفل.',
    'Location permission was not granted',
    'No problem; pick your city from the list or enter coordinates manually below.',
    'Izin lokasi tidak diberikan',
    'Tidak masalah; pilih kota Anda dari daftar atau masukkan koordinat manual di bawah.',
  ),
  permissionDeniedForever(
    'إذن الموقع مرفوض نهائيًا من إعدادات الجهاز',
    'يمكنك تفعيله من إعدادات التطبيق، أو اختيار مدينة/إدخال يدوي بالأسفل.',
    'Location permission is permanently denied in device settings',
    'You can enable it in the app settings, or pick a city / enter coordinates manually below.',
    'Izin lokasi ditolak permanen di pengaturan perangkat',
    'Anda dapat mengaktifkannya di pengaturan aplikasi, atau memilih kota / memasukkan koordinat manual di bawah.',
  ),
  serviceDisabled(
    'خدمة الموقع مغلقة في الجهاز',
    'فعّل الموقع من إعدادات الجهاز ثم حاول مجددًا، أو اختر مدينة بالأسفل.',
    'Location service is off on this device',
    'Turn location on in device settings and try again, or pick a city below.',
    'Layanan lokasi mati di perangkat ini',
    'Nyalakan lokasi di pengaturan perangkat dan coba lagi, atau pilih kota di bawah.',
  ),
  timeout(
    'تأخر تحديد الموقع',
    'حاول مجددًا في مكان مفتوح، أو اختر مدينة/أدخل الإحداثيات يدويًا.',
    'Locating took too long',
    'Try again in an open place, or pick a city / enter coordinates manually.',
    'Menentukan lokasi terlalu lama',
    'Coba lagi di tempat terbuka, atau pilih kota / masukkan koordinat manual.',
  ),
  invalidCoordinates(
    'وصلت إحداثيات غير صالحة من الجهاز',
    'اختر مدينة من القائمة أو أدخل الإحداثيات يدويًا بالأسفل.',
    'Received invalid coordinates from the device',
    'Pick a city from the list or enter coordinates manually below.',
    'Menerima koordinat tidak valid dari perangkat',
    'Pilih kota dari daftar atau masukkan koordinat manual di bawah.',
  ),
  unavailable(
    'تعذّر تحديد الموقع حاليًا',
    'اختر مدينة من القائمة أو أدخل الإحداثيات يدويًا بالأسفل.',
    'Could not determine location right now',
    'Pick a city from the list or enter coordinates manually below.',
    'Lokasi tidak dapat ditentukan sekarang',
    'Pilih kota dari daftar atau masukkan koordinat manual di bawah.',
  );

  const LocationFailureReason(
    this.arabicMessage,
    this.arabicGuidance,
    this.englishMessage,
    this.englishGuidance,
    this.indonesianMessage,
    this.indonesianGuidance,
  );

  final String arabicMessage;
  final String arabicGuidance;
  final String englishMessage;
  final String englishGuidance;
  final String indonesianMessage;
  final String indonesianGuidance;

  String messageFor({required bool english}) =>
      english ? englishMessage : arabicMessage;

  String guidanceFor({required bool english}) =>
      english ? englishGuidance : arabicGuidance;

  String messageForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => arabicMessage,
    AppLanguage.en => englishMessage,
    AppLanguage.id => indonesianMessage,
  };

  String guidanceForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => arabicGuidance,
    AppLanguage.en => englishGuidance,
    AppLanguage.id => indonesianGuidance,
  };

  /// هل يفيد زر فتح الإعدادات لهذا السبب؟
  bool get canOpenSettings =>
      this == LocationFailureReason.permissionDeniedForever ||
      this == LocationFailureReason.serviceDisabled;
}

/// نتيجة محاولة موقع الجهاز: نجاح باختيار، أو فشل بسبب واضح.
/// الفشل ليس استثناءً؛ الواجهة تعرض البديل اليدوي دائمًا.
sealed class LocationAttempt {
  const LocationAttempt();

  bool get isSuccess => this is LocationSuccess;
}

final class LocationSuccess extends LocationAttempt {
  const LocationSuccess(this.choice);

  final LocationChoice choice;
}

final class LocationFailure extends LocationAttempt {
  const LocationFailure(this.reason);

  final LocationFailureReason reason;
}

/// منفذ موقع الجهاز المجرد (نفس أسلوب `CompassPort` في القبلة).
///
/// العقد: [requestCurrentLocation] قد يطلب إذن النظام، لذلك **لا يُستدعى
/// إلا بفعل صريح من المستخدم**. إنشاء المنفذ نفسه لا يطلب شيئًا.
abstract class LocationPort {
  const LocationPort();

  Future<LocationAttempt> requestCurrentLocation();

  /// فتح إعدادات الجهاز المناسبة لسبب الفشل إن أمكن؛ false إن تعذّر.
  Future<bool> openSettingsFor(LocationFailureReason reason) async => false;
}

/// تنفيذ ثابت للاختبارات والمعاينة: نتيجة واحدة مع عدّ الاستدعاءات
/// لإثبات أن الإذن لا يُطلب قبل فعل المستخدم.
class FixedLocationPort extends LocationPort {
  FixedLocationPort(this.attempt);

  factory FixedLocationPort.success(GeoCoordinates coordinates) =>
      FixedLocationPort(LocationSuccess(LocationChoice.device(coordinates)));

  factory FixedLocationPort.failure(LocationFailureReason reason) =>
      FixedLocationPort(LocationFailure(reason));

  final LocationAttempt attempt;
  int requestCount = 0;

  @override
  Future<LocationAttempt> requestCurrentLocation() async {
    requestCount++;
    return attempt;
  }
}

/// التنفيذ الحقيقي بحزمة geolocator (رخصتها MIT، متوافقة مع AGPL).
///
/// لا يُستدعى إلا من زر المستخدم. يتحقق من خدمة الموقع ثم الإذن
/// (ويطلبه إن كان قابلًا للطلب)، ثم يقرأ موضعًا واحدًا بدقة متوسطة
/// ومهلة زمنية، بلا تتبع مستمر وبلا إرسال لأي خادم.
class GeolocatorLocationPort extends LocationPort {
  const GeolocatorLocationPort({
    this.timeLimit = const Duration(seconds: 15),
    this.clock,
  });

  /// أقصى انتظار لقراءة الموضع قبل الرجوع للبديل اليدوي.
  final Duration timeLimit;

  /// ساعة بديلة للاختبار؛ الافتراضي ساعة الجهاز.
  final DateTime Function()? clock;

  @override
  Future<LocationAttempt> requestCurrentLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const LocationFailure(LocationFailureReason.serviceDisabled);
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied) {
        return const LocationFailure(LocationFailureReason.permissionDenied);
      }
      if (permission == LocationPermission.deniedForever) {
        return const LocationFailure(
          LocationFailureReason.permissionDeniedForever,
        );
      }
      // whileInUse/always: ممنوح. unableToDetermine (ويب غالبًا):
      // المستخدم ضغط الزر أصلًا، فمحاولة القراءة هي التي تطلب الإذن هناك،
      // ورفضها يصل كاستثناء يُحوَّل لسبب واضح بالأسفل.
      final position = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: timeLimit,
        ),
      );
      final coordinates = GeoCoordinates.tryCreate(
        position.latitude,
        position.longitude,
      );
      if (coordinates == null) {
        return const LocationFailure(LocationFailureReason.invalidCoordinates);
      }
      return LocationSuccess(
        LocationChoice.device(
          coordinates,
          now: clock?.call() ?? DateTime.now(),
        ),
      );
    } on TimeoutException {
      return const LocationFailure(LocationFailureReason.timeout);
    } on LocationServiceDisabledException {
      return const LocationFailure(LocationFailureReason.serviceDisabled);
    } on PermissionDeniedException {
      return const LocationFailure(LocationFailureReason.permissionDenied);
    } catch (_) {
      // يشمل غياب تعريف الإذن في المنصة (PermissionDefinitionsNotFound)
      // وأي خطأ منصة آخر: البديل اليدوي يعمل دائمًا، فلا انهيار.
      return const LocationFailure(LocationFailureReason.unavailable);
    }
  }

  @override
  Future<bool> openSettingsFor(LocationFailureReason reason) async {
    try {
      return switch (reason) {
        LocationFailureReason.permissionDeniedForever =>
          await Geolocator.openAppSettings(),
        LocationFailureReason.serviceDisabled =>
          await Geolocator.openLocationSettings(),
        _ => false,
      };
    } catch (_) {
      return false;
    }
  }
}

/// نتيجة حسم الموقع: الاختيار النهائي وهل جاء من بديل بعد فشل الجهاز.
class LocationResolution {
  const LocationResolution({
    required this.choice,
    required this.requestedDevice,
    required this.usedFallback,
    this.failureReason,
  });

  final LocationChoice choice;

  /// هل طُلب موقع الجهاز فعلًا (بفعل المستخدم)؟
  final bool requestedDevice;

  /// هل الاختيار النهائي هو البديل لأن موقع الجهاز تعذّر؟
  final bool usedFallback;

  final LocationFailureReason? failureReason;
}

/// يحسم الموقع دون مفاجآت:
/// - [useDeviceLocation] = false: لا يُلمس المنفذ أصلًا (لا إذن)،
///   ويرجع [fallback] أو الافتراضي.
/// - true ونجح الجهاز: اختيار الجهاز.
/// - true وفشل (رفض إذن/خدمة مغلقة/مهلة...): يرجع [fallback]
///   (اختيار يدوي/مدينة سابق أو الافتراضي) مع سبب الفشل لعرضه.
Future<LocationResolution> resolveLocation({
  required LocationPort port,
  required bool useDeviceLocation,
  LocationChoice? fallback,
}) async {
  final fallbackChoice = fallback ?? LocationChoice.defaultCairo;
  if (!useDeviceLocation) {
    return LocationResolution(
      choice: fallbackChoice,
      requestedDevice: false,
      usedFallback: false,
    );
  }
  final attempt = await port.requestCurrentLocation();
  return switch (attempt) {
    LocationSuccess(:final choice) => LocationResolution(
      choice: choice,
      requestedDevice: true,
      usedFallback: false,
    ),
    LocationFailure(:final reason) => LocationResolution(
      choice: fallbackChoice,
      requestedDevice: true,
      usedFallback: true,
      failureReason: reason,
    ),
  };
}

// ---------------------------------------------------------------------------
// ويدجت اختيار الموقع
// ---------------------------------------------------------------------------

/// ألوان بسيطة للويدجت، تُبنى من Palette التطبيق عند الربط،
/// وإن لم تُمرَّر أُخذت من ثيم Material الحالي (نفس أسلوب المواقيت).
class LocationPalette {
  const LocationPalette({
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

/// بطاقة اختيار الموقع عربيًا RTL:
/// - تعرض الاختيار الحالي وإحداثياته ومصدره.
/// - زر «استخدام موقعي الحالي» هو وحده ما يطلب إذن الموقع.
/// - قائمة مدن وإدخال يدوي متاحان دائمًا بلا إذن، وهما البديل عند الرفض.
/// - عند تمرير [store] يُحمَّل الاختيار المحفوظ (بلا طلب إذن) ويُحفظ
///   كل اختيار جديد؛ و[onChanged] يُعلم الوالد ليحدّث المواقيت/القبلة.
class LocationPickerCard extends StatefulWidget {
  const LocationPickerCard({
    super.key,
    this.initialChoice,
    this.port = const GeolocatorLocationPort(),
    this.store,
    this.onChanged,
    this.palette,
  });

  /// null = الافتراضي (القاهرة) حتى يُحمَّل المحفوظ إن وُجد.
  final LocationChoice? initialChoice;

  /// منفذ الجهاز؛ لا يُستدعى إلا عند ضغط زر الموقع.
  final LocationPort port;

  /// مخزن محلي اختياري للحفظ/الاستعادة.
  final LocationChoiceStore? store;

  final ValueChanged<LocationChoice>? onChanged;
  final LocationPalette? palette;

  @override
  State<LocationPickerCard> createState() => _LocationPickerCardState();
}

class _LocationPickerCardState extends State<LocationPickerCard> {
  late LocationChoice _choice;
  bool _busy = false;
  bool _userChanged = false;

  /// يزيد مع كل اختيار صريح، حتى لا تطغى نتيجة جهاز متأخرة على
  /// اختيار يدوي/مدينة أحدث منها.
  int _changeGeneration = 0;
  String _cityQuery = '';
  LocationFailureReason? _failureReason;
  String? _manualError;
  String? _selectedCityId;
  late final TextEditingController _latitudeController;
  late final TextEditingController _longitudeController;

  @override
  void initState() {
    super.initState();
    _choice = widget.initialChoice ?? LocationChoice.defaultCairo;
    _selectedCityId = _choice.cityId;
    _latitudeController = TextEditingController(
      text: _choice.latitude.toStringAsFixed(4),
    );
    _longitudeController = TextEditingController(
      text: _choice.longitude.toStringAsFixed(4),
    );
    // تحميل المحفوظ فقط؛ لا إذن موقع هنا أبدًا.
    final store = widget.store;
    if (store != null) {
      store
          .load()
          .then((saved) {
            if (!mounted || saved == null || _userChanged) return;
            if (saved == _choice) return;
            setState(() => _applyChoice(saved, notify: false));
            widget.onChanged?.call(saved);
          })
          .catchError((Object _) {
            // تعذّر قراءة المحفوظ: يبقى الافتراضي/الممرَّر، بلا تعطيل.
          });
    }
  }

  @override
  void didUpdateWidget(LocationPickerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.initialChoice;
    // تغيير خارجي من الوالد يُقبل؛ أما صدى onChanged نفسه فيساوي
    // الاختيار الحالي فلا يفعل شيئًا (لا حلقة تحديث).
    if (incoming != null &&
        incoming != oldWidget.initialChoice &&
        incoming != _choice) {
      // اختيار خارجي أحدث: يُعامل كاختيار صريح، فلا تطغى عليه
      // نتيجة جهاز متأخرة ولا تحميل المحفوظ، وتُمسح رسائل الحالة
      // القديمة التي لم تعد تخص الاختيار المعروض.
      _userChanged = true;
      _changeGeneration++;
      _failureReason = null;
      _manualError = null;
      _applyChoice(incoming, notify: false);
    }
  }

  @override
  void dispose() {
    _latitudeController.dispose();
    _longitudeController.dispose();
    super.dispose();
  }

  void _applyChoice(LocationChoice choice, {bool notify = true}) {
    _choice = choice;
    _selectedCityId = choice.cityId;
    _latitudeController.text = choice.latitude.toStringAsFixed(4);
    _longitudeController.text = choice.longitude.toStringAsFixed(4);
    if (notify) widget.onChanged?.call(choice);
  }

  /// true إن حُفظ فعلًا (أو لا مخزن أصلًا: اختيار جلسة مقصود).
  /// فشل الحفظ لا يلغي الاختيار الحالي في الجلسة، لكنه لا
  /// يُبتلع صامتًا: المستخدم يعرف أنه قد لا يبقى بعد الإغلاق،
  /// وإعادة الجدولة من التخزين ستقرأ الموقع السابق.
  Future<bool> _persist(LocationChoice choice) async {
    final store = widget.store;
    if (store == null) return true;
    try {
      await store.save(choice);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _choose(LocationChoice choice) async {
    _userChanged = true;
    final generation = ++_changeGeneration;
    // الحفظ قبل إشعار الوالد: منسّق الإعدادات يعيد جدولة
    // الإشعارات بقراءة الموقع من التخزين، فإشعاره قبل اكتمال
    // الحفظ كان يعيد الجدولة بالموقع القديم ويبقيها عليه.
    final saved = await _persist(choice);
    // اختيار أحدث بدأ أثناء الحفظ يكسب؛ لا نطبّق الأقدم فوقه
    // ولا نعلن فشل حفظه إن نجح حفظ الأحدث.
    if (!mounted || generation != _changeGeneration) return;
    setState(() {
      _failureReason = null;
      _manualError = null;
      _applyChoice(choice);
    });
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تعذّر الحفظ على هذا الجهاز؛ التغيير ظاهر الآن لكنه قد لا يبقى بعد إغلاق التطبيق.'
                .tr(context.language),
          ),
        ),
      );
    }
  }

  Future<void> _useDeviceLocation() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failureReason = null;
    });
    // الاختيار الحالي (يدوي/مدينة/افتراضي) هو البديل عند أي فشل،
    // فلا يضيع اختيار المستخدم إن رفض الإذن.
    final generationAtStart = _changeGeneration;
    LocationResolution resolution;
    try {
      resolution = await resolveLocation(
        port: widget.port,
        useDeviceLocation: true,
        fallback: _choice,
      );
    } catch (_) {
      // منفذ مخصص رمى بدل نتيجة فشل: نعامله كتعذّر، ولا يعلق الزر.
      resolution = LocationResolution(
        choice: _choice,
        requestedDevice: true,
        usedFallback: true,
        failureReason: LocationFailureReason.unavailable,
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (_changeGeneration != generationAtStart) {
      // اختار المستخدم مدينة/يدويًا أثناء الانتظار: اختياره الأحدث يبقى.
      return;
    }
    if (resolution.usedFallback) {
      setState(() => _failureReason = resolution.failureReason);
      return;
    }
    await _choose(resolution.choice);
  }

  Future<void> _saveManual() async {
    final result = parseManualCoordinates(
      _latitudeController.text,
      _longitudeController.text,
    );
    if (!result.isValid) {
      setState(() => _manualError = result.errorForLanguage(context.language));
      return;
    }
    await _choose(
      LocationChoice.manual(result.coordinates!, now: DateTime.now()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette =
        widget.palette ??
        LocationPalette(
          surface: scheme.surface,
          primary: scheme.primary,
          accent: scheme.secondary,
          text: scheme.onSurface,
          muted: scheme.onSurfaceVariant,
        );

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
              children: [
                Icon(Icons.place_outlined, color: palette.primary, size: 20),
                const SizedBox(width: 8),
                // Expanded حتى يلتفّ العنوان على عرض ضيق/خط كبير
                // بدل أن يفيض الصف أفقيًا.
                Expanded(
                  child: Text(
                    s.locationCardTitle,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${s.fmt(s.locationCurrentTemplate, {'label': _choice.displayLabelForLanguage(context.language), 'lat': _choice.latitude.toStringAsFixed(4), 'lng': _choice.longitude.toStringAsFixed(4)})} — ${_choice.source.nameForLanguage(context.language)}',
              style: TextStyle(color: palette.text, fontSize: 14),
            ),
            const SizedBox(height: 6),
            Text(
              s.locationOptionalNote,
              style: TextStyle(color: palette.muted, fontSize: 13),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('useDeviceLocationButton'),
              onPressed: _busy ? null : _useDeviceLocation,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location),
              // الزر نفسه يلفّ النص (Flexible داخليًا)؛ المحاذاة
              // للوسط حتى يبدو الالتفاف عند خط كبير متناسقًا.
              label: Text(
                _busy ? s.locationLocating : s.locationUseMine,
                textAlign: TextAlign.center,
              ),
            ),
            if (_failureReason != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: palette.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: palette.accent.withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // liveRegion: قارئ الشاشة ينطق سبب الرفض فور
                    // ظهوره بدل أن يمر صامتًا بعد ضغط الزر.
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        '${_failureReason!.messageForLanguage(context.language)}. '
                        '${_failureReason!.guidanceForLanguage(context.language)}',
                        style: TextStyle(color: palette.text, fontSize: 14),
                      ),
                    ),
                    if (_failureReason!.canOpenSettings)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          onPressed: () => widget.port
                              .openSettingsFor(_failureReason!)
                              .catchError((Object _) => false),
                          child: Text(s.locationOpenSettings),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              s.locationOrPickCity,
              style: TextStyle(
                color: palette.text,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextField(
              key: const ValueKey('knownCitySearchField'),
              decoration: InputDecoration(
                labelText: s.locationSearchCity,
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (value) => setState(() => _cityQuery = value),
            ),
            const SizedBox(height: 8),
            Builder(
              builder: (context) {
                final visibleCities = searchKnownCities(_cityQuery);
                final selectedVisible = visibleCities.any(
                  (city) => city.id == _selectedCityId,
                );
                return DropdownButton<String>(
                  key: const ValueKey('knownCityDropdown'),
                  isExpanded: true,
                  value: selectedVisible ? _selectedCityId : null,
                  hint: Text(
                    s.locationPickCityHint,
                    overflow: TextOverflow.ellipsis,
                  ),
                  items: [
                    for (final city in visibleCities)
                      DropdownMenuItem(
                        value: city.id,
                        child: Text(
                          city.displayNameForLanguage(context.language),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (cityId) {
                    final city = knownCityById(cityId);
                    if (city == null) return;
                    _choose(LocationChoice.fromCity(city, now: DateTime.now()));
                  },
                );
              },
            ),
            const SizedBox(height: 12),
            Text(
              s.locationOrManual,
              style: TextStyle(
                color: palette.text,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            // على عرض ضيق يُكدَّس الحقلان عموديًا: جنبًا لجنب عند
            // 320dp يترك ~138dp لكل حقل فيُقتطع عنوانه («خط العرض
            // (-90 إلى 90)») خصوصًا مع خط كبير، رغم غياب الفيض.
            LayoutBuilder(
              builder: (context, constraints) {
                final latitudeField = TextField(
                  key: const ValueKey('manualLatitudeField'),
                  controller: _latitudeController,
                  textDirection: TextDirection.ltr,
                  textInputAction: TextInputAction.next,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: InputDecoration(
                    labelText: s.locationLatitudeLabel,
                    hintText: '30.0444',
                    border: const OutlineInputBorder(),
                  ),
                );
                final longitudeField = TextField(
                  key: const ValueKey('manualLongitudeField'),
                  controller: _longitudeController,
                  textDirection: TextDirection.ltr,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _saveManual(),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: InputDecoration(
                    labelText: s.locationLongitudeLabel,
                    hintText: '31.2357',
                    border: const OutlineInputBorder(),
                  ),
                );
                if (constraints.maxWidth < 340) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      latitudeField,
                      const SizedBox(height: 10),
                      longitudeField,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: latitudeField),
                    const SizedBox(width: 10),
                    Expanded(child: longitudeField),
                  ],
                );
              },
            ),
            if (_manualError != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  _manualError!,
                  style: TextStyle(color: scheme.error, fontSize: 13),
                ),
              ),
            ],
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('saveManualLocationButton'),
              onPressed: _saveManual,
              icon: const Icon(Icons.pin_drop_outlined),
              label: Text(s.locationSaveManual, textAlign: TextAlign.center),
            ),
          ],
        ),
      ),
    );
  }
}
