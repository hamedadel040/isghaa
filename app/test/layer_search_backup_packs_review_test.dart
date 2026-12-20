// SPDX-License-Identifier: AGPL-3.0-or-later
/// اختبارات مراجعة طبقة البحث/النسخ/الحزم/الإعدادات: سباقات
/// حفظ، قيم تالفة غير منتهية، تحقق بصمة متزامن وتبديل بين
/// التحقق والقراءة، سقوف قراءة ملفات، وفيض بطاقة نتيجة.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/backup_restore.dart';
import 'package:muaalem_app/content_packs.dart';
import 'package:muaalem_app/kids.dart' show sha256Hex;
import 'package:muaalem_app/pack_content.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/unified_search.dart';
import 'package:muaalem_app/unified_search_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DelayedSettingsStore implements SettingsStore {
  AppSettings stored = AppSettings();
  Completer<AppSettings>? loadGate;
  final List<Duration> saveDelays = [];
  bool failSaves = false;

  @override
  Future<AppSettings> load() =>
      loadGate?.future ?? Future.value(AppSettings.decode(stored.encode()));

  @override
  Future<void> save(AppSettings settings) async {
    final delay = saveDelays.isEmpty ? Duration.zero : saveDelays.removeAt(0);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (failSaves) throw StateError('disk full');
    stored = AppSettings.decode(settings.encode());
  }
}

ContentPack _pack(List<int> bytes) => ContentPack(
  id: 'translation-test',
  kind: PackKind.translation,
  titleAr: 'حزمة اختبار',
  titleNative: 'Test',
  version: '1.0.0',
  sourceNote: 'مصدر اختبار',
  files: [
    PackFile(
      name: 'data.json',
      sizeBytes: bytes.length,
      sha256: sha256Hex(bytes),
    ),
  ],
);

Future<ContentPackManager> _seeded(
  ContentPack pack,
  List<int> bytes,
  PackStore store,
) async {
  await store.appendPartial(pack.id, 'data.json', bytes);
  await store.commitPartial(pack.id, 'data.json');
  await store.writeManifest(
    jsonEncode({
      pack.id: {
        'version': pack.version,
        'bytes': bytes.length,
        'pinned': false,
      },
    }),
  );
  final manager = ContentPackManager(store: store, catalog: [pack]);
  await manager.load();
  return manager;
}

/// قراءة مثبت بطيئة ومعدودة: تحققان متزامنان يجب أن يتشاركا.
class _SlowCountingStore extends InMemoryPackStore {
  int installedReads = 0;

  @override
  Future<List<int>?> readInstalled(String packId, String fileName) async {
    installedReads++;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    return super.readInstalled(packId, fileName);
  }
}

/// سليم عند قراءة التحقق، مبدَّل بنفس الحجم عند قراءة العرض.
class _SwapAfterVerifyStore extends InMemoryPackStore {
  int installedReads = 0;

