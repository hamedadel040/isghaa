// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات الاسترجاع اليدوي الآمن: معاينة فروق، نسخة أمان قبل
/// الاسترجاع، تراجع تلقائي عند الفشل، تراجع يدوي، استرجاع نسخة
/// ما قبل الترقية وحظر بيانات أحدث، وصفحة الاسترجاع.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/backup_restore.dart';
import 'package:muaalem_app/backup_restore_page.dart';
import 'package:muaalem_app/data_migrations.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _localState =
    '{"v":1,"lastPosition":{"surah":2,"ayah":255},'
    '"bookmarks":["2:255"],"memorized":["1:1"]}';

/// ملف v1 صريح أصيل (نفس fixture الترحيل في settings_test).
const _legacyBackupV1 =
    '{"format":"isghaa-backup","version":1,"app":"إصغاء",'
    '"exportedAt":"2026-12-18T00:00:00.000Z","entries":{'
    '"isghaa.local_state.v1":{"type":"string","value":'
    '"{\\"v\\":1,\\"lastPosition\\":{\\"surah\\":2,\\"ayah\\":255},'
    '\\"bookmarks\\":[\\"2:255\\"],\\"memorized\\":[\\"1:1\\"]}"},'
    '"isghaa.hijri.offset_days.v1":{"type":"int","value":-1},'
    '"isghaa.language.v1":{"type":"string","value":"ar"}},'
    '"downloads":[],"checksum":"5a3795f8"}';

