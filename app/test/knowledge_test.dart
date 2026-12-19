import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/knowledge_page.dart';

// البيانات الحقيقية تُقرأ من الملف وتُحلَّل بنفس KnowledgeData.parse
// التي يستخدمها التحميل من الـasset.
KnowledgeData loadFromFile() =>
    KnowledgeData.parse(File(knowledgeAssetPath).readAsStringSync());

// بيانات اصطناعية للاختبار فقط — ليست نصوصًا دينية. تشمل قسمًا متاحًا
// وقسمًا «قيد المراجعة» لاختبار حالة التعذر.
KnowledgeData synthetic() => KnowledgeData.parse(
  jsonEncode({
    'sections': [
      {
        'id': 'a',
        'title': 'قسم أول',
        'status': 'available',
        'subtitle': 'مصدر تجريبي',
        'attribution': 'Synthetic attribution (MIT)',
        'items': [
          {
            'id': 'a-1',
            'title': 'عنوانٌ فِيهِ الصَّبْرُ',
            'subtitle': 'First',
            'text': 'نَصٌّ تَجْرِيبِيٌّ عَنِ الصَّبْرِ وَالْإِحْسَانِ',
            'reference': 'مرجع تجريبي 1',
          },
          {
            'id': 'a-2',
            'title': 'عنوان آخر',
            'text': 'نص تجريبي عن المدرسة الكبيرة',
          },
        ],
      },
      {
        'id': 'b',
        'title': 'قسم متعذر',
        'status': 'underReview',
        'unavailableReason': 'سبب تعذر تجريبي: لا مصدر مرخص.',
        'items': <Object?>[],
      },
    ],
  }),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('البيانات الحقيقية', () {
    late KnowledgeData data;
    setUpAll(() => data = loadFromFile());

    test('الأقسام الأربعة موجودة ومتاحة وبأعدادها الموثقة', () {
      expect(data.sections.map((s) => s.id), [
        'seera',
        'prophets',
        'asma',
        'duas',
      ]);
      expect(data.sections.every((s) => s.isAvailable), isTrue);
      expect(data.section('seera').items.length, 50);
      expect(data.section('prophets').items.length, 85);
      expect(data.section('asma').items.length, 100);
      expect(data.section('duas').items.length, 235);
      expect(data.totalCount, 470);
    });

    test('لكل قسم إسناد مصدر، ولكل مدخل عنوان ونص غير فارغ', () {
      for (final section in data.sections) {
        expect(section.attribution, isNotNull, reason: section.id);
        expect(section.attribution, isNotEmpty, reason: section.id);
        for (final item in section.items) {
          expect(item.title.trim(), isNotEmpty, reason: item.id);
          expect(item.text.trim(), isNotEmpty, reason: item.id);
        }
      }
    });

    test('لا بقايا ويكي تكست أو عناصر نائبة في النصوص', () {
      for (final section in data.sections) {
        for (final item in section.items) {
          expect(item.text, isNot(contains('{{')), reason: item.id);
          expect(item.text, isNot(contains('[[')), reason: item.id);
          expect(item.title, isNot(contains('{{')), reason: item.id);
        }
      }
    });

    test('السيرة تنتهي بوصف النبي ولا تشمل أخبار الخلفاء', () {
      final seera = data.section('seera');
      expect(seera.items.first.title, 'مقدمة الكتاب');
      expect(seera.items.last.title, contains('ذكر وصف رسول الله'));
      expect(seera.items.any((i) => i.title == 'أخبار الخلفاء'), isFalse);
    });

    test('الأسماء: الله ثم الرحمن حتى الصبور بترتيب المصدر', () {
      final asma = data.section('asma');
      expect(normalizeKnowledgeText(asma.items[0].title), 'الله');
      expect(normalizeKnowledgeText(asma.items[1].title), 'الرحمن');
      expect(normalizeKnowledgeText(asma.items[2].title), 'الرحيم');
      expect(normalizeKnowledgeText(asma.items.last.title), 'الصبور');
    });

    test('الأدعية بلا بابي الصباح والمساء وبعد الصلاة، وبمرجع حصن المسلم', () {
      final duas = data.section('duas');
      expect(duas.items.first.reference, contains('رقم 1'));
      expect(
        duas.items.any((i) => i.reference?.contains('الباب 27') ?? false),
        isFalse,
      );
      expect(
        duas.items.any((i) => i.reference?.contains('الباب 25') ?? false),
        isFalse,
      );
      expect(
        duas.items.every((i) => i.reference?.startsWith('حصن المسلم') ?? false),
        isTrue,
      );
    });

    test('التحميل من الـasset المسجل يعمل', () async {
      final loaded = await KnowledgeData.load();
      expect(loaded.totalCount, data.totalCount);
    });
  });

  group('البحث', () {
    test('يتسامح مع التشكيل وصور الحروف', () {
      final data = synthetic();
      expect(data.search('الصبر').map((i) => i.id), ['a-1']);
      expect(data.search('الاحسان').map((i) => i.id), ['a-1']);
      // التاء المربوطة تُبحث بالهاء.
      expect(data.search('المدرسه').map((i) => i.id), ['a-2']);
    });

    test('كل الكلمات مطلوبة (AND) والفارغ يعيد الكل', () {
      final data = synthetic();
      expect(data.search('الصبر المدرسة'), isEmpty);
      expect(data.search('').length, 2);
      expect(data.search('  ', sectionId: 'a').length, 2);
    });

    test('قسم قيد المراجعة لا يعيد نتائج ولا يُبحث', () {
      final data = synthetic();
      expect(data.search('', sectionId: 'b'), isEmpty);
      expect(data.search('تجريبي', sectionId: 'b'), isEmpty);
      expect(data.search('تجريبي').map((i) => i.id), ['a-1', 'a-2']);
    });

    test('بحث حقيقي بلا تشكيل يجد مدخلات من أقسام مختلفة', () {
      final data = loadFromFile();
      final results = data.search('استخاره');
      expect(results.any((i) => i.sectionId == 'duas'), isTrue);
      final asmaResults = data.search('الرحمن', sectionId: 'asma');
      expect(asmaResults, isNotEmpty);
      expect(asmaResults.first.sectionId, 'asma');
    });
  });

  group('حالة التعذر', () {
    test('التحليل يحفظ الحالة وسبب التعذر', () {
      final section = synthetic().section('b');
      expect(section.status, KnowledgeSectionStatus.underReview);
      expect(section.isAvailable, isFalse);
      expect(section.unavailableReason, contains('سبب تعذر تجريبي'));
      expect(section.items, isEmpty);
    });
  });

  group('الواجهة', () {
    Widget app(KnowledgeData data) =>
        MaterialApp(home: KnowledgePage(dataLoader: () async => data));

    testWidgets('تعرض الأقسام وحالة قيد المراجعة', (tester) async {
      await tester.pumpWidget(app(synthetic()));
      await tester.pumpAndSettle();
      expect(find.text('قسم أول'), findsOneWidget);
      expect(find.text('قسم متعذر'), findsOneWidget);
      expect(find.textContaining('قيد المراجعة'), findsOneWidget);
    });

    testWidgets('فتح قسم متعذر يعرض سبب التعذر بلا محتوى', (tester) async {
      await tester.pumpWidget(app(synthetic()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('قسم متعذر'));
      await tester.pumpAndSettle();
      expect(find.textContaining('سبب تعذر تجريبي'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('فتح قسم متاح ثم مدخل يعرض النص والمرجع والإسناد', (
      tester,
    ) async {
      await tester.pumpWidget(app(synthetic()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('قسم أول'));
      await tester.pumpAndSettle();
      expect(find.text('عنوانٌ فِيهِ الصَّبْرُ'), findsOneWidget);
      await tester.tap(find.text('عنوانٌ فِيهِ الصَّبْرُ'));
      await tester.pumpAndSettle();
      expect(find.textContaining('نَصٌّ تَجْرِيبِيٌّ'), findsOneWidget);
      expect(find.text('مرجع تجريبي 1'), findsOneWidget);
      expect(find.text('Synthetic attribution (MIT)'), findsOneWidget);
    });

    testWidgets('البحث من الصفحة الرئيسية يصفّي النتائج', (tester) async {
      await tester.pumpWidget(app(synthetic()));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'المدرسه');
      await tester.pumpAndSettle();
      expect(find.text('عنوان آخر'), findsOneWidget);
      expect(find.text('قسم أول'), findsNothing);
    });
  });

  group('مراجعة حدود المعرفة', () {
    test('حالة قسم غير available صريحة تبقيه محجوبًا عن البحث', () {
      final data = KnowledgeData.parse(
        jsonEncode({
          'sections': [
            {
              'id': 'x',
              'title': 'قسم بحالة شاذة',
              'status': 'Available',
              'items': [
                {'id': 'x-1', 'title': 'عنوان', 'text': 'نص لا يظهر'},
              ],
            },
          ],
        }),
      );
      expect(data.sections.single.isAvailable, isFalse);
      expect(data.search('عنوان'), isEmpty);
      expect(data.search('', sectionId: 'x'), isEmpty);
    });

    test('تطبيع الأرقام العربية والعلامات القرآنية للبحث', () {
      expect(normalizeKnowledgeText('١٢٣'), '123');
      expect(normalizeKnowledgeText('۱۲۳'), '123');
      expect(normalizeKnowledgeText('كلمة\u06D6'), 'كلمه');
    });

    test('معاينة لا تقطع زوج سوروجيت', () {
      final item = KnowledgeItem(
        id: 'p',
        title: 'عنوان',
        text: '${'أ' * 139}😀${'ب' * 50}',
        sectionId: 's',
        sectionTitle: 'قسم',
      );
      expect(item.preview.contains('\uD83D'), isFalse);
      expect(item.preview.endsWith('…'), isTrue);
    });
  });
}
