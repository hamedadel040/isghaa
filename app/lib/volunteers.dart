// طبقة «المتطوعون والجلسات المحلية» في «إصغاء» — جدولة وحجز وإشراف محليًا فقط.
//
// حدود صادقة (لا ادعاء بث):
// - لا يوجد خادم بث بعد: لا صوت ولا فيديو ولا WebRTC في هذه الطبقة.
//   ما هنا هو الجدولة والحجز وغرفة الانتظار (حالات محسوبة من الوقت)
//   وقواعد الإشراف والتقارير، محفوظة محليًا JSON خلف [VolunteersStore]
//   القابلة للاستبدال بخادم لاحقًا دون لمس الواجهة.
// - كل القواعد هنا تُفرض على الجهاز للتجربة والتصميم، لكنها ليست
//   أمانًا: أي عميل معدَّل يستطيع تجاوزها. عند وصول الخادم يجب أن
//   يعيد الخادم فرض كل قاعدة (خصوصًا حماية القاصرين والحظر والاعتماد)
//   وأن تكون هويات المشاركين حسابات موثقة لا أسماء يدخلها المستخدم.
// - شارات الاعتماد مشتقة من فحوصات مسجلة فعلًا ([VerificationCheck])،
//   لا من لقب يدّعيه الشيخ ولا من حقل مستوى مخزن: تعديل JSON المحلي
//   لا يصنع شارة «مجاز» دون فحص إجازة مسجل، و[VolunteersState.decode]
//   يعيد التحقق من الثوابت العابرة (سعة، قاصر بلا ولي، تعارض) ويرفض
//   الحالة المخالفة بدل قبولها.
// - لا مراسلة خاصة بين الشيخ والمشاركين في هذه الطبقة، ولا جلسة
//   خاصة (واحد لواحد) مع قاصر إطلاقًا.
//
// المتبقي الموثق لاحقًا: خادم بث WebRTC (SFU) بغرف وصلاحيات خادم،
// حسابات وهوية حقيقية، لجنة اعتماد تدخل الفحوصات من جهة موثوقة،
// إشعارات، وتسجيل فعلي بموافقة (هنا الموافقة فقط، بلا تسجيل).

import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'i18n.dart';

// ---------------------------------------------------------------------------
// أخطاء
// ---------------------------------------------------------------------------

enum VolunteersError {
  invalidInput,
  sheikhNotFound,
  sessionNotFound,
  bookingNotFound,
  reportNotFound,
  sheikhUnverified,
  sheikhRevoked,
  sheikhNotFullyVerified,
  audienceRequiresFullVerification,
  capacityTooLargeForProbation,
  sessionInPast,
  invalidDuration,
  sheikhTimeConflict,
  sessionCancelled,
  sessionEnded,
  duplicateBooking,
  kickedFromSession,
  participantBanned,
  audienceDoesNotAllowMinor,
  privateSessionWithMinor,
  guardianRequired,
  guardianMustBeAdult,
  waitlistFull,
  notModerator,
  cannotModerateHost,
  invalidReportTransition,
  reportNoteRequired,
  cannotReportSelf,
  recordingConsentByGuardianOnly,
  localStorageFull,
}

class VolunteersException implements Exception {
  const VolunteersException(this.error);

  final VolunteersError error;

  String get arabicMessage => switch (error) {
    VolunteersError.invalidInput => 'بيانات غير صالحة، راجع المدخلات.',
    VolunteersError.sheikhNotFound => 'الشيخ غير موجود.',
    VolunteersError.sessionNotFound => 'الجلسة غير موجودة.',
    VolunteersError.bookingNotFound => 'الحجز غير موجود.',
    VolunteersError.reportNotFound => 'البلاغ غير موجود.',
    VolunteersError.sheikhUnverified =>
      'لا يستطيع شيخ غير موثق الهوية جدولة جلسة.',
    VolunteersError.sheikhRevoked => 'اعتماد هذا الشيخ مسحوب.',
    VolunteersError.sheikhNotFullyVerified =>
      'هذه الجلسة تحتاج شيخًا موثقًا بالكامل.',
    VolunteersError.audienceRequiresFullVerification =>
      'جلسات القاصرين والنساء للموثقين بالكامل فقط.',
    VolunteersError.capacityTooLargeForProbation =>
      'في فترة التجربة السعة محدودة وتحت إشراف.',
    VolunteersError.sessionInPast => 'لا يمكن جدولة جلسة في الماضي.',
    VolunteersError.invalidDuration => 'مدة الجلسة غير صالحة.',
    VolunteersError.sheikhTimeConflict => 'للشيخ جلسة أخرى في وقت متداخل.',
    VolunteersError.sessionCancelled => 'هذه الجلسة ملغاة.',
    VolunteersError.sessionEnded => 'انتهت هذه الجلسة.',
    VolunteersError.duplicateBooking => 'لديك حجز نشط في هذه الجلسة.',
    VolunteersError.kickedFromSession =>
      'أُخرجت من هذه الجلسة ولا يمكن إعادة الحجز فيها.',
    VolunteersError.participantBanned => 'هذا المشارك محظور محليًا.',
    VolunteersError.audienceDoesNotAllowMinor =>
      'هذه الجلسة ليست مخصصة للقاصرين.',
    VolunteersError.privateSessionWithMinor => 'لا جلسات خاصة مع قاصر إطلاقًا.',
    VolunteersError.guardianRequired =>
      'القاصر يحتاج ولي أمر حاضرًا وموافقًا باسمه.',
    VolunteersError.guardianMustBeAdult => 'ولي الأمر يجب أن يكون بالغًا.',
    VolunteersError.waitlistFull => 'قائمة الانتظار ممتلئة.',
    VolunteersError.notModerator => 'الإشراف لشيخ الجلسة أو المشرف فقط.',
    VolunteersError.cannotModerateHost => 'لا يمكن إشراف شيخ الجلسة نفسه.',
    VolunteersError.invalidReportTransition => 'انتقال حالة البلاغ غير مسموح.',
    VolunteersError.reportNoteRequired => 'إغلاق البلاغ يحتاج ملاحظة مراجعة.',
    VolunteersError.cannotReportSelf => 'لا يمكن الإبلاغ عن نفسك.',
    VolunteersError.recordingConsentByGuardianOnly =>
      'موافقة تسجيل القاصر من ولي أمره فقط.',
    VolunteersError.localStorageFull => 'بلغت البيانات المحلية حدها الأقصى على هذا الجهاز؛ احذف بيانات قديمة أو انتظر الخادم.',
  };

  String messageFor(AppLanguage language) => arabicMessage.tr(language);

  @override
  String toString() => 'VolunteersException($error)';
}

Never _fail(VolunteersError e) => throw VolunteersException(e);

