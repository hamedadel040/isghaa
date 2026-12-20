// حلقات الحفظ الجماعية في «إصغاء» — محلية بالكامل، بلا خادم.
//
// نطاق صادق: الحلقة سجلٌّ على هذا الجهاز فقط (JSON محلي خلف
// [CirclesStore]، بنفس نمط FamilyStore في family.dart). لا حسابات،
// لا دعوات، لا مزامنة بين الأجهزة: المشرف يُدخل الأعضاء ويسجّل
// إنجاز كل عضو يدويًا على الجهاز نفسه. عند توفر حسابات/مزامنة
// لاحقًا تُرحَّل هذه البيانات كما هي لأن النموذج لا يفترض خادمًا.
//
// لا محتوى ديني هنا: أسماء وأرقام ورد فقط يدخلها المستخدم.

import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'i18n.dart';

/// دور العضو داخل الحلقة.
enum CircleRole { supervisor, member }

extension CircleRoleLabel on CircleRole {
  String get arabicLabel => switch (this) {
    CircleRole.supervisor => 'مشرف',
    CircleRole.member => 'عضو',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);
}

/// أسماء أيام الأسبوع بالعربية بمفتاح Dart: الاثنين=1 .. الأحد=7.
const circleWeekdayLabels = <int, String>{
  1: 'الاثنين',
  2: 'الثلاثاء',
  3: 'الأربعاء',
  4: 'الخميس',
  5: 'الجمعة',
  6: 'السبت',
  7: 'الأحد',
};

/// يوم فقط (UTC منتصف الليل) لتجنب انزياح التوقيت الصيفي،
/// كما في hifz_plan.dart.
DateTime circleDateOnly(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

String _formatDate(DateTime date) {
  final d = circleDateOnly(date);
  final month = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '${d.year}-$month-$day';
}

final _datePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

DateTime? _parseDate(Object? raw) {
  if (raw is! String) return null;
  // شكل صارم YYYY-MM-DD فقط: لا إشارات ولا مسافات ولا خانات ناقصة،
  // وسنة معقولة لبيانات تطبيق (تلفٌ مثل 0001 أو 9999 يُرفض).
  final match = _datePattern.firstMatch(raw);
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (year < 1900 || year > 2100) return null;
  final date = DateTime.utc(year, month, day);
  // DateTime يفيض بصمت (شهر ١٣ يصبح يناير التالي)؛ نرفض غير الصحيح.
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

/// حدّ السنة نفسه في [_parseDate] مفروضًا في المنشئات: جدول أو
/// تسجيل بتاريخ خارج ١٩٠٠..٢١٠٠ (ساعة جهاز شاذة مثلًا) كان
/// يُبنى ويُحفظ ثم يسقط صامتًا عند إعادة الفتح لأن الاستعادة
/// ترفضه — رفض صريح عند الإنشاء أصدق من اختفاء لاحق.
void _requireRestorableDate(DateTime date, String field) {
  if (date.year < 1900 || date.year > 2100) {
    throw ArgumentError.value(
      date,
      field,
      'year must be 1900..2100 so the value survives restore',
    );
  }
}

/// طابع زمني بصيغة الحفظ وحدها: `tryParse` كان يطبّع تاريخًا
/// مستحيلًا (٢٠٢٦-٠٢-٣١ ← ٣ مارس) وإزاحة مستحيلة (+99:99)
/// فيُعاد تأريخ انضمام/إنشاء مستعاد صامتًا، ويقبل أنواعًا غير
/// نصية بعد تحويلها نصًا. المستحيل يرجع null فيأخذ البناء وقت
/// الآن كغياب الحقل، لا يومًا مختلقًا.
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

/// عدد صحيح من JSON متسامحًا مع double صحيح القيمة (10.0 من كاتب
/// آخر)؛ الكسور والقيم غير المنتهية تُرفض.
int? _asInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is double && raw.isFinite && raw == raw.roundToDouble()) {
    return raw.toInt();
  }
  return null;
}

