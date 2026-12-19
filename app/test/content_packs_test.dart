import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/content_packs.dart';
import 'package:muaalem_app/content_packs_page.dart';
import 'package:muaalem_app/kids.dart' show sha256Hex;

List<int> bytesOf(String seed, int length) =>
    List.generate(length, (i) => (seed.codeUnitAt(i % seed.length) + i) % 256);

PackFile fileFor(String name, List<int> bytes) =>
    PackFile(name: name, sizeBytes: bytes.length, sha256: sha256Hex(bytes));

ContentPack packFor(
  String id,
  Map<String, List<int>> files, {
  String version = '1.0.0',
}) => ContentPack(
  id: id,
  kind: PackKind.translation,
  titleAr: 'حزمة $id',
  titleNative: id,
  version: version,
  sourceNote: 'مصدر اختبار',
  files: [for (final e in files.entries) fileFor(e.key, e.value)],
);

/// جالب وهمي يخدم بايتات معروفة بمسار النشر، مع محاكاة Range.
class FakeFetcher implements PackFetcher {
  FakeFetcher(this.served);

  /// مفتاحه مسار النشر النسبي `packId/version/file`.
  final Map<String, List<int>> served;
  final List<int> rangeStarts = [];
  bool ignoreRange = false;
  bool corrupt = false;
  int? truncateAfter;

  @override
  Future<FetchResponse> fetch(Uri url, {required int rangeStart}) async {
    rangeStarts.add(rangeStart);
    final key = url.pathSegments.skip(1).join('/');
    final full = served[key];
    if (full == null) {
      throw const PackException(PackErrorCode.httpError, '404');
    }
    var body = List<int>.of(full);
    if (corrupt && body.isNotEmpty) body[0] = (body[0] + 1) % 256;
    final resumed = rangeStart > 0 && !ignoreRange;
    if (resumed) body = body.sublist(rangeStart);
    if (truncateAfter != null && body.length > truncateAfter!) {
      body = body.sublist(0, truncateAfter);
    }
    // قطع صغيرة حتى يظهر التقدم والإلغاء بين القطع.
    final chunks = <List<int>>[];
    for (var i = 0; i < body.length; i += 64) {
      chunks.add(body.sublist(i, i + 64 > body.length ? body.length : i + 64));
    }
    return FetchResponse(body: Stream.fromIterable(chunks), resumed: resumed);
  }
}

ContentPackManager managerFor(
  List<ContentPack> catalog,
  Map<String, List<int>> served, {
  PackStore? store,
  PackPolicy policy = const PackPolicy(),
  NetworkKind network = NetworkKind.wifi,
  FakeFetcher? fetcher,
  DateTime Function()? clock,
}) => ContentPackManager(
  store: store ?? InMemoryPackStore(),
  catalog: catalog,
  fetcher: fetcher ?? FakeFetcher(served),
  baseUri: Uri.parse('https://packs.example.test/root/'),
  policy: policy,
  networkProbe: () async => network,
  clock: clock,
);

Map<String, List<int>> servedFor(
  ContentPack pack,
  Map<String, List<int>> f,
) => {
  for (final e in f.entries) pack.remotePath(fileFor(e.key, e.value)): e.value,
};

