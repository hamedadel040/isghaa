/// تذكيرات ذكية محلية هادئة للمراجعة والورد في تطبيق «إصغاء».
///
/// منطق نقي بالكامل (بلا منصة ولا تخزين): يقرر *هل* يستحق اليوم
/// تذكيرًا و*متى* يُسلَّم، و`notifications.dart` يحوّل القرار إلى
/// إشعارات مجدولة بمعرفات ثابتة ويدير الحفظ والجدولة الفعلية.
///
/// الحدود الصارمة (لا يمكن تجاوزها من الإعدادات):
/// - مراجعة: فقط عند استحقاق فعلي — نطاق محفوظ بلغ موعد استحقاقه
///   المتباعد (`HifzChunk.dueOn <= اليوم`) ولم يُراجَع في ذلك اليوم.
///   حصة المنزل الدورية أو السبقي وحدهما لا يولّدان تذكيرًا، فمن
///   يراجع بانتظام لا تصله هذه التذكيرات أصلًا.
/// - ورد: فقط عند تأخر فعلي (`WirdPlan.daysBehindOn > 0`؛ ورد اليوم
///   نفسه ليس تأخرًا)، ويُكتم إن كان تذكير الورد اليومي المعتاد
///   مفعّلًا حتى لا يصل تذكيران عن السبب نفسه في اليوم نفسه.
/// - سقف يومي صارم: [SmartReminderSettings.maxPerDay] تذكيران ذكيان
///   في يوم التسليم الواحد كحد أقصى، بما فيهما ما أُطلق فعلًا ذلك
///   اليوم (يُحسب من [SmartReminderLedger])، ولا يوجد إعداد لرفعه.
/// - ساعات هدوء ليلية (افتراضيًا ٢٢:٠٠–٠٧:٠٠): لا تسليم داخلها؛
///   التذكير الذي يقع وقته فيها يُرحَّل إلى نهاية الهدوء بدل إلغائه،
///   فيصل صباحًا. تساوي البداية والنهاية يعني تعطيل الهدوء صراحة.
/// - لا تكرار لنفس السبب: سبب واحد (نوع + تاريخ الاستحقاق/التأخر)
///   يُذكَّر مرة واحدة؛ السجلّ يمنع إعادة تذكير سبب أُطلق فعلًا ولو
///   غيّر المستخدم وقت التذكير بعد إطلاقه، والترحيل من الهدوء لا
///   يضاعف تذكير النوع نفسه في يوم التسليم الواحد.
/// - إيقاف كلي ولكل نوع على حدة، والكل مطفأ افتراضيًا حتى يفعّله
///   المستخدم بنفسه (مثل تذكير الورد اليومي القائم).
/// - أفق قصير: تُقيَّم الأسباب لليوم واليومين التاليين فقط
///   ([SmartReminderSettings.horizonDays]) من حالة الخطة الحالية؛
///   إعادة الجدولة عند فتح التطبيق وعند كل تغيير في الخطة تلغي أي
///   تذكير زال سببه (أُنجز الورد/رُوجع النطاق) قبل إطلاقه.
/// - لا تعويض متأخر في اليوم نفسه: إن فات وقت التذكير اليوم قبل
///   أول جدولة (المستخدم داخل التطبيق أصلًا) يُنتظر الغد إن بقي
///   السبب، بدل إشعار فوري مزعج.
/// - النصوص هادئة بلا لوم: لا «تأخرت» ولا «فاتك» ولا عدّ أيام
///   التأخر؛ تذكير المراجعة يذكر عدد النطاقات الجاهزة فقط لأنه
///   معلومة عملية محايدة.
library;

import 'dart:convert';

import 'hifz_plan.dart';
import 'wird.dart';

/// نوع التذكير الذكي.
enum SmartReminderKind { review, wirdBehind }