/// نص معروض كما يُخزَّن: محارف التحكم والاتجاه والصفر-العرض
/// تنهار لمسافة والأسطر لمسافة واحدة، على نمط لقب الأطفال
/// واسم العائلة — اسم حلقة/عضو ملصوق لا يعيد ترتيب الواجهة
/// حوله ولا ينتحل نصًّا. يُطبق في البناء والإنقاذ معًا.
String _cleanCircleText(String raw) => raw
    .replaceAll(
      RegExp(
        r'[\u0000-\u001F\u007F\u00AD\u061C\u200B-\u200F'
        r'\u202A-\u202E\u2060-\u2069\uFEFF]',
      ),
      ' ',
    )
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// قصّ نص متجاوز للحد عند الإنقاذ من بيانات تالفة بدل إسقاط
/// الحلقة كلها، دون كسر زوج surrogate في آخر النص.
String _truncate(String text, int maxLength) {
  final trimmed = _cleanCircleText(text);
  if (trimmed.length <= maxLength) return trimmed;
  var cut = trimmed.substring(0, maxLength);
  final last = cut.codeUnitAt(cut.length - 1);
  if (last >= 0xD800 && last <= 0xDBFF) {
    cut = cut.substring(0, cut.length - 1);
  }
  return cut.trimRight();
}

String _validateName(String name, int maxLength, String field) {
  final trimmed = _cleanCircleText(name);
  if (trimmed.isEmpty || trimmed.length > maxLength) {
    throw ArgumentError.value(name, field, 'must be 1..$maxLength characters');
  }
  return trimmed;
}

/// جدول الورد الجماعي: مقدار آيات موحّد لكل عضو في كل يوم مجدول.
class CircleWirdSchedule {
  CircleWirdSchedule({
    required this.ayahsPerDay,
    required Set<int> weekdays,
    DateTime? startDate,
  }) : weekdays = Set.unmodifiable(weekdays),
       startDate = circleDateOnly(startDate ?? DateTime.now()) {
    if (ayahsPerDay < 1 || ayahsPerDay > 6236) {
      throw ArgumentError.value(ayahsPerDay, 'ayahsPerDay', 'must be 1..6236');
    }
    if (weekdays.isEmpty || weekdays.any((d) => d < 1 || d > 7)) {
      throw ArgumentError.value(
        weekdays,
        'weekdays',
        'must be a non-empty subset of 1..7 (Mon..Sun)',
      );
    }
    _requireRestorableDate(this.startDate, 'startDate');
  }

  /// آيات الورد المطلوبة من كل عضو في اليوم المجدول.
  final int ayahsPerDay;

  /// أيام الورد في الأسبوع (الاثنين=1 .. الأحد=7).
  final Set<int> weekdays;

  /// أول يوم يبدأ منه الجدول؛ ما قبله لا يُحسب في التقدم.
  final DateTime startDate;

  bool isScheduledOn(DateTime date) {
    final day = circleDateOnly(date);
    return !day.isBefore(startDate) && weekdays.contains(day.weekday);
  }

  /// عدد الأيام المجدولة في [from]..[to] شاملًا الطرفين.
  /// حسابي O(1): مدى ضخم (سنوات) لا يدور يومًا بيوم.
  int scheduledDaysBetween(DateTime from, DateTime to) {
    var start = circleDateOnly(from);
    final end = circleDateOnly(to);
    if (start.isBefore(startDate)) start = startDate;
    if (end.isBefore(start)) return 0;
    final totalDays = end.difference(start).inDays + 1;
    final fullWeeks = totalDays ~/ 7;
    var count = fullWeeks * weekdays.length;
    for (var i = fullWeeks * 7; i < totalDays; i++) {
      if (weekdays.contains(start.add(Duration(days: i)).weekday)) count++;
    }
    return count;
  }

  String get arabicSummary => summaryFor(AppLanguage.ar);

  String summaryFor(AppLanguage language) {
    final days = weekdays.toList()..sort();
    final label = days.length == 7
        ? 'كل يوم'.tr(language)
        : days
              .map((d) => circleWeekdayLabels[d]!.tr(language))
              .join(language.listSeparator);
    return '{0} آية — {1}'.trf(language, [ayahsPerDay, label]);
  }