String _newId(Random random) {
  final bytes = [for (var i = 0; i < 12; i++) random.nextInt(256)];
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// معرّف لا يصطدم بموجود: الاصطدام كان يجعل decode يرفض الحالة
/// كلها عند أول قراءة (معرّفات مكررة) فيضيع كل شيء بصمت.
String _uniqueId(Random random, Set<String> taken) {
  for (var attempt = 0; attempt < 100; attempt++) {
    final id = _newId(random);
    if (!taken.contains(id)) return id;
  }
  throw StateError('could not generate a unique id');
}

/// معرّف صالح الشكل من JSON غير موثوق: غير فارغ ومحصور الطول.
bool _isValidId(Object? value) =>
    value is String && value.isNotEmpty && value.length <= 128;

/// نص معروض كما يُخزَّن: محارف التحكم والاتجاه والصفر-العرض
/// (U+202A–202E وU+2066–2069 وU+200B–200F وU+061C وU+00AD
/// وBOM) تنهار لمسافة، والأسطر والمسافات المتتالية لمسافة
/// واحدة — على نمط لقب الأطفال واسم العائلة. اسم شيخ/مشارك/
/// ولي ملصوق أو مستورد لا يعيد ترتيب الواجهة حوله ولا ينتحل
/// نصًّا (شارة اعتماد مثلًا)، وحرف خفي في الاسم لا يصنع هوية
/// ثانية تتجاوز الحظر/الإخراج حين يُشتق معرّف المشارك من الاسم.
/// يُطبق في كل منشئ عبر [_cleanName] فلا مسار كتابة يتجاوزه.
String cleanVolunteersText(String raw) => raw
    .replaceAll(
      RegExp(
        r'[\u0000-\u001F\u007F\u00AD\u061C\u200B-\u200F'
        r'\u202A-\u202E\u2060-\u2069\uFEFF]',
      ),
      ' ',
    )
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _cleanName(String raw, {int max = 60}) {
  final name = cleanVolunteersText(raw);
  if (name.isEmpty || name.length > max) {
    _fail(VolunteersError.invalidInput);
  }
  return name;
}

/// معرّف كما يُخزَّن ويُقارن: المحارف الخفية/الاتجاهية تُحذف
/// كليًا لا تُستبدل بمسافة، فمعرّف «x» و«x + حرف صفري» هوية
/// واحدة — الحظر والإخراج ومنع التكرار وبلاغ النفس لا تُتجاوز
/// بحرف لا يُرى. المسافات الداخلية تبقى (معرّف المشارك المحلي
/// مشتق من الاسم المنظّف وفيه مسافات).
String _cleanId(String raw) => raw
    .replaceAll(
      RegExp(
        r'[\u0000-\u001F\u007F\u00AD\u061C\u200B-\u200F'
        r'\u202A-\u202E\u2060-\u2069\uFEFF]',
      ),
      '',
    )
    .trim();

/// حدّ المعرّف نفسه في [_isValidId] عند إعادة التحميل، مفروضًا في
/// المنشئ: معرّف أطول من ١٢٨ كان يُنشأ ويُحفظ ثم يرفضه decode
/// الصارم فيمسح حالة المتطوعين كلها عند أول فتح تالٍ.
void _requireValidId(String cleanedId) {
  if (cleanedId.isEmpty || cleanedId.length > 128) {
    _fail(VolunteersError.invalidInput);
  }
}

/// معرّف اختياري: غيابه null، وحضوره فارغًا/طويلًا مرفوض كغيره —
/// جلسة بلاغ فارغة أو شيخ حظر فارغ كانا يُحفظان ثم يرفضهما
/// decode فيضيع الكل.
void _requireValidOptionalId(String? cleanedId) {
  if (cleanedId != null) _requireValidId(cleanedId);
}

/// طابع زمني بصيغة الحفظ وحدها: `tryParse` كان يطبّع تاريخًا
/// مستحيلًا (٢٠٢٦-٠٢-٣١ ← ٣ مارس) وإزاحة مستحيلة (+99:99)
/// فينزاح موعد جلسة مستعادة صامتًا، ويقبل أنواعًا غير نصية بعد
/// تحويلها نصًا. المستحيل يُرفض فيرفض decode الحالة كلها كأي
/// مخالفة ثوابت، لا يُعاد تأريخه.
DateTime? _parseTimestamp(Object? raw) {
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
  if (probe.year != parts[0] ||
      probe.month != parts[1] ||
      probe.day != parts[2] ||
      probe.hour != parts[3] ||
      probe.minute != parts[4] ||
      probe.second != second ||
      !_isRealUtcOffset(match.group(7))) {
    return null;
  }
  return DateTime.tryParse(raw);
}

bool _isRealUtcOffset(String? offset) {
  if (offset == null || offset == 'Z') return true;
  final sign = offset.startsWith('-') ? -1 : 1;
  final digits = offset.substring(1).replaceAll(':', '');
  final minutes =
      sign *
      (int.parse(digits.substring(0, 2)) * 60 + int.parse(digits.substring(2)));
  return int.parse(digits.substring(2)) <= 59 &&
      minutes >= -12 * 60 &&
      minutes <= 14 * 60;
}

// ---------------------------------------------------------------------------
// اعتماد الشيخ وشارات صادقة
// ---------------------------------------------------------------------------

/// فحوصات اعتماد فعلية تسجلها لجنة المراجعة، لا الشيخ نفسه.
/// الواجهة المحلية لا تتيح تفعيلها ذاتيًا؛ تصل لاحقًا من الخادم/اللجنة.
enum VerificationCheck {
  identity,
  ijaza,
  liveExam,
  references,
  probationCompleted,
}

extension VerificationCheckLabel on VerificationCheck {
  String get arabicLabel => switch (this) {
    VerificationCheck.identity => 'هوية موثقة',
    VerificationCheck.ijaza => 'إجازة موثقة',
    VerificationCheck.liveExam => 'اختبار تلاوة حي ناجح',
    VerificationCheck.references => 'مراجع موثقة',
    VerificationCheck.probationCompleted => 'فترة تجربة مشرفة مكتملة',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);
}

class SheikhProfile {
  SheikhProfile({
    required String id,
    required String displayName,
    Set<VerificationCheck>? checks,
    this._revoked = false,
    String? revocationReason,
  }) : id = _cleanId(id),
       displayName = _cleanName(displayName),
       // نسخة غير قابلة للتعديل: الاعتماد لا يُمنح ذاتيًا بتعديل
       // المجموعة من خارج الطبقة ولا بتعديل مجموعة المتصل بعد البناء.
       checks = Set.unmodifiable(checks ?? const <VerificationCheck>{}),
       _revocationReason = revocationReason == null
           ? null
           : _cleanName(revocationReason, max: 200) {
    _requireValidId(this.id);
  }

  final String id;
  final String displayName;

  /// الفحوصات المسجلة فعلًا. الشارة تُشتق منها دائمًا.
  final Set<VerificationCheck> checks;

  bool _revoked;
  String? _revocationReason;

  bool get revoked => _revoked;
  String? get revocationReason => _revocationReason;

  bool has(VerificationCheck c) => checks.contains(c);

  /// موثق بالكامل = كل الفحوصات، بلا استثناء، وغير مسحوب الاعتماد.
  bool get isFullyVerified =>
      !revoked && checks.length == VerificationCheck.values.length;

  bool get canSchedule => !revoked && has(VerificationCheck.identity);

  /// سعة قصوى في فترة التجربة (قبل اكتمال الاعتماد): جلسات صغيرة مشرفة.
  static const probationCapacityCap = 5;

  int get capacityCap =>
      isFullyVerified ? LiveSession.maxCapacity : probationCapacityCap;

  /// شارة صادقة: تسمي ما ثبت فقط، وتنفي صراحة ما لم يثبت.
  String get badgeLabel {
    if (revoked) return 'اعتماد مسحوب';
    if (isFullyVerified) return 'شيخ موثق بالكامل';
    if (has(VerificationCheck.ijaza) && has(VerificationCheck.liveExam)) {
      return 'مجاز باختبار حي — اعتماد غير مكتمل';
    }
    if (has(VerificationCheck.ijaza)) return 'إجازة موثقة — بلا اختبار حي';
    if (has(VerificationCheck.identity)) {
      return 'هوية موثقة فقط — لا إجازة موثقة';
    }
    return 'غير موثق بعد';
  }

  String badgeLabelFor(AppLanguage language) => badgeLabel.tr(language);

  /// تفصيل الشارة: ما ثبت وما لم يثبت، حتى لا يُقرأ أكثر مما هو.
  String get badgeDetail => badgeDetailFor(AppLanguage.ar);

  String badgeDetailFor(AppLanguage language) {
    if (revoked) {
      return 'سُحب الاعتماد{0}'.trf(language, [
        revocationReason == null ? '' : ': $revocationReason',
      ]);
    }
    final done = [
      for (final c in VerificationCheck.values)
        if (has(c)) c.labelFor(language),
    ];
    final missing = [
      for (final c in VerificationCheck.values)
        if (!has(c)) c.labelFor(language),
    ];
    final parts = <String>[
      if (done.isNotEmpty)
        'ثبت: {0}'.trf(language, [done.join(language.listSeparator)]),
      if (missing.isNotEmpty)
        'لم يثبت بعد: {0}'.trf(language, [
          missing.join(language.listSeparator),
        ]),
    ];
    return parts.join(' · ');
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'displayName': displayName,
    'checks': [for (final c in checks) c.name],
    'revoked': revoked,
    'revocationReason': revocationReason,
  };

  static SheikhProfile? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final name = json['displayName'];
    final rawChecks = json['checks'];
    final revoked = json['revoked'];
    final reason = json['revocationReason'];
    if (!_isValidId(id) ||
        name is! String ||
        rawChecks is! List ||
        rawChecks.length > 16) {
      return null;
    }
    if (revoked is! bool) return null;
    if (reason != null && reason is! String) return null;
    final checks = <VerificationCheck>{};
    for (final raw in rawChecks) {
      final match = VerificationCheck.values
          .where((c) => c.name == raw)
          .firstOrNull;
      if (match == null) return null; // فحص مجهول = بيانات مرفوضة
      checks.add(match);
    }
    try {
      return SheikhProfile(
        id: id,
        displayName: name,
        checks: checks,
        revoked: revoked,
        revocationReason: reason as String?,
      );
    } on VolunteersException {
      return null;
    }
  }
}

// ---------------------------------------------------------------------------
// الجلسات وغرفة الانتظار
// ---------------------------------------------------------------------------

enum SessionAudience { adults, women, minors, mixed }

extension SessionAudienceRules on SessionAudience {
  String get arabicLabel => switch (this) {
    SessionAudience.adults => 'بالغون',
    SessionAudience.women => 'نساء',
    SessionAudience.minors => 'قاصرون مع أولياء أمورهم',
    SessionAudience.mixed => 'مختلطة (تشمل قاصرين مع أولياء أمورهم)',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);

  bool get allowsMinors =>
      this == SessionAudience.minors || this == SessionAudience.mixed;

  /// القاصرون والنساء للموثقين بالكامل فقط (قاعدة الواجهة السابقة).
  bool get requiresFullyVerified => this != SessionAudience.adults;
}

enum SessionStatus { scheduled, cancelled }

