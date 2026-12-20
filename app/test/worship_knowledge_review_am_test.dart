import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/circles.dart';
import 'package:muaalem_app/qibla.dart';
import 'package:muaalem_app/volunteers.dart';

/// مراجعة طبقة العبادة/المعرفة/المجمع (am):
/// - فشل تحقق سبب سحب الاعتماد/ملاحظة مراجعة البلاغ كان يترك
///   تعديلًا جزئيًا مطبقًا رغم رمي الاستثناء (cascade يعدّل قبل
///   حساب القيمة المنظّفة)، والحالة الناتجة يرفضها decode فتضيع
///   بيانات المتطوعين كلها عند الفتح التالي.
/// - تحديث اتجاه البوصلة اليدوية فور الاشتراك كان يضيع بين بث
///   القيمة الحالية واكتمال الاشتراك في الـbroadcast.
/// - جدول/تسجيل حلقة بتاريخ خارج ١٩٠٠..٢١٠٠ كان يُبنى ويُحفظ
///   ثم يسقط صامتًا عند إعادة الفتح لأن _parseDate يرفضه.
void main() {
  final now = DateTime.utc(2026, 12, 21, 10);

  group('volunteers: failed validation leaves no partial mutation', () {
    test('revokeSheikh with invisible-only reason does not revoke', () {
      final sheikh = SheikhProfile(
        id: 'sheikh-1',
        displayName: 'معلم',
        checks: VerificationCheck.values.toSet(),
      );
      final state = VolunteersState(sheikhs: [sheikh]);

      expect(
        () => state.revokeSheikh('sheikh-1', reason: '\u200B\u202E'),
        throwsA(isA<VolunteersException>()),
      );
      expect(sheikh.revoked, isFalse);
      expect(sheikh.revocationReason, isNull);
      // الحالة بعد الفشل قابلة للحفظ والاستعادة بلا فقدان.
      final restored = VolunteersState.decode(state.encode());
      expect(restored.sheikhs, hasLength(1));
      expect(restored.sheikhs.single.revoked, isFalse);
    });

    test('revokeSheikh with over-long reason does not revoke', () {
      final sheikh = SheikhProfile(id: 'sheikh-1', displayName: 'معلم');
      final state = VolunteersState(sheikhs: [sheikh]);

      expect(
        () => state.revokeSheikh('sheikh-1', reason: 'x' * 201),
        throwsA(isA<VolunteersException>()),
      );
      expect(sheikh.revoked, isFalse);
      expect(sheikh.revocationReason, isNull);
    });

    test('reviewReport with invisible-only note keeps prior state', () {
      final state = VolunteersState();
      final report = state.fileReport(
        reporterId: 'p1',
        reportedId: 'p2',
        category: ReportCategory.other,
        details: 'تفاصيل كافية هنا للبلاغ',
        now: now,
      );
      state.reviewReport(report.id, to: ReportStatus.underReview, now: now);
      final reviewedAtBefore = report.reviewedAt;

      expect(
        () => state.reviewReport(
          report.id,
          to: ReportStatus.dismissed,
          note: '\u200B\u2066',
          now: now.add(const Duration(hours: 1)),
        ),
        throwsA(isA<VolunteersException>()),
      );
      expect(report.status, ReportStatus.underReview);
      expect(report.reviewerNote, isNull);
      expect(report.reviewedAt, reviewedAtBefore);
      // لا حالة نهائية بلا ملاحظة يرفضها decode فيمسح الكل.
      final restored = VolunteersState.decode(state.encode());
      expect(restored.reports, hasLength(1));
      expect(restored.reports.single.status, ReportStatus.underReview);
    });

    test('reviewReport with over-long note keeps prior state', () {
      final state = VolunteersState();
      final report = state.fileReport(
        reporterId: 'p1',
        reportedId: 'p2',
        category: ReportCategory.other,
        details: 'تفاصيل كافية هنا للبلاغ',
        now: now,
      );
      state.reviewReport(report.id, to: ReportStatus.underReview, now: now);

      expect(
        () => state.reviewReport(
          report.id,
          to: ReportStatus.actionTaken,
          note: 'x' * 1001,
          now: now,
        ),
        throwsA(isA<VolunteersException>()),
      );
      expect(report.status, ReportStatus.underReview);
      expect(report.reviewerNote, isNull);
    });
  });

  group('manual compass: no missed update at subscription', () {
    test('setHeading immediately after listen is delivered', () async {
      final port = ManualCompassPort(10);
      final seen = <double?>[];
      final sub = port.headingStream.listen(seen.add);
      // تحديث في نفس الدورة قبل تسليم القيمة الابتدائية: كان
      // يضيع لأن الاشتراك في الـbroadcast لم يكتمل بعد.
      port.setHeading(90);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(seen, isNotEmpty);
      expect(seen.last, 90);
      await sub.cancel();
      await port.dispose();
    });

    test('update while listener paused is not lost forever', () async {
      final port = ManualCompassPort(10);
      final seen = <double?>[];
      final sub = port.headingStream.listen(seen.add);
      // إيقاف مؤقت قبل تسليم الابتدائية يجمّد مولّد async* قبل
      // اشتراكه في الـbroadcast؛ تحديث أثناءها كان يسقط، فيبقى
      // المعروض ١٠ رغم أن الاتجاه الفعلي ٩٠ حتى حركة تالية.
      sub.pause();
      port.setHeading(90);
      await Future<void>.delayed(Duration.zero);
      sub.resume();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(seen, isNotEmpty);
      expect(seen.last, 90);
      await sub.cancel();
      await port.dispose();
    });

    test('reentrant setHeading from first event is delivered', () async {
      final port = ManualCompassPort(10);
      final seen = <double?>[];
      late StreamSubscription<double?> sub;
      sub = port.headingStream.listen((value) {
        seen.add(value);
        if (value == 10) port.setHeading(90);
      });
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(seen.last, 90);
      await sub.cancel();
      await port.dispose();
    });

    test('second listener gets current value then updates', () async {
      final port = ManualCompassPort(10);
      final first = <double?>[];
      final second = <double?>[];
      final sub1 = port.headingStream.listen(first.add);
      await Future<void>.delayed(Duration.zero);
      port.setHeading(45);
      await Future<void>.delayed(Duration.zero);
      final sub2 = port.headingStream.listen(second.add);
      port.setHeading(60);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(first.last, 60);
      expect(second.last, 60);
      await sub1.cancel();
      await sub2.cancel();
      await port.dispose();
    });
  });

  group('circles: dates outside restore range are rejected upfront', () {
    test('schedule startDate beyond 2100 throws instead of vanishing', () {
      expect(
        () => CircleWirdSchedule(
          ayahsPerDay: 10,
          weekdays: const {1},
          startDate: DateTime.utc(2200, 1, 1),
        ),
        throwsArgumentError,
      );
      expect(
        () => CircleWirdSchedule(
          ayahsPerDay: 10,
          weekdays: const {1},
          startDate: DateTime.utc(1850, 1, 1),
        ),
        throwsArgumentError,
      );
    });

    test('check-in date beyond range throws / recordCheckIn refuses', () {
      expect(
        () => CircleCheckIn(
          memberId: 'm1',
          date: DateTime.utc(2200, 1, 1),
          ayahsDone: 5,
        ),
        throwsArgumentError,
      );

      final state = CirclesState();
      final circle = state.createCircle(
        name: 'حلقة',
        supervisorName: 'مشرف',
        schedule: CircleWirdSchedule(
          ayahsPerDay: 10,
          weekdays: const {1, 2, 3, 4, 5, 6, 7},
          startDate: DateTime.utc(2026, 12, 21),
        ),
      );
      final member = circle.members.single;
      // ساعة جهاز بسنة شاذة: رفض صريح false لا حفظ يختفي لاحقًا.
      expect(
        circle.recordCheckIn(
          memberId: member.id,
          date: DateTime.utc(2200, 1, 1),
          ayahsDone: 10,
        ),
        isFalse,
      );
      expect(circle.checkIns, isEmpty);
      // والمسار الطبيعي ما زال يعمل ويُستعاد.
      expect(
        circle.completeWird(member.id, DateTime.utc(2026, 12, 21)),
        isTrue,
      );
      final restored = CirclesState.decode(state.encode());
      expect(restored.circles.single.checkIns, hasLength(1));
    });
  });
}
