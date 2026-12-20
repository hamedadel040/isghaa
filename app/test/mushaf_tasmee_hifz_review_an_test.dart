// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة مصحف/تسميع/حفظ: حدث حفظ داخل نطاق اتحاد بعد دمج
// مزامنة متداخل (لا عند بدايته)، وعمر شرح تعديل حمل الحفظ
// عبر انتقال التوقيت الصيفي. كل البيانات هنا وهمية للاختبار.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/stats.dart';
import 'package:muaalem_app/wird.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('hifz stats resolve events inside a merged union chunk, '
      'not only at its start', () {
    // جهازان بمقدارين مختلفين: نطاق 0..4 مضوم عند إنشاء الخطة
    // ونطاق سبق 5..14 حُفظ لاحقًا، ثم دمجهما اتحادًا 0..14.
    // حدثا السبق والمراجعة يبقيان عند بداية النطاق الأصلي (5)
    // داخل الاتحاد، كما يبقيهما دمج المزامنة وكما تعالجهما
    // مهام الخطة وتقييمها.
    final raw = jsonEncode({
      'v': 1,
      'startDate': '2026-12-01',
      'chunks': [
        {
          's': 0,
          'e': 14,
          'learned': '2026-11-23',
          'interval': 7,
          'ease': 2.5,
          'reps': 1,
          'lapses': 0,
          'due': '2026-12-08',
          'reviewed': '2026-12-12',
        },
      ],
      'events': [
        {
          'date': '2026-12-10',
          'chunk': 5,
          'kind': 'sabaq',
          'outcome': 'passed',
        },
        {
          'date': '2026-12-12',
          'chunk': 5,
          'kind': 'sabqi',
          'outcome': 'mastered',
        },
      ],
    });
    final events = statsEventsFromHifzJson(raw);
    final memorized = events
        .where((e) => e.kind == StatsKind.memorized)
        .toList();
    // الجزء المضوم قبل بداية السبق الأصلي يظهر يوم إنشاء
    // الخطة، وجزء السبق نفسه بيوم حدثه؛ لا تُنسب الآيات
    // الخمس عشرة كلها ليوم الإنشاء قبل حدوث السبق.
    expect(memorized, hasLength(2));
    expect(memorized[0].ayahs, 5);
    expect(memorized[0].date, DateTime.utc(2026, 12, 1));
    expect(memorized[1].ayahs, 10);
    expect(memorized[1].date, DateTime.utc(2026, 12, 10));
    // مراجعة النطاق الأصلي لا تُحسب صفر آية لمجرد أن بداية
    // الاتحاد ليست بدايته.
    final review = events.singleWhere((e) => e.kind == StatsKind.review);
    expect(review.ayahs, 15);
    expect(events.where((e) => e.kind == StatsKind.session), hasLength(1));
  });

  testWidgets('adaptive explanation age counts calendar days across DST', (
    tester,
  ) async {
    // في Africa/Cairo يبدأ التوقيت الصيفي 2026-04-24؛ الفرق
    // بين منتصفي الليل المحليين إلى 2026-05-09 خمسة عشر
    // يومًا تقويميًا لكنه 14 يومًا و23 ساعة كمدة، فطرح
    // Duration كان يبقي شرح «الأيام الأخيرة» يومًا زائدًا.
    // (في منطقة بلا DST يمر الاختبار قبل الإصلاح وبعده.)
    final data = await tester.runAsync(QuranData.load);
    final index = WirdMushafIndex.fromData(data!);
    final base = HifzPlan.create(
      index: index,
      settings: HifzSettings(),
      startDate: DateTime(2026, 4, 1),
    );
    final plan = HifzPlan.decode(
      index,
      jsonEncode({
        ...base.toJson(),
        'adaptive': {
          'enabled': true,
          'level': -1,
          'restDays': <String>[],
          'lastKind': 'lightened',
          'lastOn': '2026-04-24',
          'lastSource': 'manual',
        },
      }),
    )!;
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HifzTodayPage(
              data: data,
              plan: plan,
              today: DateTime(2026, 5, 9, 12),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.textContaining('لاحظنا تعثرًا متكررًا'),
      findsNothing,
      reason: 'تعديل قبل 15 يومًا تقويميًا ليس شرحًا حديثًا',
    );
  });

  test('hifz stats drop events outside every chunk', () {
    // حدث لا يغطيه نطاق محفوظ لا تنتجه عملية شرعية وترفضه
    // قراءة الخطة نفسها؛ بقاؤه في الإحصاء كان يصنع جلسة
    // ومراجعة لعمل لم يحدث.
    final raw = jsonEncode({
      'v': 1,
      'startDate': '2026-12-01',
      'chunks': [
        {
          's': 0,
          'e': 9,
          'learned': '2026-12-02',
          'interval': 1,
          'ease': 2.5,
          'reps': 0,
          'lapses': 0,
          'due': '2026-12-03',
        },
      ],
      'events': [
        {
          'date': '2026-12-05',
          'chunk': 50,
          'kind': 'sabaq',
          'outcome': 'passed',
        },
        {
          'date': '2026-12-06',
          'chunk': 60,
          'kind': 'manzil',
          'outcome': 'passed',
        },
      ],
    });
    final events = statsEventsFromHifzJson(raw);
    expect(events.where((e) => e.kind == StatsKind.session), isEmpty);
    expect(events.where((e) => e.kind == StatsKind.review), isEmpty);
    // النطاق نفسه بلا حدث سبق يبقى محفوظًا مضومًا يوم الإنشاء.
    final memorized = events.singleWhere((e) => e.kind == StatsKind.memorized);
    expect(memorized.ayahs, 10);
    expect(memorized.date, DateTime.utc(2026, 12, 1));
  });
}