/// إعدادات التذكيرات الذكية كما يختارها المستخدم، ضمن حدود صارمة
/// ثابتة في الكود ([maxPerDay] و[horizonDays] ليست إعدادات).
class SmartReminderSettings {
  SmartReminderSettings({
    this.enabled = false,
    this.reviewEnabled = true,
    this.wirdBehindEnabled = true,
    this.hour = 17,
    this.minute = 0,
    this.quietStartMinuteOfDay = 22 * 60,
    this.quietEndMinuteOfDay = 7 * 60,
  }) {
    if (hour < 0 || hour > 23) {
      throw ArgumentError.value(hour, 'hour', 'يجب أن يكون 0..23');
    }
    if (minute < 0 || minute > 59) {
      throw ArgumentError.value(minute, 'minute', 'يجب أن يكون 0..59');
    }
    for (final (value, name) in [
      (quietStartMinuteOfDay, 'quietStartMinuteOfDay'),
      (quietEndMinuteOfDay, 'quietEndMinuteOfDay'),
    ]) {
      if (value < 0 || value > 1439) {
        throw ArgumentError.value(value, name, 'يجب أن يكون 0..1439');
      }
    }
  }

  /// سقف صارم: تذكيران ذكيان كحد أقصى في يوم التسليم الواحد،
  /// بما فيهما ما أُطلق فعلًا ذلك اليوم. لا إعداد لرفعه.
  static const int maxPerDay = 2;

  /// تُقيَّم الأسباب لهذا العدد من الأيام بدءًا من اليوم، من حالة
  /// الخطة الحالية فقط؛ ما بعده يُقيَّم عند إعادة جدولة لاحقة.
  static const int horizonDays = 3;

  /// المفتاح الكلي؛ مطفأ افتراضيًا حتى يفعّله المستخدم.
  final bool enabled;

  /// تذكير المراجعة المستحقة (يعمل فقط مع [enabled]).
  final bool reviewEnabled;

  /// تذكير الورد عند التأخر الفعلي (يعمل فقط مع [enabled]).
  final bool wirdBehindEnabled;

  /// وقت التذكير اليومي المختار بتوقيت الحائط المحلي، قبل ترحيل
  /// ساعات الهدوء.
  final int hour;
  final int minute;

  /// بداية/نهاية ساعات الهدوء كدقائق من منتصف الليل (0..1439).
  /// قد تعبر البدايةُ منتصفَ الليل (٢٢:٠٠–٠٧:٠٠) أو لا تعبره
  /// (١٣:٠٠–١٥:٠٠)؛ تساويهما يعطّل الهدوء.
  final int quietStartMinuteOfDay;
  final int quietEndMinuteOfDay;

  bool get quietEnabled => quietStartMinuteOfDay != quietEndMinuteOfDay;

  bool isKindEnabled(SmartReminderKind kind) =>
      enabled &&
      switch (kind) {
        SmartReminderKind.review => reviewEnabled,
        SmartReminderKind.wirdBehind => wirdBehindEnabled,
      };

  /// هل أي نوع سيعمل فعلًا؟ (لطلب إذن الإشعارات عند التفعيل).
  bool get anyKindEnabled => enabled && (reviewEnabled || wirdBehindEnabled);

  SmartReminderSettings copyWith({
    bool? enabled,
    bool? reviewEnabled,
    bool? wirdBehindEnabled,
    int? hour,
    int? minute,
    int? quietStartMinuteOfDay,
    int? quietEndMinuteOfDay,
  }) => SmartReminderSettings(
    enabled: enabled ?? this.enabled,
    reviewEnabled: reviewEnabled ?? this.reviewEnabled,
    wirdBehindEnabled: wirdBehindEnabled ?? this.wirdBehindEnabled,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    quietStartMinuteOfDay: quietStartMinuteOfDay ?? this.quietStartMinuteOfDay,
    quietEndMinuteOfDay: quietEndMinuteOfDay ?? this.quietEndMinuteOfDay,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'reviewEnabled': reviewEnabled,
    'wirdBehindEnabled': wirdBehindEnabled,
    'hour': hour,
    'minute': minute,
    'quietStart': quietStartMinuteOfDay,
    'quietEnd': quietEndMinuteOfDay,
  };

