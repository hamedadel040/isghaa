// Specialist review (2026-12-21), family/kids/accounts/sync layer:
// a double tap on the kids parent-PIN confirm (or a cancel tap)
// while the PIN-guard save was still in flight ran verification a
// second time — double-counting a wrong attempt, or popping the
// page under the dialog after a correct PIN had already popped
// the dialog itself.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/kids_page.dart';
import 'package:muaalem_app/quran_data.dart';

/// Kids store whose saves wait on a gate the test controls, so a
/// second tap can land while the first attempt is still saving
/// its PIN guard.
class _GatedKidsStore implements KidsStore {
  _GatedKidsStore(this._state);

  KidsState _state;
  Completer<void>? saveGate;
  int saveCount = 0;

  KidsState get saved => KidsState.decode(_state.encode());

  @override
  Future<KidsState> load() async => KidsState.decode(_state.encode());

  @override
  Future<void> save(KidsState state) async {
    saveCount++;
    final gate = saveGate;
    if (gate != null) await gate.future;
    _state = KidsState.decode(state.encode());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('direct age assignment cannot create a false save', () {
    final member = FamilyMember(
      id: 'm1',
      name: 'نور',
      role: FamilyRole.child,
      age: 9,
    );
    expect(() => member.age = 0, throwsArgumentError);
    expect(() => member.age = 121, throwsArgumentError);
    // The refused assignments left the stored age untouched, so
    // encode/decode keeps the member instead of dropping it.
    expect(member.age, 9);
    final restored = FamilyState.decode(
      FamilyState(members: [member]).encode(),
    );
    expect(restored.members.single.age, 9);
    member.age = null;
    expect(member.age, isNull);
  });

  late QuranData quran;
  late AdhkarData adhkar;
  setUpAll(() async {
    quran = await QuranData.load();
    adhkar = await AdhkarData.load();
  });

  Future<_GatedKidsStore> openKids(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _GatedKidsStore(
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
    await tester.tap(find.byIcon(Icons.lock_outline));
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('double confirm with correct PIN pops only the dialog '
      'then the kids page once', (tester) async {
    final store = await openKids(tester);
    store.saveGate = Completer<void>();
    await tester.enterText(find.byType(TextField), '2468');
    await tester.tap(find.text('تأكيد'));
    await tester.pump();
    // The guard save is still in flight: a second confirm and a
    // cancel tap must both be inert.
    await tester.tap(find.text('تأكيد'));
    await tester.tap(find.text('إلغاء'));
    await tester.pump();
    expect(find.byType(KidsPage), findsOneWidget);
    store.saveGate!.complete();
    store.saveGate = null;
    await tester.pumpAndSettle();
    // Exited kids mode exactly once: the home route is intact.
    expect(find.byType(KidsPage), findsNothing);
    expect(find.text('افتح وضع الأطفال'), findsOneWidget);
    expect(store.saveCount, 1);
  });

  testWidgets('double confirm with wrong PIN counts one failure', (
    tester,
  ) async {
    final store = await openKids(tester);
    store.saveGate = Completer<void>();
    await tester.enterText(find.byType(TextField), '1357');
    await tester.tap(find.text('تأكيد'));
    await tester.pump();
    await tester.tap(find.text('تأكيد'));
    await tester.pump();
    store.saveGate!.complete();
    store.saveGate = null;
    await tester.pumpAndSettle();
    expect(find.byType(KidsPage), findsOneWidget);
    expect(store.saved.pinFailures, 1);
    expect(store.saveCount, 1);
  });
}
