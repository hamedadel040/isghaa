import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/tasmee_hiding.dart';
import 'package:muaalem_app/tasmee_session.dart';

// مراجعة مصحف/تسميع: عيوب واجهة ووصولية وبيانات مؤكدة.
// نصوص وهمية قصيرة للاختبار فقط حيث يلزم مصحف مصغر.

QuranData fakeQuran({int surah1Verses = 12, int surah2Verses = 3}) =>
    QuranData.parse(
      jsonEncode({
        'surahs': [
          {
            'n': 1,
            'name': 'الفاتحة',
            'tname': 'Al-Faatiha',
            'ename': 'The Opening',
            'type': 'Meccan',
            'order': 5,
            'verses': [for (var i = 1; i <= surah1Verses; i++) 'نص اختبار $i'],
          },
          {
            'n': 2,
            'name': 'البقرة',
            'tname': 'Al-Baqara',
            'ename': 'The Cow',
            'type': 'Medinan',
            'order': 87,
            'verses': [
              for (var i = 1; i <= surah2Verses; i++) 'نص اختبار آخر $i',
            ],
          },
        ],
        'juzStarts': [
          [1, 1],
        ],
        'pageStarts': [
          [1, 1],
          [2, 1],
        ],
      }),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'tasmee summary: long stumbled list wraps instead of overflowing',
    (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const total = 60;
      final store = MemoryTasmeeSessionStore(
        TasmeeSessionSnapshot(
          riwaya: TasmeeRiwaya.hafs,
          surahNumber: 1,
          fromAyah: 1,
          toAyah: total,
          currentIndex: 0,
          marks: List.filled(total, AyahMark.stumbled),
          revealed: List.filled(total, false),
          extraRevealedWords: const {},
          hiding: const TasmeeHidingSettings(),
          elapsedSeconds: 0,
          timerRunning: false,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TasmeeSessionView(
                data: fakeQuran(surah1Verses: total),
                hidingStore: MemoryTasmeeHidingStore(),
                sessionStore: store,
                devTunnelEnabled: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeFinishSession')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeFinishSession')));
      await tester.pump();
      expect(find.text('ملخص الجلسة'), findsOneWidget);
      expect(find.text('آيات التعثر'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tasmee select: no false range while riwaya text not loaded, '
      'dropdowns carry labels', (tester) async {
    final semantics = tester.ensureSemantics();
    final never = Completer<RiwayaData>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TasmeeSessionView(
              data: fakeQuran(surah2Verses: 286),
              hidingStore: MemoryTasmeeHidingStore(),
              devTunnelEnabled: false,
              initialRiwaya: TasmeeRiwaya.warsh,
              initialSurahNumber: 2,
              initialFromAyah: 200,
              initialToAyah: 286,
              riwayaDataLoader: (_) => never.future,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // نص ورش لم يصل: لا ملخص نطاق بعدّ حفص (٢٨٦) تحت اسم ورش.
    expect(find.textContaining('٢٠٠–٢٨٦'), findsNothing);
    expect(find.textContaining('200–286'), findsNothing);

    // القوائم المنسدلة مُعنوَنة لقارئ الشاشة لا أرقام مجردة.
    final surahSemantics = tester.getSemantics(
      find.byKey(const ValueKey('tasmeeSurahDropdown')),
    );
    expect(surahSemantics.label, contains('السورة'));
    final fromSemantics = tester.getSemantics(
      find.byKey(const ValueKey('tasmeeFromAyahDropdown')),
    );
    expect(fromSemantics.label, contains('من آية'));
    final toSemantics = tester.getSemantics(
      find.byKey(const ValueKey('tasmeeToAyahDropdown')),
    );
    expect(toSemantics.label, contains('إلى آية'));
    semantics.dispose();
  });
}
