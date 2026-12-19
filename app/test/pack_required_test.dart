// SPDX-License-Identifier: AGPL-3.0-or-later
// بوابات نقل المحتوى غير المضمّن إلى الحزم: الأساسيات دون
// اتصال من أول تثبيت (حفص/أذكار/en/id)، وغير المضمّن غياب
// حزمته أو تلفها أو قدمها حالة «نزّلها أولًا» مهيكلة تعرض
// الحجم وزر التنزيل وتعيد المحاولة بعد التثبيت، بلا بديل من
// لغة/رواية أخرى وبلا حذف أي ملف مصدر من المستودع.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/content_packs.dart';
import 'package:muaalem_app/content_packs_page.dart';
import 'package:muaalem_app/kids.dart' show sha256Hex;
import 'package:muaalem_app/pack_content.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/translation.dart';
import 'package:muaalem_app/translation_page.dart';

/// جالب وهمي يخدم بايتات ملف واحد بمسار نشره، بلا شبكة.
class _FakeFetcher implements PackFetcher {
  _FakeFetcher(this.served);
  final Map<String, List<int>> served;

  @override
  Future<FetchResponse> fetch(Uri url, {required int rangeStart}) async {
    final key = url.pathSegments.skip(1).join('/');
    final full = served[key];
    if (full == null) {
      throw const PackException(PackErrorCode.httpError, '404');
    }
    final resumed = rangeStart > 0;
    return FetchResponse(
      body: Stream.value(resumed ? full.sublist(rangeStart) : full),
      resumed: resumed,
    );
  }
}

ContentPack _packFor(TranslationEdition edition, List<int> bytes) =>
    ContentPack(
      id: edition.packId,
      kind: PackKind.translation,
      titleAr: 'حزمة اختبار',
      titleNative: edition.label,
      version: '9.9.9',
      sourceNote: 'مصدر اختبار',
      files: [
        PackFile(
          name: edition.packFileName,
          sizeBytes: bytes.length,
          sha256: sha256Hex(bytes),
        ),
      ],
    );

