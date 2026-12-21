// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة ak لطبقة العبادة/المعرفة/المجمع: فشل حفظ الأذكار لا
/// يمسح تقدم الذاكرة عند العودة من الخلفية، مؤقّت الاختبار يقف
/// في خلفية النظام كما يقف عند الإخفاء، ومنتقي وقت جلسة
/// المتطوعين لا ينهار بعد عبور الصفحة الحية لليوم المختار.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/quiz_page.dart';
import 'package:muaalem_app/volunteers.dart';
import 'package:muaalem_app/volunteers_page.dart';

/// مخزن أذكار قراءته تنجح وحفظه يفشل دائمًا (قرص ممتلئ مثلًا):
/// القرص يبقى على الحالة القديمة بينما الذاكرة تقدمت.
class _SaveFailingAdhkarStore implements AdhkarProgressStore {
  _SaveFailingAdhkarStore(this._saved);

  final AdhkarProgress? _saved;

  @override
  Future<AdhkarProgress?> load() async => _saved;

  @override
  Future<void> save(AdhkarProgress progress) async =>
      throw StateError('disk full');
}

void main() {
  testWidgets('adhkar: failed save then resume keeps in-memory progress', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 20, 9);
    final store = _SaveFailingAdhkarStore(
      AdhkarProgress(dateKey: AdhkarProgress.dateKeyFor(now)),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AdhkarView(
              data: const AdhkarData(
                categories: [
                  AdhkarCategory(
                    id: 'morning',
                    title: 'أذكار الصباح',
                    items: [Dhikr(id: 'm1', text: 'ذكر أول', repeat: 3)],
                  ),
                ],
              ),
              store: store,
              clock: () => now,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('٣'), findsWidgets);

    // ضغطة تتقدم بالذاكرة (المتبقي ٢) لكن الحفظ يفشل.
    await tester.ensureVisible(find.textContaining('اضغط للتسبيح'));
    await tester.pump();
    await tester.tap(find.textContaining('اضغط للتسبيح'));
    await tester.pump();
    expect(find.text('٢'), findsWidgets);

    // عودة من الخلفية: إعادة القراءة ترى قرصًا قديمًا لأن
    // حفظنا فشل، لا تغييرًا خارجيًا؛ التقدم لا يُمسح.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(find.text('٢'), findsWidgets);
    expect(find.text('٣'), findsNothing);
  });

  testWidgets('quiz timer pauses while the app is backgrounded', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final quran = QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    final adhkar = AdhkarData.parse(File(adhkarAssetPath).readAsStringSync());
    await tester.pumpWidget(
      MaterialApp(
        home: QuizPage(
          store: MemoryQuizScoreStore(),
          quranLoader: () async => quran,
          adhkarLoader: () async => adhkar,
          // بلا حقنهما تُقرأ الأصول الحقيقية داخل منطقة الزمن
          // الوهمي فلا يكتمل التحميل ويعلّق pumpAndSettle.
          hadithLoader: () async =>
              HadithData.parse(File(hadithAssetPath).readAsStringSync()),
          tafsirLoader: () async =>
              TafsirData.parse(File(tafsirAssetPath).readAsStringSync()),
          seedFactory: () => 11,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quiz-start')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1)); // تبقى ٤٤ ثانية

    // خلفية النظام (مكالمة/تطبيق آخر) دقيقة كاملة: لا ينتهي
    // وقت السؤال والمستخدم خارج التطبيق، كما عند إخفاء الصفحة.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 60));
    expect(find.byKey(const Key('quiz-feedback')), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 43));
    expect(find.byKey(const Key('quiz-feedback')), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const Key('quiz-feedback')), findsOneWidget);
    expect(find.textContaining('انتهى الوقت'), findsOneWidget);
  });

  testWidgets('volunteers: time picker opens after the chosen day has passed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var now = DateTime(2026, 12, 20, 9);
    await tester.pumpWidget(
      MaterialApp(
        home: VolunteersPage(store: MemoryVolunteersStore(), now: () => now),
      ),
    );
    await tester.pumpAndSettle();

    // الصفحة حية في الدرج ويوم البدء الافتراضي (غدًا) صار
    // ماضيًا: فتح المنتقي لا ينهار بتأكيد initialDate.
    now = DateTime(2026, 12, 23, 9);
    final button = find.widgetWithText(OutlinedButton, 'اختيار الوقت');
    await tester.scrollUntilVisible(
      button,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
