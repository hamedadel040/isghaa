// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/mushaf_pages.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wird.dart';

// مراجعة حزمة ac: مصحف/تسميع/حفظ — وصولية ومنطق واجهة.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  setUpAll(() async {
    data = await QuranData.load();
  });

  test('تلميح آية المصحف يذكر التفسير بالضغط المطول باللغات الثلاث', () {
    expect(AppStrings.ar.mushafAyahTapHint, contains('التفسير'));
    expect(AppStrings.en.mushafAyahTapHint, contains('tafsir'));
    expect(AppStrings.id.mushafAyahTapHint, contains('tafsir'));
  });

  testWidgets('قارئ الصفحات بلا مضيف موضع: لا زر آية ميت قابل للتركيز', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: MushafPageReaderPage(data: data, initialPage: 1)),
    );
    await tester.pump();
    // InkWell الآية نفسها (أزرار العلامات حية بحق ولا تدخل هنا).
    final ayahInkWell = tester.widget<InkWell>(
      find.ancestor(
        of: find.textContaining(data.surah(1).verses.first),
        matching: find.byType(InkWell),
      ),
    );
    expect(
      ayahInkWell.onTap,
      isNull,
      reason: 'آية بلا onPosition لا تكون زرًا صامتًا',
    );
  });

  testWidgets('مهام الحفظ: حالة الإنجاز في تسمية النطاق الدلالية', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    final day0 = DateTime(2026, 1, 1);
    final plan = HifzPlan.create(
      index: WirdMushafIndex.fromData(data),
      settings: HifzSettings(amountPerDay: 5),
      startDate: day0,
    ).completeSabaq(day0, ReviewOutcome.passed);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HifzTodayPage(data: data, plan: plan, today: day0),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.bySemanticsLabel(RegExp('الفاتحة.*— تم')),
      findsOneWidget,
      reason: 'قارئ الشاشة يسمع أن النطاق منجز لا أيقونة فقط',
    );
    handle.dispose();
  });

  testWidgets('التسميع: إظهار/إخفاء الكل معطّلان عند انعدام الأثر', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TasmeeSessionView(
            data: data,
            initialSurahNumber: 112,
            initialFromAyah: 1,
            initialToAyah: 2,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
    await tester.pump();

    OutlinedButton buttonOf(String label) => tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byType(OutlinedButton),
      ),
    );

    // الكل مخفي أصلًا: «إخفاء الكل» بلا أثر فيُعطَّل، و«إظهار الكل» حيّ.
    expect(buttonOf('إخفاء الكل').onPressed, isNull);
    expect(buttonOf('إظهار الكل').onPressed, isNotNull);
    // أيقونة كشف آية النطاق تصف الفعل (عين مفتوحة = اكشف).
    expect(find.byIcon(Icons.visibility_off_outlined), findsNothing);

    await tester.tap(find.text('إظهار الكل'));
    await tester.pump();
    expect(buttonOf('إظهار الكل').onPressed, isNull);
    expect(buttonOf('إخفاء الكل').onPressed, isNotNull);
    // بعد الكشف أيقونة البلاطة تصف فعل الإخفاء.
    expect(find.byIcon(Icons.visibility_off_outlined), findsWidgets);
  });
}