/// حالة غرفة الانتظار محسوبة من الوقت فقط، لا مخزنة.
enum RoomPhase { upcoming, open, live, ended, cancelled }

extension RoomPhaseLabel on RoomPhase {
  String get arabicLabel => switch (this) {
    RoomPhase.upcoming => 'قادمة',
    RoomPhase.open => 'غرفة الانتظار مفتوحة',
    RoomPhase.live => 'وقت الجلسة الآن — بلا بث',
    RoomPhase.ended => 'منتهية',
    RoomPhase.cancelled => 'ملغاة',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);
}

class LiveSession {
  LiveSession({
    required String id,
    required String sheikhId,
    required String title,
    required this.startsAt,
    required this.endsAt,
    required this.capacity,
    required this.audience,
    this.isPrivate = false,
    this.recordingRequested = false,
    this._status = SessionStatus.scheduled,
    required this.createdAt,
  }) : id = _cleanId(id),
       sheikhId = _cleanId(sheikhId),
       title = _cleanName(title, max: 80) {
    _requireValidId(this.id);
    _requireValidId(this.sheikhId);
    if (capacity < 1 || capacity > maxCapacity) {
      _fail(VolunteersError.invalidInput);
    }
    // Exact bounds, not inMinutes truncation: 180m59s used to pass
    // the 180-minute cap (and 10m59s counted as a 10-minute
    // session), so a crafted/restored session could exceed the
    // declared maximum by almost a minute.
    final span = endsAt.difference(startsAt);
    if (span < const Duration(minutes: minDurationMinutes) ||
        span > const Duration(minutes: maxDurationMinutes)) {
      _fail(VolunteersError.invalidDuration);
    }
    if (isPrivate && audience.allowsMinors) {
      _fail(VolunteersError.privateSessionWithMinor);
    }
    // «خاصة» تعني واحدًا لواحد: سعة أكبر كانت تجعلها جلسة جماعية
    // باسم خاص، فيُقرأ إشرافها وموافقاتها على غير حقيقتها.
    if (isPrivate && capacity != 1) {
      _fail(VolunteersError.invalidInput);
    }
  }

  static const maxCapacity = 200;
  static const minDurationMinutes = 10;
  static const maxDurationMinutes = 180;

  /// غرفة الانتظار تفتح قبل البدء بهذه المدة.
  static const waitingRoomOpensBefore = Duration(minutes: 15);

  final String id;
  final String sheikhId;
  final String title;
  final DateTime startsAt;
  final DateTime endsAt;
  final int capacity;
  final SessionAudience audience;

  /// جلسة خاصة واحد لواحد — ممنوعة مع القاصرين منعًا باتًا.
  final bool isPrivate;

  /// طلب تسجيل فقط؛ لا تسجيل فعلي في هذه الطبقة، ولا يبدأ مستقبلًا
  /// إلا بموافقة كل مشارك مؤكد (ولي القاصر عنه).
  final bool recordingRequested;

  SessionStatus _status;
  SessionStatus get status => _status;
  final DateTime createdAt;

  bool get isCancelled => status == SessionStatus.cancelled;

  /// [start, end) نصف مفتوح: جلسة تنتهي ١٠:٠٠ وأخرى تبدأ ١٠:٠٠ لا تتعارضان.
  bool overlaps(LiveSession other) =>
      startsAt.isBefore(other.endsAt) && other.startsAt.isBefore(endsAt);

  RoomPhase phaseAt(DateTime now) {
    if (isCancelled) return RoomPhase.cancelled;
    if (!now.isBefore(endsAt)) return RoomPhase.ended;
    if (!now.isBefore(startsAt)) return RoomPhase.live;
    if (!now.isBefore(startsAt.subtract(waitingRoomOpensBefore))) {
      return RoomPhase.open;
    }
    return RoomPhase.upcoming;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'sheikhId': sheikhId,
    'title': title,
    'startsAt': startsAt.toUtc().toIso8601String(),
    'endsAt': endsAt.toUtc().toIso8601String(),
    'capacity': capacity,
    'audience': audience.name,
    'isPrivate': isPrivate,
    'recordingRequested': recordingRequested,
    'status': status.name,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  static LiveSession? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final sheikhId = json['sheikhId'];
    final title = json['title'];
    final startsAt = _parseTimestamp(json['startsAt']);
    final endsAt = _parseTimestamp(json['endsAt']);
    final createdAt = _parseTimestamp(json['createdAt']);
    final capacity = json['capacity'];
    final audience = SessionAudience.values
        .where((a) => a.name == json['audience'])
        .firstOrNull;
    final status = SessionStatus.values
        .where((s) => s.name == json['status'])
        .firstOrNull;
    final isPrivate = json['isPrivate'];
    final recording = json['recordingRequested'];
    if (!_isValidId(id) || !_isValidId(sheikhId) || title is! String) {
      return null;
    }
    if (startsAt == null || endsAt == null || createdAt == null) return null;
    if (capacity is! int || audience == null || status == null) return null;
    if (isPrivate is! bool || recording is! bool) return null;
    try {
      return LiveSession(
        id: id,
        sheikhId: sheikhId,
        title: title,
        startsAt: startsAt,
        endsAt: endsAt,
        capacity: capacity,
        audience: audience,
        isPrivate: isPrivate,
        recordingRequested: recording,
        status: status,
        createdAt: createdAt,
      );
    } on VolunteersException {
      return null;
    }
  }
}

// ---------------------------------------------------------------------------
// الحجوزات وقائمة الانتظار
// ---------------------------------------------------------------------------

enum BookingStatus { confirmed, waitlisted, cancelled, kicked }

extension BookingStatusLabel on BookingStatus {
  String get arabicLabel => switch (this) {
    BookingStatus.confirmed => 'مقعد مؤكد',
    BookingStatus.waitlisted => 'قائمة الانتظار',
    BookingStatus.cancelled => 'حجز ملغي',
    BookingStatus.kicked => 'أُخرج من الجلسة',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);

  bool get isActive =>
      this == BookingStatus.confirmed || this == BookingStatus.waitlisted;
}

class Booking {
  Booking({
    required String id,
    required String sessionId,
    required String participantId,
    required String displayName,
    required this.isMinor,
    String? guardianName,
    this.guardianPresent = false,
    this._recordingConsent = false,
    this._status = BookingStatus.confirmed,
    this._muted = false,
    required this.bookedAt,
    required this.seq,
  }) : id = _cleanId(id),
       sessionId = _cleanId(sessionId),
       participantId = _cleanId(participantId),
       displayName = _cleanName(displayName),
       guardianName = (guardianName == null || guardianName.trim().isEmpty)
           ? null
           : _cleanName(guardianName) {
    _requireValidId(this.id);
    _requireValidId(this.sessionId);
    _requireValidId(this.participantId);
    // seq يبدأ من ١ دائمًا (nextSeq الافتراضي)؛ صفر/سالب من JSON
    // معدَّل كان يقفز بصاحبه أول قائمة الانتظار عند الاستعادة.
    if (seq < 1) _fail(VolunteersError.invalidInput);
    // ثابت لا يُكسر حتى من JSON معدَّل: قاصر نشط بلا ولي حاضر ممنوع.
    if (isMinor && _status.isActive) {
      if (!guardianPresent || this.guardianName == null) {
        _fail(VolunteersError.guardianRequired);
      }
    }
  }

  final String id;
  final String sessionId;
  final String participantId;
  final String displayName;

  /// قاصر فعليًا: تصريح أو عمر معلوم أقل من ١٨ (الأكثر أمانًا يغلب).
  final bool isMinor;
  final String? guardianName;
  final bool guardianPresent;

  /// موافقة تسجيل صريحة، افتراضها الرفض. للقاصر من وليه فقط.
  /// تتغير عبر [VolunteersState.setRecordingConsent] فقط.
  bool _recordingConsent;
  bool get recordingConsent => _recordingConsent;

  BookingStatus _status;
  BookingStatus get status => _status;
  bool _muted;
  bool get muted => _muted;
  final DateTime bookedAt;

  /// ترتيب وصول ثابت لقائمة الانتظار حتى لو تساوت الأوقات.
  final int seq;

  Map<String, dynamic> toJson() => {
    'id': id,
    'sessionId': sessionId,
    'participantId': participantId,
    'displayName': displayName,
    'isMinor': isMinor,
    'guardianName': guardianName,
    'guardianPresent': guardianPresent,
    'recordingConsent': recordingConsent,
    'status': status.name,
    'muted': muted,
    'bookedAt': bookedAt.toUtc().toIso8601String(),
    'seq': seq,
  };