  @override
  Future<List<int>?> readInstalled(String packId, String fileName) async {
    installedReads++;
    final bytes = await super.readInstalled(packId, fileName);
    if (installedReads == 1 || bytes == null) return bytes;
    final swapped = List<int>.of(bytes);
    swapped[0] = swapped[0] == 0x7b ? 0x5b : 0x7b;
    return swapped;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SettingsController سباقات', () {
    test('تحميل متأخر لا يدهس تحديثًا حدث أثناءه', () async {
      final store = _DelayedSettingsStore()
        ..stored = AppSettings(cacheCapBytes: 50 * 1024 * 1024)
        ..loadGate = Completer<AppSettings>();
      final controller = SettingsController(store: store);
      final loading = controller.load();
      final updated = AppSettings(cacheCapBytes: 100 * 1024 * 1024);
      await controller.update(updated);
      store.loadGate!.complete(AppSettings(cacheCapBytes: 50 * 1024 * 1024));
      await loading;
      expect(controller.settings.cacheCapBytes, updated.cacheCapBytes);
    });

    test('حفظتان سريعتان تنتهيان بترتيب النداء على القرص', () async {
      final store = _DelayedSettingsStore()
        ..saveDelays.addAll([const Duration(milliseconds: 40), Duration.zero]);
      final controller = SettingsController(store: store);
      final first = controller.update(
        AppSettings(cacheCapBytes: 50 * 1024 * 1024),
      );
      final second = controller.update(
        AppSettings(cacheCapBytes: 100 * 1024 * 1024),
      );
      await Future.wait([first, second]);
      expect(store.stored.cacheCapBytes, 100 * 1024 * 1024);
    });

    test('فشل الحفظ يتراجع بالذاكرة لما على القرص ويرمي', () async {
      final store = _DelayedSettingsStore()..failSaves = true;
      final controller = SettingsController(store: store);
      await expectLater(
        controller.update(AppSettings(cacheCapBytes: 50 * 1024 * 1024)),
        throwsStateError,
      );
      expect(controller.settings.cacheCapBytes, AppSettings().cacheCapBytes);
    });
  });

  test('isEncryptedBackup لا يفك نصًا فوق حد الحجم', () {
    final huge =
        '{"format":"isghaa-backup","version":2,"pad":"'
        '${'x' * (LocalBackupService.maxBackupChars + 1)}"}';
    expect(LocalBackupService.isEncryptedBackup(huge), isFalse);
  });

  group('استرجاع آمن', () {
    test('قيمة double غير منتهية على الجهاز رفض مهيكل قبل اللمس', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': double.nan,
        'isghaa.language.v1': 'ar',
      });
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      final parsed = ParsedBackup(
        version: 1,
        exportedAt: null,
        entries: const {'isghaa.language.v1': 'en'},
        downloads: const [],
      );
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
      expect(prefs.getString('isghaa.language.v1'), 'ar');
      expect(prefs.containsKey(kPreRestoreSafetyKey), isFalse);
    });

    test('استرجاع وتراجع متزامنان يتسلسلان بترتيب النداء', () async {
      SharedPreferences.setMockInitialValues({'isghaa.language.v1': 'ar'});
      final prefs = await SharedPreferences.getInstance();
      final service = BackupRestoreService();
      final parsed = ParsedBackup(
        version: 1,
        exportedAt: null,
        entries: const {'isghaa.language.v1': 'en'},
        downloads: const [],
      );
      final restoring = service.applyWithSafety(parsed);
      final undoing = service.undoLastRestore();
      await restoring;
      await undoing;
      expect(prefs.getString('isghaa.language.v1'), 'ar');
    });
  });

  group('حزم المحتوى', () {
    test('تحققا بصمة متزامنان يتشاركان قراءة واحدة وينجحان', () async {
      final bytes = utf8.encode('{"a":1}');
      final store = _SlowCountingStore();
      final manager = await _seeded(_pack(bytes), bytes, store);
      final results = await Future.wait([
        manager.verifyInstalled('translation-test'),
        manager.verifyInstalled('translation-test'),
      ]);
      expect(results, [true, true]);
      expect(store.installedReads, 1);
    });

    test('تبديل الملف بين التحقق وقراءة العرض لا يُعرض', () async {
      final bytes = utf8.encode('{"a":1}');
      final store = _SwapAfterVerifyStore();
      final manager = await _seeded(_pack(bytes), bytes, store);
      final source = PackContentSource.forManager(manager);
      expect(
        await source.readPackText('translation-test', 'data.json'),
        isNull,
      );
    });

    test('مخزن الملفات لا يقرأ مانيفست/مثبتًا/جزءًا فوق السقف', () async {
      final dir = await Directory.systemTemp.createTemp('pack_caps_');
      addTearDown(() => dir.delete(recursive: true));
      final store = FilePackStore(dir, maxFileBytes: 8, maxManifestBytes: 8);
      await store.writeManifest('x' * 64);
      expect(await store.readManifest(), isNull);
      final packDir = Directory('${dir.path}/translation-test')
        ..createSync(recursive: true);
      File('${packDir.path}/data.json').writeAsBytesSync(List.filled(64, 1));
      File('${packDir.path}/data.json.part')
          .writeAsBytesSync(List.filled(64, 1));
      expect(
        await store.readInstalled('translation-test', 'data.json'),
        isNull,
      );
      expect(await store.readPartial('translation-test', 'data.json'), isEmpty);
    });
  });

  group('بحث موحد', () {
    test('استعلام ضخم يُحدّ ولا يكسر المطابقة', () {
      final index = UnifiedSearchIndex.fromEntries([
        SearchEntry(
          source: SearchSource.quran,
          ref: 'quran:2:255',
          title: 'سورة البقرة — الآية 255',
          location: 'الجزء 3',
          displayText: 'الله لا إله إلا هو الحي القيوم',
        ),
      ]);
      final outcome = index.search('الحي القيوم${' ' * 2000}ززز');
      expect(outcome.hits, hasLength(1));
    });

    testWidgets('بطاقة نتيجة بخط كبير وعرض ضيق بلا فيض', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final index = UnifiedSearchIndex.fromEntries([
        SearchEntry(
          source: SearchSource.quran,
          ref: 'quran:2:255',
          title: 'سورة البقرة — الآية 255',
          location: 'الجزء 3 — صفحة المصحف 42',
          displayText: 'الله لا إله إلا هو الحي القيوم',
        ),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(3)),
            child: child!,
          ),
          home: UnifiedSearchPage(index: index),
        ),
      );
      await tester.enterText(find.byType(TextField), 'الحي القيوم');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.textContaining('القيوم'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}
