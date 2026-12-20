// متانة إشعارات الأذان/الورد/التذكيرات: إعادة جدولة بعد بدء
// عملية/عودة من خلفية/تغيّر منطقة زمنية وتوقيت صيفي وعبور منتصف
// الليل ورفض إذن، بلا تكرار ولا إزعاج. كل الاختبارات حتمية:
// ساعة وإزاحة منطقة وإذن مزيّفة تُحقن في المجدول، ولا جهاز حقيقي
// ولا منصة — سلوك نظام التشغيل نفسه (مستقبل الإقلاع، حوار الإذن)
// خارج ما تثبته هذه الاختبارات.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';

PrayerCalculator cairo({double offset = 2}) => PrayerCalculator(
  latitude: 30.0444,
  longitude: 31.2357,
  timezoneOffsetHours: offset,
);

class _FakePort implements NotificationPort {
  final Map<int, ScheduledNotification> scheduled = {};
  final List<String> log = [];
  bool? permissionState = true;
  bool failPending = false;
  int scheduleFailuresLeft = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool?> requestPermissions({
    bool exactAlarm = false,
    bool force = false,
  }) async => permissionState;

  @override
  Future<bool?> checkPermissions() async => permissionState;

  @override
  Future<List<int>> pendingIds() async {
    if (failPending) throw StateError('pending unavailable');
    return scheduled.keys.toList();
  }

  @override
  Future<void> schedule(ScheduledNotification notification) async {
    if (scheduleFailuresLeft > 0) {
      scheduleFailuresLeft--;
      throw StateError('schedule failed');
    }
    scheduled[notification.id] = notification;
    log.add('schedule:${notification.id}');
  }

  @override
  Future<void> cancel(int id) async {
    scheduled.remove(id);
    log.add('cancel:$id');
  }
}

/// مخزن حفظه الأول بطيء: يكشف سباق تبديلين سريعين إن لم يكن
/// الحفظ والجدولة داخل سلسلة التسلسل نفسها.
class _SlowFirstSaveStore extends MemoryNotificationSettingsStore {
  int _saves = 0;

  @override
  Future<void> save(NotificationSettings settings) async {
    if (++_saves == 1) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    await super.save(settings);
  }
}

