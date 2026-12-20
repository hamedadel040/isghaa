// مراجعة طبقة الأطفال/الحلقات/المتطوعين/المسابقات: عيوب وُجدت
// وأُصلحت — استبدال قفل والدين قائم بلا تحقق، محارف اتجاه/خفاء
// في الأسماء والمعرّفات تتجاوز الحظر وتنتحل نص الواجهة، جلسة
// «خاصة» بسعة جماعية، وجلسة/سجل مسابقات قابلان للتلاعب/الانهيار.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/circles.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/kids_page.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/volunteers.dart';

final _now = DateTime.utc(2026, 12, 20, 10);

SheikhProfile _fullSheikh() => SheikhProfile(
  id: 'sheikh-1',
  displayName: 'شيخ موثق',
  checks: VerificationCheck.values.toSet(),
);

LiveSession _schedule(
  VolunteersState state, {
  int capacity = 2,
  bool isPrivate = false,
  SessionAudience audience = SessionAudience.adults,
  int startInHours = 2,
}) => state.scheduleSession(
  sheikhId: 'sheikh-1',
  title: 'حلقة تسميع',
  startsAt: _now.add(Duration(hours: startInHours)),
  durationMinutes: 45,
  capacity: capacity,
  audience: audience,
  isPrivate: isPrivate,
  now: _now,
);

void _expectVolError(void Function() fn, VolunteersError error) {
  expect(
    fn,
    throwsA(isA<VolunteersException>().having((e) => e.error, 'error', error)),
  );
}

QuizQuestion _question({int correctIndex = 1, int points = 20}) => QuizQuestion(
  id: 'manual',
  type: QuizQuestionType.surahOrder,
  difficulty: QuizDifficulty.medium,
  prompt: 'سؤال؟',
  options: const ['1', '2', '3', '4'],
  correctIndex: correctIndex,
  explanation: 'شرح',
  source: 'مصدر',
  points: points,
);

