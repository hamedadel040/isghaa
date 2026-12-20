import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'quran_data.dart';

// Kids mode for Isghaa — local only, by design:
// - No child account, no chat, no ads, no ranking/comparison, no punishment.
// - A profile is just an optional nickname + optional approximate age,
//   stored on this device as JSON. Nothing leaves the device.
// - Stars only ever increase; there is no API to remove them.
// - Ayah text always comes from the bundled Tanzil mushaf (quran_data.dart),
//   never from memory or hardcoded strings.
// - Exiting kids mode / editing settings needs a parent PIN, stored only
//   as a salted, iterated SHA-256 hash — never in plain text.

/// Short surahs suitable for young memorizers (numbers only; all text and
/// names are read from the real mushaf data at runtime).
const kidsSurahNumbers = <int>[
  1,
  103,
  105,
  106,
  107,
  108,
  109,
  110,
  111,
  112,
  113,
  114,
];

/// The kids surahs, resolved from the bundled mushaf data.
List<Surah> kidsSurahs(QuranData data) => [
  for (final n in kidsSurahNumbers) data.surah(n),
];

/// محارف تحكم/اتجاه/خفية لا تدخل اسمًا يُعرض في طبقة
/// العائلة/الأطفال/الحسابات كلها (لقب طفل، عضو عائلة محلية،
/// اسم عائلة/مقعد خادمي): تُرفض في إدخال المستخدم وتُجرَّد من
/// الأسماء القادمة قبل العرض، حتى لا ينتحل اسمٌ واجهةَ
/// التطبيق أو يخفي نصًا أو يكون فارغًا بصريًا. الخفية (مسافة
/// صفرية العرض U+200B، رابط كلمات U+2060 ومشغّلاته، محدّدات
/// تنويع، محارف وسوم، فراغ برايل، واصلة ناعمة...) كانت تمرّ
/// في منظّفات هذه الطبقة وحدها (دوائر/متطوعون يجرّدون بعضها)
/// فتصنع اسمًا فارغًا، وخادميًا تنجو من تنظيف migration 12
/// فتسمّم لقطة العائلة كلها عند تجريدها هنا — migration 13
/// تطابق هذه المجموعة حرفيًا. U+200C/U+200D (ZWNJ/ZWJ)
/// يبقيان: إملاء مشروع في أسماء بخط عربي وتسلسلات إيموجي.
/// محمول runes لا RegExp: نطاقات خارج BMP (وسوم/تنسيق) لا
/// يقبلها RegExp دارت بلا علم unicode.
bool isBidiControlOrInvisibleRune(int rune) =>
    rune < 0x20 ||
    rune == 0x7f ||
    rune == 0xad ||
    rune == 0x34f ||
    rune == 0x61c ||
    rune == 0x115f ||
    rune == 0x1160 ||
    (rune >= 0x17b4 && rune <= 0x17b5) ||
    (rune >= 0x180b && rune <= 0x180f) ||
    rune == 0x200b ||
    rune == 0x200e ||
    rune == 0x200f ||
    (rune >= 0x202a && rune <= 0x202e) ||
    (rune >= 0x2060 && rune <= 0x2064) ||
    (rune >= 0x2066 && rune <= 0x2069) ||
    rune == 0x2800 ||
    rune == 0x3164 ||
    (rune >= 0xfe00 && rune <= 0xfe0f) ||
    rune == 0xfeff ||
    rune == 0xffa0 ||
    (rune >= 0xfff0 && rune <= 0xfffb) ||
    (rune >= 0x1bca0 && rune <= 0x1bca3) ||
    (rune >= 0x1d173 && rune <= 0x1d17a) ||
    rune == 0xe0001 ||
    (rune >= 0xe0020 && rune <= 0xe007f);

