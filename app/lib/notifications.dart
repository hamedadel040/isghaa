/// إشعارات الأذان والورد والتذكيرات الذكية المحلية المجدولة
/// لتطبيق «إصغاء».
///
/// التصميم ثلاث طبقات، حتى يبقى المنطق قابلًا للاختبار بلا جهاز:
/// 1. [NotificationSettings] + [planNotifications]: منطق نقي — إعدادات
///    (تشغيل/إيقاف لكل صلاة، تذكير ورد بوقت يختاره المستخدم) وخطة
///    إشعارات محسوبة من [PrayerCalculator] لأيام قادمة.
/// 2. [NotificationPort]: منفذ مجرد (جدولة/إلغاء/أذونات)؛ التنفيذ الحقيقي
///    [FlutterLocalNotificationsPort] فوق flutter_local_notifications،
///    والاختبارات تستخدم منفذًا وهميًا.
/// 3. [NotificationScheduler]: يعيد الجدولة كاملة عند أي تغير (إعدادات أو
///    موقع/طريقة حساب): يلغي كل المعرفات المُدارة في نافذة الأيام ثم
///    يجدول الخطة الجديدة، فلا يبقى إشعار قديم بمواقيت مكان سابق.
///
/// المعرفات ثابتة ومشتقة من التاريخ والخانة فقط:
/// `id = epochDay * 10 + slot` (slot: ترتيب الصلاة 0..5، والورد 6،
/// والتذكير الذكي للمراجعة 7 ولتأخر الورد 8 — خانات جديدة لا تمس
/// معرفات الأذان/الورد القائمة)،
/// فهي لا تتكرر بين يومين ولا تتغير بتغير الموقع أو الإعدادات، وإلغاء
/// نافذة [أمس .. بعد ١٤ يومًا] يمسح أي جدولة سابقة مهما كان أفقها.
///
/// حدود معلنة:
/// - الأفق الافتراضي ٧ أيام (قابل للضبط ١..٩): iOS يحتفظ بآخر ٦٤
///   إشعارًا معلقًا فقط، و٩ أيام × ٧ خانات = ٦٣. لذلك يجب استدعاء
///   [NotificationScheduler.reschedule] عند كل فتح للتطبيق حتى يمتد
///   الأفق باستمرار؛ من لا يفتح التطبيق أسبوعًا تنقطع إشعاراته بعده.
/// - لا صوت أذان مخصص بعد (لا ملف صوت مرخّص في المشروع): الإشعار
///   بصوت النظام الافتراضي. إضافة صوت = ملف في res/raw + sound في
///   AndroidNotificationDetails وملف في حزمة iOS.
/// - المنطقة الزمنية: تُبنى TZDateTime بإزاحة الجهاز الفعلية في تاريخ
///   كل إشعار (تشمل التوقيت الصيفي لذلك اليوم) دون حاجة لاسم منطقة
///   IANA؛ المواقيت نفسها محسوبة أصلًا بتوقيت حائط المكان. وحتى لا
///   تُحسب أيام ما بعد انتقال التوقيت الصيفي داخل الأفق بإزاحة اليوم،
///   يمرّر المنسّق [PrayerCalculatorForDate] (انظر
///   [deviceCalculatorForDate]) فيُحسب كل يوم بإزاحة ظهره؛ صلاة فجر
///   يوم الانتقال نفسه الواقعة قبل لحظة الانتقال قد تختلف بمقدار
///   الانتقال إن لم يُفتح التطبيق ذلك اليوم (إعادة الجدولة عند الفتح/
///   العودة تصحّح ما بعدها).
/// - متانة إعادة التشغيل/التحديث/السفر: مستقبل الإقلاع في أندرويد
///   يعيد جدولة المعلّق كما هو بعد الإقلاع وتحديث التطبيق، لكنه لا
///   يعرف تغيّر المنطقة الزمنية أو الساعة (لا يستجيب
///   TIMEZONE_CHANGED/TIME_SET أصلًا)، والمعلّق لحظات مطلقة بتوقيت
///   المكان القديم. لذلك يعيد التطبيق الجدولة مرة عند كل بدء عملية،
///   وعند العودة من الخلفية إن تغيّر اليوم أو إزاحة المنطقة أو حالة
///   الإذن أو مرّت ١٢ ساعة ([rescheduleReason])، وعند عبور منتصف
///   الليل والتطبيق مفتوح (مؤقّت في المنسّق). إلغاء المعلّق يُبنى
///   على قائمة المعلّق الفعلية من النظام ([NotificationPort.pendingIds])
///   فيلتقط يتامى خارج نافذة الأيام (قفزة ساعة/منطقة)، ويرجع لنافذة
///   [managedNotificationIds] إن تعذّرت القائمة.
/// - لغة النصوص: تُنتظر لغة الواجهة المحفوظة قبل التخطيط (إعادة
///   جدولة بدء العملية تنطلق بالتوازي مع تحميلها)، وتدخل اللغة في
///   بصمة إعادة الجدولة، فتغييرها يعيد كتابة المعلّق عند العودة
///   التالية للتطبيق بدل بقائه بلغة سابقة حتى منتصف الليل.
/// - رفض الإذن: الجدولة تستمر (المعلّق يُحفظ، فإن منحه المستخدم
///   لاحقًا من إعدادات النظام وصلت الإشعارات القادمة دون فتح
///   التطبيق)، لكن الواجهة تُظهر تنبيهًا صريحًا بدل مفاتيح مفعّلة
///   صامتة، ولا يُعاد طلب الإذن مع كل تبديل مفتاح بعد رفضه في
///   الجلسة نفسها — زر صريح في التنبيه فقط ([force] في المنفذ).
/// - التذكيرات الذكية (مراجعة مستحقة/ورد متأخر) منطقها وحدودها
///   الصارمة في `smart_reminders.dart` (سقف إشعارين في اليوم، ساعات
///   هدوء، لا تكرار لنفس السبب)؛ هنا تُحوَّل لقرارات مجدولة فقط.
///   عند بلوغ حد iOS (أفق ٩ أيام وكل الخانات مفعّلة) تُحذف أبعد
///   التذكيرات الذكية أولًا حمايةً للأذان، فلا تتجاوز الخطة
///   [maxPendingNotifications] إشعارًا معلقًا أبدًا.
/// - أندرويد: الجدولة الدقيقة تحتاج إذن SCHEDULE_EXACT_ALARM (أندرويد
///   ١٤+ لا يمنحه تلقائيًا)؛ عند غيابه نتراجع لجدولة غير دقيقة بدل
///   الفشل، فقد يتأخر الإشعار دقائق. بعض الشركات (Xiaomi/Huawei)
///   تقتل الخلفية فلا تصل الإشعارات إلا بسماح المستخدم من إعدادات
///   الجهاز — خارج سيطرة التطبيق.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'package:timezone/timezone.dart' as tz;

import 'focus_mode.dart' show DoNotDisturbCard, DoNotDisturbSettings;
import 'hifz_plan.dart';
import 'i18n.dart';
import 'prayer_times.dart';
import 'smart_reminders.dart';
import 'wird.dart';

/// نوع الإشعار المجدول.
enum NotificationKind { prayer, wird, review, wirdBehind }

/// وجهة ضغط الإشعار في هيكل التطبيق: الصلاة والورد (بما فيه
/// تذكير تأخره) إلى قسم العبادة، وتذكير المراجعة إلى قسم التقدم
/// حيث خطة الحفظ. الهيكل يترجم الوجهة لتبويبه.
enum NotificationDestination { worship, progress }

/// وجهة حمولة إشعار مضغوط، أو null لحمولة مجهولة لا تنقّل.
/// اسم الصلاة بعد `prayer:` يجب أن يكون صلاة معروفة فعلًا:
/// أي لاحقة مجهولة كانت تنقّل لقسم العبادة كأنها إشعارنا.
NotificationDestination? notificationDestinationForPayload(String? payload) =>
    switch (payload) {
      'wird' => NotificationDestination.worship,
      'review' => NotificationDestination.progress,
      _
          when payload != null &&
              Prayer.values.any((p) => payload == 'prayer:${p.name}') =>
        NotificationDestination.worship,
      _ => null,
    };

/// إشعار واحد مخطط: معرف ثابت ووقت ونص، قبل تسليمه للمنفذ.
class ScheduledNotification {
  const ScheduledNotification({
    required this.id,
    required this.kind,
    required this.scheduledAt,
    required this.title,
    required this.body,
    this.prayer,
    this.reasonKey,
  });

  final int id;
  final NotificationKind kind;

  /// الصلاة إن كان [kind] صلاة، وإلا null (الورد).
  final Prayer? prayer;

  /// وقت الإطلاق بتوقيت حائط الجهاز المحلي.
  final DateTime scheduledAt;
  final String title;
  final String body;

