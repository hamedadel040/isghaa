// End-to-end journeys for the kids + family layer: guardian setup
// with consent, activities/progress, parent settings, deletion and
// export, and the child-safety gates around them (no child account,
// no open chat, no ads — everything here is local).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/kids_page.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/settings_page.dart';
import 'package:muaalem_app/volunteers.dart';
import 'package:muaalem_app/volunteers_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void tallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  group('kids domain gates', () {
    test('Arabic-Indic PIN sets and verifies as the same PIN', () {
      final lock = ParentLock()..setPin('٢٤٦٨');
      expect(lock.verify('2468'), isTrue);
      expect(lock.verify('٢٤٦٨'), isTrue);
      expect(lock.verify('٢٤٦٩'), isFalse);
      expect(ParentLock.isValidPin('٢٤٦٨'), isTrue);
    });

    test('predictable PINs are refused when setting, not when verifying', () {
      for (final weak in ['0000', '111111', '1234', '4321', '0123', '1212']) {
        expect(ParentLock.isWeakPin(weak), isTrue, reason: weak);
        expect(() => ParentLock().setPin(weak), throwsArgumentError);
      }
      expect(ParentLock.isWeakPin('2468'), isFalse);
      expect(ParentLock.isWeakPin('1122'), isFalse);
    });

    test('nickname writes are sanitized and capped on every path', () {
      final profile = createKidsProfile(nickname: 'نور');
      profile.nickname = '  اسم\nطويل   جدًا ${'x' * 40}';
      expect(profile.nickname.contains('\n'), isFalse);
      expect(profile.nickname.length, lessThanOrEqualTo(30));
      final salvaged = KidsProfile.fromJson({
        'nickname': 'y' * 80,
        'stars': 5,
      })!;
      expect(salvaged.nickname.length, lessThanOrEqualTo(30));
      expect(salvaged.stars, 5);
    });

    test('emoji names count runes, not UTF-16 units', () {
      expect(createKidsProfile(nickname: '🌙' * 30).nickname.runes.length, 30);
      expect(() => createKidsProfile(nickname: '🌙' * 31), throwsArgumentError);
      final family = FamilyState();
      expect(
        family
            .addMember(name: '🌙' * 40, role: FamilyRole.child)
            .name
            .runes
            .length,
        40,
      );
    });

    test('backup validation accepts only app-written kids state', () {
      final state = KidsState(
        profile: KidsProfile(nickname: 'نور', approxAge: 7, stars: 3),
      );
      state.lock.setPin('2468');
      expect(KidsState.isValidEncoded(state.encode()), isTrue);
      // Partial salvage states the app itself can hold stay valid.
      expect(
        KidsState.isValidEncoded(
          KidsState(profile: KidsProfile(nickname: 'نور')).encode(),
        ),
        isTrue,
      );
      for (final bad in [
        '{"v":1,"profile":{"nickname":5},"lock":{}}',
        '{"v":1,"profile":null,"lock":{"salt":"zz","hash":null}}',
        '{"v":1,"profile":{"nickname":"نور","approxAge":30,"stars":0,'
            '"completedAyahs":[],"completedSurahs":[]},"lock":{}}',
        '{"v":1,"profile":{"nickname":"نور","approxAge":7,"stars":-1,'
            '"completedAyahs":[],"completedSurahs":[]},"lock":{}}',
        '{"v":1,"profile":{"nickname":"نور","approxAge":7,"stars":0,'
            '"completedAyahs":["001:1"],"completedSurahs":[]},"lock":{}}',
        '{"v":2,"profile":null,"lock":{}}',
      ]) {
        expect(KidsState.isValidEncoded(bad), isFalse, reason: bad);
      }
    });

    test('localized int parsing accepts Arabic digits only as digits', () {
      expect(parseLocalizedInt('٧'), 7);
      expect(parseLocalizedInt('١٢٠'), 120);
      expect(parseLocalizedInt('سبعة'), isNull);
      expect(westernDigits('٢٤٦٨'), '2468');
    });
  });

  group('kids journeys', () {
    // Assets load once in real async (setUpAll): a first load inside
    // testWidgets' FakeAsync zone never completes.
    late QuranData quran;
    late AdhkarData adhkar;
    setUpAll(() async {
      quran = await QuranData.load();
      adhkar = await AdhkarData.load();
    });

    Future<MemoryKidsStore> pumpKids(
      WidgetTester tester, {
      KidsState? initial,
      bool hosted = false,
    }) async {
      tallSurface(tester);
      final store = MemoryKidsStore(initial);
      final page = KidsPage(
        store: store,
        dataLoader: () async => quran,
        adhkarLoader: () async => adhkar,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: hosted
              ? Builder(
                  builder: (context) => Scaffold(
                    body: Center(
                      child: FilledButton(
                        onPressed: () => Navigator.of(
                          context,
                        ).push(MaterialPageRoute<void>(builder: (_) => page)),
                        child: const Text('افتح وضع الأطفال'),
                      ),
                    ),
                  ),
                )
              : page,
        ),
      );
      await tester.pumpAndSettle();
      if (hosted) {
        await tester.tap(find.text('افتح وضع الأطفال'));
        await tester.pumpAndSettle();
      }
      return store;
    }

    testWidgets('setup needs guardian consent; Arabic-digit age/PIN work; '
        'parent exits with the same PIN in Arabic digits', (tester) async {
      final store = await pumpKids(tester, hosted: true);
      expect(find.text('إعداد ولي الأمر'), findsOneWidget);
      // Forgotten-PIN recovery is explained to the parent here.
      expect(find.textContaining('إن نسيته'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'اسم مستعار (اختياري)'),
        'نور',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'العمر التقريبي (اختياري)'),
        '٧',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'رقم سري لولي الأمر (٤–٨ أرقام)'),
        '٢٤٦٨',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'أعد الرقم السري'),
        '2468',
      );

      // Without consent, setup cannot complete.
      await tester.tap(find.text('ابدأ وضع الأطفال'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('يلزم تأكيد موافقة ولي الأمر'),
        findsOneWidget,
      );
      expect((await store.load()).profile, isNull);

      await tester.tap(find.byKey(const ValueKey('kids-setup-consent')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ابدأ وضع الأطفال'));
      await tester.pumpAndSettle();

      expect(find.text('أهلًا نور'), findsOneWidget);
      final saved = await store.load();
      expect(saved.profile!.approxAge, 7);
      expect(saved.lock.verify('2468'), isTrue);

      // Exit gate accepts the PIN in Arabic digits too.
      await tester.tap(find.byIcon(Icons.lock_outline));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '٢٤٦٨');
      await tester.tap(find.text('تأكيد'));
      await tester.pumpAndSettle();
      expect(find.byType(KidsPage), findsNothing);
      expect(find.text('افتح وضع الأطفال'), findsOneWidget);
    });

    testWidgets('setup over a salvaged profile keeps stars and progress', (
      tester,
    ) async {
      final store = await pumpKids(
        tester,
        initial: KidsState(
          profile: KidsProfile(
            nickname: 'نور',
            approxAge: 7,
            stars: 5,
            completedAyahs: {'112:1'},
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('kids-setup-consent')));
      await tester.enterText(
        find.widgetWithText(TextField, 'رقم سري لولي الأمر (٤–٨ أرقام)'),
        '2468',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'أعد الرقم السري'),
        '2468',
      );
      await tester.tap(find.text('ابدأ وضع الأطفال'));
      await tester.pumpAndSettle();
      expect(find.text('أهلًا نور'), findsOneWidget);
      expect(find.text('٥'), findsOneWidget);
      final saved = await store.load();
      expect(saved.profile!.stars, 5);
      expect(saved.profile!.completedAyahs, {'112:1'});
      expect(saved.lock.verify('2468'), isTrue);
    });

    testWidgets('setup save failure rolls back and shows an error', (
      tester,
    ) async {
      tallSurface(tester);
      final store = _FailingKidsStore();
      await tester.pumpWidget(
        MaterialApp(
          home: KidsPage(
            store: store,
            dataLoader: () async => quran,
            adhkarLoader: () async => adhkar,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kids-setup-consent')));
      await tester.enterText(
        find.widgetWithText(TextField, 'رقم سري لولي الأمر (٤–٨ أرقام)'),
        '2468',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'أعد الرقم السري'),
        '2468',
      );
      await tester.tap(find.text('ابدأ وضع الأطفال'));
      await tester.pumpAndSettle();
      // Still on setup with an honest error; no in-memory lock
      // trapping exit and nothing claimed saved.
      expect(find.text('إعداد ولي الأمر'), findsOneWidget);
      expect(find.textContaining('تعذّر الحفظ على هذا الجهاز'), findsOneWidget);
      expect((await store.load()).isSetUp, isFalse);
    });

    testWidgets('weak PIN and non-numeric age are refused with guidance', (
      tester,
    ) async {
      final store = await pumpKids(tester);
      await tester.tap(find.byKey(const ValueKey('kids-setup-consent')));
      await tester.enterText(
        find.widgetWithText(TextField, 'رقم سري لولي الأمر (٤–٨ أرقام)'),
        '1234',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'أعد الرقم السري'),
        '1234',
      );
      await tester.tap(find.text('ابدأ وضع الأطفال'));
      await tester.pumpAndSettle();
      expect(find.textContaining('أقل توقّعًا'), findsOneWidget);
      expect((await store.load()).profile, isNull);

      await tester.enterText(
        find.widgetWithText(TextField, 'رقم سري لولي الأمر (٤–٨ أرقام)'),
        '2468',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'أعد الرقم السري'),
        '2468',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'العمر التقريبي (اختياري)'),
        'سبعة',
      );
      await tester.tap(find.text('ابدأ وضع الأطفال'));
      await tester.pumpAndSettle();
      expect(find.textContaining('راجع الاسم أو العمر'), findsOneWidget);
      expect((await store.load()).profile, isNull);
    });

    testWidgets('parent settings: overlong nickname refused; profile deletion '
        'needs confirmation and cancel keeps everything', (tester) async {
      final profile = createKidsProfile(nickname: 'نور', approxAge: 7)
        ..awardStars(3);
      final store = await pumpKids(
        tester,
        initial: KidsState(
          profile: profile,
          lock: ParentLock()..setPin('2468'),
        ),
      );
      expect(find.text('أهلًا نور'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '2468');
      await tester.tap(find.text('تأكيد'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'اسم مستعار (اختياري)'),
        'x' * 31,
      );
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(find.textContaining('حتى ٣٠ حرفًا'), findsOneWidget);
      expect((await store.load()).profile!.nickname, 'نور');

      // Delete → cancel: profile, stars, and PIN all survive.
      await tester.tap(find.text('حذف الملف الشخصي'));
      await tester.pumpAndSettle();
      expect(find.text('حذف ملف الطفل؟'), findsOneWidget);
      await tester.tap(find.text('إلغاء').last);
      await tester.pumpAndSettle();
      var saved = await store.load();
      expect(saved.profile!.stars, 3);
      expect(saved.lock.hasPin, isTrue);

      // Delete → confirm: back to guardian setup, nothing left.
      await tester.tap(find.text('حذف الملف الشخصي'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('kids-delete-profile-confirm')),
      );
      await tester.pumpAndSettle();
      expect(find.text('إعداد ولي الأمر'), findsOneWidget);
      saved = await store.load();
      expect(saved.profile, isNull);
      expect(saved.lock.hasPin, isFalse);
    });
  });

  group('family journeys', () {
    test('guardian must be an adult when age is stated; legacy loads', () {
      final state = FamilyState();
      expect(
        () => state.addMember(name: 'صغير', role: FamilyRole.guardian, age: 12),
        throwsArgumentError,
      );
      final child = state.addMember(
        name: 'ابن بالغ',
        role: FamilyRole.child,
        age: 30,
      );
      expect(child.age, 30);
      expect(
        () => state.updateMember(child.id, role: FamilyRole.guardian, age: 12),
        throwsArgumentError,
      );
      // A legacy record with a young guardian still decodes (import
      // must not fail wholesale); it just cannot be re-saved as-is.
      final legacy = FamilyState(
        members: [
          FamilyMember(
            id: 'legacy-1',
            name: 'ولي قديم',
            role: FamilyRole.guardian,
            age: 12,
          ),
        ],
      );
      expect(FamilyState.decode(legacy.encode()).guardians, hasLength(1));
    });

    testWidgets('family load failure shows retry, not an endless spinner', (
      tester,
    ) async {
      tallSurface(tester);
      final store = _FlakyFamilyStore();
      await tester.pumpWidget(MaterialApp(home: FamilyPage(store: store)));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('تعذّر تحميل البيانات المحلية'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('family-load-retry')));
      await tester.pumpAndSettle();
      expect(find.text('إضافة فرد'), findsOneWidget);
    });

    testWidgets('guardian first, child needs consent, progress in Arabic '
        'digits, dashboard, confirmed deletion', (tester) async {
      tallSurface(tester);
      final store = MemoryFamilyStore();
      await tester.pumpWidget(MaterialApp(home: FamilyPage(store: store)));
      await tester.pumpAndSettle();

      // First member: guardian by default, Arabic-digit age.
      await tester.tap(find.text('إضافة فرد'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'الاسم'), 'أم نور');
      await tester.enterText(
        find.widgetWithText(TextField, 'العمر (اختياري)'),
        '٣٥',
      );
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect((await store.load()).guardians.single.age, 35);

      // Child: consent gate first.
      await tester.tap(find.text('إضافة فرد'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'الاسم'), 'نور');
      await tester.enterText(
        find.widgetWithText(TextField, 'العمر (اختياري)'),
        '٧',
      );
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('يلزم تأكيد موافقة ولي الأمر'),
        findsOneWidget,
      );
      expect((await store.load()).children, isEmpty);

      await tester.tap(find.byKey(const ValueKey('family-child-consent')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect((await store.load()).children.single.name, 'نور');

      // Progress entered in Arabic digits reaches the dashboard.
      await tester.ensureVisible(find.text('تحديث التقدم').last);
      await tester.tap(find.text('تحديث التقدم').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'آيات محفوظة (٠–٦٢٣٦)'),
        '١٢٠',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'هدف ورد اليوم (آيات)'),
        '١٠',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'منجز ورد اليوم (آيات)'),
        '٥',
      );
      await tester.enterText(find.widgetWithText(TextField, 'النقاط'), '٢٠');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      final after = await store.load();
      expect(after.children.single.progress.memorizedAyahs, 120);
      expect(after.totalPoints, 20);
      expect(find.text('١٢٠'), findsWidgets);

      // Confirmed deletion removes only the child.
      await tester.ensureVisible(find.byIcon(Icons.delete_outline).last);
      await tester.tap(find.byIcon(Icons.delete_outline).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('حذف'));
      await tester.pumpAndSettle();
      final end = await store.load();
      expect(end.children, isEmpty);
      expect(end.guardians, hasLength(1));
    });

    testWidgets('children without a guardian are flagged, not hidden', (
      tester,
    ) async {
      tallSurface(tester);
      final state = FamilyState()
        ..addMember(name: 'نور', role: FamilyRole.child, age: 7);
      await tester.pumpWidget(
        MaterialApp(home: FamilyPage(store: MemoryFamilyStore(state))),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('بلا ولي أمر مسجَّل'), findsOneWidget);
    });

    test(
      'export → import → merge journey; wrong password imports nothing',
      () async {
        final state = FamilyState();
        state.addMember(name: 'أم نور', role: FamilyRole.guardian, age: 35);
        final child = state.addMember(
          name: 'نور',
          role: FamilyRole.child,
          age: 7,
        );
        state.updateProgress(
          child.id,
          MemberProgress(memorizedAyahs: 120, points: 20),
        );
        final exported = await exportFamily(state, 'password-123');
        expect(exported.contains('نور'), isFalse);
        await expectLater(
          importFamily(exported, 'wrong-password'),
          throwsA(isA<FamilyImportException>()),
        );
        final restored = FamilyState();
        final result = restored.mergeFrom(
          await importFamily(exported, 'password-123'),
        );
        expect(result.added, 2);
        expect(restored.totalMemorizedAyahs, 120);
        expect(restored.guardians.single.name, 'أم نور');
      },
    );
  });

  group('child-safety adjacent journeys', () {
    testWidgets('minor by age alone: guardian recording consent is honored', (
      tester,
    ) async {
      tallSurface(tester);
      final now = DateTime.utc(2026, 12, 19, 10);
      final state = VolunteersState(
        sheikhs: [
          SheikhProfile(
            id: 'sheikh-1',
            displayName: 'شيخ موثق',
            checks: VerificationCheck.values.toSet(),
          ),
        ],
      );
      final session = state.scheduleSession(
        sheikhId: 'sheikh-1',
        title: 'حلقة تسميع',
        startsAt: now.add(const Duration(hours: 2)),
        durationMinutes: 45,
        capacity: 5,
        audience: SessionAudience.minors,
        recordingRequested: true,
        now: now,
      );
      final store = MemoryVolunteersStore(state);
      await tester.pumpWidget(
        MaterialApp(
          home: VolunteersPage(store: store, now: () => now),
        ),
      );
      await tester.pumpAndSettle();
      final open = find.byKey(Key('open-session-${session.id}'));
      await tester.scrollUntilVisible(
        open,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(open);
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('book-name')), 'نور');
      // Age alone makes her a minor; the "minor" switch stays off.
      await tester.enterText(
        find.widgetWithText(
          TextField,
          'العمر (إلزامي — أقل من ١٨ يعني قاصرًا)',
        ),
        '10',
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('book-guardian')), 'أم نور');
      await tester.enterText(find.byKey(const Key('book-guardian-age')), '40');
      for (final label in [
        'ولي الأمر حاضر وموافق على الحضور',
        'ولي الأمر يوافق على التسجيل',
      ]) {
        final finder = find.text(label);
        await tester.scrollUntilVisible(
          finder,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }
      final submit = find.byKey(const Key('book-submit'));
      await tester.scrollUntilVisible(
        submit,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(submit);
      await tester.pumpAndSettle();

      final booking = (await store.load()).bookings.single;
      expect(booking.isMinor, isTrue);
      expect(booking.status, BookingStatus.confirmed);
      expect(booking.recordingConsent, isTrue);
      expect(booking.guardianName, 'أم نور');
    });

    testWidgets(
      'settings privacy: kids data deletable alone, family untouched',
      (tester) async {
        tallSurface(tester);
        SharedPreferences.setMockInitialValues({
          'isghaa.kids.v1': '{"v":1,"profile":null,"lock":{}}',
          'isghaa.family.v1': '{"v":1,"members":[]}',
        });
        await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
        await tester.pumpAndSettle();

        final details = find.text('ما المحفوظ بالتفصيل؟');
        await tester.ensureVisible(details);
        await tester.pumpAndSettle();
        await tester.tap(details);
        await tester.pumpAndSettle();

        final deleteKids = find.byKey(
          const ValueKey('settings-delete-isghaa.kids.v1'),
        );
        await tester.ensureVisible(deleteKids);
        await tester.pumpAndSettle();
        await tester.tap(deleteKids);
        await tester.pumpAndSettle();
        expect(find.textContaining('حذف بيانات'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('settings-delete-single-confirm')),
        );
        await tester.pumpAndSettle();

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('isghaa.kids.v1'), isFalse);
        expect(prefs.containsKey('isghaa.family.v1'), isTrue);
      },
    );
  });
}

/// مخزن أطفال يفشل حفظه دائمًا (قرص ممتلئ/مخزن معطّل).
class _FailingKidsStore implements KidsStore {
  final KidsState _state = KidsState();

  @override
  Future<KidsState> load() async => KidsState.decode(_state.encode());

  @override
  Future<void> save(KidsState state) async => throw StateError('disk full');
}

/// مخزن عائلة يفشل تحميله أول مرة ثم ينجح (عطل عابر).
class _FlakyFamilyStore implements FamilyStore {
  int _loads = 0;
  FamilyState _state = FamilyState();

  @override
  Future<FamilyState> load() async {
    if (++_loads == 1) throw StateError('storage unavailable');
    return FamilyState.decode(_state.encode());
  }

  @override
  Future<void> save(FamilyState state) async =>
      _state = FamilyState.decode(state.encode());
}
