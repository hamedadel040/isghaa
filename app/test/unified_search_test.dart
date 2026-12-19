import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/unified_search.dart';
import 'package:muaalem_app/unified_search_page.dart';

/// حدود أداء معلنة على البيانات الحقيقية الكاملة (نحو 13 ألف مدخل):
/// بناء الفهرس مرة واحدة، وكل بحث شامل بعدها. الحدود واسعة عمدًا
/// لتثبت على أجهزة بطيئة، والقياس الفعلي يُطبع في مخرجات الاختبار.
const buildBound = Duration(seconds: 10);
const searchBound = Duration(milliseconds: 1000);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('normalizeSearchText', () {
    test('strips tashkeel and unifies alef/ya/ta marbuta forms', () {
      expect(normalizeSearchText('ٱلْحَمْدُ لِلَّهِ'), 'الحمد لله');
      expect(normalizeSearchText('إِنَّمَا الأَعْمَالُ'), 'انما الاعمال');
      expect(normalizeSearchText('موسىٰ'), 'موسي');
      expect(normalizeSearchText('سورة البقرة'), 'سوره البقره');
      expect(normalizeSearchText('المؤمنون'), 'المومنون');
    });

    test('digits, punctuation and ligatures fold to searchable text', () {
      expect(normalizeSearchText('الآية ٢٥٥'), 'الايه 255');
      expect(normalizeSearchText('بالنيات، وإنما'), 'بالنيات وانما');
      expect(normalizeSearchText('ﷲ'), 'الله');
      expect(normalizeSearchText('  كلمة   أخرى  '), 'كلمه اخري');
    });
  });

  group('ranking on synthetic entries', () {
    SearchEntry entry(String ref, String title, String body) => SearchEntry(
      source: SearchSource.knowledge,
      ref: ref,
      title: title,
      location: 'موضع $ref',
      displayText: body,
    );

    test('exact beats prefix beats partial beats scattered terms', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('scattered', 'أ', 'تفاح أخضر وحلو المذاق'),
        entry('partial', 'ب', 'المذاقتفاح حلوالمذاق'),
        entry('prefix', 'ج', 'تفاح حلوة المذاق'),
        entry('exact', 'د', 'تفاح حلو'),
      ]);
      final outcome = index.search('تفاح حلو');
      expect(outcome.hits.map((h) => h.ref).toList(), [
        'exact',
        'prefix',
        'partial',
        'scattered',
      ]);
      expect(outcome.hits.map((h) => h.kind).toList(), [
        MatchKind.exact,
        MatchKind.prefix,
        MatchKind.partial,
        MatchKind.partial,
      ]);
      expect(outcome.totalMatches, 4);
    });

    test('single-term prefix beats substring', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('inside', 'أ', 'الاستكتاب مطلوب'),
        entry('start', 'ب', 'كتاب جديد'),
        entry('whole', 'ج', 'هذا كتاب'),
      ]);
      final outcome = index.search('كتا');
      expect(outcome.hits.map((h) => h.ref).toList(), [
        'start',
        'whole',
        'inside',
      ]);
      expect(outcome.hits.first.kind, MatchKind.prefix);
      expect(outcome.hits.last.kind, MatchKind.partial);
    });

    test('title match outranks body match of same kind', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('body', 'عنوان آخر', 'النحو سهل'),
        entry('title', 'النحو', 'شرح مطول'),
      ]);
      expect(index.search('النحو').hits.first.ref, 'title');
    });

    test('limit caps hits but total and counts stay complete', () {
      final index = UnifiedSearchIndex.fromEntries([
        for (var i = 0; i < 30; i++) entry('e$i', 'عنوان $i', 'كلمة مشتركة'),
      ]);
      final outcome = index.search('مشتركة', limit: 5);
      expect(outcome.hits.length, 5);
      expect(outcome.totalMatches, 30);
      expect(outcome.countsBySource[SearchSource.knowledge], 30);
      expect(outcome.hasMore, isTrue);
    });

    test('empty and one-letter queries return nothing', () {
      final index = UnifiedSearchIndex.fromEntries([
        entry('a', 'عنوان', 'نص طويل'),
      ]);
      expect(index.search('').hits, isEmpty);
      expect(index.search('  ').hits, isEmpty);
      expect(index.search('ن').hits, isEmpty);
    });
  });

  group('real local data', () {
    late UnifiedSearchIndex index;

    setUpAll(() async {
      index = await UnifiedSearchIndex.load();
      debugPrint(
        'unified search: ${index.entryCount} entries, '
        'vocab ${index.vocabularySize}, postings ${index.postingCount}, '
        'build ${index.buildElapsed.inMilliseconds}ms, '
        'counts ${index.entryCountsBySource}',
      );
    });

    test('index covers all six sources with no failures', () {
      expect(index.failedSources, isEmpty);
      final counts = index.entryCountsBySource;
      for (final source in SearchSource.values) {
        expect(counts[source], greaterThan(0), reason: source.labelAr);
      }
      // 6236 آية + 114 سورة، ومثلها تفسيرًا.
      expect(counts[SearchSource.quran], 6236 + 114);
      expect(counts[SearchSource.tafsir], 6236);
      expect(index.buildElapsed, lessThan(buildBound));
    });

    test('Ayat al-Kursi phrase tops with Al-Baqarah 255', () {
      final outcome = index.search('الحي القيوم');
      expect(outcome.hits, isNotEmpty);
      final top = outcome.hits.first;
      expect(top.source, SearchSource.quran);
      expect(top.ref, 'quran:2:255');
      expect(top.entry.surahNumber, 2);
      expect(top.entry.ayahNumber, 255);
      expect(top.location, contains('الجزء 3'));
      expect(top.location, contains('صفحة المصحف 42'));
      expect(top.kind, MatchKind.exact);
      // نفس العبارة في الأذكار (آية الكرسي) مصنفة بمصدرها أيضًا.
      expect(outcome.countsBySource[SearchSource.adhkar], greaterThan(0));
    });

    test('diacritized query matches the same ayah', () {
      final outcome = index.search('ٱلْحَيُّ ٱلْقَيُّومُ');
      expect(outcome.hits.first.ref, 'quran:2:255');
    });

    test('surah name returns the surah entry, not every ayah', () {
      final outcome = index.search('البقرة', sources: {SearchSource.quran});
      expect(outcome.hits.first.ref, 'quran:surah:2');
      expect(
        outcome.hits.where((h) => h.ref.startsWith('quran:2:')).length,
        lessThan(20),
      );
    });

    test('known hadith phrase finds Nawawi 1 first among hadith', () {
      final outcome = index.search(
        'إنما الأعمال بالنيات',
        sources: {SearchSource.hadith},
      );
      expect(outcome.hits, isNotEmpty);
      expect(outcome.hits.first.ref, 'hadith:nawawi-1');
      expect(outcome.hits.first.title, contains('الأربعون النووية'));
      expect(outcome.hits.first.kind, MatchKind.exact);
      expect(outcome.countsBySource[SearchSource.hadith], outcome.totalMatches);
    });

    test('known dhikr phrase finds adhkar entries', () {
      final outcome = index.search(
        'سبحان الله وبحمده',
        sources: {SearchSource.adhkar},
      );
      expect(outcome.hits, isNotEmpty);
      expect(
        outcome.hits.every((h) => h.source == SearchSource.adhkar),
        isTrue,
      );
      expect(outcome.hits.first.location, contains('التكرار'));
    });

    test('source filter restricts hits to that source only', () {
      final outcome = index.search(
        'الله',
        sources: {SearchSource.tajweed},
        limit: 20,
      );
      expect(outcome.hits, isNotEmpty);
      expect(
        outcome.hits.every((h) => h.source == SearchSource.tajweed),
        isTrue,
      );
      expect(
        outcome.totalMatches,
        outcome.countsBySource[SearchSource.tajweed],
      );
      // العدّ لكل مصدر يُحسب قبل الفلتر، فشرائح الفلترة صادقة.
      expect(outcome.countsBySource[SearchSource.quran], greaterThan(0));
    });

    test('tafsir hit carries attribution and precise location', () async {
      final tafsir = await TafsirData.load();
      // عبارة مشتقة من نص التفسير نفسه في البيانات، لا من الذاكرة.
      final words = normalizeSearchText(tafsir.tafsirFor(2, 255)!)
          .split(' ')
          .where((w) => w.length >= 4)
          .toList();
      final phrase = words.sublist(2, 5).join(' ');
      final outcome = index.search(phrase, sources: {SearchSource.tafsir});
      final hit = outcome.hits.firstWhere(
        (h) => h.ref == 'tafsir:2:255',
        orElse: () => throw StateError('tafsir:2:255 not in $phrase results'),
      );
      expect(hit.entry.attribution, isNotNull);
      expect(hit.entry.attribution, isNotEmpty);
      expect(hit.location, contains('التفسير الميسر'));
    });

    test('knowledge phrase derived from data finds its item', () async {
      final knowledge = await KnowledgeData.load();
      final section = knowledge.sections.firstWhere((s) => s.isAvailable);
      final item = section.items.firstWhere((i) => i.text.length > 400);
      final words = normalizeSearchText(item.text)
          .split(' ')
          .where((w) => w.length >= 5)
          .toList();
      final phrase = words.sublist(10, 14).join(' ');
      final outcome = index.search(
        phrase,
        sources: {SearchSource.knowledge},
        limit: 50,
      );
      expect(outcome.hits.map((h) => h.ref), contains('knowledge:${item.id}'));
    });

    test('tajweed lesson title finds the lesson entry', () {
      final outcome = index.search(
        'أحكام الميم الساكنة',
        sources: {SearchSource.tajweed},
      );
      expect(outcome.hits, isNotEmpty);
      expect(outcome.hits.first.ref, startsWith('tajweed:lesson:'));
      expect(outcome.hits.first.location, contains('درس تجويد'));
    });

    test('common word respects limit and reports total', () {
      final outcome = index.search('الله', limit: 10);
      expect(outcome.hits.length, 10);
      expect(outcome.totalMatches, greaterThan(1000));
      expect(outcome.hasMore, isTrue);
    });

    test('full-corpus searches stay within the declared bound', () {
      // أسوأ الحالات: كلمة شائعة جدًا (آلاف المطابقات وفرزها)،
      // عبارة دقيقة، وكلمات متفرقة تفرض فحص AND على كل مدخل.
      for (final query in [
        'الله',
        'الحي القيوم',
        'إنما الأعمال بالنيات',
        'الصلاة الزكاة الصيام الحج',
        'كلمةلا توجد أبدًا في أي مصدر',
      ]) {
        final outcome = index.search(query);
        debugPrint(
          'search "$query": ${outcome.elapsed.inMicroseconds / 1000}ms, '
          '${outcome.totalMatches} matches',
        );
        expect(outcome.elapsed, lessThan(searchBound), reason: 'query: $query');
      }
    });
  });

  group('UnifiedSearchPage', () {
    late UnifiedSearchIndex index;

    setUpAll(() async {
      index = await UnifiedSearchIndex.load();
    });

    testWidgets('searches RTL, shows classified hit, filters by source', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(home: UnifiedSearchPage(index: index)),
      );
      await tester.pump();
      expect(find.text('البحث الموحّد'), findsOneWidget);
      // شاشة البداية تعرض المصادر بعدّ مداخلها.
      expect(find.text('القرآن الكريم'), findsWidgets);

      await tester.enterText(find.byType(TextField), 'الحي القيوم');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.textContaining('سورة البقرة — الآية 255'), findsOneWidget);
      expect(find.textContaining('صفحة المصحف 42'), findsOneWidget);

      // فلترة بالحديث تخفي نتيجة المصحف.
      final hadithChip = find.ancestor(
        of: find.textContaining('الحديث ('),
        matching: find.byType(ChoiceChip),
      );
      await tester.ensureVisible(hadithChip);
      await tester.pumpAndSettle();
      await tester.tap(hadithChip);
      await tester.pump();
      expect(find.textContaining('سورة البقرة — الآية 255'), findsNothing);
      expect(find.textContaining('لا نتائج'), findsOneWidget);
    });

    testWidgets('tapping a hit opens its full text sheet', (tester) async {
      SearchHit? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: UnifiedSearchPage(
            index: index,
            onOpenHit: (hit) => opened = hit,
          ),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'إنما الأعمال بالنيات');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      final title = find.textContaining('حديث رقم 1').first;
      await tester.ensureVisible(title);
      await tester.pumpAndSettle();
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(find.text('فتح في موضعه'), findsOneWidget);
      await tester.tap(find.text('فتح في موضعه'));
      await tester.pumpAndSettle();
      expect(opened?.ref, 'hadith:nawawi-1');
    });
  });
}