void main() {
  group('الكتالوج الحقيقي', () {
    test('أربع عشرة حزمة بمعرّفات فريدة وبصمات صالحة وأحجام موجبة', () {
      expect(kContentPackCatalog, hasLength(14));
      expect(kContentPackCatalog.map((p) => p.id).toSet(), hasLength(14));
      for (final pack in kContentPackCatalog) {
        expect(pack.totalBytes, greaterThan(0), reason: pack.id);
        for (final file in pack.files) {
          expect(
            file.sha256,
            matches(RegExp(r'^[0-9a-f]{64}$')),
            reason: '${pack.id}/${file.name}',
          );
          expect(file.sizeBytes, greaterThan(0));
        }
      }
    });

    test('التوفير الكلي نحو 27.0MB: إحدى عشرة ترجمة وثلاث روايات', () {
      final translations = kContentPackCatalog
          .where((p) => p.kind == PackKind.translation)
          .length;
      final riwayat = kContentPackCatalog
          .where((p) => p.kind == PackKind.riwaya)
          .length;
      expect(translations, 11);
      expect(riwayat, 3);
      // 21,147,802 ترجمات + 628,356 خط أردية + 5,272,067 روايات.
      expect(kCatalogTotalBytes, 27048225);
    });

    test('كل رواية تحمل خطها، والأردية تحمل خط النستعليق', () {
      for (final pack in kContentPackCatalog.where(
        (p) => p.kind == PackKind.riwaya,
      )) {
        expect(
          pack.files.where((f) => f.isFont),
          hasLength(1),
          reason: pack.id,
        );
        expect(pack.fontFamily, isNotNull);
      }
      final urdu = kContentPackCatalog.firstWhere(
        (p) => p.id == 'translation-ur',
      );
      expect(urdu.files.where((f) => f.isFont), hasLength(1));
    });
  });

  group('قرار التضمين', () {
    test('الأساسي اليومي يبقى مضمّنًا مهما كبر (حفص)', () {
      expect(
        decidePlacement(essentialOffline: true, sizeBytes: 1390109),
        PackPlacement.bundled,
      );
    });

    test('الصغير يبقى مضمّنًا والكبير الاختياري عند الطلب', () {
      expect(
        decidePlacement(essentialOffline: false, sizeBytes: 33788),
        PackPlacement.bundled,
      );
      expect(
        decidePlacement(essentialOffline: false, sizeBytes: 5897221),
        PackPlacement.onDemand,
      );
      expect(
        decidePlacement(essentialOffline: false, sizeBytes: 512 * 1024),
        PackPlacement.bundled,
      );
    });
  });

  group('مقارنة الإصدارات والتنسيق', () {
    test('مقارنة رقمية لا نصية', () {
      expect(comparePackVersions('1.0.22', '1.0.4'), greaterThan(0));
      expect(comparePackVersions('0.10', '0.09'), greaterThan(0));
      expect(comparePackVersions('1.0', '1.0.0'), 0);
      expect(comparePackVersions('1.1.3', '1.1.4'), lessThan(0));
    });

    test('تنسيق الأحجام', () {
      expect(formatPackBytes(500), '500 B');
      expect(formatPackBytes(2048), '2 KB');
      expect(formatPackBytes(5897221), '5.6 MB');
    });
  });

  group('التنزيل والتثبيت', () {
    test('تنزيل كامل يثبّت ويحفظ مانيفست يقرأه مدير جديد', () async {
      final data = {'a.json': bytesOf('alpha', 1000)};
      final pack = packFor('pack-a', data);
      final store = InMemoryPackStore();
      final manager = managerFor([pack], servedFor(pack, data), store: store);
      await manager.load();
      expect(manager.stateOf('pack-a').status, PackStatus.notDownloaded);

      await manager.download('pack-a');
      final state = manager.stateOf('pack-a');
      expect(state.status, PackStatus.installed);
      expect(state.installedVersion, '1.0.0');
      expect(state.downloadedBytes, 0);
      expect(manager.usageBytes, 1000);
      expect(await store.readInstalled('pack-a', 'a.json'), data['a.json']);

      final reloaded = managerFor([pack], const {}, store: store);
      await reloaded.load();
      expect(reloaded.stateOf('pack-a').status, PackStatus.installed);
      expect(reloaded.usageBytes, 1000);
    });

    test('حزمة متعددة الملفات تثبّت كلها أو لا شيء عند تلف ملف', () async {
      final data = {
        'text.json': bytesOf('text', 800),
        'font.ttf': bytesOf('font', 400),
      };
      final pack = packFor('pack-multi', data);
      final fetcher = FakeFetcher(servedFor(pack, data))..corrupt = true;
      final store = InMemoryPackStore();
      final manager = managerFor(
        [pack],
        const {},
        store: store,
        fetcher: fetcher,
      );
      await manager.load();
      await expectLater(
        manager.download('pack-multi'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.checksumMismatch,
          ),
        ),
      );
      expect(manager.stateOf('pack-multi').status, PackStatus.failed);
      expect(await store.readInstalled('pack-multi', 'text.json'), isNull);
      expect(await store.readInstalled('pack-multi', 'font.ttf'), isNull);
    });

    test('الاستئناف يطلب Range من موضع الجزء المحفوظ', () async {
      final data = {'a.json': bytesOf('resume', 1000)};
      final pack = packFor('pack-r', data);
      final store = InMemoryPackStore();
      await store.appendPartial(
        'pack-r',
        'a.json',
        data['a.json']!.sublist(0, 400),
      );
      final fetcher = FakeFetcher(servedFor(pack, data));
      final manager = managerFor(
        [pack],
        const {},
        store: store,
        fetcher: fetcher,
      );
      await manager.load();
      expect(manager.stateOf('pack-r').status, PackStatus.paused);
      expect(manager.stateOf('pack-r').downloadedBytes, 400);

      await manager.download('pack-r');
      expect(fetcher.rangeStarts, [400]);
      expect(manager.stateOf('pack-r').status, PackStatus.installed);
      expect(await store.readInstalled('pack-r', 'a.json'), data['a.json']);
    });

    test('خادم يتجاهل Range: يُرمى الجزء القديم ولا يفسد الملف', () async {
      final data = {'a.json': bytesOf('ignore', 1000)};
      final pack = packFor('pack-i', data);
      final store = InMemoryPackStore();
      await store.appendPartial(
        'pack-i',
        'a.json',
        data['a.json']!.sublist(0, 400),
      );
      final fetcher = FakeFetcher(servedFor(pack, data))..ignoreRange = true;
      final manager = managerFor(
        [pack],
        const {},
        store: store,
        fetcher: fetcher,
      );
      await manager.load();
      await manager.download('pack-i');
      expect(manager.stateOf('pack-i').status, PackStatus.installed);
      expect(await store.readInstalled('pack-i', 'a.json'), data['a.json']);
    });

    test('انقطاع التيار يبقي الجزء للاستئناف ويرمي خطأ شبكة', () async {
      final data = {'a.json': bytesOf('drop', 1000)};
      final pack = packFor('pack-d', data);
      final fetcher = FakeFetcher(servedFor(pack, data))..truncateAfter = 300;
      final store = InMemoryPackStore();
      final manager = managerFor(
        [pack],
        const {},
        store: store,
        fetcher: fetcher,
      );
      await manager.load();
      await expectLater(
        manager.download('pack-d'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.networkError,
          ),
        ),
      );
      expect(await store.partialLength('pack-d', 'a.json'), 300);
      expect(manager.stateOf('pack-d').downloadedBytes, 300);
    });

    test('خادم يرسل أكثر من المعلن يُرفض ولا يُكتب الزائد', () async {
      final data = {'a.json': bytesOf('over', 500)};
      final pack = packFor('pack-o', data);
      final served = servedFor(pack, {'a.json': bytesOf('over', 900)});
      final store = InMemoryPackStore();
      final manager = managerFor([pack], served, store: store);
      await manager.load();
      await expectLater(
        manager.download('pack-o'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.sizeMismatch,
          ),
        ),
      );
      expect(await store.partialLength('pack-o', 'a.json'), 0);
    });

    test('الإلغاء أثناء التنزيل يبقي الجزء وحالة متوقفة', () async {
      final data = {'a.json': bytesOf('cancel', 1000)};
      final pack = packFor('pack-c', data);
      final controller = StreamController<List<int>>();
      final fetcher = _ControllerFetcher(controller);
      final store = InMemoryPackStore();
      final manager = ContentPackManager(
        store: store,
        catalog: [pack],
        fetcher: fetcher,
        baseUri: Uri.parse('https://packs.example.test/'),
        networkProbe: () async => NetworkKind.wifi,
      );
      await manager.load();
      final future = manager.download('pack-c');
      await Future<void>.delayed(Duration.zero);
      controller.add(data['a.json']!.sublist(0, 200));
      await Future<void>.delayed(Duration.zero);
      manager.cancel('pack-c');
      controller.add(data['a.json']!.sublist(200, 400));
      await controller.close();
      await future; // الإلغاء لا يرمي.
      expect(manager.stateOf('pack-c').status, PackStatus.paused);
      expect(await store.partialLength('pack-c', 'a.json'), 200);
    });

    test('تنزيل مثبتة حديثًا عملية فارغة لا شبكة فيها', () async {
      final data = {'a.json': bytesOf('done', 100)};
      final pack = packFor('pack-done', data);
      final fetcher = FakeFetcher(servedFor(pack, data));
      final manager = managerFor([pack], const {}, fetcher: fetcher);
      await manager.load();
      await manager.download('pack-done');
      await manager.download('pack-done');
      expect(fetcher.rangeStarts, hasLength(1));
    });
  });

  group('السياسات: تعطيل وشبكة وسقف', () {
    test('الإنتاجي الحالي معطّل صراحة ولا ينزّل', () async {
      final manager = ContentPackManager.production(store: InMemoryPackStore());
      expect(manager.downloadsEnabled, isFalse);
      await manager.load();
      await expectLater(
        manager.download('translation-en'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.downloadsDisabled,
          ),
        ),
      );
    });

    test('بيانات الهاتف لحزمة كبيرة تتطلب تأكيدًا قبل أي بايت', () async {
      final data = {'a.json': bytesOf('big', 2 * 1024 * 1024)};
      final pack = packFor('pack-big', data);
      final fetcher = FakeFetcher(servedFor(pack, data));
      final manager = managerFor(
        [pack],
        const {},
        fetcher: fetcher,
        network: NetworkKind.mobile,
      );
      await manager.load();
      await expectLater(
        manager.download('pack-big'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.needsWifiConfirmation,
          ),
        ),
      );
      expect(fetcher.rangeStarts, isEmpty);
      await manager.download('pack-big', confirmedMobileData: true);
      expect(manager.stateOf('pack-big').status, PackStatus.installed);
    });

    test('شبكة غير معروفة تُعامَل بحذر كبيانات الهاتف', () async {
      final data = {'a.json': bytesOf('unk', 2 * 1024 * 1024)};
      final pack = packFor('pack-unk', data);
      final manager = managerFor(
        [pack],
        servedFor(pack, data),
        network: NetworkKind.unknown,
      );
      await manager.load();
      await expectLater(
        manager.download('pack-unk'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.needsWifiConfirmation,
          ),
        ),
      );
    });

    test('لا اتصال يُرفض، وWi-Fi لا يحتاج تأكيدًا', () async {
      final data = {'a.json': bytesOf('net', 2 * 1024 * 1024)};
      final pack = packFor('pack-net', data);
      final offline = managerFor(
        [pack],
        servedFor(pack, data),
        network: NetworkKind.offline,
      );
      await offline.load();
      await expectLater(
        offline.download('pack-net'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.offline,
          ),
        ),
      );
      final wifi = managerFor([pack], servedFor(pack, data));
      await wifi.load();
      await wifi.download('pack-net');
      expect(wifi.stateOf('pack-net').status, PackStatus.installed);
    });

    test('سقف المساحة يرفض ما يتجاوزه قبل التنزيل', () async {
      final dataA = {'a.json': bytesOf('aaa', 800)};
      final dataB = {'b.json': bytesOf('bbb', 800)};
      final packA = packFor('pack-a', dataA);
      final packB = packFor('pack-b', dataB);
      final manager = managerFor(
        [packA, packB],
        {...servedFor(packA, dataA), ...servedFor(packB, dataB)},
        policy: const PackPolicy(maxTotalBytes: 1000),
      );
      await manager.load();
      await manager.download('pack-a');
      await expectLater(
        manager.download('pack-b'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.storageCapExceeded,
          ),
        ),
      );
      expect(manager.remainingCapBytes, 200);
    });

    test('مصدر http غير محلي يُرفض', () async {
      final data = {'a.json': bytesOf('http', 100)};
      final pack = packFor('pack-h', data);
      final manager = ContentPackManager(
        store: InMemoryPackStore(),
        catalog: [pack],
        fetcher: FakeFetcher(servedFor(pack, data)),
        baseUri: Uri.parse('http://packs.example.test/'),
        networkProbe: () async => NetworkKind.wifi,
      );
      await manager.load();
      await expectLater(
        manager.download('pack-h'),
        throwsA(isA<PackException>()),
      );
    });

    test('حزمة بلا بصمة صالحة تُرفض بدل تنزيل بلا تحقق', () async {
      const pack = ContentPack(
        id: 'pack-nocheck',
        kind: PackKind.translation,
        titleAr: 'بلا بصمة',
        titleNative: 'x',
        version: '1.0.0',
        sourceNote: 'اختبار',
        files: [PackFile(name: 'a.json', sizeBytes: 10, sha256: '')],
      );
      final manager = managerFor([pack], const {});
      await manager.load();
      await expectLater(
        manager.download('pack-nocheck'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.missingChecksum,
          ),
        ),
      );
    });
  });

  group('التحديث والحذف والإخلاء', () {
    test('إصدار أقدم مثبت يظهر تحديثًا متاحًا ويعمل حتى يثبت الجديد', () async {
      final oldData = {'a.json': bytesOf('old', 500)};
      final newData = {'a.json': bytesOf('new!', 600)};
      final oldPack = packFor('pack-u', oldData, version: '1.0.0');
      final newPack = packFor('pack-u', newData, version: '1.0.1');
      final store = InMemoryPackStore();
      final first = managerFor(
        [oldPack],
        servedFor(oldPack, oldData),
        store: store,
      );
      await first.load();
      await first.download('pack-u');

      final fetcher = FakeFetcher(servedFor(newPack, newData))..corrupt = true;
      final second = managerFor(
        [newPack],
        const {},
        store: store,
        fetcher: fetcher,
      );
      await second.load();
      expect(second.stateOf('pack-u').status, PackStatus.updateAvailable);

      // تحديث تالف لا يمس القديم الصالح.
      await expectLater(
        second.download('pack-u'),
        throwsA(isA<PackException>()),
      );
      expect(second.stateOf('pack-u').status, PackStatus.updateAvailable);
      expect(await store.readInstalled('pack-u', 'a.json'), oldData['a.json']);

      fetcher.corrupt = false;
      await second.download('pack-u');
      expect(second.stateOf('pack-u').status, PackStatus.installed);
      expect(second.stateOf('pack-u').installedVersion, '1.0.1');
      expect(await store.readInstalled('pack-u', 'a.json'), newData['a.json']);
      expect(second.usageBytes, 600);
    });

    test('الحذف يحرّر المساحة، والمثبّتة قيد الاستخدام تُحمى', () async {
      final data = {'a.json': bytesOf('del', 700)};
      final pack = packFor('pack-del', data);
      final manager = managerFor([pack], servedFor(pack, data));
      await manager.load();
      await manager.download('pack-del');
      await manager.setPinned('pack-del', true);
      await expectLater(
        manager.delete('pack-del'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.pinned,
          ),
        ),
      );
      await manager.delete('pack-del', force: true);
      expect(manager.stateOf('pack-del').status, PackStatus.notDownloaded);
      expect(manager.usageBytes, 0);
    });

    test('الإخلاء الأقل استخدامًا أولًا ولا يمس المثبّتة', () async {
      var now = DateTime(2026, 12, 19);
      final packs = <ContentPack>[];
      final served = <String, List<int>>{};
      for (final id in ['pack-1', 'pack-2', 'pack-3']) {
        final data = {'a.json': bytesOf(id, 500)};
        final pack = packFor(id, data);
        packs.add(pack);
        served.addAll(servedFor(pack, data));
      }
      final manager = managerFor(packs, served, clock: () => now);
      await manager.load();
      for (final pack in packs) {
        await manager.download(pack.id);
        now = now.add(const Duration(days: 1));
      }
      await manager.setPinned('pack-1', true); // الأقدم لكن قيد الاستخدام.
      expect(manager.evictionPlan(500), ['pack-2']);
      expect(manager.evictionPlan(1000), ['pack-2', 'pack-3']);
      final freed = await manager.applyEviction(['pack-1', 'pack-2']);
      expect(freed, 500); // المثبّتة تُتخطى حتى لو طُلبت.
      expect(manager.stateOf('pack-1').isInstalled, isTrue);
      expect(manager.stateOf('pack-2').isInstalled, isFalse);
    });

    test('التحقق من المثبت يكشف التلف ويحذفه', () async {
      final data = {'a.json': bytesOf('verify', 400)};
      final pack = packFor('pack-v', data);
      final store = InMemoryPackStore();
      final manager = managerFor([pack], servedFor(pack, data), store: store);
      await manager.load();
      await manager.download('pack-v');
      expect(await manager.verifyInstalled('pack-v'), isTrue);

      // عبث مباشر بالمخزن محاكاة لتلف التخزين.
      await store.deletePack('pack-v');
      await store.appendPartial('pack-v', 'a.json', bytesOf('evil', 400));
      await store.commitPartial('pack-v', 'a.json');
      expect(await manager.verifyInstalled('pack-v'), isFalse);
      expect(manager.stateOf('pack-v').status, PackStatus.failed);
      expect(await store.readInstalled('pack-v', 'a.json'), isNull);
    });

    test('مانيفست تالف يعني لا شيء مثبت، لا انهيار', () async {
      final store = InMemoryPackStore();
      await store.writeManifest('{ليس json');
      final data = {'a.json': bytesOf('mani', 100)};
      final pack = packFor('pack-m', data);
      final manager = managerFor([pack], servedFor(pack, data), store: store);
      await manager.load();
      expect(manager.stateOf('pack-m').status, PackStatus.notDownloaded);
      await manager.download('pack-m');
      final raw = await store.readManifest();
      expect(jsonDecode(raw!), contains('pack-m'));
    });
  });

  group('مخزن الملفات', () {
    test('دورة كاملة على قرص مؤقت مع استئناف عبر مديرين', () async {
      final dir = await Directory.systemTemp.createTemp('packs-test-');
      addTearDown(() => dir.delete(recursive: true));
      final data = {'a.json': bytesOf('disk', 900)};
      final pack = packFor('pack-disk', data);
      final store = FilePackStore(dir);
      await store.appendPartial(
        'pack-disk',
        'a.json',
        data['a.json']!.sublist(0, 300),
      );
      final manager = managerFor([pack], servedFor(pack, data), store: store);
      await manager.load();
      expect(manager.stateOf('pack-disk').downloadedBytes, 300);
      await manager.download('pack-disk');
      expect(await store.readInstalled('pack-disk', 'a.json'), data['a.json']);
      expect(File('${dir.path}/manifest.json').existsSync(), isTrue);
      await manager.delete('pack-disk');
      expect(Directory('${dir.path}/pack-disk').existsSync(), isFalse);
    });

    test('أسماء متسللة خارج مجلد الحزم تُرفض', () async {
      final store = FilePackStore(Directory.systemTemp);
      await expectLater(
        store.appendPartial('../evil', 'a.json', [1]),
        throwsArgumentError,
      );
      await expectLater(
        store.appendPartial('pack', '../evil.json', [1]),
        throwsArgumentError,
      );
    });
  });

  group('الواجهة', () {
    testWidgets('الإنتاجي المعطّل يعرض الرسالة الصريحة وأزرارًا معطلة', (
      tester,
    ) async {
      final manager = ContentPackManager.production(store: InMemoryPackStore());
      await manager.load();
      await tester.pumpWidget(
        MaterialApp(home: ContentPacksPage(manager: manager)),
      );
      expect(find.textContaining('غير مفعّل بعد'), findsOneWidget);
      expect(find.textContaining('حزم المحتوى'), findsOneWidget);
      final buttons = tester.widgetList<FilledButton>(
        find.byType(FilledButton),
      );
      expect(buttons, isNotEmpty);
      expect(buttons.every((b) => b.onPressed == null), isTrue);
    });

    testWidgets('حالة مثبتة تعرض الحجم وزر حذف', (tester) async {
      final data = {'a.json': bytesOf('ui', 2048)};
      final pack = packFor('pack-ui', data);
      final manager = managerFor([pack], servedFor(pack, data));
      await manager.load();
      await manager.download('pack-ui');
      await tester.pumpWidget(
        MaterialApp(home: ContentPacksPage(manager: manager)),
      );
      expect(find.textContaining('منزّلة'), findsWidgets);
      expect(find.text('حذف'), findsOneWidget);
    });
  });
}

class _ControllerFetcher implements PackFetcher {
  _ControllerFetcher(this.controller);
  final StreamController<List<int>> controller;

  @override
  Future<FetchResponse> fetch(Uri url, {required int rangeStart}) async =>
      FetchResponse(body: controller.stream, resumed: false);
}
