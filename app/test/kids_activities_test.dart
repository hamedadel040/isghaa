import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/kids_activities.dart';
import 'package:muaalem_app/kids_page.dart';
import 'package:muaalem_app/quran_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('generated activities come only from local data', () {
    test(
      'letter activity: exactly one option starts with the letter',
      () async {
        final data = await QuranData.load();
        final mushafWords = <String>{
          for (final surah in kidsSurahs(data))
            for (var a = 1; a <= surah.ayahCount; a++)
              ...splitAyahWords(kidsAyahText(data, surah, a)),
        };
        for (var seed = 1; seed <= 50; seed++) {
          final activity = letterStartActivity(data, seed: seed)!;
          expect(activity.options.length, 3);
          expect(activity.options.toSet().length, 3);
          // Every option is a verbatim mushaf word from the kids surahs.
          expect(activity.options.every(mushafWords.contains), isTrue);
          final starting = activity.options
              .where(
                (w) =>
                    String.fromCharCode(normalizeArabic(w).runes.first) ==
                    activity.prompt,
              )
              .toList();
          expect(starting, [activity.correctOption], reason: 'seed $seed');
          // Deterministic: same seed, same activity.
          final again = letterStartActivity(data, seed: seed)!;
          expect(again.id, activity.id);
          expect(again.options, activity.options);
        }
      },
    );

    test('word-find activity: exactly one option matches the prompt', () async {
      final data = await QuranData.load();
      for (var seed = 1; seed <= 50; seed++) {
        final activity = wordFindActivity(data, seed: seed)!;
        expect(activity.correctOption, activity.prompt);
        expect(
          activity.options
              .where(
                (w) => normalizeArabic(w) == normalizeArabic(activity.prompt),
              )
              .length,
          1,
          reason: 'seed $seed',
        );
        // The prompt really occurs in its stated source ayah.
        final source = kidsAyahText(
          data,
          data.surah(activity.surahNumber),
          activity.ayah,
        );
        expect(splitAyahWords(source), contains(activity.prompt));
      }
    });

    test('word-count activity counts the real ayah words', () async {
      final data = await QuranData.load();
      for (var seed = 1; seed <= 50; seed++) {
        final activity = wordCountActivity(data, seed: seed)!;
        final real = kidsAyahText(
          data,
          data.surah(activity.surahNumber),
          activity.ayah,
        );
        expect(activity.prompt, real);
        expect(
          int.parse(activity.correctOption),
          splitAyahWords(real).length,
          reason: 'seed $seed',
        );
        expect(activity.options.toSet().length, 3);
        expect(activity.options.every((o) => int.parse(o) > 0), isTrue);
      }
      // The correct count is not always the smallest option.
      final correctIsSmallest =
          [
            for (var seed = 1; seed <= 50; seed++)
              wordCountActivity(data, seed: seed)!,
          ].where(
            (a) =>
                int.parse(a.correctOption) ==
                a.options.map(int.parse).reduce((x, y) => x < y ? x : y),
          );
      expect(correctIsSmallest.length, lessThan(50));
    });

    test('order activity shuffles a real short ayah', () async {
      final data = await QuranData.load();
      for (var seed = 1; seed <= 50; seed++) {
        final activity = ayahOrderActivity(data, seed: seed)!;
        final real = splitAyahWords(
          kidsAyahText(data, data.surah(activity.surahNumber), activity.ayah),
        );
        expect(activity.words, real);
        expect(activity.words.length, inInclusiveRange(3, 6));
        expect(activity.shuffledIndices.toSet(), {
          for (var i = 0; i < real.length; i++) i,
        });
        // Display order differs from the correct sequence.
        expect(
          [for (final i in activity.shuffledIndices) activity.words[i]]
              .join(' '),
          isNot(activity.words.join(' ')),
          reason: 'seed $seed',
        );
        expect(
          activity.isCorrectOrder([for (var i = 0; i < real.length; i++) i]),
          isTrue,
        );
        expect(activity.isCorrectOrder(activity.shuffledIndices), isFalse);
        expect(activity.isCorrectOrder(const []), isFalse);
        expect(
          activity.isCorrectOrder([0, 0, ...List.filled(real.length - 2, 1)]),
          isFalse,
        );
      }
    });

    test('short adhkar are verbatim, deduplicated and within limits', () async {
      final adhkar = await AdhkarData.load();
      final items = kidsShortAdhkar(adhkar);
      expect(items, isNotEmpty);
      final byId = <String, Dhikr>{
        for (final category in adhkar.categories)
          for (final dhikr in category.items) dhikr.id: dhikr,
      };
      final ids = <String>{};
      for (final item in items) {
        expect(ids.add(item.dhikr.id), isTrue, reason: 'duplicate id');
        // Verbatim from the bundled asset: same text, repeat, reference.
        final source = byId[item.dhikr.id]!;
        expect(item.dhikr.text, source.text);
        expect(item.dhikr.repeat, source.repeat);
        expect(item.dhikr.reference, source.reference);
        expect(item.dhikr.repeat, inInclusiveRange(1, kidsDhikrMaxRepeat));
        expect(
          splitAyahWords(item.dhikr.text).length,
          lessThanOrEqualTo(kidsDhikrMaxWords),
        );
      }
      // A long/high-repeat dhikr stays out of the activity, unmodified
      // in its own section (mechanical filter, never an edit).
      final excluded = byId.values.where(
        (d) =>
            d.repeat > kidsDhikrMaxRepeat ||
            splitAyahWords(d.text).length > kidsDhikrMaxWords,
      );
      expect(excluded, isNotEmpty);
      expect(
        items
            .map((i) => i.dhikr.id)
            .toSet()
            .intersection(excluded.map((d) => d.id).toSet()),
        isEmpty,
      );
    });
  });

  group('activity stars', () {
    test('first completion earns one star; repeats never remove any', () {
      final profile = createKidsProfile();
      expect(profile.completeActivity('letter:112:1:x'), 1);
      expect(profile.stars, 1);
      expect(profile.completeActivity('letter:112:1:x'), 0);
      expect(profile.stars, 1);
      expect(profile.completeActivity(''), 0);
      expect(profile.completeActivity('x' * 121), 0);
      expect(profile.stars, 1);
    });

    test('completed activities persist; legacy profiles still load', () {
      final state = KidsState(
        profile: createKidsProfile()..completeActivity('dhikr:dua-1'),
        lock: ParentLock()..setPin('2468'),
      );
      final loaded = KidsState.decode(state.encode());
      expect(loaded.profile!.completedActivities, {'dhikr:dua-1'});
      expect(loaded.profile!.stars, 1);

      // Profile saved before activities existed: no field at all.
      final legacy = KidsState.decode(
        jsonEncode({
          'v': 1,
          'profile': {'nickname': '', 'approxAge': null, 'stars': 2},
          'lock': {'salt': null, 'hash': null},
        }),
      );
      expect(legacy.profile!.completedActivities, isEmpty);
      expect(legacy.profile!.stars, 2);
    });
  });

  testWidgets('activity flow: gentle retry, star once, dhikr counter', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = await QuranData.load();
    final adhkar = await AdhkarData.load();
    final store = MemoryKidsStore(
      KidsState(
        profile: createKidsProfile(nickname: 'نور', approxAge: 7),
        lock: ParentLock()..setPin('2468'),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: KidsPage(
          store: store,
          dataLoader: () async => data,
          adhkarLoader: () async => adhkar,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Activities section is on the kids home, above the surahs.
    expect(find.text('أنشطة ممتعة'), findsOneWidget);
    expect(find.text('حرف وكلمة'), findsOneWidget);
    expect(find.text('عدّاد ذكر قصير'), findsOneWidget);

    // Letter activity (session seed starts at 1).
    await tester.tap(find.text('حرف وكلمة'));
    await tester.pumpAndSettle();
    final letter = letterStartActivity(data, seed: 1)!;
    expect(find.text('أي كلمة تبدأ بحرف ${letter.prompt}؟'), findsOneWidget);
    final wrong = letter.options.firstWhere((o) => o != letter.correctOption);
    await tester.tap(find.text(wrong));
    await tester.pumpAndSettle();
    expect(find.text('قريب! حاول مرة أخرى'), findsOneWidget);
    expect((await store.load()).profile!.stars, 0);

    await tester.tap(find.text(letter.correctOption));
    await tester.pumpAndSettle();
    expect(find.text('أحسنت! نجمة جديدة لك'), findsOneWidget);
    expect((await store.load()).profile!.stars, 1);

    // Back home, then the short-dhikr counter.
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عدّاد ذكر قصير'));
    await tester.pumpAndSettle();
    final item = kidsShortAdhkar(adhkar).first;
    await tester.tap(find.text(item.dhikr.text).first);
    await tester.pumpAndSettle();
    expect(find.text('0 / ${item.dhikr.repeat}'), findsOneWidget);
    for (var i = 0; i < item.dhikr.repeat; i++) {
      await tester.tap(find.text('اضغط للعدّ'));
      await tester.pumpAndSettle();
    }
    expect(find.text('أحسنت! نجمة جديدة لك'), findsOneWidget);
    final profile = (await store.load()).profile!;
    expect(profile.stars, 2);
    expect(profile.completedActivities, contains(item.id));

    // Parent PIN still gates exit from inside an activity.
    await tester.tap(find.byIcon(Icons.lock_outline));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0000');
    await tester.tap(find.text('تأكيد'));
    await tester.pumpAndSettle();
    expect(find.textContaining('الرقم غير صحيح'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.byType(KidsPage), findsOneWidget);
  });

  testWidgets('adhkar load failure hides only the dhikr activity', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = await QuranData.load();
    final store = MemoryKidsStore(
      KidsState(
        profile: createKidsProfile(),
        lock: ParentLock()..setPin('2468'),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: KidsPage(
          store: store,
          dataLoader: () async => data,
          adhkarLoader: () async => throw StateError('asset missing'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('حرف وكلمة'), findsOneWidget);
    expect(find.text('عدّاد ذكر قصير'), findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
  });
}
