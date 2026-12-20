import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/circles.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/volunteers.dart';
import 'package:muaalem_app/zakat_page.dart';

// مراجعة عبادة/معرفة/مجمع ai: حالات تُنشأ عبر العمليات أو تُستعاد
// من تخزين معدَّل ثم تنهار/تضيع/تُقرأ على غير حقيقتها عند إعادة
// التحميل أو العرض. لا نص ديني جديد هنا.

final _now = DateTime.utc(2026, 12, 19, 10);

VolunteersState _volunteersWithSession() {
  final state = VolunteersState(
    sheikhs: [
      SheikhProfile(
        id: 'sheikh-1',
        displayName: 'شيخ',
        checks: VerificationCheck.values.toSet(),
      ),
    ],
  );
  state.scheduleSession(
    sheikhId: 'sheikh-1',
    title: 'حلقة',
    startsAt: _now.add(const Duration(hours: 2)),
    durationMinutes: 45,
    capacity: 2,
    audience: SessionAudience.adults,
    now: _now,
  );
  return state;
}

QuizQuestion _question({
  QuizDifficulty difficulty = QuizDifficulty.easy,
  int points = 10,
}) => QuizQuestion(
  id: 'q-$points-${difficulty.name}',
  type: QuizQuestionType.surahOrder,
  difficulty: difficulty,
  prompt: 'سؤال؟',
  options: const ['١', '٢'],
  correctIndex: 0,
  explanation: 'شرح',
  source: 'مصدر',
  points: points,
);

