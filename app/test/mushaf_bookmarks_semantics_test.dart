import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/main.dart' show MushafPage, Palette;
import 'package:muaalem_app/quran_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

// مراجعة مصحف: زر إزالة العلامة المرجعية عقدة دلالية مستقلة.
// ملف منفصل لأن استيراد main.dart ثقيل على بيئة الاختبار؛
// يُشغَّل وحده تسلسليًا لا مع بقية المجموعة.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('mushaf bookmarks: remove button is its own semantics node, '
      'not merged into the card', (tester) async {
    final semantics = tester.ensureSemantics();
    SharedPreferences.setMockInitialValues({
      'isghaa.local_state.v1': LocalState(
        bookmarks: {const AyahPosition(surah: 1, ayah: 1)},
      ).encode(),
    });
    LocalStateController.instance.resetForTesting();
    await tester.runAsync(() => QuranData.load());
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: MushafPage(palette: Palette.dawn)),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('الإشارات'));
    await tester.pump();
    await tester.pump();

    final remove = tester.getSemantics(
      find.byIcon(Icons.bookmark_remove_outlined),
    );
    expect(remove.label, 'إزالة العلامة المرجعية — سورة الفاتحة، الآية ١');
    semantics.dispose();
  });
}
