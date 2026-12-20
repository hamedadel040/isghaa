import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_page.dart';

FamilyState sampleFamily() {
  final state = FamilyState();
  state.addMember(name: 'أبو نور', role: FamilyRole.guardian, age: 38);
  final nour = state.addMember(name: 'نور', role: FamilyRole.child, age: 9);
  final omar = state.addMember(name: 'عمر', role: FamilyRole.child, age: 12);
  state.updateProgress(
    nour.id,
    MemberProgress(
      memorizedAyahs: 120,
      wirdTargetAyahs: 10,
      wirdDoneAyahs: 10,
      points: 45,
    ),
  );
  state.updateProgress(
    omar.id,
    MemberProgress(
      memorizedAyahs: 300,
      wirdTargetAyahs: 20,
      wirdDoneAyahs: 5,
      points: 80,
    ),
  );
  return state;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CRUD', () {
    test('add, edit, delete members with roles', () {
      final state = FamilyState();
      final guardian = state.addMember(
        name: '  أم سارة ',
        role: FamilyRole.guardian,
      );
      final child = state.addMember(
        name: 'سارة',
        role: FamilyRole.child,
        age: 8,
      );
      expect(guardian.name, 'أم سارة'); // trimmed
      expect(state.guardians, [guardian]);
      expect(state.children, [child]);
      expect(guardian.id, isNot(child.id));

      expect(state.updateMember(child.id, name: 'سارة محمد', age: 9), isTrue);
      expect(state.byId(child.id)!.name, 'سارة محمد');
      expect(state.byId(child.id)!.age, 9);
      expect(state.updateMember(child.id, clearAge: true), isTrue);
      expect(state.byId(child.id)!.age, isNull);
      expect(state.updateMember('missing', name: 'x'), isFalse);

      expect(state.removeMember(guardian.id), isTrue);
      expect(state.removeMember(guardian.id), isFalse);
      expect(state.members, hasLength(1));
    });

    test('rejects invalid name and age without corrupting the member', () {
      final state = FamilyState();
      expect(
        () => state.addMember(name: '   ', role: FamilyRole.child),
        throwsArgumentError,
      );
      expect(
        () => state.addMember(name: 'ا' * 41, role: FamilyRole.child),
        throwsArgumentError,
      );
      expect(
        () => state.addMember(name: 'نور', role: FamilyRole.child, age: 0),
        throwsArgumentError,
      );
      final child = state.addMember(name: 'نور', role: FamilyRole.child);
      expect(() => state.updateMember(child.id, name: ''), throwsArgumentError);
      expect(state.byId(child.id)!.name, 'نور'); // unchanged
    });

    test('member name drops bidi/control chars on every write path', () {
      final state = FamilyState();
      final child = state.addMember(
        name: '\u202Eنور\n\u2066الهدى',
        role: FamilyRole.child,
      );
      expect(child.name, 'نور الهدى');
      // التعديل والمُسند المباشر والاستيراد الصارم كلها منقّاة:
      // اسم مستورد لا يعيد ترتيب الواجهة حوله.
      expect(state.updateMember(child.id, name: 'عمر\u202A'), isTrue);
      expect(child.name, 'عمر');
      child.name = '\uFEFFسارة';
      expect(child.name, 'سارة');
      final imported = FamilyState.decodeStrict(
        '{"v":1,"members":[{"id":"m1","name":"\\u202eليلى",'
        '"role":"child","age":7,"progress":{"memorizedAyahs":0,'
        '"wirdTargetAyahs":0,"wirdDoneAyahs":0,"points":0,'
        '"updatedAt":"2026-12-20T00:00:00.000"},'
        '"createdAt":"2026-12-20T00:00:00.000"}]}',
      );
      expect(imported.children.single.name, 'ليلى');
      // اسم لا يبقى منه إلا محارف تحكم يُرفض كالفارغ.
      expect(
        () => state.addMember(name: '\u202E\u2066', role: FamilyRole.child),
        throwsArgumentError,
      );
    });
  });

  group('progress and guardian dashboard', () {
    test('progress validation bounds', () {
      expect(() => MemberProgress(memorizedAyahs: 6237), throwsArgumentError);
      expect(() => MemberProgress(points: -1), throwsArgumentError);
      expect(() => MemberProgress(wirdDoneAyahs: -1), throwsArgumentError);
      expect(MemberProgress(memorizedAyahs: 6236).memorizedFraction, 1);
      expect(MemberProgress().wirdFraction, 0); // no target
      expect(
        MemberProgress(wirdTargetAyahs: 10, wirdDoneAyahs: 15).wirdFraction,
        1, // clamped
      );
    });

    test('dashboard aggregates children only', () {
      final state = sampleFamily();
      // Guardian progress must not pollute child aggregates.
      final guardian = state.guardians.single;
      state.updateProgress(
        guardian.id,
        MemberProgress(memorizedAyahs: 1000, points: 999),
      );
      expect(state.childrenCount, 2);
      expect(state.totalMemorizedAyahs, 420);
      expect(state.totalPoints, 125);
      expect(state.totalWirdDoneAyahs, 15);
      expect(state.totalWirdTargetAyahs, 30);
      // (1.0 + 0.25) / 2
      expect(state.averageWirdFraction, closeTo(0.625, 1e-9));
      expect(state.childrenByProgress.first.name, 'عمر');
      expect(state.updateProgress('missing', MemberProgress()), isFalse);
    });

    test('local JSON roundtrip; corrupt local data decodes empty', () async {
      final store = MemoryFamilyStore(sampleFamily());
      final loaded = await store.load();
      expect(loaded.members, hasLength(3));
      expect(loaded.totalMemorizedAyahs, 420);
      await store.save(loaded);
      expect(store.saveCount, 1);
      expect(FamilyState.decode('not json').members, isEmpty);
      expect(FamilyState.decode(null).members, isEmpty);
    });

    test('merge by id: imported wins, new members added', () {
      final state = sampleFamily();
      final incoming = FamilyState.decode(state.encode());
      final nour = incoming.children.firstWhere((m) => m.name == 'نور');
      incoming.updateProgress(nour.id, MemberProgress(memorizedAyahs: 200));
      incoming.addMember(name: 'ليلى', role: FamilyRole.child);
      final result = state.mergeFrom(incoming);
      expect(result.added, 1);
      expect(result.updated, 3);
      expect(state.childrenCount, 3);
      expect(
        state.children
            .firstWhere((m) => m.name == 'نور')
            .progress
            .memorizedAyahs,
        200,
      );
    });
  });

  group('password-protected export/import (v2 AEAD)', () {
    const password = 'كلمة-سر-قوية-123';

    Matcher importError(FamilyImportError error) => throwsA(
      isA<FamilyImportException>().having((e) => e.error, 'error', error),
    );

    Map<String, dynamic> flipByte(Map<String, dynamic> json, String field) {
      final bytes = base64Decode(json[field] as String);
      bytes[0] ^= 0x01; // tamper exactly one bit of one byte
      return {...json, field: base64Encode(bytes)};
    }

    test(
      'full roundtrip preserves members and progress; v2 envelope',
      () async {
        final state = sampleFamily();
        final envelope = await exportFamily(state, password);
        // Plaintext names must not leak into the envelope.
        expect(envelope.contains('نور'), isFalse);
        final json = jsonDecode(envelope) as Map<String, dynamic>;
        expect(json['format'], familyExportFormat);
        expect(json['v'], 2);
        expect(json['kdf'], 'argon2id');
        expect(json['cipher'], 'chacha20-poly1305');
        expect(json['argon2'], {
          'memoryKiB': familyArgon2MemoryKiB,
          'iterations': familyArgon2Iterations,
          'parallelism': familyArgon2Parallelism,
        });
        expect(base64Decode(json['salt'] as String), hasLength(16));
        expect(base64Decode(json['nonce'] as String), hasLength(12));
        expect(base64Decode(json['mac'] as String), hasLength(16));

        final imported = await importFamily(envelope, password);
        expect(imported.members, hasLength(3));
        expect(imported.guardians.single.name, 'أبو نور');
        expect(imported.totalMemorizedAyahs, 420);
        expect(imported.totalPoints, 125);
        final nour = imported.children.firstWhere((m) => m.name == 'نور');
        expect(nour.age, 9);
        expect(nour.progress.wirdDoneAyahs, 10);
      },
    );

    test('two exports of same data differ (random salt/nonce)', () async {
      final state = sampleFamily();
      expect(
        await exportFamily(state, password),
        isNot(await exportFamily(state, password)),
      );
    });

    test('weak password refused on export', () async {
      await expectLater(
        exportFamily(sampleFamily(), 'short'),
        importError(FamilyImportError.weakPassword),
      );
    });

    test('wrong password rejected, nothing imported', () async {
      final envelope = await exportFamily(sampleFamily(), password);
      await expectLater(
        importFamily(envelope, 'كلمة-سر-خاطئة-456'),
        importError(FamilyImportError.wrongPasswordOrCorrupt),
      );
      await expectLater(
        importFamily(envelope, ''),
        importError(FamilyImportError.wrongPasswordOrCorrupt),
      );
    });

    test('one-bit tamper anywhere is rejected indistinguishably', () async {
      final envelope = await exportFamily(sampleFamily(), password);
      final json = jsonDecode(envelope) as Map<String, dynamic>;
      // Ciphertext, tag, salt and nonce are all authenticated.
      for (final field in ['data', 'mac', 'salt', 'nonce']) {
        await expectLater(
          importFamily(jsonEncode(flipByte(json, field)), password),
          importError(FamilyImportError.wrongPasswordOrCorrupt),
          reason: 'tampered $field',
        );
      }
      // Header parameters are bound into the AAD (and the key), so
      // editing them within otherwise-valid bounds also fails auth.
      final params = json['argon2'] as Map<String, dynamic>;
      for (final edited in [
        {...params, 'iterations': familyArgon2Iterations + 1},
        {...params, 'memoryKiB': familyArgon2MemoryKiB + 1024},
        {...params, 'parallelism': familyArgon2Parallelism + 1},
      ]) {
        await expectLater(
          importFamily(jsonEncode({...json, 'argon2': edited}), password),
          importError(FamilyImportError.wrongPasswordOrCorrupt),
          reason: 'edited argon2 params $edited',
        );
      }
      // Wrong password vs tampering: identical Arabic message, no leak.
      const wrong = FamilyImportException(
        FamilyImportError.wrongPasswordOrCorrupt,
      );
      expect(wrong.arabicMessage, contains('لم يتم استيراد شيء'));
      expect(wrong.arabicMessage, isNot(contains(password)));
    });

    test('malformed, unknown format/algorithm, crafted KDF params', () async {
      for (final bad in ['', 'not json', '{"format":"other"}', '[]']) {
        await expectLater(
          importFamily(bad, password),
          importError(FamilyImportError.malformed),
          reason: bad,
        );
      }
      final envelope = await exportFamily(sampleFamily(), password);
      final json = jsonDecode(envelope) as Map<String, dynamic>;
      // Unknown version / kdf / cipher: unsupported, never guessed.
      for (final edited in [
        {...json, 'v': 99},
        {...json, 'v': 0},
        {...json, 'kdf': 'pbkdf2'},
        {...json, 'cipher': 'aes-gcm'},
      ]) {
        await expectLater(
          importFamily(jsonEncode(edited), password),
          importError(FamilyImportError.unsupportedVersion),
          reason: '$edited',
        );
      }
      // Crafted Argon2 parameters are refused before deriving (DoS /
      // downgrade protection): huge memory, huge total work, weak.
      final params = json['argon2'] as Map<String, dynamic>;
      for (final edited in [
        {...params, 'memoryKiB': 999999999},
        {...params, 'memoryKiB': 65536, 'iterations': 10},
        {...params, 'iterations': 999999999},
        {...params, 'memoryKiB': 1024},
        {...params, 'parallelism': 64},
      ]) {
        await expectLater(
          importFamily(jsonEncode({...json, 'argon2': edited}), password),
          importError(FamilyImportError.malformed),
          reason: 'crafted argon2 params $edited',
        );
      }
      // Structurally broken fields.
      for (final edited in [
        {...json, 'salt': '!!!not-base64!!!'},
        {
          ...json,
          'nonce': base64Encode([1, 2, 3]),
        },
        {...json, 'data': ''},
        {...json}..remove('mac'),
      ]) {
        await expectLater(
          importFamily(jsonEncode(edited), password),
          importError(FamilyImportError.malformed),
          reason: '$edited',
        );
      }
    });
  });

  group('legacy v1 import (migration only)', () {
    // Produced by an independent Python implementation of the old
    // SHA-256/XOR/HMAC format (salt 00..0f, nonce 10..1f, 50000
    // iterations), verified against the pre-migration importer.
    const legacyPassword = 'legacy-pass-123';
    const legacyEnvelope =
        '{"format":"isghaa-family","v":1,"kdf":"sha256-iter","iterations":50000,"salt":"AAECAwQFBgcICQoLDA0ODw==","nonce":"EBESExQVFhcYGRobHB0eHw==","mac":"2T2XN8KEOP5LCBgFZcb63jnbx+57MfdJLvaqMJoxxVY=","data":"Qt19K19jSr8QKFWy+29WdfIFkWqJjzOtc0dCQD34UGNjMf9ybsantaNENdQT2fwzJkN9bJ9L1s00r2Fshlj6bBU1/kz0Qt1z4BAsXjIj7vD/aJvHnjHdEe5WW3TC9iUVh7s30I95khmmRkc2Z6FBI6E+XgIb6Yy8D764epB2R69tqAvy0MTSOoRl5TTmMzvDGWM2arlP1VccIhIVdu6QWYjZvrAa228tSrmS0l/TOXfgXdvrdJWbvNq/hQby+BzdofxnccMHI38P/vvk8802OzgRzwb+88Md/iuZ8k+PbTwmCd52UkXl24JVrL/lotAbP2Ssiw1MiuIljRkeUp5ya5JKqzfLEWosfnoi4ZhTRrqnUIduoijjtVAe6nAmSJ8DzUWfCSVi1GkieYkqmEIKxqHpZcfhGeiTh3tTeavoJjFil65MQ9UEhN4pAhMooJRLJdD2n1dY3OYk5C+OoGI/iql9XCBM6k+gp8aZWpaPJdS7ICRXFsFwAfWeDjCHzc9v1zh+Cmap56CJ3ioMczWBURyu1fXT7hJlvBVLy5tT8Vpg7kFbn06F8sRt5W8BmyobWONqg74d6YL0dfDDB0oBULqE7L1t64UM4AtDg/MD8XPjY6MOBCwrtt9xYj7vGv8rBImrHVNU9JjJVKztJE8lX+8xskaVje8qh9p+U71+H/L45hT+yd2tltYPcg=="}';

    test('legacy file imports; re-export upgrades to v2', () async {
      final imported = await importFamily(legacyEnvelope, legacyPassword);
      expect(imported.members, hasLength(2));
      expect(imported.guardians.single.name, 'أبو نور');
      expect(imported.totalMemorizedAyahs, 120);
      expect(imported.totalPoints, 45);

      final upgraded = await exportFamily(imported, legacyPassword);
      expect((jsonDecode(upgraded) as Map)['v'], 2);
      final roundTripped = await importFamily(upgraded, legacyPassword);
      expect(roundTripped.totalMemorizedAyahs, 120);
    });

    test('legacy wrong password and tampering rejected', () async {
      await expectLater(
        importFamily(legacyEnvelope, 'legacy-pass-999'),
        throwsA(
          isA<FamilyImportException>().having(
            (e) => e.error,
            'error',
            FamilyImportError.wrongPasswordOrCorrupt,
          ),
        ),
      );
      final json = jsonDecode(legacyEnvelope) as Map<String, dynamic>;
      final data = base64Decode(json['data'] as String);
      data[0] ^= 0x01;
      await expectLater(
        importFamily(
          jsonEncode({...json, 'data': base64Encode(data)}),
          legacyPassword,
        ),
        throwsA(isA<FamilyImportException>()),
      );
      // Crafted huge legacy iteration count refused before deriving.
      await expectLater(
        importFamily(
          jsonEncode({...json, 'iterations': 999999999}),
          legacyPassword,
        ),
        throwsA(
          isA<FamilyImportException>().having(
            (e) => e.error,
            'error',
            FamilyImportError.malformed,
          ),
        ),
      );
    });
  });

  group('FamilyPage widget', () {
    testWidgets('RTL dashboard shows children summary and members', (
      tester,
    ) async {
      // Tall surface so the lazy ListView builds every member tile.
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(home: FamilyPage(store: MemoryFamilyStore(sampleFamily()))),
      );
      await tester.pumpAndSettle();

      expect(find.text('لوحة ولي الأمر'), findsOneWidget);
      expect(find.text('420'), findsOneWidget); // total memorized
      expect(find.text('125'), findsOneWidget); // total points
      expect(find.text('نور'), findsOneWidget);
      expect(find.text('عمر'), findsOneWidget);
      expect(find.text('أبو نور'), findsOneWidget);
      final directionality = tester.widget<Directionality>(
        find
            .descendant(
              of: find.byType(FamilyPage),
              matching: find.byType(Directionality),
            )
            .first,
      );
      expect(directionality.textDirection, TextDirection.rtl);
    });

    testWidgets('add member through the UI persists to the store', (
      tester,
    ) async {
      // Tall surface: the optional-account section sits above the
      // family list, so the new member tile is below the fold at
      // the default test size.
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryFamilyStore();
      await tester.pumpWidget(MaterialApp(home: FamilyPage(store: store)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('إضافة فرد'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'الاسم'), 'ليلى');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();

      expect(find.text('ليلى'), findsOneWidget);
      // First member defaults to guardian (parent sets up first);
      // children are added afterwards with guardian consent.
      expect((await store.load()).guardians.single.name, 'ليلى');
    });

    testWidgets('export dialog writes via injected writer', (tester) async {
      String? written;
      await tester.pumpWidget(
        MaterialApp(
          home: FamilyPage(
            store: MemoryFamilyStore(sampleFamily()),
            exportWriter: (contents) async {
              written = contents;
              return '/tmp/test-export.json';
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('تصدير محمي بكلمة مرور'));
      await tester.pumpAndSettle();
      // Honest security note is shown, not oversold.
      expect(find.textContaining('لم يُدقَّق أمنيًا'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'كلمة المرور (٨ أحرف على الأقل)'),
        'password-123',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'تأكيد كلمة المرور'),
        'password-123',
      );
      // Argon2id runs in a real isolate; testWidgets' FakeAsync zone
      // would never deliver its reply under pumpAndSettle, so tap and
      // wait for the export in real async time.
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'تصدير'));
        for (var i = 0; i < 100 && written == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      });
      await tester.pumpAndSettle();

      expect(written, isNotNull);
      expect(find.textContaining('/tmp/test-export.json'), findsOneWidget);
      // And what was written really imports back.
      final reimported = await tester.runAsync(
        () => importFamily(written!, 'password-123'),
      );
      expect(reimported!.totalMemorizedAyahs, 420);
    });
  });
}
