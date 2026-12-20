// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة طبقة العبادة/المعرفة/المجمع (حزمة ai): تسريب أرقام
/// غربية إلى الواجهة العربية، سباق مهلة تحميل الأذكار الأولى،
/// ومنسّقات إدخال كانت تحذف الحروف فتغيّر الرقم صامتًا.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/wird.dart';
import 'package:muaalem_app/zakat_page.dart';

void main() {
  group('أرقام لغة الواجهة لا تسرّب غربية إلى العربية', () {
    test('وقت الصلاة والعدّ التنازلي عربيًا بمشرقية، وen/id كما هما', () {
      expect(formatPrayerTime(DateTime(2026, 1, 1, 5, 12)), '٥:١٢ ص');
      expect(
        formatPrayerTime(DateTime(2026, 1, 1, 5, 12), english: true),
        '5:12 AM',
      );
      expect(
        formatPrayerTime(
          DateTime(2026, 1, 1, 18, 21),
          language: AppLanguage.id,
        ),
        '18.21',
      );
      expect(
        formatCountdown(
          const Duration(hours: 1, minutes: 2, seconds: 3),
          language: AppLanguage.ar,
        ),
        '١:٠٢:٠٣',
      );
      expect(
        formatCountdown(
          const Duration(hours: 1, minutes: 2, seconds: 3),
          language: AppLanguage.en,
        ),
        '1:02:03',
      );
    });

    test('نص التذكير الذكي العربي بعدد مشرقي', () {
      final text = smartReminderText(
        SmartReminderCandidate(
          kind: SmartReminderKind.review,
          reasonDate: DateTime(2026, 12, 20),
          deliverAt: DateTime(2026, 12, 20, 17),
          count: 12,
        ),
      );
      expect(text.body, contains('١٢'));
      expect(text.body, isNot(contains('12')));
    });

    test('وصف نطاق الورد العربي (نص إشعار) بمشرقية', () {
      const day = WirdDay(
        dayIndex: 1,
        start: AyahPosition(surah: 1, ayah: 1),
        end: AyahPosition(surah: 2, ayah: 141),
        startPage: 1,
        endPage: 22,
        startGlobal: 0,
        endGlobal: 147,
      );
      final label = day.rangeLabel((n) => n == 1 ? 'الفاتحة' : 'البقرة');
      expect(label, 'من الفاتحة ١ إلى البقرة ١٤١');
    });
  });

  group('منسّق الإدخال يرفض ولا يحذف', () {
    test('لصق فيه حرف مرفوض كاملًا والقيمة السابقة تبقى', () {
      final formatter = RejectDisallowedInputFormatter(
        RegExp(r'[0-9٠-٩۰-۹.,٫٬\- ]'),
      );
      const before = TextEditingValue(text: '100');
      // «1e5» كانت تصير «15» بحذف الحرف صامتًا.
      expect(
        formatter.formatEditUpdate(before, const TextEditingValue(text: '1e5')),
        before,
      );
      expect(
        formatter
            .formatEditUpdate(before, const TextEditingValue(text: '١٠٠٬٠٠٠'))
            .text,
        '١٠٠٬٠٠٠',
      );
      final digitsOnly = RejectDisallowedInputFormatter(RegExp(r'[0-9٠-٩۰-۹]'));
      // «2.5» في حقل صحيح كانت تصير «25».
      expect(
        digitsOnly.formatEditUpdate(
          const TextEditingValue(text: '2'),
          const TextEditingValue(text: '2.5'),
        ),
        const TextEditingValue(text: '2'),
      );
    });

    testWidgets('حقل مال الزكاة لا يحوّل 1e5 إلى 15', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: ZakatPage()));
      await tester.pump();
      final field = find.byKey(const ValueKey('zakat-wealth-field'));
      await tester.enterText(field, '100');
      await tester.pump();
      await tester.enterText(field, '1e5');
      await tester.pump();
      final controller = tester.widget<TextField>(field).controller!;
      expect(controller.text, '100');
    });
  });

  group('مهلة تحميل الأذكار الأولى لا تدهس المحفوظ', () {
    AdhkarData data() => const AdhkarData(
      categories: [
        AdhkarCategory(
          id: 'morning',
          title: 'أذكار الصباح',
          items: [Dhikr(id: 'm1', text: 'ذكر صباح', repeat: 3)],
        ),
        AdhkarCategory(
          id: 'evening',
          title: 'أذكار المساء',
          items: [Dhikr(id: 'e1', text: 'ذكر مساء', repeat: 2)],
        ),
      ],
    );

    testWidgets('ضغطة قبل وصول القراءة: الحفظ يُعلَّق ثم يُدمج', (
      tester,
    ) async {
      final store = _DelayedStore();
      final now = DateTime(2026, 12, 20, 8);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AdhkarView(data: data(), store: store, clock: () => now),
            ),
          ),
        ),
      );
      await tester.pump();
      // تجاوز مهلة الثانيتين: العرض يبدأ والقراءة ما زالت جارية.
      await tester.pump(const Duration(seconds: 3));
      await tester.ensureVisible(find.textContaining('اضغط للتسبيح'));
      await tester.pump();
      await tester.tap(find.textContaining('اضغط للتسبيح'));
      await tester.pump();
      // لا كتابة فوق القرص قبل وصول المحفوظ.
      expect(store.saved, isEmpty);

      store.complete(
        const AdhkarProgress(
          dateKey: '2026-12-20',
          selectedCategoryId: 'evening',
          categories: {
            'evening': AdhkarCategoryProgress(
              index: 0,
              dhikrId: 'e1',
              remaining: 0,
              finished: true,
            ),
          },
        ),
      );
      await tester.pump();
      await tester.pump();
      // الحفظ المعلَّق أُطلق مدمجًا: ضغطة الصباح وفئة المساء
      // المحفوظة معًا، لا محو لإحداهما.
      expect(store.saved, hasLength(1));
      final saved = store.saved.single;
      expect(saved.categories['morning']!.remaining, 2);
      expect(saved.categories['evening']!.finished, isTrue);
    });

    testWidgets('بلا تفاعل: المحفوظ المتأخر يُطبَّق عند وصوله', (tester) async {
      final store = _DelayedStore();
      final now = DateTime(2026, 12, 20, 8);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AdhkarView(data: data(), store: store, clock: () => now),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      store.complete(
        const AdhkarProgress(
          dateKey: '2026-12-20',
          selectedCategoryId: 'morning',
          categories: {
            'morning': AdhkarCategoryProgress(
              index: 0,
              dhikrId: 'm1',
              remaining: 1,
            ),
          },
        ),
      );
      await tester.pump();
      await tester.pump();
      // المتبقي المعروض ١ (مشرقيًا) لا ٣ من بداية الصفر المؤقتة.
      expect(find.text('١'), findsWidgets);
      expect(store.saved, isEmpty);
    });
  });
}

class _DelayedStore implements AdhkarProgressStore {
  final _completer = Completer<AdhkarProgress?>();
  final saved = <AdhkarProgress>[];

  void complete(AdhkarProgress? progress) => _completer.complete(progress);

  @override
  Future<AdhkarProgress?> load() => _completer.future;

  @override
  Future<void> save(AdhkarProgress progress) async => saved.add(progress);
}
