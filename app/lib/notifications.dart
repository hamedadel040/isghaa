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
///   IANA؛ المواقيت نفسها محسوبة أصلًا بتوقيت حائط المكان.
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
    NotificationKind.prayer => 'prayer:${prayer!.name}',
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
        notificationIdFor(today.add(Duration(days: offset)), slot),
  ];
}

/// خطة الإشعارات القادمة: مواقيت محسوبة لأيام [NotificationSettings.daysAhead]
/// بدءًا من يوم [now]، الصلوات المفعّلة فقط، وتذكير الورد بوقته المختار.
/// ما فات وقته اليوم يُستبعد. الناتج مرتب زمنيًا ومعرفاته فريدة.
///
/// [wirdBody] نص اختياري لتذكير الورد (مثلًا نطاق ورد اليوم من
/// `WirdPlan.currentDay.rangeLabel`)؛ بدونه نص عام.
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
}) {
  final lang = language ?? (english ? AppLanguage.en : AppLanguage.ar);
  final planned = <ScheduledNotification>[];
  final today = DateTime(now.year, now.month, now.day);
  for (var offset = 0; offset < settings.daysAhead; offset++) {
    final date = today.add(Duration(days: offset));
    final times = calculator.calculate(date);
    for (final entry in times.ordered) {
      if (!settings.isEnabled(entry.prayer)) continue;
      if (!entry.time.isAfter(now)) continue;
      final isSunrise = entry.prayer == Prayer.sunrise;
      planned.add(
        ScheduledNotification(
          id: notificationIdFor(date, entry.prayer.index),
          kind: NotificationKind.prayer,
          prayer: entry.prayer,
          scheduledAt: entry.time,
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
                        '${formatPrayerTime(entry.time, language: lang)}',
                  AppLanguage.en =>
                    '${entry.prayer.englishName} prayer '
                        '${formatPrayerTime(entry.time, language: lang)}',
                  AppLanguage.id =>
                    'Salat ${entry.prayer.indonesianName} '
                        '${formatPrayerTime(entry.time, language: lang)}',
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
                wirdBody ??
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
  // حد iOS: أبعد التذكيرات الذكية تُحذف أولًا؛ الأذان والورد اليومي
  // لا يُمسان أبدًا لهذا السبب.
  while (planned.length > maxPendingNotifications) {
    final index = planned.lastIndexWhere((n) => n.reasonKey != null);
    if (index < 0) break;
    planned.removeAt(index);
  }
  return planned;
}

/// منفذ الإشعارات المجرد: ما يحتاجه المجدول من نظام التشغيل فقط.
abstract interface class NotificationPort {
  Future<void> initialize();

  /// طلب إذن عرض الإشعارات (وأندرويد: إذن المنبه الدقيق إن طُلب).
  /// يرجع true إن مُنح إذن العرض، وnull إن تعذّر معرفته على المنصة.
  Future<bool?> requestPermissions({bool exactAlarm = false});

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
  /// لينقّل المنسّق للقسم المناسب. اختياري.
  final void Function(String? payload)? onTap;

  bool _initialized = false;

  /// طُلب إذن المنبه الدقيق في هذه الجلسة: طلبه يفتح شاشة
  /// إعدادات النظام على أندرويد ١٤+ إن لم يكن ممنوحًا، فتكراره
  /// مع كل تغيير إعدادات (مفتاح/وقت/هدوء) يخطف المستخدم لشاشة
  /// النظام كل مرة. مرة واحدة في الجلسة تكفي؛ الجدولة غير
  /// الدقيقة تعمل بدونه، ومن أراده منحه من تلك المرة.
  bool _exactAlarmAsked = false;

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

  @override
  Future<bool?> requestPermissions({bool exactAlarm = false}) async {
    await initialize();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      final granted = await android.requestNotificationsPermission();
      // لا نفتح شاشة إعدادات المنبه الدقيق إن رُفض إذن العرض أصلًا،
      // ولا إن كان ممنوحًا، ولا أكثر من مرة في الجلسة (انظر
      // [_exactAlarmAsked]) حتى لا يخطف كل تغيير إعدادات المستخدم.
      if (exactAlarm && granted == true && !_exactAlarmAsked) {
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
      return ios.requestPermissions(alert: true, sound: true, badge: false);
    }
    return null;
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
    } on PlatformException {
      // إذن المنبه الدقيق غير ممنوح (أندرويد ١٤+): جدولة غير دقيقة
      // خير من لا إشعار، وقد تتأخر دقائق.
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
    await prefs.setString(key, settings.encode());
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
    await prefs.setString(key, ledger.encode());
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
    this.focusMuteUntilProvider,
  }) : store = store ?? SharedPrefsNotificationSettingsStore(),
       ledgerStore = ledgerStore ?? SharedPrefsSmartReminderLedgerStore(),
       _clock = clock ?? DateTime.now;

  final NotificationPort port;

  /// نهاية نافذة كتم جلسة تركيز القراءة الحية إن وُجدت؛ المنسّق
  /// يربطها بـ`FocusSessionController.instance.muteUntil` ويعيد
  /// الجدولة عند بدء الجلسة وإنهائها.
  final DateTime? Function()? focusMuteUntilProvider;
  final NotificationSettingsStore store;
  final SmartReminderLedgerStore ledgerStore;
  final DateTime Function() _clock;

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
  /// (كما تفعل PrayerTimesCard)، لأن أوقات الخطة توقيت حائط محلي.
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
  }) => _serialized(() async {
    final now = _clock();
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

    for (final id in managedNotificationIds(now)) {
      await attempt(() => port.cancel(id));
    }
    var ledger = SmartReminderLedger.empty;
    if (settings.smart.anyKindEnabled) {
      try {
        ledger = (await ledgerStore.load()).prune(now);
      } catch (error, trace) {
        // سجلّ تعذّرت قراءته لا يوقف الأذان؛ أسوأ أثره تكرار محتمل
        // مرة، ويُبلَّغ كأي خطأ آخر بعد إتمام الجدولة.
        firstError ??= error;
        firstTrace ??= trace;
      }
    }
    final planned = planNotifications(
      calculator: calculator,
      settings: settings,
      now: now,
      wirdBody: wirdBody,
      language: LanguageController.instance.language,
      hifzPlan: hifzPlan,
      wirdPlan: wirdPlan,
      smartLedger: ledger,
      focusMuteUntil: focusMuteUntilProvider?.call(),
    );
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
    if (settings.smart.anyKindEnabled) {
      await attempt(
        () => ledgerStore.save(ledger.withScheduled(scheduledSmart).prune(now)),
      );
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError!, firstTrace!);
    }
    return planned;
  });

  /// حفظ إعدادات جديدة ثم إعادة الجدولة بها فورًا.
  Future<List<ScheduledNotification>> applySettings({
    required PrayerCalculator calculator,
    required NotificationSettings settings,
    String? wirdBody,
    HifzPlan? hifzPlan,
    WirdPlan? wirdPlan,
  }) async {
    await store.save(settings);
    return reschedule(
      calculator: calculator,
      settings: settings,
      wirdBody: wirdBody,
      hifzPlan: hifzPlan,
      wirdPlan: wirdPlan,
    );
  }

  /// تحميل الإعدادات المحفوظة وإعادة الجدولة بها (مسار فتح التطبيق
  /// وتغير الموقع معًا: مرّر الحاسبة الحالية).
  Future<List<ScheduledNotification>> rescheduleFromStore({
    required PrayerCalculator calculator,
    String? wirdBody,
    HifzPlan? hifzPlan,
    WirdPlan? wirdPlan,
  }) async {
    final settings = await store.load();
    return reschedule(
      calculator: calculator,
      settings: settings,
      wirdBody: wirdBody,
      hifzPlan: hifzPlan,
      wirdPlan: wirdPlan,
    );
  }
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
  });

  final NotificationSettings settings;
  final ValueChanged<NotificationSettings> onChanged;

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
