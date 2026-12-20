// Family-layer safety review regressions:
// - Importing a family file must not add children without the same
//   explicit guardian consent that adding a child by hand requires.
// - Deleting a member "from this device for good" must also scrub
//   the family entry from the on-device safety/migration copies,
//   exactly as deleting the kids profile already does, so a later
//   restore cannot resurrect the deleted child.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/backup_restore.dart' show kPreRestoreSafetyKey;
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void tallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Import derives an Argon2id key in real async time; pumpAndSettle
/// alone (fake time) can return before the derivation completes, so
/// wait in real time until [finder] appears.
Future<void> waitForRealAsync(
  WidgetTester tester,
  Finder finder,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
  }
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('consent predicate: only children new to this device', () {
    final current = FamilyState()
      ..addMember(name: 'أم نور', role: FamilyRole.guardian, age: 35);
    final knownChild = current.addMember(
      name: 'نور',
      role: FamilyRole.child,
      age: 7,
    );

    FamilyState importedWith(List<FamilyMember> members) =>
        FamilyState(members: members);
    FamilyMember member(String id, FamilyRole role) =>
        FamilyMember(id: id, name: 'س', role: role);

    // Guardian-only file: no consent needed.
    expect(
      familyImportNeedsGuardianConsent(
        current: current,
        imported: importedWith([member('g2', FamilyRole.guardian)]),
      ),
      isFalse,
    );
    // Same child already on device: progress update, no re-ask.
    expect(
      familyImportNeedsGuardianConsent(
        current: current,
        imported: importedWith([member(knownChild.id, FamilyRole.child)]),
      ),
      isFalse,
    );
    // New child, or an existing guardian turned into a child: ask.
    expect(
      familyImportNeedsGuardianConsent(
        current: current,
        imported: importedWith([member('c9', FamilyRole.child)]),
      ),
      isTrue,
    );
    expect(
      familyImportNeedsGuardianConsent(
        current: current,
        imported: importedWith([
          member(current.guardians.single.id, FamilyRole.child),
        ]),
      ),
      isTrue,
    );
  });

  testWidgets('importing children needs guardian consent first', (
    tester,
  ) async {
    tallSurface(tester);
    final source = FamilyState()
      ..addMember(name: 'أم نور', role: FamilyRole.guardian, age: 35)
      ..addMember(name: 'نور', role: FamilyRole.child, age: 7);
    final exported = await tester.runAsync(
      () => exportFamily(source, 'password-123'),
    );

    final store = MemoryFamilyStore();
    await tester.pumpWidget(MaterialApp(home: FamilyPage(store: store)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('استيراد ملف عائلة'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'نص ملف التصدير'),
      exported!,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'كلمة مرور الملف'),
      'password-123',
    );

    // Without consent: nothing is imported, not even the guardian.
    await tester.tap(find.text('استيراد'));
    await waitForRealAsync(
      tester,
      find.textContaining('يلزم تأكيد موافقة ولي الأمر'),
    );
    expect(find.textContaining('يلزم تأكيد موافقة ولي الأمر'), findsOneWidget);
    expect((await store.load()).members, isEmpty);

    // With consent the same file imports normally.
    await tester.tap(find.byKey(const ValueKey('family-import-consent')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('استيراد'));
    // Dialog closes only after the real-async derivation finishes.
    await waitForRealAsync(tester, find.text('نور'));
    await tester.pumpAndSettle();
    final after = await store.load();
    expect(after.children.single.name, 'نور');
    expect(after.guardians.single.name, 'أم نور');
  });

  testWidgets('deleting a member scrubs the on-device safety copies', (
    tester,
  ) async {
    tallSurface(tester);
    final state = FamilyState()
      ..addMember(name: 'أم نور', role: FamilyRole.guardian, age: 35)
      ..addMember(name: 'نور', role: FamilyRole.child, age: 7);
    SharedPreferences.setMockInitialValues({
      'isghaa.family.v1': state.encode(),
      kPreRestoreSafetyKey: jsonEncode({
        'format': 'isghaa-pre-restore-safety',
        'version': 1,
        'entries': {
          'isghaa.family.v1': {'type': 'string', 'value': state.encode()},
        },
        'downloads': [],
      }),
    });

    // Default store: the real SharedPreferences-backed family.
    await tester.pumpWidget(const MaterialApp(home: FamilyPage()));
    await tester.pumpAndSettle();
    expect(find.text('نور'), findsWidgets);

    await tester.ensureVisible(find.byIcon(Icons.delete_outline).last);
    await tester.tap(find.byIcon(Icons.delete_outline).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('حذف'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final remaining = FamilyState.decode(prefs.getString('isghaa.family.v1'));
    expect(remaining.children, isEmpty);
    expect(remaining.guardians, hasLength(1));
    // The safety copy no longer carries the deleted child's data.
    final safety = prefs.getString(kPreRestoreSafetyKey);
    expect(safety, isNotNull);
    expect(safety!.contains('isghaa.family.v1'), isFalse);
    expect(safety.contains('نور'), isFalse);
  });
}
