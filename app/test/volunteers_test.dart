import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/volunteers.dart';
import 'package:muaalem_app/volunteers_page.dart';

final now = DateTime.utc(2026, 12, 19, 10);

SheikhProfile fullyVerified({
  String id = 'sheikh-1',
  String name = 'شيخ موثق',
}) => SheikhProfile(
  id: id,
  displayName: name,
  checks: VerificationCheck.values.toSet(),
);

SheikhProfile identityOnly({String id = 'sheikh-2'}) => SheikhProfile(
  id: id,
  displayName: 'معلم مساعد',
  checks: {VerificationCheck.identity},
);

VolunteersState stateWith(SheikhProfile sheikh) =>
    VolunteersState(sheikhs: [sheikh]);

LiveSession schedule(
  VolunteersState state, {
  String sheikhId = 'sheikh-1',
  DateTime? startsAt,
  int duration = 45,
  int capacity = 2,
  SessionAudience audience = SessionAudience.adults,
  bool recording = false,
}) => state.scheduleSession(
  sheikhId: sheikhId,
  title: 'حلقة تسميع',
  startsAt: startsAt ?? now.add(const Duration(hours: 2)),
  durationMinutes: duration,
  capacity: capacity,
  audience: audience,
  recordingRequested: recording,
  now: now,
);

Booking book(
  VolunteersState state,
  LiveSession session,
  String participant, {
  bool minor = false,
  int? age,
  String? guardian,
  bool guardianPresent = false,
  bool consent = false,
  bool consentByGuardian = false,
}) => state.bookSeat(
  sessionId: session.id,
  participantId: participant,
  displayName: participant,
  declaredMinor: minor,
  ageYears: age ?? (minor ? null : 30),
  guardianName: guardian,
  guardianAgeYears: guardianPresent ? 40 : null,
  guardianPresent: guardianPresent,
  guardianConsentsToAttend: guardianPresent,
  recordingConsent: consent,
  recordingConsentByGuardian: consentByGuardian,
  now: now,
);

void expectError(void Function() fn, VolunteersError error) {
  expect(
    fn,
    throwsA(isA<VolunteersException>().having((e) => e.error, 'error', error)),
  );
}

/// Random scripted byte-by-byte to force id collisions.
class _ScriptedRandom implements Random {
  _ScriptedRandom(this.values);
  final List<int> values;
  int _index = 0;
  @override
  int nextInt(int max) => values[_index++ % values.length] % max;
  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0;
}

class _FlakyStore implements VolunteersStore {
  _FlakyStore(this.inner, {this.failLoads = 0, this.failSaves = false});
  final MemoryVolunteersStore inner;
  int failLoads;
  final bool failSaves;
  @override
  Future<VolunteersState> load() async {
    if (failLoads > 0) {
      failLoads--;
      throw StateError('load failed');
    }
    return inner.load();
  }