/// Nickname as stored/shown: trimmed, control characters (including
/// newlines a paste could smuggle into the greeting) collapsed to
/// single spaces, capped at 30 characters. Bidi/format controls
/// (U+202A–202E, U+2066–2069, marks, BOM, Arabic letter mark) and
/// invisible format characters (U+200B, U+2060, variation
/// selectors, tag characters, braille blank... — the family_sync
/// set) are dropped outright: a pasted override could otherwise
/// reorder the greeting around the nickname, and an invisible-only
/// nickname would greet a blank. ZWNJ/ZWJ stay (legitimate
/// orthography). The cap counts runes, so it never splits a
/// surrogate pair into a lone half. Applied on every write path —
/// setup, parent settings, and JSON salvage — so no path can store
/// an unbounded or layout-breaking nickname.
String _clampNickname(String raw) {
  final cleaned = String.fromCharCodes(
    raw.runes.map((r) => isBidiControlOrInvisibleRune(r) ? 0x20 : r),
  ).replaceAll(RegExp(r'\s+'), ' ').trim();
  final runes = cleaned.runes.toList();
  return runes.length <= 30
      ? cleaned
      : String.fromCharCodes(runes.take(30)).trim();
}

class KidsProfile {
  KidsProfile({
    String nickname = '',
    int? approxAge,
    int stars = 0,
    Set<String>? completedAyahs,
    Set<int>? completedSurahs,
    Set<String>? completedActivities,
  }) : _nickname = _clampNickname(nickname),
       _approxAge = _validAge(approxAge),
       // Same cap as JSON salvage, so a profile can never hold more
       // stars in memory than survive a save/reload — stars must
       // never appear to decrease.
       _stars = stars.clamp(0, maxStars),
       completedAyahs = completedAyahs ?? <String>{},
       completedSurahs = completedSurahs ?? <int>{},
       completedActivities = completedActivities ?? <String>{};

  /// Optional nickname (not a real name requirement). May be empty.
  /// Writes are sanitized/capped by [_clampNickname] on every path.
  String _nickname;
  String get nickname => _nickname;
  set nickname(String value) => _nickname = _clampNickname(value);

  /// Optional approximate age, 3-17. May be null. Writes outside
  /// that range become null on every path (constructor, parent
  /// settings, JSON salvage), so a stored age is always one setup
  /// would have accepted instead of vanishing silently on reload.
  int? _approxAge;
  int? get approxAge => _approxAge;
  set approxAge(int? value) => _approxAge = _validAge(value);

  static int? _validAge(int? age) =>
      (age != null && age >= 3 && age <= 17) ? age : null;

  /// Encouragement stars. Invariant: never decreases — there is no
  /// setter and no removal API; only [awardStars]/[completeAyah] add.
  int _stars;
  int get stars => _stars;

  /// "surah:ayah" keys the child completed at least once.
  final Set<String> completedAyahs;

  /// Surah numbers fully completed at least once (bonus already given).
  final Set<int> completedSurahs;

  /// Generated-activity content ids completed at least once
  /// (kids_activities.dart). Star already given for each.
  final Set<String> completedActivities;

  static String ayahKey(int surah, int ayah) => '$surah:$ayah';

  bool isAyahCompleted(int surah, int ayah) =>
      completedAyahs.contains(ayahKey(surah, ayah));

  /// Adds encouragement stars. Non-positive amounts are ignored, so stars
  /// can never go down through this API. Returns the new total.
  int awardStars(int count) {
    // Capped at [maxStars] without ever computing an overflowing
    // sum: an uncapped total would be clamped down by JSON salvage
    // on reload, breaking the never-decreases invariant.
    if (count > 0) {
      _stars = count >= maxStars - _stars ? maxStars : _stars + count;
    }
    return _stars;
  }

  /// Marks an ayah completed. First completion earns 1 star; completing
  /// every ayah of [surah] for the first time earns 2 bonus stars.
  /// Repeating an ayah earns praise in the UI but no extra stars, and
  /// nothing is ever taken away. Returns stars earned by this call.
  int completeAyah(Surah surah, int ayah) {
    if (ayah < 1 || ayah > surah.ayahCount) return 0;
    if (!completedAyahs.add(ayahKey(surah.number, ayah))) return 0;
    var earned = 1;
    final allDone = [for (var a = 1; a <= surah.ayahCount; a++) a]
        .every((a) => isAyahCompleted(surah.number, a));
    if (allDone && completedSurahs.add(surah.number)) earned += 2;
    awardStars(earned);
    return earned;
  }