  /// مفتاح سبب التذكير الذكي (`review:2026-12-19`) لمنع تكراره في
  /// السجلّ؛ null للأذان والورد اليومي.
  final String? reasonKey;

  /// حمولة للتنقل عند الضغط: `prayer:fajr` أو `wird` أو `review`
  /// (تذكير تأخر الورد يقود لقسم الورد نفسه).
  String get payload => switch (kind) {
    // صلاة مفقودة في بناء يدوي: حمولة مجهولة لا تنقّل، بدل
    // انهيار عند الجدولة على prayer! — الخطة الداخلية تمرّرها دائمًا.
    NotificationKind.prayer =>
      prayer == null ? 'prayer' : 'prayer:${prayer!.name}',
    NotificationKind.wird || NotificationKind.wirdBehind => 'wird',
    NotificationKind.review => 'review',
  };

  @override
  bool operator ==(Object other) =>
      other is ScheduledNotification &&
      other.id == id &&
      other.kind == kind &&
      other.prayer == prayer &&
      other.scheduledAt == scheduledAt &&
      other.title == title &&
      other.body == body &&
      other.reasonKey == reasonKey;

  @override
  int get hashCode =>
      Object.hash(id, kind, prayer, scheduledAt, title, body, reasonKey);

  @override
  String toString() => 'ScheduledNotification($id, $payload, $scheduledAt)';
}

/// إعدادات الإشعارات: مفتاح لكل صلاة، وتذكير ورد يومي بوقت مختار.
///
/// الافتراضي: الصلوات الخمس مفعّلة، الشروق مطفأ (ليس أذانًا)، وتذكير
/// الورد مطفأ حتى يفعّله المستخدم ويختار وقته (الافتراضي ٨ مساءً).
class NotificationSettings {
  NotificationSettings({
    Map<Prayer, bool>? prayerEnabled,
    this.wirdEnabled = false,
    this.wirdHour = 20,
    this.wirdMinute = 0,
    this.daysAhead = defaultDaysAhead,
    SmartReminderSettings? smart,
    DoNotDisturbSettings? doNotDisturb,
  }) : smart = smart ?? SmartReminderSettings(),
       doNotDisturb = doNotDisturb ?? DoNotDisturbSettings(),
       prayerEnabled = Map.unmodifiable({
         for (final prayer in Prayer.values)
           prayer: prayerEnabled?[prayer] ?? prayer != Prayer.sunrise,
       }) {
    if (wirdHour < 0 || wirdHour > 23) {
      throw ArgumentError.value(wirdHour, 'wirdHour', 'يجب أن يكون 0..23');
    }
    if (wirdMinute < 0 || wirdMinute > 59) {
      throw ArgumentError.value(wirdMinute, 'wirdMinute', 'يجب أن يكون 0..59');
    }
    if (daysAhead < 1 || daysAhead > maxDaysAhead) {
      throw ArgumentError.value(
        daysAhead,
        'daysAhead',
        'يجب أن يكون 1..$maxDaysAhead (حد iOS: ٦٤ إشعارًا معلقًا)',
      );
    }
  }

  static const int defaultDaysAhead = 7;

  /// ٩ أيام × ٧ خانات = ٦٣، تحت حد iOS البالغ ٦٤ إشعارًا معلقًا.
  static const int maxDaysAhead = 9;

  /// تشغيل/إيقاف كل صلاة على حدة (كل الصلوات الست موجودة دائمًا).
  final Map<Prayer, bool> prayerEnabled;

  final bool wirdEnabled;

  /// وقت تذكير الورد اليومي بتوقيت الحائط المحلي.
  final int wirdHour;
  final int wirdMinute;

  /// عدد الأيام القادمة المجدولة بدءًا من اليوم.
  final int daysAhead;

  /// التذكيرات الذكية الهادئة (مراجعة/ورد متأخر) وحدودها الصارمة؛
  /// مطفأة افتراضيًا. انظر `smart_reminders.dart`.
  final SmartReminderSettings smart;

  /// عدم الإزعاج داخل التطبيق (جدول يومي وكتم أثناء تركيز القراءة)؛
  /// يكتم إشعارات «إصغاء» وحدها لا نظام التشغيل. انظر `focus_mode.dart`.
  final DoNotDisturbSettings doNotDisturb;

  bool isEnabled(Prayer prayer) => prayerEnabled[prayer] ?? false;

  bool get anyEnabled =>
      wirdEnabled ||
      smart.anyKindEnabled ||
      prayerEnabled.values.any((enabled) => enabled);

  NotificationSettings copyWith({
    Map<Prayer, bool>? prayerEnabled,
    bool? wirdEnabled,
    int? wirdHour,
    int? wirdMinute,
    int? daysAhead,
    SmartReminderSettings? smart,
    DoNotDisturbSettings? doNotDisturb,
  }) => NotificationSettings(
    prayerEnabled: prayerEnabled ?? this.prayerEnabled,
    wirdEnabled: wirdEnabled ?? this.wirdEnabled,
    wirdHour: wirdHour ?? this.wirdHour,
    wirdMinute: wirdMinute ?? this.wirdMinute,
    daysAhead: daysAhead ?? this.daysAhead,
    smart: smart ?? this.smart,
    doNotDisturb: doNotDisturb ?? this.doNotDisturb,
  );

  /// نسخة بمفتاح صلاة واحدة متغيرًا.
  NotificationSettings withPrayer(Prayer prayer, bool enabled) =>
      copyWith(prayerEnabled: {...prayerEnabled, prayer: enabled});

  Map<String, dynamic> toJson() => {
    'v': 1,
    'prayers': {
      for (final entry in prayerEnabled.entries) entry.key.name: entry.value,
    },
    'wirdEnabled': wirdEnabled,
    'wirdHour': wirdHour,
    'wirdMinute': wirdMinute,
    'daysAhead': daysAhead,
    'smart': smart.toJson(),
    'doNotDisturb': doNotDisturb.toJson(),
  };