void main() {
  group('قرار إعادة الجدولة (بصمة)', () {
    final at = DateTime(2026, 12, 19, 8);
    RescheduleFingerprint fp({
      DateTime? when,
      Duration offset = const Duration(hours: 2),
      bool? permission = true,
    }) => RescheduleFingerprint(
      at: when ?? at,
      timezoneOffset: offset,
      permissionGranted: permission,
    );

    NotificationRescheduleReason? reason({
      RescheduleFingerprint? last,
      DateTime? now,
      Duration offset = const Duration(hours: 2),
      bool? permission = true,
    }) => rescheduleReason(
      last: last,
      now: now ?? at.add(const Duration(minutes: 5)),
      timezoneOffset: offset,
      permissionGranted: permission,
    );

    test('بلا بصمة: بدء عملية يعيد الجدولة دائمًا', () {
      expect(reason(), NotificationRescheduleReason.firstRun);
    });

    test('عودة سريعة في اليوم والإزاحة نفسيهما: لا عمل', () {
      expect(reason(last: fp()), isNull);
    });

    test('عبور منتصف الليل: يوم جديد', () {
      expect(
        reason(
          last: fp(when: DateTime(2026, 12, 19, 23, 50)),
          now: DateTime(2026, 12, 20, 0, 5),
        ),
        NotificationRescheduleReason.dayChanged,
      );
    });

    test('سفر/توقيت صيفي: إزاحة مختلفة', () {
      expect(
        reason(last: fp(), offset: const Duration(hours: 3)),
        NotificationRescheduleReason.timezoneOffsetChanged,
      );
      // إزاحة كسرية (الهند +٥:٣٠) تُقارن كمدة لا كساعات صحيحة.
      expect(
        reason(
          last: fp(offset: const Duration(hours: 5, minutes: 30)),
          offset: const Duration(hours: 5),
        ),
        NotificationRescheduleReason.timezoneOffsetChanged,
      );
    });

    test('منح أو سحب الإذن من إعدادات النظام', () {
      expect(
        reason(last: fp(permission: false), permission: true),
        NotificationRescheduleReason.permissionChanged,
      );
      expect(
        reason(last: fp(), permission: false),
        NotificationRescheduleReason.permissionChanged,
      );
      // مجهول في أي طرف لا يولّد إعادة جدولة وحده.
      expect(reason(last: fp(permission: null), permission: false), isNull);
      expect(reason(last: fp(), permission: null), isNull);
    });

    test('تغيّر لغة الواجهة يعيد كتابة نصوص المعلّق', () {
      final arabic = RescheduleFingerprint(
        at: at,
        timezoneOffset: const Duration(hours: 2),
        permissionGranted: true,
        language: AppLanguage.ar,
      );
      expect(
        rescheduleReason(
          last: arabic,
          now: at.add(const Duration(minutes: 5)),
          timezoneOffset: const Duration(hours: 2),
          permissionGranted: true,
          language: AppLanguage.en,
        ),
        NotificationRescheduleReason.languageChanged,
      );
      // اللغة نفسها أو مجهولة في أي طرف: لا إعادة جدولة وحدها.
      expect(reason(last: arabic), isNull);
      expect(
        rescheduleReason(
          last: fp(),
          now: at.add(const Duration(minutes: 5)),
          timezoneOffset: const Duration(hours: 2),
          permissionGranted: true,
          language: AppLanguage.en,
        ),
        isNull,
      );
    });

    test('ساعة رجعت للخلف وبصمة قديمة', () {
      expect(
        reason(last: fp(), now: at.subtract(const Duration(hours: 1))),
        NotificationRescheduleReason.clockMovedBack,
      );
      expect(
        reason(
          last: fp(when: DateTime(2026, 12, 19, 0, 30)),
          now: at,
        ),
        isNull,
      );
      expect(
        reason(
          last: fp(when: DateTime(2026, 12, 19, 0, 30)),
          now: DateTime(2026, 12, 19, 12, 30),
        ),
        NotificationRescheduleReason.stale,
      );
    });
  });

  group('منتصف الليل والتوقيت الحائطي', () {
    test('المدة حتى منتصف الليل التالي', () {
      expect(
        durationUntilNextLocalMidnight(DateTime(2026, 12, 19, 23, 59, 30)),
        const Duration(seconds: 30),
      );
      expect(
        durationUntilNextLocalMidnight(DateTime(2026, 12, 19)),
        const Duration(hours: 24),
      );
      expect(
        durationUntilNextLocalMidnight(DateTime(2026, 12, 19, 12)),
        const Duration(hours: 12),
      );
    });

    test('وقت إشعار الصلاة هو وقت الحاسبة المعروض نفسه', () {
      // في يوم انتقال التوقيت الصيفي الفعلي على منطقة الجهاز
      // (القاهرة ٢٤ أبريل ٢٠٢٦ عند TZ=Africa/Cairo) كانت إعادة
      // بناء الوقت من مدة منذ منتصف الليل تنزاح ساعة كاملة عن
      // الوقت المعروض في البطاقة؛ الثابت هنا: الإشعار = الحاسبة.
      final forDate = deviceCalculatorForDate(
        latitude: 30.0444,
        longitude: 31.2357,
        offsetHoursForDate: (date) =>
            date.isBefore(DateTime(2026, 4, 24)) ? 2 : 3,
      );
      // «الآن» عند منتصف ليل ٢٣ حتى تكون صلوات الأيام الثلاثة كلها
      // مستقبلية فتُفحص كلها؛ عند الظهر تُستبعد صلوات ما قبل الظهر
      // بحق (فاتت) فلا توجد في الخطة أصلًا ليُقارن وقتها.
      final planned = planNotifications(
        calculator: cairo(),
        calculatorForDate: forDate,
        settings: NotificationSettings(daysAhead: 3),
        now: DateTime(2026, 4, 23),
      );
      for (final day in [23, 24, 25]) {
        final expected = forDate(DateTime(2026, 4, day))
            .calculate(DateTime(2026, 4, day));
        for (final entry in expected.ordered) {
          if (entry.prayer == Prayer.sunrise) continue;
          final notification = planned.singleWhere(
            (n) =>
                n.prayer == entry.prayer &&
                n.id ==
                    notificationIdFor(
                      DateTime(2026, 4, day),
                      entry.prayer.index,
                    ),
          );
          expect(notification.scheduledAt, entry.time);
        }
      }
      // وعند ظهر ٢٣ لا يُجدول ما فات، وما بقي يطابق الحاسبة أيضًا.
      final noon = DateTime(2026, 4, 23, 12);
      final plannedAtNoon = planNotifications(
        calculator: cairo(),
        calculatorForDate: forDate,
        settings: NotificationSettings(daysAhead: 3),
        now: noon,
      );
      expect(plannedAtNoon.every((n) => n.scheduledAt.isAfter(noon)), isTrue);
      final expected23 = forDate(DateTime(2026, 4, 23))
          .calculate(DateTime(2026, 4, 23));
      for (final entry in expected23.ordered) {
        if (entry.prayer == Prayer.sunrise) continue;
        final matches = plannedAtNoon.where(
          (n) =>
              n.id ==
              notificationIdFor(DateTime(2026, 4, 23), entry.prayer.index),
        );
        if (entry.time.isAfter(noon)) {
          expect(matches.single.scheduledAt, entry.time);
        } else {
          expect(matches, isEmpty);
        }
      }
    });

    test('معرفات النافذة فريدة وتغطي أمس حتى بعد ١٤ يومًا', () {
      final ids = managedNotificationIds(DateTime(2026, 12, 19, 23, 59));
      expect(ids.toSet(), hasLength(ids.length));
      expect(ids, hasLength(16 * 9));
      expect(ids, contains(notificationIdFor(DateTime(2026, 12, 18), 0)));
      expect(ids, contains(notificationIdFor(DateTime(2027, 1, 2), 8)));
    });

    test('isManagedNotificationId يميّز خاناتنا من غيرها', () {
      expect(
        isManagedNotificationId(notificationIdFor(DateTime(2026, 12, 19), 8)),
        isTrue,
      );
      // خانة ٩ ليست من خاناتنا.
      expect(
        isManagedNotificationId(notificationIdFor(DateTime(2026, 12, 19), 9)),
        isFalse,
      );
      expect(isManagedNotificationId(0), isFalse);
      expect(isManagedNotificationId(-123), isFalse);
      expect(isManagedNotificationId(1000), isFalse);
    });

    test('عبور منتصف الليل: ورد ٠٠:٠٥ غدًا لا اليوم، وبلا تكرار', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: NotificationSettings(
          daysAhead: 2,
          wirdEnabled: true,
          wirdHour: 0,
          wirdMinute: 5,
        ),
        now: DateTime(2026, 12, 19, 23, 59),
      );
      final wird = planned.where((n) => n.kind == NotificationKind.wird);
      expect(wird, hasLength(1));
      expect(wird.single.scheduledAt, DateTime(2026, 12, 20, 0, 5));
      expect(planned.map((n) => n.id).toSet(), hasLength(planned.length));
      expect(
        planned.every(
          (n) => n.scheduledAt.isAfter(DateTime(2026, 12, 19, 23, 59)),
        ),
        isTrue,
      );
    });

    test('وقت ورد يساوي الآن تمامًا يُستبعد اليوم ويأتي غدًا', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: NotificationSettings(
          daysAhead: 2,
          wirdEnabled: true,
          wirdHour: 20,
          wirdMinute: 0,
        ),
        now: DateTime(2026, 12, 19, 20),
      );
      final wird = planned.where((n) => n.kind == NotificationKind.wird);
      expect(wird.single.scheduledAt, DateTime(2026, 12, 20, 20));
    });
  });

  group('توقيت صيفي داخل الأفق', () {
    test('أيام ما بعد الانتقال تُحسب بإزاحتها لا بإزاحة اليوم', () {
      // انتقال مزيّف: +٢ حتى ٢٣ أبريل، +٣ من ٢٤ أبريل.
      final forDate = deviceCalculatorForDate(
        latitude: 30.0444,
        longitude: 31.2357,
        offsetHoursForDate: (date) =>
            date.isBefore(DateTime(2026, 4, 24)) ? 2 : 3,
      );
      final planned = planNotifications(
        calculator: cairo(),
        calculatorForDate: forDate,
        settings: NotificationSettings(daysAhead: 4),
        now: DateTime(2026, 4, 22, 0, 1),
      );
      ScheduledNotification dhuhrOn(int day) => planned.singleWhere(
        (n) => n.prayer == Prayer.dhuhr && n.scheduledAt.day == day,
      );
      expect(
        dhuhrOn(23).scheduledAt,
        cairo(offset: 2).calculate(DateTime(2026, 4, 23)).dhuhr,
      );
      expect(
        dhuhrOn(24).scheduledAt,
        cairo(offset: 3).calculate(DateTime(2026, 4, 24)).dhuhr,
      );
      // الفرق بين اليومين ساعة الانتقال تقريبًا، لا دقائق فلكية فقط.
      final jump = dhuhrOn(24).scheduledAt
          .difference(dhuhrOn(23).scheduledAt.add(const Duration(days: 1)));
      expect(jump.inMinutes, inInclusiveRange(50, 70));
      expect(planned.map((n) => n.id).toSet(), hasLength(planned.length));
    });
  });

  group('المجدول: إعادة مشروطة بلا تكرار', () {
    test('بدء/عودة/منطقة/إذن/يوم/ساعة للخلف بالترتيب', () async {
      final port = _FakePort();
      var now = DateTime(2026, 12, 19, 8);
      var offset = const Duration(hours: 2);
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(),
        clock: () => now,
        timezoneOffsetProvider: () => offset,
      );
      final settings = NotificationSettings(daysAhead: 3);
      Future<NotificationRescheduleReason?> check() =>
          scheduler.rescheduleIfNeeded(calculator: cairo(), settings: settings);

      expect(await check(), NotificationRescheduleReason.firstRun);
      expect(port.scheduled, isNotEmpty);
      final logAfterFirst = port.log.length;

      // عودة سريعة: لا إلغاء ولا جدولة ولا تكرار.
      now = now.add(const Duration(minutes: 10));
      expect(await check(), isNull);
      expect(port.log, hasLength(logAfterFirst));

      // سفر لمنطقة أخرى.
      offset = const Duration(hours: 3);
      expect(await check(), NotificationRescheduleReason.timezoneOffsetChanged);
      expect(await check(), isNull);

      // سحب الإذن ثم منحه من إعدادات النظام.
      port.permissionState = false;
      expect(await check(), NotificationRescheduleReason.permissionChanged);
      // الجدولة مستمرة رغم الرفض: المعلّق محفوظ ليصل عند المنح.
      expect(port.scheduled, isNotEmpty);
      port.permissionState = true;
      expect(await check(), NotificationRescheduleReason.permissionChanged);

      // عبور منتصف الليل يمدّ الأفق ليوم أبعد.
      final lastDayBefore = port.scheduled.values
          .map((n) => n.scheduledAt.day)
          .reduce((a, b) => a > b ? a : b);
      now = DateTime(2026, 12, 20, 0, 3);
      expect(await check(), NotificationRescheduleReason.dayChanged);
      final lastDayAfter = port.scheduled.values
          .map((n) => n.scheduledAt.day)
          .reduce((a, b) => a > b ? a : b);
      expect(lastDayAfter, greaterThan(lastDayBefore));

      // ضبط ساعة للخلف.
      now = DateTime(2026, 12, 19, 22);
      expect(await check(), NotificationRescheduleReason.clockMovedBack);
    });

    test('تبديل اللغة: العودة التالية تعيد الجدولة بنصوصها', () async {
      final port = _FakePort();
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(),
        clock: () => DateTime(2026, 12, 19, 8),
        timezoneOffsetProvider: () => const Duration(hours: 2),
      );
      final settings = NotificationSettings(daysAhead: 1);
      Future<NotificationRescheduleReason?> check() =>
          scheduler.rescheduleIfNeeded(calculator: cairo(), settings: settings);
      try {
        await LanguageController.instance.setLanguage(AppLanguage.ar);
        expect(await check(), NotificationRescheduleReason.firstRun);
        expect(
          port.scheduled.values.every((n) => n.title.contains('صلاة')),
          isTrue,
        );
        expect(await check(), isNull);

        // المستخدم بدّل لغة الواجهة؛ عودة سريعة في اليوم والإزاحة
        // نفسيهما كانت تترك المعلّق بالعربية حتى منتصف الليل.
        await LanguageController.instance.setLanguage(AppLanguage.en);
        expect(await check(), NotificationRescheduleReason.languageChanged);
        expect(
          port.scheduled.values.every((n) => n.title.contains('prayer')),
          isTrue,
        );
        expect(await check(), isNull);
      } finally {
        await LanguageController.instance.setLanguage(AppLanguage.ar);
      }
    });

    test('فشل جزئي لا يترك بصمة: العودة التالية تعيد المحاولة', () async {
      final port = _FakePort()..scheduleFailuresLeft = 1;
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(),
        clock: () => DateTime(2026, 12, 19, 8),
        timezoneOffsetProvider: () => const Duration(hours: 2),
      );
      final settings = NotificationSettings(daysAhead: 1);
      await expectLater(
        scheduler.rescheduleIfNeeded(calculator: cairo(), settings: settings),
        throwsStateError,
      );
      // لا بصمة نجاح، فالمحاولة التالية firstRun لا «لا عمل».
      expect(
        await scheduler.rescheduleIfNeeded(
          calculator: cairo(),
          settings: settings,
        ),
        NotificationRescheduleReason.firstRun,
      );
      // ٨ صباحًا: الفجر فات، تبقى أربع صلوات اليوم.
      expect(port.scheduled, hasLength(4));
    });

    test('يتيم معلّق خارج النافذة يُلغى ومعرف أجنبي لا يُلمس', () async {
      final port = _FakePort();
      final orphanId = notificationIdFor(DateTime(2027, 6, 1), 0);
      const foreignId = 123456789; // خانة ٩: ليست منا
      for (final id in [orphanId, foreignId]) {
        port.scheduled[id] = ScheduledNotification(
          id: id,
          kind: NotificationKind.prayer,
          prayer: Prayer.fajr,
          scheduledAt: DateTime(2027, 6, 1, 5),
          title: 'قديم',
          body: 'قديم',
        );
      }
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(),
        clock: () => DateTime(2026, 12, 19, 8),
      );
      await scheduler.reschedule(
        calculator: cairo(),
        settings: NotificationSettings(daysAhead: 1),
      );
      expect(port.scheduled.containsKey(orphanId), isFalse);
      expect(port.scheduled.containsKey(foreignId), isTrue);
    });

    test('تعذّر قائمة المعلّق: نافذة الأيام بديلًا والخطأ يُبلَّغ', () async {
      final port = _FakePort()..failPending = true;
      final staleId = notificationIdFor(DateTime(2026, 12, 25), 0);
      port.scheduled[staleId] = ScheduledNotification(
        id: staleId,
        kind: NotificationKind.prayer,
        prayer: Prayer.fajr,
        scheduledAt: DateTime(2026, 12, 25, 5),
        title: 'قديم',
        body: 'قديم',
      );
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(),
        clock: () => DateTime(2026, 12, 19, 8),
        timezoneOffsetProvider: () => const Duration(hours: 2),
      );
      final settings = NotificationSettings(daysAhead: 1);
      await expectLater(
        scheduler.reschedule(calculator: cairo(), settings: settings),
        throwsStateError,
      );
      // رغم الخطأ: القديم داخل النافذة أُلغي والخطة جُدولت.
      expect(port.scheduled.containsKey(staleId), isFalse);
      expect(port.scheduled, hasLength(4));
      // وبلا بصمة، فالفحص التالي يعيد المحاولة وينجح بعد زوال العطل.
      port.failPending = false;
      expect(
        await scheduler.rescheduleIfNeeded(
          calculator: cairo(),
          settings: settings,
        ),
        NotificationRescheduleReason.firstRun,
      );
    });

    test('تبديلان سريعان: الحفظ البطيء الأول لا يغلب الثاني', () async {
      final port = _FakePort();
      final store = _SlowFirstSaveStore();
      final scheduler = NotificationScheduler(
        port: port,
        store: store,
        clock: () => DateTime(2026, 12, 19, 0, 1),
      );
      final first = NotificationSettings(daysAhead: 1);
      final second = first.withPrayer(Prayer.fajr, false);
      final a = scheduler.applySettings(calculator: cairo(), settings: first);
      final b = scheduler.applySettings(calculator: cairo(), settings: second);
      await Future.wait([a, b]);
      expect(await store.load(), second);
      expect(
        port.scheduled.values.any((n) => n.prayer == Prayer.fajr),
        isFalse,
      );
      expect(port.scheduled, hasLength(4));
    });
  });

  group('رفض الإذن في الواجهة', () {
    Future<void> pumpCard(
      WidgetTester tester, {
      required bool? permission,
      required NotificationSettings settings,
      VoidCallback? onRequest,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NotificationSettingsCard(
              settings: settings,
              permissionGranted: permission,
              onRequestPermission: onRequest,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    testWidgets('مرفوض ومفاتيح مفعّلة: تنبيه وزر طلب صريح', (tester) async {
      var requests = 0;
      await pumpCard(
        tester,
        permission: false,
        settings: NotificationSettings(),
        onRequest: () => requests++,
      );
      expect(find.byKey(const ValueKey('notif-permission-denied')), findsOne);
      await tester.tap(find.byKey(const ValueKey('notif-permission-request')));
      expect(requests, 1);
    });

    testWidgets('ممنوح أو مجهول أو كل شيء مطفأ: لا تنبيه', (tester) async {
      await pumpCard(
        tester,
        permission: true,
        settings: NotificationSettings(),
      );
      expect(
        find.byKey(const ValueKey('notif-permission-denied')),
        findsNothing,
      );
      await pumpCard(
        tester,
        permission: null,
        settings: NotificationSettings(),
      );
      expect(
        find.byKey(const ValueKey('notif-permission-denied')),
        findsNothing,
      );
      await pumpCard(
        tester,
        permission: false,
        settings: NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: false},
        ),
      );
      expect(
        find.byKey(const ValueKey('notif-permission-denied')),
        findsNothing,
      );
    });
  });
}
