import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/mutashabihat.dart';
import 'package:muaalem_app/quran_data.dart';

// All expectations below were derived from the bundled mushaf data
// itself (assets/quran/quran.json), not from memory: e.g. the ayah
// at 55:13 is the most repeated ayah in the data (31 occurrences),
// and 18:81 / 2:282 were verified by brute force over all 6236
// ayahs to have no match anywhere near the default threshold
// (true best scores ≈0.18 and ≈0.14).

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late MutashabihatIndex index;
  late Duration buildTime;

  setUpAll(() async {
    data = await QuranData.load();
    final watch = Stopwatch()..start();
    index = MutashabihatIndex.build(data);
    buildTime = watch.elapsed;
  });

  test('index covers the whole mushaf with a documented size', () {
    expect(index.ayahCount, 6236);
    // Measured on the bundled data: ~46k distinct grams (word
    // bigrams plus short-ayah unigrams) and ~75k ayah references,
    // built in memory from quran.json — no extra asset shipped.
    expect(index.gramCount, inInclusiveRange(40000, 50000));
    expect(index.postingCount, inInclusiveRange(65000, 80000));
    // ignore: avoid_print
    print(
      'mutashabihat index: ${index.gramCount} grams, '
      '${index.postingCount} postings, built in '
      '${buildTime.inMilliseconds}ms',
    );
    expect(buildTime, lessThan(const Duration(seconds: 5)));
  });

  test('repeated refrain ayah finds all its identical matches', () {
    // 55:13 occurs 31 times in the data, so 30 identical matches.
    final matches = index.similarTo(55, 13, limit: 50);
    final identical = matches.where((m) => m.isIdentical).toList();
    expect(identical.length, 30);
    expect(matches.first.score, 1.0);
    expect(matches.first.similarityPercent, 100);
    for (final match in identical) {
      expect(match.surah.number, 55);
      expect(match.ayah, isNot(13)); // never returns the ayah itself
      expect(match.onlyInSource, isEmpty);
      expect(match.onlyInMatch, isEmpty);
      expect(match.text, data.surah(55).verses[match.ayah - 1]);
    }
    // Default limit caps the list for display.
    expect(index.similarTo(55, 13).length, 20);
  });

  test('near-duplicate ayah appears with score, prefix and diff', () {
    // In the data, 7:61 and 7:67 share their opening and most words
    // (combined score ≈0.78, 4 shared opening words).
    final matches = index.similarTo(7, 61);
    final match = matches.where((m) => m.surah.number == 7 && m.ayah == 67);
    expect(match, hasLength(1));
    final m = match.single;
    expect(m.score, inInclusiveRange(0.7, 0.85));
    expect(m.sequenceSimilarity, greaterThan(0.8));
    expect(m.commonPrefixWords, 4);
    expect(m.isIdentical, isFalse);
    expect(m.onlyInSource, isNotEmpty);
    expect(m.onlyInMatch, isNotEmpty);
    // أرقام الواجهة العربية مشرقية.
    expect(m.locationLabel, contains('٦٧'));
    // Results are sorted best-first and all clear the threshold.
    for (var i = 0; i < matches.length; i++) {
      expect(matches[i].score, greaterThanOrEqualTo(0.55));
      if (i > 0) {
        expect(matches[i].score, lessThanOrEqualTo(matches[i - 1].score));
      }
    }
  });

  test('unique ayahs return nothing above the threshold', () {
    // Brute-force verified against the whole data: best possible
    // scores ≈0.18 (18:81) and ≈0.14 (2:282, the longest ayah).
    expect(index.similarTo(18, 81), isEmpty);
    expect(index.similarTo(18, 81, threshold: 0.3), isEmpty);
    expect(index.similarTo(2, 282), isEmpty);
  });

  test('threshold is adjustable', () {
    bool has767(List<MutashabihMatch> ms) =>
        ms.any((m) => m.surah.number == 7 && m.ayah == 67);
    expect(has767(index.similarTo(7, 61, threshold: 0.7)), isTrue);
    expect(has767(index.similarTo(7, 61, threshold: 0.9)), isFalse);
    // A stricter threshold never returns more than a looser one.
    expect(
      index.similarTo(55, 13, threshold: 0.99, limit: 50).length,
      lessThanOrEqualTo(index.similarTo(55, 13, limit: 50).length),
    );
  });

  test('query is fast even for the longest ayah', () {
    final watch = Stopwatch()..start();
    index.similarTo(2, 282);
    index.similarTo(55, 13, limit: 50);
    index.similarTo(7, 61);
    watch.stop();
    // ignore: avoid_print
    print('3 mutashabihat queries: ${watch.elapsedMilliseconds}ms');
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('background-isolate load builds the same index', () async {
    final background = await MutashabihatIndex.loadInBackground();
    expect(background.gramCount, index.gramCount);
    expect(background.postingCount, index.postingCount);
    expect(background.similarTo(55, 13).first.score, 1.0);
  });

  test('invalid references throw', () {
    expect(() => index.similarTo(0, 1), throwsArgumentError);
    expect(() => index.similarTo(115, 1), throwsArgumentError);
    expect(() => index.similarTo(1, 8), throwsArgumentError);
    expect(() => index.similarTo(2, 0), throwsArgumentError);
    expect(() => index.similarTo(1, 1, threshold: -0.1), throwsArgumentError);
    expect(() => index.similarTo(1, 1, threshold: 1.1), throwsArgumentError);
    expect(
      () => index.similarTo(1, 1, threshold: double.nan),
      throwsArgumentError,
    );
    expect(() => index.similarTo(1, 1, limit: 0), throwsArgumentError);
    // Oversized limit is capped, not an error and not unbounded work.
    expect(index.similarTo(55, 13, limit: 100000).length, 30);
  });

  testWidgets('list widget shows location, percent and empty state', (
    tester,
  ) async {
    final matches = index.similarTo(7, 61);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: MutashabihatList(matches: matches)),
        ),
      ),
    );
    expect(find.textContaining('سورة'), findsWidgets);
    expect(find.textContaining('٪'), findsWidgets);

    await tester.pumpWidget(
      const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: MutashabihatList(matches: [])),
        ),
      ),
    );
    expect(find.text('لا متشابهات قريبة لهذه الآية'), findsOneWidget);
  });
}