  /// قراءة متسامحة: قيمة تالفة أو خارج النطاق ترجع لافتراضيها،
  /// فلا تعيق بيانات قديمة (بلا قسم ذكي أصلًا) فتح التطبيق.
  static SmartReminderSettings fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return SmartReminderSettings();
    int intIn(Object? value, int fallback, int min, int max) =>
        value is int && value >= min && value <= max ? value : fallback;
    return SmartReminderSettings(
      enabled: json['enabled'] == true,
      // النوعان مفعّلان افتراضيًا تحت المفتاح الكلي؛ الإطفاء الصريح
      // وحده يطفيهما، فغياب الحقل لا يغيّر سلوك من فعّل الكلي.
      reviewEnabled: json['reviewEnabled'] != false,
      wirdBehindEnabled: json['wirdBehindEnabled'] != false,
      hour: intIn(json['hour'], 17, 0, 23),
      minute: intIn(json['minute'], 0, 0, 59),
      quietStartMinuteOfDay: intIn(json['quietStart'], 22 * 60, 0, 1439),
      quietEndMinuteOfDay: intIn(json['quietEnd'], 7 * 60, 0, 1439),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SmartReminderSettings &&
      other.enabled == enabled &&
      other.reviewEnabled == reviewEnabled &&
      other.wirdBehindEnabled == wirdBehindEnabled &&
      other.hour == hour &&
      other.minute == minute &&
      other.quietStartMinuteOfDay == quietStartMinuteOfDay &&
      other.quietEndMinuteOfDay == quietEndMinuteOfDay;

  @override
  int get hashCode => Object.hash(
    enabled,
    reviewEnabled,
    wirdBehindEnabled,
    hour,
    minute,
    quietStartMinuteOfDay,
    quietEndMinuteOfDay,
  );
}

/// قرار تذكير واحد: سبب فعلي في تاريخه، ووقت تسليم خارج الهدوء.
class SmartReminderCandidate {
  const SmartReminderCandidate({
    required this.kind,
    required this.reasonDate,
    required this.deliverAt,
    required this.count,
  });

  final SmartReminderKind kind;

  /// تاريخ الاستحقاق/التأخر الذي ولّد التذكير (تاريخ فقط). قد يسبق
  /// يوم التسليم إن رحّلته ساعات الهدوء إلى الصباح التالي.
  final DateTime reasonDate;

  /// وقت التسليم بتوقيت الحائط المحلي، خارج ساعات الهدوء دائمًا.
  final DateTime deliverAt;

  /// للمراجعة: عدد النطاقات المستحقة. للورد: أيام التأخر (للعلم
  /// الداخلي فقط؛ لا تظهر في نص الإشعار حتى لا تبدو لومًا).
  final int count;

  /// مفتاح السبب لمنع التكرار: نوع + تاريخ السبب.
  String get reasonKey =>
      '${kind.name}:${reasonDate.year.toString().padLeft(4, '0')}-'
      '${reasonDate.month.toString().padLeft(2, '0')}-'
      '${reasonDate.day.toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      other is SmartReminderCandidate &&
      other.kind == kind &&
      other.reasonDate == reasonDate &&
      other.deliverAt == deliverAt &&
      other.count == count;

  @override
  int get hashCode => Object.hash(kind, reasonDate, deliverAt, count);

  @override
  String toString() => 'SmartReminderCandidate($reasonKey -> $deliverAt)';
}

/// سجلّ التذكيرات الذكية المجدولة/المطلقة: مفتاح سبب ← وقت التسليم
/// المجدول. يمنع تكرار سبب أُطلق فعلًا ويحسبه ضمن سقف يومه، بينما
/// سبب مجدول مستقبلًا يمكن نقله بتغيير الوقت قبل إطلاقه (إعادة
/// الجدولة تلغي القديم أصلًا). الحفظ الفعلي في `notifications.dart`.
class SmartReminderLedger {
  SmartReminderLedger([Map<String, DateTime> entries = const {}])
    : entries = Map.unmodifiable(entries);