  static Booking? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final sessionId = json['sessionId'];
    final participantId = json['participantId'];
    final name = json['displayName'];
    final isMinor = json['isMinor'];
    final guardianName = json['guardianName'];
    final guardianPresent = json['guardianPresent'];
    final consent = json['recordingConsent'];
    final muted = json['muted'];
    final bookedAt = _parseTimestamp(json['bookedAt']);
    final seq = json['seq'];
    final status = BookingStatus.values
        .where((s) => s.name == json['status'])
        .firstOrNull;
    if (!_isValidId(id) ||
        !_isValidId(sessionId) ||
        !_isValidId(participantId)) {
      return null;
    }
    if (name is! String || isMinor is! bool || guardianPresent is! bool) {
      return null;
    }
    if (guardianName != null && guardianName is! String) return null;
    if (consent is! bool || muted is! bool || bookedAt == null) return null;
    if (seq is! int || status == null) return null;
    try {
      return Booking(
        id: id,
        sessionId: sessionId,
        participantId: participantId,
        displayName: name,
        isMinor: isMinor,
        guardianName: guardianName as String?,
        guardianPresent: guardianPresent,
        recordingConsent: consent,
        status: status,
        muted: muted,
        bookedAt: bookedAt,
        seq: seq,
      );
    } on VolunteersException {
      return null;
    }
  }
}

// ---------------------------------------------------------------------------
// الإشراف والحظر المحلي
// ---------------------------------------------------------------------------

enum ActorRole { hostSheikh, moderator, participant }

enum ModerationAction { mute, unmute, kick, ban }

extension ModerationActionLabel on ModerationAction {
  String get arabicLabel => switch (this) {
    ModerationAction.mute => 'كتم',
    ModerationAction.unmute => 'إلغاء الكتم',
    ModerationAction.kick => 'إخراج من الجلسة',
    ModerationAction.ban => 'حظر محلي',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);
}

/// حظر محلي على هذا الجهاز فقط حتى يصل الخادم؛ نطاقه شيخ بعينه أو
/// عام ([sheikhId] null) عند الحظر من مشرف عام.
class LocalBan {
  LocalBan({
    required String participantId,
    String? sheikhId,
    required String reason,
    required this.createdAt,
    this._active = true,
  }) : participantId = _cleanId(participantId),
       sheikhId = sheikhId == null ? null : _cleanId(sheikhId),
       reason = _cleanName(reason, max: 200) {
    _requireValidId(this.participantId);
    _requireValidOptionalId(this.sheikhId);
  }

  final String participantId;
  final String? sheikhId;
  final String reason;
  final DateTime createdAt;
  bool _active;
  bool get active => _active;

  bool appliesTo(String participant, String sheikh) =>
      active &&
      participantId == participant &&
      (sheikhId == null || sheikhId == sheikh);

  Map<String, dynamic> toJson() => {
    'participantId': participantId,
    'sheikhId': sheikhId,
    'reason': reason,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'active': active,
  };

  static LocalBan? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final participantId = json['participantId'];
    final sheikhId = json['sheikhId'];
    final reason = json['reason'];
    final createdAt = _parseTimestamp(json['createdAt']);
    final active = json['active'];
    if (!_isValidId(participantId) || reason is! String) return null;
    if (sheikhId != null && !_isValidId(sheikhId)) return null;
    if (createdAt == null || active is! bool) return null;
    try {
      return LocalBan(
        participantId: participantId,
        sheikhId: sheikhId as String?,
        reason: reason,
        createdAt: createdAt,
        active: active,
      );
    } on VolunteersException {
      return null;
    }
  }
}

/// سجل إشراف محلي للمساءلة: من فعل ماذا ومتى ولماذا.
class ModerationEvent {
  ModerationEvent({
    required String sessionId,
    required String participantId,
    required this.action,
    required this.actorRole,
    required String reason,
    required this.at,
  }) : sessionId = _cleanId(sessionId),
       participantId = _cleanId(participantId),
       reason = _cleanName(reason, max: 200) {
    _requireValidId(this.sessionId);
    _requireValidId(this.participantId);
  }

  final String sessionId;
  final String participantId;
  final ModerationAction action;
  final ActorRole actorRole;
  final String reason;
  final DateTime at;

  Map<String, dynamic> toJson() => {
    'sessionId': sessionId,
    'participantId': participantId,
    'action': action.name,
    'actorRole': actorRole.name,
    'reason': reason,
    'at': at.toUtc().toIso8601String(),
  };

  static ModerationEvent? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final sessionId = json['sessionId'];
    final participantId = json['participantId'];
    final reason = json['reason'];
    final at = _parseTimestamp(json['at']);
    final action = ModerationAction.values
        .where((a) => a.name == json['action'])
        .firstOrNull;
    final role = ActorRole.values
        .where((r) => r.name == json['actorRole'])
        .firstOrNull;
    if (!_isValidId(sessionId) || !_isValidId(participantId)) return null;
    if (reason is! String || at == null || action == null || role == null) {
      return null;
    }
    try {
      return ModerationEvent(
        sessionId: sessionId,
        participantId: participantId,
        action: action,
        actorRole: role,
        reason: reason,
        at: at,
      );
    } on VolunteersException {
      return null;
    }
  }
}

// ---------------------------------------------------------------------------
// تقارير الإساءة المحلية
// ---------------------------------------------------------------------------

enum ReportCategory {
  harassment,
  impersonation,
  childSafety,
  inappropriateContent,
  other,
}

extension ReportCategoryLabel on ReportCategory {
  String get arabicLabel => switch (this) {
    ReportCategory.harassment => 'تحرش أو إساءة لفظية',
    ReportCategory.impersonation => 'انتحال صفة شيخ',
    ReportCategory.childSafety => 'سلامة قاصر',
    ReportCategory.inappropriateContent => 'محتوى غير لائق',
    ReportCategory.other => 'أخرى',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);
}

enum ReportStatus { newReport, underReview, actionTaken, dismissed }

extension ReportStatusLabel on ReportStatus {
  String get arabicLabel => switch (this) {
    ReportStatus.newReport => 'جديد',
    ReportStatus.underReview => 'قيد المراجعة',
    ReportStatus.actionTaken => 'اتُّخذ إجراء',
    ReportStatus.dismissed => 'مرفوض بعد المراجعة',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);

  bool get isTerminal =>
      this == ReportStatus.actionTaken || this == ReportStatus.dismissed;
}

/// بلاغ محلي: يُحفظ على الجهاز فقط ولا يُرسل لأي جهة بعد (لا خادم).
/// الواجهة تقول ذلك صراحة حتى لا يظن المُبلِّغ أن جهة استلمته.
class AbuseReport {
  AbuseReport({
    required String id,
    String? sessionId,
    required String reporterId,
    required String reportedId,
    required this.category,
    required String details,
    required this.createdAt,
    this._status = ReportStatus.newReport,
    String? reviewerNote,
    this._reviewedAt,
  }) : id = _cleanId(id),
       sessionId = sessionId == null ? null : _cleanId(sessionId),
       reporterId = _cleanId(reporterId),
       reportedId = _cleanId(reportedId),
       details = _cleanName(details, max: 1000),
       _reviewerNote = (reviewerNote == null || reviewerNote.trim().isEmpty)
           ? null
           : _cleanName(reviewerNote, max: 1000) {
    _requireValidId(this.id);
    _requireValidOptionalId(this.sessionId);
    _requireValidId(this.reporterId);
    _requireValidId(this.reportedId);
    // الحد على النص المنظّف المحفوظ لا الخام: محارف اتجاه خفية
    // كانت تملأ العشرة أحرف وتترك تفاصيل من حرف واحد.
    if (this.details.length < 10) _fail(VolunteersError.invalidInput);
    if (this.reporterId == this.reportedId) {
      _fail(VolunteersError.cannotReportSelf);
    }
    // بلاغ مغلق بلا ملاحظة مراجعة أو وقت مراجعة لا يُقبل حتى من JSON.
    if (_status.isTerminal && (_reviewerNote == null || _reviewedAt == null)) {
      _fail(VolunteersError.reportNoteRequired);
    }
  }

  final String id;
  final String? sessionId;
  final String reporterId;

  /// مشارك أو شيخ مُبلَّغ عنه (معرّف محلي حتى تصل الحسابات).
  final String reportedId;
  final ReportCategory category;
  final String details;
  final DateTime createdAt;
  ReportStatus _status;
  ReportStatus get status => _status;
  String? _reviewerNote;
  String? get reviewerNote => _reviewerNote;
  DateTime? _reviewedAt;
  DateTime? get reviewedAt => _reviewedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'sessionId': sessionId,
    'reporterId': reporterId,
    'reportedId': reportedId,
    'category': category.name,
    'details': details,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'status': status.name,
    'reviewerNote': reviewerNote,
    'reviewedAt': reviewedAt?.toUtc().toIso8601String(),
  };

  static AbuseReport? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final sessionId = json['sessionId'];
    final reporterId = json['reporterId'];
    final reportedId = json['reportedId'];
    final details = json['details'];
    final createdAt = _parseTimestamp(json['createdAt']);
    final note = json['reviewerNote'];
    final reviewedRaw = json['reviewedAt'];
    final reviewedAt = reviewedRaw == null
        ? null
        : _parseTimestamp(reviewedRaw);
    final category = ReportCategory.values
        .where((c) => c.name == json['category'])
        .firstOrNull;
    final status = ReportStatus.values
        .where((s) => s.name == json['status'])
        .firstOrNull;
    if (!_isValidId(id) || !_isValidId(reporterId) || !_isValidId(reportedId)) {
      return null;
    }
    if (sessionId != null && !_isValidId(sessionId)) return null;
    if (details is! String || createdAt == null) return null;
    if (note != null && note is! String) return null;
    if (reviewedRaw != null && reviewedAt == null) return null;
    if (category == null || status == null) return null;
    try {
      return AbuseReport(
        id: id,
        sessionId: sessionId as String?,
        reporterId: reporterId,
        reportedId: reportedId,
        category: category,
        details: details,
        createdAt: createdAt,
        status: status,
        reviewerNote: note as String?,
        reviewedAt: reviewedAt,
      );
    } on VolunteersException {
      return null;
    }
  }
}

