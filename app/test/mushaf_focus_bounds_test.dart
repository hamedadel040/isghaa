import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/mushaf_pages.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

// مراجعة مصحف: حدود تنقل وضع التركيز وأرقام الآيات.
// نص وهمي قصير للاختبار فقط.

QuranData fakeQuran() => QuranData.parse(
  jsonEncode({
    'surahs': [
      {
        'n': 1,
        'name': 'الفاتحة',
        'tname': 'Al-Faatiha',
        'ename': 'The Opening',
        'type': 'Meccan',
        'order': 5,
        'verses': [for (var i = 1; i <= 12; i++) 'نص اختبار $i'],
      },
      {
        'n': 2,
        'name': 'البقرة',
        'tname': 'Al-Baqara',
        'ename': 'The Cow',
        'type': 'Medinan',
        'order': 87,
        'verses': ['نص اختبار آخر'],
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
    'focus on first mushaf page: previous disabled, ayah number localized',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          home: MushafPageReaderPage(data: fakeQuran(), initialPage: 1),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('mushaf-open-focus')));
      await tester.pumpAndSettle();

      // أول صفحة: «السابق» معطّل دلاليًا وفعليًا، لا زر حيّ لا يفعل شيئًا.
      expect(find.bySemanticsLabel('السابق'), findsOneWidget);
      expect(find.bySemanticsLabel('التالي'), findsOneWidget);
      final previous = tester.widget<IconButton>(
        find.descendant(
          of: find.byKey(const ValueKey('focus-previous')),
          matching: find.byType(IconButton),
        ),
      );
      expect(previous.onPressed, isNull);
      final next = tester.widget<IconButton>(
        find.descendant(
          of: find.byKey(const ValueKey('focus-next')),
          matching: find.byType(IconButton),
        ),
      );
      expect(next.onPressed, isNotNull);

      // رقم الآية بأرقام لغة الواجهة (عربية مشرقية) كبقية القارئ.
      // الآية الأخيرة خارج منفذ القائمة الكسول، فمرّر إليها أولًا.
      await tester.scrollUntilVisible(find.textContaining('۝١٢'), 300);
      expect(find.textContaining('۝١٢'), findsOneWidget);
      expect(find.textContaining('۝12'), findsNothing);
    },
  );
}