  /// قراءة متسامحة: أي قيمة تالفة أو خارج النطاق ترجع لافتراضيها،
  /// فلا تعيق بيانات قديمة فتح التطبيق.
  static NotificationSettings fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return NotificationSettings();
    // إصدار مستقبلي معلن لا يُقرأ كأنه الحالي (شكل مختلف قد
    // يعني عكس الحقول)؛ غياب الحقل وحده يُتسامح معه لبيانات
    // أقدم، والقيم التالفة فرادى ترجع لافتراضيها كما كان.
    if (json.containsKey('v') && json['v'] != 1) {
      return NotificationSettings();
    }
    final rawPrayers = json['prayers'];
    final prayers = <Prayer, bool>{};
    if (rawPrayers is Map<String, dynamic>) {
      for (final prayer in Prayer.values) {
        final value = rawPrayers[prayer.name];
        if (value is bool) prayers[prayer] = value;
      }
    }
    int intIn(Object? value, int fallback, int min, int max) =>
        value is int && value >= min && value <= max ? value : fallback;
    return NotificationSettings(
      prayerEnabled: prayers,
      wirdEnabled: json['wirdEnabled'] == true,
      wirdHour: intIn(json['wirdHour'], 20, 0, 23),
      wirdMinute: intIn(json['wirdMinute'], 0, 0, 59),
      daysAhead: intIn(json['daysAhead'], defaultDaysAhead, 1, maxDaysAhead),
      // إعدادات قديمة بلا قسم ذكي: افتراضي مطفأ، بلا تغيير سلوك.
      smart: SmartReminderSettings.fromJson(json['smart']),
      // إعدادات قديمة بلا عدم إزعاج: جدول مطفأ وكتم تركيز مفعّل.
      doNotDisturb: DoNotDisturbSettings.fromJson(json['doNotDisturb']),
    );
  }

  String encode() => jsonEncode(toJson());

  static NotificationSettings decode(String? raw) {
    if (raw == null || raw.isEmpty) return NotificationSettings();
    try {
      return fromJson(jsonDecode(raw));
    } catch (_) {
      return NotificationSettings();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is NotificationSettings &&
      other.wirdEnabled == wirdEnabled &&
      other.wirdHour == wirdHour &&
      other.wirdMinute == wirdMinute &&
      other.daysAhead == daysAhead &&
      other.smart == smart &&
      other.doNotDisturb == doNotDisturb &&
      Prayer.values.every((p) => other.prayerEnabled[p] == prayerEnabled[p]);

  @override
  int get hashCode => Object.hash(
    Object.hashAll([for (final p in Prayer.values) prayerEnabled[p]]),
    wirdEnabled,
    wirdHour,
    wirdMinute,
    daysAhead,
    smart,
    doNotDisturb,
  );
}

/// معرف ثابت ليوم وخانة: الصلوات بترتيب [Prayer.values] (0..5) والورد 6.
int notificationIdFor(DateTime date, int slot) {
  final epochDay = DateTime.utc(
    date.year,
    date.month,
    date.day,
  ).difference(DateTime.utc(1970)).inDays;
  return epochDay * 10 + slot;
}

const int wirdSlot = 6;

/// خانات التذكيرات الذكية؛ جديدة ولا تمس خانات الأذان/الورد أعلاه.
const int reviewSlot = 7;
const int wirdBehindSlot = 8;

/// أقصى إشعارات معلقة في الخطة: تحت حد iOS البالغ ٦٤ دائمًا.
const int maxPendingNotifications = 63;

/// كل المعرفات التي تديرها هذه الوحدة حول [now]: من أمس حتى بعد
/// ١٤ يومًا، كل الخانات. إلغاؤها قبل كل إعادة جدولة يضمن زوال أي
/// جدولة سابقة (أفق أطول، موقع سابق، صلاة أُطفئت) دون لمس إشعارات
/// أي وحدة أخرى.
List<int> managedNotificationIds(DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  return [
    for (var offset = -1; offset <= 14; offset++)
      for (var slot = 0; slot <= wirdBehindSlot; slot++)
        // تاريخ حائطي لا إضافة مدة: منتصف ليل يوم الرجوع عن التوقيت
        // الصيفي (يوم ٢٥ ساعة) + ٢٤ ساعة يقع في اليوم نفسه، فيتكرر
        // يوم وتضيع معرفات اليوم الأخير من النافذة.
        notificationIdFor(
          DateTime(today.year, today.month, today.day + offset),
          slot,
        ),
  ];
}

/// هل [id] من معرفات هذه الوحدة؟ خانة معروفة (٠..٨) ويوم حقبة في
/// نطاق معقول. يُستخدم لالتقاط المعلّق اليتيم من قائمة النظام
/// (جدولة قبل قفزة ساعة/منطقة أو أفق أطول في إصدار سابق) دون لمس
/// معرفات أي وحدة أخرى.
bool isManagedNotificationId(int id) {
  if (id <= 0) return false;
  final slot = id % 10;
  if (slot > wirdBehindSlot) return false;
  final epochDay = id ~/ 10;
  // ٢٠٢٠-٠١-٠١ .. ٢١٠٠-١٢-٣١ تقريبًا؛ خارجها ليس من هذه الوحدة.
  return epochDay >= 18262 && epochDay <= 47846;
}

/// حاسبة مواقيت ليوم بعينه؛ تتيح إزاحة منطقة زمنية لكل يوم داخل
/// الأفق بدل إزاحة اليوم لكل الأيام.
typedef PrayerCalculatorForDate = PrayerCalculator Function(DateTime date);

/// مصنع حاسبة بإزاحة جهاز المستخدم في ظهر كل يوم مطلوب، فأيام ما
/// بعد انتقال التوقيت الصيفي داخل الأفق تُحسب بإزاحتها هي لا
/// بإزاحة اليوم. [offsetHoursForDate] للاختبارات الحتمية (إزاحة
/// مزيفة تتغير في يوم معلوم)؛ بدونه إزاحة الجهاز الفعلية.
PrayerCalculatorForDate deviceCalculatorForDate({
  required double latitude,
  required double longitude,
  CalculationMethod method = CalculationMethod.egyptian,
  AsrMadhab madhab = AsrMadhab.shafi,
  double Function(DateTime date)? offsetHoursForDate,

  /// تصحيح الرؤية المحلية: إشعار عشاء أم القرى عند حدّي رمضان
  /// يتبع رمضان بلد المستخدم كما تعرضه البطاقة، لا الحسابي وحده.
  int hijriOffsetDays = 0,
}) =>
    (date) => PrayerCalculator(
      latitude: latitude,
      longitude: longitude,
      timezoneOffsetHours:
          offsetHoursForDate?.call(date) ??
          DateTime(
                date.year,
                date.month,
                date.day,
                12,
              ).timeZoneOffset.inMinutes /
              60,
      method: method,
      madhab: madhab,
      hijriOffsetDays: hijriOffsetDays,
    );

/// بصمة آخر إعادة جدولة ناجحة في هذه العملية: متى، وبأي إزاحة
/// منطقة، وبأي حالة إذن معروفة، وبأي لغة واجهة كُتبت نصوص
/// الإشعارات، وبأي تصحيح رؤية هلال حُسب رمضانها. لا تُحفظ على القرص عمدًا: بدء عملية جديد (فتح بعد
/// إغلاق/تحديث/إعادة تشغيل جهاز) يعيد الجدولة دائمًا مرة، فلا
/// تعتمد المتانة على بصمة قديمة.
class RescheduleFingerprint {
  const RescheduleFingerprint({
    required this.at,
    required this.timezoneOffset,
    required this.permissionGranted,
    this.language,
    this.hijriOffsetDays,
  });

  final DateTime at;
  final Duration timezoneOffset;

  /// null = تعذّر معرفة حالة الإذن على المنصة وقتها.
  final bool? permissionGranted;

  /// لغة نصوص الإشعارات المجدولة؛ null في بصمات قديمة البناء فقط،
  /// فلا تولّد إعادة جدولة وحدها (كالإذن المجهول).
  final AppLanguage? language;

  /// تصحيح رؤية الهلال الذي حُسب به تمديد عشاء أم القرى في
  /// رمضان؛ null في بصمات قديمة البناء فقط فلا يولّد إعادة وحده.
  final int? hijriOffsetDays;
}

/// سبب إعادة جدولة لازمة عند العودة من الخلفية/عبور منتصف الليل.
enum NotificationRescheduleReason {
  /// لا إعادة جدولة ناجحة بعد في هذه العملية.
  firstRun,

  /// تغيّر اليوم المحلي (عبور منتصف الليل أو سفر عبر خط التاريخ).
  dayChanged,

  /// تغيّرت إزاحة المنطقة (سفر أو انتقال توقيت صيفي).
  timezoneOffsetChanged,

  /// تغيّرت حالة إذن الإشعارات المعروفة (منح/سحب من إعدادات النظام).
  permissionChanged,

  /// تغيّرت لغة الواجهة، فنصوص المعلّق بلغة سابقة حتى تُعاد جدولتها.
  languageChanged,

  /// تغيّر تصحيح رؤية الهلال، فعشاء أم القرى عند حدّي رمضان
  /// المعلّق محسوب برمضان غير رمضان بلد المستخدم الآن.
  hijriOffsetChanged,

  /// الساعة رجعت للخلف عن آخر جدولة (ضبط يدوي/منطقة أبكر).
  clockMovedBack,

  /// مرّت مدة طويلة بلا إعادة جدولة؛ تمديد الأفق احتياطًا.
  stale,
}

/// أقصى عمر لبصمة جدولة قبل اعتبارها قديمة عند العودة للتطبيق.
const Duration maxRescheduleAge = Duration(hours: 12);

/// هل تلزم إعادة جدولة الآن، ولماذا؟ null = البصمة ما زالت صالحة
/// فلا عمل (عودة سريعة من الخلفية في اليوم والإزاحة نفسيهما لا
/// تكلّف إلغاءات/جدولات منصة ولا تخاطر بتكرار).
NotificationRescheduleReason? rescheduleReason({
  required RescheduleFingerprint? last,
  required DateTime now,
  required Duration timezoneOffset,
  required bool? permissionGranted,
  AppLanguage? language,
  int? hijriOffsetDays,
}) {
  if (last == null) return NotificationRescheduleReason.firstRun;
  if (now.isBefore(last.at)) {
    return NotificationRescheduleReason.clockMovedBack;
  }
  if (now.year != last.at.year ||
      now.month != last.at.month ||
      now.day != last.at.day) {
    return NotificationRescheduleReason.dayChanged;
  }
  if (timezoneOffset != last.timezoneOffset) {
    return NotificationRescheduleReason.timezoneOffsetChanged;
  }
  if (last.permissionGranted != null &&
      permissionGranted != null &&
      permissionGranted != last.permissionGranted) {
    return NotificationRescheduleReason.permissionChanged;
  }
  if (last.language != null && language != null && language != last.language) {
    return NotificationRescheduleReason.languageChanged;
  }
  if (last.hijriOffsetDays != null &&
      hijriOffsetDays != null &&
      hijriOffsetDays != last.hijriOffsetDays) {
    return NotificationRescheduleReason.hijriOffsetChanged;
  }
  if (now.difference(last.at) >= maxRescheduleAge) {
    return NotificationRescheduleReason.stale;
  }
  return null;
}

/// المدة حتى منتصف الليل المحلي التالي، بتوقيت الحائط: يوم
/// الانتقال الصيفي ٢٣/٢٥ ساعة تخرج مدته صحيحة لأن البناء حائطي
/// لا إضافة ٢٤ ساعة. المنسّق يسلّح مؤقّتًا بها (+ ثانية احتياط)
/// فعبور منتصف الليل والتطبيق مفتوح يعيد الجدولة ويمدّ الأفق.
Duration durationUntilNextLocalMidnight(DateTime now) {
  final next = DateTime(now.year, now.month, now.day + 1);
  final diff = next.difference(now);
  return diff.isNegative || diff == Duration.zero
      ? const Duration(minutes: 1)
      : diff;
}

/// خطة الإشعارات القادمة: مواقيت محسوبة لأيام [NotificationSettings.daysAhead]
/// بدءًا من يوم [now]، الصلوات المفعّلة فقط، وتذكير الورد بوقته المختار.
/// ما فات وقته اليوم يُستبعد. الناتج مرتب زمنيًا ومعرفاته فريدة.
///
/// [wirdBody] نص اختياري لتذكير ورد اليوم وحده (مثلًا نطاق ورد
/// اليوم من `WirdPlan.currentDay.rangeLabel`)؛ أيام الأفق
/// التالية تأخذ النص العام، فنطاق اليوم ليس نطاق الغد. بدونه
/// نص عام للكل.
///
/// التذكيرات الذكية تُضاف فقط إن فعّلها المستخدم ومرّر المنسّق
/// [hifzPlan]/[wirdPlan] الحاليين؛ منطق الاستحقاق/التأخر والسقف
/// والهدوء ومنع التكرار كله في `planSmartReminders`، و[smartLedger]
/// سجلّ ما أُطلق فعلًا. بلا خطط لا تذكيرات ذكية (لا تخمين).
List<ScheduledNotification> planNotifications({
  required PrayerCalculator calculator,
  required NotificationSettings settings,
  required DateTime now,
  String? wirdBody,
  bool english = false,
  AppLanguage? language,
  HifzPlan? hifzPlan,
  WirdPlan? wirdPlan,
  SmartReminderLedger? smartLedger,
  DateTime? focusMuteUntil,

  /// حاسبة لكل يوم (إزاحة منطقة ذلك اليوم)؛ بدونها [calculator]
  /// لكل الأيام كما كان. المنسّق يمرّر [deviceCalculatorForDate].
  PrayerCalculatorForDate? calculatorForDate,
}) {
  final lang = language ?? (english ? AppLanguage.en : AppLanguage.ar);
  final planned = <ScheduledNotification>[];
  final today = DateTime(now.year, now.month, now.day);
  // يبدأ من أمس: في خطوط العرض العالية صيفًا يقع مغرب/عشاء الأمس
  // بعد منتصف الليل، فإعادة جدولة بعد منتصف الليل (فتح التطبيق أو
  // مؤقّت العبور) كانت تُسقطهما من الخطة رغم أنهما لم يقعا بعد،
  // بينما nextPrayer يعرضهما قادمين. ما فات من أمس يُستبعد بفحص
  // الوقت كالعادة، فلا يبقى منه إلا المتجاوز منتصف الليل فعلًا.
  for (var offset = -1; offset < settings.daysAhead; offset++) {
    // تاريخ حائطي لا إضافة مدة (يوم ٢٥ ساعة كان يكرر اليوم نفسه
    // بمعرفات مكررة ويحذف آخر يوم من الأفق).
    final date = DateTime(today.year, today.month, today.day + offset);
    final times = (calculatorForDate?.call(date) ?? calculator).calculate(date);
    for (final entry in times.ordered) {
      if (!settings.isEnabled(entry.prayer)) continue;
      // وقت الحاسبة نفسه كما تعرضه البطاقة: هي تبنيه بتوقيت
      // الحائط أصلًا (مُنشئ DateTime بدقائق اليوم)، فأي إعادة بناء
      // من مدة منذ منتصف الليل تنزاح ساعة كاملة في يوم انتقال
      // التوقيت الصيفي (القاهرة ٢٤ أبريل: فجر ٥:٣٠ يصير إشعاره
      // ٤:٣٠). عشاء بعد منتصف الليل وفجر قبله يصلان هنا بتاريخهما
      // المجاور الصحيح أصلًا.
      final at = entry.time;
      if (!at.isAfter(now)) continue;
      final isSunrise = entry.prayer == Prayer.sunrise;
      planned.add(
        ScheduledNotification(
          id: notificationIdFor(date, entry.prayer.index),
          kind: NotificationKind.prayer,
          prayer: entry.prayer,
          scheduledAt: at,
          title: isSunrise
              ? switch (lang) {
                  AppLanguage.ar => 'وقت الشروق',
                  AppLanguage.en => 'Sunrise time',
                  AppLanguage.id => 'Waktu terbit matahari',
                }
              : switch (lang) {
                  AppLanguage.ar => 'حان وقت صلاة ${entry.prayer.arabicName}',
                  AppLanguage.en =>
                    'Time for ${entry.prayer.englishName} prayer',
                  AppLanguage.id =>
                    'Telah masuk waktu salat ${entry.prayer.indonesianName}',
                },
          body: isSunrise
              ? switch (lang) {
                  AppLanguage.ar => 'انتهى وقت صلاة الفجر',
                  AppLanguage.en => 'Fajr time has ended',
                  AppLanguage.id => 'Waktu salat Subuh telah berakhir',
                }
              : switch (lang) {
                  AppLanguage.ar =>
                    'صلاة ${entry.prayer.arabicName} '
                        '${formatPrayerTime(at, language: lang)}',
                  AppLanguage.en =>
                    '${entry.prayer.englishName} prayer '
                        '${formatPrayerTime(at, language: lang)}',
                  AppLanguage.id =>
                    'Salat ${entry.prayer.indonesianName} '
                        '${formatPrayerTime(at, language: lang)}',
                },
        ),
      );
    }
    if (settings.wirdEnabled) {
      final at = DateTime(
        date.year,
        date.month,
        date.day,
        settings.wirdHour,
        settings.wirdMinute,
      );
      if (at.isAfter(now)) {
        planned.add(
          ScheduledNotification(
            id: notificationIdFor(date, wirdSlot),
            kind: NotificationKind.wird,
            scheduledAt: at,
            title: switch (lang) {
              AppLanguage.ar => 'تذكير الورد اليومي',
              AppLanguage.en => 'Daily wird reminder',
              AppLanguage.id => 'Pengingat wirid harian',
            },
            body:
                (offset == 0 ? wirdBody : null) ??
                switch (lang) {
                  AppLanguage.ar => 'حان وقت وردك اليومي من القرآن',
                  AppLanguage.en => 'Time for your daily Quran wird',
                  AppLanguage.id =>
                    'Telah masuk waktu wirid Al-Qur\'an harian Anda',
                },
          ),
        );
      }
    }
  }
  for (final candidate in planSmartReminders(
    settings: settings.smart,
    now: now,
    hifzPlan: hifzPlan,
    wirdPlan: wirdPlan,
    dailyWirdReminderEnabled: settings.wirdEnabled,
    ledger: smartLedger,
  )) {
    final text = smartReminderText(candidate, languageCode: lang.code);
    planned.add(
      ScheduledNotification(
        id: notificationIdFor(
          candidate.deliverAt,
          candidate.kind == SmartReminderKind.review
              ? reviewSlot
              : wirdBehindSlot,
        ),
        kind: candidate.kind == SmartReminderKind.review
            ? NotificationKind.review
            : NotificationKind.wirdBehind,
        scheduledAt: candidate.deliverAt,
        title: text.title,
        body: text.body,
        reasonKey: candidate.reasonKey,
      ),
    );
  }

  // عدم الإزعاج داخل التطبيق: جدول يومي و/أو جلسة تركيز حية
  // ([focusMuteUntil]) يكتم إشعارات «إصغاء» الواقعة في النافذة —
  // التذكيرات الذكية وتذكير الورد دائمًا، وإشعارات الصلاة فقط إن
  // فعّل المستخدم شمولها. تذكير ذكي مكتوم لا يُسجَّل في السجلّ
  // (لم يُجدول)، فيُقيَّم سببه من جديد في جدولة لاحقة إن بقي.
  planned.removeWhere(
    (n) => settings.doNotDisturb.isMutedAt(
      n.scheduledAt,
      isPrayer: n.kind == NotificationKind.prayer,
      focusMuteUntil: focusMuteUntil,
    ),
  );

  planned.sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
  // حد iOS: أبعد التذكيرات الذكية تُحذف أولًا. وإن بقي الفائض
  // (مغرب/عشاء أمس بعد منتصف الليل فوق أفق ٩ أيام كامل الخانات)
  // يُحذف الأبعد زمنيًا لا الأقرب: إشعار الليلة أهم من آخر يوم في
  // الأفق، وسيعود عند إعادة الجدولة التالية.
  while (planned.length > maxPendingNotifications) {
    final index = planned.lastIndexWhere((n) => n.reasonKey != null);
    planned.removeAt(index >= 0 ? index : planned.length - 1);
  }
  return planned;
}

/// منفذ الإشعارات المجرد: ما يحتاجه المجدول من نظام التشغيل فقط.
abstract interface class NotificationPort {
  Future<void> initialize();

  /// طلب إذن عرض الإشعارات (وأندرويد: إذن المنبه الدقيق إن طُلب).
  /// يرجع true إن مُنح إذن العرض، وnull إن تعذّر معرفته على المنصة.
  ///
  /// بعد رفض صريح في الجلسة نفسها لا يُعاد الطلب تلقائيًا (تبديل
  /// مفاتيح الإعدادات لا يخطف المستخدم لحوار نظام كل مرة) ويرجع
  /// false فورًا؛ [force] لزر صريح يضغطه المستخدم بنفسه.
  Future<bool?> requestPermissions({
    bool exactAlarm = false,
    bool force = false,
  });

  /// حالة إذن العرض الحالية دون أي طلب أو حوار: true ممنوح،
  /// false مرفوض/مسحوب، null تعذّر معرفته على المنصة.
  Future<bool?> checkPermissions();

  /// معرفات الإشعارات المعلّقة فعلًا لدى النظام الآن، لالتقاط
  /// اليتامى خارج نافذة الأيام عند إعادة الجدولة.
  Future<List<int>> pendingIds();

  Future<void> schedule(ScheduledNotification notification);
  Future<void> cancel(int id);
}

/// التنفيذ الحقيقي فوق flutter_local_notifications (أندرويد/iOS).
class FlutterLocalNotificationsPort implements NotificationPort {
  FlutterLocalNotificationsPort({
    FlutterLocalNotificationsPlugin? plugin,
    this.onTap,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  /// يُستدعى عند ضغط إشعار بحمولته (`prayer:fajr` أو `wird`)
  /// لينقّل المنسّق للقسم المناسب. اختياري، وقابل للتعيين بعد
  /// الإنشاء لأن المنفذ المشترك يولد قبل هيكل التنقل؛ ردّ النداء
  /// المسجل في [initialize] يقرأ الحقل لحظة الضغط لا لحظة التهيئة.
  void Function(String? payload)? onTap;

  bool _initialized = false;

  /// طُلب إذن المنبه الدقيق في هذه الجلسة: طلبه يفتح شاشة
  /// إعدادات النظام على أندرويد ١٤+ إن لم يكن ممنوحًا، فتكراره
  /// مع كل تغيير إعدادات (مفتاح/وقت/هدوء) يخطف المستخدم لشاشة
  /// النظام كل مرة. مرة واحدة في الجلسة تكفي؛ الجدولة غير
  /// الدقيقة تعمل بدونه، ومن أراده منحه من تلك المرة.
  bool _exactAlarmAsked = false;

  /// رُفض إذن العرض صراحة في هذه الجلسة: طلبات تلقائية لاحقة
  /// (تبديل أي مفتاح) ترجع false بلا حوار نظام، حتى يضغط
  /// المستخدم زر الطلب الصريح في تنبيه الرفض ([force]) أو يمنحه
  /// من إعدادات النظام فيلتقطه [checkPermissions] ويمسح العلم.
  bool _permissionDeniedThisSession = false;

  /// الإشعارات المجدولة مدعومة هنا على أندرويد/iOS فقط (منصتا
  /// التطبيق)؛ على غيرهما تصبح العمليات بلا أثر بدل الانهيار،
  /// مثلًا في معاينة ويب أو سطح مكتب.
  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static const _prayerChannel = AndroidNotificationDetails(
    'isghaa_prayer',
    'مواقيت الصلاة',
    channelDescription: 'تنبيه عند دخول وقت كل صلاة مفعّلة',
    importance: Importance.high,
    priority: Priority.high,
  );
  static const _wirdChannel = AndroidNotificationDetails(
    'isghaa_wird',
    'تذكير الورد',
    channelDescription: 'تذكير يومي بالورد في الوقت المختار',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
  );

  /// قناة التذكيرات الذكية: أهمية منخفضة بلا صوت، إزعاجًا أقل؛
  /// يستطيع المستخدم رفعها أو كتمها من إعدادات قنوات النظام.
  static const _smartChannel = AndroidNotificationDetails(
    'isghaa_smart',
    'تذكيرات هادئة',
    channelDescription:
        'مراجعة مستحقة أو ورد متأخر، بحد أقصى إشعارين ذكيين في اليوم',
    importance: Importance.low,
    priority: Priority.low,
  );

  @override
  Future<void> initialize() async {
    if (_initialized || !_supported) return;
    await _plugin.initialize(
      onDidReceiveNotificationResponse: (response) =>
          onTap?.call(response.payload),
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        // لا نطلب الإذن عند التهيئة؛ يُطلب عند تفعيل المستخدم للإشعارات.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestSoundPermission: false,
          requestBadgePermission: false,
        ),
      ),
    );
    _initialized = true;
  }

  /// حمولة الإشعار الذي أطلق التطبيق من الإغلاق الكامل بضغطه،
  /// أو null إن لم يُطلق بإشعار. [onTap] لا يصل في هذه الحالة
  /// (لا عملية حية وقت الضغط)، فعلى المنسّق فحص هذا مرة عند
  /// بدء الهيكل والتنقل بها كأي ضغطة.
  Future<String?> launchPayload() async {
    if (!_supported) return null;
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp != true) return null;
      return details?.notificationResponse?.payload;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool?> requestPermissions({
    bool exactAlarm = false,
    bool force = false,
  }) async {
    if (_permissionDeniedThisSession && !force) return false;
    await initialize();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      final granted = await android.requestNotificationsPermission();
      _permissionDeniedThisSession = granted == false;
      // لا نفتح شاشة إعدادات المنبه الدقيق إن رُفض إذن العرض أصلًا،
      // ولا إن كان ممنوحًا، ولا أكثر من مرة في الجلسة (انظر
      // [_exactAlarmAsked]) حتى لا يخطف كل تغيير إعدادات المستخدم.
      // إلا بطلب صريح ([force] من زر المستخدم): من رفض المنبه
      // الدقيق أول مرة ثم عاد يطلبه بنفسه يجب أن تُفتح له الشاشة.
      if (exactAlarm && granted == true && (!_exactAlarmAsked || force)) {
        _exactAlarmAsked = true;
        if (await android.canScheduleExactNotifications() != true) {
          await android.requestExactAlarmsPermission();
        }
      }
      return granted;
    }
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios != null) {
      final granted = await ios.requestPermissions(
        alert: true,
        sound: true,
        badge: false,
      );
      _permissionDeniedThisSession = granted == false;
      return granted;
    }
    return null;
  }

  @override
  Future<bool?> checkPermissions() async {
    if (!_supported) return null;
    await initialize();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final bool? granted;
    if (android != null) {
      granted = await android.areNotificationsEnabled();
    } else {
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      granted = ios == null ? null : (await ios.checkPermissions())?.isEnabled;
    }
    // منحٌ من إعدادات النظام أثناء حياة العملية يمسح علم الرفض،
    // فطلبات لاحقة لا تُحجب بعلم قديم.
    if (granted == true) _permissionDeniedThisSession = false;
    return granted;
  }

  @override
  Future<List<int>> pendingIds() async {
    if (!_supported) return const [];
    await initialize();
    final pending = await _plugin.pendingNotificationRequests();
    return [for (final request in pending) request.id];
  }

  @override
  Future<void> schedule(ScheduledNotification notification) async {
    if (!_supported) return;
    await initialize();
    final isSmart = notification.reasonKey != null;
    final details = NotificationDetails(
      android: switch (notification.kind) {
        NotificationKind.prayer => _prayerChannel,
        NotificationKind.wird => _wirdChannel,
        NotificationKind.review || NotificationKind.wirdBehind => _smartChannel,
      },
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        // التذكير الذكي بلا صوت؛ الأذان والورد بصوت النظام.
        presentSound: !isSmart,
        presentBadge: false,
      ),
    );
    Future<void> zoned(AndroidScheduleMode mode) => _plugin.zonedSchedule(
      id: notification.id,
      title: notification.title,
      body: notification.body,
      scheduledDate: _tzDateTime(notification.scheduledAt),
      notificationDetails: details,
      androidScheduleMode: mode,
      payload: notification.payload,
    );
    try {
      await zoned(AndroidScheduleMode.exactAllowWhileIdle);
    } on PlatformException catch (error) {
      // إذن المنبه الدقيق غير ممنوح (أندرويد ١٤+): جدولة غير دقيقة
      // خير من لا إشعار، وقد تتأخر دقائق. أي خطأ منصة آخر يصعد
      // كما هو حتى لا يخفي التراجعُ عطلًا حقيقيًا بمحاولة ثانية.
      if (error.code != 'exact_alarms_not_permitted') rethrow;
      await zoned(AndroidScheduleMode.inexactAllowWhileIdle);
    }
  }

  @override
  Future<void> cancel(int id) async {
    if (!_supported) return;
    await initialize();
    await _plugin.cancel(id: id);
  }

  /// TZDateTime بنفس لحظة [local] تمامًا: موقع ثابت الإزاحة بإزاحة
  /// الجهاز في ذلك التاريخ، فلا حاجة لاسم منطقة IANA ولا تتأثر
  /// اللحظة بانتقال توقيت صيفي داخل الأفق.
  tz.TZDateTime _tzDateTime(DateTime local) {
    final location = tz.Location('isghaa_local', const [], const [], [
      tz.TimeZone(
        local.timeZoneOffset,
        isDst: false,
        abbreviation: local.timeZoneName,
      ),
    ]);
    return tz.TZDateTime.from(local, location);
  }
}

