// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة مصحف/تسميع/حفظ: رقم ملتصق باسم سورة في البحث، ضغط
// رقاقة مختارة أصلًا (إخفاء/وضع مقدار/رواية) بلا آثار جانبية،
// مهام قبل بدء الخطة، مساواة حالة التكييف، ومدة سالبة.
// كل البيانات هنا وهمية للاختبار فقط عدا نص المصحف المضمّن.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/tasmee_hiding.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wird.dart';

final _now = DateTime(2026, 12, 20, 12);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late WirdMushafIndex index;

  setUpAll(() async {
    data = await QuranData.load();
    index = WirdMushafIndex.fromData(data);
  });

  test('بحث السور: رقم ملتصق بالاسم يطابق كما بالمسافة', () {
    for (final query in [
      'البقرة2',
      '2البقرة',
      'البقرة٢',
      'البقرةً2',
      'baqara2',
      'surah2',
    ]) {
      expect(data.searchSurahs(query).map((s) => s.number), [2], reason: query);
    }
    // اسم ورقم متناقضان ملتصقين يبقيان بلا نتيجة كما بالمسافة.
    expect(data.searchSurahs('baqara1'), isEmpty);
    expect(data.searchSurahs('البقرة١'), isEmpty);
    // الصور ذات المسافة والمرجع الصريح كما كانت.
    expect(data.searchSurahs('البقرة ٢').map((s) => s.number), [2]);
    expect(data.search('2:255').single.ayah, 255);
  });

  test('مهام قبل يوم بدء الخطة فارغة لا أزرار بلا أثر', () {
    final plan = HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 5),
      startDate: _now,
      memorized: {const AyahPosition(surah: 1, ayah: 1)},
    );
    final before = plan.tasksFor(_now.subtract(const Duration(days: 1)));
    expect(before.all, isEmpty);
    expect(before.isRestDay, isFalse);
    expect(before.deferredOverdueCount, 0);
    // يوم البدء نفسه مهامه قائمة كالمعتاد.
    expect(plan.tasksFor(_now).sabaq, isNotNull);
  });

  test('حالة التكييف: أيام الراحة مجموعة بمساواة وhash متسقين', () {
    final a = HifzAdaptiveState(
      restDays: [DateTime.utc(2026, 1, 1), DateTime.utc(2026, 1, 2)],
    );
    final reordered = HifzAdaptiveState(
      restDays: [DateTime.utc(2026, 1, 2), DateTime.utc(2026, 1, 1)],
    );
    expect(reordered, a);
    expect(reordered.hashCode, a.hashCode);
    expect({a, reordered}, hasLength(1));
    final duplicated = HifzAdaptiveState(
      restDays: [DateTime.utc(2026, 1, 1), DateTime.utc(2026, 1, 1)],
    );
    expect(duplicated, isNot(a), reason: 'تكرار يوم لا يساوي يومين');
  });

  test('مدة جلسة سالبة تُعرض صفرًا لا دقائق ملفوفة', () {
    expect(formatSessionDuration(const Duration(seconds: -61)), '٠٠:٠٠');
    expect(
      formatSessionDuration(const Duration(hours: -2), english: true),
      '00:00',
    );
    expect(formatSessionDuration(const Duration(seconds: 61)), '٠١:٠١');
  });

  testWidgets('ضغط رقاقة إخفاء مختارة وسط الجلسة لا يخفي المكشوف', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TasmeeSessionView(
              data: data,
              hidingStore: MemoryTasmeeHidingStore(),
              devTunnelEnabled: false,
              initialHidingSettings: const TasmeeHidingSettings(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
    await tester.pump();
    await tester.tap(find.text('إظهار الكل'));
    await tester.pump();
    expect(find.textContaining(data.surah(1).verses[0]), findsWidgets);

    // الرقاقة المختارة أصلًا (إخفاء الآيات): لمس عابر لا تغيير.
    await tester.ensureVisible(
      find.byKey(const ValueKey('tasmeeHideMode-ayahs')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tasmeeHideMode-ayahs')));
    await tester.pump();
    expect(
      find.textContaining(data.surah(1).verses[0]),
      findsWidgets,
      reason: 'المكشوف يبقى مكشوفًا عند ضغط الوضع الحالي نفسه',
    );

    // تبديل حقيقي لإخفاء الكلمات يخفي كالمعتاد، ثم إظهار الكل،
    // ثم ضغط مستوى الكلمات المختار نفسه لا يخفي من جديد.
    await tester.tap(find.byKey(const ValueKey('tasmeeHideMode-words')));
    await tester.pump();
    expect(find.textContaining(data.surah(1).verses[0]), findsNothing);
    await tester.ensureVisible(find.text('إظهار الكل'));
    await tester.pump();
    await tester.tap(find.text('إظهار الكل'));
    await tester.pump();
    expect(find.textContaining(data.surah(1).verses[0]), findsWidgets);
    await tester.ensureVisible(find.byKey(const ValueKey('tasmeeHideLevel-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tasmeeHideLevel-1')));
    await tester.pump();
    expect(find.textContaining(data.surah(1).verses[0]), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ضغط وضع مقدار الحفظ المختار لا يعيد المقدار المضبوط', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HifzTodayPage(data: data, today: _now),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('٣٠'));
    await tester.pump();
    // رقاقة المقدار + قيمة المقدار الحية.
    expect(find.textContaining('٣٠'), findsNWidgets(2));
    await tester.tap(find.text('بالآيات'));
    await tester.pump();
    expect(
      find.textContaining('٣٠'),
      findsNWidgets(2),
      reason: 'الوضع الحالي نفسه لا يدهس مقدار ٣٠ المضبوط',
    );
    // تبديل حقيقي للصفحات يعيد المقدار لافتراضيها كالمعتاد.
    await tester.tap(find.text('بالصفحات'));
    await tester.pump();
    expect(find.textContaining('٣٠'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ضغط رقاقة رواية جارٍ تحميلها لا يعيد تحميل نصها', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var loads = 0;
    final gate = Completer<RiwayaData>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TasmeeSessionView(
              data: data,
              hidingStore: MemoryTasmeeHidingStore(),
              devTunnelEnabled: false,
              initialRiwaya: TasmeeRiwaya.warsh,
              riwayaDataLoader: (riwaya) {
                loads++;
                return gate.future;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(loads, 1);
    await tester.tap(find.text('ورش'));
    await tester.pump();
    expect(loads, 1, reason: 'التحميل الجاري لا يُبطل ولا يبدأ من جديد');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ضغط رقاقة رواية فشل تحميلها يبقى إعادة محاولة', (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TasmeeSessionView(
              data: data,
              hidingStore: MemoryTasmeeHidingStore(),
              devTunnelEnabled: false,
              initialRiwaya: TasmeeRiwaya.warsh,
              riwayaDataLoader: (riwaya) async {
                loads++;
                throw StateError('fake load failure');
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(loads, 1);
    await tester.tap(find.text('ورش'));
    await tester.pump();
    await tester.pump();
    expect(loads, 2, reason: 'الفشل وحده يجعل الضغط إعادة محاولة');
    await tester.pumpWidget(const SizedBox());
  });
}