  CircleWirdSchedule copyWith({
    int? ayahsPerDay,
    Set<int>? weekdays,
    DateTime? startDate,
  }) => CircleWirdSchedule(
    ayahsPerDay: ayahsPerDay ?? this.ayahsPerDay,
    weekdays: weekdays ?? this.weekdays,
    startDate: startDate ?? this.startDate,
  );

  Map<String, dynamic> toJson() => {
    'ayahsPerDay': ayahsPerDay,
    'weekdays': (weekdays.toList()..sort()),
    'startDate': _formatDate(startDate),
  };

  static CircleWirdSchedule? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final ayahs = _asInt(json['ayahsPerDay']);
    final rawDays = json['weekdays'];
    final start = _parseDate(json['startDate']);
    if (ayahs == null || rawDays is! List || start == null) {
      return null;
    }
    // أيام مكررة في القائمة تُدمج بدل رفض الجدول كله.
    final days = <int>{};
    for (final raw in rawDays.take(64)) {
      final d = _asInt(raw);
      if (d == null) return null;
      days.add(d);
    }
    try {
      return CircleWirdSchedule(
        ayahsPerDay: ayahs,
        weekdays: days,
        startDate: start,
      );
    } on ArgumentError {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is CircleWirdSchedule &&
      other.ayahsPerDay == ayahsPerDay &&
      other.startDate == startDate &&
      other.weekdays.length == weekdays.length &&
      other.weekdays.containsAll(weekdays);

  @override
  int get hashCode =>
      Object.hash(ayahsPerDay, startDate, Object.hashAllUnordered(weekdays));
}

class CircleMember {
  CircleMember({
    required this.id,
    required String name,
    required this._role,
    DateTime? joinedAt,
  }) : name = _validateName(name, 40, 'name'),
       joinedAt = joinedAt ?? DateTime.now() {
    if (id.isEmpty || id.length > 128) {
      throw ArgumentError.value(id, 'id', 'must be 1..128 characters');
    }
  }

  final String id;

  /// ثابت: لا إعادة تسمية في الواجهة، والتعديل الخارجي المباشر
  /// كان يتجاوز التحقق ويُسقط العضو عند أول قراءة من القرص.
  final String name;

  CircleRole _role;

  /// يتغير فقط عبر [Circle.setRole] الذي يحمي المشرف الوحيد.
  CircleRole get role => _role;

  final DateTime joinedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'role': role.name,
    'joinedAt': joinedAt.toIso8601String(),
  };

  static CircleMember? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final name = json['name'];
    final role = CircleRole.values.asNameMap()[json['role']];
    if (id is! String || name is! String || role == null) return null;
    try {
      return CircleMember(
        id: id,
        // اسم متجاوز للحد يُقصّ إنقاذًا للعضو وتسجيلاته.
        name: _truncate(name, 40),
        role: role,
        joinedAt: _parseTimestamp(json['joinedAt']),
      );
    } on ArgumentError {
      return null;
    }
  }
}

/// تسجيل إنجاز عضو في يوم واحد: آيات أنجزها من ورد ذلك اليوم.
/// القيمة مطلقة لليوم (لا تراكمية)؛ إعادة التسجيل تستبدلها.
class CircleCheckIn {
  CircleCheckIn({
    required this.memberId,
    required DateTime date,
    required this.ayahsDone,
  }) : date = circleDateOnly(date) {
    if (memberId.isEmpty || memberId.length > 128) {
      throw ArgumentError.value(
        memberId,
        'memberId',
        'must be 1..128 characters',
      );
    }
    if (ayahsDone < 0 || ayahsDone > 6236) {
      throw ArgumentError.value(ayahsDone, 'ayahsDone', 'must be 0..6236');
    }
    _requireRestorableDate(date, 'date');
  }

  final String memberId;
  final DateTime date;
  final int ayahsDone;

  Map<String, dynamic> toJson() => {
    'memberId': memberId,
    'date': _formatDate(date),
    'ayahsDone': ayahsDone,
  };

