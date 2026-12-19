import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/kids_page.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('profile creation', () {
    test('nickname and age are optional', () {
      final bare = createKidsProfile();
      expect(bare.nickname, '');
      expect(bare.approxAge, isNull);
      expect(bare.stars, 0);

      final named = createKidsProfile(nickname: '  نور  ', approxAge: 7);
      expect(named.nickname, 'نور');
      expect(named.approxAge, 7);
    });

    test('rejects out-of-range age and overlong nickname', () {
      expect(() => createKidsProfile(approxAge: 2), throwsArgumentError);
      expect(() => createKidsProfile(approxAge: 18), throwsArgumentError);
      expect(() => createKidsProfile(nickname: 'ا' * 31), throwsArgumentError);
    });
  });

  group('stars only increase', () {
    test('awardStars ignores zero and negative amounts', () {
      final profile = createKidsProfile();
      expect(profile.awardStars(3), 3);
      expect(profile.awardStars(0), 3);
      expect(profile.awardStars(-5), 3);
      expect(profile.stars, 3);
    });

    test('completing ayahs earns stars; repeats never remove any', () async {
      final data = await QuranData.load();
      final kawthar = data.surah(108); // 3 ayahs in the real mushaf
      final profile = createKidsProfile();

      expect(profile.completeAyah(kawthar, 1), 1);
      expect(profile.stars, 1);
      // Repeat: no extra star, and certainly no loss.
      expect(profile.completeAyah(kawthar, 1), 0);
      expect(profile.stars, 1);
      // Out of range: nothing changes.
      expect(profile.completeAyah(kawthar, 99), 0);
      expect(profile.stars, 1);

      expect(profile.completeAyah(kawthar, 2), 1);
      // Last ayah completes the surah: 1 + 2 bonus.
      expect(profile.completeAyah(kawthar, 3), 3);
      expect(profile.stars, 5);
      expect(profile.completedSurahs, contains(108));
    });

    test('corrupt negative stars in JSON are clamped to zero', () {
      final state = KidsState.decode(
        jsonEncode({
          'v': 1,
          'profile': {'nickname': '', 'approxAge': null, 'stars': -10},
          'lock': {'salt': null, 'hash': null},
        }),
      );
      expect(state.profile!.stars, 0);
    });
  });

  group('parent PIN lock', () {
    test('accepts the correct PIN and rejects wrong ones', () {
      final lock = ParentLock()..setPin('2468');
      expect(lock.hasPin, isTrue);
      expect(lock.verify('2468'), isTrue);
      expect(lock.verify('2469'), isFalse);
      expect(lock.verify(''), isFalse);
      expect(lock.verify('abcd'), isFalse);
    });

    test('stores only a salted hash, never the plain PIN', () {
      final a = ParentLock()..setPin('1357');
      final b = ParentLock()..setPin('1357');
      expect(a.hashHex, isNot(contains('1357')));
      expect(a.saltHex, isNotNull);
      // Same PIN, different salt -> different hash.
      expect(a.hashHex, isNot(b.hashHex));
      final encoded = KidsState(profile: createKidsProfile(), lock: a).encode();
      expect(encoded, isNot(contains('1357')));
    });

    test('rejects malformed PINs', () {
      expect(() => ParentLock().setPin('123'), throwsArgumentError);
      expect(() => ParentLock().setPin('123456789'), throwsArgumentError);
      expect(() => ParentLock().setPin('12a4'), throwsArgumentError);
    });

    test('sha256 matches known FIPS vectors', () {
      expect(
        sha256Hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        sha256Hex(const []),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });
  });

  group('real mushaf data', () {
    test('kids surahs come from the bundled Tanzil data', () async {
      final data = await QuranData.load();
      final surahs = kidsSurahs(data);
      expect(surahs.map((s) => s.number), kidsSurahNumbers);
      for (final surah in surahs) {
        // Same object content as the mushaf layer: real names and verses.
        expect(surah.name, data.surah(surah.number).name);
        expect(surah.verses, data.surah(surah.number).verses);
        expect(surah.ayahCount, lessThanOrEqualTo(11));
        expect(surah.verses.every((v) => v.trim().isNotEmpty), isTrue);
      }
      // Al-Ikhlas has 4 ayahs in the real data.
      expect(data.surah(112).ayahCount, 4);
    });

    test('completion exercise hides the real last word', () async {
      final data = await QuranData.load();
      final ikhlas = data.surah(112);
      final exercise = completionExercise(data, ikhlas, 1)!;
      final realWords = splitAyahWords(kidsAyahText(data, ikhlas, 1));
      expect(exercise.correctWord, realWords.last);
      expect(exercise.prompt, contains(realWords.first));
      expect(exercise.prompt, isNot(contains(realWords.last)));
      expect(exercise.options.length, 3);
      expect(exercise.options.toSet().length, 3);
      expect(exercise.isCorrect(exercise.correctIndex), isTrue);
    });

    test('bismillah merged into ayah 1 is stripped for kids display', () async {
      final data = await QuranData.load();
      final ikhlas = data.surah(112);
      // The raw Tanzil verse really does carry the bismillah prefix.
      expect(ikhlas.verses[0], startsWith(data.surah(1).verses[0]));
      final shown = kidsAyahText(data, ikhlas, 1);
      expect(shown, isNot(startsWith(data.surah(1).verses[0])));
      expect(ikhlas.verses[0], endsWith(shown));
      // Al-Fatiha ayah 1 IS the bismillah: untouched.
      expect(kidsAyahText(data, data.surah(1), 1), data.surah(1).verses[0]);
      // Later ayahs untouched.
      expect(kidsAyahText(data, ikhlas, 2), ikhlas.verses[1]);
    });

    test('shadda-spelled bismillah of 95 and 97 is stripped too', () async {
      final data = await QuranData.load();
      final canonicalFirst = splitAyahWords(data.surah(1).verses[0]).first;
      for (final n in [95, 97]) {
        final surah = data.surah(n);
        // The data really does spell the first word differently
        // (extra shadda), so a literal prefix match would miss it.
        expect(splitAyahWords(surah.verses[0]).first, isNot(canonicalFirst));
        final shown = kidsAyahText(data, surah, 1);
        expect(
          splitAyahWords(shown).length,
          splitAyahWords(surah.verses[0]).length - 4,
        );
        expect(surah.verses[0], endsWith(shown));
        expect(shown, isNot(contains(canonicalFirst)));
      }
      // At-Tawba has no bismillah prefix: ayah 1 untouched.
      expect(kidsAyahText(data, data.surah(9), 1), data.surah(9).verses[0]);
      // Every surah: exactly the 4 bismillah words come off ayah 1,
      // except Al-Fatiha (it IS ayah 1) and At-Tawba (none).
      for (var n = 1; n <= 114; n++) {
        final surah = data.surah(n);
        final raw = splitAyahWords(surah.verses[0]).length;
        final shown = splitAyahWords(kidsAyahText(data, surah, 1)).length;
        expect(shown, (n == 1 || n == 9) ? raw : raw - 4, reason: 'surah $n');
      }
    });

    test('masked ayah hides some words but keeps the first as a cue', () async {
      final data = await QuranData.load();
      final text = data.surah(1).verses[1];
      final masked = maskedAyah(text);
      final words = splitAyahWords(text);
      expect(masked, startsWith(words.first));
      expect(masked, contains('…'));
      expect(splitAyahWords(masked).length, words.length);
    });
  });

  group('local JSON persistence', () {
    test('round-trips profile, stars and lock through the store', () async {
      final store = MemoryKidsStore();
      final state = KidsState(
        profile: createKidsProfile(nickname: 'سارة', approxAge: 6)
          ..awardStars(4),
        lock: ParentLock()..setPin('9753'),
      );
      await store.save(state);
      final loaded = await store.load();
      expect(loaded.isSetUp, isTrue);
      expect(loaded.profile!.nickname, 'سارة');
      expect(loaded.profile!.approxAge, 6);
      expect(loaded.profile!.stars, 4);
      expect(loaded.lock.verify('9753'), isTrue);
      expect(loaded.lock.verify('9754'), isFalse);
    });

    test('shared-prefs store persists under its own key', () async {
      SharedPreferences.setMockInitialValues({});
      final store = SharedPrefsKidsStore();
      expect((await store.load()).isSetUp, isFalse);
      await store.save(
        KidsState(
          profile: createKidsProfile(nickname: 'يوسف'),
          lock: ParentLock()..setPin('1122'),
        ),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('isghaa.kids.v1'), isNotNull);
      expect((await store.load()).profile!.nickname, 'يوسف');
    });

    test('corrupt JSON decodes to an empty, unlocked state', () {
      expect(KidsState.decode('not json').isSetUp, isFalse);
      expect(KidsState.decode(null).profile, isNull);
    });
  });

  testWidgets('kids home shows big surah cards; wrong PIN cannot exit', (
    tester,
  ) async {
    // Tall surface so big kid cards/options are fully on screen.
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = await QuranData.load();
    final store = MemoryKidsStore(
      KidsState(
        profile: createKidsProfile(nickname: 'نور', approxAge: 7),
        lock: ParentLock()..setPin('2468'),
      ),
    );
    // Host page pushes kids mode like the real drawer does.
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        KidsPage(store: store, dataLoader: () async => data),
                  ),
                ),
                child: const Text('افتح وضع الأطفال'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('افتح وضع الأطفال'));
    await tester.pumpAndSettle();

    expect(find.text('أهلًا نور'), findsOneWidget);
    expect(find.text('سورة ${data.surah(1).name}'), findsOneWidget);
    expect(find.text('نجمة تشجيع'), findsOneWidget);

    // Open Al-Fatiha (first card, no scrolling needed).
    await tester.tap(find.text('سورة ${data.surah(1).name}'));
    await tester.pumpAndSettle();
    // Real ayah text from the mushaf is on screen.
    expect(find.text(data.surah(1).verses[0]), findsOneWidget);

    // Complete-the-ayah exercise: correct answer earns a star.
    await tester.tap(find.text('أكمل الآية').first);
    await tester.pumpAndSettle();
    final exercise = completionExercise(data, data.surah(1), 1)!;
    await tester.ensureVisible(find.text(exercise.correctWord).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(exercise.correctWord).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('أحسنت'), findsOneWidget);
    expect((await store.load()).profile!.stars, 1);

    // Wrong parent PIN: stays in kids mode.
    await tester.tap(find.byIcon(Icons.lock_outline));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0000');
    await tester.tap(find.text('تأكيد'));
    await tester.pumpAndSettle();
    expect(find.textContaining('الرقم غير صحيح'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    // Still inside kids mode after cancelling.
    expect(find.byType(KidsPage), findsOneWidget);

    // Correct parent PIN exits back to the host page.
    await tester.tap(find.byIcon(Icons.lock_outline));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2468');
    await tester.tap(find.text('تأكيد'));
    await tester.pumpAndSettle();
    expect(find.byType(KidsPage), findsNothing);
    expect(find.text('افتح وضع الأطفال'), findsOneWidget);
  });
}
