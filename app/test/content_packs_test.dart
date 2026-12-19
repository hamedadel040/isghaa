import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
  final List<Uri> urls = [];
  bool ignoreRange = false;
  bool corrupt = false;
  int? truncateAfter;

  @override
  Future<FetchResponse> fetch(Uri url, {required int rangeStart}) async {
    rangeStarts.add(rangeStart);
    urls.add(url);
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
  Uri? baseUri,
  Duration downloadIdleTimeout = const Duration(seconds: 60),
}) => ContentPackManager(
  store: store ?? InMemoryPackStore(),
  catalog: catalog,
  fetcher: fetcher ?? FakeFetcher(served),
  baseUri: baseUri ?? Uri.parse('https://packs.example.test/root/'),
  policy: policy,
  downloadIdleTimeout: downloadIdleTimeout,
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
    test('الإنتاجي مفعّل على المصدر المنشور ويطلب رابطه حرفيًا', () async {
      final fetcher = FakeFetcher(const {});
      final manager = ContentPackManager.production(
        store: InMemoryPackStore(),
        fetcher: fetcher,
        networkProbe: () async => NetworkKind.wifi,
      );
      expect(manager.downloadsEnabled, isTrue);
      expect(manager.baseUri.toString(), 'https://isghaa.vercel.app/packs/');
      expect(kContentPackBaseUri, 'https://isghaa.vercel.app/packs/');
      await manager.load();
      await expectLater(
        manager.download('translation-tr'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.httpError,
          ),
        ),
      );
      expect(
        fetcher.urls.single.toString(),
        'https://isghaa.vercel.app/packs/translation-tr/1.0.4/turkish_rwwad.json',
      );
      expect(manager.stateOf('translation-tr').status, PackStatus.failed);
    });

    test('مدير بلا مصدر معطّل صراحة ولا ينزّل', () async {
      final manager = ContentPackManager(store: InMemoryPackStore());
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

    test('baseUri بلا شرطة أخيرة يُطبَّع فلا يضيع جذر packs', () async {
      final data = {'a.json': bytesOf('slash', 300)};
      final pack = packFor('pack-slash', data);
      final fetcher = FakeFetcher(servedFor(pack, data));
      final manager = managerFor(
        [pack],
        const {},
        fetcher: fetcher,
        baseUri: Uri.parse('https://isghaa.vercel.app/packs'),
      );
      await manager.load();
      await manager.download('pack-slash');
      expect(
        fetcher.urls.single.toString(),
        'https://isghaa.vercel.app/packs/pack-slash/1.0.0/a.json',
      );
      expect(manager.stateOf('pack-slash').status, PackStatus.installed);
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
      expect(manager.downloadsEnabled, isFalse);
      await manager.load();
      await expectLater(
        manager.download('pack-h'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.downloadsDisabled,
          ),
        ),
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

  group('عميل HTTP وهمي (MockClient، بلا شبكة حقيقية)', () {
    ContentPackManager mockManager(
      ContentPack pack,
      http.Client client, {
      PackStore? store,
    }) => ContentPackManager(
      store: store ?? InMemoryPackStore(),
      catalog: [pack],
      fetcher: HttpPackFetcher(client: client),
      baseUri: Uri.parse(kContentPackBaseUri),
      networkProbe: () async => NetworkKind.wifi,
    );

    test('استئناف 206 يرسل Range ولا يتبع إعادة توجيه ويثبّت', () async {
      final data = {'a.json': bytesOf('mock', 1000)};
      final pack = packFor('pack-mock', data);
      final store = InMemoryPackStore();
      await store.appendPartial(
        'pack-mock',
        'a.json',
        data['a.json']!.sublist(0, 400),
      );
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response.bytes(
          data['a.json']!.sublist(400),
          206,
          headers: {'content-range': 'bytes 400-999/1000'},
        );
      });
      final manager = mockManager(pack, client, store: store);
      await manager.load();
      await manager.download('pack-mock');
      expect(
        seen.url.toString(),
        'https://isghaa.vercel.app/packs/pack-mock/1.0.0/a.json',
      );
      expect(seen.headers['Range'], 'bytes=400-');
      expect(seen.followRedirects, isFalse);
      expect(manager.stateOf('pack-mock').status, PackStatus.installed);
      expect(await store.readInstalled('pack-mock', 'a.json'), data['a.json']);
    });

    test('206 من موضع غير المطلوب يُرفض ويبقى الجزء', () async {
      final data = {'a.json': bytesOf('range', 1000)};
      final pack = packFor('pack-range', data);
      final store = InMemoryPackStore();
      await store.appendPartial(
        'pack-range',
        'a.json',
        data['a.json']!.sublist(0, 400),
      );
      final client = MockClient(
        (request) async => http.Response.bytes(
          data['a.json']!.sublist(100),
          206,
          headers: {'content-range': 'bytes 100-999/1000'},
        ),
      );
      final manager = mockManager(pack, client, store: store);
      await manager.load();
      await expectLater(
        manager.download('pack-range'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.httpError,
          ),
        ),
      );
      expect(await store.partialLength('pack-range', 'a.json'), 400);
      expect(manager.stateOf('pack-range').status, PackStatus.failed);
    });

    test('إعادة توجيه 302 لا تُتبع لمضيف آخر', () async {
      final data = {'a.json': bytesOf('redir', 200)};
      final pack = packFor('pack-redir', data);
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(
          '',
          302,
          headers: {'location': 'https://evil.example.test/a.json'},
        );
      });
      final manager = mockManager(pack, client);
      await manager.load();
      await expectLater(
        manager.download('pack-redir'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.httpError,
          ),
        ),
      );
      expect(calls, 1);
    });

    test('200 متجاهلًا Range يستبدل الجزء ويثبّت الصحيح', () async {
      final data = {'a.json': bytesOf('full', 800)};
      final pack = packFor('pack-full', data);
      final store = InMemoryPackStore();
      await store.appendPartial('pack-full', 'a.json', bytesOf('junk', 300));
      final client = MockClient(
        (request) async => http.Response.bytes(data['a.json']!, 200),
      );
      final manager = mockManager(pack, client, store: store);
      await manager.load();
      await manager.download('pack-full');
      expect(await store.readInstalled('pack-full', 'a.json'), data['a.json']);
    });

    test('بايتات بنفس الحجم وبصمة خاطئة تُرفض ولا تثبت', () async {
      final data = {'a.json': bytesOf('good', 800)};
      final pack = packFor('pack-hash', data);
      final store = InMemoryPackStore();
      final client = MockClient(
        (request) async => http.Response.bytes(bytesOf('evil', 800), 200),
      );
      final manager = mockManager(pack, client, store: store);
      await manager.load();
      await expectLater(
        manager.download('pack-hash'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.checksumMismatch,
          ),
        ),
      );
      expect(await store.readInstalled('pack-hash', 'a.json'), isNull);
      expect(await store.partialLength('pack-hash', 'a.json'), 0);
    });

    test('خطأ تيار منتصف التنزيل لا يعلّق الحالة والاستئناف يكمل', () async {
      final data = {'a.json': bytesOf('stream', 1000)};
      final pack = packFor('pack-stream', data);
      final store = InMemoryPackStore();
      var fail = true;
      final client = MockClient.streaming((request, body) async {
        if (fail) {
          return http.StreamedResponse(
            Stream<List<int>>.multi((controller) {
              controller.add(data['a.json']!.sublist(0, 300));
              controller.addError(StateError('connection reset'));
              controller.close();
            }),
            200,
          );
        }
        final start = int.parse(
          request.headers['Range']!.replaceAll(RegExp(r'[^0-9]'), ''),
        );
        return http.StreamedResponse(
          Stream.value(data['a.json']!.sublist(start)),
          206,
          headers: {'content-range': 'bytes $start-999/1000'},
        );
      });
      final manager = mockManager(pack, client, store: store);
      await manager.load();
      await expectLater(
        manager.download('pack-stream'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.networkError,
          ),
        ),
      );
      expect(manager.stateOf('pack-stream').status, PackStatus.failed);
      expect(await store.partialLength('pack-stream', 'a.json'), 300);
      fail = false;
      await manager.download('pack-stream');
      expect(manager.stateOf('pack-stream').status, PackStatus.installed);
      expect(
        await store.readInstalled('pack-stream', 'a.json'),
        data['a.json'],
      );
    });
  });

  group('سباقات وإلغاء وخمول وإصدار أجزاء', () {
    test('ضغطة ثانية وتنزيل حزمة أخرى أثناء تنزيل يُرفضان', () async {
      final dataA = {'a.json': bytesOf('aaa', 1000)};
      final dataB = {'b.json': bytesOf('bbb', 1000)};
      final packA = packFor('pack-a', dataA);
      final packB = packFor('pack-b', dataB);
      final controller = StreamController<List<int>>();
      final manager = ContentPackManager(
        store: InMemoryPackStore(),
        catalog: [packA, packB],
        fetcher: _ControllerFetcher(controller),
        baseUri: Uri.parse(kContentPackBaseUri),
        networkProbe: () async => NetworkKind.wifi,
      );
      await manager.load();
      final future = manager.download('pack-a');
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        manager.download('pack-a'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.alreadyDownloading,
          ),
        ),
      );
      await expectLater(
        manager.download('pack-b'),
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.alreadyDownloading,
          ),
        ),
      );
      manager.cancel('pack-a');
      await future;
      expect(manager.stateOf('pack-a').status, PackStatus.paused);
      await controller.close();
    });

    test('الإلغاء أثناء صمت الخادم يعمل فورًا بلا قطعة جديدة', () async {
      final data = {'a.json': bytesOf('stall', 1000)};
      final pack = packFor('pack-stall', data);
      final controller = StreamController<List<int>>();
      final store = InMemoryPackStore();
      final manager = ContentPackManager(
        store: store,
        catalog: [pack],
        fetcher: _ControllerFetcher(controller),
        baseUri: Uri.parse(kContentPackBaseUri),
        networkProbe: () async => NetworkKind.wifi,
      );
      await manager.load();
      final future = manager.download('pack-stall');
      await Future<void>.delayed(Duration.zero);
      controller.add(data['a.json']!.sublist(0, 200));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      manager.cancel('pack-stall');
      await future.timeout(const Duration(seconds: 2));
      expect(manager.stateOf('pack-stall').status, PackStatus.paused);
      expect(await store.partialLength('pack-stall', 'a.json'), 200);
      await controller.close();
    });

    test('خمول التيار خطأ شبكة والجزء محفوظ', () async {
      final data = {'a.json': bytesOf('idle', 1000)};
      final pack = packFor('pack-idle', data);
      final controller = StreamController<List<int>>();
      final store = InMemoryPackStore();
      final manager = ContentPackManager(
        store: store,
        catalog: [pack],
        fetcher: _ControllerFetcher(controller),
        baseUri: Uri.parse(kContentPackBaseUri),
        downloadIdleTimeout: const Duration(milliseconds: 300),
        networkProbe: () async => NetworkKind.wifi,
      );
      await manager.load();
      final future = manager.download('pack-idle');
      await Future<void>.delayed(Duration.zero);
      controller.add(data['a.json']!.sublist(0, 100));
      await expectLater(
        future,
        throwsA(
          isA<PackException>().having(
            (e) => e.code,
            'code',
            PackErrorCode.networkError,
          ),
        ),
      );
      expect(manager.stateOf('pack-idle').status, PackStatus.failed);
      expect(await store.partialLength('pack-idle', 'a.json'), 100);
      await controller.close();
    });

    test('إصدار الأجزاء يُسجل، وأجزاء إصدار أقدم تُرمى عند التحميل', () async {
      final data = {'a.json': bytesOf('ver', 1000)};
      final packV1 = packFor('pack-ver', data, version: '1.0.0');
      final store = InMemoryPackStore();
      final fetcher = FakeFetcher(servedFor(packV1, data))..truncateAfter = 300;
      final manager = managerFor(
        [packV1],
        const {},
        store: store,
        fetcher: fetcher,
      );
      await manager.load();
      await expectLater(
        manager.download('pack-ver'),
        throwsA(isA<PackException>()),
      );
      final manifest = jsonDecode((await store.readManifest())!);
      expect(manifest['pack-ver']['partialVersion'], '1.0.0');
      expect(manifest['pack-ver']['version'], '');

      // كتالوج أحدث: الجزء القديم لا يُستأنف عليه.
      final packV2 = packFor('pack-ver', data, version: '1.0.1');
      final upgraded = managerFor(
        [packV2],
        servedFor(packV2, data),
        store: store,
      );
      await upgraded.load();
      expect(upgraded.stateOf('pack-ver').status, PackStatus.notDownloaded);
      expect(upgraded.stateOf('pack-ver').downloadedBytes, 0);
      expect(await store.partialLength('pack-ver', 'a.json'), 0);
      await upgraded.download('pack-ver');
      expect(upgraded.stateOf('pack-ver').status, PackStatus.installed);
    });

    test('جزء أطول من ملفه يُرمى عند التحميل ولا يُحسب', () async {
      final data = {'a.json': bytesOf('over', 500)};
      final pack = packFor('pack-over', data);
      final store = InMemoryPackStore();
      await store.appendPartial('pack-over', 'a.json', bytesOf('x', 900));
      final manager = managerFor([pack], servedFor(pack, data), store: store);
      await manager.load();
      expect(manager.stateOf('pack-over').downloadedBytes, 0);
      expect(manager.usageBytes, 0);
      expect(await store.partialLength('pack-over', 'a.json'), 0);
    });
  });

  group('الواجهة', () {
    testWidgets('الإنتاجي المفعّل يعرض رسالة المصدر وأزرار تنزيل عاملة', (
      tester,
    ) async {
      final manager = ContentPackManager.production(
        store: InMemoryPackStore(),
        fetcher: FakeFetcher(const {}),
        networkProbe: () async => NetworkKind.wifi,
      );
      await manager.load();
      await tester.pumpWidget(
        MaterialApp(home: ContentPacksPage(manager: manager)),
      );
      expect(find.textContaining('isghaa.vercel.app/packs'), findsOneWidget);
      expect(find.textContaining('SHA-256'), findsOneWidget);
      expect(find.textContaining('غير مفعّل بعد'), findsNothing);
      expect(find.textContaining('حزم المحتوى'), findsOneWidget);
      final buttons = tester.widgetList<FilledButton>(
        find.byType(FilledButton),
      );
      expect(buttons, isNotEmpty);
      expect(buttons.every((b) => b.onPressed != null), isTrue);
    });

    testWidgets('المعطّل صراحة يعرض رسالة عدم التوفر وأزرارًا معطلة', (
      tester,
    ) async {
      final manager = ContentPackManager(store: InMemoryPackStore());
      await manager.load();
      await tester.pumpWidget(
        MaterialApp(home: ContentPacksPage(manager: manager)),
      );
      expect(find.textContaining('غير متاح الآن'), findsOneWidget);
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
      // تنزيل حقيقي المؤقّتات (استطلاع إلغاء/خمول) خارج fake-async.
      await tester.runAsync(() => manager.download('pack-ui'));
      await tester.pumpWidget(
        MaterialApp(home: ContentPacksPage(manager: manager)),
      );
      expect(find.textContaining('منزّلة'), findsWidgets);
      expect(find.text('حذف'), findsOneWidget);
    });

    testWidgets('جزء متوقف يعرض استئنافًا وحذفًا يحرّر مساحته', (tester) async {
      final data = {'a.json': bytesOf('paused', 1000)};
      final pack = packFor('pack-paused', data);
      final store = InMemoryPackStore();
      await store.appendPartial(
        'pack-paused',
        'a.json',
        data['a.json']!.sublist(0, 400),
      );
      final manager = managerFor([pack], servedFor(pack, data), store: store);
      await manager.load();
      await tester.pumpWidget(
        MaterialApp(home: ContentPacksPage(manager: manager)),
      );
      expect(find.text('استئناف'), findsOneWidget);
      expect(find.text('حذف'), findsOneWidget);
      await tester.tap(find.text('حذف'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('400 B'), findsWidgets);
      await tester.tap(find.widgetWithText(FilledButton, 'حذف'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(manager.stateOf('pack-paused').status, PackStatus.notDownloaded);
      expect(manager.usageBytes, 0);
      expect(await store.partialLength('pack-paused', 'a.json'), 0);
    });

    testWidgets('صفحة المسار تصل الإنتاجي بالجالب الوهمي عند الضغط', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('packs-route-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final fetcher = FakeFetcher(const {});
      await tester.pumpWidget(
        MaterialApp(
          home: ContentPacksRoutePage(
            documentsDirectory: () async => dir,
            fetcher: fetcher,
            networkProbe: () async => NetworkKind.wifi,
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        if (find.text('تنزيل').evaluate().isNotEmpty) break;
      }
      expect(find.textContaining('isghaa.vercel.app/packs'), findsOneWidget);
      await tester.tap(find.text('تنزيل').first);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        if (fetcher.urls.isNotEmpty) break;
      }
      expect(
        fetcher.urls.single.toString(),
        'https://isghaa.vercel.app/packs/translation-en/1.0.22/english_rwwad.json',
      );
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