  @override
  Future<void> save(VolunteersState state) async {
    if (failSaves) throw StateError('save failed');
    return inner.save(state);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('honest badges', () {
    test('badge names only what is proven', () {
      final none = SheikhProfile(id: 'a', displayName: 'أ');
      expect(none.badgeLabel, 'غير موثق بعد');
      expect(none.isFullyVerified, isFalse);

      final identity = identityOnly();
      expect(identity.badgeLabel, contains('لا إجازة موثقة'));
      expect(identity.badgeDetail, contains('لم يثبت بعد'));

      final ijazaOnly = SheikhProfile(
        id: 'b',
        displayName: 'ب',
        checks: {VerificationCheck.identity, VerificationCheck.ijaza},
      );
      expect(ijazaOnly.badgeLabel, contains('بلا اختبار حي'));
      expect(ijazaOnly.isFullyVerified, isFalse);

      final full = fullyVerified();
      expect(full.badgeLabel, 'شيخ موثق بالكامل');
      expect(full.isFullyVerified, isTrue);

      final revokedState = stateWith(full);
      revokedState.revokeSheikh(full.id, reason: 'تحقيق');
      expect(full.badgeLabel, 'اعتماد مسحوب');
      expect(full.isFullyVerified, isFalse);
    });

    test('missing one check is not fully verified', () {
      final almost = SheikhProfile(
        id: 'c',
        displayName: 'ج',
        checks: VerificationCheck.values.toSet()
          ..remove(VerificationCheck.probationCompleted),
      );
      expect(almost.isFullyVerified, isFalse);
      expect(almost.capacityCap, SheikhProfile.probationCapacityCap);
    });

    test('adding a sheikh locally grants no verification', () {
      final state = VolunteersState();
      final sheikh = state.addSheikh(displayName: 'متطوع جديد');
      expect(sheikh.checks, isEmpty);
      expect(sheikh.canSchedule, isFalse);
    });
  });

  group('scheduling', () {
    test('unverified and revoked sheikhs cannot schedule', () {
      final unverified = stateWith(SheikhProfile(id: 's', displayName: 'س'));
      expectError(
        () => schedule(unverified, sheikhId: 's'),
        VolunteersError.sheikhUnverified,
      );

      final state = stateWith(fullyVerified());
      state.revokeSheikh('sheikh-1', reason: 'تزوير مثبت');
      expectError(() => schedule(state), VolunteersError.sheikhRevoked);
    });

    test('minors/women audiences need full verification', () {
      final state = stateWith(identityOnly());
      expectError(
        () => schedule(
          state,
          sheikhId: 'sheikh-2',
          capacity: 5,
          audience: SessionAudience.minors,
        ),
        VolunteersError.audienceRequiresFullVerification,
      );
      expectError(
        () => schedule(
          state,
          sheikhId: 'sheikh-2',
          capacity: 5,
          audience: SessionAudience.women,
        ),
        VolunteersError.audienceRequiresFullVerification,
      );
    });

    test('probation capacity is capped', () {
      final state = stateWith(identityOnly());
      expectError(
        () => schedule(state, sheikhId: 'sheikh-2', capacity: 6),
        VolunteersError.capacityTooLargeForProbation,
      );
      final ok = schedule(state, sheikhId: 'sheikh-2', capacity: 5);
      expect(ok.capacity, 5);
    });

    test('past, bad duration and bad capacity rejected', () {
      final state = stateWith(fullyVerified());
      expectError(
        () => schedule(state, startsAt: now),
        VolunteersError.sessionInPast,
      );
      expectError(
        () => schedule(state, duration: 5),
        VolunteersError.invalidDuration,
      );
      expectError(
        () => schedule(state, duration: 500),
        VolunteersError.invalidDuration,
      );
      expectError(
        () => schedule(state, capacity: 0),
        VolunteersError.invalidInput,
      );
    });

    test('same-sheikh overlap conflicts, adjacent and other sheikh ok', () {
      final state = VolunteersState(
        sheikhs: [
          fullyVerified(),
          fullyVerified(id: 'sheikh-9'),
        ],
      );
      final first = schedule(state); // 12:00–12:45
      expectError(
        () => schedule(
          state,
          startsAt: now.add(const Duration(hours: 2, minutes: 30)),
        ),
        VolunteersError.sheikhTimeConflict,
      );
      // Adjacent [start,end): begins exactly when first ends.
      final adjacent = schedule(state, startsAt: first.endsAt);
      expect(adjacent.startsAt, first.endsAt);
      // Another sheikh at the same time is fine.
      schedule(state, sheikhId: 'sheikh-9');
      expect(state.sessions, hasLength(3));
    });

    test('cancel frees the slot and cancels active bookings', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state);
      book(state, session, 'p1');
      book(state, session, 'p2');
      book(state, session, 'p3'); // waitlisted

      expectError(
        () => state.cancelSession(
          session.id,
          actorRole: ActorRole.participant,
          actorId: 'p1',
          now: now,
        ),
        VolunteersError.notModerator,
      );
      final affected = state.cancelSession(
        session.id,
        actorRole: ActorRole.hostSheikh,
        actorId: 'sheikh-1',
        now: now,
      );
      expect(affected, 3);
      expect(session.phaseAt(now), RoomPhase.cancelled);
      expect(state.confirmedCount(session.id), 0);
      // Slot is free again after cancellation.
      schedule(state);
      expectError(
        () => book(state, session, 'p4'),
        VolunteersError.sessionCancelled,
      );
    });
  });

  group('waiting room phases', () {
    test('phase computed from time at every boundary', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state); // starts 12:00, ends 12:45
      expect(session.phaseAt(now), RoomPhase.upcoming);
      expect(
        session.phaseAt(session.startsAt.subtract(const Duration(minutes: 16))),
        RoomPhase.upcoming,
      );
      expect(
        session.phaseAt(session.startsAt.subtract(const Duration(minutes: 15))),
        RoomPhase.open,
      );
      expect(session.phaseAt(session.startsAt), RoomPhase.live);
      expect(
        session.phaseAt(session.endsAt.subtract(const Duration(seconds: 1))),
        RoomPhase.live,
      );
      expect(session.phaseAt(session.endsAt), RoomPhase.ended);
    });
  });

  group('booking and waitlist', () {
    test('capacity enforced, FIFO waitlist, promotion on cancel', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 2);
      final a = book(state, session, 'a');
      book(state, session, 'b');
      final c = book(state, session, 'c');
      final d = book(state, session, 'd');
      expect(c.status, BookingStatus.waitlisted);
      expect(state.waitlistPosition(c.id), 1);
      expect(state.waitlistPosition(d.id), 2);
      expect(state.confirmedCount(session.id), 2);

      final promoted = state.cancelBooking(a.id, now: now);
      expect(promoted?.id, c.id);
      expect(c.status, BookingStatus.confirmed);
      expect(state.waitlistPosition(d.id), 1);
    });

    test('duplicate active booking rejected; rebook after cancel ok', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state);
      final first = book(state, session, 'a');
      expectError(
        () => book(state, session, 'a'),
        VolunteersError.duplicateBooking,
      );
      state.cancelBooking(first.id, now: now);
      expect(book(state, session, 'a').status, BookingStatus.confirmed);
    });

    test('waitlist is capped and ended sessions refuse booking', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 1);
      book(state, session, 'a');
      book(state, session, 'b');
      book(state, session, 'c');
      expectError(
        () => book(state, session, 'd'),
        VolunteersError.waitlistFull,
      );

      expectError(
        () => state.bookSeat(
          sessionId: session.id,
          participantId: 'late',
          displayName: 'late',
          now: session.endsAt,
        ),
        VolunteersError.sessionEnded,
      );
    });

    test('host sheikh cannot book a participant seat in his session', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state);
      expectError(
        () => book(state, session, 'sheikh-1'),
        VolunteersError.invalidInput,
      );
    });

    test('canJoin only in open/live with confirmed seat', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 1);
      final a = book(state, session, 'a');
      final b = book(state, session, 'b'); // waitlisted
      expect(state.canJoin(a.id, now: now), isFalse); // upcoming
      final openAt = session.startsAt.subtract(const Duration(minutes: 10));
      expect(state.canJoin(a.id, now: openAt), isTrue);
      expect(state.canJoin(b.id, now: openAt), isFalse); // waitlisted
      expect(state.canJoin(a.id, now: session.startsAt), isTrue);
      expect(state.canJoin(a.id, now: session.endsAt), isFalse);
    });
  });

  group('minor protection', () {
    LiveSession minorsSession(VolunteersState state) =>
        schedule(state, capacity: 10, audience: SessionAudience.minors);

    test('minor needs guardian present, named and consenting', () {
      final state = stateWith(fullyVerified());
      final session = minorsSession(state);
      expectError(
        () => book(state, session, 'kid', minor: true),
        VolunteersError.guardianRequired,
      );
      expectError(
        () => book(
          state,
          session,
          'kid',
          minor: true,
          guardian: 'أم نور',
          guardianPresent: false,
        ),
        VolunteersError.guardianRequired,
      );
      final ok = book(
        state,
        session,
        'kid',
        minor: true,
        guardian: 'أم نور',
        guardianPresent: true,
      );
      expect(ok.isMinor, isTrue);
      expect(ok.guardianName, 'أم نور');
    });

    test('known age under 18 is a minor even if not declared', () {
      final state = stateWith(fullyVerified());
      final adults = schedule(state);
      expectError(
        () => book(state, adults, 'kid', age: 12),
        VolunteersError.audienceDoesNotAllowMinor,
      );
      final minors = schedule(
        state,
        capacity: 10,
        audience: SessionAudience.minors,
        startsAt: now.add(const Duration(hours: 4)),
      );
      final ok = book(
        state,
        minors,
        'kid',
        age: 12,
        guardian: 'أبو نور',
        guardianPresent: true,
      );
      expect(ok.isMinor, isTrue);
    });

    test('minor refused in adults/women sessions and private sessions', () {
      final state = stateWith(fullyVerified());
      final adults = schedule(state);
      expectError(
        () => book(
          state,
          adults,
          'kid',
          minor: true,
          guardian: 'أم',
          guardianPresent: true,
        ),
        VolunteersError.audienceDoesNotAllowMinor,
      );
      // Private session with a minors audience cannot even be created.
      expectError(
        () => state.scheduleSession(
          sheikhId: 'sheikh-1',
          title: 'خاصة',
          startsAt: now.add(const Duration(days: 1)),
          durationMinutes: 30,
          capacity: 1,
          audience: SessionAudience.minors,
          isPrivate: true,
          now: now,
        ),
        VolunteersError.privateSessionWithMinor,
      );
    });

    test('guardian must be an adult when age is known', () {
      final state = stateWith(fullyVerified());
      final session = minorsSession(state);
      expectError(
        () => state.bookSeat(
          sessionId: session.id,
          participantId: 'kid',
          displayName: 'kid',
          declaredMinor: true,
          guardianName: 'أخ أكبر',
          guardianAgeYears: 16,
          guardianPresent: true,
          guardianConsentsToAttend: true,
          now: now,
        ),
        VolunteersError.guardianMustBeAdult,
      );
    });

    test('revocation after booking blocks minor join and promotion', () {
      final state = stateWith(fullyVerified());
      final session = schedule(
        state,
        capacity: 1,
        audience: SessionAudience.minors,
      );
      final a = book(
        state,
        session,
        'kid-a',
        minor: true,
        guardian: 'أم أ',
        guardianPresent: true,
      );
      final b = book(
        state,
        session,
        'kid-b',
        minor: true,
        guardian: 'أم ب',
        guardianPresent: true,
      );
      expect(b.status, BookingStatus.waitlisted);
      state.revokeSheikh('sheikh-1', reason: 'تحقيق جارٍ');
      expect(state.canJoin(a.id, now: session.startsAt), isFalse);
      final promoted = state.cancelBooking(a.id, now: now);
      expect(promoted, isNull);
      expect(b.status, BookingStatus.waitlisted);
      expectError(
        () => book(
          state,
          session,
          'kid-c',
          minor: true,
          guardian: 'أم ج',
          guardianPresent: true,
        ),
        VolunteersError.sheikhRevoked,
      );
    });
  });

  group('recording consent', () {
    test('recording needs request, live phase and every consent', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 3, recording: true);
      final a = book(state, session, 'a', consent: true);
      final b = book(state, session, 'b'); // silent = no consent
      expect(state.canRecord(session.id, now: session.startsAt), isFalse);
      expect(state.missingRecordingConsents(session.id), [b]);

      state.setRecordingConsent(b.id, consent: true);
      // Still not live yet.
      expect(state.canRecord(session.id, now: now), isFalse);
      expect(state.canRecord(session.id, now: session.startsAt), isTrue);

      // Withdrawal stops eligibility immediately.
      state.setRecordingConsent(a.id, consent: false);
      expect(state.canRecord(session.id, now: session.startsAt), isFalse);
    });

    test('no recording request means never eligible', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 1);
      book(state, session, 'a', consent: true);
      expect(state.canRecord(session.id, now: session.startsAt), isFalse);
    });

    test('minor recording consent only from guardian', () {
      final state = stateWith(fullyVerified());
      final session = schedule(
        state,
        capacity: 5,
        audience: SessionAudience.minors,
        recording: true,
      );
      expectError(
        () => book(
          state,
          session,
          'kid',
          minor: true,
          guardian: 'أم',
          guardianPresent: true,
          consent: true,
          consentByGuardian: false,
        ),
        VolunteersError.recordingConsentByGuardianOnly,
      );
      final kid = book(
        state,
        session,
        'kid',
        minor: true,
        guardian: 'أم',
        guardianPresent: true,
      );
      expectError(
        () => state.setRecordingConsent(kid.id, consent: true),
        VolunteersError.recordingConsentByGuardianOnly,
      );
      state.setRecordingConsent(kid.id, consent: true, byGuardian: true);
      expect(kid.recordingConsent, isTrue);
      // Withdrawal needs no guardian flag.
      state.setRecordingConsent(kid.id, consent: false);
      expect(kid.recordingConsent, isFalse);
    });
  });

  group('moderation', () {
    test('only host or moderator; host cannot be moderated', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state);
      book(state, session, 'a');
      expectError(
        () => state.moderate(
          sessionId: session.id,
          participantId: 'a',
          action: ModerationAction.mute,
          actorRole: ActorRole.participant,
          actorId: 'b',
          reason: 'إزعاج',
          now: now,
        ),
        VolunteersError.notModerator,
      );
      expectError(
        () => state.moderate(
          sessionId: session.id,
          participantId: 'sheikh-1',
          action: ModerationAction.kick,
          actorRole: ActorRole.moderator,
          actorId: 'mod',
          reason: 'سبب',
          now: now,
        ),
        VolunteersError.cannotModerateHost,
      );
    });

    test('mute/unmute with reason logged', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state);
      final a = book(state, session, 'a');
      state.moderate(
        sessionId: session.id,
        participantId: 'a',
        action: ModerationAction.mute,
        actorRole: ActorRole.hostSheikh,
        actorId: 'sheikh-1',
        reason: 'ضوضاء متكررة',
        now: now,
      );
      expect(a.muted, isTrue);
      expect(state.moderationLog.single.reason, 'ضوضاء متكررة');
      state.moderate(
        sessionId: session.id,
        participantId: 'a',
        action: ModerationAction.unmute,
        actorRole: ActorRole.moderator,
        actorId: 'mod',
        reason: 'انتهى الإزعاج',
        now: now,
      );
      expect(a.muted, isFalse);
      expect(state.moderationLog, hasLength(2));
    });

    test('kick frees seat, promotes waitlist, blocks rebooking', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 1);
      final a = book(state, session, 'a');
      final b = book(state, session, 'b');
      final promoted = state.moderate(
        sessionId: session.id,
        participantId: 'a',
        action: ModerationAction.kick,
        actorRole: ActorRole.hostSheikh,
        actorId: 'sheikh-1',
        reason: 'إساءة لفظية',
        now: now,
      );
      expect(a.status, BookingStatus.kicked);
      expect(promoted?.id, b.id);
      expectError(
        () => book(state, session, 'a'),
        VolunteersError.kickedFromSession,
      );
    });

    test('host ban is scoped to his sessions; moderator ban is local-wide', () {
      final state = VolunteersState(
        sheikhs: [
          fullyVerified(),
          fullyVerified(id: 'sheikh-9'),
        ],
      );
      final mine = schedule(state);
      final other = schedule(state, sheikhId: 'sheikh-9');
      book(state, mine, 'bad');
      state.moderate(
        sessionId: mine.id,
        participantId: 'bad',
        action: ModerationAction.ban,
        actorRole: ActorRole.hostSheikh,
        actorId: 'sheikh-1',
        reason: 'تحرش',
        now: now,
      );
      expect(state.isBanned('bad', 'sheikh-1'), isTrue);
      expect(state.isBanned('bad', 'sheikh-9'), isFalse);
      // Can still book the other sheikh, not mine (later session).
      book(state, other, 'bad');
      final mineLater = schedule(
        state,
        startsAt: now.add(const Duration(days: 1)),
      );
      expectError(
        () => book(state, mineLater, 'bad'),
        VolunteersError.participantBanned,
      );

      // Moderator ban applies everywhere locally.
      book(state, mineLater, 'worse');
      state.moderate(
        sessionId: mineLater.id,
        participantId: 'worse',
        action: ModerationAction.ban,
        actorRole: ActorRole.moderator,
        actorId: 'mod',
        reason: 'انتحال',
        now: now,
      );
      expect(state.isBanned('worse', 'sheikh-9'), isTrue);
      expect(state.liftBan('worse'), isTrue);
      expect(state.isBanned('worse', 'sheikh-9'), isFalse);
    });
  });

  group('abuse reports', () {
    test('strict review state machine with note to close', () {
      final state = stateWith(fullyVerified());
      final report = state.fileReport(
        reporterId: 'p1',
        reportedId: 'p2',
        category: ReportCategory.childSafety,
        details: 'حاول التواصل خاصًا مع قاصر',
        now: now,
      );
      expect(report.status, ReportStatus.newReport);
      expect(state.openReports, [report]);

      // Cannot jump straight to closed.
      expectError(
        () => state.reviewReport(
          report.id,
          to: ReportStatus.actionTaken,
          note: 'حُظر',
          now: now,
        ),
        VolunteersError.invalidReportTransition,
      );
      state.reviewReport(report.id, to: ReportStatus.underReview, now: now);
      expectError(
        () =>
            state.reviewReport(report.id, to: ReportStatus.dismissed, now: now),
        VolunteersError.reportNoteRequired,
      );
      state.reviewReport(
        report.id,
        to: ReportStatus.actionTaken,
        note: 'حظر محلي وتوثيق',
        now: now,
      );
      expect(report.status, ReportStatus.actionTaken);
      expect(state.openReports, isEmpty);
      // Terminal reports do not reopen.
      expectError(
        () => state.reviewReport(
          report.id,
          to: ReportStatus.underReview,
          now: now,
        ),
        VolunteersError.invalidReportTransition,
      );
    });

    test('self-report and thin details rejected', () {
      final state = VolunteersState();
      expectError(
        () => state.fileReport(
          reporterId: 'p1',
          reportedId: 'p1',
          category: ReportCategory.other,
          details: 'تفاصيل كافية هنا',
          now: now,
        ),
        VolunteersError.cannotReportSelf,
      );
      expectError(
        () => state.fileReport(
          reporterId: 'p1',
          reportedId: 'p2',
          category: ReportCategory.other,
          details: 'قصير',
          now: now,
        ),
        VolunteersError.invalidInput,
      );
    });
  });

  group('persistence', () {
    test('JSON round-trip preserves everything', () async {
      final state = stateWith(fullyVerified());
      final session = schedule(
        state,
        capacity: 5,
        audience: SessionAudience.minors,
        recording: true,
      );
      book(
        state,
        session,
        'kid',
        minor: true,
        guardian: 'أم نور',
        guardianPresent: true,
        consent: true,
        consentByGuardian: true,
      );
      state.fileReport(
        sessionId: session.id,
        reporterId: 'local:me',
        reportedId: 'someone',
        category: ReportCategory.harassment,
        details: 'إساءة لفظية متكررة في الحلقة',
        now: now,
      );
      final store = MemoryVolunteersStore();
      await store.save(state);
      final loaded = await store.load();
      expect(loaded.sheikhs.single.isFullyVerified, isTrue);
      expect(loaded.sessions.single.id, session.id);
      expect(loaded.bookings.single.guardianName, 'أم نور');
      expect(loaded.bookings.single.recordingConsent, isTrue);
      expect(loaded.reports.single.status, ReportStatus.newReport);
      expect(loaded.nextSeq, state.nextSeq);
    });

    test('corrupt or tampered JSON is refused, not trusted', () {
      expect(VolunteersState.decode('not json').sessions, isEmpty);
      expect(VolunteersState.decode(null).sheikhs, isEmpty);

      final state = stateWith(fullyVerified());
      final session = schedule(
        state,
        capacity: 5,
        audience: SessionAudience.minors,
      );
      book(
        state,
        session,
        'kid',
        minor: true,
        guardian: 'أم نور',
        guardianPresent: true,
      );

      // Tamper 1: strip the guardian from a minor booking.
      final tampered1 = jsonDecode(state.encode()) as Map<String, dynamic>;
      ((tampered1['bookings'] as List).single
              as Map<String, dynamic>)['guardianPresent'] =
          false;
      expect(VolunteersState.decode(jsonEncode(tampered1)).bookings, isEmpty);

      // Tamper 2: shrink capacity below confirmed count.
      final tampered2 = jsonDecode(state.encode()) as Map<String, dynamic>;
      // capacity 5 -> keep valid range but add fake confirmed bookings.
      final bookings = tampered2['bookings'] as List;
      for (var i = 0; i < 5; i++) {
        final copy = Map<String, dynamic>.from(bookings.first as Map);
        copy['id'] = 'fake-$i';
        copy['participantId'] = 'fake-$i';
        copy['isMinor'] = false;
        copy['guardianName'] = null;
        copy['guardianPresent'] = false;
        copy['seq'] = 100 + i;
        bookings.add(copy);
      }
      tampered2['nextSeq'] = 200;
      expect(VolunteersState.decode(jsonEncode(tampered2)).sessions, isEmpty);

      // Tamper 2b: resurrect an active booking in a cancelled session.
      final cancelled = stateWith(fullyVerified());
      final cancelledSession = schedule(cancelled);
      book(cancelled, cancelledSession, 'p1');
      cancelled.cancelSession(
        cancelledSession.id,
        actorRole: ActorRole.hostSheikh,
        actorId: 'sheikh-1',
        now: now,
      );
      final tampered2b = jsonDecode(cancelled.encode()) as Map<String, dynamic>;
      ((tampered2b['bookings'] as List).single
              as Map<String, dynamic>)['status'] =
          'confirmed';
      expect(VolunteersState.decode(jsonEncode(tampered2b)).sessions, isEmpty);

      // Tamper 3: unknown verification check name.
      final tampered3 = jsonDecode(state.encode()) as Map<String, dynamic>;
      ((tampered3['sheikhs'] as List).single
          as Map<String, dynamic>)['checks'] = [
        'identity',
        'superSheikh',
      ];
      expect(VolunteersState.decode(jsonEncode(tampered3)).sheikhs, isEmpty);
    });
  });

  group('specialist review: caps, encapsulation, decode invariants', () {
    test('verification checks and state lists cannot be mutated outside', () {
      final source = {VerificationCheck.identity};
      final sheikh = SheikhProfile(
        id: 'x',
        displayName: 'متطوع',
        checks: source,
      );
      source.addAll(VerificationCheck.values);
      expect(sheikh.isFullyVerified, isFalse);
      expect(
        () => sheikh.checks.add(VerificationCheck.ijaza),
        throwsUnsupportedError,
      );
      final state = stateWith(sheikh);
      expect(() => state.sheikhs.add(fullyVerified()), throwsUnsupportedError);
      expect(() => state.bookings.clear(), throwsUnsupportedError);
    });

    test('sheikh cap refuses growth instead of wiping state on reload', () {
      final state = VolunteersState(
        sheikhs: [
          for (var i = 0; i < VolunteersState.maxSheikhs; i++)
            SheikhProfile(id: 's$i', displayName: 'شيخ $i'),
        ],
      );
      expectError(
        () => state.addSheikh(displayName: 'زائد'),
        VolunteersError.localStorageFull,
      );
      // What is saved still decodes fully; nothing silently vanishes.
      expect(
        VolunteersState.decode(state.encode()).sheikhs,
        hasLength(VolunteersState.maxSheikhs),
      );
    });

    test('id collision is regenerated, not duplicated', () {
      final state = VolunteersState();
      // First sheikh consumes 12 zeros; second attempt repeats zeros
      // (collision) then ones.
      final random = _ScriptedRandom([
        ...List.filled(24, 0),
        ...List.filled(12, 1),
      ]);
      final a = state.addSheikh(displayName: 'أ', random: random);
      final b = state.addSheikh(displayName: 'ب', random: random);
      expect(a.id, isNot(b.id));
      expect(VolunteersState.decode(state.encode()).sheikhs, hasLength(2));
    });

    test('canRecord requires join-eligible participants, not just consent', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 2, recording: true);
      book(state, session, 'a', consent: true);
      expect(state.canRecord(session.id, now: session.startsAt), isTrue);
      state.revokeSheikh('sheikh-1', reason: 'تحقيق جارٍ');
      expect(state.canRecord(session.id, now: session.startsAt), isFalse);
    });

    test('consent grant needs active booking and recording request', () {
      final state = stateWith(fullyVerified());
      final plain = schedule(state, capacity: 2);
      final a = book(state, plain, 'a');
      expectError(
        () => state.setRecordingConsent(a.id, consent: true),
        VolunteersError.invalidInput,
      );
      final recorded = schedule(
        state,
        startsAt: now.add(const Duration(hours: 5)),
        capacity: 2,
        recording: true,
      );
      final b = book(state, recorded, 'b', consent: true);
      state.cancelBooking(b.id, now: now);
      expectError(
        () => state.setRecordingConsent(b.id, consent: true),
        VolunteersError.invalidInput,
      );
      // Withdrawal is always allowed, even after cancellation.
      state.setRecordingConsent(b.id, consent: false);
      expect(b.recordingConsent, isFalse);
    });

    test('decode rejects host/banned active bookings and unknown refs', () {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 3);
      book(state, session, 'a');
      Map<String, dynamic> tampered() =>
          jsonDecode(state.encode()) as Map<String, dynamic>;

      final host = tampered();
      ((host['bookings'] as List).single
              as Map<String, dynamic>)['participantId'] =
          'sheikh-1';
      expect(VolunteersState.decode(jsonEncode(host)).sessions, isEmpty);

      final banned = tampered();
      (banned['bans'] as List).add({
        'participantId': 'a',
        'sheikhId': 'sheikh-1',
        'reason': 'إساءة',
        'createdAt': now.toIso8601String(),
        'active': true,
      });
      expect(VolunteersState.decode(jsonEncode(banned)).sessions, isEmpty);

      final waitlist = tampered();
      final bookings = waitlist['bookings'] as List;
      for (var i = 0; i < 7; i++) {
        final copy = Map<String, dynamic>.from(bookings.first as Map);
        copy['id'] = 'w$i';
        copy['participantId'] = 'w$i';
        copy['status'] = 'waitlisted';
        copy['seq'] = 100 + i;
        bookings.add(copy);
      }
      waitlist['nextSeq'] = 200;
      expect(VolunteersState.decode(jsonEncode(waitlist)).sessions, isEmpty);

      final report = tampered();
      (report['reports'] as List).add({
        'id': 'r1',
        'sessionId': 'no-such-session',
        'reporterId': 'a',
        'reportedId': 'b',
        'category': 'harassment',
        'details': 'تفاصيل كافية للبلاغ هنا',
        'createdAt': now.toIso8601String(),
        'status': 'newReport',
        'reviewerNote': null,
        'reviewedAt': null,
      });
      expect(VolunteersState.decode(jsonEncode(report)).sessions, isEmpty);

      // Closed report without a review note is not a valid record.
      final closed = tampered();
      (closed['reports'] as List).add({
        'id': 'r2',
        'sessionId': null,
        'reporterId': 'a',
        'reportedId': 'b',
        'category': 'other',
        'details': 'تفاصيل كافية للبلاغ هنا',
        'createdAt': now.toIso8601String(),
        'status': 'dismissed',
        'reviewerNote': null,
        'reviewedAt': null,
      });
      expect(VolunteersState.decode(jsonEncode(closed)).sessions, isEmpty);
    });
  });

  group('widget', () {
    Future<MemoryVolunteersStore> pumpPage(
      WidgetTester tester,
      VolunteersState state,
    ) async {
      final store = MemoryVolunteersStore(state);
      await tester.pumpWidget(
        MaterialApp(
          home: VolunteersPage(store: store, now: () => now),
        ),
      );
      await tester.pumpAndSettle();
      return store;
    }

    Future<void> reveal(WidgetTester tester, Finder finder) async {
      await tester.scrollUntilVisible(
        finder,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('honest no-streaming banner and badge detail shown', (
      tester,
    ) async {
      await pumpPage(
        tester,
        VolunteersState(sheikhs: [identityOnly(), fullyVerified()]),
      );
      expect(find.textContaining('لا بث صوت أو فيديو بعد'), findsOneWidget);
      // الجلسات أولًا؛ شارات الاعتماد في قسم الشيوخ أسفل الجدولة.
      await reveal(tester, find.text('شيخ موثق بالكامل'));
      expect(find.textContaining('لا إجازة موثقة'), findsWidgets);
      expect(find.text('شيخ موثق بالكامل'), findsOneWidget);
    });

    testWidgets('schedule a session through the UI', (tester) async {
      final store = await pumpPage(
        tester,
        VolunteersState(sheikhs: [fullyVerified()]),
      );
      // الجلسات أولًا، فنموذج الجدولة أسفلها.
      await reveal(tester, find.widgetWithText(TextField, 'عنوان الجلسة'));
      await tester.enterText(
        find.widgetWithText(TextField, 'عنوان الجلسة'),
        'حلقة الفجر',
      );
      await reveal(tester, find.byKey(const Key('schedule-submit')));
      await tester.tap(find.byKey(const Key('schedule-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('جُدولت «حلقة الفجر»'), findsWidgets);
      // الجلسة الجديدة في قسم الجلسات أعلى النموذج.
      await tester.scrollUntilVisible(
        find.text('حلقة الفجر'),
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('حلقة الفجر'), findsOneWidget);
      expect(find.text('قادمة'), findsOneWidget);
      final saved = await store.load();
      expect(saved.sessions.single.title, 'حلقة الفجر');
    });

    testWidgets('unverified sheikh cannot schedule from UI', (tester) async {
      await pumpPage(
        tester,
        VolunteersState(
          sheikhs: [SheikhProfile(id: 's', displayName: 'متطوع')],
        ),
      );
      await reveal(
        tester,
        find.textContaining('لا شيخ مؤهل للجدولة بعد').first,
      );
      expect(find.textContaining('لا شيخ مؤهل للجدولة بعد'), findsWidgets);
      await tester.enterText(
        find.widgetWithText(TextField, 'عنوان الجلسة'),
        'حلقة',
      );
      await reveal(tester, find.byKey(const Key('schedule-submit')));
      await tester.tap(find.byKey(const Key('schedule-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('لا شيخ مؤهل للجدولة بعد'), findsWidgets);
    });

    testWidgets('minor booking blocked without guardian, then succeeds', (
      tester,
    ) async {
      final state = stateWith(fullyVerified());
      final session = schedule(
        state,
        capacity: 5,
        audience: SessionAudience.minors,
      );
      await pumpPage(tester, state);
      await reveal(tester, find.byKey(Key('open-session-${session.id}')));
      await tester.tap(find.byKey(Key('open-session-${session.id}')));
      await tester.pumpAndSettle();

      // Join button honestly disabled: no streaming server yet.
      final join = tester.widget<FilledButton>(
        find.byKey(const Key('join-live-disabled')),
      );
      expect(join.onPressed, isNull);
      expect(find.textContaining('ينتظر خادم WebRTC'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('book-name')), 'نور');
      await reveal(tester, find.text('المشارك قاصر'));
      await tester.tap(find.text('المشارك قاصر'));
      await tester.pumpAndSettle();
      await reveal(tester, find.byKey(const Key('book-submit')));
      await tester.tap(find.byKey(const Key('book-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('القاصر يحتاج ولي أمر حاضرًا'), findsWidgets);

      await tester.enterText(find.byKey(const Key('book-guardian')), 'أم نور');
      await tester.enterText(find.byKey(const Key('book-guardian-age')), '40');
      await reveal(tester, find.text('ولي الأمر حاضر وموافق على الحضور'));
      await tester.tap(find.text('ولي الأمر حاضر وموافق على الحضور'));
      await tester.pumpAndSettle();
      await reveal(tester, find.byKey(const Key('book-submit')));
      await tester.tap(find.byKey(const Key('book-submit')));
      await tester.pumpAndSettle();
      await reveal(tester, find.textContaining('قاصر — وليه أم نور'));
      expect(find.textContaining('قاصر — وليه أم نور'), findsOneWidget);
    });

    testWidgets('full session puts next booking on waitlist', (tester) async {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 1);
      book(state, session, 'الأول');
      await pumpPage(tester, state);
      await reveal(tester, find.byKey(Key('open-session-${session.id}')));
      await tester.tap(find.byKey(Key('open-session-${session.id}')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('book-name')), 'الثاني');
      await tester.enterText(find.byKey(const Key('book-age')), '30');
      await reveal(tester, find.byKey(const Key('book-submit')));
      await tester.tap(find.byKey(const Key('book-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('قائمة الانتظار رقم ١'), findsWidgets);
    });
    test('unknown age is not assumed adult; guardian age required', () {
      final state = stateWith(fullyVerified());
      final session = schedule(
        state,
        capacity: 5,
        audience: SessionAudience.minors,
      );
      expectError(
        () => state.bookSeat(
          sessionId: session.id,
          participantId: 'x',
          displayName: 'x',
          now: now,
        ),
        VolunteersError.invalidInput,
      );
      expectError(
        () => state.bookSeat(
          sessionId: session.id,
          participantId: 'kid',
          displayName: 'kid',
          declaredMinor: true,
          guardianName: 'ولي',
          guardianPresent: true,
          guardianConsentsToAttend: true,
          now: now,
        ),
        VolunteersError.guardianMustBeAdult,
      );
    });

    testWidgets('empty states are explicit, no live claim in title', (
      tester,
    ) async {
      await pumpPage(tester, VolunteersState());
      expect(find.text('المتطوعون والجلسات المحلية'), findsOneWidget);
      await reveal(tester, find.textContaining('لا جلسات مجدولة بعد'));
      expect(find.textContaining('لا جلسات مجدولة بعد'), findsOneWidget);
      await reveal(tester, find.textContaining('لا ملفات شخصية للشيوخ بعد'));
      expect(find.textContaining('لا ملفات شخصية للشيوخ بعد'), findsOneWidget);
      await reveal(tester, find.textContaining('لا بلاغات بعد'));
      expect(find.textContaining('لا بلاغات بعد'), findsOneWidget);
    });

    testWidgets('session time phase does not claim a live broadcast', (
      tester,
    ) async {
      final state = VolunteersState(
        sheikhs: [fullyVerified()],
        sessions: [
          LiveSession(
            id: 's-now',
            sheikhId: 'sheikh-1',
            title: 'حلقة الآن',
            startsAt: now.subtract(const Duration(minutes: 10)),
            endsAt: now.add(const Duration(minutes: 35)),
            capacity: 5,
            audience: SessionAudience.adults,
            createdAt: now.subtract(const Duration(days: 1)),
          ),
        ],
      );
      await pumpPage(tester, state);
      await reveal(tester, find.text('وقت الجلسة الآن — بلا بث'));
      expect(find.text('وقت الجلسة الآن — بلا بث'), findsOneWidget);
      expect(find.text('جارية الآن'), findsNothing);
    });

    testWidgets('load failure shows error and retry recovers', (tester) async {
      final store = _FlakyStore(MemoryVolunteersStore(), failLoads: 1);
      await tester.pumpWidget(
        MaterialApp(
          home: VolunteersPage(store: store, now: () => now),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('volunteers-load-error')), findsOneWidget);
      await tester.tap(find.byKey(const Key('volunteers-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('volunteers-load-error')), findsNothing);
      expect(find.textContaining('لا بث صوت أو فيديو بعد'), findsOneWidget);
    });

    testWidgets('save failure is reported, not shown as success', (
      tester,
    ) async {
      final store = _FlakyStore(
        MemoryVolunteersStore(VolunteersState(sheikhs: [fullyVerified()])),
        failSaves: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: VolunteersPage(store: store, now: () => now),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'عنوان الجلسة'),
        'حلقة',
      );
      await reveal(tester, find.byKey(const Key('schedule-submit')));
      await tester.tap(find.byKey(const Key('schedule-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('تعذّر الحفظ على هذا الجهاز'), findsWidgets);
      expect(find.textContaining('جُدولت «حلقة»'), findsNothing);
    });

    testWidgets('cancelled session hides booking form with reason', (
      tester,
    ) async {
      final state = stateWith(fullyVerified());
      final session = schedule(state);
      state.cancelSession(
        session.id,
        actorRole: ActorRole.hostSheikh,
        actorId: 'sheikh-1',
        now: now,
      );
      await pumpPage(tester, state);
      await reveal(tester, find.byKey(Key('open-session-${session.id}')));
      await tester.tap(find.byKey(Key('open-session-${session.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('booking-unavailable')), findsOneWidget);
      expect(find.text('هذه الجلسة ملغاة.'), findsOneWidget);
      expect(find.byKey(const Key('book-submit')), findsNothing);
    });

    testWidgets('Arabic-Indic digits accepted for duration and capacity', (
      tester,
    ) async {
      final store = await pumpPage(
        tester,
        VolunteersState(sheikhs: [fullyVerified()]),
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'عنوان الجلسة'),
        'حلقة',
      );
      await reveal(
        tester,
        find.widgetWithText(TextField, 'المدة بالدقائق (١٠–١٨٠)'),
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'المدة بالدقائق (١٠–١٨٠)'),
        '٤٥',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'السعة القصوى للمقاعد'),
        '٢',
      );
      await reveal(tester, find.byKey(const Key('schedule-submit')));
      await tester.tap(find.byKey(const Key('schedule-submit')));
      await tester.pumpAndSettle();
      final saved = await store.load();
      expect(saved.sessions.single.capacity, 2);
      expect(
        saved.sessions.single.endsAt
            .difference(saved.sessions.single.startsAt)
            .inMinutes,
        45,
      );
    });

    testWidgets('recording consent can be withdrawn from the session page', (
      tester,
    ) async {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 2, recording: true);
      final booking = book(state, session, 'نور', consent: true);
      final store = await pumpPage(tester, state);
      await reveal(tester, find.byKey(Key('open-session-${session.id}')));
      await tester.tap(find.byKey(Key('open-session-${session.id}')));
      await tester.pumpAndSettle();
      await reveal(tester, find.byKey(Key('booking-menu-${booking.id}')));
      await tester.tap(find.byKey(Key('booking-menu-${booking.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('سحب موافقة التسجيل'));
      await tester.pumpAndSettle();
      final saved = await store.load();
      expect(saved.bookings.single.recordingConsent, isFalse);
    });

    testWidgets('extra spaces in a name do not bypass duplicate booking', (
      tester,
    ) async {
      final state = stateWith(fullyVerified());
      final session = schedule(state, capacity: 3);
      final store = await pumpPage(tester, state);
      await reveal(tester, find.byKey(Key('open-session-${session.id}')));
      await tester.tap(find.byKey(Key('open-session-${session.id}')));
      await tester.pumpAndSettle();
      await reveal(tester, find.byKey(const Key('book-name')));
      await tester.enterText(find.byKey(const Key('book-name')), 'أحمد  علي');
      await tester.enterText(find.byKey(const Key('book-age')), '٣٠');
      await reveal(tester, find.byKey(const Key('book-submit')));
      await tester.tap(find.byKey(const Key('book-submit')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('book-name')), 'أحمد علي');
      await tester.tap(find.byKey(const Key('book-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('لديك حجز نشط'), findsWidgets);
      final saved = await store.load();
      expect(saved.bookings, hasLength(1));
    });
  });
}
