import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/hadith_page.dart';

// الـasset لم يُسجَّل في pubspec بعد (يسجّله المنسق)، فتُقرأ البيانات هنا
// من الملف مباشرة وتُحلَّل بنفس HadithData.parse التي يستخدمها التحميل.
HadithData loadFromFile() =>
    HadithData.parse(File(hadithAssetPath).readAsStringSync());

// بيانات اصطناعية للاختبار فقط — ليست نصوص أحاديث.
HadithData synthetic() => HadithData.parse(
  jsonEncode({
    'source': {
      'name': 'Synthetic test source',
      'url': 'https://example.invalid/hadith',
      'license': 'The Unlicense (synthetic fixture)',
      'attribution':
          'Synthetic test attribution (Unlicense) '
          'https://example.invalid/hadith',
    },
    'categories': [
      {
        'id': 'a',
        'title': 'مجموعة أولى',
        'sourceName': 'First',
        'items': [
          {
            'id': 'a-1',
            'number': 1,
            'arabicNumber': 1,
            'text': 'نَصٌّ تَجْرِيبِيٌّ فِيهِ كَلِمَةُ الصَّبْرِ',
            'grades': [
              {'name': 'مُدرِّج تجريبي', 'grade': 'درجة تجريبية'},
            ],
            'reference': {'book': 1, 'hadith': 1},
          },
          {
            'id': 'a-2',
            'number': 2,
            'text': 'نص تجريبي آخر عن الإحسان',
            'grades': <Object?>[],
            'reference': {'book': 1, 'hadith': 2},
          },
        ],
      },
      {
        'id': 'b',
        'title': 'مجموعة ثانية',
        'items': [
          {
            'id': 'b-1',
            'number': 1,
            'text': 'نص تجريبي ثالث عن الصبر أيضًا',
            'grades': <Object?>[],
            'reference': {'book': 1, 'hadith': 1},
          },
        ],
      },
    ],
  }),
);

void main() {
  test('loads Nawawi + Qudsi from the bundled asset file', () {
    final data = loadFromFile();
    expect(data.categories.map((c) => c.id), ['nawawi', 'qudsi']);
    expect(data.category('nawawi').items.length, 42);
    expect(data.category('qudsi').items.length, 40);
    expect(data.totalCount, 82);
    expect(data.attribution, contains('Unlicense'));
    expect(data.attribution, contains('fawazahmed0/hadith-api'));
    for (final category in data.categories) {
      for (var i = 0; i < category.items.length; i++) {
        final hadith = category.items[i];
        expect(hadith.number, i + 1, reason: 'أرقام متسلسلة كما في المصدر');
        expect(hadith.text.trim(), isNotEmpty);
        expect(hadith.categoryId, category.id);
        expect(hadith.referenceHadith, hadith.number);
        // المصدر لا ينشر درجات منفصلة لهاتين المجموعتين.
        expect(hadith.grades, isEmpty);
      }
    }
    expect(data.byId('nawawi-1')?.number, 1);
    expect(data.byId('nope'), isNull);
  });

  test('normalizeArabic strips diacritics and unifies letter forms', () {
    expect(normalizeArabic('الصَّبْرُ'), 'الصبر');
    expect(normalizeArabic('إحسانٌ'), 'احسان');
    expect(normalizeArabic('مدرسةٌ'), 'مدرسه');
    expect(normalizeArabic('  كلمة   أخرى '), 'كلمه اخري');
  });

  test('search matches without diacritics, ANDs terms, scopes category', () {
    final data = synthetic();
    expect(data.search('').length, 3);
    expect(data.search('الصبر').map((h) => h.id), ['a-1', 'b-1']);
    expect(data.search('الصبر', categoryId: 'a').map((h) => h.id), ['a-1']);
    expect(data.search('نص الاحسان').map((h) => h.id), ['a-2']);
    expect(data.search('غيرموجود'), isEmpty);
    // بحث برقم الحديث وبعنوان المجموعة.
    expect(data.search('2').map((h) => h.id), ['a-2']);
    expect(data.search('ثانية').map((h) => h.id), ['b-1']);
  });

  test('grades and reference parse when the source provides them', () {
    final hadith = synthetic().byId('a-1')!;
    expect(hadith.grades.single.grade, 'درجة تجريبية');
    expect(hadith.referenceBook, 1);
    expect(hadith.preview, contains('تَجْرِيبِيٌّ'));
  });

  testWidgets('HadithPage lists categories, searches, opens detail', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: HadithPage(dataLoader: () async => synthetic())),
    );
    await tester.pumpAndSettle();

    expect(find.text('الأحاديث'), findsOneWidget);
    expect(find.textContaining('مجموعة أولى (٢)'), findsOneWidget);
    expect(find.textContaining('مجموعة ثانية (١)'), findsOneWidget);
    expect(find.textContaining('الكل (٣)'), findsOneWidget);

    // بحث بدون تشكيل يطابق النص المشكَّل.
    await tester.enterText(find.byType(TextField), 'الصبر');
    await tester.pumpAndSettle();
    expect(find.textContaining('مجموعة أولى — الحديث ١'), findsOneWidget);
    expect(find.textContaining('مجموعة أولى — الحديث ٢'), findsNothing);

    // فتح صفحة القراءة: النص الكامل والدرجة والإسناد.
    await tester.tap(find.textContaining('مجموعة أولى — الحديث ١'));
    await tester.pumpAndSettle();
    expect(find.textContaining('كَلِمَةُ الصَّبْرِ'), findsOneWidget);
    expect(find.text('درجة تجريبية'), findsOneWidget);
    expect(find.textContaining('Unlicense'), findsOneWidget);
  });

  testWidgets('HadithPage shows empty state for no matches', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: HadithPage(dataLoader: () async => synthetic())),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'كلمةغيرموجودة');
    await tester.pumpAndSettle();
    expect(find.text('لا نتائج مطابقة لبحثك.'), findsOneWidget);
  });
}