  /// Marks a generated activity's content completed. First completion
  /// earns 1 star; repeats earn praise in the UI but no extra stars,
  /// and nothing is ever taken away. Returns stars earned by this call.
  int completeActivity(String activityId) {
    final id = activityId.trim();
    // Same shape JSON salvage accepts, so a completed id can never
    // be dropped on reload and earn its star again.
    if (id.isEmpty ||
        id.length > 120 ||
        RegExp(r'[\s\u0000-\u001F\u007F]').hasMatch(id)) {
      return 0;
    }
    if (!completedActivities.add(id)) return 0;
    awardStars(1);
    return 1;
  }

  Map<String, dynamic> toJson() => {
    'nickname': nickname,
    'approxAge': approxAge,
    'stars': stars,
    'completedAyahs': completedAyahs.toList()..sort(),
    'completedSurahs': completedSurahs.toList()..sort(),
    'completedActivities': completedActivities.toList()..sort(),
  };

  /// سقف نجوم معقول ضد قيمة مصنوعة متضخمة (النجوم الحقيقية بحدود
  /// آلاف الآيات والأنشطة).
  static const int maxStars = 1000000;

  static KidsProfile? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    // إنقاذ حقل-بحقل: نوع خاطئ في حقل لا يرمي فيُسقط الملف كله
    // (ومعه قفل الوالدين في KidsState.decode).
    final age = json['approxAge'];
    final nickname = json['nickname'];
    final stars = json['stars'];
    Set<T> boundedSet<T>(
      Object? raw,
      int maxItems,
      T? Function(Object?) parse,
    ) {
      if (raw is! List) return <T>{};
      final out = <T>{};
      var scanned = 0;
      for (final entry in raw) {
        if (++scanned > maxItems * 4 || out.length >= maxItems) break;
        final value = parse(entry);
        if (value != null) out.add(value);
      }
      return out;
    }

    bool validAyahKey(String key) {
      if (key.length > 8) return false;
      final parts = key.split(':');
      if (parts.length != 2) return false;
      final surah = int.tryParse(parts[0]);
      final ayah = int.tryParse(parts[1]);
      // Canonical form only: int.tryParse also accepts '001', '+1'
      // and ' 1', and such a key would never match ayahKey() — the
      // ayah would look uncompleted and earn its star a second time.
      return surah != null &&
          ayah != null &&
          surah >= 1 &&
          surah <= 114 &&
          ayah >= 1 &&
          ayah <= 286 &&
          key == KidsProfile.ayahKey(surah, ayah);
    }

    // Activity ids as completeActivity stores them: trimmed, no
    // whitespace/control characters. A salvaged ' dhikr:x ' would
    // otherwise never match and re-earn its star.
    String? validActivityId(Object? entry) {
      if (entry is! String) return null;
      final id = entry.trim();
      if (id.isEmpty || id.length > 120) return null;
      if (RegExp(r'[\s\u0000-\u001F\u007F]').hasMatch(id)) return null;
      return id;
    }

    return KidsProfile(
      nickname: _clampNickname(nickname is String ? nickname : ''),
      approxAge: (age is int && age >= 3 && age <= 17) ? age : null,
      stars: stars is int ? stars.clamp(0, maxStars) : 0,
      completedAyahs: boundedSet(
        json['completedAyahs'],
        6236,
        (e) => e is String && validAyahKey(e) ? e : null,
      ),
      completedSurahs: boundedSet(
        json['completedSurahs'],
        114,
        (e) => e is int && e >= 1 && e <= 114 ? e : null,
      ),
      // Absent in profiles saved before activities existed: empty.
      completedActivities: boundedSet(
        json['completedActivities'],
        5000,
        validActivityId,
      ),
    );
  }
}

/// Creates a validated profile. Nickname and age are both optional.
KidsProfile createKidsProfile({String nickname = '', int? approxAge}) {
  final name = nickname.trim();
  // بالرونات كقصّ _clampNickname: اسم إيموجي ضمن ٣٠ حرفًا لا
  // يُرفض لكون وحدات UTF-16 ضعف أحرفه.
  if (name.runes.length > 30) {
    throw ArgumentError.value(nickname, 'nickname', 'too long (max 30)');
  }
  if (approxAge != null && (approxAge < 3 || approxAge > 17)) {
    throw ArgumentError.value(approxAge, 'approxAge', 'must be 3..17');
  }
  return KidsProfile(nickname: name, approxAge: approxAge);
}