/// حفظ إعدادات الإشعارات JSON محليًا.
abstract interface class NotificationSettingsStore {
  Future<NotificationSettings> load();
  Future<void> save(NotificationSettings settings);
}

class SharedPrefsNotificationSettingsStore
    implements NotificationSettingsStore {
  static const key = 'isghaa.notification_settings.v1';

  @override
  Future<NotificationSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return NotificationSettings.decode(safePrefsString(prefs, key));
  }

  @override
  Future<void> save(NotificationSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    // نتيجة false = لم تصل القرص: تُرمى فتتراجع الواجهة
    // وتعلن الفشل بدل إعداد يختفي عند إغلاق التطبيق.
    if (!await prefs.setString(key, settings.encode())) {
      throw StateError('notification settings save failed');
    }
  }
}

/// مخزن ذاكرة للاختبارات والمعاينة.
class MemoryNotificationSettingsStore implements NotificationSettingsStore {
  MemoryNotificationSettingsStore([NotificationSettings? initial])
    : _settings = initial ?? NotificationSettings();

  NotificationSettings _settings;
  int saveCount = 0;

  @override
  Future<NotificationSettings> load() async =>
      NotificationSettings.decode(_settings.encode());

  @override
  Future<void> save(NotificationSettings settings) async {
    saveCount++;
    _settings = NotificationSettings.decode(settings.encode());
  }
}