// ---------------------------------------------------------------------------
// الحالة والعمليات
// ---------------------------------------------------------------------------

class VolunteersState {
  VolunteersState({
    List<SheikhProfile>? sheikhs,
    List<LiveSession>? sessions,
    List<Booking>? bookings,
    List<LocalBan>? bans,
    List<AbuseReport>? reports,
    List<ModerationEvent>? moderationLog,
    this._nextSeq = 1,
  }) : _sheikhs = List.of(sheikhs ?? const []),
       _sessions = List.of(sessions ?? const []),
       _bookings = List.of(bookings ?? const []),
       _bans = List.of(bans ?? const []),
       _reports = List.of(reports ?? const []),
       _moderationLog = List.of(moderationLog ?? const []) {
    // سقوف الحفظ المحلي مفروضة عند البناء وكل عملية نمو، لا عند
    // القراءة فقط: تجاوزها كان يُحفظ ثم يرفضه decode فيضيع الكل.
    if (_sheikhs.length > maxSheikhs ||
        _sessions.length > maxSessions ||
        _bookings.length > maxBookings ||
        _bans.length > maxBans ||
        _reports.length > maxReports ||
        _moderationLog.length > maxModerationLog ||
        _nextSeq < 1 ||
        _nextSeq > maxNextSeq) {
      throw ArgumentError('volunteers state exceeds local storage caps');
    }
  }

  static const maxSheikhs = 500;
  static const maxSessions = 2000;
  static const maxBookings = 20000;
  static const maxBans = 5000;
  static const maxReports = 5000;
  static const maxModerationLog = 10000;
  static const maxNextSeq = 100000000;

  final List<SheikhProfile> _sheikhs;
  final List<LiveSession> _sessions;
  final List<Booking> _bookings;
  final List<LocalBan> _bans;
  final List<AbuseReport> _reports;
  final List<ModerationEvent> _moderationLog;
  int _nextSeq;

  /// رقم تسلسل الحجز التالي؛ للقراءة فقط: تعديله من خارج
  /// الحالة كان يكرر أرقام قائمة الانتظار أو يجعل decode
  /// الصارم يرفض الحالة كلها عند أول فتح تالٍ.
  int get nextSeq => _nextSeq;

  /// عروض غير قابلة للتعديل: النمو عبر عمليات الحالة فقط حتى
  /// لا تُتجاوز السقوف وقواعد السلامة بإضافة مباشرة.
  List<SheikhProfile> get sheikhs => UnmodifiableListView(_sheikhs);
  List<LiveSession> get sessions => UnmodifiableListView(_sessions);
  List<Booking> get bookings => UnmodifiableListView(_bookings);
  List<LocalBan> get bans => UnmodifiableListView(_bans);
  List<AbuseReport> get reports => UnmodifiableListView(_reports);
  List<ModerationEvent> get moderationLog =>
      UnmodifiableListView(_moderationLog);

  SheikhProfile? sheikhById(String id) =>
      sheikhs.where((s) => s.id == _cleanId(id)).firstOrNull;

  LiveSession? sessionById(String id) =>
      sessions.where((s) => s.id == _cleanId(id)).firstOrNull;

  Booking? bookingById(String id) =>
      bookings.where((b) => b.id == _cleanId(id)).firstOrNull;

  AbuseReport? reportById(String id) =>
      reports.where((r) => r.id == _cleanId(id)).firstOrNull;

  /// جلسات مرتبة زمنيًا (الأقرب أولًا)، الملغاة في النهاية.
  List<LiveSession> get sortedSessions {
    final list = [...sessions];
    list.sort((a, b) {
      if (a.isCancelled != b.isCancelled) return a.isCancelled ? 1 : -1;
      return a.startsAt.compareTo(b.startsAt);
    });
    return list;
  }

  List<Booking> bookingsFor(String sessionId, {BookingStatus? status}) {
    final cleanSessionId = _cleanId(sessionId);
    final list = bookings
        .where(
          (b) =>
              b.sessionId == cleanSessionId &&
              (status == null || b.status == status),
        )
        .toList();
    list.sort((a, b) => a.seq.compareTo(b.seq));
    return list;
  }

  int confirmedCount(String sessionId) =>
      bookingsFor(sessionId, status: BookingStatus.confirmed).length;

  int waitlistCount(String sessionId) =>
      bookingsFor(sessionId, status: BookingStatus.waitlisted).length;

  /// موضع قائمة الانتظار (١ = التالي)، أو null إن لم يكن منتظرًا.
  int? waitlistPosition(String bookingId) {
    final booking = bookingById(bookingId);
    if (booking == null || booking.status != BookingStatus.waitlisted) {
      return null;
    }
    final queue = bookingsFor(
      booking.sessionId,
      status: BookingStatus.waitlisted,
    );
    // booking.id منظّف أصلًا؛ مقارنة المدخل الخام كانت تُرجع null
    // لمعرّف حوله مسافات رغم أن bookingById وجده بالتنظيف.
    final index = queue.indexWhere((b) => b.id == booking.id);
    return index < 0 ? null : index + 1;
  }

  bool isBanned(String participantId, String sheikhId) =>
      bans.any((b) => b.appliesTo(_cleanId(participantId), _cleanId(sheikhId)));

  // --- الشيوخ ---

  /// إضافة ملف شيخ محلي بلا أي فحص اعتماد: الاعتماد لا يُمنح ذاتيًا.
  /// الفحوصات تصل من لجنة/خادم لاحقًا؛ هنا للعرض والجدولة التجريبية فقط
  /// بعد حقن حالة موثقة (كما في الاختبارات).
  SheikhProfile addSheikh({required String displayName, Random? random}) {
    if (_sheikhs.length >= maxSheikhs) {
      _fail(VolunteersError.localStorageFull);
    }
    final sheikh = SheikhProfile(
      id: _uniqueId(random ?? Random.secure(), {
        for (final s in _sheikhs) s.id,
      }),
      displayName: displayName,
    );
    _sheikhs.add(sheikh);
    return sheikh;
  }

  /// سحب الاعتماد فورًا (تزوير/مخالفة): يمنع الجدولة والحجز والدخول.
  bool revokeSheikh(String sheikhId, {required String reason}) {
    final sheikh = sheikhById(sheikhId);
    if (sheikh == null) return false;
    // التنظيف/التحقق قبل أي تعديل: cascade كان يضبط _revoked
    // أولًا ثم يرمي _cleanName لسبب خفي/طويل، فيبقى الاعتماد
    // مسحوبًا رغم فشل العملية ظاهريًا وبلا سبب صالح.
    final cleanReason = _cleanName(reason, max: 200);
    sheikh
      .._revoked = true
      .._revocationReason = cleanReason;
    return true;
  }

  // --- الجدولة ---

  LiveSession scheduleSession({
    required String sheikhId,
    required String title,
    required DateTime startsAt,
    required int durationMinutes,
    required int capacity,
    required SessionAudience audience,
    bool isPrivate = false,
    bool recordingRequested = false,
    required DateTime now,
    Random? random,
  }) {
    sheikhId = _cleanId(sheikhId);
    final sheikh = sheikhById(sheikhId);
    if (sheikh == null) _fail(VolunteersError.sheikhNotFound);
    if (sheikh.revoked) _fail(VolunteersError.sheikhRevoked);
    if (!sheikh.canSchedule) _fail(VolunteersError.sheikhUnverified);
    if (audience.requiresFullyVerified && !sheikh.isFullyVerified) {
      _fail(VolunteersError.audienceRequiresFullVerification);
    }
    if (capacity > sheikh.capacityCap) {
      _fail(VolunteersError.capacityTooLargeForProbation);
    }
    if (!startsAt.isAfter(now)) _fail(VolunteersError.sessionInPast);
    if (_sessions.length >= maxSessions) {
      _fail(VolunteersError.localStorageFull);
    }
    final session = LiveSession(
      id: _uniqueId(random ?? Random.secure(), {
        for (final s in _sessions) s.id,
      }),
      sheikhId: sheikhId,
      title: title,
      startsAt: startsAt,
      endsAt: startsAt.add(Duration(minutes: durationMinutes)),
      capacity: capacity,
      audience: audience,
      isPrivate: isPrivate,
      recordingRequested: recordingRequested,
      createdAt: now,
    );
    final conflict = sessions.any(
      (s) => s.sheikhId == sheikhId && !s.isCancelled && s.overlaps(session),
    );
    if (conflict) _fail(VolunteersError.sheikhTimeConflict);
    _sessions.add(session);
    return session;
  }