  static final SmartReminderLedger empty = SmartReminderLedger();

  final Map<String, DateTime> entries;

  /// أسباب أُطلق تذكيرها فعلًا بحلول [now] (وقت تسليمها المجدول
  /// مرّ؛ لا سبيل لمعرفة إن رآها المستخدم، فنفترض الإطلاق احتياطًا
  /// ضد الإزعاج).
  Set<String> firedReasonKeys(DateTime now) => {
    for (final entry in entries.entries)
      if (!entry.value.isAfter(now)) entry.key,
  };

  /// كم تذكيرًا ذكيًا أُطلق فعلًا في يوم [date] (يُحسب ضمن السقف).
  int firedCountOn(DateTime date, DateTime now) => entries.values
      .where(
        (at) =>
            !at.isAfter(now) &&
            at.year == date.year &&
            at.month == date.month &&
            at.day == date.day,
      )
      .length;

  /// سجلّ جديد يضمّ [candidates] المجدولة الآن (يستبدل وقت السبب
  /// نفسه إن نُقل قبل إطلاقه).
  SmartReminderLedger withScheduled(
    Iterable<SmartReminderCandidate> candidates,
  ) => SmartReminderLedger({
    ...entries,
    for (final candidate in candidates)
      candidate.reasonKey: candidate.deliverAt,
  });

  /// حذف ما هو أقدم من أسبوعين قبل [now]: لا حاجة له لمنع التكرار
  /// (أسبابه مضت) ويبقى السجلّ صغيرًا.
  SmartReminderLedger prune(DateTime now) {
    final cutoff = DateTime(now.year, now.month, now.day - 14);
    return SmartReminderLedger({
      for (final entry in entries.entries)
        if (!entry.value.isBefore(cutoff)) entry.key: entry.value,
    });
  }

  String encode() => jsonEncode({
    'v': 1,
    'entries': {
      for (final entry in entries.entries)
        entry.key: entry.value.toIso8601String(),
    },
  });

  /// قراءة متسامحة: بيانات تالفة تعني سجلًّا فارغًا (أسوأ أثره
  /// تذكير مكرر مرة، لا انهيار).
  static SmartReminderLedger decode(String? raw) {
    if (raw == null || raw.isEmpty) return empty;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return empty;
      // إصدار مستقبلي معلن لا يُقرأ كأنه الحالي، كبقية المخازن
      // الصارمة؛ غياب الحقل وحده يُتسامح معه لبيانات أقدم.
      if (json.containsKey('v') && json['v'] != 1) return empty;
      final rawEntries = json['entries'];
      if (rawEntries is! Map<String, dynamic>) return empty;
      // مفاتيح أسباب بصيغة معروفة فقط وعدد محصور: سجلّ مصنع
      // متضخم لا يبقى في الذاكرة ولا يعطّل حساب السقف اليومي.
      final reasonPattern = RegExp(
        r'^(review|wirdBehind):(\d{4})-(\d{2})-(\d{2})$',
      );
      final entries = <String, DateTime>{};
      var scanned = 0;
      for (final entry in rawEntries.entries) {
        if (++scanned > 4000 || entries.length >= 1000) break;
        final match = reasonPattern.firstMatch(entry.key);
        if (match == null) continue;
        // تاريخ سبب مستحيل (2026-02-31) لا يطابق سببًا حقيقيًا
        // أبدًا، لكن قيمته كانت تُحسب ضمن سقف يوم تسليمها
        // فتكتم تذكيرًا مشروعًا؛ يُسقط وحده.
        final year = int.parse(match.group(2)!);
        final month = int.parse(match.group(3)!);
        final day = int.parse(match.group(4)!);
        final probe = DateTime.utc(year, month, day);
        if (probe.year != year || probe.month != month || probe.day != day) {
          continue;
        }
        final value = entry.value;
        if (value is! String || value.length > 64) continue;
        // وقت تسليم مستحيل (2026-02-31T10:00) كان tryParse
        // يطبّعه ليوم آخر فيُحسب ضمن سقف يوم لم يُسلَّم فيه
        // ويكتم تذكيرًا مشروعًا؛ يُسقط وحده كتاريخ السبب أعلاه.
        final stamp = RegExp(
          r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d{1,6})?)?(Z|[+-]\d{2}:?\d{2})?$',
        ).firstMatch(value);
        if (stamp == null) continue;
        final stampParts = [
          for (var i = 1; i <= 5; i++) int.parse(stamp.group(i)!),
        ];
        final stampProbe = DateTime.utc(
          stampParts[0],
          stampParts[1],
          stampParts[2],
          stampParts[3],
          stampParts[4],
          int.parse(stamp.group(6) ?? '0'),
        );
        if (stampProbe.year != stampParts[0] ||
            stampProbe.month != stampParts[1] ||
            stampProbe.day != stampParts[2] ||
            stampProbe.hour != stampParts[3] ||
            stampProbe.minute != stampParts[4] ||
            !_isRealUtcOffset(stamp.group(7))) {
          continue;
        }
        final at = DateTime.tryParse(value);
        if (at != null) entries[entry.key] = at;
      }
      return SmartReminderLedger(entries);
    } catch (_) {
      return empty;
    }
  }
}

