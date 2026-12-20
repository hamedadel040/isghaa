// مراجعة طبقة المجمع (حديث/تفسير/تجويد/معرفة/بحث موحد وربط
// الأخطاء بالدروس): عيوب حقيقية أُصلحت، ببيانات اصطناعية فقط —
// لا نصوص دينية ولا درجات حديث من عندنا.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/knowledge.dart';
// normalizeArabic هنا هي نسخة الحديث (تطوي الأرقام المشرقية)؛
// نسخة المصحف بنفس الاسم تُخفى حتى لا يتعارض الاستيراد.
import 'package:muaalem_app/quran_data.dart' hide normalizeArabic;
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/tafsir_page.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/unified_search.dart';

Map<String, dynamic> hadithJson({Object? number = 1}) => {
  'source': {
    'name': 'Synthetic',
    'url': 'https://example.invalid/h',
    'license': 'Synthetic',
    'attribution': 'Synthetic https://example.invalid/h',
  },
  'categories': [
    {
      'id': 'a',
      'title': 'مجموعة تجريبية',
      'items': [
        {'id': 'a-1', 'number': number, 'text': 'نص تجريبي أول'},
        {'id': 'a-2', 'number': 2, 'text': 'نص تجريبي ثانٍ'},
      ],
    },
  ],
};

Map<String, dynamic> knowledgeJson({
  String status = 'available',
  String? attribution = 'Synthetic attribution',
  List<Object?> items = const [
    {'id': 'a-1', 'title': 'عنوان تجريبي', 'text': 'نص تجريبي'},
  ],
}) => {
  'sections': [
    {
      'id': 'a',
      'title': 'قسم تجريبي',
      'status': status,
      'attribution': ?attribution,
      'items': items,
    },
  ],
};

TafsirData syntheticTafsir() => TafsirData.parse(
  jsonEncode({
    'source': {
      'title': 'عنوان تجريبي',
      'publisher': 'ناشر تجريبي',
      'source': 'SyntheticEnc',
      'key': 'synthetic_key',
      'version': '9.9',
      'url': 'https://example.invalid/synthetic_key',
      'attribution': 'عنوان تجريبي — SyntheticEnc — 9.9',
    },
    'surahs': [
      for (var n = 1; n <= 114; n++)
        {
          'n': n,
          'verses': [
            for (var v = 1; v <= hafsAyahCounts[n - 1]; v++)
              'تفسير تجريبي $n-$v',
          ],
        },
    ],
  }),
);

