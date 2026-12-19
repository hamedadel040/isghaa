// اختبارات ربط قراءة المحتوى بالحزم المنزلة: الترجمة/الرواية
// من الحزمة المثبتة السليمة، ورجوع آمن للمضمّن عند الغياب أو
// التلف أو إصدار غير إصدار الكتالوج أو فشل الخط/التحليل.
// بلا شبكة: مخزن ذاكرة وبايتات أصول حقيقية معدّلة بعلامة.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/content_packs.dart';
import 'package:muaalem_app/kids.dart' show sha256Hex;
import 'package:muaalem_app/pack_content.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/translation.dart';

const _marker = 'PACK-MARKER-TEXT';

/// بايتات ملف ترجمة حقيقي مع علامة في أول آية، حتى يتميز نص
/// الحزمة عن المضمّن في الاختبار دون اختراع بنية بيانات.
List<int> markedTranslationBytes(TranslationEdition edition) {
  final json = jsonDecode(
    File(edition.assetPath).readAsStringSync(),
  ) as Map<String, dynamic>;
  final surahs = json['surahs'] as List<dynamic>;
  final verses = (surahs.first as Map<String, dynamic>)['verses'] as List;
  (verses.first as Map<String, dynamic>)['t'] = _marker;
  return utf8.encode(jsonEncode(json));
}

List<int> markedRiwayaBytes(Riwaya riwaya) {
  final json = jsonDecode(
    File(riwaya.assetPath).readAsStringSync(),
  ) as Map<String, dynamic>;
  final surahs = json['surahs'] as List<dynamic>;
  final verses = (surahs.first as Map<String, dynamic>)['verses'] as List;
  verses[0] = _marker;
  return utf8.encode(jsonEncode(json));
}

PackFile packFile(String name, List<int> bytes, {bool isFont = false}) =>
    PackFile(
      name: name,
      sizeBytes: bytes.length,
      sha256: sha256Hex(bytes),
      isFont: isFont,
    );

ContentPack translationPack(
  TranslationEdition edition,
  List<int> bytes, {
  String version = '9.9.9',
}) => ContentPack(
  id: edition.packId,
  kind: PackKind.translation,
  titleAr: 'حزمة اختبار',
  titleNative: edition.label,
  version: version,
  sourceNote: 'مصدر اختبار',
  files: [packFile(edition.packFileName, bytes)],
);

ContentPack riwayaPack(
  Riwaya riwaya,
  List<int> textBytes,
  List<int> fontBytes, {
  String version = '9.9.9',
}) => ContentPack(
  id: riwaya.packId,
  kind: PackKind.riwaya,
  titleAr: 'حزمة اختبار',
  titleNative: riwaya.label,
  version: version,
  sourceNote: 'مصدر اختبار',
  fontFamily: riwaya.fontFamily,
  files: [
    packFile(riwaya.packFileName, textBytes),
    packFile('font.ttf', fontBytes, isFont: true),
  ],
);

/// يزرع حزمة «مثبتة» في المخزن والمانيفست كما لو نُزّلت،
/// ببايتات قد تختلف عن بصمات الكتالوج (محاكاة تلف) وبإصدار
/// مثبت قد يختلف عن إصدار الكتالوج (محاكاة قدم/حداثة).
Future<ContentPackManager> seededManager(
  List<ContentPack> catalog,
  Map<String, Map<String, List<int>>> installed, {
  Map<String, String> installedVersions = const {},
  Map<String, bool> pinned = const {},
  DateTime Function()? clock,
  PackStore? storeOverride,
}) async {
  final store = storeOverride ?? InMemoryPackStore();
  final manifest = <String, dynamic>{};
  for (final pack in catalog) {
    final files = installed[pack.id];
    if (files == null) continue;
    var total = 0;
    for (final entry in files.entries) {
      await store.appendPartial(pack.id, entry.key, entry.value);
      await store.commitPartial(pack.id, entry.key);
      total += entry.value.length;
    }
    manifest[pack.id] = {
      'version': installedVersions[pack.id] ?? pack.version,
      'bytes': total,
      'pinned': pinned[pack.id] ?? false,
    };
  }
  await store.writeManifest(jsonEncode(manifest));
  final manager = ContentPackManager(
    store: store,
    catalog: catalog,
    clock: clock,
  );
  await manager.load();
  return manager;
}

