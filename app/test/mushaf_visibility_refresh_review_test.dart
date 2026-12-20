// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة مصحف: قائمة العلامات وبطاقة «أكمل من حيث وقفت»
// حيتان في IndexedStack؛ استعادة نسخة أو دمج مزامنة أثناء
// إخفائهما كان يبقي علامات/موضعًا قديمًا معروضًا عند العودة،
// وضغط البطاقة يعيد حفظ الموضع القديم فوق المستعاد.
// ملف منفصل لأن استيراد main.dart ثقيل على بيئة الاختبار؛
// يُشغَّل وحده تسلسليًا لا مع بقية المجموعة.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/main.dart' show HomePage, MushafPage, Palette;
import 'package:muaalem_app/quran_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host({required bool visible, required Widget child}) => MaterialApp(
  home: Scaffold(
    body: TickerMode(enabled: visible, child: child),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LocalStateController.instance.resetForTesting();
  });

  testWidgets(
    'mushaf bookmarks refresh when the section becomes visible again',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': LocalState(
          bookmarks: {const AyahPosition(surah: 1, ayah: 1)},
        ).encode(),
      });
      await tester.runAsync(QuranData.load);
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const page = MushafPage(palette: Palette.dawn);
      await tester.pumpWidget(_host(visible: true, child: page));
      await tester.pump();
      await tester.tap(find.text('الإشارات'));
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.bookmark_remove_outlined), findsOneWidget);
      expect(find.textContaining('الفاتحة'), findsWidgets);

      // القسم مخفي خلف تبويب آخر/صفحة إعدادات، والحالة المحلية
      // تُستبدل كلها (استعادة/دمج) بعلامة مختلفة.
      await tester.pumpWidget(_host(visible: false, child: page));
      await tester.runAsync(
        () => LocalStateController.instance.replaceState(
          LocalState(bookmarks: {const AyahPosition(surah: 2, ayah: 255)}),
        ),
      );
      await tester.pumpWidget(_host(visible: true, child: page));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.byIcon(Icons.bookmark_remove_outlined), findsOneWidget);
      expect(find.textContaining('البقرة'), findsWidgets);
      expect(
        find.text('سورة الفاتحة، الآية ١'),
        findsNothing,
        reason: 'علامة ما قبل الاستعادة لا تبقى معروضة',
      );
    },
  );

  testWidgets('continue reading refreshes when home becomes visible again', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'isghaa.onboarding.v1': 'seen',
      'isghaa.local_state.v1': LocalState(
        lastPosition: const AyahPosition(surah: 1, ayah: 1),
      ).encode(),
    });
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final page = HomePage(palette: Palette.dawn, onGo: (_) {});
    await tester.pumpWidget(_host(visible: true, child: page));
    await tester.pump();
    await tester.pump();
    expect(find.text('سورة الفاتحة، الآية ١'), findsOneWidget);

    await tester.pumpWidget(_host(visible: false, child: page));
    await tester.runAsync(
      () => LocalStateController.instance.replaceState(
        LocalState(lastPosition: const AyahPosition(surah: 2, ayah: 255)),
      ),
    );
    await tester.pumpWidget(_host(visible: true, child: page));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.text('سورة البقرة، الآية ٢٥٥'), findsOneWidget);
    expect(find.text('سورة الفاتحة، الآية ١'), findsNothing);
  });
}
