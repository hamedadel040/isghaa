// مراجعة ag: عبادة/معرفة/مجمع — عيوب حقيقية عبر المحاور.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/circles.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/quiz_page.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/volunteers.dart';

class _FakePort implements NotificationPort {
  final scheduled = <int, ScheduledNotification>{};
  final cancelled = <int>[];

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
  Future<void> schedule(ScheduledNotification notification) async {
    scheduled[notification.id] = notification;
  }

  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
    scheduled.remove(id);
  }
}

class _FailingQuizStore implements QuizScoreStore {
  @override
  Future<QuizHistory> load() async => QuizHistory();

  @override
  Future<void> save(QuizHistory history) async =>
      throw StateError('save failed');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 12, 19, 10);

  VolunteersState volunteersWithTwoSessions() {
    final state = VolunteersState(
      sheikhs: [
        SheikhProfile(
          id: 'sheikh-1',
          displayName: 'شيخ موثق',
          checks: VerificationCheck.values.toSet(),
        ),
      ],
    );
    for (final hours in [2, 5]) {
      state.scheduleSession(
        sheikhId: 'sheikh-1',
        title: 'حلقة تسميع',
        startsAt: now.add(Duration(hours: hours)),
        durationMinutes: 45,
        capacity: 1,
        audience: SessionAudience.adults,
        now: now,
      );
    }
    return state;
  }

  Booking bookAdult(VolunteersState state, LiveSession session, String id) =>
      state.bookSeat(
        sessionId: session.id,
        participantId: id,
        displayName: id,
        ageYears: 30,
        now: now,
      );

  group('متطوعون: الحظر وبقاء الحالة', () {
    test('حظر من جلسة يخرجه من جلسات الشيخ الأخرى ولا يمسح الحالة عند إعادة التحميل', () {
      final state = volunteersWithTwoSessions();
      final first = state.sessions[0];
      final second = state.sessions[1];
      bookAdult(state, first, 'bad');
      bookAdult(state, second, 'bad');
      final waiting = bookAdult(state, second, 'waiting');
      expect(waiting.status, BookingStatus.waitlisted);

      state.moderate(
        sessionId: first.id,
        participantId: 'bad',
        action: ModerationAction.ban,
        actorRole: ActorRole.hostSheikh,
        actorId: 'sheikh-1',
        reason: 'إساءة موثقة',
        now: now,
      );

      // الحجز المؤكد في الجلسة الثانية أُلغي ورُقّي المنتظر مكانه،
      // فلا تبقى حالة نشطة لمحظور ترفضها إعادة التحميل الصارمة
      // وتمسح كل بيانات المتطوعين.
      expect(
        state.bookings
            .where((b) => b.participantId == 'bad')
            .every((b) => !b.status.isActive),
        isTrue,
      );
      expect(state.bookingById(waiting.id)!.status, BookingStatus.confirmed);
      final reloaded = VolunteersState.decode(state.encode());
      expect(reloaded.sessions, hasLength(2));
      expect(reloaded.bookings, hasLength(3));
      expect(reloaded.isBanned('bad', 'sheikh-1'), isTrue);
    });

    test('حظر المشرف العام يخرج المحظور من كل الجلسات', () {
      final state = volunteersWithTwoSessions();
      bookAdult(state, state.sessions[0], 'bad');
      bookAdult(state, state.sessions[1], 'bad');
      state.moderate(
        sessionId: state.sessions[0].id,
        participantId: 'bad',
        action: ModerationAction.ban,
        actorRole: ActorRole.moderator,
        actorId: 'mod-1',
        reason: 'إساءة موثقة',
        now: now,
      );
      expect(state.bookings.every((b) => !b.status.isActive), isTrue);
      expect(VolunteersState.decode(state.encode()).bookings, hasLength(2));
    });

    test('تفاصيل بلاغ من محارف خفية لا تتجاوز حد العشرة أحرف', () {
      expect(
        () => AbuseReport(
          id: 'r1',
          reporterId: 'a',
          reportedId: 'b',
          category: ReportCategory.other,
          // عشرة محارف اتجاه خفية + حرف واحد: النص المنظّف حرف.
          details: '${'\u202E' * 10}x',
          createdAt: now,
        ),
        throwsA(isA<VolunteersException>()),
      );
    });

    test('موضع الانتظار ومعرّف الفاعل يقبلان نفس تنظيف المعرفات', () {
      final state = volunteersWithTwoSessions();
      final session = state.sessions[0];
      bookAdult(state, session, 'first');
      final waiting = bookAdult(state, session, 'second');
      expect(state.waitlistPosition(' ${waiting.id} '), 1);
      // إلغاء المضيف بمعرّف حوله مسافات/محارف خفية يعمل كالمنظّف.
      final affected = state.cancelSession(
        session.id,
        actorRole: ActorRole.hostSheikh,
        actorId: ' sheikh-1\u200B ',
        now: now,
      );
      expect(affected, 2);
    });
  });

  group('حلقات: إتمام أيام غير مجدولة', () {
    test('الإتمام الإضافي لا يتجاوز التسجيلات المتوقعة في تقدم المجموعة', () {
      final monday = DateTime.utc(2026, 12, 14); // اثنين
      final state = CirclesState();
      final circle = state.createCircle(
        name: 'حلقة',
        supervisorName: 'مشرف',
        schedule: CircleWirdSchedule(
          ayahsPerDay: 10,
          weekdays: {1},
          startDate: monday,
        ),
      );
      final supervisor = circle.members.single;
      // إتمام في الثلاثاء (غير مجدول) زيادة تُحسب آياتها، لكنها
      // ليست «تسجيلًا متوقعًا» فلا يظهر «١ من ٠».
      circle.completeWird(supervisor.id, monday.add(const Duration(days: 1)));
      final tuesday = circle.progressOn(monday.add(const Duration(days: 1)));
      expect(tuesday.doneAyahs, 10);
      expect(tuesday.expectedCheckIns, 0);
      expect(tuesday.completedCheckIns, 0);
      final week = circle.groupProgress(
        monday,
        monday.add(const Duration(days: 6)),
      );
      expect(week.completedCheckIns, lessThanOrEqualTo(week.expectedCheckIns));
    });
  });

  group('اختبارات: فساد سجل النتائج', () {
    Map<String, dynamic> recordJson({
      int correct = 1,
      int score = 20,
      int maxScore = 200,
    }) => {
      'finishedAt': '2026-12-19T10:00:00',
      'difficulty': 'medium',
      'questionCount': 10,
      'correctCount': correct,
      'score': score,
      'maxScore': maxScore,
      'durationSeconds': 60,
    };

    test('نقاط مستحيلة لعدد الإجابات الصحيحة تُرفض والسليم يبقى', () {
      // متوسط: السؤال ٢٠ أو ١٠ (نوع بنصف النقاط). إجابة صحيحة
      // واحدة لا تعطي ٢٠٠، والحد الأقصى لعشرة أسئلة بين ١٠٠ و٢٠٠.
      expect(QuizResultRecord.fromJson(recordJson(score: 200)), isNull);
      expect(QuizResultRecord.fromJson(recordJson(score: 15)), isNull);
      expect(QuizResultRecord.fromJson(recordJson(maxScore: 90)), isNull);
      expect(QuizResultRecord.fromJson(recordJson(maxScore: 210)), isNull);
      expect(QuizResultRecord.fromJson(recordJson()), isNotNull);
      expect(
        QuizResultRecord.fromJson(recordJson(score: 10, maxScore: 100)),
        isNotNull,
      );
    });
  });

  group('تجويد وأذكار: حدود الحفظ والاستعادة', () {
    test('محاولة تجويد خارج حدود إعادة التحميل لا تُسجَّل ثم تضيع', () {
      final progress = TajweedProgress();
      progress.recordAttempt('lesson-1', 10001, 10001);
      expect(progress.of('lesson-1').attempts, 0);
      progress.recordAttempt('x' * 129, 1, 1);
      expect(progress.lessons, isEmpty);
      progress.recordAttempt('lesson-1', 3, 4);
      final reloaded = TajweedProgress.decode(progress.encode());
      expect(reloaded.of('lesson-1').attempts, 1);
      expect(reloaded.of('lesson-1').bestCorrect, 3);
    });

    test('تاريخ أذكار مستحيل يُرفض وآخر ذكر بمتبقٍّ صفر مكتمل', () {
      final raw = jsonEncode({
        'v': 1,
        'date': '2026-02-30',
        'selected': null,
        'categories': <String, dynamic>{},
      });
      expect(AdhkarProgress.decode(raw), isNull);

      final items = [
        const Dhikr(id: 'a', text: 'ذكر أول', repeat: 1),
        const Dhikr(id: 'b', text: 'ذكر أخير', repeat: 3),
      ];
      final counter = DhikrCounter.restored(
        items,
        const AdhkarCategoryProgress(index: 1, dhikrId: 'b', remaining: 0),
      );
      expect(counter.finished, isTrue);
      expect(counter.remaining, 0);
    });
  });

  group('بحث الحديث والمعرفة: كلمات بعد العشرين', () {
    test('الكلمة الحادية والعشرون شرط لا تُهمل في النتائج', () {
      final terms = [for (var i = 1; i <= 21; i++) 'كلمة$i'];
      final text = terms.take(20).join(' ');
      final hadith = HadithData(
        categories: [
          HadithCategory(
            id: 'c',
            title: 'مجموعة',
            items: [
              Hadith(
                id: 'c-1',
                number: 1,
                text: text,
                categoryId: 'c',
                categoryTitle: 'مجموعة',
              ),
            ],
          ),
        ],
        attribution: 'مصدر',
        sourceName: 'مصدر',
        sourceUrl: 'https://example.invalid',
        sourceLicense: 'رخصة',
      );
      expect(hadith.search(terms.join(' ')), isEmpty);
      expect(hadith.search(terms.take(20).join(' ')), hasLength(1));

      final knowledge = KnowledgeData(
        sections: [
          KnowledgeSection(
            id: 's',
            title: 'قسم',
            status: KnowledgeSectionStatus.available,
            attribution: 'مصدر',
            items: [
              KnowledgeItem(
                id: 'i1',
                title: 'عنوان',
                text: text,
                sectionId: 's',
                sectionTitle: 'قسم',
              ),
            ],
          ),
        ],
      );
      expect(knowledge.search(terms.join(' ')), isEmpty);
      expect(knowledge.search(terms.take(20).join(' ')), hasLength(1));
    });
  });

  group('إشعارات ذكية: سجلّ الملغاة', () {
    test('تذكير مستقبلي أُلغي لا يُحسب مُطلَقًا في السجلّ', () async {
      final port = _FakePort();
      final day = DateTime(2026, 1, 10, 12);
      final ledgerStore = MemorySmartReminderLedgerStore(
        SmartReminderLedger({'review:2026-01-10': DateTime(2026, 1, 10, 17)}),
      );
      port.scheduled[notificationIdFor(
        day,
        reviewSlot,
      )] = ScheduledNotification(
        id: notificationIdFor(day, reviewSlot),
        kind: NotificationKind.review,
        scheduledAt: DateTime(2026, 1, 10, 17),
        title: 'مراجعة',
        body: 'مراجعة',
        reasonKey: 'review:2026-01-10',
      );
      final scheduler = NotificationScheduler(
        port: port,
        store: MemoryNotificationSettingsStore(),
        ledgerStore: ledgerStore,
        clock: () => day,
      );
      // إطفاء الذكي يلغي المجدول؛ بقاء قيده المستقبلي كان يجعله
      // «مُطلَقًا» بعد ١٧:٠٠ فيمنع سبب اليوم ويأكل حدّ اليوم.
      await scheduler.reschedule(
        calculator: PrayerCalculator(
          latitude: 30.0444,
          longitude: 31.2357,
          timezoneOffsetHours: 2,
        ),
        settings: NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: false},
          daysAhead: 1,
        ),
      );
      expect(port.scheduled, isEmpty);
      expect(ledgerStore.current.entries, isEmpty);
    });
  });

  testWidgets('اختبار: فشل حفظ النتيجة يُعلن ولا يختفي بصمت', (tester) async {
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
          store: _FailingQuizStore(),
          quranLoader: () async => quran,
          adhkarLoader: () async => adhkar,
          // بلا حقنهما تُقرأ الأصول الحقيقية داخل منطقة الزمن
          // الوهمي فلا يكتمل التحميل ويعلّق pumpAndSettle.
          hadithLoader: () async =>
              HadithData.parse(File(hadithAssetPath).readAsStringSync()),
          tafsirLoader: () async =>
              TafsirData.parse(File(tafsirAssetPath).readAsStringSync()),
          seedFactory: () => 7,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quiz-start')));
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      if (find.byKey(const Key('quiz-result')).evaluate().isNotEmpty) break;
      await tester.tap(find.byKey(const Key('quiz-option-0')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('quiz-next')));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quiz-result')), findsOneWidget);
    expect(find.textContaining('تعذّر الحفظ على هذا الجهاز'), findsOneWidget);
  });
}
