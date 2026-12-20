// SPDX-License-Identifier: AGPL-3.0-or-later
/// طبقة الأذكار والعبادة: حفظ حالة العدّادات واستئنافها بعد إغلاق
/// التطبيق (نفس اليوم)، بداية جديدة في يوم جديد، تلف الحالة
/// المحفوظة، وحالات حدّية إضافية للصلاة/القبلة.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/qibla.dart';
import 'package:shared_preferences/shared_preferences.dart';

AdhkarData smallData() => const AdhkarData(
  categories: [
    AdhkarCategory(
      id: 'morning',
      title: 'أذكار الصباح',
      items: [
        Dhikr(id: 'm1', text: 'ذكر صباح أول', repeat: 3),
        Dhikr(id: 'm2', text: 'ذكر صباح ثانٍ', repeat: 1),
      ],
    ),
    AdhkarCategory(
      id: 'evening',
      title: 'أذكار المساء',
      items: [Dhikr(id: 'e1', text: 'ذكر مساء', repeat: 2)],
    ),
  ],
);

Widget app(AdhkarProgressStore store, DateTime Function() clock) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: AdhkarView(data: smallData(), store: store, clock: clock),
    ),
  ),
);

Future<void> tapCounter(WidgetTester tester) async {
  await tester.ensureVisible(find.textContaining('اضغط للتسبيح'));
  await tester.pump();
  await tester.tap(find.textContaining('اضغط للتسبيح'));
  await tester.pump();
}

class _ThrowingStore implements AdhkarProgressStore {
  @override
  Future<AdhkarProgress?> load() async => throw StateError('disk gone');

  @override
  Future<void> save(AdhkarProgress progress) async =>
      throw StateError('disk gone');
}