/// Parent PIN lock. Only a salted, iterated SHA-256 hash is kept.
class ParentLock {
  ParentLock({this.saltHex, this.hashHex});

  String? saltHex;
  String? hashHex;

  /// KDF iterations for [hashHex], stored so cost can rise without
  /// locking out existing PINs (legacy records: 4096).
  int iterations = _pinIterations;

  bool get hasPin => saltHex != null && hashHex != null;

  /// Arabic-Indic (٠-٩) and Eastern Arabic (۰-۹) digits become
  /// Western, so a PIN typed on an Arabic keyboard — the digits the
  /// UI itself shows — sets and verifies identically. Applied in
  /// [isValidPin], [setPin], and [verify]; stored hashes therefore
  /// always cover the Western form, and existing PINs are unaffected.
  static String normalizePin(String pin) =>
      pin.trim().replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (m) {
        final rune = m.group(0)!.runes.single;
        return '${rune >= 0x6F0 ? rune - 0x6F0 : rune - 0x660}';
      });

  static bool isValidPin(String pin) {
    final normalized = normalizePin(pin);
    return normalized.length >= 4 &&
        normalized.length <= 8 &&
        RegExp(r'^\d+$').hasMatch(normalized);
  }

  /// Predictable PINs a child guesses first: all-same digit, a
  /// straight ascending/descending run (1234, 4321), or a repeated
  /// two-digit pattern (1212). Refused when *setting* a PIN; an
  /// existing weak PIN still verifies so nobody is locked out by
  /// this rule arriving after they chose it.
  static bool isWeakPin(String pin) {
    final normalized = normalizePin(pin);
    if (!isValidPin(normalized)) return false;
    final digits = [for (final c in normalized.split('')) int.parse(c)];
    if (digits.every((d) => d == digits.first)) return true;
    var ascending = true;
    var descending = true;
    for (var i = 1; i < digits.length; i++) {
      if (digits[i] != digits[i - 1] + 1) ascending = false;
      if (digits[i] != digits[i - 1] - 1) descending = false;
    }
    if (ascending || descending) return true;
    var repeatedPair = true;
    for (var i = 2; i < digits.length; i++) {
      if (digits[i] != digits[i - 2]) repeatedPair = false;
    }
    return repeatedPair;
  }

  /// Sets (or replaces) the PIN. Throws [ArgumentError] on a bad
  /// format or a predictable PIN (see [isWeakPin]).
  void setPin(String pin, {Random? random}) {
    final normalized = normalizePin(pin);
    // بلا ArgumentError.value: قيمة PIN سر ولي الأمر، ولا تدخل
    // نص استثناء قد يصل سجلًا أو تقرير عطل.
    if (!isValidPin(normalized)) {
      throw ArgumentError('pin must be 4-8 digits');
    }
    if (isWeakPin(normalized)) {
      throw ArgumentError('pin too predictable');
    }
    final rng = random ?? Random.secure();
    final salt = [for (var i = 0; i < 16; i++) rng.nextInt(256)];
    saltHex = _toHex(salt);
    iterations = _pinIterations;
    hashHex = _hashPin(saltHex!, normalized, iterations);
  }

  bool verify(String pin) {
    final normalized = normalizePin(pin);
    if (!hasPin || !isValidPin(normalized)) return false;
    return _constantTimeEquals(
      _hashPin(saltHex!, normalized, iterations),
      hashHex!,
    );
  }

  Map<String, dynamic> toJson() => {
    'salt': saltHex,
    'hash': hashHex,
    'iterations': iterations,
  };

  static ParentLock fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return ParentLock();
    final salt = json['salt'];
    final hash = json['hash'];
    final stored = json['iterations'];
    // ملح ١٦ بايت وبصمة SHA-256 بصيغة hex فقط: قفل مشوّه الشكل لا
    // يدّعي وجود PIN (كان يحبس الخروج من وضع الأطفال بلا تحقق
    // ممكن)، ونص متضخم لا يدخل الذاكرة/المقارنة.
    bool isHexOfLength(Object? value, int length) =>
        value is String &&
        value.length == length &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(value);
    final valid = isHexOfLength(salt, 32) && isHexOfLength(hash, 64);
    // Normalized to the lowercase form setPin writes: an uppercase
    // salt/hash pair otherwise claims a PIN exists yet can never
    // verify (the hash input and comparison are case-sensitive),
    // trapping the family in kids mode.
    return ParentLock(
        saltHex: valid ? (salt as String).toLowerCase() : null,
        hashHex: valid ? (hash as String).toLowerCase() : null,
      )
      // سقف التكرارات يمنع DoS عند كل تحقق من ملف مصنع، ويترك
      // مجالًا لرفع الكلفة مستقبلًا فوق الحالية (60k).
      ..iterations = stored is int && stored >= 1 && stored <= 250000
          ? stored
          : _legacyPinIterations;
  }
}