Future<ContentPackManager> _manager(
  List<ContentPack> catalog, {
  PackFetcher? fetcher,
  Map<String, Map<String, List<int>>> installed = const {},
  Map<String, String> installedVersions = const {},
}) async {
  final store = InMemoryPackStore();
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
      'pinned': false,
    };
  }
  await store.writeManifest(jsonEncode(manifest));
  final manager = ContentPackManager(
    store: store,
    catalog: catalog,
    fetcher: fetcher,
    baseUri: fetcher == null ? null : Uri.parse(kContentPackBaseUri),
    networkProbe: () async => NetworkKind.wifi,
  );
  await manager.load();
  return manager;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TranslationData.clearCacheForTesting();
    RiwayaData.clearCacheForTesting();
  });
  tearDown(() {
    TranslationData.clearCacheForTesting();
    RiwayaData.clearCacheForTesting();
  });

  group('بوابة pubspec: ما بقي مضمّنًا وما خرج للحزم', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    test('الأساسيات دون اتصال مضمّنة', () {
      for (final asset in [
        'assets/quran/quran.json',
        'assets/quran/surah_index.json',
        'assets/adhkar/adhkar.json',
        'assets/translation/english_rwwad.json',
        'assets/translation/indonesian_affairs.json',
        'assets/fonts/AmiriQuran.ttf',
        'assets/fonts/NotoSansBengali-Regular.ttf',
        'assets/fonts/OFL.txt',
        'assets/fonts/OFL-NotoNastaliqUrdu.txt',
        'assets/fonts/OFL-NotoSansBengali.txt',
      ]) {
        expect(pubspec, contains(asset), reason: asset);
      }
    });

    test('غير الأساسي خرج من pubspec وبقي ملف مصدر في المستودع', () {
      for (final asset in [
        'assets/translation/turkish_rwwad.json',
        'assets/translation/urdu_junagarhi.json',
        'assets/translation/bengali_rwwad.json',
        'assets/translation/french_rashid.json',
        'assets/translation/spanish_garcia.json',
        'assets/translation/chinese_suliman.json',
        'assets/translation/japanese_saeedsato.json',
        'assets/translation/russian_rwwad.json',
        'assets/translation/portuguese_nasr.json',
        'assets/riwayat/warsh.json',
        'assets/riwayat/qaloon.json',
        'assets/riwayat/doori.json',
        'assets/fonts/NotoNastaliqUrdu-Regular.ttf',
        'assets/riwayat/warsh.10.ttf',
        'assets/riwayat/qaloon.10.ttf',
        'assets/riwayat/doori.9.ttf',
      ]) {
        expect(pubspec, isNot(contains(asset)), reason: asset);
        // لا حذف محتوى: الملف مصدر بناء الحزمة وبصمتها.
        expect(File(asset).existsSync(), isTrue, reason: asset);
      }
      for (final family in ['KFGQPCWarsh', 'KFGQPCQaloon', 'KFGQPCDoori']) {
        expect(pubspec, isNot(contains('family: $family')), reason: family);
      }
    });

    test('أعلام التضمين تطابق pubspec', () {
      expect(TranslationEdition.english.isBundled, isTrue);
      expect(TranslationEdition.indonesian.isBundled, isTrue);
      for (final edition in TranslationEdition.values) {
        if (edition == TranslationEdition.english ||
            edition == TranslationEdition.indonesian) {
          continue;
        }
        expect(edition.isBundled, isFalse, reason: edition.key);
      }
      for (final riwaya in Riwaya.values) {
        expect(riwaya.isBundled, isFalse, reason: riwaya.name);
      }
    });
  });

  group('حالة نزّلها أولًا عند غياب/تلف/قدم الحزمة', () {
    test('ترجمة غير مضمّنة بلا حزمة: PackRequired بمعرّفها', () async {
      final edition = TranslationEdition.turkish;
      final manager = await _manager([
        _packFor(edition, File(edition.assetPath).readAsBytesSync()),
      ]);
      await expectLater(
        TranslationData.load(
          edition,
          packSource: PackContentSource.forManager(manager),
        ),
        throwsA(
          isA<PackRequiredException>().having(
            (e) => e.packId,
            'packId',
            'translation-tr',
          ),
        ),
      );
    });

    test('حزمة تالفة البصمة تُحذف ونزّلها أولًا لا نص تالف', () async {
      final edition = TranslationEdition.urdu;
      final bytes = File(edition.assetPath).readAsBytesSync();
      final corrupt = List<int>.of(bytes);
      corrupt[corrupt.length ~/ 2] = (corrupt[corrupt.length ~/ 2] + 1) % 256;
      final pack = _packFor(edition, bytes);
      final manager = await _manager(
        [pack],
        installed: {
          pack.id: {edition.packFileName: corrupt},
        },
      );
      await expectLater(
        TranslationData.load(
          edition,
          packSource: PackContentSource.forManager(manager),
        ),
        throwsA(isA<PackRequiredException>()),
      );
      expect(manager.stateOf(pack.id).status, PackStatus.failed);
      expect(
        manager.stateOf(pack.id).errorCode,
        PackErrorCode.checksumMismatch,
      );
      expect(
        await manager.store.readInstalled(pack.id, edition.packFileName),
        isNull,
      );
    });

    test('حزمة أقدم من الكتالوج: نزّلها أولًا (تحديث) لا قراءة قديم', () async {
      final edition = TranslationEdition.french;
      final bytes = File(edition.assetPath).readAsBytesSync();
      final pack = _packFor(edition, bytes);
      final manager = await _manager(
        [pack],
        installed: {
          pack.id: {edition.packFileName: bytes},
        },
        installedVersions: {pack.id: '1.0.0'},
      );
      expect(manager.stateOf(pack.id).status, PackStatus.updateAvailable);
      await expectLater(
        TranslationData.load(
          edition,
          packSource: PackContentSource.forManager(manager),
        ),
        throwsA(isA<PackRequiredException>()),
      );
      // القديمة لا تُحذف: التحديث من البوابة هو الطريق.
      expect(
        await manager.store.readInstalled(pack.id, edition.packFileName),
        isNotNull,
      );
    });

    test('المضمّنة en بلا حزمة تعمل دون اتصال من أول تثبيت', () async {
      final edition = TranslationEdition.english;
      final manager = await _manager([
        _packFor(edition, File(edition.assetPath).readAsBytesSync()),
      ]);
      final data = await TranslationData.load(
        edition,
        packSource: PackContentSource.forManager(manager),
      );
      expect(data.origin, ContentOrigin.bundled);
      expect(data.totalEntries, 6236);
    });
  });

  group('بوابة الواجهة', () {
    testWidgets('تعرض الحجم وزر التنزيل وتعيد المحاولة بعد التثبيت', (
      tester,
    ) async {
      final edition = TranslationEdition.turkish;
      final bytes = File(edition.assetPath).readAsBytesSync();
      final pack = _packFor(edition, bytes);
      final manager = await _manager([
        pack,
      ], fetcher: _FakeFetcher({pack.remotePath(pack.files.single): bytes}));
      var retries = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PackRequiredView(
              packId: pack.id,
              manager: manager,
              onRetry: () => retries++,
            ),
          ),
        ),
      );
      await tester.pump();
      // الحجم معروض قبل أي تنزيل، ولا تنزيل تلقائي.
      expect(
        find.textContaining(formatPackBytes(pack.totalBytes)),
        findsWidgets,
      );
      expect(manager.stateOf(pack.id).status, PackStatus.notDownloaded);
      expect(retries, 0);

      await tester.tap(find.byIcon(Icons.download_outlined));
      // التنزيل والتحقق من البصمة عمل فعلي غير متزامن.
      for (var i = 0; i < 50 && retries == 0; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      expect(manager.stateOf(pack.id).status, PackStatus.installed);
      expect(retries, 1);
    });

    testWidgets('صفحة الترجمة: بوابة لغير المضمّنة ورجوع للمضمّنة دون شبكة', (
      tester,
    ) async {
      final edition = TranslationEdition.turkish;
      final pack = _packFor(edition, File(edition.assetPath).readAsBytesSync());
      // بلا جالب: لا شبكة في الاختبار، والبوابة وحدها تظهر.
      final manager = await _manager([pack]);
      await tester.pumpWidget(
        MaterialApp(
          home: TranslationPage(initialEdition: edition, packManager: manager),
        ),
      );
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        if (find.byType(PackRequiredView).evaluate().isNotEmpty) break;
      }
      expect(find.byType(PackRequiredView), findsOneWidget);
      // رقائق اللغات ظاهرة عند البوابة للرجوع الفوري.
      expect(find.text('English'), findsOneWidget);

      await tester.tap(find.text('English'));
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        if (find.byType(PackRequiredView).evaluate().isEmpty &&
            find.textContaining('QuranEnc').evaluate().isNotEmpty) {
          break;
        }
      }
      expect(find.byType(PackRequiredView), findsNothing);
      expect(find.textContaining('QuranEnc'), findsWidgets);
    });
  });
}