/// حفظ سجلّ التذكيرات الذكية (منع تكرار سبب أُطلق وحسابه في السقف).
abstract interface class SmartReminderLedgerStore {
  Future<SmartReminderLedger> load();
  Future<void> save(SmartReminderLedger ledger);
}

class SharedPrefsSmartReminderLedgerStore implements SmartReminderLedgerStore {
  static const key = 'isghaa.smart_reminder_ledger.v1';

  @override
  Future<SmartReminderLedger> load() async {
    final prefs = await SharedPreferences.getInstance();
    return SmartReminderLedger.decode(safePrefsString(prefs, key));
  }

  @override
  Future<void> save(SmartReminderLedger ledger) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(key, ledger.encode())) {
      throw StateError('smart reminder ledger save failed');
    }
  }
}

/// مخزن ذاكرة للاختبارات والمعاينة.
class MemorySmartReminderLedgerStore implements SmartReminderLedgerStore {
  MemorySmartReminderLedgerStore([SmartReminderLedger? initial])
    : _ledger = initial ?? SmartReminderLedger.empty;

  SmartReminderLedger _ledger;
  int saveCount = 0;

  SmartReminderLedger get current => _ledger;

  @override
  Future<SmartReminderLedger> load() async =>
      SmartReminderLedger.decode(_ledger.encode());

