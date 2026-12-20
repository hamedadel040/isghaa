// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة طبقة العبادة/المعرفة/المجمع (ap): ساعة راجعة لا تمحو
/// تقدم أذكار اليوم، نقرة مزدوجة لا تفتح حوارين في المتطوعين،
/// سهم رجوع الحلقات باتجاه العربية، ثوابت لا تُكسر من خارج
/// الحالة (تسلسل الحجز/خريطة تقدم التجويد)، وأرقام مشرقية
/// وفصحى في نصوص الهجري والتذكير الذكي.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/circles.dart';
import 'package:muaalem_app/circles_page.dart';
import 'package:muaalem_app/hijri.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/volunteers.dart';
import 'package:muaalem_app/volunteers_page.dart';

AdhkarData _smallData() => const AdhkarData(
  categories: [
    AdhkarCategory(
      id: 'morning',
      title: 'أذكار الصباح',
      items: [
        Dhikr(id: 'm1', text: 'ذكر صباح أول', repeat: 3),
        Dhikr(id: 'm2', text: 'ذكر صباح ثانٍ', repeat: 1),
      ],
    ),
  ],
);

Widget _adhkarApp(AdhkarProgressStore store, DateTime Function() clock) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AdhkarView(data: _smallData(), store: store, clock: clock),
        ),
      ),
    );

Future<void> _tapCounter(WidgetTester tester) async {
  await tester.ensureVisible(find.textContaining('اضغط للتسبيح'));
  await tester.pump();
  await tester.tap(find.textContaining('اضغط للتسبيح'));
  await tester.pump();
}