/// إزاحة منطقة زمنية واقعية (-12:00..+14:00): `tryParse` يطبّع
/// ‎+99:99‎ إلى أيام سابقة صامتًا، فيُحسب الطابع في يوم لم يقع فيه.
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

/// عدد النطاقات المستحقة فعلًا في [date]: بلغت موعد استحقاقها
/// المتباعد، ولم تُحفظ في اليوم نفسه (سبق اليوم ليس مراجعة)، ولم
/// تُراجَع/تُقيَّم في ذلك اليوم.
int reviewDueCount(HifzPlan? plan, DateTime date) {
  if (plan == null) return 0;
  // يوم الراحة صامت: لا تذكير مراجعة فيه.
  if (plan.isRestDay(date)) return 0;
  final day = _dateOnly(date);
  final doneThatDay = {
    for (final event in plan.events)
      if (_dateOnly(event.date) == day) event.chunkStartGlobal,
  };
  var count = 0;
  for (final chunk in plan.chunks) {
    if (_dateOnly(chunk.learnedOn) >= day) continue;
    if (_dateOnly(chunk.dueOn) > day) continue;
    if (doneThatDay.contains(chunk.startGlobal)) continue;
    final reviewed = chunk.lastReviewedOn;
    if (reviewed != null && _dateOnly(reviewed) == day) continue;
    count++;
  }
  return count;
}

/// أيام تأخر الورد الفعلية في [date] (٠ إن لا خطة أو اكتملت الختمة
/// أو الورد في موعده؛ ورد اليوم نفسه ليس تأخرًا).
int wirdBehindDays(WirdPlan? plan, DateTime date) {
  if (plan == null || plan.isComplete) return 0;
  return plan.daysBehindOn(date);
}

/// هل يقع [time] داخل ساعات هدوء [settings]؟ بداية الهدوء داخلة
/// ونهايتها خارجة (التسليم عند النهاية تمامًا مسموح).
bool isInQuietHours(DateTime time, SmartReminderSettings settings) {
  if (!settings.quietEnabled) return false;
  final minute = time.hour * 60 + time.minute;
  final start = settings.quietStartMinuteOfDay;
  final end = settings.quietEndMinuteOfDay;
  return start < end
      ? minute >= start && minute < end
      : minute >= start || minute < end;
}

/// ترحيل [time] إلى نهاية الهدوء إن وقع داخلها (صباح اليوم نفسه إن
/// كان بعد منتصف الليل، وصباح الغد إن كان مساءً)، وإلا كما هو.
DateTime deferOutOfQuietHours(DateTime time, SmartReminderSettings settings) {
  if (!isInQuietHours(time, settings)) return time;
  final end = settings.quietEndMinuteOfDay;
  var deferred = DateTime(time.year, time.month, time.day, end ~/ 60, end % 60);
  if (!deferred.isAfter(time)) {
    // بناء بتوقيت الحائط لا إضافة ٢٤ ساعة: عند انتقال التوقيت
    // الصيفي خريفًا كانت الإضافة تسلّم قبل نهاية الهدوء بساعة.
    deferred = DateTime(
      time.year,
      time.month,
      time.day + 1,
      end ~/ 60,
      end % 60,
    );
  }
  return deferred;
}

