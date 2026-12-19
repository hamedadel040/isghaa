// حلقات الحفظ الجماعية في «إصغاء» — محلية بالكامل، بلا خادم.
//
// نطاق صادق: الحلقة سجلٌّ على هذا الجهاز فقط (JSON محلي خلف
// [CirclesStore]، بنفس نمط FamilyStore في family.dart). لا حسابات،
// لا دعوات، لا مزامنة بين الأجهزة: المشرف يُدخل الأعضاء ويسجّل
// إنجاز كل عضو يدويًا على الجهاز نفسه. عند توفر حسابات/مزامنة
// لاحقًا تُرحَّل هذه البيانات كما هي لأن النموذج لا يفترض خادمًا.
//
// لا محتوى ديني هنا: أسماء وأرقام ورد فقط يدخلها المستخدم.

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

DateTime? _parseDate(Object? raw) {
  if (raw is! String) return null;
  final parts = raw.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;
  final date = DateTime.utc(year, month, day);
  // DateTime يفيض بصمت (شهر ١٣ يصبح يناير التالي)؛ نرفض غير الصحيح.
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

String _validateName(String name, int maxLength, String field) {
  final trimmed = name.trim();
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
  int scheduledDaysBetween(DateTime from, DateTime to) {
    var cursor = circleDateOnly(from);
    final end = circleDateOnly(to);
    var count = 0;
    while (!cursor.isAfter(end)) {
      if (isScheduledOn(cursor)) count++;
      cursor = cursor.add(const Duration(days: 1));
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
    final ayahs = json['ayahsPerDay'];
    final rawDays = json['weekdays'];
    final start = _parseDate(json['startDate']);
    if (ayahs is! int ||
        rawDays is! List ||
        rawDays.length > 7 ||
        start == null) {
      return null;
    }
    final days = <int>{};
    for (final d in rawDays) {
      if (d is! int) return null;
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
    required this.role,
    DateTime? joinedAt,
  }) : name = _validateName(name, 40, 'name'),
       joinedAt = joinedAt ?? DateTime.now() {
    if (id.isEmpty || id.length > 128) {
      throw ArgumentError.value(id, 'id', 'must be 1..128 characters');
    }
  }

  final String id;
  String name;
  CircleRole role;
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
        name: name,
        role: role,
        joinedAt: DateTime.tryParse('${json['joinedAt']}'),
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
    final done = json['ayahsDone'];
    if (memberId is! String || date == null || done is! int) return null;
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

/// حلقة واحدة: أعضاء وأدوار وجدول ورد وسجل إنجاز.
class Circle {
  Circle({
    required this.id,
    required String name,
    String description = '',
    required this.schedule,
    List<CircleMember>? members,
    List<CircleCheckIn>? checkIns,
    DateTime? createdAt,
  }) : name = _validateName(name, 60, 'name'),
       description = description.trim(),
       members = members ?? [],
       checkIns = checkIns ?? [],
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

  final String id;
  String name;
  String description;
  CircleWirdSchedule schedule;
  final List<CircleMember> members;
  final List<CircleCheckIn> checkIns;
  final DateTime createdAt;

  List<CircleMember> get supervisors =>
      members.where((m) => m.role == CircleRole.supervisor).toList();

  CircleMember? memberById(String memberId) {
    for (final m in members) {
      if (m.id == memberId) return m;
    }
    return null;
  }

  CircleMember addMember({
    required String name,
    CircleRole role = CircleRole.member,
    Random? random,
  }) {
    if (members.length >= maxMembers) {
      throw StateError('circle is full ($maxMembers members)');
    }
    final member = CircleMember(
      id: _newId(random ?? Random.secure()),
      name: name,
      role: role,
    );
    members.add(member);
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
    member.role = role;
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
    members.remove(member);
    checkIns.removeWhere((c) => c.memberId == memberId);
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
  /// يرجع false إن كان العضو غير موجود.
  bool recordCheckIn({
    required String memberId,
    required DateTime date,
    required int ayahsDone,
  }) {
    if (memberById(memberId) == null) return false;
    final entry = CircleCheckIn(
      memberId: memberId,
      date: date,
      ayahsDone: ayahsDone,
    );
    checkIns.removeWhere((c) => c.memberId == memberId && c.date == entry.date);
    checkIns.add(entry);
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
    final before = checkIns.length;
    checkIns.removeWhere((c) => c.memberId == memberId && c.date == day);
    return checkIns.length != before;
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
      if (c.ayahsDone >= schedule.ayahsPerDay) completed++;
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

  /// تقدم كل عضو في [from]..[to]، مرتّبًا بالأكثر إنجازًا أولًا
  /// (لوحة الحلقة).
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
    result.sort((a, b) {
      final byDone = b.doneAyahs.compareTo(a.doneAyahs);
      return byDone != 0 ? byDone : a.member.name.compareTo(b.member.name);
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
    final members = <CircleMember>[];
    final seenIds = <String>{};
    for (final raw in rawMembers.take(maxMembers)) {
      final member = CircleMember.fromJson(raw);
      if (member != null && seenIds.add(member.id)) members.add(member);
    }
    if (members.isEmpty ||
        !members.any((m) => m.role == CircleRole.supervisor)) {
      return null;
    }
    final checkIns = <CircleCheckIn>[];
    final seenCheckIns = <String>{};
    for (final raw in rawCheckIns.take(20000)) {
      final entry = CircleCheckIn.fromJson(raw);
      if (entry == null || !seenIds.contains(entry.memberId)) continue;
      if (!seenCheckIns.add('${entry.memberId}|${_formatDate(entry.date)}')) {
        continue;
      }
      checkIns.add(entry);
    }
    try {
      return Circle(
        id: id,
        name: name,
        description: json['description'] is String
            ? json['description'] as String
            : '',
        schedule: schedule,
        members: members,
        checkIns: checkIns,
        createdAt: DateTime.tryParse('${json['createdAt']}'),
      );
    } on ArgumentError {
      return null;
    }
  }
}

/// كل الحلقات المحلية + إنشاء/حذف.
class CirclesState {
  CirclesState({List<Circle>? circles}) : circles = circles ?? [];

  static const maxCircles = 50;

  final List<Circle> circles;

  Circle? byId(String id) {
    for (final c in circles) {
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
    if (circles.length >= maxCircles) {
      throw StateError('too many circles ($maxCircles)');
    }
    final rng = random ?? Random.secure();
    final circle = Circle(
      id: _newId(rng),
      name: name,
      description: description,
      schedule: schedule,
      members: [
        CircleMember(
          id: _newId(rng),
          name: supervisorName,
          role: CircleRole.supervisor,
        ),
      ],
    );
    circles.add(circle);
    return circle;
  }

  bool removeCircle(String id) {
    final before = circles.length;
    circles.removeWhere((c) => c.id == id);
    return circles.length != before;
  }

  Map<String, dynamic> toJson() => {
    'v': 1,
    'circles': [for (final c in circles) c.toJson()],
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
      for (final entry in rawCircles.take(maxCircles)) {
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
    await prefs.setString(_key, state.encode());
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
