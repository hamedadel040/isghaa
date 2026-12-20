import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';

// القاهرة شتاءً UTC+2، كما في اختبارات المواقيت.
PrayerCalculator cairo() => PrayerCalculator(
  latitude: 30.0444,
  longitude: 31.2357,
  timezoneOffsetHours: 2,
);

// مدينة أخرى بإزاحة مختلفة لاختبار تغير الموقع (الرياض UTC+3).
PrayerCalculator riyadh() => PrayerCalculator(
  latitude: 24.7136,
  longitude: 46.6753,
  timezoneOffsetHours: 3,
  method: CalculationMethod.ummAlQura,
);

/// منفذ وهمي يسجل الحالة كما يراها نظام التشغيل: خريطة معرف -> إشعار،
/// وسجل إلغاءات، وترتيب العمليات.
class FakeNotificationPort implements NotificationPort {
  final Map<int, ScheduledNotification> scheduled = {};
  final List<int> cancelled = [];
  final List<String> log = [];
  bool initialized = false;
  bool? permissionResult = true;
  bool? lastExactAlarmRequest;

  /// حالة الإذن كما يراها النظام؛ تتغير في الاختبارات كأن
  /// المستخدم منحها/سحبها من إعدادات الجهاز.
  bool? permissionState = true;

  /// محاكاة تعذّر قراءة قائمة المعلّق من النظام.
  bool failPending = false;

  @override
  Future<void> initialize() async => initialized = true;

  @override
  Future<bool?> requestPermissions({
    bool exactAlarm = false,
    bool force = false,
  }) async {
    lastExactAlarmRequest = exactAlarm;
    permissionState = permissionResult;
    return permissionResult;
  }

  @override
  Future<bool?> checkPermissions() async => permissionState;

  @override
  Future<List<int>> pendingIds() async {
    if (failPending) throw StateError('pending unavailable');
    return scheduled.keys.toList();
  }

  @override
  Future<void> schedule(ScheduledNotification notification) async {
    scheduled[notification.id] = notification;
    log.add('schedule:${notification.id}');
  }

  @override
  Future<void> cancel(int id) async {
    scheduled.remove(id);
    cancelled.add(id);
    log.add('cancel:$id');
  }
}