void main() {
  group('تقدم التجويد', () {
    test('الأفضل بالنسبة لا بالعدد الخام عند تغير عدد التمارين', () {
      final progress = TajweedProgress();
      progress.recordAttempt('x', 5, 5);
      progress.recordAttempt('x', 6, 20);
      expect(progress.of('x').bestCorrect, 5);
      expect(progress.of('x').bestTotal, 5);
      expect(progress.of('x').bestFraction, 1);
      // نسبة أعلى بمجموع أصغر تفوز أيضًا.
      progress.recordAttempt('y', 18, 20);
      progress.recordAttempt('y', 10, 10);
      expect(progress.of('y').bestFraction, 1);
      // تساوي النسبة: المجموع الأكبر.
      progress.recordAttempt('z', 1, 2);
      progress.recordAttempt('z', 2, 4);
      expect(progress.of('z').bestTotal, 4);
    });

    test('نتيجة مستحيلة لا تُسجَّل ولا تفسد الحفظ', () {
      final progress = TajweedProgress();
      progress.recordAttempt('x', 15, 10);
      progress.recordAttempt('x', -1, 4);
      progress.recordAttempt('x', 0, 0);
      expect(progress.of('x').attempts, 0);
      expect(progress.isCompleted('x'), isFalse);
      progress.recordAttempt('x', 3, 4);
      final restored = TajweedProgress.decode(progress.encode());
      expect(restored.of('x').bestCorrect, 3);
    });

    test('كل نوع خطأ له درس أساسي موجود يعالجه في البيانات الحقيقية', () {
      final data = TajweedData.parse(File(tajweedAssetPath).readAsStringSync());
      for (final type in TajweedErrorType.values) {
        final lesson = data.lessonForErrorCode(type.code);
        expect(lesson, isNotNull, reason: type.code);
        expect(lesson!.errorTypes, contains(type), reason: type.code);
        expect(data.lessonsForErrorType(type).first.id, type.lessonId);
      }
      expect(data.lessonForErrorCode('unknown_code'), isNull);
    });

    test('بيانات ينقصها درس نوع خطأ تُرفض بدل ربط صامت مكسور', () {
      final raw = jsonDecode(
        File(tajweedAssetPath).readAsStringSync(),
      ) as Map<String, dynamic>;
      (raw['lessons'] as List).removeWhere(
        (lesson) => (lesson as Map)['id'] == 'makharij',
      );
      expect(() => TajweedData.parse(jsonEncode(raw)), throwsFormatException);
    });
  });

  group('المعرفة: إغلاق آمن وتحقق بنية', () {
    test('قسم قيد المراجعة لا يُسترجع بمعرف ولا يُحسب', () {
      final data = KnowledgeData.parse(
        jsonEncode(knowledgeJson(status: 'underReview')),
      );
      expect(data.byId('a-1'), isNull);
      expect(data.totalCount, 0);
      expect(data.search('تجريبي'), isEmpty);
    });

    test('قسم متاح بلا إسناد أو بلا مداخل يُرفض', () {
      expect(
        () => KnowledgeData.parse(jsonEncode(knowledgeJson(attribution: null))),
        throwsFormatException,
      );
      expect(
        () => KnowledgeData.parse(jsonEncode(knowledgeJson(items: const []))),
        throwsFormatException,
      );
    });

    test('معرفات مكررة ومدخل ناقص وأنواع شاذة تُرفض بـFormatException', () {
      expect(
        () => KnowledgeData.parse(
          jsonEncode(
            knowledgeJson(
              items: const [
                {'id': 'a-1', 'title': 'أ', 'text': 'نص'},
                {'id': 'a-1', 'title': 'ب', 'text': 'نص'},
              ],
            ),
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => KnowledgeData.parse(
          jsonEncode(
            knowledgeJson(
              items: const [
                {'id': 'a-1', 'title': 'أ', 'text': '  '},
              ],
            ),
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => KnowledgeData.parse('{"sections": 5}'),
        throwsFormatException,
      );
      expect(() => KnowledgeData.parse('[]'), throwsFormatException);
    });
  });

  group('الحديث: بحث ومعاينة وتحقق', () {
    test('بحث برقم عربي مشرقي يطابق رقم الحديث', () {
      final data = HadithData.parse(jsonEncode(hadithJson()));
      expect(data.search('٢').map((h) => h.id), ['a-2']);
      expect(normalizeArabic('١٢٣'), '123');
      expect(normalizeArabic('۱۲۳'), '123');
    });

    test('معاينة لا تقطع زوج سوروجيت', () {
      final hadith = Hadith(
        id: 'a-1',
        number: 1,
        text: '${'أ' * 139}😀${'ب' * 50}',
        categoryId: 'a',
        categoryTitle: 'مجموعة',
      );
      expect(hadith.preview.contains('\uD83D'), isFalse);
      expect(hadith.preview.endsWith('…'), isTrue);
    });

    test('رقم كسري يُرفض بدل اقتطاعه لرقم لم ينشره المصدر', () {
      expect(
        () => HadithData.parse(jsonEncode(hadithJson(number: 1.5))),
        throwsFormatException,
      );
    });
  });

  group('التفسير: تحقق وواجهة', () {
    test('أنواع شاذة تُرفض بـFormatException لا TypeError', () {
      expect(() => TafsirData.parse('[]'), throwsFormatException);
      expect(() => TafsirData.parse('{"surahs": []}'), throwsFormatException);
      final bad = jsonDecode(
        jsonEncode({
          'source': {
            'title': 'عنوان تجريبي',
            'publisher': 'ناشر تجريبي',
            'source': 'SyntheticEnc',
            'key': 'synthetic_key',
            'version': '9.9',
            'url': 'https://example.invalid/synthetic_key',
            'attribution': 'عنوان تجريبي — SyntheticEnc — 9.9',
          },
          'surahs': [
            for (var n = 1; n <= 114; n++)
              {
                'n': n,
                'verses': n == 3 ? [42] : ['تفسير تجريبي'],
              },
          ],
        }),
      );
      expect(() => TafsirData.parse(jsonEncode(bad)), throwsFormatException);
    });

    testWidgets('صفحة التفسير تحصر آية ابتدائية خارج النطاق', (tester) async {
      final data = syntheticTafsir();
      await tester.pumpWidget(
        MaterialApp(home: TafsirPage(surah: 112, ayah: 999, data: data)),
      );
      await tester.pumpAndSettle();
      expect(find.text('٤ / ٤'), findsOneWidget);
      expect(find.text('تفسير تجريبي 112-4'), findsOneWidget);
      await tester.tap(find.text('الآية السابقة'));
      await tester.pumpAndSettle();
      expect(find.text('٣ / ٤'), findsOneWidget);
    });
  });

  group('البحث الموحد', () {
    test('مقتطف بلا موضع مطابقة لا يقطع زوج سوروجيت', () {
      // المطابقة في العنوان فقط، فالمقتطف يُقص من بداية نص طويل
      // يقع زوج سوروجيت عند حد القص تمامًا.
      final index = UnifiedSearchIndex.fromEntries([
        SearchEntry(
          source: SearchSource.knowledge,
          ref: 'knowledge:x',
          title: 'كلمةمميزة',
          location: 'قسم تجريبي',
          displayText: '${'أ' * 219}😀${'ب' * 60}',
        ),
      ]);
      final outcome = index.search('كلمةمميزة');
      expect(outcome.hits, hasLength(1));
      expect(outcome.hits.single.snippet.contains('\uD83D'), isFalse);
      expect(outcome.hits.single.snippet.endsWith('…'), isTrue);
    });

    test('قسم معرفة قيد المراجعة لا يدخل الفهرس أصلًا', () {
      final knowledge = KnowledgeData.parse(
        jsonEncode(knowledgeJson(status: 'underReview')),
      );
      final index = UnifiedSearchIndex.fromData(knowledgeData: knowledge);
      expect(index.entryCount, 0);
      expect(index.search('تجريبي').totalMatches, 0);
    });
  });
}
