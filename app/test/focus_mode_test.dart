import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/focus_mode.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/mushaf_pages.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

// وضع تركيز القراءة وعدم الإزعاج داخل التطبيق: دخول/خروج، كتم
// التذكيرات الذكية وإشعارات «إصغاء» أثناء الجلسة وبالجدول (لا نظام
// التشغيل)، حفظ التفضيلات داخل المفاتيح المسجّلة نفسها (نسخة
// احتياطية/حذف شامل)، وفيض التخطيط عند خط ٢٠٠٪.

PrayerCalculator cairo() => PrayerCalculator(
  latitude: 30.0444,
  longitude: 31.2357,
  timezoneOffsetHours: 2,
);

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
  Future<void> schedule(ScheduledNotification notification) async =>
      scheduled[notification.id] = notification;

  @override
  Future<void> cancel(int id) async => scheduled.remove(id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DoNotDisturbSettings logic', () {
    test('defaults: schedule off, focus mute on, prayer not included', () {
      final dnd = DoNotDisturbSettings();
      expect(dnd.scheduleEnabled, isFalse);
      expect(dnd.muteDuringFocus, isTrue);
      expect(dnd.includePrayerNotifications, isFalse);
      // بلا جدول وبلا جلسة لا كتم أبدًا.
      expect(dnd.isMutedAt(DateTime(2026, 1, 1, 23), isPrayer: false), isFalse);
    });

    test('schedule window wraps midnight; start inclusive, end exclusive', () {
      final dnd = DoNotDisturbSettings(
        scheduleEnabled: true,
        startMinuteOfDay: 22 * 60,
        endMinuteOfDay: 7 * 60,
      );
      expect(dnd.isScheduledAt(DateTime(2026, 1, 1, 22)), isTrue);
      expect(dnd.isScheduledAt(DateTime(2026, 1, 1, 23, 59)), isTrue);
      expect(dnd.isScheduledAt(DateTime(2026, 1, 2, 0, 30)), isTrue);
      expect(dnd.isScheduledAt(DateTime(2026, 1, 2, 6, 59)), isTrue);
      expect(dnd.isScheduledAt(DateTime(2026, 1, 2, 7)), isFalse);
      expect(dnd.isScheduledAt(DateTime(2026, 1, 1, 12)), isFalse);
    });

    test('same-day window and equal start/end mutes nothing', () {
      final noon = DoNotDisturbSettings(
        scheduleEnabled: true,
        startMinuteOfDay: 13 * 60,
        endMinuteOfDay: 15 * 60,
      );
      expect(noon.isScheduledAt(DateTime(2026, 1, 1, 14)), isTrue);
      expect(noon.isScheduledAt(DateTime(2026, 1, 1, 15)), isFalse);
      final empty = DoNotDisturbSettings(
        scheduleEnabled: true,
        startMinuteOfDay: 22 * 60,
        endMinuteOfDay: 22 * 60,
      );
      expect(empty.scheduleWindowValid, isFalse);
      expect(empty.isScheduledAt(DateTime(2026, 1, 1, 22)), isFalse);
    });

    test('prayer muted only when explicitly included', () {
      final at = DateTime(2026, 1, 1, 23);
      final base = DoNotDisturbSettings(scheduleEnabled: true);
      expect(base.isMutedAt(at, isPrayer: false), isTrue);
      expect(base.isMutedAt(at, isPrayer: true), isFalse);
      final withPrayer = base.copyWith(includePrayerNotifications: true);
      expect(withPrayer.isMutedAt(at, isPrayer: true), isTrue);
    });

    test('focus session mutes before its window end only', () {
      final dnd = DoNotDisturbSettings();
      final until = DateTime(2026, 1, 1, 20);
      expect(
        dnd.isMutedAt(
          DateTime(2026, 1, 1, 19, 59),
          isPrayer: false,
          focusMuteUntil: until,
        ),
        isTrue,
      );
      expect(
        dnd.isMutedAt(until, isPrayer: false, focusMuteUntil: until),
        isFalse,
      );
      final off = dnd.copyWith(muteDuringFocus: false);
      expect(
        off.isMutedAt(
          DateTime(2026, 1, 1, 19),
          isPrayer: false,
          focusMuteUntil: until,
        ),
        isFalse,
      );
    });

    test('json round trip and tolerant legacy/corrupt reads', () {
      final dnd = DoNotDisturbSettings(
        scheduleEnabled: true,
        startMinuteOfDay: 21 * 60 + 30,
        endMinuteOfDay: 6 * 60,
        muteDuringFocus: false,
        includePrayerNotifications: true,
      );
      expect(DoNotDisturbSettings.fromJson(dnd.toJson()), dnd);
      expect(DoNotDisturbSettings.fromJson(null), DoNotDisturbSettings());
      expect(
        DoNotDisturbSettings.fromJson({'startMinuteOfDay': 99999}),
        DoNotDisturbSettings(),
      );
    });
  });

  group('FocusReadingSettings', () {
    test('default larger than mushaf font; clamped copy; json tolerant', () {
      final focus = FocusReadingSettings();
      expect(focus.fontSize, greaterThan(MushafTextSettings.defaultFontSize));
      expect(
        focus.copyWith(fontSize: 999).fontSize,
        FocusReadingSettings.maxFontSize,
      );
      expect(FocusReadingSettings.fromJson(focus.toJson()), focus);
      expect(FocusReadingSettings.fromJson('junk'), FocusReadingSettings());
      expect(() => FocusReadingSettings(fontSize: 10), throwsArgumentError);
    });
  });

  group('planNotifications with do not disturb', () {
    final midnight = DateTime(2026, 12, 19, 0, 1);

    NotificationSettings wirdAt20(DoNotDisturbSettings dnd) =>
        NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: false},
          wirdEnabled: true,
          wirdHour: 20,
          daysAhead: 3,
          doNotDisturb: dnd,
        );

    test('daily schedule mutes wird reminder inside the window', () {
      final planned = planNotifications(
        calculator: cairo(),
        settings: wirdAt20(
          DoNotDisturbSettings(
            scheduleEnabled: true,
            startMinuteOfDay: 19 * 60,
            endMinuteOfDay: 21 * 60,
          ),
        ),
        now: midnight,
      );
      expect(planned, isEmpty);
      // خارج النافذة يعود كما كان.
      final outside = planNotifications(
        calculator: cairo(),
        settings: wirdAt20(
          DoNotDisturbSettings(
            scheduleEnabled: true,
            startMinuteOfDay: 21 * 60,
            endMinuteOfDay: 22 * 60,
          ),
        ),
        now: midnight,
      );
      expect(outside, hasLength(3));
    });

    test('schedule keeps prayer notifications unless included', () {
      final settings = NotificationSettings(
        daysAhead: 1,
        doNotDisturb: DoNotDisturbSettings(
          scheduleEnabled: true,
          startMinuteOfDay: 0,
          endMinuteOfDay: 23 * 60 + 59,
        ),
      );
      final planned = planNotifications(
        calculator: cairo(),
        settings: settings,
        now: midnight,
      );
      expect(planned, hasLength(5));
      expect(planned.every((n) => n.kind == NotificationKind.prayer), isTrue);
      final withPrayer = planNotifications(
        calculator: cairo(),
        settings: settings.copyWith(
          doNotDisturb: settings.doNotDisturb.copyWith(
            includePrayerNotifications: true,
          ),
        ),
        now: midnight,
      );
      expect(withPrayer, isEmpty);
    });

    test('focus session window mutes wird/smart, later days return', () async {
      final index = WirdMushafIndex.fromData(await QuranData.load());
      final jan1 = DateTime(2026, 1, 1);
      final wirdPlan = WirdPlan.byDuration(
        index: index,
        days: 30,
        startDate: jan1,
      );
      final settings = NotificationSettings(
        prayerEnabled: {for (final p in Prayer.values) p: false},
        daysAhead: 3,
        smart: SmartReminderSettings(
          enabled: true,
          reviewEnabled: false,
          wirdBehindEnabled: true,
          hour: 17,
          quietStartMinuteOfDay: 22 * 60,
          quietEndMinuteOfDay: 7 * 60,
        ),
      );
      // بلا تركيز: تذكير ذكي كل يوم من أيام الأفق.
      final plain = planNotifications(
        calculator: cairo(),
        settings: settings,
        now: DateTime(2026, 1, 3, 9),
        wirdPlan: wirdPlan,
      );
      expect(plain.where((n) => n.reasonKey != null), isNotEmpty);
      // جلسة تركيز حتى نهاية اليوم الأول: يُكتم تذكيره وحده.
      final focused = planNotifications(
        calculator: cairo(),
        settings: settings,
        now: DateTime(2026, 1, 3, 9),
        wirdPlan: wirdPlan,
        focusMuteUntil: DateTime(2026, 1, 4),
      );
      expect(
        focused.any((n) => n.scheduledAt.day == 3),
        isFalse,
        reason: 'smart reminder during focus session must be muted',
      );
      expect(focused.any((n) => n.scheduledAt.day == 4), isTrue);
    });

    test('scheduler consults focus provider; exit restores future', () async {
      final port = _FakePort();
      var focusUntil = DateTime(2026, 12, 20);
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(),
        ledgerStore: MemorySmartReminderLedgerStore(),
        clock: () => midnight,
        focusMuteUntilProvider: () => focusUntil,
      );
      final settings = wirdAt20(DoNotDisturbSettings());
      final during = await scheduler.reschedule(
        calculator: cairo(),
        settings: settings,
      );
      // ورد اليوم داخل نافذة الجلسة مكتوم، واليومان التاليان باقيان.
      expect(during.map((n) => n.scheduledAt.day), [20, 21]);
      focusUntil = midnight; // انتهت الجلسة
      final after = await scheduler.reschedule(
        calculator: cairo(),
        settings: settings,
      );
      expect(after.map((n) => n.scheduledAt.day), [19, 20, 21]);
      expect(port.scheduled.keys.toSet(), after.map((n) => n.id).toSet());
    });
  });

  group('preferences persistence, backup, wipe registry', () {
    test('focus font inside AppSettings round trip; legacy defaults', () {
      final settings = AppSettings(
        focusReading: FocusReadingSettings(fontSize: 44),
      );
      expect(AppSettings.decode(settings.encode()), settings);
      final legacy = AppSettings.decode('{"v":1}');
      expect(legacy.focusReading, FocusReadingSettings());
    });

    test('dnd inside NotificationSettings round trip; legacy defaults', () {
      final settings = NotificationSettings(
        doNotDisturb: DoNotDisturbSettings(scheduleEnabled: true),
      );
      expect(NotificationSettings.decode(settings.encode()), settings);
      expect(
        NotificationSettings.decode('{"v":1}').doNotDisturb,
        DoNotDisturbSettings(),
      );
    });

    test(
      'both live under already-registered keys (backup + full wipe)',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        await const SharedPrefsSettingsStore().save(
          AppSettings(focusReading: FocusReadingSettings(fontSize: 40)),
        );
        await SharedPrefsNotificationSettingsStore().save(
          NotificationSettings(
            doNotDisturb: DoNotDisturbSettings(scheduleEnabled: true),
          ),
        );
        // لا مفتاح جديد: القيم داخل المفتاحين المسجلين أصلًا، فيدخلان
        // النسخة الاحتياطية والحذف الشامل من السجلّ نفسه.
        final inventory = inventoryLocalData(prefs);
        expect(inventory.unknownKeys, isEmpty);
        for (final key in [
          SharedPrefsSettingsStore.key,
          SharedPrefsNotificationSettingsStore.key,
        ]) {
          final item = localDataItemForKey(key);
          expect(item, isNotNull, reason: key);
          expect(item!.inBackup, isTrue, reason: key);
          expect(
            inventory.entries.singleWhere((e) => e.item.key == key).present,
            isTrue,
          );
        }
        final restored = await const SharedPrefsSettingsStore().load();
        expect(restored.focusReading.fontSize, 40);
        final restoredNotif = await SharedPrefsNotificationSettingsStore()
            .load();
        expect(restoredNotif.doNotDisturb.scheduleEnabled, isTrue);
      },
    );
  });

  group('FocusSessionController', () {
    test('start/end notify once, mute window bounded', () {
      final now = DateTime(2026, 1, 1, 10);
      final controller = FocusSessionController(clock: () => now);
      var changes = 0;
      controller.onSessionChanged = () => changes++;
      expect(controller.muteUntil, isNull);
      controller.start();
      controller.start(); // لا بداية مكررة
      expect(controller.active, isTrue);
      expect(controller.muteUntil, now.add(FocusSessionController.maxMute));
      expect(changes, 1);
      controller.end();
      controller.end();
      expect(controller.active, isFalse);
      expect(controller.muteUntil, isNull);
      expect(changes, 2);
    });
  });

  group('focus reading widget', () {
    Widget harness(
      Widget child, {
      AppLanguage language = AppLanguage.ar,
      double textScale = 1,
      Size size = const Size(400, 800),
    }) {
      return MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: AppLanguageScope(
            language: language,
            child: LocalizedDirectionality(language: language, child: child),
          ),
        ),
      );
    }

    FocusReadingPage page({
      FocusSessionController? session,
      ValueChanged<FocusReadingSettings>? onSettings,
      FocusContent? Function()? onNext,
      AppLanguage language = AppLanguage.ar,
    }) => FocusReadingPage(
      content: const FocusContent(
        title: 'سورة الفاتحة',
        ayahs: [
          FocusAyah(text: 'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ', number: 1),
          FocusAyah(text: 'ٱلْحَمْدُ لِلَّهِ رَبِّ ٱلْعَٰلَمِينَ', number: 2),
        ],
      ),
      sessionController: session,
      onSettingsChanged: onSettings,
      onNext: onNext,
      mutedNote: 'إشعارات إصغاء مكتومة أثناء التركيز، عدا إشعارات الصلاة.'.tr(
        language,
      ),
    );

    testWidgets('enter shows only text + clear exit; exit ends session', (
      tester,
    ) async {
      final session = FocusSessionController();
      var changes = 0;
      session.onSessionChanged = () => changes++;
      await tester.pumpWidget(
        harness(
          Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => page(session: session),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(session.active, isTrue);
      expect(changes, 1);
      // لا شريط تطبيق ولا تنقل سفلي داخل التركيز.
      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byKey(const ValueKey('focus-exit')), findsOneWidget);
      expect(find.text('خروج من وضع التركيز'), findsOneWidget);
      expect(find.textContaining('بِسْمِ'), findsOneWidget);
      // ملحوظة الكتم الصادقة ظاهرة كمنطقة حية.
      expect(find.textContaining('عدا إشعارات الصلاة'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('focus-exit')));
      await tester.pumpAndSettle();
      expect(session.active, isFalse);
      expect(changes, 2);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('font increase persists via callback and enlarges text', (
      tester,
    ) async {
      FocusReadingSettings? saved;
      await tester.pumpWidget(harness(page(onSettings: (s) => saved = s)));
      await tester.pump();
      final before = tester
          .widget<Text>(find.textContaining('بِسْمِ'))
          .style!
          .fontSize;
      await tester.tap(find.byIcon(Icons.text_increase));
      await tester.pump();
      final after = tester
          .widget<Text>(find.textContaining('بِسْمِ'))
          .style!
          .fontSize;
      expect(after, greaterThan(before!));
      expect(saved?.fontSize, after);
      await tester.tap(find.byIcon(Icons.text_decrease));
      await tester.pump();
      expect(saved?.fontSize, before);
    });

    testWidgets('next page swaps content; null next keeps content', (
      tester,
    ) async {
      var calls = 0;
      await tester.pumpWidget(
        harness(
          page(
            onNext: () {
              calls++;
              return calls == 1
                  ? const FocusContent(
                      title: 'صفحة ٢',
                      ayahs: [FocusAyah(text: 'الٓمٓ', number: 1)],
                    )
                  : null;
            },
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byIcon(Icons.chevron_right)); // التالي في RTL
      await tester.pump();
      expect(find.text('صفحة ٢'), findsOneWidget);
      expect(find.textContaining('الٓمٓ'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump();
      expect(find.text('صفحة ٢'), findsOneWidget);
    });

    testWidgets('no layout overflow at 200% text scale, narrow screen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        harness(
          page(onNext: () => null),
          textScale: 2,
          size: const Size(320, 640),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('focus-exit')), findsOneWidget);
    });

    testWidgets('english UI: exit and labels translated, ayah stays RTL', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness(page(language: AppLanguage.en), language: AppLanguage.en),
      );
      await tester.pump();
      expect(find.text('Exit focus mode'), findsOneWidget);
      expect(
        find.textContaining('except prayer notifications'),
        findsOneWidget,
      );
      final ayahDirection = tester.widget<Directionality>(
        find
            .ancestor(
              of: find.textContaining('بِسْمِ'),
              matching: find.byType(Directionality),
            )
            .first,
      );
      expect(ayahDirection.textDirection, TextDirection.rtl);
    });

    testWidgets('exit button meets touch target and contrast', (tester) async {
      await tester.pumpWidget(harness(page()));
      await tester.pump();
      final size = tester.getSize(find.byKey(const ValueKey('focus-exit')));
      expect(size.height, greaterThanOrEqualTo(A11y.minTouchTarget));
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('focus-exit')),
      );
      final bg = button.style!.backgroundColor!.resolve({});
      final fg = button.style!.foregroundColor!.resolve({});
      expect(meetsWcagAa(fg!, bg!), isTrue);
    });
  });

  group('reader integration', () {
    testWidgets('mushaf page reader opens focus and returns', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final data = (await tester.runAsync(QuranData.load))!;
      await tester.pumpWidget(
        MaterialApp(home: MushafPageReaderPage(data: data, initialPage: 1)),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('mushaf-open-focus')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('focus-exit')), findsOneWidget);
      expect(find.textContaining(data.surah(1).verses.first), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('focus-exit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mushaf-open-focus')), findsOneWidget);
    });

    testWidgets('saved mushaf font size applies in page reader', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        SharedPrefsSettingsStore.key: AppSettings(
          mushafText: MushafTextSettings(fontSize: 40),
        ).encode(),
      });
      final data = (await tester.runAsync(QuranData.load))!;
      await tester.pumpWidget(
        MaterialApp(home: MushafPageReaderPage(data: data, initialPage: 1)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final ayah = tester.widget<Text>(
        find.textContaining(data.surah(1).verses.first).first,
      );
      expect(ayah.style!.fontSize, 40);
    });
  });

  group('do not disturb card', () {
    testWidgets('honest limit text and toggles emit settings', (tester) async {
      DoNotDisturbSettings? changed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DoNotDisturbCard(
                settings: DoNotDisturbSettings(),
                onChanged: (s) => changed = s,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // الحد الصريح: إشعارات إصغاء وحدها، لا نظام التشغيل.
      expect(
        find.textContaining('لا يكتم إشعارات التطبيقات الأخرى'),
        findsOneWidget,
      );
      expect(find.textContaining('وضع عدم إزعاج نظام التشغيل'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('dnd-schedule')));
      await tester.pump();
      expect(changed?.scheduleEnabled, isTrue);
      await tester.tap(find.byKey(const ValueKey('dnd-include-prayer')));
      await tester.pump();
      expect(changed?.includePrayerNotifications, isTrue);
    });

    testWidgets('no overflow at 200% in notification settings card', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 900),
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: NotificationSettingsCard(
                  settings: NotificationSettings(
                    doNotDisturb: DoNotDisturbSettings(scheduleEnabled: true),
                  ),
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('dnd-schedule')), findsOneWidget);
    });
  });
}
