// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة متخصص مصحف/تسميع/حفظ (حزمة aj):
// 1) مصحف كامل (114 سورة) بعدّ آيات منزاح بين سورتين مع سلامة
//    المجموع كان يُقبل، فتنزاح آية عن سورتها صامتًا؛ يُرفض الآن
//    كما في فهرس السور والروايات، والمصغر للاختبارات يبقى.
// 2) إنهاء الجلسة أثناء عملية تسجيل معلّقة (طلب إذن/بدء) أو بعد
//    فشل إيقاف والميكروفون حي كان يفتح الملخص بلا زر إيقاف
//    والميكروفون يبدأ/يبقى حيًا خلفه؛ الإنهاء ينتظر الحسم أو
//    يبقى في الجلسة.
// 3) مقاطعة منصة أنهت التسجيل: ضغطة «إيقاف»/إنهاء كانت تبدأ
//    تسجيلًا جديدًا بدل إعلان ما انتهى.
// 4) سورة رواية خارج 1..114 في fromRiwayaData كانت انهيار
//    null-check؛ صارت ArgumentError واضحًا.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/design_system.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/tasmee_session.dart';

/// مسجل ببوابة إذن يدوية لمحاكاة إنهاء أثناء طلب الإذن/البدء.
class _GatedPermissionRecorder extends FakeRecorder {
  Completer<void>? permissionGate;

  @override
  Future<RecorderPermission> requestPermission() async {
    final gate = permissionGate;
    if (gate != null) await gate.future;
    return super.requestPermission();
  }
}

/// مسجل يفشل أول إيقاف ويبقى حيًا على المنصة.
class _FailOnceStopRecorder extends FakeRecorder {
  bool _failed = false;

  @override
  Future<String?> stop() async {
    if (!_failed) {
      _failed = true;
      throw StateError('platform stop failed');
    }
    return super.stop();
  }
}