String _migrationSlot({
  int from = 1,
  int to = 2,
  Map<String, Object?> entries = const {},
}) => jsonEncode({
  'format': 'isghaa-migration-backup',
  'fromVersion': from,
  'toVersion': to,
  'createdAt': '2026-12-19T00:00:00.000Z',
  'entries': entries,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('معاينة الفروق', () {
    test('استبدال/إضافة/حذف/بلا تغيير دون كتابة أي شيء', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': '{"v":1}', // سيُستبدل
        'isghaa.language.v1': 'ar', // بلا تغيير
        'isghaa.quiz_history.v1': '{"v":1,"results":[]}', // سيُحذف
        'isghaa.dev_endpoint.api_key.v1': 'SECRET',
      });
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      final parsed = service.backupService.parse(_legacyBackupV1);
      final preview = await service.preview(parsed);

      expect(preview.replace.map((i) => i.key), ['isghaa.local_state.v1']);
      expect(preview.add.map((i) => i.key), ['isghaa.hijri.offset_days.v1']);
      expect(preview.unchanged.map((i) => i.key), ['isghaa.language.v1']);
      expect(preview.remove.map((i) => i.key), ['isghaa.quiz_history.v1']);
      expect(preview.hasRemovals, isTrue);
      expect(preview.changesAnything, isTrue);
      // المعاينة لا تكتب: لا أمان ولا تغيير.
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
      expect(prefs.containsKey(kPreRestoreSafetyKey), isFalse);
    });
  });

  group('استرجاع آمن وتراجع', () {
    test('نسخة أمان قبل، استبدال كامل، أسرار لا تُمس، وتراجع يعود', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': '{"v":1}',
        'isghaa.quiz_history.v1': '{"v":1,"results":[]}',
        'isghaa.dev_endpoint.api_key.v1': 'SECRET',
        'isghaa.future_feature.v1': '{"x":1}',
        kSchemaMarkerKey: kLocalDataSchemaVersion,
      });
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService(
        clock: () => DateTime.utc(2026, 12, 19),
      );
      final parsed = service.backupService.parse(_legacyBackupV1);

      final result = await service.applyWithSafety(parsed);
      expect(result.report.restoredKeys, hasLength(3));
      expect(result.report.removedKeys, ['isghaa.quiz_history.v1']);
      expect(result.safety.reason, SafetyReason.manualRestore);
      expect(prefs.getString('isghaa.local_state.v1'), _localState);
      expect(prefs.containsKey('isghaa.quiz_history.v1'), isFalse);
      expect(prefs.getString('isghaa.dev_endpoint.api_key.v1'), 'SECRET');
      expect(prefs.getString('isghaa.future_feature.v1'), '{"x":1}');
      expect(prefs.getInt(kSchemaMarkerKey), kLocalDataSchemaVersion);
      expect(prefs.containsKey(kPreRestoreSafetyKey), isTrue);

      final status = await service.status();
      expect(status.safety, isNotNull);
      expect(status.safetyCorrupt, isFalse);

      // التراجع يعيد الحالة قبل الاسترجاع حرفيًا.
      final undo = await service.undoLastRestore();
      expect(undo.safety.reason, SafetyReason.undoRestore);
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
      expect(prefs.getString('isghaa.quiz_history.v1'), '{"v":1,"results":[]}');
      expect(prefs.containsKey('isghaa.hijri.offset_days.v1'), isFalse);
      expect(prefs.getString('isghaa.dev_endpoint.api_key.v1'), 'SECRET');

      // والتراجع عن التراجع يعيد حالة الاسترجاع.
      await service.undoLastRestore();
      expect(prefs.getString('isghaa.local_state.v1'), _localState);
    });

    test('فشل في منتصف التطبيق = تراجع كامل معلن، بلا فقد', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': '{"v":1}',
        'isghaa.quiz_history.v1': '{"v":1,"results":[]}',
      });
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      // نسخة مصنوعة برمجيًا: عنصر سليم يُكتب ثم عنصر بنوع مستحيل
      // يرمي في المنتصف (محاكاة فشل كتابة/تحقق حقيقي).
      final parsed = ParsedBackup(
        version: 1,
        exportedAt: null,
        entries: {
          'isghaa.local_state.v1': _localState,
          'isghaa.language.v1': true,
        },
        downloads: const [],
      );
      await expectLater(
        service.applyWithSafety(parsed),
        throwsA(
          isA<BackupException>().having(
            (e) => e.kind,
            'kind',
            BackupErrorKind.restoreRolledBack,
          ),
        ),
      );
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
      expect(prefs.getString('isghaa.quiz_history.v1'), '{"v":1,"results":[]}');
      expect(prefs.containsKey('isghaa.language.v1'), isFalse);
      // نسخة الأمان باقية للتراجع اليدوي أيضًا.
      expect(prefs.containsKey(kPreRestoreSafetyKey), isTrue);
    });

    test('تعذّر نسخة الأمان (حجم ضخم) يلغي قبل لمس أي شيء', () async {
      final huge = 'x' * (kSafetySnapshotMaxChars + 1);
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': huge,
        'isghaa.quiz_history.v1': '{"v":1,"results":[]}',
      });
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      final parsed = service.backupService.parse(_legacyBackupV1);
      await expectLater(
        service.applyWithSafety(parsed),
        throwsA(
          isA<BackupException>().having(
            (e) => e.kind,
            'kind',
            BackupErrorKind.safetyCopyFailed,
          ),
        ),
      );
      expect(prefs.getString('isghaa.local_state.v1'), huge);
      expect(prefs.containsKey(kPreRestoreSafetyKey), isFalse);
    });

    test('تراجع بلا نسخة أمان يرفض ولا يغير شيئًا', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': '{"v":1}',
      });
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      await expectLater(
        service.undoLastRestore(),
        throwsA(isA<BackupException>()),
      );
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
    });

    test('خانة أمان مصنوعة بمفتاح سرّي تُعدّ تالفة ولا تُطبق', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': '{"v":1}',
        'isghaa.dev_endpoint.api_key.v1': 'REAL-SECRET',
        kPreRestoreSafetyKey: jsonEncode({
          'format': 'isghaa-pre-restore-safety',
          'version': 1,
          'reason': 'manualRestore',
          'createdAt': '2026-12-19T00:00:00.000Z',
          'entries': {
            'isghaa.dev_endpoint.api_key.v1': {
              'type': 'string',
              'value': 'INJECTED',
            },
          },
          'downloads': [],
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      final status = await service.status();
      expect(status.safety, isNull);
      expect(status.safetyCorrupt, isTrue);
      await expectLater(
        service.undoLastRestore(),
        throwsA(isA<BackupException>()),
      );
      expect(prefs.getString('isghaa.dev_endpoint.api_key.v1'), 'REAL-SECRET');
    });

    test(
      'مفضلة الدرج في لقطة الأمان: تُحذف بالاستعادة وتعود بالتراجع',
      () async {
        SharedPreferences.setMockInitialValues({
          'isghaa.local_state.v1': '{"v":1}',
          kDrawerFavoritesKey: ['hadith', 'zakat'],
          kSchemaMarkerKey: kLocalDataSchemaVersion,
        });
        final prefs = await SharedPreferences.getInstance();
        final service = BackupRestoreService();
        // نسخة قديمة بلا مفضلة: معاينتها حذف، وتطبيقها يمسحها
        // بالاستبدال الكامل، لكن لقطة الأمان تحملها حرفيًا.
        final parsed = service.backupService.parse(_legacyBackupV1);
        final preview = await service.preview(parsed);
        expect(preview.remove.map((i) => i.key), contains(kDrawerFavoritesKey));
        await service.applyWithSafety(parsed);
        expect(prefs.containsKey(kDrawerFavoritesKey), isFalse);
        await service.undoLastRestore();
        expect(prefs.getStringList(kDrawerFavoritesKey), ['hadith', 'zakat']);
      },
    );

    test('حذف نسخة الأمان بطلب صريح', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': '{"v":1}',
      });
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      await service.applyWithSafety(
        service.backupService.parse(_legacyBackupV1),
      );
      expect(prefs.containsKey(kPreRestoreSafetyKey), isTrue);
      expect(await service.deleteSafetyCopy(), isTrue);
      expect(prefs.containsKey(kPreRestoreSafetyKey), isFalse);
      expect((await service.status()).safety, isNull);
    });

    test('خانة الأمان مسجلة ولا تدخل التصدير ولا لقطة الترقية', () async {
      final item = localDataItemForKey(kPreRestoreSafetyKey);
      expect(item, isNotNull);
      expect(item!.inBackup, isFalse);
      expect(kMigrationExcludedKeys, contains(kPreRestoreSafetyKey));
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': _localState,
        kPreRestoreSafetyKey: '{"safety":"marker-xyz"}',
      });
      final backup = LocalBackupService();
      final envelope = await backup.exportJson(password: 'correct-horse-42');
      final parsed = await backup.parseAsync(
        envelope,
        password: 'correct-horse-42',
      );
      expect(parsed.entries.keys, isNot(contains(kPreRestoreSafetyKey)));
      expect(envelope, isNot(contains('marker-xyz')));
    });
  });

  group('حالة المخطط ونسخة ما قبل الترقية', () {
    test('حالات المخطط: جديد/محدث/قيد ترقية/أحدث/تالف', () async {
      final service = BackupRestoreService();
      SharedPreferences.setMockInitialValues({});
      expect(
        (await service.status()).schemaState,
        LocalSchemaState.freshInstall,
      );
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion,
      });
      expect((await service.status()).schemaState, LocalSchemaState.upToDate);
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': '{"v":1}',
      });
      expect(
        (await service.status()).schemaState,
        LocalSchemaState.pendingUpgrade,
      );
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion + 5,
      });
      final newer = await service.status();
      expect(newer.schemaState, LocalSchemaState.newerThanApp);
      expect(newer.deviceSchemaVersion, kLocalDataSchemaVersion + 5);
      SharedPreferences.setMockInitialValues({kSchemaMarkerKey: 'تالف'});
      expect(
        (await service.status()).schemaState,
        LocalSchemaState.corruptMarker,
      );
    });

    test('استرجاع ما قبل الترقية: معاينة وأمان ومجهول يُتخطى', () async {
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion,
        'isghaa.local_state.v1': '{"v":1}',
        'isghaa.quiz_history.v1': '{"v":1,"results":[]}',
        kMigrationBackupKey: _migrationSlot(
          entries: {
            'isghaa.local_state.v1': {'type': 'string', 'value': _localState},
            'isghaa.future_feature.v1': {'type': 'string', 'value': '{"x":1}'},
            'isghaa.dev_endpoint.api_key.v1': {
              'type': 'string',
              'value': 'INJECTED',
            },
          },
        ),
      });
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      final status = await service.status();
      expect(status.migrationBackup, isNotNull);
      expect(status.migrationBackup!.knownItems, hasLength(1));
      expect(status.migrationBackup!.unknownCount, 2);

      final preview = await service.previewMigrationBackup();
      expect(preview, isNotNull);
      expect(preview!.replace.map((i) => i.key), ['isghaa.local_state.v1']);
      expect(preview.remove.map((i) => i.key), ['isghaa.quiz_history.v1']);

      final result = await service.restoreMigrationBackup();
      expect(result.safety.reason, SafetyReason.migrationRestore);
      expect(result.report.downloadsSkipped, 2);
      expect(prefs.getString('isghaa.local_state.v1'), _localState);
      expect(prefs.containsKey('isghaa.quiz_history.v1'), isFalse);
      expect(prefs.containsKey('isghaa.future_feature.v1'), isFalse);
      expect(prefs.containsKey('isghaa.dev_endpoint.api_key.v1'), isFalse);
      expect(prefs.getInt(kSchemaMarkerKey), kLocalDataSchemaVersion);
      // خانة ما قبل الترقية تبقى حتى يحذفها المستخدم صراحة.
      expect(prefs.containsKey(kMigrationBackupKey), isTrue);

      await service.undoLastRestore();
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
      expect(prefs.getString('isghaa.quiz_history.v1'), '{"v":1,"results":[]}');

      expect(await service.deleteMigrationBackup(), isTrue);
      expect(prefs.containsKey(kMigrationBackupKey), isFalse);
    });

    test('مفضلة الدرج في نسخة ما قبل الترقية تُسترجع قائمة', () async {
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion,
        kDrawerFavoritesKey: ['kids'],
        kMigrationBackupKey: _migrationSlot(
          entries: {
            kDrawerFavoritesKey: {
              'type': 'stringList',
              'value': ['hadith', 'zakat'],
            },
          },
        ),
      });
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      final status = await service.status();
      expect(
        status.migrationBackup!.knownItems.map((i) => i.key),
        contains(kDrawerFavoritesKey),
      );
      await service.restoreMigrationBackup();
      expect(prefs.getStringList(kDrawerFavoritesKey), ['hadith', 'zakat']);
      // والتراجع يعيد مفضلة ما قبل الاسترجاع من لقطة الأمان.
      await service.undoLastRestore();
      expect(prefs.getStringList(kDrawerFavoritesKey), ['kids']);
    });

    test('بيانات أحدث أو علامة تالفة: استرجاع الترقية محظور', () async {
      final slot = _migrationSlot(
        entries: {
          'isghaa.local_state.v1': {'type': 'string', 'value': _localState},
        },
      );
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion + 1,
        'isghaa.local_state.v1': '{"v":1}',
        kMigrationBackupKey: slot,
      });
      var prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      await expectLater(
        service.restoreMigrationBackup(),
        throwsA(
          isA<BackupException>().having(
            (e) => e.kind,
            'kind',
            BackupErrorKind.unsupportedVersion,
          ),
        ),
      );
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
      expect(prefs.containsKey(kPreRestoreSafetyKey), isFalse);

      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: 'تالف',
        'isghaa.local_state.v1': '{"v":1}',
        kMigrationBackupKey: slot,
      });
      prefs = await SharedPreferences.getInstance();
      await expectLater(
        service.restoreMigrationBackup(),
        throwsA(isA<BackupException>()),
      );
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
    });

    test('خانة ترقية تالفة تظهر كذلك ولا تُسترجع', () async {
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion,
        kMigrationBackupKey: 'ليس JSON',
      });
      final service = BackupRestoreService();
      final status = await service.status();
      expect(status.migrationBackup, isNull);
      expect(status.migrationBackupCorrupt, isTrue);
      expect(await service.previewMigrationBackup(), isNull);
      await expectLater(
        service.restoreMigrationBackup(),
        throwsA(isA<BackupException>()),
      );
    });
  });

  group('صفحة الاسترجاع اليدوي', () {
    Future<void> pumpPage(
      WidgetTester tester, {
      AppLanguage language = AppLanguage.ar,
      Future<String?> Function()? pickBackupText,
      Future<String?> Function()? readSavedBackupText,
      VoidCallback? onRestored,
    }) async {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: AppLanguageScope(
            language: language,
            child: BackupRestorePage(
              pickBackupText: pickBackupText,
              readSavedBackupText: readSavedBackupText,
              onRestored: onRestored,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('لصق نسخة قديمة: معاينة فروق وتأكيد واسترجاع وتراجع', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion,
        'isghaa.local_state.v1': '{"v":1}',
        'isghaa.quiz_history.v1': '{"v":1,"results":[]}',
      });
      var restoredCalls = 0;
      await pumpPage(tester, onRestored: () => restoredCalls++);
      expect(find.text('الاسترجاع اليدوي'), findsOneWidget);
      expect(find.textContaining('لا توجد نسخة أمان بعد'), findsOneWidget);
      expect(find.textContaining('أحدث شكل يدعمه'), findsOneWidget);

      final field = find.byKey(const ValueKey('manual-restore-paste-field'));
      await tester.ensureVisible(field);
      await tester.enterText(field, _legacyBackupV1);
      await tester.tap(find.byKey(const ValueKey('manual-restore-verify')));
      await tester.pumpAndSettle();

      // معاينة: تحذير غير مشفّرة + مجموعات الفروق، وبلا أي كتابة بعد.
      expect(
        find.byKey(const ValueKey('manual-restore-preview')),
        findsOneWidget,
      );
      expect(find.textContaining('نسخة قديمة غير مشفّرة'), findsOneWidget);
      expect(find.textContaining('سيُستبدل'), findsWidgets);
      expect(find.textContaining('سيُحذف من الجهاز'), findsWidgets);
      expect(find.textContaining('نتائج الاختبارات'), findsWidgets);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
      expect(prefs.containsKey(kPreRestoreSafetyKey), isFalse);

      await tester.ensureVisible(
        find.byKey(const ValueKey('manual-restore-apply')),
      );
      await tester.tap(find.byKey(const ValueKey('manual-restore-apply')));
      await tester.pumpAndSettle();
      expect(find.text('تأكيد الاسترجاع'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('manual-restore-confirm')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('manual-restore-result')),
        findsOneWidget,
      );
      expect(prefs.getString('isghaa.local_state.v1'), _localState);
      expect(prefs.containsKey('isghaa.quiz_history.v1'), isFalse);
      expect(prefs.containsKey(kPreRestoreSafetyKey), isTrue);
      expect(restoredCalls, 1);

      // التراجع من نفس الصفحة.
      await tester.ensureVisible(
        find.byKey(const ValueKey('manual-restore-undo')),
      );
      await tester.tap(find.byKey(const ValueKey('manual-restore-undo')));
      await tester.pumpAndSettle();
      expect(find.text('التراجع عن آخر استرجاع؟'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('manual-restore-undo-confirm')),
      );
      await tester.pumpAndSettle();
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
      expect(prefs.getString('isghaa.quiz_history.v1'), '{"v":1,"results":[]}');
      expect(restoredCalls, 2);
    });

    testWidgets('ملف تالف ونسخة أحدث: رفض واضح وبلا مساس بالبيانات', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': '{"v":1}',
      });
      await pumpPage(tester);
      final prefs = await SharedPreferences.getInstance();
      final field = find.byKey(const ValueKey('manual-restore-paste-field'));

      await tester.enterText(field, 'هذا ليس ملف نسخة');
      await tester.tap(find.byKey(const ValueKey('manual-restore-verify')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('manual-restore-error')),
        findsOneWidget,
      );
      expect(find.textContaining('تالف أو ليس JSON'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('manual-restore-preview')),
        findsNothing,
      );
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');

      await tester.enterText(
        field,
        '{"format":"isghaa-backup","version":99,"entries":{}}',
      );
      await tester.tap(find.byKey(const ValueKey('manual-restore-verify')));
      await tester.pumpAndSettle();
      expect(find.textContaining('إصدار النسخة 99'), findsOneWidget);
      expect(find.textContaining('حدّث التطبيق'), findsOneWidget);
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
      expect(prefs.containsKey(kPreRestoreSafetyKey), isFalse);
    });

    testWidgets('اختيار ملف وملف محفوظ غائب', (tester) async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': '{"v":1}',
      });
      await pumpPage(
        tester,
        pickBackupText: () async => _legacyBackupV1,
        readSavedBackupText: () async => null,
      );
      await tester.tap(find.byKey(const ValueKey('manual-restore-saved-file')));
      await tester.pumpAndSettle();
      expect(find.textContaining('لا توجد نسخة محفوظة'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('manual-restore-pick-file')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('manual-restore-preview')),
        findsOneWidget,
      );
    });

    testWidgets('نسخة ما قبل الترقية: معاينة واسترجاع من الصفحة', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion,
        'isghaa.local_state.v1': '{"v":1}',
        kMigrationBackupKey: _migrationSlot(
          entries: {
            'isghaa.local_state.v1': {'type': 'string', 'value': _localState},
          },
        ),
      });
      await pumpPage(tester);
      expect(find.textContaining('نسخة ما قبل ترقية بتاريخ'), findsOneWidget);
      final apply = find.byKey(
        const ValueKey('manual-restore-migration-apply'),
      );
      await tester.ensureVisible(apply);
      await tester.tap(apply);
      await tester.pumpAndSettle();
      expect(find.text('استرجاع نسخة ما قبل الترقية؟'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('manual-restore-migration-confirm')),
      );
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('isghaa.local_state.v1'), _localState);
      expect(prefs.containsKey(kPreRestoreSafetyKey), isTrue);
      expect(
        find.textContaining('تم استرجاع نسخة ما قبل الترقية'),
        findsOneWidget,
      );
    });

    testWidgets('بيانات أحدث: زر استرجاع الترقية معطّل مع شرح', (tester) async {
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion + 1,
        kMigrationBackupKey: _migrationSlot(
          entries: {
            'isghaa.local_state.v1': {'type': 'string', 'value': _localState},
          },
        ),
      });
      await pumpPage(tester);
      expect(find.textContaining('لن نلمس بياناتك الأحدث'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('manual-restore-migration-apply')),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('الإنجليزية والإندونيسية: عنوان وبطاقات مترجمة', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion,
      });
      await pumpPage(tester, language: AppLanguage.en);
      expect(find.text('Manual restore'), findsOneWidget);
      expect(find.text('Restore from a backup'), findsOneWidget);
      expect(find.text('Safety copy & undo'), findsOneWidget);
      expect(find.textContaining('newest layout'), findsOneWidget);

      await pumpPage(tester, language: AppLanguage.id);
      expect(find.text('Pemulihan manual'), findsOneWidget);
      expect(find.text('Pulihkan dari cadangan'), findsOneWidget);
      expect(find.text('Salinan pengaman & pembatalan'), findsOneWidget);
    });
  });

  group('تنقية مفتاح من النسخ المحلية', () {
    Map<String, Object?> entry(String value) => {
      'type': 'string',
      'value': value,
    };

    test('حذف الأطفال يزيل مدخلهم من النسختين ويبقي البقية', () async {
      SharedPreferences.setMockInitialValues({
        kPreRestoreSafetyKey: jsonEncode({
          'format': 'isghaa-pre-restore-safety',
          'version': 1,
          'reason': 'manualRestore',
          'createdAt': '2026-12-19T00:00:00.000Z',
          'entries': {
            'isghaa.kids.v1': entry('KIDS-SECRET-NICKNAME'),
            'isghaa.language.v1': entry('ar'),
          },
          'downloads': <Object?>[],
        }),
        kMigrationBackupKey: _migrationSlot(
          entries: {
            'isghaa.kids.v1': entry('KIDS-SECRET-NICKNAME'),
            'isghaa.family.v1': entry('FAMILY-DATA'),
          },
        ),
      });
      final prefs = await SharedPreferences.getInstance();
      expect(await scrubKeyFromLocalCopies(prefs, 'isghaa.kids.v1'), isTrue);
      final safety = prefs.getString(kPreRestoreSafetyKey)!;
      final migration = prefs.getString(kMigrationBackupKey)!;
      expect(safety, isNot(contains('KIDS-SECRET-NICKNAME')));
      expect(migration, isNot(contains('KIDS-SECRET-NICKNAME')));
      // بقية مدخلات النسختين لم تُمس.
      expect(safety, contains('isghaa.language.v1'));
      expect(migration, contains('FAMILY-DATA'));
    });

    test('نسخة تالفة تحمل المفتاح تُحذف كلها؛ وغياب النسخ نجاح', () async {
      SharedPreferences.setMockInitialValues({
        kPreRestoreSafetyKey: 'corrupt isghaa.family.v1 FAMILY-DATA',
      });
      final prefs = await SharedPreferences.getInstance();
      expect(await scrubKeyFromLocalCopies(prefs, 'isghaa.family.v1'), isTrue);
      expect(prefs.containsKey(kPreRestoreSafetyKey), isFalse);
      expect(await scrubKeyFromLocalCopies(prefs, 'isghaa.family.v1'), isTrue);
    });
  });
}
