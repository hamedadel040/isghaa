// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة متخصص عائلة/حسابات/مزامنة/باك إند (2026-12-20):
// تكرار معاملات رابط الاستعادة لا ينهار قبل فحص الازدواج،
// ومدة جلسة المتطوعين بحدود دقيقة لا اقتطاع دقائق، وتسلسل
// حجز صفر/سالب من JSON معدَّل لا يقفز أول قائمة الانتظار.
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/account_recovery_client.dart';
import 'package:muaalem_app/volunteers.dart';

void main() {
  group('passwordResetLinkFromRouteName', () {
    final base = Uri.parse('https://isghaa.example/auth/reset-password');

    test('تكرار code يبقى ظاهرًا لفحص الازدواج اللاحق', () {
      final link = passwordResetLinkFromRouteName(
        '/auth/reset-password?code=aaaaaaaaaaaaaaaa&code=bbbbbbbbbbbbbbbb',
        base,
      );
      expect(link, isNotNull);
      expect(link!.queryParametersAll['code'], hasLength(2));
    });

    test('رابط عادي بمعامل واحد يمر كما هو', () {
      final link = passwordResetLinkFromRouteName(
        '/auth/reset-password?code=aaaaaaaaaaaaaaaa&type=recovery',
        base,
      );
      expect(link!.queryParametersAll['code'], ['aaaaaaaaaaaaaaaa']);
      expect(link.queryParametersAll['type'], ['recovery']);
    });
  });

  group('LiveSession duration bounds', () {
    LiveSession session(Duration span) => LiveSession(
      id: 's1',
      sheikhId: 'sh1',
      title: 'حلقة',
      startsAt: DateTime.utc(2026, 12, 21, 10),
      endsAt: DateTime.utc(2026, 12, 21, 10).add(span),
      capacity: 2,
      audience: SessionAudience.adults,
      createdAt: DateTime.utc(2026, 12, 20),
    );

    test('180 دقيقة و59 ثانية تتجاوز السقف وتُرفض', () {
      expect(
        () => session(const Duration(minutes: 180, seconds: 59)),
        throwsA(isA<VolunteersException>()),
      );
      expect(session(const Duration(minutes: 180)).capacity, 2);
    });

    test('أقل من 10 دقائق ولو بثانية يُرفض', () {
      expect(
        () => session(const Duration(minutes: 9, seconds: 59)),
        throwsA(isA<VolunteersException>()),
      );
      expect(session(const Duration(minutes: 10)).capacity, 2);
    });
  });

  test('حجز بتسلسل صفر أو سالب يُرفض عند البناء والاستعادة', () {
    Booking booking(int seq) => Booking(
      id: 'b1',
      sessionId: 's1',
      participantId: 'p1',
      displayName: 'مشارك',
      isMinor: false,
      bookedAt: DateTime.utc(2026, 12, 20),
      seq: seq,
    );
    expect(() => booking(0), throwsA(isA<VolunteersException>()));
    expect(() => booking(-5), throwsA(isA<VolunteersException>()));
    expect(booking(1).seq, 1);
    // ومن JSON: fromJson يعيد null فيرفض decode الحالة كلها.
    final json = booking(1).toJson()..['seq'] = 0;
    expect(Booking.fromJson(json), isNull);
  });
}