  @override
  Future<void> save(SmartReminderLedger ledger) async {
    saveCount++;
    _ledger = SmartReminderLedger.decode(ledger.encode());
  }
}

/// المجدول: يربط الإعدادات والمواقيت بالمنفذ، ويعيد الجدولة كاملة
/// عند كل تغير حتى لا تتراكم إشعارات قديمة.
class NotificationScheduler {
  NotificationScheduler({
    required this.port,
    NotificationSettingsStore? store,
    SmartReminderLedgerStore? ledgerStore,
    DateTime Function()? clock,
    Duration Function()? timezoneOffsetProvider,
    this.focusMuteUntilProvider,
  }) : store = store ?? SharedPrefsNotificationSettingsStore(),
       ledgerStore = ledgerStore ?? SharedPrefsSmartReminderLedgerStore(),
       _clock = clock ?? DateTime.now,
       _timezoneOffset =
           timezoneOffsetProvider ?? (() => DateTime.now().timeZoneOffset);

  final NotificationPort port;

  /// نهاية نافذة كتم جلسة تركيز القراءة الحية إن وُجدت؛ المنسّق
  /// يربطها بـ`FocusSessionController.instance.muteUntil` ويعيد
  /// الجدولة عند بدء الجلسة وإنهائها.
  final DateTime? Function()? focusMuteUntilProvider;
  final NotificationSettingsStore store;
  final SmartReminderLedgerStore ledgerStore;
  final DateTime Function() _clock;

  /// إزاحة منطقة الجهاز الحالية؛ مزوّد قابل للحقن حتى تُختبر
  /// تغيّرات المنطقة/التوقيت الصيفي بوقت وإزاحة مزيّفين.
  final Duration Function() _timezoneOffset;

  /// بصمة آخر إعادة جدولة ناجحة كاملة في هذه العملية؛ null قبل
  /// أول نجاح أو بعد فشل جزئي (فيُعاد المحاولة عند العودة التالية).
  RescheduleFingerprint? _lastFingerprint;

  /// سلسلة تسلسل: إعادة جدولة متزامنة (فتح التطبيق + تبديل مفتاح
  /// بسرعة) لا تتداخل إلغاءاتها وجدولاتها؛ الأخيرة تكسب كاملة.
  Future<void> _queue = Future.value();

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// إلغاء كل المُدار ثم جدولة خطة [settings] بمواقيت [calculator].
  /// يُستدعى عند فتح التطبيق، وعند تغير الإعدادات، وعند تغير الموقع
  /// أو طريقة الحساب (بتمرير حاسبة جديدة) — نفس المسار في الحالات كلها.
  ///
  /// يجب أن تكون إزاحة [calculator] الزمنية هي إزاحة جهاز المستخدم
  /// (كما تفعل PrayerTimesCard)، لأن أوقات الخطة توقيت حائط محلي؛
  /// ومرّر [calculatorForDate] ([deviceCalculatorForDate]) حتى
  /// تُحسب أيام ما بعد انتقال التوقيت الصيفي بإزاحتها هي.
  /// فشل إلغاء أو جدولة إشعار واحد لا يوقف الباقي؛ يُرمى أول خطأ
  /// بعد إتمام المحاولات كلها حتى يعرف المنسّق أن شيئًا نقص.
  ///
  /// مرّر [hifzPlan]/[wirdPlan] الحاليين حتى تُقيَّم التذكيرات
  /// الذكية من حالة فعلية؛ ويجب استدعاء هذا عند كل تغيير في أيٍّ
  /// منهما أيضًا، حتى يُلغى تذكير زال سببه قبل إطلاقه. سجلّ منع
  /// التكرار يُحمَّل ويُحفظ هنا، ولا يُسجَّل فيه إلا تذكير نجحت
  /// جدولته فعلًا.
  Future<List<ScheduledNotification>> reschedule({
    required PrayerCalculator calculator,
    required NotificationSettings settings,
    String? wirdBody,
    HifzPlan? hifzPlan,
    WirdPlan? wirdPlan,
    PrayerCalculatorForDate? calculatorForDate,
  }) => _serialized(
    () => _rescheduleLocked(
      calculator: calculator,
      settings: settings,
      wirdBody: wirdBody,
      hifzPlan: hifzPlan,
      wirdPlan: wirdPlan,
      calculatorForDate: calculatorForDate,
    ),
  );

  /// إعادة جدولة مشروطة ببصمة آخر نجاح: مسار بدء العملية والعودة
  /// من الخلفية وعبور منتصف الليل. يرجع سبب إعادة الجدولة إن
  /// نُفّذت، وnull إن كانت البصمة صالحة فلم يُلمس شيء (لا إلغاءات
  /// ولا جدولات ولا تكرار). قرار التنفيذ يُتخذ داخل سلسلة التسلسل
  /// لحظة التنفيذ، فعودتان متزامنتان لا تنفّذان مرتين.
  Future<NotificationRescheduleReason?> rescheduleIfNeeded({
    required PrayerCalculator calculator,
    required NotificationSettings settings,
    String? wirdBody,
    HifzPlan? hifzPlan,
    WirdPlan? wirdPlan,
    PrayerCalculatorForDate? calculatorForDate,
  }) => _serialized(() async {
    bool? permission;
    try {
      permission = await port.checkPermissions();
    } catch (_) {
      // تعذّر فحص الإذن لا يمنع قرار اليوم/المنطقة؛ يُعامل كمجهول.
      permission = null;
    }
    final reason = rescheduleReason(
      last: _lastFingerprint,
      now: _clock(),
      timezoneOffset: _timezoneOffset(),
      permissionGranted: permission,
      language: await _currentLanguage(),
      hijriOffsetDays: calculator.hijriOffsetDays,
    );
    if (reason == null) return null;
    await _rescheduleLocked(
      calculator: calculator,
      settings: settings,
      wirdBody: wirdBody,
      hifzPlan: hifzPlan,
      wirdPlan: wirdPlan,
      calculatorForDate: calculatorForDate,
      knownPermission: permission,
    );
    return reason;
  });