/// مخزن يعلّق قراءة المثبت حتى يُفتح الباب، لمحاكاة تحقق
/// بصمة جارٍ أثناء محاولة حذف من صفحة الحزم.
class GatedStore extends InMemoryPackStore {
  final Completer<void> gate = Completer<void>();
  bool gated = false;

  @override
  Future<List<int>?> readInstalled(String packId, String fileName) async {
    if (gated) await gate.future;
    return super.readInstalled(packId, fileName);
  }
}

List<int> flipped(List<int> bytes) {
  final copy = List<int>.of(bytes);
  copy[copy.length ~/ 2] = (copy[copy.length ~/ 2] + 1) % 256;
  return copy;
}

void main() {
  // الرجوع للمضمّن يقرأ rootBundle الحقيقي.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TranslationData.clearCacheForTesting();
    RiwayaData.clearCacheForTesting();
  });
  tearDown(() {
    TranslationData.clearCacheForTesting();
    RiwayaData.clearCacheForTesting();
  });

  group('ربط الكتالوج بالطبعات والروايات', () {
    test('كل طبعة ترجمة تقابل حزمة بملف مطابق وخط مطابق', () {
      for (final edition in TranslationEdition.values) {
        final pack = kContentPackCatalog.firstWhere(
          (p) => p.id == edition.packId,
          orElse: () => throw StateError('no pack for ${edition.key}'),
        );
        expect(pack.kind, PackKind.translation, reason: edition.key);
        expect(
          pack.files.map((f) => f.name),
          contains(edition.packFileName),
          reason: edition.key,
        );
        if (pack.files.any((f) => f.isFont)) {
          expect(pack.fontFamily, edition.fontFamily, reason: edition.key);
        }
      }
    });

    test('كل رواية تقابل حزمة بملف نص وخط مطابقين', () {
      for (final riwaya in Riwaya.values) {
        final pack = kContentPackCatalog.firstWhere(
          (p) => p.id == riwaya.packId,
          orElse: () => throw StateError('no pack for ${riwaya.name}'),
        );
        expect(pack.kind, PackKind.riwaya, reason: riwaya.name);
        expect(pack.fontFamily, riwaya.fontFamily, reason: riwaya.name);
        expect(pack.files.where((f) => !f.isFont).map((f) => f.name), [
          riwaya.packFileName,
        ], reason: riwaya.name);
        expect(
          pack.files.where((f) => f.isFont),
          hasLength(1),
          reason: riwaya.name,
        );
      }
    });
  });

  group('الترجمة من الحزمة أو المضمّن', () {
    test('حزمة مثبتة سليمة تُقرأ منها وتُعلَّم قيد الاستخدام', () async {
      final edition = TranslationEdition.english;
      final bytes = markedTranslationBytes(edition);
      final pack = translationPack(edition, bytes);
      final manager = await seededManager(
        [pack],
        {
          pack.id: {edition.packFileName: bytes},
        },
      );
      final data = await TranslationData.load(
        edition,
        packSource: PackContentSource.forManager(manager),
      );
      expect(data.origin, ContentOrigin.downloadedPack);
      expect(data.translationFor(1, 1)?.text, _marker);
      expect(data.totalEntries, 6236);
      expect(manager.stateOf(pack.id).pinned, isTrue);
      expect(manager.stateOf(pack.id).lastUsedAt, isNotNull);
    });

    test('غياب الحزمة رجوع للمضمّن', () async {
      final edition = TranslationEdition.english;
      final pack = translationPack(edition, markedTranslationBytes(edition));
      final manager = await seededManager([pack], {});
      final data = await TranslationData.load(
        edition,
        packSource: PackContentSource.forManager(manager),
      );
      expect(data.origin, ContentOrigin.bundled);
      expect(data.translationFor(1, 1)?.text, isNot(_marker));
      expect(data.totalEntries, 6236);
    });

    test('حزمة تالفة البصمة تُحذف ويرجع للمضمّن دون عرض التالف', () async {
      final edition = TranslationEdition.english;
      final bytes = markedTranslationBytes(edition);
      final pack = translationPack(edition, bytes);
      final manager = await seededManager(
        [pack],
        {
          pack.id: {edition.packFileName: flipped(bytes)},
        },
        pinned: {pack.id: true},
      );
      final data = await TranslationData.load(
        edition,
        packSource: PackContentSource.forManager(manager),
      );
      expect(data.origin, ContentOrigin.bundled);
      expect(data.translationFor(1, 1)?.text, isNot(_marker));
      final state = manager.stateOf(pack.id);
      expect(state.status, PackStatus.failed);
      expect(state.errorCode, PackErrorCode.checksumMismatch);
      expect(state.pinned, isFalse);
      expect(
        await manager.store.readInstalled(pack.id, edition.packFileName),
        isNull,
      );
    });

    test('حزمة أقدم من الكتالوج لا تُقرأ والمضمّن الأحدث يُعرض', () async {
      final edition = TranslationEdition.english;
      final bytes = markedTranslationBytes(edition);
      final pack = translationPack(edition, bytes, version: '2.0.0');
      final manager = await seededManager(
        [pack],
        {
          pack.id: {edition.packFileName: bytes},
        },
        installedVersions: {pack.id: '1.0.0'},
        pinned: {pack.id: true},
      );
      expect(manager.stateOf(pack.id).status, PackStatus.updateAvailable);
      final data = await TranslationData.load(
        edition,
        packSource: PackContentSource.forManager(manager),
      );
      expect(data.origin, ContentOrigin.bundled);
      expect(data.translationFor(1, 1)?.text, isNot(_marker));
      // لا تُحذف: التحديث من صفحة الحزم هو الطريق، وتثبيتها يُفك.
      expect(
        await manager.store.readInstalled(pack.id, edition.packFileName),
        isNotNull,
      );
      expect(manager.stateOf(pack.id).pinned, isFalse);
    });

    test('حزمة أحدث من الكتالوج لا تُقرأ بلا بصمات معروفة', () async {
      final edition = TranslationEdition.english;
      final bytes = markedTranslationBytes(edition);
      final pack = translationPack(edition, bytes, version: '1.0.0');
      final manager = await seededManager(
        [pack],
        {
          pack.id: {edition.packFileName: bytes},
        },
        installedVersions: {pack.id: '2.0.0'},
      );
      final data = await TranslationData.load(
        edition,
        packSource: PackContentSource.forManager(manager),
      );
      expect(data.origin, ContentOrigin.bundled);
      expect(data.translationFor(1, 1)?.text, isNot(_marker));
    });

    test('نص حزمة سليم البصمة فاسد البنية رجوع للمضمّن', () async {
      final edition = TranslationEdition.english;
      final garbage = utf8.encode('{"not":"translation data"}');
      final pack = translationPack(edition, garbage);
      final manager = await seededManager(
        [pack],
        {
          pack.id: {edition.packFileName: garbage},
        },
      );
      final data = await TranslationData.load(
        edition,
        packSource: PackContentSource.forManager(manager),
      );
      expect(data.origin, ContentOrigin.bundled);
      expect(data.totalEntries, 6236);
    });

    test('تثبيت لغة مختارة يفك تثبيت أختها، والاستخدام مرة باليوم', () async {
      final en = TranslationEdition.english;
      final tr = TranslationEdition.turkish;
      final enBytes = markedTranslationBytes(en);
      final trBytes = markedTranslationBytes(tr);
      final enPack = translationPack(en, enBytes);
      final trPack = translationPack(tr, trBytes);
      var now = DateTime(2026, 12, 19, 12);
      final manager = await seededManager(
        [enPack, trPack],
        {
          enPack.id: {en.packFileName: enBytes},
          trPack.id: {tr.packFileName: trBytes},
        },
        pinned: {trPack.id: true},
        clock: () => now,
      );
      final source = PackContentSource.forManager(manager, clock: () => now);
      await TranslationData.load(en, packSource: source);
      expect(manager.stateOf(enPack.id).pinned, isTrue);
      expect(manager.stateOf(trPack.id).pinned, isFalse);
      expect(manager.stateOf(enPack.id).lastUsedAt, now);

      now = now.add(const Duration(hours: 1));
      TranslationData.clearCacheForTesting();
      await TranslationData.load(en, packSource: source);
      expect(manager.stateOf(enPack.id).lastUsedAt, DateTime(2026, 12, 19, 12));

      now = now.add(const Duration(days: 2));
      TranslationData.clearCacheForTesting();
      await TranslationData.load(en, packSource: source);
      expect(manager.stateOf(enPack.id).lastUsedAt, now);
    });
  });

  group('الرواية من الحزمة أو المضمّن', () {
    test('حزمة سليمة تُقرأ منها وخطها يُحمَّل مرة واحدة', () async {
      final riwaya = Riwaya.warsh;
      final textBytes = markedRiwayaBytes(riwaya);
      final fontBytes = utf8.encode('fake-font-bytes');
      final pack = riwayaPack(riwaya, textBytes, fontBytes);
      final manager = await seededManager(
        [pack],
        {
          pack.id: {riwaya.packFileName: textBytes, 'font.ttf': fontBytes},
        },
      );
      final loadedFonts = <(String, List<int>)>[];
      final source = PackContentSource.forManager(
        manager,
        fontLoader: (family, bytes) async => loadedFonts.add((family, bytes)),
      );
      final data = await RiwayaData.load(riwaya, packSource: source);
      expect(data.origin, ContentOrigin.downloadedPack);
      expect(data.ayahText(1, 1), _marker);
      expect(data.totalAyahs, riwaya.expectedAyahs);
      expect(loadedFonts, hasLength(1));
      expect(loadedFonts.single.$1, riwaya.fontFamily);
      expect(loadedFonts.single.$2, fontBytes);
      expect(manager.stateOf(pack.id).pinned, isTrue);

      RiwayaData.clearCacheForTesting();
      final again = await RiwayaData.load(riwaya, packSource: source);
      expect(again.origin, ContentOrigin.downloadedPack);
      expect(loadedFonts, hasLength(1));
    });

    test('غياب الحزمة حالة نزّلها أولًا لا بديل من رواية أخرى', () async {
      final riwaya = Riwaya.qaloon;
      final pack = riwayaPack(
        riwaya,
        markedRiwayaBytes(riwaya),
        utf8.encode('font'),
      );
      final manager = await seededManager([pack], {});
      await expectLater(
        RiwayaData.load(
          riwaya,
          packSource: PackContentSource.forManager(manager),
        ),
        throwsA(
          isA<PackRequiredException>().having(
            (e) => e.packId,
            'packId',
            riwaya.packId,
          ),
        ),
      );
    });

    test('تلف خط الحزمة وحده يمنع عرض نصها ونزّلها أولًا', () async {
      final riwaya = Riwaya.doori;
      final textBytes = markedRiwayaBytes(riwaya);
      final fontBytes = utf8.encode('fake-font-bytes');
      final pack = riwayaPack(riwaya, textBytes, fontBytes);
      final manager = await seededManager(
        [pack],
        {
          pack.id: {
            riwaya.packFileName: textBytes,
            'font.ttf': flipped(fontBytes),
          },
        },
      );
      var fontLoads = 0;
      await expectLater(
        RiwayaData.load(
          riwaya,
          packSource: PackContentSource.forManager(
            manager,
            fontLoader: (family, bytes) async => fontLoads++,
          ),
        ),
        throwsA(isA<PackRequiredException>()),
      );
      expect(fontLoads, 0);
      expect(manager.stateOf(pack.id).status, PackStatus.failed);
    });

    test('فشل تحميل خط الحزمة نزّلها أولًا لا نص بخط غيره', () async {
      final riwaya = Riwaya.warsh;
      final textBytes = markedRiwayaBytes(riwaya);
      final fontBytes = utf8.encode('fake-font-bytes');
      final pack = riwayaPack(riwaya, textBytes, fontBytes);
      final manager = await seededManager(
        [pack],
        {
          pack.id: {riwaya.packFileName: textBytes, 'font.ttf': fontBytes},
        },
      );
      await expectLater(
        RiwayaData.load(
          riwaya,
          packSource: PackContentSource.forManager(
            manager,
            fontLoader: (family, bytes) async =>
                throw StateError('font failed'),
          ),
        ),
        throwsA(isA<PackRequiredException>()),
      );
      // الحزمة سليمة فلا تُحذف لفشل تحميل خط عابر.
      expect(manager.stateOf(pack.id).status, PackStatus.installed);
    });
  });

  group('حراس مصدر القراءة', () {
    test('حزمة مجهولة وملف خط ومزوّد فاشل/فارغ كلها رجوع صامت', () async {
      final edition = TranslationEdition.english;
      final bytes = markedTranslationBytes(edition);
      final pack = translationPack(edition, bytes);
      final manager = await seededManager(
        [pack],
        {
          pack.id: {edition.packFileName: bytes},
        },
      );
      final source = PackContentSource.forManager(manager);
      expect(await source.readPackText('no-such-pack', 'x.json'), isNull);
      expect(await source.readPackText(pack.id, 'missing.json'), isNull);
      expect(
        await PackContentSource(() async => throw StateError('no storage'))
            .readPackText(pack.id, edition.packFileName),
        isNull,
      );
      expect(
        await PackContentSource(() async => null)
            .readPackText(pack.id, edition.packFileName),
        isNull,
      );
    });

    test('تعذّر تخزين الحزم مدير معطّل وقراءة ترجع للمضمّن', () async {
      final manager = await createContentPackManager(
        documentsDirectory: () async => throw StateError('no documents'),
      );
      expect(manager.downloadsEnabled, isFalse);
      final source = PackContentSource.forManager(manager);
      expect(
        await source.readPackText(
          TranslationEdition.english.packId,
          TranslationEdition.english.packFileName,
        ),
        isNull,
      );
      manager.dispose();
    });

    test('حذف حزمة أثناء التحقق من بصمتها للقراءة يُرفض حتى ينتهي', () async {
      final edition = TranslationEdition.english;
      final bytes = markedTranslationBytes(edition);
      final pack = translationPack(edition, bytes);
      final store = GatedStore();
      final manager = await seededManager(
        [pack],
        {
          pack.id: {edition.packFileName: bytes},
        },
        storeOverride: store,
      );
      store.gated = true;
      final reading = PackContentSource.forManager(manager)
          .readPackText(pack.id, edition.packFileName);
      // دع التحقق يصل لقراءة المثبت المعلقة.
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        manager.delete(pack.id, force: true),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.alreadyDownloading,
          ),
        ),
      );
      store.gate.complete();
      expect(await reading, isNotNull);
      await manager.delete(pack.id, force: true);
      expect(manager.stateOf(pack.id).status, PackStatus.notDownloaded);
    });

    test('مدير على مجلد حقيقي فارغ: تنزيل مفعّل ولا حزمة للقراءة', () async {
      final dir = await Directory.systemTemp.createTemp('pack-content-');
      addTearDown(() => dir.delete(recursive: true));
      final manager = await createContentPackManager(
        documentsDirectory: () async => dir,
      );
      expect(manager.downloadsEnabled, isTrue);
      final source = PackContentSource.forManager(manager);
      expect(
        await source.readPackText(
          Riwaya.warsh.packId,
          Riwaya.warsh.packFileName,
        ),
        isNull,
      );
      manager.dispose();
    });
  });
}
