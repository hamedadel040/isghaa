// مراجعة متخصص لطبقة المصحف والبحث والعلامات وآخر موضع:
// إزالة علامة لا تعيد إضافتها، بحث لاتيني/فارسي يجد السورة،
// وبيانات فهرس/تفسير غير متطابقة لا تنهار ولا تُعرض كسليمة.
// نصوص وهمية للاختبار فقط؛ يُشغَّل الملف وحده (يستورد main.dart).
// اختبارات الوحدة في mushaf_search_bookmarks_unit_review_test.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/main.dart' show MushafPage, Palette;
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/unified_search.dart';
import 'package:muaalem_app/unified_search_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mushaf page search UI', () {
    Future<void> pumpMushaf(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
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
      await tester.pump();
    }

    testWidgets('latin surah query finds the surah without a false '
        'ayah no-results banner', (tester) async {
      await pumpMushaf(tester);
      await tester.enterText(find.byType(TextField), 'The Cow');
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('البقرة'), findsWidgets);
      expect(find.text('لا نتائج مطابقة.'), findsNothing);
      expect(find.textContaining('نتائج الآيات'), findsNothing);
    });

    testWidgets('typing a search while on bookmarks tab shows surah '
        'matches instead of hiding them behind the tab', (tester) async {
      await pumpMushaf(tester);
      await tester.tap(find.text('الإشارات'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'الكهف');
      await tester.pump();
      await tester.pump();

      // بطاقة السورة في الفهرس ظاهرة، لا قائمة علامات فارغة وحدها.
      expect(find.textContaining('الكهف'), findsWidgets);
      final segmented = tester.widget<SegmentedButton<int>>(
        find.byType(SegmentedButton<int>),
      );
      expect(segmented.selected, {0});
    });
  });

  testWidgets('unified search page adopts a swapped index', (tester) async {
    SearchEntry entry(String ref, String word) => SearchEntry(
      source: SearchSource.knowledge,
      ref: ref,
      title: 'عنوان $ref',
      location: 'موضع $ref',
      displayText: 'نص تجريبي فيه $word',
    );
    final first = UnifiedSearchIndex.fromEntries([entry('a', 'تفاح')]);
    final second = UnifiedSearchIndex.fromEntries([entry('b', 'برتقال')]);

    await tester.pumpWidget(MaterialApp(home: UnifiedSearchPage(index: first)));
    await tester.enterText(find.byType(TextField), 'برتقال');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('لا نتائج'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(home: UnifiedSearchPage(index: second)),
    );
    await tester.pump();
    expect(find.textContaining('برتقال'), findsWidgets);
    expect(find.textContaining('لا نتائج'), findsNothing);
  });
}
