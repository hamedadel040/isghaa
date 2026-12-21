import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/quran_data.dart';

/// قارئ السورة الكسول: سورة طويلة (البقرة 286 آية) لا تبني
/// كل آياتها عناصرَ دفعة واحدة (قبل الكسل: نحو 41 ألف عنصر
/// في قياس منطقي ببيئة الاختبار)، وقفزة التمييز لآية بعيدة
/// تصل إليها فعلًا رغم أنها غير مبنية عند الفتح.
int _countElements(WidgetTester tester) {
  var count = 0;
  void visit(Element element) {
    count++;
    element.visitChildren(visit);
  }

  tester.binding.rootElement!.visitChildren(visit);
  return count;
}

Widget _reader(QuranData data, {int? highlightAyah}) => MaterialApp(
  locale: const Locale('ar'),
  supportedLocales: const [Locale('ar'), Locale('en')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: AppLanguageScope(
    language: AppLanguage.ar,
    child: LocalizedDirectionality(
      language: AppLanguage.ar,
      child: SurahReaderPage(
        palette: Palette.dawn,
        data: data,
        surah: data.surah(2),
        highlightAyah: highlightAyah,
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('long surah builds only visible ayahs', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final data = (await tester.runAsync(QuranData.load))!;
    final watch = Stopwatch()..start();
    await tester.pumpWidget(_reader(data));
    await tester.pump();
    watch.stop();
    final elements = _countElements(tester);
    debugPrint(
      'BENCH reader Baqarah lazy: firstFrame='
      '${watch.elapsedMilliseconds}ms elements=$elements '
      'texts=${find.byType(Text).evaluate().length}',
    );
    // نص متدفق واحد: أول آية ظاهرة، وكل الآيات spans في
    // فقرة واحدة لا 286 صفًا بعناصرها.
    expect(find.textContaining('۝١'), findsWidgets);
    expect(find.byKey(const ValueKey('surahContinuousText')), findsOneWidget);
    expect(elements, lessThan(6000));
  });

  testWidgets('highlight jump reaches a far ayah', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final data = (await tester.runAsync(QuranData.load))!;
    await tester.pumpWidget(_reader(data, highlightAyah: 255));
    // قفزات التصحيح إطارًا بعد إطار ثم تمرير التمييز المتحرك.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find.textContaining('۝٢٥٥').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('۝٢٥٥'), findsWidgets);
  });
}