  static CircleCheckIn? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final memberId = json['memberId'];
    final date = _parseDate(json['date']);
    final done = _asInt(json['ayahsDone']);
    if (memberId is! String || date == null || done == null) return null;
    try {
      return CircleCheckIn(memberId: memberId, date: date, ayahsDone: done);
    } on ArgumentError {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is CircleCheckIn &&
      other.memberId == memberId &&
      other.date == date &&
      other.ayahsDone == ayahsDone;

  @override
  int get hashCode => Object.hash(memberId, date, ayahsDone);
}

/// تقدم جماعي في فترة: المنجز مقابل المستهدف لكل الأعضاء.
class CircleGroupProgress {
  const CircleGroupProgress({
    required this.doneAyahs,
    required this.targetAyahs,
    required this.recordedCheckIns,
    required this.expectedCheckIns,
    required this.completedCheckIns,
  });

  final int doneAyahs;

  /// أعضاء × آيات اليوم × أيام مجدولة في الفترة.
  final int targetAyahs;

  /// تسجيلات موجودة فعلًا في الفترة.
  final int recordedCheckIns;

  /// أعضاء × أيام مجدولة في الفترة.
  final int expectedCheckIns;

  /// تسجيلات بلغت مقدار الورد كاملًا أو تجاوزته.
  final int completedCheckIns;

  /// 0..1 (تُقصّ عند 1 حتى لو تجاوز الإنجاز المستهدف).
  double get fraction =>
      targetAyahs <= 0 ? 0 : (doneAyahs / targetAyahs).clamp(0, 1);
}

/// تقدم عضو واحد في فترة.
class CircleMemberProgress {
  const CircleMemberProgress({
    required this.member,
    required this.doneAyahs,
    required this.targetAyahs,
    required this.daysRecorded,
    required this.daysCompleted,
  });

  final CircleMember member;
  final int doneAyahs;
  final int targetAyahs;
  final int daysRecorded;

  /// أيام بلغ فيها مقدار الورد كاملًا أو تجاوزه.
  final int daysCompleted;