void main() {
  final midnight = DateTime(2026, 12, 19, 0, 1);

  group('جدولة يوم كامل', () {
    test('الصلوات الست بمواقيت الحاسبة، مرتبة، بمعرفات فريدة ثابتة', () {
      final settings = NotificationSettings(
        prayerEnabled: {for (final p in Prayer.values) p: true},
        daysAhead: 1,
      );
      final planned = planNotifications(
        calculator: cairo(),
        settings: settings,
        now: midnight,
      );

      expect(planned, hasLength(6));
      final times = cairo().calculate(midnight);
      for (final entry in times.ordered) {
        final notification = planned.singleWhere(
          (n) => n.prayer == entry.prayer,
        );
        expect(notification.scheduledAt, entry.time);
        expect(notification.kind, NotificationKind.prayer);
        expect(
          notification.id,
          notificationIdFor(midnight, entry.prayer.index),
        );
        expect(notification.payload, 'prayer:${entry.prayer.name}');
      }
      // مرتبة زمنيًا ومعرفاتها لا تتكرر.
      final sorted = [...planned]
        ..sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
      expect(planned, sorted);
      expect(planned.map((n) => n.id).toSet(), hasLength(6));
    });

    test('الافتراضي: خمس صلوات بلا شروق وبلا ورد، لأيام قادمة', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: NotificationSettings(),
        now: midnight,
      );
      expect(planned, hasLength(5 * NotificationSettings.defaultDaysAhead));
      expect(planned.any((n) => n.prayer == Prayer.sunrise), isFalse);
      expect(planned.any((n) => n.kind == NotificationKind.wird), isFalse);
      expect(planned.map((n) => n.id).toSet(), hasLength(planned.length));
      expect(planned.every((n) => n.scheduledAt.isAfter(midnight)), isTrue);
    });

    test('ما فات وقته اليوم يُستبعد', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: NotificationSettings(daysAhead: 1),
        now: DateTime(2026, 12, 19, 23, 59),
      );
      expect(planned, isEmpty);
    });

    test('أقصى أفق لا يتجاوز حد iOS (٦٤ معلقًا)', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: true},
          wirdEnabled: true,
          daysAhead: NotificationSettings.maxDaysAhead,
        ),
        now: midnight,
      );
      expect(planned.length, lessThanOrEqualTo(64));
      expect(planned.map((n) => n.id).toSet(), hasLength(planned.length));
    });
  });

  group('إيقاف صلاة يستبعدها', () {
    test('إطفاء الفجر والمغرب يزيلهما فقط', () {
      final settings = NotificationSettings(daysAhead: 3)
          .withPrayer(Prayer.fajr, false)
          .withPrayer(Prayer.maghrib, false);
      final planned = planNotifications(
        calculator: cairo(),
        settings: settings,
        now: midnight,
      );
      expect(planned.any((n) => n.prayer == Prayer.fajr), isFalse);
      expect(planned.any((n) => n.prayer == Prayer.maghrib), isFalse);
      for (final prayer in [Prayer.dhuhr, Prayer.asr, Prayer.isha]) {
        expect(
          planned.where((n) => n.prayer == prayer),
          hasLength(3),
          reason: prayer.arabicName,
        );
      }
    });

    test('إطفاء الكل = لا إشعارات', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: false},
        ),
        now: midnight,
      );
      expect(planned, isEmpty);
    });
  });

  group('تذكير الورد', () {
    test('يومي بالوقت المختار ونص اليوم لليوم وحده', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: false},
          wirdEnabled: true,
          wirdHour: 20,
          wirdMinute: 30,
          daysAhead: 3,
        ),
        now: midnight,
        wirdBody: 'من الفاتحة 1 إلى البقرة 141',
      );
      expect(planned, hasLength(3));
      for (var i = 0; i < 3; i++) {
        expect(planned[i].kind, NotificationKind.wird);
        expect(planned[i].prayer, isNull);
        expect(planned[i].payload, 'wird');
        // نطاق ورد اليوم لا يُلصق بتذكير الغد وبعده.
        expect(
          planned[i].body,
          i == 0
              ? 'من الفاتحة 1 إلى البقرة 141'
              : 'حان وقت وردك اليومي من القرآن',
        );
        expect(planned[i].scheduledAt, DateTime(2026, 12, 19 + i, 20, 30));
        expect(
          planned[i].id,
          notificationIdFor(DateTime(2026, 12, 19 + i), wirdSlot),
        );
      }
    });

    test('وقت ورد فات اليوم يبدأ من الغد', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: false},
          wirdEnabled: true,
          wirdHour: 6,
          wirdMinute: 0,
          daysAhead: 2,
        ),
        now: DateTime(2026, 12, 19, 7),
      );
      expect(planned, hasLength(1));
      expect(planned.single.scheduledAt, DateTime(2026, 12, 20, 6));
    });
  });

  group('إعادة الجدولة تلغي القديم', () {
    test('تغير الإعدادات: القديم كله ملغى ولا يبقى فجر مطفأ', () async {
      final port = FakeNotificationPort();
      final store = MemoryNotificationSettingsStore();
      final scheduler = NotificationScheduler(
        port: port,
        store: store,
        clock: () => midnight,
      );

      final first = await scheduler.reschedule(
        calculator: cairo(),
        settings: NotificationSettings(daysAhead: 7),
      );
      expect(port.scheduled.keys.toSet(), first.map((n) => n.id).toSet());
      final firstIds = first.map((n) => n.id).toSet();
      port.cancelled.clear();
      port.log.clear();

      final updated = NotificationSettings(daysAhead: 7)
          .withPrayer(Prayer.fajr, false)
          .copyWith(wirdEnabled: true, wirdHour: 21, wirdMinute: 15);
      final second = await scheduler.applySettings(
        calculator: cairo(),
        settings: updated,
      );

      // كل إشعار قديم أُلغي قبل أي جدولة جديدة.
      expect(port.cancelled.toSet(), containsAll(firstIds));
      final lastCancel = port.log.lastIndexWhere(
        (e) => e.startsWith('cancel:'),
      );
      final firstSchedule = port.log.indexWhere(
        (e) => e.startsWith('schedule:'),
      );
      expect(lastCancel, lessThan(firstSchedule));
      // الحالة النهائية هي الخطة الجديدة فقط.
      expect(port.scheduled.keys.toSet(), second.map((n) => n.id).toSet());
      expect(
        port.scheduled.values.any((n) => n.prayer == Prayer.fajr),
        isFalse,
      );
      expect(
        port.scheduled.values
            .where((n) => n.kind == NotificationKind.wird)
            .every((n) => n.scheduledAt.hour == 21),
        isTrue,
      );
      // وحُفظت الإعدادات JSON كما هي.
      expect(store.saveCount, 1);
      expect(await store.load(), updated);
    });

    test('تغير الموقع: نفس المعرفات بمواقيت المكان الجديد', () async {
      final port = FakeNotificationPort();
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(),
        clock: () => midnight,
      );
      final settings = NotificationSettings(daysAhead: 2);

      final cairoPlan = await scheduler.reschedule(
        calculator: cairo(),
        settings: settings,
      );
      port.cancelled.clear();
      final riyadhPlan = await scheduler.reschedule(
        calculator: riyadh(),
        settings: settings,
      );

      expect(port.cancelled.toSet(), containsAll(cairoPlan.map((n) => n.id)));
      expect(
        riyadhPlan.map((n) => n.id).toSet(),
        cairoPlan.map((n) => n.id).toSet(),
      );
      final riyadhTimes = riyadh().calculate(midnight);
      final fajr = port.scheduled.values.singleWhere(
        (n) => n.prayer == Prayer.fajr && n.scheduledAt.day == 19,
      );
      expect(fajr.scheduledAt, riyadhTimes.fajr);
      expect(fajr.scheduledAt, isNot(cairo().calculate(midnight).fajr));
    });

    test('إعادة جدولة من المخزن تستخدم الإعدادات المحفوظة', () async {
      final port = FakeNotificationPort();
      final settings = NotificationSettings(daysAhead: 1)
          .withPrayer(Prayer.isha, false);
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(settings),
        clock: () => midnight,
      );
      final planned = await scheduler.rescheduleFromStore(calculator: cairo());
      expect(planned.any((n) => n.prayer == Prayer.isha), isFalse);
      expect(planned, hasLength(4));
    });
  });

  group('متانة إعادة الجدولة', () {
    test('فشل جدولة إشعار واحد لا يمنع الباقي ويُبلَّغ', () async {
      final port = _FlakyPort(failPrayer: Prayer.asr);
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(),
        clock: () => midnight,
      );
      await expectLater(
        scheduler.reschedule(
          calculator: cairo(),
          settings: NotificationSettings(daysAhead: 1),
        ),
        throwsStateError,
      );
      // الأربعة الباقية مجدولة رغم فشل العصر.
      expect(port.scheduled, hasLength(4));
      expect(port.scheduled.values.any((n) => n.prayer == Prayer.asr), isFalse);
    });

    test('إعادتا جدولة متزامنتان لا تتداخلان والأخيرة تكسب', () async {
      final port = _FlakyPort(delay: const Duration(milliseconds: 2));
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(),
        clock: () => midnight,
      );
      final first = scheduler.reschedule(
        calculator: cairo(),
        settings: NotificationSettings(daysAhead: 1),
      );
      final second = scheduler.reschedule(
        calculator: cairo(),
        settings: NotificationSettings(daysAhead: 1)
            .withPrayer(Prayer.fajr, false),
      );
      await Future.wait([first, second]);
      expect(port.scheduled, hasLength(4));
      expect(
        port.scheduled.values.any((n) => n.prayer == Prayer.fajr),
        isFalse,
      );
    });
  });

  group('الإعدادات JSON', () {
    test('ذهاب وعودة بلا فقد', () {
      final settings = NotificationSettings(
        prayerEnabled: {
          Prayer.fajr: true,
          Prayer.sunrise: true,
          Prayer.dhuhr: false,
          Prayer.asr: true,
          Prayer.maghrib: true,
          Prayer.isha: false,
        },
        wirdEnabled: true,
        wirdHour: 5,
        wirdMinute: 45,
        daysAhead: 9,
      );
      expect(NotificationSettings.decode(settings.encode()), settings);
    });

    test('بيانات تالفة أو خارج النطاق ترجع للافتراضي', () {
      expect(NotificationSettings.decode(null), NotificationSettings());
      expect(NotificationSettings.decode('ليس json'), NotificationSettings());
      final repaired = NotificationSettings.fromJson({
        'prayers': {'fajr': false, 'unknown': true, 'isha': 'نعم'},
        'wirdEnabled': true,
        'wirdHour': 99,
        'wirdMinute': -1,
        'daysAhead': 30,
      });
      expect(repaired.isEnabled(Prayer.fajr), isFalse);
      expect(repaired.isEnabled(Prayer.isha), isTrue);
      expect(repaired.wirdEnabled, isTrue);
      expect(repaired.wirdHour, 20);
      expect(repaired.wirdMinute, 0);
      expect(repaired.daysAhead, NotificationSettings.defaultDaysAhead);
    });

    test('قيم خارج النطاق في البناء ترفض', () {
      expect(() => NotificationSettings(daysAhead: 10), throwsArgumentError);
      expect(() => NotificationSettings(wirdHour: 24), throwsArgumentError);
      expect(() => NotificationSettings(wirdMinute: 60), throwsArgumentError);
    });
  });

  testWidgets('بطاقة الإعدادات: مفتاح صلاة ومفتاح الورد يبلّغان التغيير', (
    tester,
  ) async {
    NotificationSettings? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NotificationSettingsCard(
              settings: NotificationSettings(),
              onChanged: (settings) => changed = settings,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('صلاة الفجر'));
    await tester.pump();
    expect(changed?.isEnabled(Prayer.fajr), isFalse);

    await tester.tap(find.text('تذكير الورد اليومي'));
    await tester.pump();
    expect(changed?.wirdEnabled, isTrue);
  });
}

/// منفذ يفشل في صلاة محددة و/أو يتأخر، لاختبار المتانة والتسلسل.
class _FlakyPort extends FakeNotificationPort {
  _FlakyPort({this.failPrayer, this.delay = Duration.zero});

  final Prayer? failPrayer;
  final Duration delay;

  @override
  Future<void> schedule(ScheduledNotification notification) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (notification.prayer == failPrayer) {
      throw StateError('schedule failed');
    }
    await super.schedule(notification);
  }

  @override
  Future<void> cancel(int id) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    await super.cancel(id);
  }
}