void main() {
  group('volunteers: displayed text and ids cannot smuggle invisibles', () {
    test('sheikh/participant/guardian names are cleaned on every path', () {
      final sheikh = SheikhProfile(
        id: 's\u200B1',
        displayName: 'شيخ\u202E\nمزيف\u2066',
      );
      expect(sheikh.id, 's1');
      expect(sheikh.displayName, 'شيخ مزيف');

      final state = VolunteersState(sheikhs: [_fullSheikh()]);
      final session = _schedule(
        state,
        audience: SessionAudience.minors,
        capacity: 2,
      );
      final booking = state.bookSeat(
        sessionId: session.id,
        participantId: 'kid\u200B-1',
        displayName: 'نور\u202E الدين',
        declaredMinor: true,
        guardianName: 'أم\u2069 نور',
        guardianAgeYears: 40,
        guardianPresent: true,
        guardianConsentsToAttend: true,
        now: _now,
      );
      expect(booking.participantId, 'kid-1');
      expect(booking.displayName, 'نور الدين');
      expect(booking.guardianName, 'أم نور');
      // وليّ اسمه محارف خفية فقط = بلا ولي، لا خطأ إدخال عام.
      _expectVolError(
        () => state.bookSeat(
          sessionId: session.id,
          participantId: 'kid-2',
          displayName: 'طفل',
          declaredMinor: true,
          guardianName: '\u202E\u200B',
          guardianAgeYears: 40,
          guardianPresent: true,
          guardianConsentsToAttend: true,
          now: _now,
        ),
        VolunteersError.guardianRequired,
      );
      // الحالة المنظّفة تنجو من الحفظ/القراءة كما هي.
      final restored = VolunteersState.decode(state.encode());
      expect(restored.bookings.single.displayName, 'نور الدين');
    });

    test('invisible-char variant does not bypass kick/ban/self-report', () {
      final state = VolunteersState(sheikhs: [_fullSheikh()]);
      final session = _schedule(state);
      state.bookSeat(
        sessionId: session.id,
        participantId: 'adult-1',
        displayName: 'بالغ',
        ageYears: 30,
        now: _now,
      );
      state.moderate(
        sessionId: session.id,
        participantId: 'adult-1',
        action: ModerationAction.ban,
        actorRole: ActorRole.hostSheikh,
        actorId: 'sheikh-1',
        reason: 'إساءة',
        now: _now,
      );
      // نفس الجلسة: الحظر (وهو أسبق فحصًا من الإخراج) يمنع
      // إعادة الحجز ولو بحرف خفي.
      _expectVolError(
        () => state.bookSeat(
          sessionId: session.id,
          participantId: 'adult-1\u200B',
          displayName: 'بالغ',
          ageYears: 30,
          now: _now,
        ),
        VolunteersError.participantBanned,
      );
      // جلسة أخرى للشيخ نفسه: الحظر يمنع.
      final other = _schedule(state, startInHours: 5);
      _expectVolError(
        () => state.bookSeat(
          sessionId: other.id,
          participantId: '\u2060adult-1',
          displayName: 'بالغ',
          ageYears: 30,
          now: _now,
        ),
        VolunteersError.participantBanned,
      );
      expect(state.isBanned('adult-1\u200B', 'sheikh-1'), isTrue);
      // بلاغ النفس بحرف خفي في أحد المعرّفين مرفوض أيضًا.
      _expectVolError(
        () => state.fileReport(
          reporterId: 'adult-1',
          reportedId: 'adult-1\u200B',
          category: ReportCategory.other,
          details: 'تفاصيل كافية للبلاغ',
          now: _now,
        ),
        VolunteersError.cannotReportSelf,
      );
    });

    test('private session is one-to-one: capacity must be exactly 1', () {
      final state = VolunteersState(sheikhs: [_fullSheikh()]);
      _expectVolError(
        () => _schedule(state, capacity: 2, isPrivate: true),
        VolunteersError.invalidInput,
      );
      final ok = _schedule(state, capacity: 1, isPrivate: true);
      expect(ok.isPrivate, isTrue);
      // JSON مصنع بجلسة خاصة جماعية يُرفض كليًا عند القراءة.
      final crafted = jsonDecode(state.encode()) as Map<String, dynamic>;
      (crafted['sessions'] as List).first['capacity'] = 50;
      expect(VolunteersState.fromJsonStrict(crafted), isNull);
    });
  });

  group('circles: names and description are cleaned like family/kids', () {
    test('bidi/newline smuggling collapses in construction and salvage', () {
      final state = CirclesState();
      final circle = state.createCircle(
        name: 'حلقة\u202E\nالفجر',
        description: 'وصف\u2066  متعدد\nالأسطر',
        supervisorName: 'مشرف\u200B أول',
        schedule: CircleWirdSchedule(
          ayahsPerDay: 5,
          weekdays: {1, 3, 5},
          startDate: _now,
        ),
      );
      expect(circle.name, 'حلقة الفجر');
      expect(circle.description, 'وصف متعدد الأسطر');
      expect(circle.members.single.name, 'مشرف أول');
      final member = circle.addMember(name: 'طالب\u202A\nجديد');
      expect(member.name, 'طالب جديد');
      // اسم محارف خفية فقط مرفوض، لا عضو بلا اسم ظاهر.
      expect(() => circle.addMember(name: '\u202E\u200B'), throwsArgumentError);
      final restored = CirclesState.decode(state.encode());
      expect(restored.circles.single.name, 'حلقة الفجر');
    });
  });

  group('quiz: session and history cannot be poisoned or crash', () {
    test('session defensively copies and validates its questions', () {
      final questions = [_question(), _question()];
      final session = QuizSession(questions);
      questions.clear();
      expect(session.total, 2);
      expect(session.maxScore, 40);
      expect(() => session.questions.add(_question()), throwsUnsupportedError);
      expect(
        () => QuizSession([_question(correctIndex: 9)]),
        throwsArgumentError,
      );
      expect(() => QuizSession([_question(points: -5)]), throwsArgumentError);
    });

    test('history: negative recent, unknown version, impossible records', () {
      final history = QuizHistory([
        QuizResultRecord(
          finishedAt: DateTime(2026, 12, 19),
          difficulty: QuizDifficulty.easy,
          questionCount: 10,
          correctCount: 5,
          score: 50,
          maxScore: 100,
        ),
      ]);
      expect(history.recent(-1), isEmpty);
      expect(history.recent(0), isEmpty);
      expect(history.recent(1).length, 1);

      final encoded = jsonDecode(history.encode()) as Map<String, dynamic>;
      encoded['v'] = 2;
      expect(QuizHistory.decode(jsonEncode(encoded)).isEmpty, isTrue);

      Map<String, dynamic> recordJson(Map<String, Object?> patch) => {
        'v': 1,
        'records': [
          {
            'finishedAt': '2026-12-19T10:00:00.000',
            'difficulty': 'easy',
            'questionCount': 10,
            'correctCount': 5,
            'score': 50,
            'maxScore': 100,
            ...patch,
          },
        ],
      };
      // صفر صواب بنقاط، وصواب كامل دون الحد الأقصى، وحد أقصى صفر:
      // تركيبات لا تنتجها جلسة حقيقية فلا تسمّم أفضل نتيجة.
      for (final patch in [
        {'correctCount': 0, 'score': 50},
        {'correctCount': 10, 'score': 50},
        {'score': 0, 'maxScore': 0},
      ]) {
        expect(
          QuizHistory.decode(jsonEncode(recordJson(patch))).isEmpty,
          isTrue,
          reason: '$patch',
        );
      }
      expect(QuizHistory.decode(jsonEncode(recordJson({}))).totalSessions, 1);
    });
  });

  group('kids: existing parent lock cannot be replaced unverified', () {
    late QuranData quran;
    late AdhkarData adhkar;
    setUpAll(() async {
      quran = await QuranData.load();
      adhkar = await AdhkarData.load();
    });

    testWidgets('lock without profile: setup demands the current PIN first', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // إنقاذ جزئي: الملف تلف وبقي قفل الوالدين وحده.
      final store = MemoryKidsStore(
        KidsState(lock: ParentLock()..setPin('2468')),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: KidsPage(
            store: store,
            dataLoader: () async => quran,
            adhkarLoader: () async => adhkar,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('إعداد ولي الأمر'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('kids-setup-consent')));
      await tester.enterText(
        find.widgetWithText(TextField, 'رقم سري لولي الأمر (٤–٨ أرقام)'),
        '1357',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'أعد الرقم السري'),
        '1357',
      );
      await tester.tap(find.text('ابدأ وضع الأطفال'));
      await tester.pumpAndSettle();

      // يُطلب الرقم الحالي قبل أي استبدال؛ الإلغاء يبقي كل شيء كما هو.
      expect(find.text('الرقم السري لولي الأمر'), findsWidgets);
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      var saved = await store.load();
      expect(saved.profile, isNull);
      expect(saved.lock.verify('2468'), isTrue);
      expect(saved.lock.verify('1357'), isFalse);

      // بالرقم الحالي يكتمل الإعداد ويصبح الرقم الجديد هو القفل.
      await tester.tap(find.text('ابدأ وضع الأطفال'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'الرقم السري لولي الأمر'),
        '2468',
      );
      await tester.tap(find.text('تأكيد'));
      await tester.pumpAndSettle();
      saved = await store.load();
      expect(saved.profile, isNotNull);
      expect(saved.lock.verify('1357'), isTrue);
      expect(saved.lock.verify('2468'), isFalse);
    });
  });
}