/// خطة التذكيرات الذكية من حالة الخطط الحالية، ضمن كل الحدود
/// المعلنة أعلى الملف. الناتج مرتب بوقت التسليم، ولكل يوم تسليم
/// [SmartReminderSettings.maxPerDay] على الأكثر بما أُطلق فعلًا.
///
/// [dailyWirdReminderEnabled]: تذكير الورد اليومي المعتاد مفعّل،
/// فيُكتم تذكير التأخر الذكي منعًا لازدواج السبب نفسه.
List<SmartReminderCandidate> planSmartReminders({
  required SmartReminderSettings settings,
  required DateTime now,
  HifzPlan? hifzPlan,
  WirdPlan? wirdPlan,
  bool dailyWirdReminderEnabled = false,
  SmartReminderLedger? ledger,
}) {
  if (!settings.anyKindEnabled) return const [];
  final effectiveLedger = ledger ?? SmartReminderLedger.empty;
  final firedKeys = effectiveLedger.firedReasonKeys(now);
  final today = DateTime(now.year, now.month, now.day);

  final raw = <SmartReminderCandidate>[];
  for (var offset = 0; offset < SmartReminderSettings.horizonDays; offset++) {
    // تاريخ حائطي لا إضافة مدة: منتصف ليل يوم انتقال التوقيت
    // الصيفي + ٢٤ ساعة قد يقع في اليوم نفسه فيتكرر السبب.
    final reasonDate = DateTime(today.year, today.month, today.day + offset);
    final candidateAt = DateTime(
      reasonDate.year,
      reasonDate.month,
      reasonDate.day,
      settings.hour,
      settings.minute,
    );
    final deliverAt = deferOutOfQuietHours(candidateAt, settings);
    // فات وقت التسليم (بما فيه ترحيل الهدوء): لا تعويض فوري في
    // اليوم نفسه؛ سبب الغد يُقيَّم في دوره إن بقي قائمًا.
    if (!deliverAt.isAfter(now)) continue;

    void add(SmartReminderKind kind, int count) {
      if (count <= 0) return;
      // يوم الراحة صامت عند التسليم لا عند السبب فقط: تذكير مساء
      // ما قبل الراحة الذي رحّله الهدوء إلى صباحها كان يصل فيها
      // رغم صمتها المعلن. يُسقط هذا المرشح؛ وسبب ما بعد الراحة
      // يُقيَّم في دوره إن بقي الاستحقاق.
      if (kind == SmartReminderKind.review &&
          (hifzPlan?.isRestDay(deliverAt) ?? false)) {
        return;
      }
      final candidate = SmartReminderCandidate(
        kind: kind,
        reasonDate: reasonDate,
        deliverAt: deliverAt,
        count: count,
      );
      if (firedKeys.contains(candidate.reasonKey)) return;
      raw.add(candidate);
    }

    if (settings.isKindEnabled(SmartReminderKind.review)) {
      add(SmartReminderKind.review, reviewDueCount(hifzPlan, reasonDate));
    }
    if (settings.isKindEnabled(SmartReminderKind.wirdBehind) &&
        !dailyWirdReminderEnabled) {
      add(SmartReminderKind.wirdBehind, wirdBehindDays(wirdPlan, reasonDate));
    }
  }

  raw.sort((a, b) {
    final byTime = a.deliverAt.compareTo(b.deliverAt);
    return byTime != 0 ? byTime : a.kind.index.compareTo(b.kind.index);
  });

  // لا تكرار لنفس النوع في يوم تسليم واحد (ترحيل الهدوء قد يجمع
  // سبب أمس وسبب اليوم في صباح واحد؛ الأقدم يكسب وحده)، وسقف يومي
  // صارم يشمل ما أُطلق فعلًا ذلك اليوم.
  final planned = <SmartReminderCandidate>[];
  final seenKindDay = <String>{};
  final plannedPerDay = <String, int>{};
  for (final candidate in raw) {
    final day = candidate.deliverAt;
    final dayKey = '${day.year}-${day.month}-${day.day}';
    if (!seenKindDay.add('${candidate.kind.name}:$dayKey')) continue;
    final alreadyFired = effectiveLedger.firedCountOn(day, now);
    final alreadyPlanned = plannedPerDay[dayKey] ?? 0;
    if (alreadyFired + alreadyPlanned >= SmartReminderSettings.maxPerDay) {
      continue;
    }
    plannedPerDay[dayKey] = alreadyPlanned + 1;
    planned.add(candidate);
  }
  return planned;
}