/// PINs are 4-8 digits: offline resistance comes from KDF cost if
/// local storage is extracted. 60k pure-Dart SHA-256 rounds balances
/// low-end phones; this is a parental gate, not account security.
const _pinIterations = 60000;
const _legacyPinIterations = 4096;

String _hashPin(String saltHex, String pin, int iterations) {
  var digest = sha256Hex(utf8.encode('$saltHex:$pin'));
  for (var i = 1; i < iterations; i++) {
    digest = sha256Hex(utf8.encode('$saltHex:$digest'));
  }
  return digest;
}

bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

String _toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Whole kids-mode state: one local profile + the parent lock.
class KidsState {
  KidsState({
    this.profile,
    ParentLock? lock,
    this.pinFailures = 0,
    this.pinLockedUntilMs,
  }) : lock = lock ?? ParentLock();

  KidsProfile? profile;
  final ParentLock lock;

  /// محاولات PIN خاطئة متتالية محفوظة على الجهاز: إغلاق التطبيق
  /// أو مغادرة الصفحة والعودة لا يصفّر تأخير التخمين المتصاعد،
  /// فلا تُجرَّب أرقام جديدة بلا انتظار بمجرد إعادة الفتح.
  /// نجاح التحقق أو حذف الملف يصفّرها. سقفها في الإنقاذ/التحقق
  /// يمنع قيمة مصنوعة متضخمة.
  int pinFailures;

  /// نهاية انتظار المحاولة التالية (ms منذ epoch) أو null.
  /// ساعة الجهاز قد تتغير، لذا [pinLockRemaining] يقصّ الباقي
  /// عند سقف التأخير نفسه (٣٠ ثانية): قيمة مصنوعة بعيدة لا
  /// تحبس ولي الأمر، وتقديم الساعة لا يلغي عدد المحاولات
  /// المحفوظ فالمحاولة الخاطئة التالية تعيد التأخير كاملًا.
  int? pinLockedUntilMs;

  static const int maxPinFailures = 1000;
  static const Duration maxPinLockDelay = Duration(seconds: 30);

  /// الانتظار الباقي قبل قبول محاولة PIN جديدة عند [now].
  Duration pinLockRemaining(DateTime now) {
    final until = pinLockedUntilMs;
    if (pinFailures < 3 || until == null) return Duration.zero;
    final remainingMs = until - now.millisecondsSinceEpoch;
    if (remainingMs <= 0) return Duration.zero;
    return remainingMs > maxPinLockDelay.inMilliseconds
        ? maxPinLockDelay
        : Duration(milliseconds: remainingMs);
  }

  bool get isSetUp => profile != null && lock.hasPin;

  String encode() => jsonEncode({
    'v': 1,
    'profile': profile?.toJson(),
    'lock': lock.toJson(),
    // غائب ما دامت لا محاولات: شكل ما قبل الحارس حرفيًا.
    if (pinFailures > 0)
      'pinGuard': {
        'failures': pinFailures.clamp(0, maxPinFailures),
        'lockedUntilMs': pinLockedUntilMs,
      },
  });