void main() {
  group('adhkar: clock moved back does not erase today', () {
    testWidgets('future-dated (tomorrow) progress resumes, not reset', (
      tester,
    ) async {
      // تقدم حُفظ اليوم ثم رجعت ساعة الجهاز يومًا: المحفوظ
      // بتاريخ الغد بالنسبة للساعة الراجعة.
      final store = MemoryAdhkarProgressStore(
        const AdhkarProgress(
          dateKey: '2026-12-21',
          selectedCategoryId: 'morning',
          categories: {
            'morning': AdhkarCategoryProgress(
              index: 0,
              dhikrId: 'm1',
              remaining: 2,
            ),
          },
        ),
      );
      await tester.pumpWidget(
        _adhkarApp(store, () => DateTime(2026, 12, 20, 18)),
      );
      await tester.pumpAndSettle();
      // المتبقي المستأنف ٢ لا بداية جديدة ٣.
      expect(find.text('٢'), findsOneWidget);
      await _tapCounter(tester);
      expect(find.text('١'), findsOneWidget);
      // الحفظ يبقى بتاريخه الأصلي حتى لا يصير «أمس» عند عودة
      // الساعة فيضيع.
      final saved = await store.load();
      expect(saved!.dateKey, '2026-12-21');
      expect(saved.categories['morning']!.remaining, 1);
    });

    testWidgets('clock back mid-session keeps counters', (tester) async {
      var now = DateTime(2026, 12, 20, 18);
      final store = MemoryAdhkarProgressStore();
      await tester.pumpWidget(_adhkarApp(store, () => now));
      await tester.pumpAndSettle();
      await _tapCounter(tester);
      expect(find.text('٢'), findsOneWidget);
      // رجوع الساعة يومًا أثناء الجلسة ليس يومًا جديدًا.
      now = DateTime(2026, 12, 19, 18);
      await _tapCounter(tester);
      expect(find.text('١'), findsOneWidget);
      final saved = await store.load();
      expect(saved!.dateKey, '2026-12-20');
      expect(saved.categories['morning']!.remaining, 1);
    });

    testWidgets('far-future saved date is not resumed forever', (tester) async {
      final store = MemoryAdhkarProgressStore(
        const AdhkarProgress(
          dateKey: '2027-06-01',
          categories: {
            'morning': AdhkarCategoryProgress(
              index: 0,
              dhikrId: 'm1',
              remaining: 1,
            ),
          },
        ),
      );
      await tester.pumpWidget(
        _adhkarApp(store, () => DateTime(2026, 12, 20, 18)),
      );
      await tester.pumpAndSettle();
      expect(find.text('٣'), findsOneWidget);
    });
  });

  group('volunteers: double tap opens one dialog', () {
    testWidgets('close-report double tap stacks no second dialog', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 19, 10);
      final state = VolunteersState();
      final report = state.fileReport(
        reporterId: 'reporter-1',
        reportedId: 'reported-1',
        category: ReportCategory.other,
        details: 'تفاصيل كافية للبلاغ هنا',
        now: now,
      );
      state.reviewReport(report.id, to: ReportStatus.underReview, now: now);
      await tester.pumpWidget(
        MaterialApp(
          home: VolunteersPage(
            store: MemoryVolunteersStore(state),
            now: () => now,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(Key('report-action-${report.id}'));
      await tester.scrollUntilVisible(
        button,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      // استدعاءان قبل أن يُبنى الحوار الأول (نقرة مزدوجة سريعة):
      // الثاني يجب أن يُبتلع بالحارس لا أن يكدّس حوارًا ثانيًا.
      final onPressed = tester.widget<OutlinedButton>(button).onPressed!;
      onPressed();
      onPressed();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });

  group('circles: back arrow follows UI direction', () {
    testWidgets('Arabic detail back arrow points right', (tester) async {
      final state = CirclesState();
      state.createCircle(
        name: 'حلقة الفجر',
        supervisorName: 'مشرف',
        schedule: CircleWirdSchedule(
          ayahsPerDay: 10,
          weekdays: const {1, 2, 3, 4, 5, 6, 7},
          startDate: DateTime.utc(2026, 12, 14),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: CirclesPage(
            store: MemoryCirclesStore(state),
            today: DateTime.utc(2026, 12, 14),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('حلقة الفجر'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.arrow_forward), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back), findsNothing);
    });
  });

  group('invariants cannot be broken from outside', () {
    test('volunteers nextSeq advances only through booking', () {
      final now = DateTime.utc(2026, 12, 19, 10);
      final state = VolunteersState(
        sheikhs: [
          SheikhProfile(
            id: 'sheikh-1',
            displayName: 'شيخ موثق',
            checks: VerificationCheck.values.toSet(),
          ),
        ],
      );
      expect(state.nextSeq, 1);
      final session = state.scheduleSession(
        sheikhId: 'sheikh-1',
        title: 'حلقة تسميع',
        startsAt: now.add(const Duration(hours: 2)),
        durationMinutes: 45,
        capacity: 1,
        audience: SessionAudience.adults,
        now: now,
      );
      final first = state.bookSeat(
        sessionId: session.id,
        participantId: 'p1',
        displayName: 'مشارك أول',
        ageYears: 30,
        now: now,
      );
      final second = state.bookSeat(
        sessionId: session.id,
        participantId: 'p2',
        displayName: 'مشارك ثانٍ',
        ageYears: 30,
        now: now,
      );
      expect(first.seq, 1);
      expect(second.seq, 2);
      expect(state.nextSeq, 3);
      // الحالة المحفوظة تُستعاد كما هي (لا رفض شامل).
      final restored = VolunteersState.decode(state.encode());
      expect(restored.nextSeq, 3);
      expect(restored.bookings.length, 2);
    });

    test('tajweed progress map is copied, filtered, unmodifiable', () {
      final source = <String, TajweedLessonProgress>{
        'lesson-1': const TajweedLessonProgress(
          completed: true,
          bestCorrect: 4,
          bestTotal: 5,
          attempts: 2,
        ),
        // إتمام بلا محاولة: مستحيل من recordAttempt ويسقط عند
        // إعادة التحميل، فلا يدخل من المنشئ أصلًا.
        'lesson-2': const TajweedLessonProgress(completed: true),
      };
      final progress = TajweedProgress(source);
      expect(progress.lessons.keys, ['lesson-1']);
      // تعديل خريطة المتصل بعد البناء لا يمس التقدم.
      source['lesson-3'] = const TajweedLessonProgress(
        completed: true,
        bestCorrect: 1,
        bestTotal: 1,
        attempts: 1,
      );
      expect(progress.lessons.containsKey('lesson-3'), isFalse);
      expect(
        () => progress.lessons['lesson-4'] = const TajweedLessonProgress(),
        throwsUnsupportedError,
      );
      // والتسجيل المشروع ما زال يعمل ويُستعاد.
      progress.recordAttempt('lesson-2', 3, 3);
      final restored = TajweedProgress.decode(progress.encode());
      expect(restored.isCompleted('lesson-1'), isTrue);
      expect(restored.isCompleted('lesson-2'), isTrue);
    });
  });

  group('Eastern digits and fusha in worship texts', () {
    test('Laylat al-Qadr note uses Eastern digits', () {
      final occasion = islamicOccasions.firstWhere(
        (o) => o.month == 9 && o.day == 27,
      );
      expect(occasion.note, contains('٢٧'));
      expect(occasion.note, isNot(contains('27')));
    });

    test('smart reminder Arabic is fusha, count Eastern', () {
      final many = smartReminderText(
        SmartReminderCandidate(
          kind: SmartReminderKind.review,
          reasonDate: DateTime(2026, 12, 20),
          deliverAt: DateTime(2026, 12, 20, 17),
          count: 25,
        ),
      );
      expect(many.body, isNot(contains('هتظهر')));
      expect(many.body, isNot(contains('فيه نطاقات')));
      final few = smartReminderText(
        SmartReminderCandidate(
          kind: SmartReminderKind.review,
          reasonDate: DateTime(2026, 12, 20),
          deliverAt: DateTime(2026, 12, 20, 17),
          count: 3,
        ),
      );
      expect(few.body, contains('٣'));
      final wird = smartReminderText(
        SmartReminderCandidate(
          kind: SmartReminderKind.wirdBehind,
          reasonDate: DateTime(2026, 12, 20),
          deliverAt: DateTime(2026, 12, 20, 17),
          count: 1,
        ),
      );
      expect(wird.body, isNot(contains('متى ما')));
    });
  });
}
