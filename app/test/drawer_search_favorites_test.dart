// SPDX-License-Identifier: AGPL-3.0-or-later
/// بحث أقسام المجمع ومفضلته (مراجعة خارجية 2026-12-21، P1):
/// البحث يرشّح الصفوف، والنجمة تحفظ محليًا، والمفضلة تظهر
/// وصولًا سريعًا أعلى الدرج.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/settings.dart'
    show kDrawerFavoriteSectionIds, kDrawerFavoritesKey;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpDrawer(
    WidgetTester tester, {
    Map<String, Object> values = const {},
  }) async {
    if (values.isNotEmpty) SharedPreferences.setMockInitialValues(values);
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await LanguageController.instance.setLanguage(AppLanguage.ar);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AppDrawer(palette: Palette.dawn)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('البحث يرشّح أقسام المجمع', (tester) async {
    await pumpDrawer(tester);
    expect(find.byKey(const ValueKey('drawerRow-hadith')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('drawerSearch')),
      'أحاديث',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('drawerRow-hadith')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawerRow-zakat')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('drawerSearch')), 'zzz');
    await tester.pump();
    expect(find.text('لا أقسام مطابقة لبحثك'), findsOneWidget);
  });

  test('معرفات المفضلة المعروفة تطابق أقسام الدرج كلها', () {
    // قسم جديد في الدرج بلا تحديث قائمة السماح كان سيُرفض من
    // النسخ الاحتياطي صامتًا؛ هذا يفرض تحديثهما معًا.
    expect(
      kDrawerFavoriteSectionIds,
      AppStrings.ar
          .drawerSectionsFor(includeDev: true)
          .map((s) => s.id)
          .toSet(),
    );
  });

  testWidgets('مفضلة محفوظة فيها غريب ومكرر: السليم يظهر ويبقى', (
    tester,
  ) async {
    await pumpDrawer(
      tester,
      values: {
        kDrawerFavoritesKey: ['hadith', 'gone-section', 'hadith'],
      },
    );
    expect(find.byKey(const ValueKey('drawerQuick-hadith')), findsOneWidget);
    final fav = find.byKey(const ValueKey('drawerFav-zakat'));
    // صفوف الدرج تلفّ عنوانها/وصفها بدل قصّهما فطالت، وصف
    // الزكاة صار أبعد من ذاكرة بناء القائمة؛ تمرير حتى يظهر
    // بدل ensureVisible على عنصر لم يُبنَ بعد.
    await tester.scrollUntilVisible(
      fav,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(fav);
    await tester.tapAt(tester.getCenter(fav));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(kDrawerFavoritesKey), ['hadith', 'zakat']);
  });

  testWidgets('مفضلة بنوع تالف لا تنهار بالدرج والنجمة تصلحها', (tester) async {
    await pumpDrawer(tester, values: {kDrawerFavoritesKey: 'hadith'});
    expect(find.byKey(const ValueKey('drawerQuick-hadith')), findsNothing);
    final fav = find.byKey(const ValueKey('drawerFav-hadith'));
    await tester.ensureVisible(fav);
    await tester.tapAt(tester.getCenter(fav));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(kDrawerFavoritesKey), ['hadith']);
  });

  testWidgets('النجمة تحفظ المفضلة محليًا وتظهر وصولًا سريعًا', (tester) async {
    await pumpDrawer(tester);
    final fav = find.byKey(const ValueKey('drawerFav-hadith'));
    await tester.ensureVisible(fav);
    await tester.tapAt(tester.getCenter(fav));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.drag(find.byType(ListView), const Offset(0, 800));
    await tester.pump();
    expect(find.byKey(const ValueKey('drawerQuick-hadith')), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('isghaa.drawer_favorites.v1'), ['hadith']);
  });
}