  static KidsState decode(String? raw) {
    if (raw == null || raw.isEmpty) return KidsState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return KidsState();
      // الملف والقفل يُنقَذان مستقلين: تلف أحدهما لا يُسقط الآخر.
      final guard = decoded['pinGuard'];
      var failures = 0;
      int? lockedUntilMs;
      if (guard is Map<String, dynamic>) {
        final f = guard['failures'];
        if (f is int) failures = f.clamp(0, maxPinFailures);
        final until = guard['lockedUntilMs'];
        if (until is int && until >= 0) lockedUntilMs = until;
      }
      return KidsState(
        profile: KidsProfile.fromJson(decoded['profile']),
        lock: ParentLock.fromJson(decoded['lock']),
        pinFailures: failures,
        pinLockedUntilMs: failures >= 3 ? lockedUntilMs : null,
      );
    } catch (_) {
      // Corrupt local data must never trap anyone in kids mode.
      return KidsState();
    }
  }

  /// هل هذا النص حالة أطفال كما يكتبها [encode] فعلًا؟ للنسخة
  /// الاحتياطية: [decode] المتسامح ينقذ جزئيًا عند القراءة
  /// المحلية، لكن قبول نسخة مصنوعة بملف/قفل مشوّه كان يستبدل
  /// ملف طفل سليمًا وقفل والديه ثم يفرّغهما بصمت عند أول قراءة
  /// مع إعلان استعادة ناجحة. هنا فشل مغلق: أي حقل خارج ما
  /// يكتبه التطبيق (نوع/نطاق/تكرار/شكل غير قانوني) يرفض
  /// العنصر كله. غياب completedActivities وحده مقبول (ملفات
  /// قبل الأنشطة)، وملف بلا قفل أو قفل بلا ملف حالة جزئية
  /// حقيقية بعد إنقاذ محلي فتبقى قابلة للنسخ كما هي.
  static bool isValidEncoded(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['v'] != 1) {
        return false;
      }
      final profile = decoded['profile'];
      if (profile != null && !_isValidEncodedProfile(profile)) return false;
      final lock = decoded['lock'];
      if (lock is! Map<String, dynamic>) return false;
      final salt = lock['salt'];
      final hash = lock['hash'];
      bool isHexOfLength(Object? value, int length) =>
          value is String &&
          value.length == length &&
          RegExp(r'^[0-9a-fA-F]+$').hasMatch(value);
      final bothAbsent = salt == null && hash == null;
      final bothPresent = isHexOfLength(salt, 32) && isHexOfLength(hash, 64);
      if (!bothAbsent && !bothPresent) return false;
      final iterations = lock['iterations'];
      if (iterations != null &&
          (iterations is! int || iterations < 1 || iterations > 250000)) {
        return false;
      }
      // حارس المحاولات: غائب في ملفات ما قبل الحارس؛ حاضرًا يجب
      // أن يكون كما يكتبه encode (عدد ضمن السقف ونهاية انتظار
      // غير سالبة أو غائبة)، فنسخة مصنوعة لا تحبس ولي الأمر
      // بقيمة شاذة ولا تُقبل صامتة.
      final guard = decoded['pinGuard'];
      if (guard == null) return true;
      if (guard is! Map<String, dynamic>) return false;
      final failures = guard['failures'];
      final until = guard['lockedUntilMs'];
      return failures is int &&
          failures >= 1 &&
          failures <= maxPinFailures &&
          (until == null || (until is int && until >= 0));
    } catch (_) {
      return false;
    }
  }

  static bool _isValidEncodedProfile(Object? profile) {
    if (profile is! Map<String, dynamic>) return false;
    final nickname = profile['nickname'];
    if (nickname is! String || nickname != _clampNickname(nickname)) {
      return false;
    }
    final age = profile['approxAge'];
    if (age != null && (age is! int || age < 3 || age > 17)) return false;
    final stars = profile['stars'];
    if (stars is! int || stars < 0 || stars > KidsProfile.maxStars) {
      return false;
    }
    bool validList(Object? raw, int maxItems, bool Function(Object?) entryOk) {
      if (raw is! List || raw.length > maxItems) return false;
      final seen = <Object?>{};
      for (final entry in raw) {
        if (!entryOk(entry) || !seen.add(entry)) return false;
      }
      return true;
    }

    bool validAyahKey(Object? entry) {
      if (entry is! String || entry.length > 8) return false;
      final parts = entry.split(':');
      if (parts.length != 2) return false;
      final surah = int.tryParse(parts[0]);
      final ayah = int.tryParse(parts[1]);
      return surah != null &&
          ayah != null &&
          surah >= 1 &&
          surah <= 114 &&
          ayah >= 1 &&
          ayah <= 286 &&
          entry == KidsProfile.ayahKey(surah, ayah);
    }

    return validList(profile['completedAyahs'], 6236, validAyahKey) &&
        validList(
          profile['completedSurahs'],
          114,
          (e) => e is int && e >= 1 && e <= 114,
        ) &&
        (profile['completedActivities'] == null ||
            validList(profile['completedActivities'], 5000, (e) {
              return e is String &&
                  e.isNotEmpty &&
                  e.length <= 120 &&
                  e == e.trim() &&
                  !RegExp(r'[\s\u0000-\u001F\u007F]').hasMatch(e);
            }));
  }
}

