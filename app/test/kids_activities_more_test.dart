import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/kids_activities.dart';
import 'package:muaalem_app/kids_page.dart';
import 'package:muaalem_app/quran_data.dart';

/// أنشطة الأطفال الإضافية: كل نص حرفي من المصحف المحلي، وإجابة
/// صحيحة واحدة تثبت آليًا بلا غموض، عبر بذور كثيرة.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<({int surah, int ayah, String text, List<String> words})> kidsAyahs(
    QuranData data,
  ) => [
    for (final surah in kidsSurahs(data))
      for (var ayah = 1; ayah <= surah.ayahCount; ayah++)
        (
          surah: surah.number,
          ayah: ayah,
          text: kidsAyahText(data, surah, ayah),
          words: splitAyahWords(kidsAyahText(data, surah, ayah)),
        ),
  ];

  test(
    'missing word: one option rebuilds the real ayah, middle only',
    () async {
      final data = await QuranData.load();
      final realNormalized = {
        for (final a in kidsAyahs(data)) normalizeArabic(a.text),
      };
      final ids = <String>{};
      for (var seed = 1; seed <= 80; seed++) {
        final activity = missingWordActivity(data, seed: seed)!;
        ids.add(activity.id);
        expect(activity.id.length, lessThanOrEqualTo(120));
        final real = kidsAyahText(
          data,
          data.surah(activity.surahNumber),
          activity.ayah,
        );
        final realWords = splitAyahWords(real);
        expect(realWords.length, inInclusiveRange(4, 8));
        final promptWords = splitAyahWords(activity.prompt);
        expect(promptWords.length, realWords.length);
        final hidden = promptWords.indexOf('…');
        expect(
          hidden,
          inInclusiveRange(1, realWords.length - 2),
          reason: 'seed $seed',
        );
        expect(activity.correctOption, realWords[hidden]);
        // Hidden word occurs once in the ayah (normalized).
        expect(
          realWords
              .where(
                (w) =>
                    normalizeArabic(w) ==
                    normalizeArabic(activity.correctOption),
              )
              .length,
          1,
        );
        expect(activity.options.length, 3);
        expect(
          activity.options.map(normalizeArabic).toSet().length,
          3,
          reason: 'seed $seed',
        );
        var rebuilding = 0;
        for (final option in activity.options) {
          final rebuilt = [...promptWords]..[hidden] = option;
          if (rebuilt.join(' ') == realWords.join(' ')) rebuilding++;
          if (option != activity.correctOption) {
            // Distractor is not in the ayah and makes no real ayah.
            expect(
              realWords.map(normalizeArabic),
              isNot(contains(normalizeArabic(option))),
            );
            expect(
              realNormalized,
              isNot(contains(normalizeArabic(rebuilt.join(' ')))),
              reason: 'seed $seed',
            );
          }
        }
        expect(rebuilding, 1, reason: 'seed $seed');
        final again = missingWordActivity(data, seed: seed)!;
        expect(again.id, activity.id);
        expect(again.options, activity.options);
      }
      expect(ids.length, greaterThan(10));
    },
  );

  test(
    'ayah ending: unique prefix, one option completes a real ayah',
    () async {
      final data = await QuranData.load();
      final ayahs = kidsAyahs(data);
      final realNormalized = {for (final a in ayahs) normalizeArabic(a.text)};
      final ids = <String>{};
      for (var seed = 1; seed <= 80; seed++) {
        final activity = ayahEndingActivity(data, seed: seed)!;
        ids.add(activity.id);
        final real = kidsAyahText(
          data,
          data.surah(activity.surahNumber),
          activity.ayah,
        );
        final realWords = splitAyahWords(real);
        final promptWords = splitAyahWords(activity.prompt);
        expect(promptWords.last, '…');
        final prefix = promptWords.sublist(0, promptWords.length - 1);
        expect(prefix.length, anyOf(2, 3));
        expect(realWords.sublist(0, prefix.length), prefix);
        // The prefix starts no other kids ayah.
        final sharing = ayahs.where(
          (a) =>
              a.words.length > prefix.length &&
              a.words.take(prefix.length).map(normalizeArabic).join(' ') ==
                  prefix.map(normalizeArabic).join(' '),
        );
        expect(sharing.length, 1, reason: 'seed $seed');
        expect([
          ...prefix,
          ...splitAyahWords(activity.correctOption),
        ], realWords);
        expect(
          splitAyahWords(activity.correctOption).length,
          greaterThanOrEqualTo(2),
        );
        expect(activity.options.map(normalizeArabic).toSet().length, 3);
        var completing = 0;
        for (final option in activity.options) {
          final rebuilt = [...prefix, ...splitAyahWords(option)].join(' ');
          if (realNormalized.contains(normalizeArabic(rebuilt))) completing++;
        }
        expect(completing, 1, reason: 'seed $seed');
      }
      expect(ids.length, greaterThan(5));
    },
  );

  test('word memory: exactly one option was in the shown ayah', () async {
    final data = await QuranData.load();
    final mushafWords = <String>{for (final a in kidsAyahs(data)) ...a.words};
    final ids = <String>{};
    for (var seed = 1; seed <= 80; seed++) {
      final activity = wordMemoryActivity(data, seed: seed)!;
      ids.add(activity.id);
      final real = kidsAyahText(
        data,
        data.surah(activity.surahNumber),
        activity.ayah,
      );
      expect(activity.prompt, real);
      final words = splitAyahWords(real);
      expect(words.length, inInclusiveRange(3, 7));
      expect(activity.options.every(mushafWords.contains), isTrue);
      final inAyah = activity.options
          .where((o) => words.map(normalizeArabic).contains(normalizeArabic(o)))
          .toList();
      expect(inAyah, [activity.correctOption], reason: 'seed $seed');
      expect(activity.options.map(normalizeArabic).toSet().length, 3);
    }
    expect(ids.length, greaterThan(10));
  });

  test(
    'repeated word: verbatim surah, exact count, no variant forms',
    () async {
      final data = await QuranData.load();
      final ids = <String>{};
      for (var seed = 1; seed <= 80; seed++) {
        final activity = repeatedWordActivity(data, seed: seed)!;
        ids.add(activity.id);
        expect(activity.ayah, 0); // whole surah, not one ayah
        final surah = data.surah(activity.surahNumber);
        expect(surah.ayahCount, inInclusiveRange(3, 5));
        final texts = [
          for (var a = 1; a <= surah.ayahCount; a++)
            kidsAyahText(data, surah, a),
        ];
        expect(activity.prompt, texts.join('\n'));
        final words = [for (final t in texts) ...splitAyahWords(t)];
        expect(words.length, lessThanOrEqualTo(24));
        final word = activity.promptWord!;
        expect(words, contains(word));
        final exact = words.where((w) => w == word).length;
        final normalized = words
            .where((w) => normalizeArabic(w) == normalizeArabic(word))
            .length;
        expect(exact, greaterThanOrEqualTo(2));
        expect(normalized, exact, reason: 'seed $seed');
        expect(int.parse(activity.correctOption), exact);
        expect(activity.options.toSet().length, 3);
        expect(activity.options.every((o) => int.parse(o) > 0), isTrue);
      }
      expect(ids.length, greaterThanOrEqualTo(3));
    },
  );

  test('surah order: distinct ayahs, shuffled, one correct order', () async {
    final data = await QuranData.load();
    final ids = <String>{};
    for (var seed = 1; seed <= 80; seed++) {
      final activity = surahOrderActivity(data, seed: seed)!;
      ids.add(activity.id);
      // Surah 109 has a repeated ayah text: never offered for ordering.
      expect(activity.surahNumber, isNot(109));
      final surah = data.surah(activity.surahNumber);
      expect(surah.ayahCount, inInclusiveRange(3, 5));
      expect(activity.ayahs, [
        for (var a = 1; a <= surah.ayahCount; a++) kidsAyahText(data, surah, a),
      ]);
      expect(
        activity.ayahs.map(normalizeArabic).toSet().length,
        activity.ayahs.length,
      );
      expect(activity.shuffledIndices.toSet(), {
        for (var i = 0; i < activity.ayahs.length; i++) i,
      });
      expect(
        [for (final i in activity.shuffledIndices) activity.ayahs[i]],
        isNot(activity.ayahs),
        reason: 'seed $seed',
      );
      expect(
        activity.isCorrectOrder([
          for (var i = 0; i < activity.ayahs.length; i++) i,
        ]),
        isTrue,
      );
      expect(activity.isCorrectOrder(activity.shuffledIndices), isFalse);
      expect(activity.isCorrectOrder(const []), isFalse);
      expect(
        activity.isCorrectOrder([
          0,
          0,
          ...List.filled(activity.ayahs.length - 2, 1),
        ]),
        isFalse,
      );
      expect(
        activity.isCorrectOrder([
          activity.ayahs.length,
          for (var i = 1; i < activity.ayahs.length; i++) i,
        ]),
        isFalse,
      );
    }
    expect(ids.length, greaterThanOrEqualTo(4));
  });

  test('new activity ids earn one star each and never remove any', () async {
    final data = await QuranData.load();
    final profile = createKidsProfile();
    final activities = [
      missingWordActivity(data, seed: 1)!,
      ayahEndingActivity(data, seed: 1)!,
      wordMemoryActivity(data, seed: 1)!,
      repeatedWordActivity(data, seed: 1)!,
    ];
    for (final activity in activities) {
      expect(profile.completeActivity(activity.id), 1);
      expect(profile.completeActivity(activity.id), 0);
    }
    final order = surahOrderActivity(data, seed: 1)!;
    expect(profile.completeActivity(order.id), 1);
    expect(profile.completeActivity(order.id), 0);
    expect(profile.stars, 5);
  });

  testWidgets('memory hides only on request; surah order earns a star', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = await QuranData.load();
    final store = MemoryKidsStore(
      KidsState(
        profile: createKidsProfile(nickname: 'نور', approxAge: 7),
        lock: ParentLock()..setPin('2468'),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: KidsPage(store: store, dataLoader: () async => data),
      ),
    );
    await tester.pumpAndSettle();

    for (final title in [
      'الكلمة الناقصة',
      'نهاية الآية',
      'ذاكرة الكلمات',
      'عدّ الكلمة المتكررة',
      'رتّب آيات السورة',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }

    // Word memory (session seed starts at 1): ayah shown, no options,
    // hidden only when the child taps ready; peeking again is free.
    await tester.tap(find.text('ذاكرة الكلمات'));
    await tester.pumpAndSettle();
    final memory = wordMemoryActivity(data, seed: 1)!;
    expect(find.text(memory.prompt), findsOneWidget);
    expect(find.text(memory.correctOption), findsNothing);
    await tester.tap(find.text('أنا جاهز، أخفِ الآية'));
    await tester.pumpAndSettle();
    expect(find.text(memory.prompt), findsNothing);
    final wrong = memory.options.firstWhere((o) => o != memory.correctOption);
    await tester.tap(find.text(wrong));
    await tester.pumpAndSettle();
    expect(find.text('قريب! حاول مرة أخرى'), findsOneWidget);
    expect((await store.load()).profile!.stars, 0);
    await tester.tap(find.text('أظهر الآية من جديد'));
    await tester.pumpAndSettle();
    expect(find.text(memory.prompt), findsOneWidget);
    await tester.tap(find.text('أنا جاهز، أخفِ الآية'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(memory.correctOption));
    await tester.pumpAndSettle();
    expect(find.text('أحسنت! نجمة جديدة لك'), findsOneWidget);
    expect(find.text(memory.prompt), findsOneWidget); // shown again when done
    expect((await store.load()).profile!.stars, 1);

    // Back home, then order a whole short surah.
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('رتّب آيات السورة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('رتّب آيات السورة'));
    await tester.pumpAndSettle();
    final order = surahOrderActivity(data, seed: 1)!;
    for (var i = 0; i < order.ayahs.length; i++) {
      await tester.ensureVisible(find.text(order.ayahs[i]));
      await tester.pumpAndSettle();
      await tester.tap(find.text(order.ayahs[i]));
      await tester.pumpAndSettle();
    }
    expect(find.text('أحسنت! نجمة جديدة لك'), findsOneWidget);
    final profile = (await store.load()).profile!;
    expect(profile.stars, 2);
    expect(profile.completedActivities, contains(order.id));
  });
}
