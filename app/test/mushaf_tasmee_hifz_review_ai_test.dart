// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة ai لطبقة مصحف/تسميع/حفظ: حدث حفظ قبل يوم حفظ نطاقه،
// فتح التركيز المزدوج، بادئة «سورة/surah» بعد الرقم/الاسم،
// ومستوى إخفاء كسري في إعدادات تالفة.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/focus_mode.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/mushaf_pages.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tasmee_hiding.dart';
import 'package:muaalem_app/wird.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late WirdMushafIndex index;

  setUpAll(() async {
    data = await QuranData.load();
    index = WirdMushafIndex.fromData(data);
  });

  test('حدث قبل يوم حفظ نطاقه يُسقط وحده وتبقى الخطة وحدثها الشرعي', () {
    final day0 = DateTime.utc(2026, 12, 20);
    final plan = HifzPlan.create(
      index: index,
      settings: HifzSettings(amountPerDay: 5),
      startDate: day0,
    ).completeSabaq(day0, ReviewOutcome.passed);
    expect(plan.events, hasLength(1));
    expect(plan.chunks.single.learnedOn, day0);

    // نسخة مستعادة تحمل حدثًا داخل النطاق نفسه لكن مؤرخًا قبل
    // يوم حفظه: مستحيل شرعيًا، فلا يصوّت في التكييف ولا يبني
    // سلسلة، ولا تُرفض الخطة كلها بسببه.
    final json = jsonDecode(plan.encode()) as Map<String, dynamic>;
    (json['events'] as List).add({
      'date': '2026-12-19',
      'chunk': plan.chunks.single.startGlobal,
      'kind': 'sabqi',
      'outcome': 'struggled',
    });
    final restored = HifzPlan.fromJson(index, json);
    expect(restored, isNotNull);
    expect(restored!.events, hasLength(1));
    expect(restored.events.single.date, day0);
    expect(restored.chunks, plan.chunks);
  });

  test('بحث السور: بادئة سورة/surah بعد الرقم أو الاسم تُفهم', () {
    expect(data.searchSurahs('٢ سورة').map((s) => s.number), [2]);
    expect(data.searchSurahs('2 surah').map((s) => s.number), [2]);
    expect(data.searchSurahs('البقرة سورة').map((s) => s.number), [2]);
    expect(data.searchSurahs('baqara surah').map((s) => s.number), [2]);
    // الصور الأصلية كما هي، والمتناقض يبقى بلا نتيجة.
    expect(data.searchSurahs('سورة ٢').map((s) => s.number), [2]);
    expect(data.searchSurahs('surah 2').map((s) => s.number), [2]);
    expect(data.searchSurahs('2 surah 3'), isEmpty);
  });

  test('إعدادات الإخفاء: مستوى كسري تلف يعود للافتراضي لا يُقرَّب', () {
    expect(
      TasmeeHidingSettings.decode('{"v":1,"mode":"words","level":2.5}'),
      const TasmeeHidingSettings(mode: TasmeeHideMode.words),
    );
    // الصحيح كما هو، والمتضخم يُحصر كما كان بلا فيض.
    expect(
      TasmeeHidingSettings.decode('{"v":1,"mode":"words","level":3}'),
      const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 3),
    );
    expect(
      TasmeeHidingSettings.decode('{"v":1,"mode":"words","level":99}'),
      const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 4),
    );
    expect(
      TasmeeHidingSettings.decode('{"v":1,"mode":"words","level":1e308}'),
      const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 4),
    );
  });

  testWidgets('ضغطة مزدوجة على تركيز قارئ الصفحات لا تكدّس صفحتين', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: MushafPageReaderPage(data: data, initialPage: 1)),
    );
    await tester.pump();
    final focusButton = find.byKey(const ValueKey('mushaf-open-focus'));
    expect(focusButton, findsOneWidget);
    await tester.tap(focusButton);
    await tester.tap(focusButton, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(FocusReadingPage), findsOneWidget);
  });
}