abstract interface class KidsStore {
  Future<KidsState> load();
  Future<void> save(KidsState state);
}

/// SharedPreferences-backed store: local JSON, offline, no account.
class SharedPrefsKidsStore implements KidsStore {
  static const _key = 'isghaa.kids.v1';

  @override
  Future<KidsState> load() async {
    final prefs = await SharedPreferences.getInstance();
    return KidsState.decode(safePrefsString(prefs, _key));
  }

  @override
  Future<void> save(KidsState state) async {
    final prefs = await SharedPreferences.getInstance();
    // false من المنصة = لم يصل القرص، وحارس محاولات PIN خصوصًا
    // لا يجوز أن يُدّعى محفوظًا ثم يصفّره إعادة الفتح.
    if (!await prefs.setString(_key, state.encode())) {
      throw StateError('kids state save failed');
    }
  }
}

/// In-memory store for tests and previews.
class MemoryKidsStore implements KidsStore {
  MemoryKidsStore([KidsState? initial]) : _state = initial ?? KidsState();

  KidsState _state;
  int saveCount = 0;

  @override
  Future<KidsState> load() async => KidsState.decode(_state.encode());

  @override
  Future<void> save(KidsState state) async {
    saveCount++;
    _state = KidsState.decode(state.encode());
  }
}

// --- Exercises (pure functions over real mushaf text) ---

/// Ayah text as shown to the child. In the Tanzil data the bismillah is
/// merged into the first ayah of most surahs; for kids it is shown as
/// part of the surah opening, not as words to memorize/hide, so its
/// four words (taken from the data itself: surah 1, ayah 1) are
/// stripped for ayah 1 of every surah except Al-Fatiha, where it IS
/// the first ayah. Surahs 95 and 97 spell its first word with an
/// extra shadda in the data, so that one mark is ignored when
/// matching the first word — the remaining text is untouched real
/// mushaf text, and a surah without the prefix (At-Tawba) is returned
/// exactly as stored.
String kidsAyahText(QuranData data, Surah surah, int ayah) {
  final text = surah.verses[ayah - 1];
  if (ayah != 1 || surah.number == 1) return text;
  final bismillahWords = splitAyahWords(data.surah(1).verses[0]);
  final matches = RegExp(r'\S+').allMatches(text).toList();
  if (matches.length <= bismillahWords.length) return text;
  String withoutShadda(String word) => word.replaceAll('\u0651', '');
  for (var i = 0; i < bismillahWords.length; i++) {
    final word = matches[i].group(0)!;
    final expected = bismillahWords[i];
    final same = i == 0
        ? withoutShadda(word) == withoutShadda(expected)
        : word == expected;
    if (!same) return text;
  }
  return text.substring(matches[bismillahWords.length].start).trim();
}

List<String> splitAyahWords(String ayahText) =>
    ayahText.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

/// Ayah text with some words hidden behind '…' for recall practice.
/// [hideEvery] 2 hides every second word; the first word stays visible
/// as a starting cue. Purely presentational — the real text is untouched.
String maskedAyah(String ayahText, {int hideEvery = 2}) {
  final words = splitAyahWords(ayahText);
  if (words.length < 2 || hideEvery < 2) return ayahText.trim();
  return [
    for (var i = 0; i < words.length; i++)
      (i > 0 && (i + 1) % hideEvery == 0) ? '…' : words[i],
  ].join(' ');
}

