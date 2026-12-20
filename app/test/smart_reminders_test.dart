import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/wird.dart';

// حدود التذكيرات الذكية الهادئة: استحقاق/تأخر فعلي فقط، سقف
// إشعارين في اليوم، ساعات هدوء، لا تكرار لنفس السبب، إيقاف كلي
// ولكل نوع، ومعرفات الأذان/الورد القائمة بلا مساس.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late WirdMushafIndex index;
  final jan1 = DateTime(2026, 1, 1);
  DateTime jan(int day, [int hour = 0, int minute = 0]) =>
      DateTime(2026, 1, day, hour, minute);

  setUpAll(() async {
    index = WirdMushafIndex.fromData(await QuranData.load());
  });

  /// خطة حفظ فيها نطاق واحد حُفظ ١ يناير واستحقاقه المتباعد ٢ يناير.
  HifzPlan hifzDueJan2() => HifzPlan.create(
    index: index,
    settings: HifzSettings(amountPerDay: 10),
    startDate: jan1,
  ).completeSabaq(jan1, ReviewOutcome.passed);

  /// خطة ورد ٣٠ يومًا من ١ يناير بلا أي إنجاز: متأخرة من ٢ يناير.
  WirdPlan wirdBehind() =>
      WirdPlan.byDuration(index: index, days: 30, startDate: jan1);

  SmartReminderSettings smartOn({
    bool review = true,
    bool wird = true,
    int hour = 17,
    int minute = 0,
    int quietStart = 22 * 60,
    int quietEnd = 7 * 60,
  }) => SmartReminderSettings(
    enabled: true,
    reviewEnabled: review,
    wirdBehindEnabled: wird,
    hour: hour,
    minute: minute,
    quietStartMinuteOfDay: quietStart,
    quietEndMinuteOfDay: quietEnd,
  );

  List<SmartReminderCandidate> planAt(
    DateTime now, {
    SmartReminderSettings? settings,
    HifzPlan? hifz,
    WirdPlan? wird,
    bool dailyWird = false,
    SmartReminderLedger? ledger,
  }) => planSmartReminders(
    settings: settings ?? smartOn(),
    now: now,
    hifzPlan: hifz,
    wirdPlan: wird,
    dailyWirdReminderEnabled: dailyWird,
    ledger: ledger,
  );

  group('الإعدادات والافتراضي', () {
    test('مطفأة افتراضيًا، والنوعان مفعّلان تحت المفتاح الكلي', () {
      final settings = SmartReminderSettings();
      expect(settings.enabled, isFalse);
      expect(settings.anyKindEnabled, isFalse);
      expect(settings.reviewEnabled, isTrue);
      expect(settings.wirdBehindEnabled, isTrue);
      expect(settings.hour, 17);
      expect(settings.quietStartMinuteOfDay, 22 * 60);
      expect(settings.quietEndMinuteOfDay, 7 * 60);
      expect(SmartReminderSettings.maxPerDay, 2);
    });

    test('قيم خارج النطاق في البناء ترفض', () {
      expect(() => SmartReminderSettings(hour: 24), throwsArgumentError);
      expect(() => SmartReminderSettings(minute: 60), throwsArgumentError);
      expect(
        () => SmartReminderSettings(quietStartMinuteOfDay: 1440),
        throwsArgumentError,
      );
      expect(
        () => SmartReminderSettings(quietEndMinuteOfDay: -1),
        throwsArgumentError,
      );
    });

    test('JSON ذهاب وعودة، والتالف يرجع للافتراضي', () {
      final settings = smartOn(review: false, hour: 9, minute: 30);
      expect(SmartReminderSettings.fromJson(settings.toJson()), settings);
      expect(SmartReminderSettings.fromJson(null), SmartReminderSettings());
      expect(SmartReminderSettings.fromJson('x'), SmartReminderSettings());
      final repaired = SmartReminderSettings.fromJson({
        'enabled': true,
        'reviewEnabled': false,
        'hour': 99,
        'quietStart': -5,
      });
      expect(repaired.enabled, isTrue);
      expect(repaired.reviewEnabled, isFalse);
      expect(repaired.wirdBehindEnabled, isTrue);
      expect(repaired.hour, 17);
      expect(repaired.quietStartMinuteOfDay, 22 * 60);
    });

    test('إعدادات إشعارات قديمة بلا قسم ذكي تبقى مطفأة الذكي', () {
      final old = NotificationSettings.decode(
        '{"v":1,"prayers":{"fajr":true},"wirdEnabled":true,'
        '"wirdHour":20,"wirdMinute":0,"daysAhead":7}',
      );
      expect(old.smart.enabled, isFalse);
      expect(old.wirdEnabled, isTrue);
      final withSmart = NotificationSettings(smart: smartOn(hour: 8));
      expect(NotificationSettings.decode(withSmart.encode()), withSmart);
      expect(withSmart.anyEnabled, isTrue);
    });
  });

  group('مراجعة عند استحقاق فعلي فقط', () {
    test('قبل الاستحقاق لا شيء، وعنده وبعده نطاق واحد', () {
      final plan = hifzDueJan2();
      expect(reviewDueCount(plan, jan1), 0);
      expect(reviewDueCount(plan, jan(2)), 1);
      expect(reviewDueCount(plan, jan(10)), 1);
      expect(reviewDueCount(null, jan(10)), 0);
    });

    test('حصة المنزل وحدها ليست استحقاقًا', () {
      // محفوظ سابق للخطة يدخل المنزل فورًا واستحقاقه بعد دورة كاملة.
      final plan = HifzPlan.create(
        index: index,
        settings: HifzSettings(amountPerDay: 10),
        startDate: jan1,
        memorized: {for (var g = 0; g < 70; g++) index.positionAt(g)},
      );
      expect(plan.tasksFor(jan(2)).manzil, isNotEmpty);
      expect(reviewDueCount(plan, jan(2)), 0);
      expect(
        planAt(
          jan(2, 12),
          hifz: plan,
        ).where((c) => c.kind == SmartReminderKind.review),
        isEmpty,
      );
    });

    test('مراجعة النطاق في يومه تزيل استحقاقه', () {
      final graded = hifzDueJan2().gradeChunk(0, ReviewOutcome.passed, jan(2));
      expect(reviewDueCount(graded, jan(2)), 0);
      expect(reviewDueCount(graded, jan(3)), 0);
    });

    test('عدة نطاقات مستحقة تُعدّ كلها', () {
      var plan = HifzPlan.create(
        index: index,
        settings: HifzSettings(amountPerDay: 10),
        startDate: jan1,
      );
      for (var d = 0; d < 3; d++) {
        plan = plan.completeSabaq(
          jan1.add(Duration(days: d)),
          ReviewOutcome.passed,
        );
      }
      // الاستحقاقات: ٢ و٣ و٤ يناير؛ في ٤ يناير الثلاثة مستحقة.
      expect(reviewDueCount(plan, jan(4)), 3);
    });

    test('تذكير المراجعة لا يظهر قبل يوم الاستحقاق', () {
      final candidates = planAt(
        jan1.add(const Duration(hours: 12)),
        hifz: hifzDueJan2(),
      );
      final review = candidates
          .where((c) => c.kind == SmartReminderKind.review)
          .toList();
      expect(review, isNotEmpty);
      expect(review.first.reasonDate, jan(2));
      expect(review.first.deliverAt, jan(2, 17));
      expect(review.first.count, 1);
    });
  });

  group('ورد عند تأخر فعلي فقط', () {
    test('ورد اليوم ليس تأخرًا، واليوم التالي بلا إنجاز تأخر', () {
      final plan = wirdBehind();
      expect(wirdBehindDays(plan, jan1), 0);
      expect(wirdBehindDays(plan, jan(2)), 1);
      expect(wirdBehindDays(plan, jan(10)), 9);
      expect(wirdBehindDays(null, jan(10)), 0);
    });

    test('إنجاز الورد يزيل التأخر، والختمة المكتملة بلا تذكير', () {
      final caughtUp = wirdBehind().completeCurrentDay();
      expect(wirdBehindDays(caughtUp, jan(2)), 0);
      final done = WirdPlan.byPagesPerDay(
        index: index,
        pagesPerDay: 604,
        startDate: jan1,
      ).completeCurrentDay();
      expect(done.isComplete, isTrue);
      expect(wirdBehindDays(done, jan(10)), 0);
    });

    test('لا تذكير ورد في موعده، ويظهر عند التأخر', () {
      expect(
        planAt(
          jan1.add(const Duration(hours: 12)),
          wird: wirdBehind(),
        ).where((c) => c.kind == SmartReminderKind.wirdBehind).first.reasonDate,
        jan(2),
      );
      final behind = planAt(jan(10, 12), wird: wirdBehind());
      expect(behind.first.kind, SmartReminderKind.wirdBehind);
      expect(behind.first.deliverAt, jan(10, 17));
    });

    test('تذكير الورد اليومي المعتاد يكتم تذكير التأخر الذكي', () {
      final candidates = planAt(
        jan(10, 12),
        wird: wirdBehind(),
        dailyWird: true,
      );
      expect(
        candidates.where((c) => c.kind == SmartReminderKind.wirdBehind),
        isEmpty,
      );
    });
  });

  group('إيقاف كلي ولكل نوع', () {
    test('المفتاح الكلي مطفأ = لا شيء ولو استحق كل شيء', () {
      expect(
        planAt(
          jan(10, 12),
          settings: SmartReminderSettings(),
          hifz: hifzDueJan2(),
          wird: wirdBehind(),
        ),
        isEmpty,
      );
    });

    test('إطفاء نوع يبقي الآخر فقط', () {
      final noReview = planAt(
        jan(10, 12),
        settings: smartOn(review: false),
        hifz: hifzDueJan2(),
        wird: wirdBehind(),
      );
      expect(noReview, isNotEmpty);
      expect(
        noReview.every((c) => c.kind == SmartReminderKind.wirdBehind),
        isTrue,
      );
      final noWird = planAt(
        jan(10, 12),
        settings: smartOn(wird: false),
        hifz: hifzDueJan2(),
        wird: wirdBehind(),
      );
      expect(noWird.every((c) => c.kind == SmartReminderKind.review), isTrue);
      expect(
        planAt(
          jan(10, 12),
          settings: smartOn(review: false, wird: false),
          hifz: hifzDueJan2(),
          wird: wirdBehind(),
        ),
        isEmpty,
      );
    });

    test('بلا خطط لا تذكيرات (لا تخمين)', () {
      expect(planAt(jan(10, 12)), isEmpty);
    });
  });

  group('ساعات الهدوء', () {
    test('حدود الهدوء الليلية: البداية داخلة والنهاية خارجة', () {
      final settings = smartOn();
      expect(isInQuietHours(jan(10, 21, 59), settings), isFalse);
      expect(isInQuietHours(jan(10, 22), settings), isTrue);
      expect(isInQuietHours(jan(10, 23, 30), settings), isTrue);
      expect(isInQuietHours(jan(10, 3), settings), isTrue);
      expect(isInQuietHours(jan(10, 6, 59), settings), isTrue);
      expect(isInQuietHours(jan(10, 7), settings), isFalse);
      expect(isInQuietHours(jan(10, 17), settings), isFalse);
    });

    test('الترحيل لنهاية الهدوء: مساءً للغد وصباحًا لليوم نفسه', () {
      final settings = smartOn();
      expect(deferOutOfQuietHours(jan(10, 23), settings), jan(11, 7));
      expect(deferOutOfQuietHours(jan(10, 3), settings), jan(10, 7));
      expect(deferOutOfQuietHours(jan(10, 17), settings), jan(10, 17));
    });

    test('هدوء نهاري لا يعبر منتصف الليل، وتساوي الطرفين يعطّله', () {
      final siesta = smartOn(quietStart: 13 * 60, quietEnd: 15 * 60);
      expect(isInQuietHours(jan(10, 14), siesta), isTrue);
      expect(isInQuietHours(jan(10, 23), siesta), isFalse);
      expect(deferOutOfQuietHours(jan(10, 14), siesta), jan(10, 15));
      final off = smartOn(quietStart: 22 * 60, quietEnd: 22 * 60);
      expect(off.quietEnabled, isFalse);
      expect(isInQuietHours(jan(10, 23), off), isFalse);
      expect(deferOutOfQuietHours(jan(10, 23), off), jan(10, 23));
    });

    test('وقت تذكير داخل الهدوء يصل عند نهايتها لا داخلها', () {
      final evening = planAt(
        jan(10, 12),
        settings: smartOn(hour: 23, wird: false),
        hifz: hifzDueJan2(),
      );
      expect(evening.first.deliverAt, jan(11, 7));
      expect(
        evening.every((c) => !isInQuietHours(c.deliverAt, smartOn())),
        isTrue,
      );
      final early = planAt(
        jan(10, 1),
        settings: smartOn(hour: 3, wird: false),
        hifz: hifzDueJan2(),
      );
      expect(early.first.deliverAt, jan(10, 7));
    });
  });

  group('السقف اليومي والأفق وعدم التعويض', () {
    test('استحقاق وتأخر معًا = إشعاران في اليوم لا أكثر، أفق ٣ أيام', () {
      final candidates = planAt(
        jan(10, 12),
        hifz: hifzDueJan2(),
        wird: wirdBehind(),
      );
      expect(candidates, hasLength(2 * SmartReminderSettings.horizonDays));
      final perDay = <int, int>{};
      for (final c in candidates) {
        perDay[c.deliverAt.day] = (perDay[c.deliverAt.day] ?? 0) + 1;
      }
      expect(perDay.values.every((n) => n <= 2), isTrue);
      expect(perDay.keys.toSet(), {10, 11, 12});
    });

    test('ما أُطلق فعلًا اليوم يُحسب في السقف فيمنع المزيد اليوم', () {
      // سببان من أمس رحّلهما الهدوء فأُطلقا صباح اليوم: السقف ممتلئ.
      final ledger = SmartReminderLedger({
        'review:2026-01-09': jan(10, 7),
        'wirdBehind:2026-01-09': jan(10, 7),
      });
      final candidates = planAt(
        jan(10, 12),
        hifz: hifzDueJan2(),
        wird: wirdBehind(),
        ledger: ledger,
      );
      expect(candidates.where((c) => c.deliverAt.day == 10), isEmpty);
      expect(candidates.where((c) => c.deliverAt.day == 11), hasLength(2));
    });

    test('إطلاق واحد اليوم يترك مكانًا واحدًا فقط', () {
      final ledger = SmartReminderLedger({'review:2026-01-09': jan(10, 7)});
      final today = planAt(
        jan(10, 12),
        hifz: hifzDueJan2(),
        wird: wirdBehind(),
        ledger: ledger,
      ).where((c) => c.deliverAt.day == 10).toList();
      expect(today, hasLength(1));
      expect(today.single.kind, SmartReminderKind.review);
    });

    test('فات وقت اليوم = لا تعويض فوري، الغد إن بقي السبب', () {
      final candidates = planAt(
        jan(10, 18),
        settings: smartOn(wird: false),
        hifz: hifzDueJan2(),
      );
      expect(candidates.first.deliverAt, jan(11, 17));
      expect(candidates.first.reasonDate, jan(11));
    });
  });

  group('لا تكرار لنفس السبب', () {
    test('سبب أُطلق فعلًا لا يُذكَّر ثانية ولو تغيّر الوقت بعده', () {
      final ledger = SmartReminderLedger({'review:2026-01-10': jan(10, 17)});
      final candidates = planAt(
        jan(10, 18),
        settings: smartOn(hour: 19),
        hifz: hifzDueJan2(),
        wird: wirdBehind(),
        ledger: ledger,
      );
      final today = candidates.where((c) => c.deliverAt.day == 10).toList();
      expect(today.where((c) => c.kind == SmartReminderKind.review), isEmpty);
      // النوع الآخر ما زال ضمن السقف (أُطلق واحد + هذا = إشعاران).
      expect(today.single.kind, SmartReminderKind.wirdBehind);
      // وسبب الغد جديد فيُذكَّر.
      expect(
        candidates.any(
          (c) => c.kind == SmartReminderKind.review && c.reasonDate == jan(11),
        ),
        isTrue,
      );
    });

    test('سبب مجدول مستقبلًا يمكن نقله بتغيير الوقت قبل إطلاقه', () {
      final ledger = SmartReminderLedger({'review:2026-01-10': jan(10, 17)});
      final candidates = planAt(
        jan(10, 12),
        settings: smartOn(hour: 18, wird: false),
        hifz: hifzDueJan2(),
        ledger: ledger,
      );
      expect(candidates.first.deliverAt, jan(10, 18));
      expect(candidates.first.reasonKey, 'review:2026-01-10');
    });

    test('السجلّ: حفظ وقراءة متسامحة وتقليم القديم', () {
      final ledger = SmartReminderLedger.empty.withScheduled([
        SmartReminderCandidate(
          kind: SmartReminderKind.review,
          reasonDate: jan(10),
          deliverAt: jan(10, 17),
          count: 1,
        ),
      ]);
      final decoded = SmartReminderLedger.decode(ledger.encode());
      expect(decoded.entries, ledger.entries);
      expect(SmartReminderLedger.decode('تالف').entries, isEmpty);
      expect(SmartReminderLedger.decode(null).entries, isEmpty);
      expect(ledger.prune(jan(10)).entries, hasLength(1));
      expect(ledger.prune(DateTime(2026, 3, 1)).entries, isEmpty);
      expect(ledger.firedReasonKeys(jan(10, 12)), isEmpty);
      expect(ledger.firedReasonKeys(jan(10, 18)), {'review:2026-01-10'});
      expect(ledger.firedCountOn(jan(10), jan(10, 18)), 1);
    });
  });

  group('نصوص هادئة بلا لوم', () {
    test('عربي وإنجليزي، وعدد المراجعة ظاهر وأيام التأخر مخفية', () {
      final review = SmartReminderCandidate(
        kind: SmartReminderKind.review,
        reasonDate: jan(10),
        deliverAt: jan(10, 17),
        count: 3,
      );
      final wird = SmartReminderCandidate(
        kind: SmartReminderKind.wirdBehind,
        reasonDate: jan(10),
        deliverAt: jan(10, 17),
        count: 9,
      );
      for (final english in [false, true]) {
        final reviewText = smartReminderText(review, english: english);
        final wirdText = smartReminderText(wird, english: english);
        // العدد بأرقام لغة النص: مشرقية عربيًا وغربية إنجليزيًا.
        expect(reviewText.body, contains(english ? '3' : '٣'));
        expect(wirdText.body, isNot(contains('9')));
        for (final text in [reviewText, wirdText]) {
          for (final blame in [
            'تأخرت',
            'فاتك',
            'لم تقرأ',
            'لم تراجع',
            'behind',
            'missed',
            'late',
            'failed',
          ]) {
            expect(
              '${text.title} ${text.body}'.toLowerCase(),
              isNot(contains(blame)),
              reason: blame,
            );
          }
        }
      }
    });
  });

  group('الدمج مع نظام الإشعارات القائم', () {
    PrayerCalculator cairo() => PrayerCalculator(
      latitude: 30.0444,
      longitude: 31.2357,
      timezoneOffsetHours: 2,
    );

    test('خانات ذكية جديدة ومعرفات الأذان/الورد كما هي', () {
      final base = NotificationSettings(wirdEnabled: true, daysAhead: 3);
      final withoutSmart = planNotifications(
        calculator: cairo(),
        settings: base,
        now: jan(10, 0, 1),
        hifzPlan: hifzDueJan2(),
        wirdPlan: wirdBehind(),
      );
      expect(withoutSmart.where((n) => n.reasonKey != null), isEmpty);

      final withSmart = planNotifications(
        calculator: cairo(),
        settings: base.copyWith(smart: smartOn()),
        now: jan(10, 0, 1),
        hifzPlan: hifzDueJan2(),
        wirdPlan: wirdBehind(),
      );
      // كل إشعار قائم بقي بمعرفه ووقته ونصه.
      for (final old in withoutSmart) {
        expect(withSmart, contains(old), reason: '$old');
      }
      final smart = withSmart.where((n) => n.reasonKey != null).toList();
      // الورد اليومي مفعّل فيكتم ذكي التأخر؛ تبقى المراجعة فقط.
      expect(smart, isNotEmpty);
      expect(smart.every((n) => n.kind == NotificationKind.review), isTrue);
      for (final n in smart) {
        expect(n.id, notificationIdFor(n.scheduledAt, reviewSlot));
        expect(n.payload, 'review');
      }
      expect(withSmart.map((n) => n.id).toSet(), hasLength(withSmart.length));
    });

    test('تذكير تأخر الورد بخانته وحمولة الورد', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: false},
          smart: smartOn(review: false),
          daysAhead: 1,
        ),
        now: jan(10, 12),
        wirdPlan: wirdBehind(),
      );
      final smart = planned.where((n) => n.reasonKey != null).toList();
      expect(smart, isNotEmpty);
      expect(smart.first.kind, NotificationKind.wirdBehind);
      expect(smart.first.id, notificationIdFor(jan(10), wirdBehindSlot));
      expect(smart.first.payload, 'wird');
      expect(smart.first.scheduledAt, jan(10, 17));
    });

    test('أقصى أفق وكل الخانات: لا تجاوز لحد iOS والأذان محمي', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: true},
          wirdEnabled: true,
          smart: smartOn(),
          daysAhead: NotificationSettings.maxDaysAhead,
        ),
        now: jan(10, 0, 1),
        hifzPlan: hifzDueJan2(),
        wirdPlan: wirdBehind(),
      );
      expect(planned.length, lessThanOrEqualTo(maxPendingNotifications));
      expect(
        planned.where((n) => n.kind == NotificationKind.prayer),
        hasLength(6 * NotificationSettings.maxDaysAhead),
      );
      expect(
        planned.where((n) => n.kind == NotificationKind.wird),
        hasLength(NotificationSettings.maxDaysAhead),
      );
    });

    test('المعرفات المُدارة تشمل الخانات الذكية والقديمة معًا', () {
      final ids = managedNotificationIds(jan(10)).toSet();
      for (var slot = 0; slot <= wirdBehindSlot; slot++) {
        expect(ids, contains(notificationIdFor(jan(10), slot)));
      }
    });
  });

  group('المجدول والسجلّ', () {
    test(
      'جدولة ذكية تُسجَّل، ولا تتكرر بعد إطلاقها، والإطفاء يلغيها',
      () async {
        final port = _FakePort();
        final ledgerStore = MemorySmartReminderLedgerStore();
        var now = jan(10, 12);
        final scheduler = NotificationScheduler(
          port: port,
          store: MemoryNotificationSettingsStore(),
          ledgerStore: ledgerStore,
          clock: () => now,
        );
        final settings = NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: false},
          smart: smartOn(),
          daysAhead: 1,
        );
        final calculator = PrayerCalculator(
          latitude: 30.0444,
          longitude: 31.2357,
          timezoneOffsetHours: 2,
        );

        final first = await scheduler.reschedule(
          calculator: calculator,
          settings: settings,
          hifzPlan: hifzDueJan2(),
          wirdPlan: wirdBehind(),
        );
        expect(first.where((n) => n.reasonKey != null), hasLength(6));
        expect(ledgerStore.current.entries.keys, contains('review:2026-01-10'));
        expect(
          ledgerStore.current.entries.keys,
          contains('wirdBehind:2026-01-10'),
        );

        // أُطلق تذكيرا اليوم (١٧:٠٠) ثم غيّر المستخدم الوقت إلى ١٩:٠٠
        // وأعاد الجدولة ١٨:٠٠: لا تكرار لسببي اليوم.
        now = jan(10, 18);
        final second = await scheduler.reschedule(
          calculator: calculator,
          settings: settings.copyWith(smart: smartOn(hour: 19)),
          hifzPlan: hifzDueJan2(),
          wirdPlan: wirdBehind(),
        );
        expect(
          second.where((n) => n.reasonKey != null && n.scheduledAt.day == 10),
          isEmpty,
        );
        expect(
          port.scheduled.values.where(
            (n) => n.reasonKey != null && n.scheduledAt.day == 10,
          ),
          isEmpty,
        );

        // الإطفاء الكلي يلغي كل الذكي المجدول.
        final third = await scheduler.reschedule(
          calculator: calculator,
          settings: settings.copyWith(smart: SmartReminderSettings()),
          hifzPlan: hifzDueJan2(),
          wirdPlan: wirdBehind(),
        );
        expect(third.where((n) => n.reasonKey != null), isEmpty);
        expect(
          port.scheduled.values.where((n) => n.reasonKey != null),
          isEmpty,
        );
      },
    );
  });

  testWidgets('بطاقة الإعدادات: مفتاح كلي يكشف النوعين والهدوء', (
    tester,
  ) async {
    NotificationSettings? changed;
    var settings = NotificationSettings();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              child: NotificationSettingsCard(
                settings: settings,
                onChanged: (next) => setState(() {
                  settings = next;
                  changed = next;
                }),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('smart-reminders-review')), findsNothing);
    await tester.ensureVisible(
      find.byKey(const ValueKey('smart-reminders-master')),
    );
    await tester.tap(find.byKey(const ValueKey('smart-reminders-master')));
    await tester.pump();
    expect(changed?.smart.enabled, isTrue);
    expect(
      find.byKey(const ValueKey('smart-reminders-review')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-reminders-wird-behind')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-reminders-quiet-start')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-reminders-quiet-end')),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('smart-reminders-review')),
    );
    await tester.tap(find.byKey(const ValueKey('smart-reminders-review')));
    await tester.pump();
    expect(changed?.smart.reviewEnabled, isFalse);
    expect(changed?.smart.wirdBehindEnabled, isTrue);
  });
}

class _FakePort implements NotificationPort {
  final Map<int, ScheduledNotification> scheduled = {};

  @override
  Future<void> initialize() async {}

  @override
  Future<bool?> requestPermissions({
    bool exactAlarm = false,
    bool force = false,
  }) async => true;

  @override
  Future<bool?> checkPermissions() async => true;

  @override
  Future<List<int>> pendingIds() async => scheduled.keys.toList();

  @override
  Future<void> schedule(ScheduledNotification notification) async {
    scheduled[notification.id] = notification;
  }

  @override
  Future<void> cancel(int id) async {
    scheduled.remove(id);
  }
}