  double get fraction =>
      targetAyahs <= 0 ? 0 : (doneAyahs / targetAyahs).clamp(0, 1);
}

String _newId(Random random) {
  final bytes = [for (var i = 0; i < 12; i++) random.nextInt(256)];
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// معرّف جديد لا يصطدم بـ[taken]: الاصطدام (ولو نادرًا) كان يجعل
/// عضوين/حلقتين بمعرّف واحد فيختلط البحث والحذف والتقدم.
String _uniqueId(Random random, Set<String> taken) {
  for (var attempt = 0; attempt < 100; attempt++) {
    final id = _newId(random);
    if (!taken.contains(id)) return id;
  }
  throw StateError('could not generate a unique id');
}

/// حلقة واحدة: أعضاء وأدوار وجدول ورد وسجل إنجاز.
///
/// الثوابت مفروضة في البناء نفسه لا في القراءة فقط: عضو واحد على
/// الأقل ومشرف واحد على الأقل، معرّفات فريدة، تسجيل واحد لكل
/// عضو/يوم ولا تسجيلات لأعضاء غير موجودين، وسقوف الأعضاء
/// والتسجيلات. حلقة تخالفها كانت تُحفظ ثم تختفي بصمت عند أول
/// قراءة (decode يرفضها)، فالرفض هنا صريح وفوري.
class Circle {
  Circle({
    required this.id,
    required String name,
    String description = '',
    required this._schedule,
    List<CircleMember>? members,
    List<CircleCheckIn>? checkIns,
    DateTime? createdAt,
  }) : name = _validateName(name, 60, 'name'),
       description = _cleanCircleText(description),
       _members = _checkedMembers(members ?? const []),
       _checkIns = _checkedCheckIns(checkIns ?? const [], members ?? const []),
       createdAt = createdAt ?? DateTime.now() {
    if (id.isEmpty || id.length > 128) {
      throw ArgumentError.value(id, 'id', 'must be 1..128 characters');
    }
    if (this.description.length > 200) {
      throw ArgumentError.value(
        description,
        'description',
        'must be at most 200 characters',
      );
    }
  }

  static const maxMembers = 200;
  static const maxCheckIns = 20000;

  static List<CircleMember> _checkedMembers(List<CircleMember> members) {
    if (members.isEmpty || members.length > maxMembers) {
      throw ArgumentError.value(
        members.length,
        'members',
        'must be 1..$maxMembers members',
      );
    }
    final ids = <String>{};
    for (final member in members) {
      if (!ids.add(member.id)) {
        throw ArgumentError.value(member.id, 'members', 'duplicate member id');
      }
    }
    if (!members.any((m) => m.role == CircleRole.supervisor)) {
      throw ArgumentError.value(
        members,
        'members',
        'a circle needs at least one supervisor',
      );
    }
    // نسخة دفاعية: تعديل قائمة المتصل بعد البناء لا يمس الحلقة.
    return List.of(members);
  }

  static List<CircleCheckIn> _checkedCheckIns(
    List<CircleCheckIn> checkIns,
    List<CircleMember> members,
  ) {
    if (checkIns.length > maxCheckIns) {
      throw ArgumentError.value(
        checkIns.length,
        'checkIns',
        'must be at most $maxCheckIns',
      );
    }
    final memberIds = {for (final m in members) m.id};
    final seen = <String>{};
    for (final entry in checkIns) {
      if (!memberIds.contains(entry.memberId)) {
        throw ArgumentError.value(
          entry.memberId,
          'checkIns',
          'check-in for unknown member',
        );
      }
      if (!seen.add('${entry.memberId}|${_formatDate(entry.date)}')) {
        throw ArgumentError.value(
          entry.memberId,
          'checkIns',
          'duplicate check-in for member/day',
        );
      }
    }
    return List.of(checkIns);
  }

  final String id;
  final String name;
  final String description;
  CircleWirdSchedule _schedule;
  final List<CircleMember> _members;
  final List<CircleCheckIn> _checkIns;
  final DateTime createdAt;

  CircleWirdSchedule get schedule => _schedule;

  /// تعديل الجدول من الواجهة؛ النوع نفسه مُتحقق منه عند بنائه.
  void updateSchedule(CircleWirdSchedule schedule) => _schedule = schedule;

  /// عرض غير قابل للتعديل: الإضافة/الحذف عبر دوال الحلقة فقط
  /// حتى لا تُتجاوز السقوف وحماية المشرف الوحيد.
  List<CircleMember> get members => UnmodifiableListView(_members);
  List<CircleCheckIn> get checkIns => UnmodifiableListView(_checkIns);

  List<CircleMember> get supervisors =>
      members.where((m) => m.role == CircleRole.supervisor).toList();

  CircleMember? memberById(String memberId) {
    for (final m in members) {
      if (m.id == memberId) return m;
    }
    return null;
  }

  /// يضيف عضوًا. الأسماء المكررة مسموحة عمدًا (طالبان بنفس
  /// الاسم واقع)، والتمييز بالمعرّف الفريد لا بالاسم.
  CircleMember addMember({
    required String name,
    CircleRole role = CircleRole.member,
    Random? random,
  }) {
    if (_members.length >= maxMembers) {
      throw StateError('circle is full ($maxMembers members)');
    }
    final member = CircleMember(
      id: _uniqueId(random ?? Random.secure(), {
        for (final m in _members) m.id,
      }),
      name: name,
      role: role,
    );
    _members.add(member);
    return member;
  }

  /// يغيّر دور عضو. يرجع false إن لم يوجد، أو إن كان المشرف الوحيد
  /// وسيؤدي التغيير لترك الحلقة بلا مشرف.
  bool setRole(String memberId, CircleRole role) {
    final member = memberById(memberId);
    if (member == null) return false;
    if (member.role == CircleRole.supervisor &&
        role != CircleRole.supervisor &&
        supervisors.length <= 1) {
      return false;
    }
    member._role = role;
    return true;
  }

  /// يحذف عضوًا وتسجيلاته. يرجع false إن لم يوجد، أو إن كان
  /// المشرف الوحيد (احذف الحلقة كلها بدلًا من ذلك).
  bool removeMember(String memberId) {
    final member = memberById(memberId);
    if (member == null) return false;
    if (member.role == CircleRole.supervisor && supervisors.length <= 1) {
      return false;
    }
    _members.remove(member);
    _checkIns.removeWhere((c) => c.memberId == memberId);
    return true;
  }

  CircleCheckIn? checkInFor(String memberId, DateTime date) {
    final day = circleDateOnly(date);
    for (final c in checkIns) {
      if (c.memberId == memberId && c.date == day) return c;
    }
    return null;
  }

  /// يسجّل إنجاز عضو في يوم (قيمة مطلقة تستبدل تسجيل اليوم نفسه).
  /// يرجع false إن كان العضو غير موجود، أو بلغ سجل الحلقة سقفه
  /// ([maxCheckIns]، نفس سقف القراءة حتى لا يُحفظ ما يُقصّ لاحقًا)
  /// والتسجيل جديد لا استبدال ليوم مسجل.
  bool recordCheckIn({
    required String memberId,
    required DateTime date,
    required int ayahsDone,
  }) {
    if (memberById(memberId) == null) return false;
    // تاريخ خارج حدود الاستعادة (ساعة جهاز شاذة): رفض صريح
    // false تعرضه الواجهة تنبيهًا، لا استثناء غير ملتقط ولا
    // حفظ يختفي عند إعادة الفتح. مقدار الآيات الشاذ يبقى
    // ArgumentError كما كان (خطأ برمجي لا حالة جهاز).
    if (date.year < 1900 || date.year > 2100) return false;
    final entry = CircleCheckIn(
      memberId: memberId,
      date: date,
      ayahsDone: ayahsDone,
    );
    if (checkInFor(memberId, entry.date) == null &&
        _checkIns.length >= maxCheckIns) {
      return false;
    }
    _checkIns.removeWhere(
      (c) => c.memberId == memberId && c.date == entry.date,
    );
    _checkIns.add(entry);
    return true;
  }

  /// «أنجز الورد كاملًا» ليوم معين.
  bool completeWird(String memberId, DateTime date) => recordCheckIn(
    memberId: memberId,
    date: date,
    ayahsDone: schedule.ayahsPerDay,
  );

  bool removeCheckIn(String memberId, DateTime date) {
    final day = circleDateOnly(date);
    final before = _checkIns.length;
    _checkIns.removeWhere((c) => c.memberId == memberId && c.date == day);
    return _checkIns.length != before;
  }

  /// تقدم الحلقة كلها في [from]..[to] شاملًا الطرفين. التسجيلات
  /// في أيام غير مجدولة تُحسب في المنجز (إنجاز إضافي) لكنها لا
  /// ترفع المستهدف.
  CircleGroupProgress groupProgress(DateTime from, DateTime to) {
    final start = circleDateOnly(from);
    final end = circleDateOnly(to);
    final scheduled = schedule.scheduledDaysBetween(start, end);
    var done = 0;
    var recorded = 0;
    var completed = 0;
    for (final c in checkIns) {
      if (c.date.isBefore(start) || c.date.isAfter(end)) continue;
      // Before the schedule starts there is no target, so a stray
      // pre-start record must not inflate progress either.
      if (c.date.isBefore(schedule.startDate)) continue;
      done += c.ayahsDone;
      recorded++;
      // إتمام يوم غير مجدول زيادة آياتها محسوبة أعلاه، لكنه ليس
      // من «التسجيلات المتوقعة» فلا يتجاوز completed متوقعَه
      // (كان يظهر «أتمّ الورد ١ من ٠ تسجيلًا متوقعًا»).
      if (c.ayahsDone >= schedule.ayahsPerDay &&
          schedule.isScheduledOn(c.date)) {
        completed++;
      }
    }
    return CircleGroupProgress(
      doneAyahs: done,
      targetAyahs: members.length * schedule.ayahsPerDay * scheduled,
      recordedCheckIns: recorded,
      expectedCheckIns: members.length * scheduled,
      completedCheckIns: completed,
    );
  }

  CircleGroupProgress progressOn(DateTime date) => groupProgress(date, date);

  /// تقدم كل عضو في [from]..[to] بترتيب الأسماء فقط: لا ترتيب
  /// بالإنجاز ولا لوحة صدارة، حتى لا يتحول الورد الجماعي إلى
  /// مقارنة محرجة بين الأعضاء.
  List<CircleMemberProgress> memberProgress(DateTime from, DateTime to) {
    final start = circleDateOnly(from);
    final end = circleDateOnly(to);
    final scheduled = schedule.scheduledDaysBetween(start, end);
    final result = <CircleMemberProgress>[];
    for (final member in members) {
      var done = 0;
      var recorded = 0;
      var completed = 0;
      for (final c in checkIns) {
        if (c.memberId != member.id) continue;
        if (c.date.isBefore(start) || c.date.isAfter(end)) continue;
        if (c.date.isBefore(schedule.startDate)) continue;
        done += c.ayahsDone;
        recorded++;
        if (c.ayahsDone >= schedule.ayahsPerDay) completed++;
      }
      result.add(
        CircleMemberProgress(
          member: member,
          doneAyahs: done,
          targetAyahs: schedule.ayahsPerDay * scheduled,
          daysRecorded: recorded,
          daysCompleted: completed,
        ),
      );
    }
    // أسماء مكررة: كسر التعادل بتاريخ الانضمام ثم المعرّف حتى
    // لا يتبدل موضع العضو بين قراءة وأخرى.
    result.sort((a, b) {
      final byName = a.member.name.compareTo(b.member.name);
      if (byName != 0) return byName;
      final byJoined = a.member.joinedAt.compareTo(b.member.joinedAt);
      return byJoined != 0 ? byJoined : a.member.id.compareTo(b.member.id);
    });
    return result;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'schedule': schedule.toJson(),
    'members': [for (final m in members) m.toJson()],
    'checkIns': [for (final c in checkIns) c.toJson()],
    'createdAt': createdAt.toIso8601String(),
  };

  /// تحليل متسامح للحفظ المحلي: العناصر التالفة تُتخطى، والحلقة
  /// بلا أعضاء أو بلا مشرف تُرفض كلها (لا معنى لها).
  static Circle? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final name = json['name'];
    final schedule = CircleWirdSchedule.fromJson(json['schedule']);
    final rawMembers = json['members'];
    final rawCheckIns = json['checkIns'];
    if (id is! String ||
        name is! String ||
        schedule == null ||
        rawMembers is! List ||
        rawCheckIns is! List) {
      return null;
    }
    // المسح يتجاوز العناصر التالفة/المكررة ولا يقف عند أول
    // maxMembers عنصرًا خامًا: مشرف صالح بعد مئتي عنصر تالف
    // كان يُسقط الحلقة كلها. السقف على المقبول لا على الممسوح
    // (مع حد مسح واسع ضد قوائم متضخمة).
    final validMembers = <CircleMember>[];
    final seenIds = <String>{};
    for (final raw in rawMembers.take(10000)) {
      final member = CircleMember.fromJson(raw);
      if (member != null && seenIds.add(member.id)) validMembers.add(member);
    }
    if (validMembers.isEmpty ||
        !validMembers.any((m) => m.role == CircleRole.supervisor)) {
      return null;
    }
    var members = validMembers;
    if (validMembers.length > maxMembers) {
      members = validMembers.take(maxMembers).toList();
      if (!members.any((m) => m.role == CircleRole.supervisor)) {
        // المشرف الوحيد بعد السقف يدخل مكان آخر عضو مقبول.
        members[maxMembers - 1] = validMembers.firstWhere(
          (m) => m.role == CircleRole.supervisor,
        );
      }
    }
    final memberIds = {for (final m in members) m.id};
    final checkIns = <CircleCheckIn>[];
    final seenCheckIns = <String>{};
    for (final raw in rawCheckIns.take(100000)) {
      if (checkIns.length >= maxCheckIns) break;
      final entry = CircleCheckIn.fromJson(raw);
      if (entry == null || !memberIds.contains(entry.memberId)) continue;
      if (!seenCheckIns.add('${entry.memberId}|${_formatDate(entry.date)}')) {
        continue;
      }
      checkIns.add(entry);
    }
    try {
      return Circle(
        id: id,
        // اسم/وصف متجاوز للحد يُقصّ إنقاذًا للحلقة وتقدمها.
        name: _truncate(name, 60),
        description: json['description'] is String
            ? _truncate(json['description'] as String, 200)
            : '',
        schedule: schedule,
        members: members,
        checkIns: checkIns,
        createdAt: _parseTimestamp(json['createdAt']),
      );
    } on ArgumentError {
      return null;
    }
  }
}

/// كل الحلقات المحلية + إنشاء/حذف.
class CirclesState {
  CirclesState({List<Circle>? circles})
    : _circles = _checkedCircles(circles ?? const []);