class CompletionExercise {
  const CompletionExercise({
    required this.prompt,
    required this.options,
    required this.correctIndex,
  });

  /// Ayah text without its last word, ending with '…'.
  final String prompt;

  /// Big-tap answer choices; exactly one is the real last word.
  final List<String> options;
  final int correctIndex;

  String get correctWord => options[correctIndex];
  bool isCorrect(int index) => index == correctIndex;
}

/// "Complete the ayah": hide the last word of [ayah] in [surah] and offer
/// it among distractors taken from real ayah endings in the kids surahs.
/// Deterministic for a given ayah, so tests and retries are stable.
/// Returns null when the ayah has fewer than 2 words.
CompletionExercise? completionExercise(
  QuranData data,
  Surah surah,
  int ayah, {
  int optionCount = 3,
}) {
  if (ayah < 1 || ayah > surah.ayahCount) return null;
  final words = splitAyahWords(kidsAyahText(data, surah, ayah));
  if (words.length < 2) return null;
  final correct = words.last;
  final correctNorm = normalizeArabic(correct);

  final pool = <String>[];
  final seen = <String>{correctNorm};
  void consider(String text) {
    final w = splitAyahWords(text);
    if (w.isEmpty) return;
    if (seen.add(normalizeArabic(w.last))) pool.add(w.last);
  }

  // Prefer endings from the same surah, then other kids surahs.
  for (var a = 1; a <= surah.ayahCount; a++) {
    if (a != ayah) consider(surah.verses[a - 1]);
  }
  for (final s in kidsSurahs(data)) {
    if (s.number == surah.number) continue;
    for (final verse in s.verses) {
      consider(verse);
    }
  }

  final needed = min(optionCount - 1, pool.length);
  if (needed < 1) return null;
  // Deterministic pick + placement seeded by the ayah reference.
  var seed = surah.number * 1000 + ayah;
  int next(int bound) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed % bound;
  }

  final distractors = <String>[];
  final candidates = [...pool];
  while (distractors.length < needed) {
    distractors.add(candidates.removeAt(next(candidates.length)));
  }
  final options = [...distractors];
  final correctIndex = next(options.length + 1);
  options.insert(correctIndex, correct);

  return CompletionExercise(
    prompt: '${words.sublist(0, words.length - 1).join(' ')} …',
    options: options,
    correctIndex: correctIndex,
  );
}

// --- SHA-256 (FIPS 180-4), implemented locally so no extra dependency
// is needed just to hash the parent PIN. Verified against known vectors
// in test/kids_test.dart. ---

const _shaK = <int>[
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];

String sha256Hex(List<int> input) {
  const mask = 0xffffffff;
  int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & mask;

  final h = <int>[
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ];

  final bitLength = input.length * 8;
  final padded = [...input, 0x80];
  while (padded.length % 64 != 56) {
    padded.add(0);
  }
  for (var i = 7; i >= 0; i--) {
    padded.add((bitLength >> (8 * i)) & 0xff);
  }

  final w = List<int>.filled(64, 0);
  for (var chunk = 0; chunk < padded.length; chunk += 64) {
    for (var i = 0; i < 16; i++) {
      final j = chunk + i * 4;
      w[i] =
          (padded[j] << 24) |
          (padded[j + 1] << 16) |
          (padded[j + 2] << 8) |
          padded[j + 3];
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & mask;
    }
    var [a, b, c, d, e, f, g, hh] = h;
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((~e & mask) & g);
      final temp1 = (hh + s1 + ch + _shaK[i] + w[i]) & mask;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & mask;
      hh = g;
      g = f;
      f = e;
      e = (d + temp1) & mask;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & mask;
    }
    final vars = [a, b, c, d, e, f, g, hh];
    for (var i = 0; i < 8; i++) {
      h[i] = (h[i] + vars[i]) & mask;
    }
  }

  return h.map((v) => v.toRadixString(16).padLeft(8, '0')).join();
}