  /// إلغاء جلسة من شيخها أو مشرف. يلغي الحجوزات النشطة ويعيد عددها.
  int cancelSession(
    String sessionId, {
    required ActorRole actorRole,
    required String actorId,
    required DateTime now,
  }) {
    final session = sessionById(sessionId);
    if (session == null) _fail(VolunteersError.sessionNotFound);
    final isHost =
        actorRole == ActorRole.hostSheikh &&
        _cleanId(actorId) == session.sheikhId;
    if (!isHost && actorRole != ActorRole.moderator) {
      _fail(VolunteersError.notModerator);
    }
    if (session.isCancelled) _fail(VolunteersError.sessionCancelled);
    if (session.phaseAt(now) == RoomPhase.ended) {
      _fail(VolunteersError.sessionEnded);
    }
    session._status = SessionStatus.cancelled;
    var affected = 0;
    for (final booking in bookingsFor(sessionId)) {
      if (booking.status.isActive) {
        booking._status = BookingStatus.cancelled;
        affected++;
      }
    }
    return affected;
  }

  // --- الحجز ---

  /// حجز مقعد أو دخول قائمة الانتظار (FIFO).
  ///
  /// حماية القاصرين: العمر المعلوم < ١٨ يجعله قاصرًا مهما صرّح،
  /// والقاصر يحتاج جمهورًا يسمح بالقاصرين + شيخًا موثقًا بالكامل +
  /// جلسة غير خاصة + ولي أمر بالغ حاضرًا باسمه وموافقًا على الحضور.
  Booking bookSeat({
    required String sessionId,
    required String participantId,
    required String displayName,
    bool declaredMinor = false,
    int? ageYears,
    String? guardianName,
    int? guardianAgeYears,
    bool guardianPresent = false,
    bool guardianConsentsToAttend = false,
    bool recordingConsent = false,
    bool recordingConsentByGuardian = false,
    required DateTime now,
    Random? random,
  }) {
    participantId = _cleanId(participantId);
    sessionId = _cleanId(sessionId);
    final session = sessionById(sessionId);
    if (session == null) _fail(VolunteersError.sessionNotFound);
    final sheikh = sheikhById(session.sheikhId);
    if (sheikh == null) _fail(VolunteersError.sheikhNotFound);
    if (participantId.isEmpty) _fail(VolunteersError.invalidInput);
    if (_bookings.length >= maxBookings || _nextSeq >= maxNextSeq) {
      _fail(VolunteersError.localStorageFull);
    }
    // الشيخ المضيف لا يحجز مقعد مشارك في جلسته.
    if (participantId == session.sheikhId) {
      _fail(VolunteersError.invalidInput);
    }
    if (guardianAgeYears != null && guardianAgeYears > 120) {
      _fail(VolunteersError.invalidInput);
    }
    if (ageYears != null && (ageYears < 3 || ageYears > 120)) {
      _fail(VolunteersError.invalidInput);
    }
    final phase = session.phaseAt(now);
    if (phase == RoomPhase.cancelled) _fail(VolunteersError.sessionCancelled);
    if (phase == RoomPhase.ended) _fail(VolunteersError.sessionEnded);
    if (sheikh.revoked) _fail(VolunteersError.sheikhRevoked);
    if (isBanned(participantId, session.sheikhId)) {
      _fail(VolunteersError.participantBanned);
    }
    final existing = bookings.where(
      (b) => b.sessionId == sessionId && b.participantId == participantId,
    );
    if (existing.any((b) => b.status.isActive)) {
      _fail(VolunteersError.duplicateBooking);
    }
    if (existing.any((b) => b.status == BookingStatus.kicked)) {
      _fail(VolunteersError.kickedFromSession);
    }

    // لا افتراض «بالغ» عند غياب العمر: إما عمر معلوم أو تصريح قاصر،
    // حتى لا يدخل قاصر جلسة بالغين بمجرد ترك الحقل فارغًا.
    if (ageYears == null && !declaredMinor) {
      _fail(VolunteersError.invalidInput);
    }
    final isMinor = declaredMinor || (ageYears != null && ageYears < 18);
    if (isMinor) {
      if (!session.audience.allowsMinors) {
        _fail(VolunteersError.audienceDoesNotAllowMinor);
      }
      if (session.isPrivate) _fail(VolunteersError.privateSessionWithMinor);
      if (!sheikh.isFullyVerified) {
        _fail(VolunteersError.sheikhNotFullyVerified);
      }
      if (!guardianPresent ||
          !guardianConsentsToAttend ||
          guardianName == null ||
          cleanVolunteersText(guardianName).isEmpty) {
        _fail(VolunteersError.guardianRequired);
      }
      // بلوغ الولي يجب أن يُصرَّح بعمره، لا يُفترض من غياب المعلومة.
      if (guardianAgeYears == null || guardianAgeYears < 18) {
        _fail(VolunteersError.guardianMustBeAdult);
      }
      if (recordingConsent && !recordingConsentByGuardian) {
        _fail(VolunteersError.recordingConsentByGuardianOnly);
      }
    }

    final confirmed = confirmedCount(sessionId);
    final BookingStatus status;
    if (confirmed < session.capacity) {
      status = BookingStatus.confirmed;
    } else {
      // سقف قائمة الانتظار يمنع إغراقها بحجوزات وهمية.
      if (waitlistCount(sessionId) >= session.capacity * 2) {
        _fail(VolunteersError.waitlistFull);
      }
      status = BookingStatus.waitlisted;
    }
    final booking = Booking(
      id: _uniqueId(random ?? Random.secure(), {
        for (final b in _bookings) b.id,
      }),
      sessionId: sessionId,
      participantId: participantId,
      displayName: displayName,
      isMinor: isMinor,
      guardianName: isMinor ? guardianName!.trim() : null,
      guardianPresent: isMinor && guardianPresent,
      recordingConsent: recordingConsent,
      status: status,
      bookedAt: now,
      // لا ++ هنا: منشئ Booking قد يرمي (اسم خفي/طويل) فيُستهلك
      // رقم تسلسل بلا حجز، وتكرار المحاولات الفاشلة يقرّب
      // nextSeq من سقفه بلا أي حجز فعلي.
      seq: _nextSeq,
    );
    _nextSeq++;
    _bookings.add(booking);
    return booking;
  }

  /// إلغاء حجز صاحبه؛ يحرر مقعدًا فيُرقّى أول منتظر مؤهل.
  /// يعيد الحجز المرقّى إن وجد.
  Booking? cancelBooking(String bookingId, {required DateTime now}) {
    final booking = bookingById(bookingId);
    if (booking == null) _fail(VolunteersError.bookingNotFound);
    if (!booking.status.isActive) return null;
    final wasConfirmed = booking.status == BookingStatus.confirmed;
    booking._status = BookingStatus.cancelled;
    if (!wasConfirmed) return null;
    return _promoteNext(booking.sessionId, now: now);
  }

  /// ترقية أول منتظر ما زال مؤهلًا الآن (حظر/سحب اعتماد/قاصر يُعاد فحصه).
  /// غير المؤهل يبقى منتظرًا وتُفحص من بعده: السلامة قبل ترتيب الطابور.
  Booking? _promoteNext(String sessionId, {required DateTime now}) {
    final session = sessionById(sessionId);
    if (session == null || session.isCancelled) return null;
    if (session.phaseAt(now) == RoomPhase.ended) return null;
    if (confirmedCount(sessionId) >= session.capacity) return null;
    final sheikh = sheikhById(session.sheikhId);
    if (sheikh == null || sheikh.revoked) return null;
    for (final candidate in bookingsFor(
      sessionId,
      status: BookingStatus.waitlisted,
    )) {
      if (candidate.participantId == session.sheikhId) continue;
      if (isBanned(candidate.participantId, session.sheikhId)) continue;
      if (candidate.isMinor && !sheikh.isFullyVerified) continue;
      if (candidate.isMinor && !candidate.guardianPresent) continue;
      candidate._status = BookingStatus.confirmed;
      return candidate;
    }
    return null;
  }

  // --- الدخول وغرفة الانتظار ---

