// Kids safety/robustness regressions: nickname bidi controls, star
// cap surviving reload, canonical salvage keys, uppercase parent
// lock hex, dhikr dedupe order, and the PIN delay surviving
// cancel/reopen. All content fixtures come from the app's own
// bundled data; nothing here is invented religious content.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/kids_activities.dart';
import 'package:muaalem_app/kids_page.dart';
import 'package:muaalem_app/quran_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Assets load once in real async (setUpAll): a first load inside
  // testWidgets' FakeAsync zone never completes.
  late QuranData quran;
  late AdhkarData adhkar;
  setUpAll(() async {
    quran = await QuranData.load();
    adhkar = await AdhkarData.load();
  });

  group('kids profile invariants', () {
    test('nickname drops bidi controls and never splits a surrogate', () {
      final profile = KidsProfile(nickname: '\u202Eنور\u2066');
      expect(profile.nickname, 'نور');
      profile.nickname = '${'a' * 29}😀bbbbb';
      expect(profile.nickname.runes.length, 30);
      expect(profile.nickname.endsWith('😀'), isTrue);
    });

    test('approx age outside 3..17 is null on every write path', () {
      expect(KidsProfile(approxAge: 2).approxAge, isNull);
      expect(KidsProfile(approxAge: 18).approxAge, isNull);
      final profile = KidsProfile(approxAge: 7)..approxAge = 99;
      expect(profile.approxAge, isNull);
      profile.approxAge = 12;
      expect(profile.approxAge, 12);
    });

    test('stars are capped so they never decrease across reload', () {
      expect(
        KidsProfile(stars: KidsProfile.maxStars + 5).stars,
        KidsProfile.maxStars,
      );
      final profile = KidsProfile()..awardStars(1 << 62);
      expect(profile.stars, KidsProfile.maxStars);
      final restored = KidsState.decode(KidsState(profile: profile).encode());
      expect(restored.profile!.stars, KidsProfile.maxStars);
    });

    test('salvage keeps only canonical ayah keys and activity ids', () {
      final profile = KidsProfile.fromJson({
        'completedAyahs': ['001:1', '1:01', '+1:1', ' 1:1', '1:1', '112:1'],
        'completedActivities': [' dhikr:x ', 'a b', 'ok:id'],
      })!;
      expect(profile.completedAyahs, {'1:1', '112:1'});
      expect(profile.completedActivities, {'dhikr:x', 'ok:id'});
      // An id salvage would drop cannot earn a star in memory either.
      expect(profile.completeActivity('a b'), 0);
      expect(profile.completeActivity(' dhikr:x '), 0);
    });

    test('uppercase salt/hash lock still verifies the parent PIN', () {
      final lock = ParentLock()..setPin('2468');
      final json = lock.toJson();
      final restored = ParentLock.fromJson({
        'salt': (json['salt']! as String).toUpperCase(),
        'hash': (json['hash']! as String).toUpperCase(),
        'iterations': json['iterations'],
      });
      expect(restored.hasPin, isTrue);
      expect(restored.verify('2468'), isTrue);
      expect(restored.verify('1357'), isFalse);
    });
  });

  test('dhikr dedupe: ineligible first copy hides no eligible one', () {
    final eligible = kidsShortAdhkar(adhkar).first;
    // Same verbatim dhikr in two categories; the first copy's repeat
    // is over the kids limit, the second is the real one.
    final synthetic = AdhkarData(
      categories: [
        AdhkarCategory(
          id: 'first',
          title: eligible.categoryTitle,
          items: [
            Dhikr(
              id: eligible.dhikr.id,
              text: eligible.dhikr.text,
              repeat: kidsDhikrMaxRepeat + 1,
              reference: eligible.dhikr.reference,
            ),
          ],
        ),
        AdhkarCategory(
          id: 'second',
          title: eligible.categoryTitle,
          items: [eligible.dhikr],
        ),
      ],
    );
    final result = kidsShortAdhkar(synthetic);
    expect(result, hasLength(1));
    expect(result.single.dhikr.repeat, eligible.dhikr.repeat);
    expect(result.single.dhikr.text, eligible.dhikr.text);
  });

  testWidgets('PIN delay survives cancel and reopen', (tester) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryKidsStore(
      KidsState(
        profile: createKidsProfile(nickname: 'نور'),
        lock: ParentLock()..setPin('2468'),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => KidsPage(
                      store: store,
                      dataLoader: () async => quran,
                      adhkarLoader: () async => adhkar,
                    ),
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
    expect(find.byType(KidsPage), findsOneWidget);

    // Three wrong attempts arm the 2s delay.
    await tester.tap(find.byIcon(Icons.lock_outline));
    await tester.pumpAndSettle();
    for (var attempt = 0; attempt < 3; attempt++) {
      await tester.enterText(find.byType(TextField), '1357');
      await tester.tap(find.text('تأكيد'));
      await tester.pump();
    }
    // Cancel and reopen inside the delay: even the correct PIN is
    // not verified yet.
    await tester.tap(find.text('إلغاء'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byIcon(Icons.lock_outline));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField), '2468');
    await tester.tap(find.text('تأكيد'));
    await tester.pump();
    expect(find.byType(KidsPage), findsOneWidget);
    expect(find.textContaining('الرقم غير صحيح'), findsOneWidget);

    // After the delay the same correct PIN exits.
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.text('تأكيد'));
    await tester.pumpAndSettle();
    expect(find.byType(KidsPage), findsNothing);
  });

  group('persisted PIN guard', () {
    test('failures and lock end survive encode/decode', () {
      final until = DateTime(2026, 12, 20, 12).millisecondsSinceEpoch;
      final state = KidsState(pinFailures: 4, pinLockedUntilMs: until);
      final restored = KidsState.decode(state.encode());
      expect(restored.pinFailures, 4);
      expect(restored.pinLockedUntilMs, until);
      expect(KidsState.isValidEncoded(state.encode()), isTrue);
      // No failures: the pre-guard shape, byte for byte in keys.
      expect(KidsState().encode(), isNot(contains('pinGuard')));
    });

    test('remaining wait is capped and needs 3 failures', () {
      final now = DateTime(2026, 12, 20, 12);
      final far = KidsState(
        pinFailures: 9,
        pinLockedUntilMs: now
            .add(const Duration(days: 365))
            .millisecondsSinceEpoch,
      );
      expect(far.pinLockRemaining(now), KidsState.maxPinLockDelay);
      final two = KidsState(
        pinFailures: 2,
        pinLockedUntilMs: now
            .add(const Duration(seconds: 20))
            .millisecondsSinceEpoch,
      );
      expect(two.pinLockRemaining(now), Duration.zero);
      final expired = KidsState(
        pinFailures: 5,
        pinLockedUntilMs: now
            .subtract(const Duration(seconds: 1))
            .millisecondsSinceEpoch,
      );
      expect(expired.pinLockRemaining(now), Duration.zero);
    });

    test('salvage clamps a fabricated guard; strict backup rejects it', () {
      const raw =
          '{"v":1,"profile":null,"lock":{"salt":null,"hash":null},'
          '"pinGuard":{"failures":999999,"lockedUntilMs":-5}}';
      final salvaged = KidsState.decode(raw);
      expect(salvaged.pinFailures, KidsState.maxPinFailures);
      expect(salvaged.pinLockedUntilMs, isNull);
      expect(KidsState.isValidEncoded(raw), isFalse);
      const badType =
          '{"v":1,"profile":null,"lock":{"salt":null,"hash":null},'
          '"pinGuard":{"failures":"4","lockedUntilMs":null}}';
      expect(KidsState.decode(badType).pinFailures, 0);
      expect(KidsState.isValidEncoded(badType), isFalse);
    });
  });

  group('lock while loading / on data failure', () {
    MemoryKidsStore setUpStore() => MemoryKidsStore(
      KidsState(
        profile: createKidsProfile(nickname: 'نور'),
        lock: ParentLock()..setPin('2468'),
      ),
    );

    bool canPopKids(WidgetTester tester) =>
        (tester.widget(find.byWidgetPredicate((w) => w is PopScope))
                as PopScope)
            .canPop;

    testWidgets('back is blocked before the saved state is read', (
      tester,
    ) async {
      final gate = Completer<QuranData>();
      await tester.pumpWidget(
        MaterialApp(
          home: KidsPage(
            store: setUpStore(),
            dataLoader: () => gate.future,
            adhkarLoader: () async => adhkar,
          ),
        ),
      );
      // First frame: lock unknown yet — never default to unlocked.
      expect(canPopKids(tester), isFalse);
      await tester.pump();
      // State read, mushaf data still loading: still locked, and
      // the PIN exit is already in the app bar.
      expect(canPopKids(tester), isFalse);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      gate.complete(quran);
      await tester.pumpAndSettle();
      expect(canPopKids(tester), isFalse);
      expect(find.textContaining('نور'), findsWidgets);
    });

    testWidgets('mushaf data failure keeps the PIN lock and retry', (
      tester,
    ) async {
      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: KidsPage(
            store: setUpStore(),
            dataLoader: () async {
              attempts++;
              if (attempts == 1) throw StateError('asset');
              return quran;
            },
            adhkarLoader: () async => adhkar,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Error + retry, but exit still needs the parent PIN: the
      // state (and its lock) loaded fine before the data failed.
      expect(
        find.textContaining('تعذّر تحميل البيانات المحلية'),
        findsOneWidget,
      );
      expect(canPopKids(tester), isFalse);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      await tester.tap(find.text('حاول مجددًا'));
      await tester.pumpAndSettle();
      expect(find.textContaining('نور'), findsWidgets);
      expect(canPopKids(tester), isFalse);
    });

    testWidgets('not set up: back opens once the state is known', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: KidsPage(
            store: MemoryKidsStore(),
            dataLoader: () async => quran,
            adhkarLoader: () async => adhkar,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(canPopKids(tester), isTrue);
    });
  });
}