void main() {
  group('ترميز حالة الأذكار وفكّها', () {
    test('roundtrip كامل', () {
      const progress = AdhkarProgress(
        dateKey: '2026-12-20',
        selectedCategoryId: 'evening',
        categories: {
          'morning': AdhkarCategoryProgress(
            index: 1,
            dhikrId: 'm2',
            remaining: 1,
          ),
          'evening': AdhkarCategoryProgress(
            index: 0,
            dhikrId: 'e1',
            remaining: 0,
            finished: true,
          ),
        },
      );
      final decoded = AdhkarProgress.decode(progress.encode())!;
      expect(decoded.dateKey, '2026-12-20');
      expect(decoded.selectedCategoryId, 'evening');
      expect(decoded.categories['morning']!.dhikrId, 'm2');
      expect(decoded.categories['evening']!.finished, isTrue);
      expect(decoded.isForDay(DateTime(2026, 12, 20, 23, 59)), isTrue);
      expect(decoded.isForDay(DateTime(2026, 12, 21)), isFalse);
    });

    test('تالف/متضخم/إصدار مستقبلي = لا حالة، لا انهيار', () {
      expect(AdhkarProgress.decode(null), isNull);
      expect(AdhkarProgress.decode(''), isNull);
      expect(AdhkarProgress.decode('ليس json'), isNull);
      expect(AdhkarProgress.decode('[1,2]'), isNull);
      expect(AdhkarProgress.decode('x' * 70000), isNull);
      expect(
        AdhkarProgress.decode('{"v":2,"date":"2026-12-20","categories":{}}'),
        isNull,
      );
      expect(
        AdhkarProgress.decode('{"v":1,"date":"20/12/2026","categories":{}}'),
        isNull,
      );
    });

    test('فئة تالفة لا تُسقط السليمة، ومختارة بنوع خاطئ تُهمل', () {
      final decoded = AdhkarProgress.decode(
        '{"v":1,"date":"2026-12-20","selected":42,"categories":{'
        '"morning":{"index":0,"dhikrId":"m1","remaining":2,"finished":false},'
        '"evening":{"index":"x","remaining":1},'
        '"after_prayer":{"index":-1,"remaining":1}}}',
      )!;
      expect(decoded.selectedCategoryId, isNull);
      expect(decoded.categories.keys, ['morning']);
      expect(decoded.categories['morning']!.remaining, 2);
    });
  });

  group('استئناف العدّاد من حالة محفوظة', () {
    const items = [
      Dhikr(id: 'a', text: 'أ', repeat: 3),
      Dhikr(id: 'b', text: 'ب', repeat: 33),
    ];

    test('المعرّف يسبق المؤشر إن تغيّر ترتيب البيانات', () {
      final counter = DhikrCounter.restored(
        items.reversed.toList(),
        const AdhkarCategoryProgress(index: 0, dhikrId: 'b', remaining: 20),
      );
      expect(counter.current.id, 'b');
      expect(counter.remaining, 20);
    });

    test('مؤشر ومتبقٍّ خارج المجال يُثبَّتان لا ينهاران', () {
      final counter = DhikrCounter.restored(
        items,
        const AdhkarCategoryProgress(index: 99, remaining: 9999),
      );
      expect(counter.index, 1);
      expect(counter.remaining, 33);
      final zero = DhikrCounter.restored(
        items,
        const AdhkarCategoryProgress(index: 0, remaining: 0),
      );
      expect(zero.remaining, 1);
      expect(zero.finished, isFalse);
    });

    test('منتهٍ محفوظ يعود منتهيًا، وإعادة تعيينه تعمل', () {
      final counter = DhikrCounter.restored(
        items,
        const AdhkarCategoryProgress(index: 0, remaining: 0, finished: true),
      );
      expect(counter.finished, isTrue);
      expect(counter.completed, 2);
      counter.tap();
      expect(counter.finished, isTrue);
      counter.reset();
      expect(counter.finished, isFalse);
      expect(counter.remaining, 3);
    });

    test('تكرار صفري/سالب/متضخم لا يصنع عدّادًا مستحيلًا', () {
      final counter = DhikrCounter(const [
        Dhikr(id: 'z', text: 'ز', repeat: 0),
        Dhikr(id: 'n', text: 'ن', repeat: -5),
      ]);
      expect(counter.remaining, 1);
      counter.tap();
      expect(counter.index, 1);
      expect(counter.remaining, 1);
      counter.tap();
      expect(counter.finished, isTrue);
      expect(DhikrCounter.saneRepeatValue(1000000000), 100000);
      // العدّاد يثبّت قيم البناء المباشر الشاذة، لكن فكّ JSON
      // صارم بنفس حارس AdhkarData.parse (حزمة ac): تكرار صفري
      // في البيانات يرمي ولا يُصحَّح صامتًا إلى 1، فلا يتغير
      // العدد المنشور عن مصدره دون أن يظهر خلل التحميل.
      expect(
        () => Dhikr.fromJson({'id': 'x', 'text': 'س', 'repeat': 0}),
        throwsFormatException,
      );
    });
  });

  group('مخزن SharedPreferences', () {
    test('حفظ وقراءة، وقيمة بنوع خاطئ = لا حالة', () async {
      SharedPreferences.setMockInitialValues({});
      final store = SharedPrefsAdhkarProgressStore();
      expect(await store.load(), isNull);
      await store.save(
        const AdhkarProgress(
          dateKey: '2026-12-20',
          categories: {
            'morning': AdhkarCategoryProgress(index: 0, remaining: 2),
          },
        ),
      );
      final loaded = await SharedPrefsAdhkarProgressStore().load();
      expect(loaded!.categories['morning']!.remaining, 2);

      SharedPreferences.setMockInitialValues({
        SharedPrefsAdhkarProgressStore.key: 42,
      });
      expect(await SharedPrefsAdhkarProgressStore().load(), isNull);
    });
  });

  group('الشاشة: استئناف بعد إغلاق', () {
    testWidgets('نفس اليوم: الفئة والموضع والمتبقي يعودون كما كانوا', (
      tester,
    ) async {
      final store = MemoryAdhkarProgressStore();
      var now = DateTime(2026, 12, 20, 6);
      await tester.pumpWidget(app(store, () => now));
      await tester.pump();
      // صباح: ضغطتان من 3 فيبقى 1، ثم مساء ضغطة من 2 فيبقى 1.
      await tapCounter(tester);
      await tapCounter(tester);
      await tester.tap(find.text('أذكار المساء'));
      await tester.pump();
      await tapCounter(tester);
      expect(store.saveCount, greaterThanOrEqualTo(4));

      // إغلاق التطبيق وإعادة فتحه لاحقًا في اليوم نفسه.
      await tester.pumpWidget(const SizedBox());
      now = DateTime(2026, 12, 20, 21);
      await tester.pumpWidget(app(store, () => now));
      await tester.pump();
      // المساء ما يزال مختارًا ومتبقيه 1 لا 2.
      expect(find.text('ذكر مساء'), findsWidgets);
      expect(find.textContaining('المتبقي من ٢'), findsOneWidget);
      expect(find.text('١'), findsWidgets);
      // والصباح لم يُمسح بحفظ المساء: متبقي أوله 1.
      await tester.tap(find.text('أذكار الصباح'));
      await tester.pump();
      expect(find.textContaining('المتبقي من ٣'), findsOneWidget);
      expect(find.text('١'), findsWidgets);
    });

    testWidgets('يوم جديد: حالة الأمس المكتملة لا تُعرض اليوم', (tester) async {
      final store = MemoryAdhkarProgressStore(
        const AdhkarProgress(
          dateKey: '2026-12-19',
          selectedCategoryId: 'evening',
          categories: {
            'morning': AdhkarCategoryProgress(
              index: 1,
              remaining: 0,
              finished: true,
            ),
          },
        ),
      );
      await tester.pumpWidget(app(store, () => DateTime(2026, 12, 20, 6)));
      await tester.pump();
      expect(find.textContaining('أتممت'), findsNothing);
      expect(find.textContaining('المتبقي من ٣'), findsOneWidget);
      expect(find.text('٣'), findsWidgets);
    });

    testWidgets('إتمام اليوم يُحفظ، وإعادة التعيين تُحفظ بدورها', (
      tester,
    ) async {
      final store = MemoryAdhkarProgressStore();
      DateTime clock() => DateTime(2026, 12, 20, 18);
      await tester.pumpWidget(app(store, clock));
      await tester.pump();
      await tester.tap(find.text('أذكار المساء'));
      await tester.pump();
      await tapCounter(tester);
      await tapCounter(tester);
      expect(find.textContaining('أتممت أذكار المساء'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app(store, clock));
      await tester.pump();
      expect(find.textContaining('أتممت أذكار المساء'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.restart_alt));
      await tester.pump();
      expect(find.textContaining('المتبقي من ٢'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app(store, clock));
      await tester.pump();
      expect(find.textContaining('أتممت'), findsNothing);
      expect(find.text('٢'), findsWidgets);
    });

    testWidgets('فشل المخزن لا يعطّل التسبيح', (tester) async {
      await tester.pumpWidget(
        app(_ThrowingStore(), () => DateTime(2026, 12, 20, 6)),
      );
      await tester.pump();
      expect(find.textContaining('المتبقي من ٣'), findsOneWidget);
      await tapCounter(tester);
      expect(find.text('٢'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('عودة من الخلفية في يوم جديد تصفّر العدّادات', (tester) async {
      final store = MemoryAdhkarProgressStore();
      var now = DateTime(2026, 12, 20, 23, 50);
      await tester.pumpWidget(app(store, () => now));
      await tester.pump();
      await tapCounter(tester);
      expect(find.text('٢'), findsWidgets);

      now = DateTime(2026, 12, 21, 0, 5);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(find.text('٣'), findsWidgets);
    });

    testWidgets('استرجاع/حذف خارجي والصفحة حية يُقرأ عند عودة الظهور', (
      tester,
    ) async {
      final store = MemoryAdhkarProgressStore();
      DateTime clock() => DateTime(2026, 12, 20, 6);
      Widget visibleApp(bool visible) => MaterialApp(
        home: Scaffold(
          body: TickerMode(
            enabled: visible,
            child: SingleChildScrollView(
              child: AdhkarView(data: smallData(), store: store, clock: clock),
            ),
          ),
        ),
      );
      await tester.pumpWidget(visibleApp(true));
      await tester.pump();
      await tapCounter(tester);
      expect(find.text('٢'), findsWidgets);

      // استرجاع نسخة من الإعدادات: الصباح منتهٍ على القرص.
      await store.save(
        const AdhkarProgress(
          dateKey: '2026-12-20',
          selectedCategoryId: 'morning',
          categories: {
            'morning': AdhkarCategoryProgress(
              index: 1,
              remaining: 0,
              finished: true,
            ),
          },
        ),
      );
      await tester.pumpWidget(visibleApp(false));
      await tester.pumpWidget(visibleApp(true));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('أتممت أذكار الصباح'), findsOneWidget);

      // حذف شامل: القرص فارغ، فالعودة بداية جديدة لا إحياء للمحذوف.
      store.clear();
      await tester.pumpWidget(visibleApp(false));
      await tester.pumpWidget(visibleApp(true));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('أتممت'), findsNothing);
      expect(find.text('٣'), findsWidgets);
    });

    testWidgets('فئة فارغة وفئة مختارة مجهولة لا تنهاران', (tester) async {
      final store = MemoryAdhkarProgressStore(
        const AdhkarProgress(dateKey: '2026-12-20', selectedCategoryId: 'gone'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdhkarView(
              data: const AdhkarData(
                categories: [
                  AdhkarCategory(id: 'empty', title: 'فارغة', items: []),
                  AdhkarCategory(
                    id: 'morning',
                    title: 'أذكار الصباح',
                    items: [Dhikr(id: 'm1', text: 'ذكر', repeat: 1)],
                  ),
                ],
              ),
              store: store,
              clock: () => DateTime(2026, 12, 20, 6),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('تعذّر تحميل الأذكار'), findsOneWidget);
      await tester.tap(find.text('أذكار الصباح'));
      await tester.pump();
      expect(find.textContaining('المتبقي من ١'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('صلاة وقبلة: حدود إضافية', () {
    final cairo = PrayerCalculator(
      latitude: 30.0444,
      longitude: 31.2357,
      timezoneOffsetHours: 2,
    );

    test('بعد عشاء آخر يوم في السنة: فجر أول يوم في التالية', () {
      final next = cairo.nextPrayer(DateTime(2026, 12, 31, 23, 30));
      expect(next.prayer, Prayer.fajr);
      expect(next.isTomorrow, isTrue);
      expect(next.time.year, 2027);
      expect(next.time.month, 1);
      expect(next.time.day, 1);
    });

    test('يوم كبيس: 29 فبراير مرتب، وبعد عشائه فجر 1 مارس', () {
      final times = cairo.calculate(DateTime(2028, 2, 29, 12));
      final ordered = times.ordered.map((e) => e.time).toList();
      for (var i = 1; i < ordered.length; i++) {
        expect(ordered[i].isAfter(ordered[i - 1]), isTrue);
      }
      final next = cairo.nextPrayer(DateTime(2028, 2, 29, 23, 30));
      expect(next.prayer, Prayer.fajr);
      expect(next.time.month, 3);
      expect(next.time.day, 1);
    });

    test('تنسيق منتصف الليل والظهر وعدّاد سالب/فوق يوم', () {
      expect(formatPrayerTime(DateTime(2026, 1, 1)), '١٢:٠٠ ص');
      expect(formatPrayerTime(DateTime(2026, 1, 1, 12)), '١٢:٠٠ م');
      expect(formatCountdown(const Duration(seconds: -5)), '0:00:00');
      expect(
        formatCountdown(const Duration(hours: 25, minutes: 1, seconds: 2)),
        '25:01:02',
      );
    });

    test('جهات القبلة عند حدود القطاعات والالتفاف', () {
      expect(cardinalDirectionArabic(22.4), 'شمال');
      expect(cardinalDirectionArabic(22.5), 'شمال شرق');
      expect(cardinalDirectionArabic(337.5), 'شمال');
      expect(cardinalDirectionArabic(-45), 'شمال غرب');
      expect(cardinalDirectionArabic(720 + 90), 'شرق');
    });

    test('استدارة موقّعة عبر صفر الدرجات', () {
      expect(signedTurnToQibla(headingDegrees: 359, bearingDegrees: 1), 2);
      expect(signedTurnToQibla(headingDegrees: 1, bearingDegrees: 359), -2);
      expect(signedTurnToQibla(headingDegrees: 0, bearingDegrees: 180), 180);
      expect(signedTurnToQibla(headingDegrees: 180, bearingDegrees: 0), 180);
    });
  });
}