  /// هل يستطيع صاحب الحجز دخول غرفة الانتظار/الجلسة الآن؟ يعيد
  /// التحقق لحظة الدخول: حظر أو سحب اعتماد بعد الحجز يمنع الدخول.
  /// (الدخول الفعلي للبث ينتظر خادم WebRTC؛ هذا قرار الأهلية فقط.)
  bool canJoin(String bookingId, {required DateTime now}) {
    final booking = bookingById(bookingId);
    if (booking == null || booking.status != BookingStatus.confirmed) {
      return false;
    }
    final session = sessionById(booking.sessionId);
    if (session == null) return false;
    final phase = session.phaseAt(now);
    if (phase != RoomPhase.open && phase != RoomPhase.live) return false;
    final sheikh = sheikhById(session.sheikhId);
    if (sheikh == null || sheikh.revoked) return false;
    if (isBanned(booking.participantId, session.sheikhId)) return false;
    if (booking.isMinor) {
      if (!sheikh.isFullyVerified || !booking.guardianPresent) return false;
      if (session.isPrivate || !session.audience.allowsMinors) return false;
    }
    return true;
  }

  // --- التسجيل بموافقة فقط ---

  /// منح/سحب موافقة التسجيل. منح القاصر من وليه فقط؛ السحب متاح
  /// دائمًا (للقاصر أو وليه) ويوقف أهلية التسجيل فورًا.
  void setRecordingConsent(
    String bookingId, {
    required bool consent,
    bool byGuardian = false,
  }) {
    final booking = bookingById(bookingId);
    if (booking == null) _fail(VolunteersError.bookingNotFound);
    if (consent && booking.isMinor && !byGuardian) {
      _fail(VolunteersError.recordingConsentByGuardianOnly);
    }
    if (consent) {
      // منحٌ لحجز غير نشط أو جلسة لم تطلب التسجيل لا معنى له وقد
      // يُقرأ لاحقًا موافقةً لم تُعطَ لهذه الجلسة. السحب دائمًا متاح.
      final session = sessionById(booking.sessionId);
      if (!booking.status.isActive ||
          session == null ||
          !session.recordingRequested) {
        _fail(VolunteersError.invalidInput);
      }
    }
    booking._recordingConsent = consent;
  }

  /// أهلية بدء التسجيل مستقبلًا: طلب صريح + جلسة جارية + موافقة كل
  /// مشارك مؤكد. مشارك واحد رافض أو صامت = لا تسجيل.
  bool canRecord(String sessionId, {required DateTime now}) {
    final session = sessionById(sessionId);
    if (session == null || !session.recordingRequested) return false;
    if (session.phaseAt(now) != RoomPhase.live) return false;
    final confirmed = bookingsFor(sessionId, status: BookingStatus.confirmed);
    if (confirmed.isEmpty) return false;
    // كل مؤكد يجب أن يكون مؤهلًا للدخول الآن فعلًا (لا حظر، لا
    // سحب اعتماد، قاصر بولي وشيخ موثق بالكامل) وموافقًا على التسجيل.
    return confirmed.every(
      (b) => b.recordingConsent && canJoin(b.id, now: now),
    );
  }

  /// المؤكدون الذين لم يوافقوا على التسجيل بعد (لعرض السبب بصدق).
  List<Booking> missingRecordingConsents(String sessionId) => bookingsFor(
    sessionId,
    status: BookingStatus.confirmed,
  ).where((b) => !b.recordingConsent).toList();

  // --- الإشراف ---

  /// كتم/إلغاء كتم/إخراج/حظر. لشيخ الجلسة أو مشرف فقط، ولا يُشرَف
  /// الشيخ نفسه، وكل إجراء بسبب مسجل. الإخراج/الحظر يحرر المقعد
  /// ويُرقّي منتظرًا مؤهلًا. يعيد المرقّى إن وجد.
  Booking? moderate({
    required String sessionId,
    required String participantId,
    required ModerationAction action,
    required ActorRole actorRole,
    required String actorId,
    required String reason,
    required DateTime now,
  }) {
    participantId = _cleanId(participantId);
    sessionId = _cleanId(sessionId);
    final session = sessionById(sessionId);
    if (session == null) _fail(VolunteersError.sessionNotFound);
    final isHost =
        actorRole == ActorRole.hostSheikh &&
        _cleanId(actorId) == session.sheikhId;
    if (!isHost && actorRole != ActorRole.moderator) {
      _fail(VolunteersError.notModerator);
    }
    if (participantId == session.sheikhId) {
      _fail(VolunteersError.cannotModerateHost);
    }
    final cleanReason = _cleanName(reason, max: 200);
    final booking = bookings
        .where(
          (b) =>
              b.sessionId == sessionId &&
              b.participantId == participantId &&
              b.status.isActive,
        )
        .firstOrNull;
    if (booking == null) _fail(VolunteersError.bookingNotFound);
    if (action == ModerationAction.ban && _bans.length >= maxBans) {
      // الحظر المرفوع تاريخٌ يُقصّ أولًا قبل رفض حظر جديد.
      _bans.removeWhere((b) => !b.active);
      if (_bans.length >= maxBans) _fail(VolunteersError.localStorageFull);
    }

    Booking? promoted;
    switch (action) {
      case ModerationAction.mute:
        booking._muted = true;
      case ModerationAction.unmute:
        booking._muted = false;
      case ModerationAction.kick:
        final wasConfirmed = booking.status == BookingStatus.confirmed;
        booking._status = BookingStatus.kicked;
        if (wasConfirmed) promoted = _promoteNext(sessionId, now: now);
      case ModerationAction.ban:
        // حظر الشيخ المضيف نطاقه جلساته؛ حظر المشرف عام محليًا.
        final banSheikhId = isHost ? session.sheikhId : null;
        _bans.add(
          LocalBan(
            participantId: participantId,
            sheikhId: banSheikhId,
            reason: cleanReason,
            createdAt: now,
          ),
        );
        // الحظر يخرج المحظور من كل حجوزاته النشطة داخل نطاقه لا
        // جلسة الإجراء وحدها: بقاء حجز نشط لمحظور في جلسة أخرى
        // لنفس الشيخ كانت ترفضه إعادة التحميل الصارمة فتمسح
        // حالة المتطوعين كلها. كل مقعد مؤكد يتحرر يُرقّى منتظره.
        for (final other in [..._bookings]) {
          if (other.participantId != participantId || !other.status.isActive) {
            continue;
          }
          final otherSession = sessionById(other.sessionId);
          if (otherSession == null ||
              (banSheikhId != null && otherSession.sheikhId != banSheikhId)) {
            continue;
          }
          final wasConfirmed = other.status == BookingStatus.confirmed;
          other._status = BookingStatus.kicked;
          if (wasConfirmed) {
            final next = _promoteNext(other.sessionId, now: now);
            if (other.sessionId == sessionId) promoted = next;
          }
        }
    }
    // سجل الإشراف يدور عند السقف (الأحدث يبقى) حتى لا يمنع
    // امتلاؤه إجراء سلامة ولا يرفض decode الحالة كلها.
    if (_moderationLog.length >= maxModerationLog) {
      _moderationLog.removeRange(
        0,
        _moderationLog.length - maxModerationLog + 1,
      );
    }
    _moderationLog.add(
      ModerationEvent(
        sessionId: sessionId,
        participantId: participantId,
        action: action,
        actorRole: actorRole,
        reason: cleanReason,
        at: now,
      ),
    );
    return promoted;
  }

  /// رفع حظر محلي (مشرف فقط في هذه الطبقة المحلية).
  bool liftBan(String participantId, {String? sheikhId}) {
    participantId = _cleanId(participantId);
    sheikhId = sheikhId == null ? null : _cleanId(sheikhId);
    var lifted = false;
    for (final ban in _bans) {
      if (ban.active &&
          ban.participantId == participantId &&
          ban.sheikhId == sheikhId) {
        ban._active = false;
        lifted = true;
      }
    }
    return lifted;
  }

  // --- البلاغات ---

  AbuseReport fileReport({
    String? sessionId,
    required String reporterId,
    required String reportedId,
    required ReportCategory category,
    required String details,
    required DateTime now,
    Random? random,
  }) {
    if (sessionId != null && sessionById(sessionId) == null) {
      _fail(VolunteersError.sessionNotFound);
    }
    if (_reports.length >= maxReports) {
      _fail(VolunteersError.localStorageFull);
    }
    final report = AbuseReport(
      id: _uniqueId(random ?? Random.secure(), {
        for (final r in _reports) r.id,
      }),
      sessionId: sessionId,
      reporterId: reporterId.trim(),
      reportedId: reportedId.trim(),
      category: category,
      details: details,
      createdAt: now,
    );
    _reports.add(report);
    return report;
  }

  /// انتقالات مراجعة صارمة: جديد ← قيد المراجعة ← إجراء/رفض بملاحظة.
  /// الحالات النهائية لا تُفتح من جديد محليًا.
  AbuseReport reviewReport(
    String reportId, {
    required ReportStatus to,
    String? note,
    required DateTime now,
  }) {
    final report = reportById(reportId);
    if (report == null) _fail(VolunteersError.reportNotFound);
    final allowed = switch (report.status) {
      ReportStatus.newReport => to == ReportStatus.underReview,
      ReportStatus.underReview => to.isTerminal,
      ReportStatus.actionTaken || ReportStatus.dismissed => false,
    };
    if (!allowed) _fail(VolunteersError.invalidReportTransition);
    if (to.isTerminal && (note == null || note.trim().isEmpty)) {
      _fail(VolunteersError.reportNoteRequired);
    }
    // التنظيف/التحقق قبل أي تعديل: cascade كان يضبط _status
    // أولًا ثم يرمي _cleanName لملاحظة خفية/طويلة، فيصير
    // البلاغ نهائيًا بلا ملاحظة صالحة — تركيبة يرفضها منشئ
    // AbuseReport نفسه، فحفظها كان يجعل decode يرفض حالة
    // المتطوعين كلها عند الفتح التالي.
    final cleanNote = (note == null || note.trim().isEmpty)
        ? report._reviewerNote
        : _cleanName(note, max: 1000);
    report
      .._status = to
      .._reviewerNote = cleanNote
      .._reviewedAt = now;
    return report;
  }