  static const maxCircles = 50;

  static List<Circle> _checkedCircles(List<Circle> circles) {
    if (circles.length > maxCircles) {
      throw ArgumentError.value(
        circles.length,
        'circles',
        'must be at most $maxCircles',
      );
    }
    final ids = <String>{};
    for (final circle in circles) {
      if (!ids.add(circle.id)) {
        throw ArgumentError.value(circle.id, 'circles', 'duplicate circle id');
      }
    }
    return List.of(circles);
  }

  final List<Circle> _circles;

  /// عرض غير قابل للتعديل: الإنشاء/الحذف عبر دوال الحالة فقط.
  List<Circle> get circles => UnmodifiableListView(_circles);

  Circle? byId(String id) {
    for (final c in _circles) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// ينشئ حلقة ومشرفها الأول في خطوة واحدة.
  Circle createCircle({
    required String name,
    String description = '',
    required String supervisorName,
    required CircleWirdSchedule schedule,
    Random? random,
  }) {
    if (_circles.length >= maxCircles) {
      throw StateError('too many circles ($maxCircles)');
    }
    final rng = random ?? Random.secure();
    final circleId = _uniqueId(rng, {for (final c in _circles) c.id});
    final circle = Circle(
      id: circleId,
      name: name,
      description: description,
      schedule: schedule,
      members: [
        CircleMember(
          id: _uniqueId(rng, {circleId}),
          name: supervisorName,
          role: CircleRole.supervisor,
        ),
      ],
    );
    _circles.add(circle);
    return circle;
  }

  bool removeCircle(String id) {
    final before = _circles.length;
    _circles.removeWhere((c) => c.id == id);
    return _circles.length != before;
  }

  Map<String, dynamic> toJson() => {
    'v': 1,
    'circles': [for (final c in _circles) c.toJson()],
  };

  String encode() => jsonEncode(toJson());

  /// فك متسامح: بيانات محلية تالفة ترجع حالة فارغة ولا تمنع
  /// فتح التطبيق (نفس سياسة LocalState.decode وFamilyState.decode).
  static CirclesState decode(String? raw) {
    if (raw == null || raw.isEmpty) return CirclesState();
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic> || json['v'] != 1) {
        return CirclesState();
      }
      final rawCircles = json['circles'];
      if (rawCircles is! List) return CirclesState();
      final circles = <Circle>[];
      final seenIds = <String>{};
      // كالأعضاء: السقف على المقبول، فحلقة صالحة بعد خمسين
      // تالفة/مكررة لا تضيع (مع حد مسح واسع).
      for (final entry in rawCircles.take(10000)) {
        if (circles.length >= maxCircles) break;
        final circle = Circle.fromJson(entry);
        if (circle != null && seenIds.add(circle.id)) circles.add(circle);
      }
      return CirclesState(circles: circles);
    } catch (_) {
      return CirclesState();
    }
  }
}

abstract interface class CirclesStore {
  Future<CirclesState> load();
  Future<void> save(CirclesState state);
}

/// حفظ محلي JSON على الجهاز فقط، بلا حساب وبلا خادم.
class SharedPrefsCirclesStore implements CirclesStore {
  static const _key = 'isghaa.circles.v1';

  @override
  Future<CirclesState> load() async {
    final prefs = await SharedPreferences.getInstance();
    return CirclesState.decode(safePrefsString(prefs, _key));
  }

  @override
  Future<void> save(CirclesState state) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key, state.encode())) {
      throw StateError('circles save failed');
    }
  }
}

/// مخزن في الذاكرة للاختبارات والمعاينة.
class MemoryCirclesStore implements CirclesStore {
  MemoryCirclesStore([CirclesState? initial])
    : _state = initial ?? CirclesState();

  CirclesState _state;
  int saveCount = 0;

  @override
  Future<CirclesState> load() async => CirclesState.decode(_state.encode());

  @override
  Future<void> save(CirclesState state) async {
    saveCount++;
    _state = CirclesState.decode(state.encode());
  }
}