/// نص تذكير هادئ بلا لوم، بالعربية أو الإنجليزية أو الإندونيسية
/// ([languageCode] 'ar'/'en'/'id'; [english] للتوافق القديم).
({String title, String body}) smartReminderText(
  SmartReminderCandidate candidate, {
  bool english = false,
  String? languageCode,
}) {
  final code = languageCode ?? (english ? 'en' : 'ar');
  return switch ((candidate.kind, code)) {
    (SmartReminderKind.review, 'en') => (
      title: 'A gentle review reminder',
      body: candidate.count > 20
          ? 'Some passages are ready for review and will appear '
                'gradually. Whenever it suits you, no rush.'
          : 'Passages ready for review: ${candidate.count}. '
                'Whenever it suits you.',
    ),
    (SmartReminderKind.review, 'id') => (
      title: 'Pengingat ulangan yang lembut',
      body: candidate.count > 20
          ? 'Beberapa bagian siap diulang dan akan muncul bertahap. '
                'Kapan pun cocok untuk Anda, tidak perlu terburu-buru.'
          : 'Bagian yang siap diulang: ${candidate.count}. '
                'Kapan pun cocok untuk Anda.',
    ),
    (SmartReminderKind.review, _) => (
      title: 'مراجعة هادئة',
      body: candidate.count > 20
          ? 'فيه نطاقات جاهزة للمراجعة وهتظهر تدريجيًا. '
                'متى ما ناسبك، بلا استعجال.'
          // أرقام مشرقية كسياسة الواجهة العربية؛ هذا الملف
          // منطق نقي بلا i18n فالتحويل محلي صغير.
          : 'عدد النطاقات الجاهزة للمراجعة: ${_arabicDigits(candidate.count)}. '
                'متى ما ناسبك.',
    ),
    (SmartReminderKind.wirdBehind, 'en') => (
      title: 'Your wird is waiting',
      body: 'You can read your wird whenever it suits you, no rush.',
    ),
    (SmartReminderKind.wirdBehind, 'id') => (
      title: 'Wirid Anda menunggu',
      body: 'Anda dapat membaca wirid kapan pun cocok, tanpa terburu-buru.',
    ),
    (SmartReminderKind.wirdBehind, _) => (
      title: 'وردك بانتظارك',
      body: 'يمكنك قراءة وردك متى ما ناسبك، بلا استعجال.',
    ),
  };
}

/// أرقام عربية مشرقية (٠١٢٣) لعدد صحيح غير سالب.
String _arabicDigits(int value) => '$value'.replaceAllMapped(
  RegExp(r'[0-9]'),
  (m) => '٠١٢٣٤٥٦٧٨٩'[int.parse(m.group(0)!)],
);

/// تاريخ فقط للمقارنات اليومية، بصرف النظر عن المنطقة الزمنية
/// التي حُفظ بها التاريخ أصلًا (خطط الحفظ تحفظ UTC منتصف الليل).
DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);

extension on DateTime {
  bool operator >=(DateTime other) => !isBefore(other);
  bool operator >(DateTime other) => isAfter(other);
}
