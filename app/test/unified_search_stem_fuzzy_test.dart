// جذور عربية خفيفة وتصحيح إملائي في البحث الموحّد
// (docs/unified-search.md): تجريد محافظ لا يخلط معاني مختلفة،
// وترتيب حرفي فوق صيغة الكلمة فوق التقريبي، والتقريبي موسوم
// ولا يظهر إلا عند غياب مطابقة أدق في كل المصادر.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/unified_search.dart';
import 'package:muaalem_app/unified_search_page.dart';

double _medianMs(List<Duration> runs) {
  final sorted = [...runs]..sort();
  return sorted[sorted.length ~/ 2].inMicroseconds / 1000;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('lightArabicStem', () {
    test('strips article, clitics, plurals and pronouns to one stem', () {
      for (final word in [
        'الكتاب',
        'والكتاب',
        'بالكتاب',
        'للكتاب',
        'كتابها',
        'كتابي',
        'كتابك',
        'كتابان',
      ]) {
        expect(lightArabicStem(word), 'كتاب', reason: word);
      }
      for (final word in [
        'المسلم',
        'مسلمون',
        'مسلمين',
        'المسلمون',
        'المسلمات',
        'ومسلمون',
      ]) {
        expect(lightArabicStem(word), 'مسلم', reason: word);
      }
      expect(lightArabicStem('المومنين'), 'مومن'); // المؤمنين مطبّعة
      expect(lightArabicStem('بالنيات'), 'نيات');
      expect(lightArabicStem('الاعمال'), 'اعمال');
      expect(lightArabicStem('القيوم'), 'قيوم');
      expect(lightArabicStem('الحي'), 'حي');
      expect(lightArabicStem('والحج'), 'حج');
      expect(lightArabicStem('وقالوا'), 'قال');
      expect(lightArabicStem('قلبي'), 'قلب');
      expect(lightArabicStem('علمنا'), 'علم');
    });

    test('conservative: does not collapse different meanings', () {
      // لا سوابق مضارعة/اشتقاق: يوسف وتحريم وإسلام ثابتة.
      expect(lightArabicStem('يوسف'), 'يوسف');
      expect(lightArabicStem('تحريم'), 'تحريم');
      expect(lightArabicStem('اسلام'), 'اسلام');
      expect(lightArabicStem('ايمان'), 'ايمان');
      // مثنى بشرط أشد: إنسان ورمضان لا ينهاران.
      expect(lightArabicStem('انسان'), 'انسان');
      expect(lightArabicStem('رمضان'), 'رمضان');
      // هاء التأنيث لا تُحذف: مدرسة ليست مدرّسًا.
      expect(lightArabicStem('مدرسه'), 'مدرسه');
      expect(lightArabicStem('مدرسه'), isNot(lightArabicStem('مدرس')));
      // ب/ك الأصليتان بشرط أشد: كتاب وبحار ثابتتان.
      expect(lightArabicStem('كتاب'), 'كتاب');
      expect(lightArabicStem('بحار'), 'بحار');
      expect(lightArabicStem('بحارها'), 'بحار');
      expect(lightArabicStem('لسانها'), 'لسان');
      // لا انهيار جمع/مثنى على أسماء ثابتة.
      expect(lightArabicStem('الدين'), 'دين');
      expect(lightArabicStem('اليقين'), 'يقين');
      expect(lightArabicStem('الرحمن'), 'رحمن');
      expect(lightArabicStem('القران'), 'قران');
      expect(lightArabicStem('بالنيات'), 'نيات');
      // محمية: لا انهيار على له/ذين/أن.
      expect(lightArabicStem('الله'), 'الله');
      expect(lightArabicStem('والله'), 'الله');
      expect(lightArabicStem('بالله'), 'الله');
      expect(lightArabicStem('اللهم'), 'اللهم');
      expect(lightArabicStem('الذين'), 'الذين');
      expect(lightArabicStem('والذين'), 'الذين');
      expect(lightArabicStem('الان'), 'الان');
      // قصير/غير عربي كما هو.
      expect(lightArabicStem('حج'), 'حج');
      expect(lightArabicStem('baqarah'), 'baqarah');
      expect(lightArabicStem('255'), '255');
    });
  });

  group('tier ranking on synthetic entries', () {
    SearchEntry entry(String ref, String body, {String title = 'عنوان'}) =>
        SearchEntry(
          source: SearchSource.knowledge,
          ref: ref,
          title: title,
          location: 'موضع $ref',
          displayText: body,
        );

    test('literal exact above stem, fuzzy suppressed by both', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('stem', 'هذا كتاب نافع'),
        entry('exact', 'هذا الكتاب نافع'),
        entry('fuzzy', 'هذا الكتات نافع'),
      ]);
      final outcome = index.search('الكتاب');
      expect(outcome.hits.map((h) => h.ref).toList(), ['exact', 'stem']);
      expect(outcome.hits.map((h) => h.kind).toList(), [
        MatchKind.exact,
        MatchKind.stem,
      ]);
      expect(outcome.isApproximate, isFalse);
    });

    test('stem finds plural/pronoun forms of the query word', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('plural', 'مسلمين حاضرون اليوم'),
        entry('pronoun', 'كتابها على الطاولة'),
        entry('other', 'نص آخر تماما'),
      ]);
      // المسلمون لا ترد حرفيًا؛ مسلمين بصيغة الكلمة نفسها.
      final muslim = index.search('المسلمون');
      expect(muslim.hits.map((h) => h.ref), ['plural']);
      expect(muslim.hits.single.kind, MatchKind.stem);
      final book = index.search('الكتاب');
      expect(book.hits.map((h) => h.ref), ['pronoun']);
      expect(book.hits.single.kind, MatchKind.stem);
    });

    test('multi-term: one stem term puts whole hit in stem tier', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('literal', 'الكتاب الجديد وصل'),
        entry('stem', 'كتاب وجديد وصل'),
      ]);
      // «الكتاب» حرفية في الأول فقط؛ الثاني يطابق بصيغة الكلمة.
      final outcome = index.search('الكتاب الجديد');
      expect(outcome.hits.map((h) => h.ref).toList(), ['literal', 'stem']);
      expect(outcome.hits.last.kind, MatchKind.stem);
    });

    test('typo correction only when no literal or stem match', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('correct', 'البحر الواسع العميق'),
      ]);
      final typo = index.search('البحر الواسعع');
      expect(typo.isApproximate, isTrue);
      expect(typo.hits.single.ref, 'correct');
      expect(typo.hits.single.kind, MatchKind.approximate);

      // وجود الحرفي/الصيغة يمنع التقريبي.
      final stemmed = index.search('واسع');
      expect(stemmed.isApproximate, isFalse);
      expect(stemmed.hits.single.kind, MatchKind.partial);
    });

    test('transposed letters are one edit (كاتب ← كتاب)', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('book', 'هذا كتاب نافع'),
      ]);
      final outcome = index.search('كاتب');
      expect(outcome.isApproximate, isTrue);
      expect(outcome.hits.single.ref, 'book');
    });

    test('numbers and short words are never fuzzy-corrected', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('ayah', 'الآية 255 من السورة'),
        entry('heart', 'قلب سليم'),
      ]);
      // 256 ليست تصحيحًا لـ255.
      expect(index.search('256').hits, isEmpty);
      // كلمة قصيرة بخطأ لا تُصحح.
      expect(index.search('قلخ').hits, isEmpty);
      // لكن خطأ في كلمة أطول يصحح إلى القصيرة الصحيحة.
      final outcome = index.search('قلبب');
      expect(outcome.isApproximate, isTrue);
      expect(outcome.hits.single.ref, 'heart');
    });

    test('distance two only for long words with same first letter', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('long', 'المستقيم طريق واضح'),
        entry('people', 'القوم حاضرون'),
      ]);
      // المستقييم: حرف زائد في كلمة طويلة.
      expect(index.search('المستقييم').hits.single.ref, 'long');
      // القيووم على مسافة 2 من القوم: لا تُعرض.
      expect(index.search('القيووم').hits, isEmpty);
    });
  });

  group('real local data', () {
    late UnifiedSearchIndex index;

    setUpAll(() async {
      index = await UnifiedSearchIndex.load();
      debugPrint(
        'stem/fuzzy: entries=${index.entryCount} '
        'vocab=${index.vocabularySize} '
        'stemVocab=${index.stemVocabularySize} '
        'build=${index.buildElapsed.inMicroseconds / 1000}ms',
      );
    });

    test('الحي القيوم stays Al-Baqarah 255 first, exact', () {
      final outcome = index.search('الحي القيوم');
      expect(outcome.hits.first.ref, 'quran:2:255');
      expect(outcome.hits.first.kind, MatchKind.exact);
      expect(outcome.isApproximate, isFalse);
      // طبقة صيغة الكلمة تحت الحرفي لا فوقه أبدًا.
      final kinds = outcome.hits.map((h) => h.kind.index).toList();
      expect(kinds, orderedEquals([...kinds]..sort()));
    });

    test('typo الحي القيووم finds Al-Baqarah 255, flagged approximate', () {
      final outcome = index.search('الحي القيووم');
      expect(outcome.isApproximate, isTrue);
      expect(outcome.hits.first.ref, 'quran:2:255');
      expect(outcome.hits.first.kind, MatchKind.approximate);
    });

    test('stem tier adds word forms below literal for المسلم', () {
      final outcome = index.search('المسلم', limit: 500);
      expect(outcome.hits.first.kind, MatchKind.exact);
      expect(
        outcome.hits.any((h) => h.kind == MatchKind.stem),
        isTrue,
        reason: 'مسلمون/مسلمين بصيغة الكلمة',
      );
      final kinds = outcome.hits.map((h) => h.kind.index).toList();
      expect(kinds, orderedEquals([...kinds]..sort()));
      expect(outcome.isApproximate, isFalse);
    });

    test('common word الله: literal first, no approximate flood', () {
      final outcome = index.search('الله', limit: 500);
      expect(outcome.isApproximate, isFalse);
      expect(outcome.hits.first.kind, MatchKind.exact);
      expect(outcome.totalMatches, greaterThan(1000));
    });

    test('stem and typo searches stay within the declared bound', () {
      for (final query in [
        'الله',
        'الحي القيوم',
        'المسلم',
        'الحي القيووم',
        'الرحمن الرحييم',
        'الصلاة الزكاة الصيام الحج',
      ]) {
        final coldWatch = Stopwatch()..start();
        final cold = index.search(query);
        coldWatch.stop();
        final warm = <Duration>[];
        for (var i = 0; i < 9; i++) {
          final watch = Stopwatch()..start();
          index.search(query);
          watch.stop();
          warm.add(watch.elapsed);
        }
        debugPrint(
          'BENCH "$query" cold=${coldWatch.elapsed.inMicroseconds / 1000}ms '
          'warmMedian=${_medianMs(warm)}ms total=${cold.totalMatches} '
          'approx=${cold.isApproximate} '
          'top=${cold.hits.isEmpty ? '-' : cold.hits.first.ref}',
        );
        expect(_medianMs(warm), lessThan(1000), reason: 'query: $query');
      }
    });
  });

  group('UnifiedSearchPage stem/fuzzy honesty', () {
    SearchEntry entry(String ref, String body) => SearchEntry(
      source: SearchSource.quran,
      ref: ref,
      title: 'عنوان $ref',
      location: 'موضع $ref',
      displayText: body,
    );

    testWidgets('stem-only results carry notice and kind label', (
      tester,
    ) async {
      final index = UnifiedSearchIndex.fromEntries([
        entry('a', 'مسلمين حاضرون اليوم'),
      ]);
      await tester.pumpWidget(
        MaterialApp(home: UnifiedSearchPage(index: index)),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'المسلمون');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.textContaining('بصيغة أخرى للكلمة'), findsOneWidget);
      expect(find.textContaining('مطابقة بصيغة الكلمة'), findsOneWidget);
    });

    testWidgets('typo results carry approximate notice and label', (
      tester,
    ) async {
      final index = UnifiedSearchIndex.fromEntries([
        entry('a', 'البحر الواسع العميق'),
      ]);
      await tester.pumpWidget(
        MaterialApp(home: UnifiedSearchPage(index: index)),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'البحر الواسعع');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.textContaining('نتائج تقريبية'), findsOneWidget);
      expect(find.textContaining('مطابقة تقريبية'), findsOneWidget);
    });
  });
}