  /// لغة الواجهة بعد اكتمال تحميلها المحفوظ: إعادة جدولة بدء
  /// العملية تنطلق بالتوازي مع تحميل اللغة في الهيكل، فقراءة
  /// اللغة الحالية مباشرة كانت تجدول نصوصًا عربية لمستخدم لغته
  /// المحفوظة إنجليزية/إندونيسية وتبقى حتى إعادة جدولة لاحقة.
  /// مهلة قصيرة حتى لا تعلّق قراءة تخزين بطيئة سلسلة الجدولة؛
  /// عندها تُستخدم اللغة الحالية وتلتقط البصمةُ الفرقَ عند
  /// العودة التالية إن اكتمل التحميل بلغة أخرى.
  Future<AppLanguage> _currentLanguage() async {
    try {
      return await LanguageController.instance.load().timeout(
        const Duration(seconds: 2),
      );
    } catch (_) {
      return LanguageController.instance.language;
    }
  }

  Future<List<ScheduledNotification>> _rescheduleLocked({
    required PrayerCalculator calculator,
    required NotificationSettings settings,
    String? wirdBody,
    HifzPlan? hifzPlan,
    WirdPlan? wirdPlan,
    PrayerCalculatorForDate? calculatorForDate,
    bool? knownPermission,
  }) async {
    final language = await _currentLanguage();
    Object? firstError;
    StackTrace? firstTrace;
    Future<bool> attempt(Future<void> Function() action) async {
      try {
        await action();
        return true;
      } catch (error, trace) {
        firstError ??= error;
        firstTrace ??= trace;
        return false;
      }
    }

    var ledger = SmartReminderLedger.empty;
    var ledgerLoaded = false;
    // يُقرأ السجلّ حتى والذكي مطفأ: قيود مستقبلية لتذكيرات
    // ستُلغى في هذه الجدولة يجب أن تسقط منه، وإلا حُسبت
    // «مُطلَقة» بعد وقتها فمنعت سبب يومها وأكلت حدّ اليوم.
    try {
      ledger = (await ledgerStore.load()).prune(_clock());
      ledgerLoaded = true;
    } catch (error, trace) {
      // سجلّ تعذّرت قراءته لا يوقف الأذان؛ أسوأ أثره تكرار محتمل
      // مرة، ويُبلَّغ كأي خطأ آخر بعد إتمام الجدولة إن كان الذكي
      // مفعّلًا. والذكي مطفأ: قراءة السجلّ تنظيف اختياري فلا
      // يُبلَّغ فشلها ولا يُكتب فوقه بسجلّ فارغ فيضيع تاريخه.
      if (settings.smart.anyKindEnabled) {
        firstError ??= error;
        firstTrace ??= trace;
      }
    }
    // «الآن» بعد التحميلات لا قبلها: تحميل بطيء (لغة/سجلّ) كان
    // يجعل الخطة تشمل صلاة فاتت أثناء الانتظار فتُجدول في الماضي.
    final now = _clock();
    final planned = planNotifications(
      calculator: calculator,
      settings: settings,
      now: now,
      wirdBody: wirdBody,
      language: language,
      hifzPlan: hifzPlan,
      wirdPlan: wirdPlan,
      smartLedger: ledger,
      focusMuteUntil: focusMuteUntilProvider?.call(),
      calculatorForDate: calculatorForDate,
    );

    // مجموعة الإلغاء: المعلّق الفعلي المُدار لدى النظام (يلتقط
    // يتامى خارج نافذة الأيام: قفزة ساعة/منطقة، أفق إصدار سابق)
    // زائد معرفات الخطة الجديدة نفسها (حتى لا يبقى وقت قديم إن
    // فشلت إعادة جدولة معرفه). إن تعذّرت قائمة المعلّق رجعنا
    // لنافذة الأيام الثابتة كما كان، وبلّغنا الخطأ بعد الإتمام.
    final cancelIds = <int>{for (final n in planned) n.id};
    try {
      for (final id in await port.pendingIds()) {
        if (isManagedNotificationId(id)) cancelIds.add(id);
      }
    } catch (error, trace) {
      firstError ??= error;
      firstTrace ??= trace;
      cancelIds.addAll(managedNotificationIds(now));
    }
    for (final id in cancelIds) {
      await attempt(() => port.cancel(id));
    }

    final scheduledSmart = <SmartReminderCandidate>[];
    for (final notification in planned) {
      final ok = await attempt(() => port.schedule(notification));
      if (ok && notification.reasonKey != null) {
        scheduledSmart.add(
          SmartReminderCandidate(
            kind: notification.kind == NotificationKind.review
                ? SmartReminderKind.review
                : SmartReminderKind.wirdBehind,
            // تاريخ السبب داخل المفتاح نفسه؛ وقت التسليم هو الأهم
            // للسجلّ، وتاريخ السبب يُستعاد من المفتاح عند الحاجة.
            reasonDate: DateTime.parse(notification.reasonKey!.split(':').last),
            deliverAt: notification.scheduledAt,
            count: 0,
          ),
        );
      }
    }
    if (ledgerLoaded) {
      // يبقى من السجلّ ما أُطلق فعلًا (وقته مضى) وما أعيدت
      // جدولته الآن؛ قيد مستقبلي لم يُجدول (إطفاء/كتم/سقف/فشل
      // جدولة) أُلغي معلّقه أعلاه فلا يبقى شاهدًا كاذبًا.
      final scheduledKeys = {
        for (final candidate in scheduledSmart) candidate.reasonKey,
      };
      final retained = SmartReminderLedger({
        for (final entry in ledger.entries.entries)
          if (!entry.value.isAfter(now) || scheduledKeys.contains(entry.key))
            entry.key: entry.value,
      });
      if (settings.smart.anyKindEnabled) {
        await attempt(
          () => ledgerStore.save(
            retained.withScheduled(scheduledSmart).prune(now),
          ),
        );
      } else if (retained.entries.length != ledger.entries.length) {
        // تنظيف قيود ملغاة والذكي مطفأ: فشله لا يُبلَّغ كفشل
        // جدولة صلاة؛ المحاولة التالية تعيد التنظيف.
        try {
          await ledgerStore.save(retained.prune(now));
        } catch (_) {}
      }
    }
    if (firstError != null) {
      // بصمة غير محدّثة: العودة التالية تعيد المحاولة كاملة بدل
      // اعتبار جدولة ناقصة صالحة.
      Error.throwWithStackTrace(firstError!, firstTrace!);
    }
    var permission = knownPermission;
    if (permission == null) {
      try {
        permission = await port.checkPermissions();
      } catch (_) {
        permission = null;
      }
    }
    _lastFingerprint = RescheduleFingerprint(
      at: now,
      timezoneOffset: _timezoneOffset(),
      permissionGranted: permission,
      language: language,
      hijriOffsetDays: calculator.hijriOffsetDays,
    );
    return planned;
  }

  /// حفظ إعدادات جديدة ثم إعادة الجدولة بها فورًا. الحفظ والجدولة
  /// داخل سلسلة التسلسل نفسها: تبديلان سريعان لا يتداخلان بحيث
  /// يحفظ الأقدم فوق الأحدث أو تكسب جدولة قديمة.
  Future<List<ScheduledNotification>> applySettings({
    required PrayerCalculator calculator,
    required NotificationSettings settings,
    String? wirdBody,
    HifzPlan? hifzPlan,
    WirdPlan? wirdPlan,
    PrayerCalculatorForDate? calculatorForDate,
  }) => _serialized(() async {
    await store.save(settings);
    return _rescheduleLocked(
      calculator: calculator,
      settings: settings,
      wirdBody: wirdBody,
      hifzPlan: hifzPlan,
      wirdPlan: wirdPlan,
      calculatorForDate: calculatorForDate,
    );
  });

  /// تحميل الإعدادات المحفوظة وإعادة الجدولة بها (مسار فتح التطبيق
  /// وتغير الموقع معًا: مرّر الحاسبة الحالية).
  Future<List<ScheduledNotification>> rescheduleFromStore({
    required PrayerCalculator calculator,
    String? wirdBody,
    HifzPlan? hifzPlan,
    WirdPlan? wirdPlan,
    PrayerCalculatorForDate? calculatorForDate,
  }) => _serialized(() async {
    final settings = await store.load();
    return _rescheduleLocked(
      calculator: calculator,
      settings: settings,
      wirdBody: wirdBody,
      hifzPlan: hifzPlan,
      wirdPlan: wirdPlan,
      calculatorForDate: calculatorForDate,
    );
  });
}