  List<AbuseReport> get openReports =>
      reports.where((r) => !r.status.isTerminal).toList();

  // --- JSON ---

  Map<String, dynamic> toJson() => {
    'v': 1,
    'sheikhs': [for (final s in sheikhs) s.toJson()],
    'sessions': [for (final s in sessions) s.toJson()],
    'bookings': [for (final b in bookings) b.toJson()],
    'bans': [for (final b in bans) b.toJson()],
    'reports': [for (final r in reports) r.toJson()],
    'moderationLog': [for (final e in moderationLog) e.toJson()],
    'nextSeq': _nextSeq,
  };

  String encode() => jsonEncode(toJson());

  /// فك متسامح للحفظ المحلي: بيانات تالفة أو مخالفة للثوابت تعيد
  /// حالة فارغة بدل كسر التطبيق أو قبول تجاوز (قاصر بلا ولي، سعة
  /// متجاوزة، تعارض شيخ، حجز لجلسة مجهولة...).
  static VolunteersState decode(String? raw) {
    if (raw == null || raw.isEmpty) return VolunteersState();
    try {
      final json = jsonDecode(raw);
      return fromJsonStrict(json) ?? VolunteersState();
    } catch (_) {
      return VolunteersState();
    }
  }

  static VolunteersState? fromJsonStrict(Object? json) {
    if (json is! Map<String, dynamic> || json['v'] != 1) return null;
    // سقوف قوائم ضد حالة مصنوعة متضخمة: فحوص الثوابت بعدها
    // (تعارض جلسات/سعة) تربيعية تقريبًا، فلا تُغذّى بلا حد.
    const caps = <String, int>{
      'sheikhs': maxSheikhs,
      'sessions': maxSessions,
      'bookings': maxBookings,
      'bans': maxBans,
      'reports': maxReports,
      'moderationLog': maxModerationLog,
    };
    List<T>? parseList<T>(String key, T? Function(Object?) parse) {
      final raw = json[key];
      if (raw is! List || raw.length > (caps[key] ?? 5000)) return null;
      final out = <T>[];
      for (final entry in raw) {
        final value = parse(entry);
        if (value == null) return null;
        out.add(value);
      }
      return out;
    }

    final sheikhs = parseList('sheikhs', SheikhProfile.fromJson);
    final sessions = parseList('sessions', LiveSession.fromJson);
    final bookings = parseList('bookings', Booking.fromJson);
    final bans = parseList('bans', LocalBan.fromJson);
    final reports = parseList('reports', AbuseReport.fromJson);
    final log = parseList('moderationLog', ModerationEvent.fromJson);
    final nextSeq = json['nextSeq'];
    if (sheikhs == null ||
        sessions == null ||
        bookings == null ||
        bans == null ||
        reports == null ||
        log == null ||
        nextSeq is! int ||
        nextSeq < 1 ||
        nextSeq > maxNextSeq) {
      return null;
    }
    // معرّفات فريدة ومراجع سليمة.
    bool uniqueIds(Iterable<String> ids) => ids.toSet().length == ids.length;
    if (!uniqueIds(sheikhs.map((s) => s.id)) ||
        !uniqueIds(sessions.map((s) => s.id)) ||
        !uniqueIds(bookings.map((b) => b.id)) ||
        !uniqueIds(reports.map((r) => r.id))) {
      return null;
    }
    final state = VolunteersState(
      sheikhs: sheikhs,
      sessions: sessions,
      bookings: bookings,
      bans: bans,
      reports: reports,
      moderationLog: log,
      nextSeq: nextSeq,
    );
    for (final session in sessions) {
      final sheikh = state.sheikhById(session.sheikhId);
      if (sheikh == null) return null;
      if (session.capacity > sheikh.capacityCap && !session.isCancelled) {
        // سعة فوق حد التجربة لا تُقبل من JSON معدَّل. (جلسة ملغاة
        // تاريخية بعد سحب اعتماد تبقى مقبولة للسجل.)
        if (!sheikh.revoked) return null;
      }
      if (session.audience.requiresFullyVerified &&
          !sheikh.isFullyVerified &&
          !session.isCancelled &&
          !sheikh.revoked) {
        return null;
      }
    }
    // لا تعارض وقت لشيخ واحد بين جلسات غير ملغاة.
    for (var i = 0; i < sessions.length; i++) {
      for (var j = i + 1; j < sessions.length; j++) {
        final a = sessions[i];
        final b = sessions[j];
        if (a.sheikhId == b.sheikhId &&
            !a.isCancelled &&
            !b.isCancelled &&
            a.overlaps(b)) {
          return null;
        }
      }
    }
    final activeKeys = <String>{};
    for (final booking in bookings) {
      final session = state.sessionById(booking.sessionId);
      if (session == null) return null;
      if (booking.status.isActive) {
        // إلغاء الجلسة يلغي حجوزاتها؛ نشطٌ في ملغاة = JSON معدَّل.
        if (session.isCancelled) return null;
        if (!activeKeys.add('${booking.sessionId}/${booking.participantId}')) {
          return null;
        }
        if (booking.isMinor &&
            (!session.audience.allowsMinors || session.isPrivate)) {
          return null;
        }
      }
    }
    // ثوابت عمليات الحجز/الإشراف نفسها: نشطٌ هو المضيف نفسه أو
    // محظور، أو انتظار فوق سقفه، أو مراجع مجهولة = JSON معدَّل.
    final waitlistedBySession = <String, int>{};
    for (final booking in bookings) {
      final session = state.sessionById(booking.sessionId)!;
      if (booking.status.isActive &&
          (booking.participantId == session.sheikhId ||
              state.isBanned(booking.participantId, session.sheikhId))) {
        return null;
      }
      if (booking.status == BookingStatus.waitlisted) {
        waitlistedBySession.update(
          booking.sessionId,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }
    for (final session in sessions) {
      if ((waitlistedBySession[session.id] ?? 0) > session.capacity * 2) {
        return null;
      }
    }
    for (final report in reports) {
      if (report.sessionId != null &&
          state.sessionById(report.sessionId!) == null) {
        return null;
      }
    }
    for (final ban in bans) {
      if (ban.sheikhId != null && state.sheikhById(ban.sheikhId!) == null) {
        return null;
      }
    }
    for (final event in log) {
      if (state.sessionById(event.sessionId) == null) return null;
    }
    final confirmedBySession = <String, int>{};
    for (final booking in bookings) {
      if (booking.status == BookingStatus.confirmed) {
        confirmedBySession.update(
          booking.sessionId,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }
    for (final session in sessions) {
      if ((confirmedBySession[session.id] ?? 0) > session.capacity) {
        return null;
      }
    }
    if (bookings.any((b) => b.seq >= nextSeq)) return null;
    if (!uniqueIds(bookings.map((b) => '${b.seq}'))) return null;
    return state;
  }
}

// ---------------------------------------------------------------------------
// الحفظ: واجهة قابلة للاستبدال بخادم لاحقًا
// ---------------------------------------------------------------------------

/// نقطة الاستبدال: اليوم JSON محلي، وغدًا عميل خادم يفرض القواعد
/// خادميًا (جدولة/حجز ذري ضد سباق المقاعد، اعتماد من لجنة، حظر عام).
abstract interface class VolunteersStore {
  Future<VolunteersState> load();
  Future<void> save(VolunteersState state);
}

class SharedPrefsVolunteersStore implements VolunteersStore {
  static const _key = 'isghaa.volunteers.v1';

  @override
  Future<VolunteersState> load() async {
    final prefs = await SharedPreferences.getInstance();
    return VolunteersState.decode(safePrefsString(prefs, _key));
  }

  @override
  Future<void> save(VolunteersState state) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key, state.encode())) {
      throw StateError('volunteers save failed');
    }
  }
}

/// مخزن ذاكرة للاختبارات والمعاينة.
class MemoryVolunteersStore implements VolunteersStore {
  MemoryVolunteersStore([VolunteersState? initial])
    : _state = initial ?? VolunteersState();

  VolunteersState _state;
  int saveCount = 0;

  @override
  Future<VolunteersState> load() async =>
      VolunteersState.decode(_state.encode());

  @override
  Future<void> save(VolunteersState state) async {
    saveCount++;
    _state = VolunteersState.decode(state.encode());
  }
}