void main() {
  group('متطوعون: معرّفات خارج حد إعادة التحميل لا تُنشأ أصلًا', () {
    test('حجز بمعرّف مشارك أطول من ١٢٨ يُرفض ولا يمسح الحالة لاحقًا', () {
      final state = _volunteersWithSession();
      final session = state.sessions.single;
      expect(
        () => state.bookSeat(
          sessionId: session.id,
          participantId: 'p' * 129,
          displayName: 'مشارك',
          ageYears: 30,
          now: _now,
        ),
        throwsA(isA<VolunteersException>()),
      );
      expect(state.bookings, isEmpty);
      // الحالة الباقية تنجو من إعادة التحميل كاملة.
      expect(VolunteersState.decode(state.encode()).sessions, hasLength(1));
    });

    test('بلاغ بمعرّف مُبلَّغ عنه طويل أو جلسة فارغة يُرفض', () {
      final state = _volunteersWithSession();
      expect(
        () => state.fileReport(
          reporterId: 'local:reporter',
          reportedId: 'x' * 129,
          category: ReportCategory.other,
          details: 'تفاصيل كافية للبلاغ',
          now: _now,
        ),
        throwsA(isA<VolunteersException>()),
      );
      expect(
        () => AbuseReport(
          id: 'r1',
          sessionId: '   ',
          reporterId: 'a',
          reportedId: 'b',
          category: ReportCategory.other,
          details: 'تفاصيل كافية للبلاغ',
          createdAt: _now,
        ),
        throwsA(isA<VolunteersException>()),
      );
      expect(
        () => LocalBan(
          participantId: 'a',
          sheikhId: '',
          reason: 'سبب',
          createdAt: _now,
        ),
        throwsA(isA<VolunteersException>()),
      );
      expect(state.reports, isEmpty);
    });

    test('طابع زمني مستحيل في جلسة مستعادة يرفض الحالة لا يزيحها', () {
      final state = _volunteersWithSession();
      final json = jsonDecode(state.encode()) as Map<String, dynamic>;
      final session = (json['sessions'] as List).single as Map<String, dynamic>;
      // ٣١ فبراير كان tryParse يطبّعه إلى ٣ مارس صامتًا.
      session['startsAt'] = '2026-02-31T12:00:00.000Z';
      session['endsAt'] = '2026-02-31T12:45:00.000Z';
      final decoded = VolunteersState.decode(jsonEncode(json));
      expect(decoded.sessions, isEmpty);
      expect(decoded.sheikhs, isEmpty);
    });
  });

  group('حلقات: طوابع مستحيلة لا تُطبَّع ليوم آخر', () {
    test('انضمام/إنشاء بتاريخ مستحيل يرجع لوقت البناء لا ليوم مختلق', () {
      final member = CircleMember.fromJson({
        'id': 'm1',
        'name': 'عضو',
        'role': 'supervisor',
        'joinedAt': '2026-02-31T10:00:00.000Z',
      });
      expect(member, isNotNull);
      expect(member!.joinedAt.month, isNot(3));
      expect(member.joinedAt.day, isNot(3));

      final circle = Circle.fromJson({
        'id': 'c1',
        'name': 'حلقة',
        'description': '',
        'schedule': {
          'ayahsPerDay': 10,
          'weekdays': [1],
          'startDate': '2026-12-14',
        },
        'members': [
          {
            'id': 'm1',
            'name': 'مشرف',
            'role': 'supervisor',
            'joinedAt': '2026-12-14T10:00:00.000Z',
          },
        ],
        'checkIns': <Object?>[],
        'createdAt': '2026-02-31T10:00:00.000Z',
      });
      expect(circle, isNotNull);
      expect(circle!.createdAt.month, isNot(3));
    });
  });

  group('اختبارات: جلسة لا ينجو سجلّها من إعادة التحميل تُرفض قبل البدء', () {
    test('نقاط ليست نصف/كامل نقاط المستوى أو مستوى مختلط', () {
      expect(() => QuizSession([_question(points: 7)]), throwsArgumentError);
      expect(
        () => QuizSession([
          _question(),
          _question(difficulty: QuizDifficulty.hard, points: 30),
        ]),
        throwsArgumentError,
      );
      // نصف النقاط (نوع مولّد فعلي) يبقى مقبولًا وسجلّه ينجو.
      final session = QuizSession([_question(points: 5)]);
      session.answer(0);
      session.next();
      final record = session.toRecord(_now);
      final restored = QuizHistory.decode(QuizHistory([record]).encode());
      expect(restored.records, hasLength(1));
    });

    test('أكثر من ألف سؤال أو مؤقّت فوق يوم يُرفض', () {
      expect(
        () => QuizSession([for (var i = 0; i < 1001; i++) _question()]),
        throwsArgumentError,
      );
      expect(
        () => QuizSession([_question()], secondsPerQuestion: 86401),
        throwsArgumentError,
      );
    });
  });

  group('إشعارات: حمولة ونص ورد صادقان', () {
    test('حمولة صلاة باسم مجهول لا تنقّل', () {
      expect(
        notificationDestinationForPayload('prayer:fajr'),
        NotificationDestination.worship,
      );
      expect(notificationDestinationForPayload('prayer:unknown'), isNull);
      expect(notificationDestinationForPayload('prayer:'), isNull);
    });

    test('نطاق ورد اليوم لا يُلصق بتذكيرات الأيام التالية', () {
      final planned = planNotifications(
        calculator: PrayerCalculator(
          latitude: 30.0444,
          longitude: 31.2357,
          timezoneOffsetHours: 2,
        ),
        settings: NotificationSettings(
          prayerEnabled: {for (final p in Prayer.values) p: false},
          wirdEnabled: true,
          wirdHour: 20,
          wirdMinute: 0,
          daysAhead: 3,
        ),
        now: DateTime(2026, 12, 19),
        wirdBody: 'نطاق اليوم',
      );
      expect(planned, hasLength(3));
      expect(planned.first.body, 'نطاق اليوم');
      for (final later in planned.skip(1)) {
        expect(later.body, isNot('نطاق اليوم'));
      }
    });
  });

  testWidgets('زكاة: تبديل اللغة يُسقط نتيجة قُرئت بقواعد أرقام أخرى', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 4200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget app(AppLanguage language) => MaterialApp(
      home: AppLanguageScope(language: language, child: const ZakatPage()),
    );
    await tester.pumpWidget(app(AppLanguage.ar));
    await tester.pumpAndSettle();
    // بالعربية «100.000» مئة، وبالإندونيسية مئة ألف: نتيجة محسوبة
    // قبل التبديل لا تصف ما تقرأه الحقول بعده.
    await tester.enterText(
      find.byKey(const ValueKey('zakat-wealth-field')),
      '100.000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('zakat-nisab-field')),
      '50',
    );
    final button = find.byKey(const ValueKey('zakat-calculate-button'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('zakat-result')), findsOneWidget);
    await tester.pumpWidget(app(AppLanguage.id));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('zakat-result')), findsNothing);
  });
}