/// بطاقة إعدادات الإشعارات: مفتاح لكل صلاة، ومفتاح ورد مع اختيار
/// وقته، وقسم التذكيرات الذكية الهادئة (مفتاح كلي ولكل نوع، وقت
/// التذكير، وساعات الهدوء). مضبوطة من الخارج ([settings] +
/// [onChanged])؛ المنسّق يحفظ
/// ويعيد الجدولة، مثلًا عبر `scheduler.applySettings(...)`، ويطلب
/// الأذونات عند أول تفعيل عبر `port.requestPermissions(exactAlarm: true)`.
class NotificationSettingsCard extends StatelessWidget {
  const NotificationSettingsCard({
    super.key,
    required this.settings,
    required this.onChanged,
    this.permissionGranted,
    this.onRequestPermission,
  });

  final NotificationSettings settings;
  final ValueChanged<NotificationSettings> onChanged;

  /// حالة إذن إشعارات النظام كما فحصها المنسّق
  /// ([NotificationPort.checkPermissions]): false مع مفاتيح مفعّلة
  /// يُظهر تنبيهًا صريحًا بدل صمت مضلّل، وnull/true بلا تنبيه.
  final bool? permissionGranted;

  /// طلب صريح للإذن من زر التنبيه (يمرّر المنسّق force: true)؛
  /// بدونه يبقى التنبيه إرشاديًا لإعدادات النظام فقط.
  final VoidCallback? onRequestPermission;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.strings;
    return Directionality(
      textDirection: context.language.textDirection,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.notifCardTitle, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              if (permissionGranted == false && settings.anyEnabled) ...[
                Container(
                  key: const ValueKey('notif-permission-denied'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        switch (context.language) {
                          AppLanguage.ar =>
                            'إذن الإشعارات مرفوض في إعدادات الجهاز، '
                                'فلن تصل التنبيهات رغم تفعيلها هنا. '
                                'اختياراتك محفوظة، وإن منحت الإذن '
                                'وصلتك الإشعارات القادمة.',
                          AppLanguage.en =>
                            'Notification permission is denied in '
                                'device settings, so alerts will not '
                                'arrive even though they are on here. '
                                'Your choices are saved; granting '
                                'permission lets upcoming alerts arrive.',
                          AppLanguage.id =>
                            'Izin notifikasi ditolak di pengaturan '
                                'perangkat, jadi pengingat tidak akan '
                                'tiba meski aktif di sini. Pilihan Anda '
                                'tersimpan; memberi izin akan membuat '
                                'pengingat berikutnya tiba.',
                        },
                        style: TextStyle(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                      if (onRequestPermission != null)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            key: const ValueKey('notif-permission-request'),
                            icon: const Icon(Icons.notifications_active),
                            label: Text(switch (context.language) {
                              AppLanguage.ar => 'طلب الإذن',
                              AppLanguage.en => 'Request permission',
                              AppLanguage.id => 'Minta izin',
                            }),
                            onPressed: onRequestPermission,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
              for (final prayer in Prayer.values)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    prayer == Prayer.sunrise
                        ? s.notifSunriseTitle
                        : s.fmt(s.notifPrayerTitleTemplate, {
                            'name': prayer.nameForLanguage(context.language),
                          }),
                  ),
                  value: settings.isEnabled(prayer),
                  onChanged: (enabled) =>
                      onChanged(settings.withPrayer(prayer, enabled)),
                ),
              const Divider(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.notifWirdTitle),
                subtitle: Text(
                  s.fmt(s.notifWirdDailyTemplate, {
                    'time': formatPrayerTime(
                      DateTime(
                        2000,
                        1,
                        1,
                        settings.wirdHour,
                        settings.wirdMinute,
                      ),
                      language: context.language,
                    ),
                  }),
                ),
                value: settings.wirdEnabled,
                onChanged: (enabled) =>
                    onChanged(settings.copyWith(wirdEnabled: enabled)),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  icon: const Icon(Icons.schedule),
                  label: Text(s.notifPickWirdTime),
                  onPressed: () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: TimeOfDay(
                        hour: settings.wirdHour,
                        minute: settings.wirdMinute,
                      ),
                    );
                    if (picked != null) {
                      onChanged(
                        settings.copyWith(
                          wirdHour: picked.hour,
                          wirdMinute: picked.minute,
                          wirdEnabled: true,
                        ),
                      );
                    }
                  },
                ),
              ),
              const Divider(),
              SwitchListTile(
                key: const ValueKey('smart-reminders-master'),
                contentPadding: EdgeInsets.zero,
                title: Text(s.notifSmartTitle),
                subtitle: Text(s.notifSmartSubtitle),
                value: settings.smart.enabled,
                onChanged: (enabled) => onChanged(
                  settings.copyWith(
                    smart: settings.smart.copyWith(enabled: enabled),
                  ),
                ),
              ),
              if (settings.smart.enabled) ...[
                SwitchListTile(
                  key: const ValueKey('smart-reminders-review'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.notifSmartReview),
                  value: settings.smart.reviewEnabled,
                  onChanged: (enabled) => onChanged(
                    settings.copyWith(
                      smart: settings.smart.copyWith(reviewEnabled: enabled),
                    ),
                  ),
                ),
                SwitchListTile(
                  key: const ValueKey('smart-reminders-wird-behind'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.notifSmartWirdBehind),
                  value: settings.smart.wirdBehindEnabled,
                  onChanged: (enabled) => onChanged(
                    settings.copyWith(
                      smart: settings.smart.copyWith(
                        wirdBehindEnabled: enabled,
                      ),
                    ),
                  ),
                ),
                Text(
                  s.fmt(s.notifSmartTimeTemplate, {
                    'time': formatPrayerTime(
                      DateTime(
                        2000,
                        1,
                        1,
                        settings.smart.hour,
                        settings.smart.minute,
                      ),
                      language: context.language,
                    ),
                  }),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const ValueKey('smart-reminders-pick-time'),
                    icon: const Icon(Icons.schedule),
                    label: Text(s.notifSmartPickTime),
                    onPressed: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay(
                          hour: settings.smart.hour,
                          minute: settings.smart.minute,
                        ),
                      );
                      if (picked != null) {
                        onChanged(
                          settings.copyWith(
                            smart: settings.smart.copyWith(
                              hour: picked.hour,
                              minute: picked.minute,
                            ),
                          ),
                        );
                      }
                    },
                  ),
                ),
                Text(
                  s.fmt(s.notifSmartQuietTemplate, {
                    'start': formatPrayerTime(
                      DateTime(
                        2000,
                        1,
                        1,
                        settings.smart.quietStartMinuteOfDay ~/ 60,
                        settings.smart.quietStartMinuteOfDay % 60,
                      ),
                      language: context.language,
                    ),
                    'end': formatPrayerTime(
                      DateTime(
                        2000,
                        1,
                        1,
                        settings.smart.quietEndMinuteOfDay ~/ 60,
                        settings.smart.quietEndMinuteOfDay % 60,
                      ),
                      language: context.language,
                    ),
                  }),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      key: const ValueKey('smart-reminders-quiet-start'),
                      icon: const Icon(Icons.nightlight_outlined),
                      label: Text(s.notifSmartPickQuietStart),
                      onPressed: () async {
                        final picked = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay(
                            hour: settings.smart.quietStartMinuteOfDay ~/ 60,
                            minute: settings.smart.quietStartMinuteOfDay % 60,
                          ),
                        );
                        if (picked != null) {
                          onChanged(
                            settings.copyWith(
                              smart: settings.smart.copyWith(
                                quietStartMinuteOfDay:
                                    picked.hour * 60 + picked.minute,
                              ),
                            ),
                          );
                        }
                      },
                    ),
                    TextButton.icon(
                      key: const ValueKey('smart-reminders-quiet-end'),
                      icon: const Icon(Icons.wb_sunny_outlined),
                      label: Text(s.notifSmartPickQuietEnd),
                      onPressed: () async {
                        final picked = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay(
                            hour: settings.smart.quietEndMinuteOfDay ~/ 60,
                            minute: settings.smart.quietEndMinuteOfDay % 60,
                          ),
                        );
                        if (picked != null) {
                          onChanged(
                            settings.copyWith(
                              smart: settings.smart.copyWith(
                                quietEndMinuteOfDay:
                                    picked.hour * 60 + picked.minute,
                              ),
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ],
              const Divider(),
              DoNotDisturbCard(
                settings: settings.doNotDisturb,
                onChanged: (dnd) =>
                    onChanged(settings.copyWith(doNotDisturb: dnd)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
