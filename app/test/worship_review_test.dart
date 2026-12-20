// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة متخصصة لطبقة العبادة: عيوب وُجدت وأُصلحت في هذه
/// المراجعة، كل اختبار يثبت سلوكًا كان مكسورًا قبلها.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hijri.dart';
import 'package:muaalem_app/hijri_page.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('أم القرى في رمضان', () {
    PrayerCalculator makkah(CalculationMethod method) => PrayerCalculator(
      latitude: 21.4225,
      longitude: 39.8262,
      timezoneOffsetHours: 3,
      method: method,
    );

    test('العشاء بعد المغرب بـ120 دقيقة في رمضان و90 خارجه', () {
      final ramadanDay = const HijriDate(1448, 9, 15).toGregorian();
      final shabanDay = const HijriDate(1448, 8, 15).toGregorian();
      final inRamadan = makkah(CalculationMethod.ummAlQura)
          .calculate(ramadanDay);
      final outside = makkah(CalculationMethod.ummAlQura).calculate(shabanDay);
      expect(
        inRamadan.isha.difference(inRamadan.maghrib),
        const Duration(minutes: 120),
      );
      expect(
        outside.isha.difference(outside.maghrib),
        const Duration(minutes: 90),
      );
    });

    test('قطر تبقى 90 في رمضان (التمديد موثق لأم القرى وحدها)', () {
      final ramadanDay = const HijriDate(1448, 9, 15).toGregorian();
      final times = PrayerCalculator(
        latitude: 25.2854,
        longitude: 51.5310,
        timezoneOffsetHours: 3,
        method: CalculationMethod.qatar,
      ).calculate(ramadanDay);
      expect(times.isha.difference(times.maghrib), const Duration(minutes: 90));
    });
  });

  group('إشعارات ما بعد منتصف الليل في خطوط عالية', () {
    // ريكيافيك منتصف الصيف: مغرب 21 يونيو يقع بعد منتصف ليل 22.
    final reykjavik = PrayerCalculator(
      latitude: 64.1466,
      longitude: -21.9426,
      timezoneOffsetHours: 0,
    );
    final afterMidnight = DateTime(2026, 6, 22, 0, 1);

    test('مغرب/عشاء الأمس القادمان بعد منتصف الليل داخل الخطة', () {
      final planned = planNotifications(
        calculator: reykjavik,
        settings: NotificationSettings(daysAhead: 1),
        now: afterMidnight,
      );
      final yesterdayMaghrib = planned.where(
        (n) =>
            n.prayer == Prayer.maghrib &&
            n.id == notificationIdFor(DateTime(2026, 6, 21), 4),
      );
      final yesterdayIsha = planned.where(
        (n) =>
            n.prayer == Prayer.isha &&
            n.id == notificationIdFor(DateTime(2026, 6, 21), 5),
      );
      expect(yesterdayMaghrib, hasLength(1));
      expect(yesterdayIsha, hasLength(1));
      expect(
        yesterdayMaghrib.single.scheduledAt.isAfter(afterMidnight),
        isTrue,
      );
      expect(planned.map((n) => n.id).toSet(), hasLength(planned.length));
    });

    test('سقف iOS مع فائض الأمس يحذف الأبعد لا إشعار الليلة', () {
      final planned = planNotifications(
        calculator: reykjavik,
        settings: NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: true},
          wirdEnabled: true,
          daysAhead: NotificationSettings.maxDaysAhead,
        ),
        now: afterMidnight,
      );
      expect(planned.length, lessThanOrEqualTo(maxPendingNotifications));
      expect(
        planned.any((n) => n.id == notificationIdFor(DateTime(2026, 6, 21), 4)),
        isTrue,
        reason: 'مغرب الليلة يبقى، والمحذوف من آخر الأفق',
      );
    });

    testWidgets('بطاقة المواقيت لا تميّز مغرب اليوم إن كان القادم مغرب '
        'الأمس', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrayerTimesCard(
              latitude: 64.1466,
              longitude: -21.9426,
              timezoneOffsetHours: 0,
              clock: () => afterMidnight,
            ),
          ),
        ),
      );
      expect(find.textContaining('القادمة: المغرب'), findsOneWidget);
      // أيقونة «القادمة» لا تظهر على صف مغرب اليوم (بعد ساعات).
      expect(find.byIcon(Icons.notifications_active), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('ضغط الإشعار ينقّل لقسمه', () {
    test('حمولات الصلاة والورد للعبادة والمراجعة للتقدم', () {
      expect(
        notificationDestinationForPayload('prayer:fajr'),
        NotificationDestination.worship,
      );
      expect(
        notificationDestinationForPayload('prayer:isha'),
        NotificationDestination.worship,
      );
      expect(
        notificationDestinationForPayload('wird'),
        NotificationDestination.worship,
      );
      expect(
        notificationDestinationForPayload('review'),
        NotificationDestination.progress,
      );
      expect(notificationDestinationForPayload(null), isNull);
      expect(notificationDestinationForPayload('unknown'), isNull);
    });
  });

  testWidgets('بطاقة الهجري تلتقط تصحيح الرؤية بعد عودة الظهور', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final today = DateTime(2026, 12, 18);
    Widget app(bool visible) => MaterialApp(
      home: Scaffold(
        body: TickerMode(
          enabled: visible,
          child: HijriCard(today: today),
        ),
      ),
    );
    await tester.pumpWidget(app(true));
    await tester.pump();
    expect(find.text('٨ رجب ١٤٤٨ هـ'), findsOneWidget);

    // الصفحة الكاملة كتبت تصحيح -1 أثناء غياب البطاقة خلف تبويب.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('isghaa.hijri.offset_days.v1', -1);
    await tester.pumpWidget(app(false));
    await tester.pumpWidget(app(true));
    await tester.pump();
    expect(find.text('٧ رجب ١٤٤٨ هـ'), findsOneWidget);
  });

  testWidgets('مهلة إعادة قراءة الأذكار لا تصفّر العدّاد', (tester) async {
    final store = _HangingReloadStore(
      const AdhkarProgress(
        dateKey: '2026-12-20',
        selectedCategoryId: 'morning',
        categories: {'morning': AdhkarCategoryProgress(index: 0, remaining: 2)},
      ),
    );
    const data = AdhkarData(
      categories: [
        AdhkarCategory(
          id: 'morning',
          title: 'أذكار الصباح',
          items: [Dhikr(id: 'm1', text: 'ذكر صباح', repeat: 3)],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdhkarView(
            data: data,
            store: store,
            clock: () => DateTime(2026, 12, 20, 6),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('٢'), findsWidgets);

    // عودة من الخلفية وقراءة الحالة تعلّق حتى المهلة: ليست حذفًا.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('٢'), findsWidgets);
    expect(find.text('٣'), findsNothing);
  });

  testWidgets('اختيار الموقع يُحفظ قبل إشعار الوالد', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _DelayedSaveLocationStore();
    final notified = <LocationChoice>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LocationPickerCard(store: store, onChanged: notified.add),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(
      find.byKey(const ValueKey('saveManualLocationButton')),
    );
    await tester.tap(find.byKey(const ValueKey('saveManualLocationButton')));
    await tester.pump();
    // الحفظ لم يكتمل: الوالد لم يُشعَر بعد، فلا إعادة جدولة
    // تقرأ الموقع القديم من التخزين.
    expect(notified, isEmpty);
    store.completeSave();
    await tester.pump();
    await tester.pump();
    expect(notified, hasLength(1));
  });
}

/// أول قراءة تنجح، وما بعدها يعلّق للأبد (مهلة إعادة القراءة).
class _HangingReloadStore implements AdhkarProgressStore {
  _HangingReloadStore(this._initial);

  final AdhkarProgress _initial;
  var _loads = 0;

  @override
  Future<AdhkarProgress?> load() {
    _loads++;
    if (_loads == 1) return Future.value(_initial);
    return Completer<AdhkarProgress?>().future;
  }

  @override
  Future<void> save(AdhkarProgress progress) async {}
}

/// حفظ موقع يكتمل فقط عندما يقرر الاختبار.
class _DelayedSaveLocationStore implements LocationChoiceStore {
  final _saveCompleter = Completer<void>();

  void completeSave() => _saveCompleter.complete();

  @override
  Future<LocationChoice?> load() async => null;

  @override
  Future<void> save(LocationChoice choice) => _saveCompleter.future;

  @override
  Future<void> clear() async {}
}