Map<String, dynamic> _fullQuranJson({required bool shiftedCounts}) => {
  'surahs': [
    for (var n = 1; n <= 114; n++)
      {
        'n': n,
        'name': 'اسم تجريبي $n',
        'tname': 'Synthetic $n',
        'ename': 'Synthetic $n',
        'type': n.isOdd ? 'Meccan' : 'Medinan',
        'order': n,
        'verses': [
          for (
            var v = 1;
            v <=
                hafsAyahCounts[n - 1] +
                    (shiftedCounts && n == 1
                        ? 1
                        : shiftedCounts && n == 2
                        ? -1
                        : 0);
            v++
          )
            'نص تجريبي $n-$v',
        ],
      },
  ],
  'juzStarts': [
    [1, 1],
  ],
  'pageStarts': [
    [1, 1],
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late RiwayaData warsh;
  setUpAll(() async {
    data = await QuranData.load();
    warsh = RiwayaData.parse(
      Riwaya.warsh,
      File(Riwaya.warsh.assetPath).readAsStringSync(),
    );
  });

  group('سلامة بيانات المصحف الكامل', () {
    test('عدّ منزاح بين سورتين مع سلامة المجموع يُرفض', () {
      expect(
        () => QuranData.parse(jsonEncode(_fullQuranJson(shiftedCounts: true))),
        throwsFormatException,
      );
    });

    test('مصحف كامل بعدّ حفص الصحيح يُقبل، والمصغر يبقى للاختبارات', () {
      final full = QuranData.parse(
        jsonEncode(_fullQuranJson(shiftedCounts: false)),
      );
      expect(full.surahs.length, 114);
      expect(full.totalAyahs, 6236);
      final mini = QuranData.parse(
        jsonEncode({
          'surahs': [
            {
              'n': 1,
              'name': 'اسم تجريبي',
              'tname': 'Synthetic',
              'ename': 'Synthetic',
              'type': 'Meccan',
              'order': 1,
              'verses': ['نص تجريبي'],
            },
          ],
          'juzStarts': [
            [1, 1],
          ],
          'pageStarts': [
            [1, 1],
          ],
        }),
      );
      expect(mini.totalAyahs, 1);
    });

    test('سورة رواية خارج النطاق ArgumentError لا انهيار null', () {
      for (final surah in [0, 115]) {
        expect(
          () => TasmeeSession.fromRiwayaData(
            warsh,
            surahNumber: surah,
            fromAyah: 1,
            toAyah: 1,
          ),
          throwsArgumentError,
        );
      }
    });
  });

  group('إنهاء الجلسة والميكروفون', () {
    Future<void> pumpSession(WidgetTester tester, RecorderPort recorder) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TasmeeSessionView(data: data, recorder: recorder),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
    }

    Future<void> tapKey(WidgetTester tester, String key) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.pump();
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
    }

    testWidgets('إنهاء أثناء طلب إذن معلّق لا يفتح ملخصًا والميكروفون قادم', (
      tester,
    ) async {
      final recorder = _GatedPermissionRecorder()
        ..permissionGate = Completer<void>();
      await pumpSession(tester, recorder);

      await tapKey(tester, 'tasmeeRecordButton');
      // طلب الإذن معلّق: زر الإنهاء معطّل، وضغطه لا يفتح ملخصًا.
      expect(
        tester
            .widget<DsPrimaryButton>(
              find.byKey(const ValueKey('tasmeeFinishSession')),
            )
            .onPressed,
        isNull,
      );
      await tapKey(tester, 'tasmeeFinishSession');
      expect(find.byKey(const ValueKey('tasmeeNewSession')), findsNothing);

      // يُمنح الإذن فيبدأ التسجيل داخل الجلسة نفسها بأزرارها.
      recorder.permissionGate!.complete();
      await tester.pump();
      await tester.pump();
      expect(recorder.isRecording, isTrue);
      expect(find.byKey(const ValueKey('tasmeeFinishSession')), findsOneWidget);

      // الإنهاء الآن يوقف الميكروفون ثم يعرض الملخص.
      await tapKey(tester, 'tasmeeFinishSession');
      await tester.pump(const Duration(milliseconds: 100));
      expect(recorder.isRecording, isFalse);
      expect(find.byKey(const ValueKey('tasmeeNewSession')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('فشل إيقاف التسجيل يبقي الجلسة مفتوحة حتى ينجح الإيقاف', (
      tester,
    ) async {
      final recorder = _FailOnceStopRecorder();
      await pumpSession(tester, recorder);
      await tapKey(tester, 'tasmeeRecordButton');
      expect(recorder.isRecording, isTrue);

      await tapKey(tester, 'tasmeeFinishSession');
      await tester.pump(const Duration(milliseconds: 100));
      expect(recorder.isRecording, isTrue);
      expect(
        find.byKey(const ValueKey('tasmeeNewSession')),
        findsNothing,
        reason: 'ملخص بلا زر إيقاف والميكروفون حي',
      );
      expect(find.byKey(const ValueKey('tasmeeFinishSession')), findsOneWidget);

      await tapKey(tester, 'tasmeeFinishSession');
      await tester.pump(const Duration(milliseconds: 100));
      expect(recorder.isRecording, isFalse);
      expect(find.byKey(const ValueKey('tasmeeNewSession')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('مقاطعة منصة: ضغطة الإيقاف لا تبدأ تسجيلًا جديدًا', (
      tester,
    ) async {
      final recorder = FakeRecorder();
      await pumpSession(tester, recorder);
      await tapKey(tester, 'tasmeeRecordButton');
      expect(recorder.isRecording, isTrue);
      expect(recorder.startCount, 1);

      recorder.simulateInterruption();
      await tapKey(tester, 'tasmeeRecordButton');
      expect(recorder.startCount, 1, reason: 'لا تسجيل جديد بضغطة إيقاف');
      expect(recorder.isRecording, isFalse);
      expect(find.textContaining('توقّف التسجيل بسبب مقاطعة'), findsOneWidget);

      await tapKey(tester, 'tasmeeFinishSession');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('tasmeeNewSession')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
