// بديل البحث الصوتي الصادق (docs/voice-search.md): لا تعرّف كلام
// في التطبيق، بل مطابقة تقريبية لما يشبه نطق الاستعلام المكتوب
// بالأذن أو المُملَى بلوحة مفاتيح النظام، بعد فشل الحرفية فقط،
// موسومة تقريبية في النتيجة والواجهة.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/unified_search.dart';
import 'package:muaalem_app/unified_search_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('foldArabicForDictation', () {
    test('folds ear-confused letters over normal normalization', () {
      expect(foldArabicForDictation('الذِّكْرِ الْحَكِيم'), 'الزكر الحكيم');
      expect(foldArabicForDictation('الصراط المستقيم'), 'السرت المستيم');
      expect(foldArabicForDictation('الضالين'), 'الدلين');
      expect(foldArabicForDictation('شيء'), 'شي');
      expect(foldArabicForDictation('سورة البقرة'), 'سوره البره');
      // ألف خنجرية عثمانية مقابل ألف كاملة إملائية: صورة واحدة.
      expect(
        foldArabicForDictation('ٱلْعَٰلَمِينَ'),
        foldArabicForDictation('العالمين'),
      );
      expect(
        foldArabicForDictation('ٱلرَّحْمَٰنِ'),
        foldArabicForDictation('الرحمان'),
      );
    });

    test('medial alef after و/ف/ب/ك/ل drops unless it starts «ال»', () {
      // الألف الطويلة الوسطى بعد حرف عطف/جر ليست دائمًا ألف «ال»:
      // إبقاؤها في كتاب/باب/فاز كان يمنع التقاء الإملاء بالنص.
      expect(foldArabicForDictation('كتاب'), foldArabicForDictation('كتب'));
      expect(foldArabicForDictation('باب'), foldArabicForDictation('بب'));
      expect(foldArabicForDictation('فاز'), foldArabicForDictation('فز'));
      // لكن ألف «ال» بعد الحرف الملتصق تبقى حتى تحوي الكلمة
      // صورتها بلا حرف العطف (الحكيم داخل والحكيم/بالحكيم).
      expect(
        foldArabicForDictation('والحكيم'),
        contains(foldArabicForDictation('الحكيم')),
      );
      expect(
        foldArabicForDictation('بالحكيم'),
        contains(foldArabicForDictation('الحكيم')),
      );
    });

    test('dictated spelling folds to the same form as the text', () {
      expect(
        foldArabicForDictation('والزكر الحكيم'),
        foldArabicForDictation('وَالذِّكْرِ الْحَكِيمِ'),
      );
      expect(
        foldArabicForDictation('السرات المستايم'),
        foldArabicForDictation('ٱلصِّرَٰطَ ٱلْمُسْتَقِيمَ'),
      );
    });
  });

  group('QuranData approximate fallback', () {
    test('literal match stays literal and is not flagged', () async {
      final data = await QuranData.load();
      final outcome = data.searchDetailed('الحي القيوم');
      expect(outcome.approximate, isFalse);
      expect(outcome.results.first.surah.number, 2);
      expect(outcome.results.first.ayah, 255);
    });

    test('ear-spelled phrase finds the ayah, flagged approximate', () async {
      final data = await QuranData.load();
      // «والزكر» كما تُكتب بالأذن/تُملى، والنص «وَالذِّكْرِ».
      final outcome = data.searchDetailed('والزكر الحكيم');
      expect(outcome.approximate, isTrue);
      expect(
        outcome.results.map((r) => (r.surah.number, r.ayah)),
        contains((3, 58)),
      );
    });

    test('joined dictation (الحمدلله) matches across the space', () async {
      final data = await QuranData.load();
      final outcome = data.searchDetailed('الحمدلله رب العالمين');
      expect(outcome.approximate, isTrue);
      expect(outcome.results.first.surah.number, 1);
      expect(outcome.results.first.ayah, 2);
    });

    test('Egyptian ق/ص/ط spelling finds Al-Fatiha 6', () async {
      final data = await QuranData.load();
      final outcome = data.searchDetailed('السرات المستايم');
      expect(outcome.approximate, isTrue);
      expect(
        outcome.results.map((r) => (r.surah.number, r.ayah)),
        contains((1, 6)),
      );
    });

    test('nonsense stays empty, not approximate noise', () async {
      final data = await QuranData.load();
      final outcome = data.searchDetailed('كلمةلا توجد أبدًا هنا');
      expect(outcome.results, isEmpty);
    });
  });

  group('UnifiedSearchIndex approximate fallback', () {
    SearchEntry entry(String ref, String title, String body) => SearchEntry(
      source: SearchSource.quran,
      ref: ref,
      title: title,
      location: 'موضع $ref',
      displayText: body,
    );

    test('approximate only after literal failure, kind flagged', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('a', 'عنوان', 'ذلك نتلوه عليك من الايات والذكر الحكيم'),
        entry('b', 'آخر', 'نص مختلف تماما عن المطلوب هنا'),
      ]);
      final outcome = index.search('والزكر الحكيم');
      expect(outcome.isApproximate, isTrue);
      expect(outcome.hits.map((h) => h.ref), ['a']);
      expect(outcome.hits.single.kind, MatchKind.approximate);
      expect(outcome.countsBySource[SearchSource.quran], 1);
    });

    test('literal hit anywhere suppresses approximate fallback', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('literal', 'عنوان', 'فيه الزكر كما كتب تماما'),
        entry('approx', 'آخر', 'وفيه الذكر الحكيم'),
      ]);
      final outcome = index.search('الزكر');
      expect(outcome.isApproximate, isFalse);
      expect(outcome.hits.map((h) => h.ref), ['literal']);
    });

    test('joined dictation matches spaced text approximately', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('a', 'عنوان', 'الحمد لله رب العالمين'),
      ]);
      final outcome = index.search('الحمدلله رب العالمين');
      expect(outcome.isApproximate, isTrue);
      expect(outcome.hits.single.ref, 'a');
    });

    test('scattered folded terms match below phrase tier', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('scattered', 'عنوان', 'الذكر في أول النص والحكيم في آخره'),
        entry('phrase', 'عنوان', 'فيه الذكر الحكيم معا'),
      ]);
      final outcome = index.search('الزكر الحكيم');
      expect(outcome.isApproximate, isTrue);
      expect(outcome.hits.map((h) => h.ref), ['phrase', 'scattered']);
    });

    test('short folded query never floods (قل ← ال)', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('a', 'عنوان', 'الله نور السماوات والارض'),
      ]);
      final outcome = index.search('قل');
      expect(outcome.hits, isEmpty);
      expect(outcome.isApproximate, isFalse);
    });

    test('unchanged single nonsense word returns empty', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('a', 'عنوان', 'نص طويل فيه كلمات كثيرة'),
      ]);
      expect(index.search('كتابخ').hits, isEmpty);
    });

    test('source filter applies to approximate results and counts', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('a', 'عنوان', 'فيه الذكر الحكيم'),
      ]);
      final outcome = index.search(
        'الزكر الحكيم',
        sources: {SearchSource.hadith},
      );
      expect(outcome.hits, isEmpty);
      expect(outcome.countsBySource[SearchSource.quran], 1);
      expect(outcome.isApproximate, isFalse);
    });
  });

  group('UnifiedSearchPage dictation honesty', () {
    testWidgets('helper text and approximate notice are shown', (tester) async {
      final index = UnifiedSearchIndex.fromEntries([
        SearchEntry(
          source: SearchSource.quran,
          ref: 'quran:3:58',
          title: 'سورة آل عمران — الآية 58',
          location: 'الجزء 3 — صفحة المصحف 57',
          displayText: 'ذلك نتلوه عليك من الايات والذكر الحكيم',
        ),
      ]);
      await tester.pumpWidget(
        MaterialApp(home: UnifiedSearchPage(index: index)),
      );
      await tester.pump();
      // إرشاد إملاء لوحة المفاتيح مع نفي تسجيل/تعرّف التطبيق.
      expect(find.textContaining('لوحة مفاتيح جهازك'), findsOneWidget);
      expect(find.textContaining('لا يسجّل صوتك'), findsOneWidget);
      // إفصاح: إملاء لوحة المفاتيح قد يعالج الصوت خارج الجهاز.
      expect(find.textContaining('خارج الجهاز'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'والزكر الحكيم');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.textContaining('نتائج تقريبية'), findsOneWidget);
      expect(find.textContaining('مطابقة تقريبية'), findsOneWidget);
      expect(find.textContaining('سورة آل عمران'), findsOneWidget);
    });

    testWidgets('literal search shows no approximate notice', (tester) async {
      final index = UnifiedSearchIndex.fromEntries([
        SearchEntry(
          source: SearchSource.quran,
          ref: 'quran:3:58',
          title: 'سورة آل عمران — الآية 58',
          location: 'الجزء 3 — صفحة المصحف 57',
          displayText: 'ذلك نتلوه عليك من الايات والذكر الحكيم',
        ),
      ]);
      await tester.pumpWidget(
        MaterialApp(home: UnifiedSearchPage(index: index)),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'الذكر الحكيم');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.textContaining('نتائج تقريبية'), findsNothing);
      expect(find.textContaining('سورة آل عمران'), findsOneWidget);
    });
  });
}
