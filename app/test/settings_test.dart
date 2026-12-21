import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/audio_library.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/device_identity.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/mushaf_pages.dart' show quranFontFamily;
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/progress_report_share.dart'
    show kProgressShareTempDirName, kProgressShareTempDirNames;
import 'package:muaalem_app/reciters.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// منفذ تنزيل وهمي فوري، مع بوابة اختيارية لإبقاء تنزيل جاريًا.
class FakeDownloadPort implements DownloadPort {
  FakeDownloadPort({this.gate});

  final Completer<void>? gate;
  final List<String> deletedPaths = [];

  @override
  Stream<DownloadProgress> download({
    required String remotePath,
    required int resumeFromBytes,
    required int totalBytes,
  }) async* {
    if (gate != null) {
      yield DownloadProgress(
        downloadedBytes: totalBytes ~/ 2,
        totalBytes: totalBytes,
      );
      await gate!.future;
    }
    yield DownloadProgress(downloadedBytes: totalBytes, totalBytes: totalBytes);
  }

  @override
  Future<void> delete(String remotePath) async {
    deletedPaths.add(remotePath);
  }
}

/// قارئ اختبار مرخّص: ثانية لكل آية، فحجم السورة = آياتها × 3000 بايت.
ReciterProfile testProfile() => const ReciterProfile(
  id: 'test-reciter',
  name: 'قارئ اختبار',
  style: 'مرتل',
  riwaya: 'حفص عن عاصم',
  licenseStatus: LicenseStatus.verified,
  estimatedMushafDuration: Duration(seconds: totalAyahCount),
);

ReciterDownloadManager testManager({
  FakeDownloadPort? port,
  DateTime Function()? clock,
}) => ReciterDownloadManager(
  port: port ?? FakeDownloadPort(),
  profiles: [testProfile()],
  clock: clock,
);

class FakeNotificationPort implements NotificationPort {
  final List<int> cancelled = [];
  int permissionRequests = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool?> requestPermissions({
    bool exactAlarm = false,
    bool force = false,
  }) async {
    permissionRequests++;
    return true;
  }

  @override
  Future<bool?> checkPermissions() async => true;

  @override
  Future<List<int>> pendingIds() async => const [];

  @override
  Future<void> schedule(ScheduledNotification notification) async {}

  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
  }
}

const localStateJson =
    '{"v":1,"lastPosition":{"surah":2,"ayah":255},'
    '"bookmarks":["2:255"],"memorized":["1:1"]}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MushafTextSettings', () {
    test('الافتراضي يطابق عرض المصحف الحالي ويُطبق على النمط', () {
      final settings = MushafTextSettings();
      expect(settings.fontSize, 26);
      expect(settings.lineHeight, 1.95);
      final style = settings.ayahTextStyle(color: const Color(0xFF000000));
      expect(style.fontFamily, quranFontFamily);
      expect(style.fontSize, 26);
      expect(style.height, 1.95);
    });

    test('خارج النطاق يُرفض، والتالف في JSON يرجع لافتراضي أو يُقصّ', () {
      expect(() => MushafTextSettings(fontSize: 60), throwsArgumentError);
      expect(() => MushafTextSettings(lineHeight: 1), throwsArgumentError);
      expect(() => MushafTextSettings(ayahSpacing: -1), throwsArgumentError);
      final restored = MushafTextSettings.fromJson({
        'fontSize': 999,
        'lineHeight': 'تالف',
        'ayahSpacing': 12,
      });
      expect(restored.fontSize, MushafTextSettings.maxFontSize);
      expect(restored.lineHeight, MushafTextSettings.defaultLineHeight);
      expect(restored.ayahSpacing, 12);
      expect(MushafTextSettings.fromJson(null), MushafTextSettings());
    });

    test('copyWith وJSON roundtrip', () {
      final settings = MushafTextSettings().copyWith(
        fontSize: 32,
        lineHeight: 2.2,
        ayahSpacing: 16,
      );
      expect(MushafTextSettings.fromJson(settings.toJson()), settings);
    });
  });

  group('AppSettings والمخزن والمتحكم', () {
    test('roundtrip كامل مع طريقة ومذهب وسقف', () {
      final settings = AppSettings(
        mushafText: MushafTextSettings(fontSize: 30),
        cacheCapBytes: 100 * 1024 * 1024,
        calculationMethod: CalculationMethod.ummAlQura,
        asrMadhab: AsrMadhab.hanafi,
      );
      expect(AppSettings.decode(settings.encode()), settings);
    });

    test('قيم تالفة ترجع لافتراضيات آمنة وسقف خارج النطاق يُرفض', () {
      final restored = AppSettings.fromJson({
        'cacheCapBytes': 5,
        'calculationMethod': 'غير موجودة',
        'asrMadhab': 42,
      });
      expect(restored.cacheCapBytes, AudioBudget.defaultCacheBytes);
      expect(restored.calculationMethod, CalculationMethod.egyptian);
      expect(restored.asrMadhab, AsrMadhab.shafi);
      expect(() => AppSettings(cacheCapBytes: 1), throwsArgumentError);
      expect(AppSettings.decode('ليس json'), AppSettings());
    });

    test('SharedPrefs store يحفظ ويحمّل', () async {
      SharedPreferences.setMockInitialValues({});
      const store = SharedPrefsSettingsStore();
      expect(await store.load(), AppSettings());
      final settings = AppSettings(calculationMethod: CalculationMethod.isna);
      await store.save(settings);
      expect(await store.load(), settings);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('isghaa.settings.v1'), isTrue);
    });

    test('المتحكم يحفظ ويُعلن ويعيد التحميل بعد تغيير خارجي', () async {
      final store = MemorySettingsStore();
      final controller = SettingsController(store: store);
      var notifications = 0;
      controller.addListener(() => notifications++);
      await controller.load();
      await controller.updateMushafText(MushafTextSettings(fontSize: 34));
      expect(store.current.mushafText.fontSize, 34);
      expect(notifications, greaterThanOrEqualTo(2));
      await store.save(AppSettings(asrMadhab: AsrMadhab.hanafi));
      await controller.reload();
      expect(controller.settings.asrMadhab, AsrMadhab.hanafi);
      controller.dispose();
    });
  });

  group('الكاش والتنزيلات', () {
    test('حساب المستخدم/المثبّت ومسح غير المثبّت فقط', () async {
      final manager = testManager();
      await manager.downloadSurah('test-reciter', 1, pin: true);
      await manager.downloadSurah('test-reciter', 2);
      final pinnedBytes = testProfile().estimatedSurahBytes(1);
      final unpinnedBytes = testProfile().estimatedSurahBytes(2);

      final usage = cacheUsageOf(
        manager,
        capBytes: AudioBudget.defaultCacheBytes,
      );
      expect(usage.pinnedBytes, pinnedBytes);
      expect(usage.unpinnedBytes, unpinnedBytes);
      expect(usage.totalBytes, pinnedBytes + unpinnedBytes);
      expect(usage.pinnedSurahs, 1);
      expect(usage.unpinnedSurahs, 1);

      final result = await clearUnpinnedCache(manager);
      expect(result.freedBytes, unpinnedBytes);
      expect(result.deletedSurahs, 1);
      expect(manager.surahState('test-reciter', 1).isDownloaded, isTrue);
      expect(manager.surahState('test-reciter', 1).pinned, isTrue);
      expect(
        manager.surahState('test-reciter', 2).state,
        SurahDownloadState.notDownloaded,
      );
      manager.dispose();
    });

    test('فرض سقف جديد يخلي الأقدم غير المثبّت ويبقي المثبّت', () async {
      var now = DateTime(2026, 12, 18, 10);
      final manager = testManager(clock: () => now);
      await manager.downloadSurah('test-reciter', 2); // الأقدم
      now = now.add(const Duration(hours: 1));
      await manager.downloadSurah('test-reciter', 3);
      now = now.add(const Duration(hours: 1));
      await manager.downloadSurah('test-reciter', 1, pin: true);

      final cap =
          testProfile().estimatedSurahBytes(1) +
          testProfile().estimatedSurahBytes(3);
      final result = await enforceCacheCapBytes(manager, cap);
      expect(result.deletedSurahs, 1);
      expect(
        manager.surahState('test-reciter', 2).state,
        SurahDownloadState.notDownloaded,
      );
      expect(manager.surahState('test-reciter', 3).isDownloaded, isTrue);
      expect(manager.surahState('test-reciter', 1).isDownloaded, isTrue);
      manager.dispose();
    });

    test('مسح الكاش يتخطى الجاري تنزيله ويبلّغ عنه', () async {
      final gate = Completer<void>();
      final manager = testManager(port: FakeDownloadPort(gate: gate));
      final downloading = manager.downloadSurah('test-reciter', 2);
      await Future<void>.delayed(Duration.zero);
      expect(
        manager.surahState('test-reciter', 2).state,
        SurahDownloadState.downloading,
      );
      final result = await clearUnpinnedCache(manager);
      expect(result.deletedSurahs, 0);
      expect(result.skippedDownloading, 1);
      final usage = cacheUsageOf(manager, capBytes: 1 << 30);
      expect(usage.unpinnedBytes, greaterThan(0));
      expect(usage.clearableBytes, 0);
      expect(usage.downloadingSurahs, 1);
      gate.complete();
      await downloading;
      manager.dispose();
    });
  });

  group('سجل البيانات المحلية والجرد', () {
    test('السجل يغطي المفاتيح المعروفة والأسرار خارج النسخ', () {
      final keys = kLocalDataRegistry.map((e) => e.key).toSet();
      expect(keys.length, kLocalDataRegistry.length);
      for (final known in const [
        'isghaa.settings.v1',
        'isghaa.local_state.v1',
        'isghaa_wird_plan',
        'isghaa_hifz_plan',
        'isghaa.notification_settings.v1',
        'isghaa.smart_reminder_ledger.v1',
        'isghaa.onboarding.v1',
        'isghaa.onboarding_profile.v1',
        'isghaa.theme.v1',
        'isghaa.location_choice.v1',
        'isghaa.hijri.offset_days.v1',
        'isghaa.family.v1',
        'isghaa.kids.v1',
        'isghaa.quiz_history.v1',
        'isghaa.tajweed_progress.v1',
        'isghaa.volunteers.v1',
        'isghaa.language.v1',
        'isghaa.drawer_favorites.v1',
        'isghaa.circles.v1',
        'isghaa.stats_log.v1',
        'isghaa.dev_endpoint.base_url.v1',
        'isghaa.dev_endpoint.api_key.v1',
      ]) {
        expect(keys, contains(known), reason: known);
      }
      final secrets = kLocalDataRegistry.where(
        (e) => e.sensitivity == LocalDataSensitivity.secret,
      );
      expect(secrets, hasLength(5));
      expect(secrets.every((e) => !e.inBackup), isTrue);
    });

    test('مفضلة الدرج مسجلة stringList وفي الجرد بحجمها', () async {
      final item = localDataItemForKey(kDrawerFavoritesKey);
      expect(item, isNotNull);
      expect(item!.valueKind, LocalDataValueKind.stringList);
      expect(item.sensitivity, LocalDataSensitivity.normal);
      expect(item.inBackup, isTrue);
      SharedPreferences.setMockInitialValues({
        kDrawerFavoritesKey: ['hadith', 'zakat'],
      });
      final prefs = await SharedPreferences.getInstance();
      final inventory = inventoryLocalData(prefs);
      final entry = inventory.entries.firstWhere(
        (e) => e.item.key == kDrawerFavoritesKey,
      );
      expect(entry.present, isTrue);
      expect(entry.approxBytes, 'hadith'.length + 'zakat'.length);
      expect(inventory.unknownKeys, isNot(contains(kDrawerFavoritesKey)));
      // تنقية القراءة: معروف فقط بلا تكرار مرتبًا، ونوع تالف فارغ.
      expect(
        sanitizedDrawerFavorites(['zakat', 'hadith', 'hadith', 'gone', 7]),
        ['hadith', 'zakat'],
      );
      expect(sanitizedDrawerFavorites('hadith'), isEmpty);
      expect(sanitizedDrawerFavorites(null), isEmpty);
    });

    test('الجرد يعكس الحاضر والغائب والمجهول', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': localStateJson,
        'isghaa.hijri.offset_days.v1': 1,
        'isghaa.future_feature.v1': '{}',
      });
      final prefs = await SharedPreferences.getInstance();
      final inventory = inventoryLocalData(prefs);
      expect(inventory.presentCount, 2);
      expect(inventory.unknownKeys, ['isghaa.future_feature.v1']);
      final local = inventory.entries.firstWhere(
        (e) => e.item.key == 'isghaa.local_state.v1',
      );
      expect(local.present, isTrue);
      expect(local.approxBytes, utf8.encode(localStateJson).length);
    });
  });

  group('النسخ الاحتياطي المشفّر والاستعادة', () {
    const password = 'correct-horse-42';

    // ملف v1 صريح أصيل أنتجه كود التصدير قبل التشفير (2026-12-18):
    // مسار الترحيل يجب أن يقبله كما هو، بصمته 5a3795f8.
    const legacyBackupV1 = '''
    {
      "format": "isghaa-backup",
      "version": 1,
      "app": "إصغاء",
      "exportedAt": "2026-12-18T00:00:00.000Z",
      "entries": {
        "isghaa.local_state.v1": {
          "type": "string",
          "value": "{\\"v\\":1,\\"lastPosition\\":{\\"surah\\":2,\\"ayah\\":255},\\"bookmarks\\":[\\"2:255\\"],\\"memorized\\":[\\"1:1\\"]}"
        },
        "isghaa.hijri.offset_days.v1": {
          "type": "int",
          "value": -1
        },
        "isghaa.language.v1": {
          "type": "string",
          "value": "ar"
        }
      },
      "downloads": [],
      "checksum": "5a3795f8"
    }
    ''';

    Future<SharedPreferences> seed() async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': localStateJson,
        'isghaa.hijri.offset_days.v1': -1,
        'isghaa.settings.v1': AppSettings(
          calculationMethod: CalculationMethod.karachi,
        ).encode(),
        'isghaa.dev_endpoint.base_url.v1': 'https://secret.example',
        'isghaa.dev_endpoint.api_key.v1': 'SECRET-KEY-123',
        'isghaa.future_feature.v1': '{"x":1}',
        'isghaa.onboarding.v1': 'seen',
        'isghaa.onboarding_profile.v1':
            '{"v":1,"goal":"juzAmma","level":"beginner",'
            '"riwaya":"warsh","wird":"onePage"}',
        'isghaa.smart_reminder_ledger.v1':
            '{"v":1,"entries":{"review:2026-12-19":'
            '"2026-12-19T17:00:00.000"}}',
        'isghaa.theme.v1': 'night',
      });
      return SharedPreferences.getInstance();
    }

    test('التصدير مشفّر v2 دائمًا: لا نص صريح ولا أسرار ولا مجهول', () async {
      await seed();
      final service = LocalBackupService(clock: () => DateTime.utc(2026));
      final envelope = await service.exportJson(password: password);
      final decoded = jsonDecode(envelope) as Map<String, dynamic>;
      expect(decoded['format'], 'isghaa-backup');
      expect(decoded['version'], 2);
      final encryption = decoded['encryption'] as Map<String, dynamic>;
      expect(encryption['kdf'], 'argon2id');
      expect(encryption['cipher'], 'xchacha20-poly1305');
      expect(
        (encryption['argon2'] as Map<String, dynamic>)['memoryKiB'],
        LocalBackupService.argon2MemoryKiB,
      );
      expect(base64Decode(encryption['salt'] as String), hasLength(16));
      expect(base64Decode(encryption['nonce'] as String), hasLength(24));
      expect(base64Decode(decoded['mac'] as String), hasLength(16));
      expect(decoded['data'], isNotEmpty);
      // لا شيء من الحمولة أو الأسرار يظهر في الملف.
      for (final leak in const [
        'SECRET-KEY-123',
        'secret.example',
        'future_feature',
        'isghaa.local_state.v1',
        '2:255',
        'karachi',
        'entries',
        'checksum',
      ]) {
        expect(envelope, isNot(contains(leak)), reason: leak);
      }
      expect(LocalBackupService.isEncryptedBackup(envelope), isTrue);
      expect(LocalBackupService.isEncryptedBackup(legacyBackupV1), isFalse);
      // التحقق المتزامن يرفض المشفّرة طالبًا كلمة السر.
      expect(
        () => service.parse(envelope),
        throwsA(
          isA<BackupException>().having(
            (e) => e.kind,
            'kind',
            BackupErrorKind.needsPassword,
          ),
        ),
      );
      await expectLater(
        service.parseAsync(envelope),
        throwsA(
          isA<BackupException>().having(
            (e) => e.kind,
            'kind',
            BackupErrorKind.needsPassword,
          ),
        ),
      );
      // ملح وnonce جديدان كل تصدير: ملفان مختلفان لنفس البيانات.
      expect(await service.exportJson(password: password), isNot(envelope));
    });

    test('كلمة سر قصيرة تُرفض عند التصدير', () async {
      await seed();
      final service = LocalBackupService();
      await expectLater(
        service.exportJson(password: 'short'),
        throwsA(
          isA<BackupException>().having(
            (e) => e.kind,
            'kind',
            BackupErrorKind.weakPassword,
          ),
        ),
      );
    });

    test('دورة كاملة: تصدير مشفّر ثم استعادة استبدال لا تمس الأسرار', () async {
      final prefs = await seed();
      final service = LocalBackupService(clock: () => DateTime.utc(2026));
      final envelope = await service.exportJson(password: password);
      final parsed = await service.parseAsync(envelope, password: password);
      expect(parsed.version, LocalBackupService.currentVersion);
      expect(parsed.encrypted, isTrue);
      expect(parsed.legacyPlaintext, isFalse);
      expect(parsed.entries.keys, contains('isghaa.local_state.v1'));
      expect(parsed.entries['isghaa.hijri.offset_days.v1'], -1);
      // المفاتيح الجديدة (إعداد أول + سجل تذكيرات) داخل النسخة.
      expect(parsed.entries['isghaa.onboarding.v1'], 'seen');
      expect(
        parsed.entries['isghaa.onboarding_profile.v1'],
        contains('"riwaya":"warsh"'),
      );
      expect(
        parsed.entries['isghaa.smart_reminder_ledger.v1'],
        contains('review:2026-12-19'),
      );
      expect(parsed.entries['isghaa.theme.v1'], 'night');
      expect(parsed.summaryArabic, contains('تقدم القراءة والحفظ'));
      expect(parsed.summaryArabic, isNot(contains('تحذير')));

      // جهاز آخر: تقدم مختلف + عنصر مؤهل زائد + سرّ مختلف.
      await prefs.setString('isghaa.local_state.v1', '{"v":1}');
      await prefs.setString('isghaa.quiz_history.v1', '{"v":1}');
      await prefs.setString('isghaa.dev_endpoint.api_key.v1', 'OTHER-KEY');

      final report = await service.apply(parsed);
      expect(prefs.getString('isghaa.local_state.v1'), localStateJson);
      expect(prefs.getInt('isghaa.hijri.offset_days.v1'), -1);
      expect(prefs.containsKey('isghaa.quiz_history.v1'), isFalse);
      expect(report.removedKeys, contains('isghaa.quiz_history.v1'));
      expect(prefs.getString('isghaa.dev_endpoint.api_key.v1'), 'OTHER-KEY');
      expect(prefs.getString('isghaa.onboarding.v1'), 'seen');
      expect(
        prefs.getString('isghaa.smart_reminder_ledger.v1'),
        contains('review:2026-12-19'),
      );
    });

    test('قيمة نصية غريبة لمفتاح plain تُستبعد من التصدير وحده', () async {
      // قيمة تالفة على الجهاز لا تُنتج نسخة ميتة ترفضها الاستعادة
      // كلها؛ تُستبعد وحدها ويبقى السليم قابلًا للاستعادة. رفض
      // الاستيراد المصنوع نفسه مغطى باختبارات legacy أدناه.
      final prefs = await seed();
      await prefs.setString('isghaa.onboarding.v1', 'injected-value');
      final service = LocalBackupService();
      final envelope = await service.exportJson(password: password);
      final parsed = await service.parseAsync(envelope, password: password);
      expect(parsed.entries.containsKey('isghaa.onboarding.v1'), isFalse);
      expect(parsed.entries, isNotEmpty);
    });

    test('مفضلة الدرج: تصدير منقّى واستعادة استبدال كاملة', () async {
      // مفضلة حالية فيها تكرار ومعرف قسم مزال وقسم تجربة: المعروف
      // يبقى (بما فيه devSettings) والغريب والمكرر يسقطان وحدهما،
      // فلا تُفقد مفضلة سليمة ولا تدخل قيمة غريبة النسخة.
      SharedPreferences.setMockInitialValues({
        kDrawerFavoritesKey: [
          'zakat',
          'hadith',
          'hadith',
          'gone-section',
          'devSettings',
        ],
        'isghaa.language.v1': 'ar',
      });
      final prefs = await SharedPreferences.getInstance();
      final service = LocalBackupService();
      final envelope = await service.exportJson(password: password);
      final parsed = await service.parseAsync(envelope, password: password);
      expect(parsed.entries[kDrawerFavoritesKey], [
        'devSettings',
        'hadith',
        'zakat',
      ]);
      expect(parsed.summaryArabic, contains('أقسام المجمع المفضلة'));

      // جهاز آخر بمفضلة مختلفة: الاستعادة تستبدلها كاملة.
      await prefs.setStringList(kDrawerFavoritesKey, ['kids']);
      final report = await service.apply(parsed);
      expect(report.restoredKeys, contains(kDrawerFavoritesKey));
      expect(prefs.getStringList(kDrawerFavoritesKey), [
        'devSettings',
        'hadith',
        'zakat',
      ]);
    });

    test('مفضلة فارغة صراحة تُصدَّر وتستعيد «لا مفضلة»', () async {
      SharedPreferences.setMockInitialValues({kDrawerFavoritesKey: <String>[]});
      final prefs = await SharedPreferences.getInstance();
      final service = LocalBackupService();
      final envelope = await service.exportJson(password: password);
      final parsed = await service.parseAsync(envelope, password: password);
      expect(parsed.entries[kDrawerFavoritesKey], isEmpty);
      await prefs.setStringList(kDrawerFavoritesKey, ['hadith']);
      await service.apply(parsed);
      expect(prefs.getStringList(kDrawerFavoritesKey), isEmpty);
    });

    test('مفضلة بنوع تالف تُستبعد من التصدير وحدها', () async {
      SharedPreferences.setMockInitialValues({
        kDrawerFavoritesKey: 'hadith',
        'isghaa.language.v1': 'ar',
      });
      final service = LocalBackupService();
      final envelope = await service.exportJson(password: password);
      final parsed = await service.parseAsync(envelope, password: password);
      expect(parsed.entries.containsKey(kDrawerFavoritesKey), isFalse);
      expect(parsed.entries['isghaa.language.v1'], 'ar');
    });

    test('أطفال/حالة مزامنة مشوّهة تُستبعد من التصدير وحدهما', () async {
      // عنصر مشوّه على الجهاز لا يدخل نسخة تُستعاد «بنجاح» ثم
      // تفرّغ ملف الطفل وقفله أو تكسر أول مزامنة؛ يُستبعد وحده.
      final prefs = await seed();
      await prefs.setString(
        'isghaa.kids.v1',
        '{"v":1,"profile":{"nickname":5},"lock":{}}',
      );
      await prefs.setString('isghaa.progress_sync.v1', '{"v":2,"ownerId":""}');
      final service = LocalBackupService();
      final envelope = await service.exportJson(password: password);
      final parsed = await service.parseAsync(envelope, password: password);
      expect(parsed.entries.containsKey('isghaa.kids.v1'), isFalse);
      expect(parsed.entries.containsKey('isghaa.progress_sync.v1'), isFalse);
      expect(parsed.entries, isNotEmpty);
    });

    test('كلمة خاطئة وعبث بالملف يفشلان بأمان دون مسح بيانات', () async {
      final prefs = await seed();
      final service = LocalBackupService();
      final envelope = await service.exportJson(password: password);
      final before = {
        for (final k in prefs.getKeys()) k: prefs.get(k).toString(),
      };

      Future<void> expectRejected(
        String text,
        String pw,
        BackupErrorKind kind,
      ) async {
        await expectLater(
          service.parseAsync(text, password: pw),
          throwsA(isA<BackupException>().having((e) => e.kind, 'kind', kind)),
        );
        // لا شيء تغيّر على الجهاز بعد أي رفض.
        expect({
          for (final k in prefs.getKeys()) k: prefs.get(k).toString(),
        }, before);
      }

      await expectRejected(
        envelope,
        'wrong-password-99',
        BackupErrorKind.wrongPasswordOrCorrupt,
      );

      String tamper(void Function(Map<String, dynamic>) edit) {
        final decoded = jsonDecode(envelope) as Map<String, dynamic>;
        edit(decoded);
        return jsonEncode(decoded);
      }

      String flipFirst(String b64) =>
          (b64.startsWith('A') ? 'B' : 'A') + b64.substring(1);

      // عبث بالنص المشفّر، وبالملح (ترويسة مربوطة في AAD)،
      // وبمعاملات Argon2 ضمن الحدود.
      await expectRejected(
        tamper((d) => d['data'] = flipFirst(d['data'] as String)),
        password,
        BackupErrorKind.wrongPasswordOrCorrupt,
      );
      await expectRejected(
        tamper((d) {
          final enc = d['encryption'] as Map<String, dynamic>;
          enc['salt'] = flipFirst(enc['salt'] as String);
        }),
        password,
        BackupErrorKind.wrongPasswordOrCorrupt,
      );
      await expectRejected(
        tamper((d) {
          final argon2 =
              (d['encryption'] as Map<String, dynamic>)['argon2']
                  as Map<String, dynamic>;
          argon2['iterations'] = 3;
        }),
        password,
        BackupErrorKind.wrongPasswordOrCorrupt,
      );
      // معاملات DoS مصنعة تُرفض قبل أي اشتقاق.
      await expectRejected(
        tamper((d) {
          final argon2 =
              (d['encryption'] as Map<String, dynamic>)['argon2']
                  as Map<String, dynamic>;
          argon2['memoryKiB'] = 999999999;
        }),
        password,
        BackupErrorKind.invalid,
      );
      // إصدار أحدث وطريقة تشفير مجهولة.
      await expectRejected(
        tamper((d) => d['version'] = 99),
        password,
        BackupErrorKind.unsupportedVersion,
      );
      await expectRejected(
        tamper(
          (d) => (d['encryption'] as Map<String, dynamic>)['cipher'] = 'rot13',
        ),
        password,
        BackupErrorKind.unsupportedVersion,
      );
    });

    test('ترحيل v1 الصريح: يُقبل مع تحذير ويُرقّى بإعادة التصدير', () async {
      final prefs = await seed();
      await prefs.setString('isghaa.local_state.v1', '{"v":1}');
      final service = LocalBackupService();

      final parsed = await service.parseAsync(legacyBackupV1);
      expect(parsed.version, LocalBackupService.legacyVersion);
      expect(parsed.legacyPlaintext, isTrue);
      expect(parsed.summaryArabic, contains('تحذير'));
      expect(parsed.summaryArabic, contains('غير مشفّرة'));
      expect(
        parsed.summaryFor(english: true),
        contains('old unencrypted backup'),
      );
      // المسار المتزامن القديم يقبله أيضًا.
      expect(service.parse(legacyBackupV1).entries, parsed.entries);

      await service.apply(parsed);
      expect(prefs.getString('isghaa.local_state.v1'), localStateJson);
      expect(prefs.getString('isghaa.language.v1'), 'ar');

      // إعادة التصدير ترقّيه إلى v2 مشفّرة لا يظهر فيها النص.
      final upgraded = await service.exportJson(password: password);
      expect(upgraded, isNot(contains('2:255')));
      final reparsed = await service.parseAsync(upgraded, password: password);
      expect(reparsed.encrypted, isTrue);
      expect(reparsed.entries['isghaa.local_state.v1'], localStateJson);
    });

    test('رفض v1 التالف: بصمة وحقن سرّ ونوع خاطئ وJSON داخلي', () async {
      await seed();
      final service = LocalBackupService();
      expect(
        () => service.parse('ليس json {'),
        throwsA(isA<BackupException>()),
      );
      expect(() => service.parse(''), throwsA(isA<BackupException>()));
      expect(
        () => service.parse('{"format":"other","version":1}'),
        throwsA(isA<BackupException>()),
      );
      // تعديل قيمة دون تحديث البصمة = تلف مكشوف.
      expect(
        () => service.parse(legacyBackupV1.replaceFirst('255', '254')),
        throwsA(isA<BackupException>()),
      );
      final decoded = jsonDecode(legacyBackupV1) as Map<String, dynamic>;
      decoded['version'] = 99;
      expect(
        () => service.parse(jsonEncode(decoded)),
        throwsA(
          isA<BackupException>().having(
            (e) => e.messageArabic,
            'message',
            contains('أحدث'),
          ),
        ),
      );
      // حقن مفتاح سرّي يرفض الملف كله.
      final injected = jsonDecode(legacyBackupV1) as Map<String, dynamic>;
      (injected['entries']
          as Map<String, dynamic>)['isghaa.dev_endpoint.api_key.v1'] = {
        'type': 'string',
        'value': 'HACKED',
      };
      expect(
        () => service.parse(jsonEncode(injected)),
        throwsA(isA<BackupException>()),
      );
      // نوع خاطئ لعنصر معروف.
      final wrongType = jsonDecode(legacyBackupV1) as Map<String, dynamic>;
      (wrongType['entries']
          as Map<String, dynamic>)['isghaa.hijri.offset_days.v1'] = {
        'type': 'string',
        'value': 'واحد',
      };
      expect(
        () => service.parse(jsonEncode(wrongType)),
        throwsA(isA<BackupException>()),
      );
      // JSON داخلي تالف.
      final innerBad = jsonDecode(legacyBackupV1) as Map<String, dynamic>;
      (innerBad['entries'] as Map<String, dynamic>)['isghaa.local_state.v1'] = {
        'type': 'string',
        'value': 'ليس json',
      };
      expect(
        () => service.parse(jsonEncode(innerBad)),
        throwsA(isA<BackupException>()),
      );
    });

    test('بيانات التنزيلات الوصفية داخل النسخة المشفّرة', () async {
      await seed();
      final manager = testManager();
      await manager.downloadSurah('test-reciter', 1, pin: true);
      final service = LocalBackupService();
      final envelope = await service.exportJson(
        password: password,
        manager: manager,
      );
      final parsed = await service.parseAsync(envelope, password: password);
      expect(parsed.downloads, hasLength(1));

      await manager.deleteAll();
      expect(manager.surahState('test-reciter', 1).isDownloaded, isFalse);
      final skipped = await service.apply(parsed);
      expect(skipped.downloadsSkipped, 1);
      final restored = await service.apply(parsed, manager: manager);
      expect(restored.downloadsRestored, 1);
      expect(manager.surahState('test-reciter', 1).isDownloaded, isTrue);
      expect(manager.surahState('test-reciter', 1).pinned, isTrue);
      manager.dispose();
    });
  });

  group('حذف كل البيانات المحلية', () {
    test('يحذف prefs والتنزيلات والملفات ويلغي الإشعارات', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': localStateJson,
        'isghaa.dev_endpoint.api_key.v1': 'SECRET',
        'isghaa.unknown.v1': '{}',
        kDrawerFavoritesKey: ['hadith', 'zakat'],
      });
      final dir = await Directory.systemTemp.createTemp('isghaa-wipe-');
      addTearDown(() => dir.delete(recursive: true));
      await Directory('${dir.path}/recordings').create();
      await File('${dir.path}/recordings/a.wav').writeAsString('wav');
      for (final name in ['audio', 'lessons', 'content_packs']) {
        await Directory('${dir.path}/$name').create();
        await File('${dir.path}/$name/x.bin').writeAsString('x');
      }
      await File('${dir.path}/isghaa-backup.json').writeAsString('{}');
      // تقرير PDF واقع في المستندات عند تعذّر منتقي الحفظ.
      await File('${dir.path}/isghaa-progress-20261219.pdf')
          .writeAsString('%PDF');
      await File('${dir.path}/isghaa-family-export.json').writeAsString('{}');
      await File('${dir.path}/keep.txt').writeAsString('ليس لنا');
      // نسخة تقرير PDF المؤقتة لمشاركة النظام في ذاكرة مؤقتة
      // منفصلة عن المستندات؛ يجب أن يشملها الحذف الشامل أيضًا.
      final tempDir = await Directory.systemTemp.createTemp('isghaa-wipe-tmp-');
      addTearDown(() => tempDir.delete(recursive: true));
      await Directory('${tempDir.path}/$kProgressShareTempDirName')
          .create(recursive: true);
      await File(
        '${tempDir.path}/$kProgressShareTempDirName/isghaa-progress-20261219.pdf',
      ).writeAsString('%PDF');
      // ونسخة الحزمة نفسها على أندرويد في cache/share_plus.
      await Directory('${tempDir.path}/share_plus').create(recursive: true);
      await File('${tempDir.path}/share_plus/isghaa-progress-20261219.pdf')
          .writeAsString('%PDF');

      final manager = testManager();
      await manager.downloadSurah('test-reciter', 1, pin: true);
      final port = FakeNotificationPort();
      final identityStore = MemoryDeviceTokenStore(
        DeviceIdentity(
          deviceId: 'd' * 32,
          token: 'test-token-not-real',
          expiresAt: DateTime.utc(2027),
        ),
      );

      final accountStore = MemoryAccountSessionStore(
        AccountSession(
          user: const AccountUser(id: 'u1', email: 'user@example.com'),
          accessToken: 'access-1',
          refreshToken: 'refresh-1',
          expiresAt: DateTime.utc(2027),
        ),
      );
      final report = await wipeAllLocalData(
        manager: manager,
        notificationPort: port,
        documentsDirectory: () async => dir,
        temporaryDirectory: () async => tempDir,
        clock: () => DateTime(2026, 12, 18),
        deviceTokenStore: identityStore,
        accountSessionStore: accountStore,
      );
      expect(report.complete, isTrue, reason: report.summaryArabic);
      // توكن هوية الجهاز يُمسح من المخزن الآمن مع حذف الكل، لا يبقى حيًا.
      expect(report.deviceIdentityCleared, isTrue);
      expect(identityStore.current, isNull);
      expect(report.summaryArabic, contains('هوية الجهاز'));
      // جلسة الحساب الاختياري تُمسح من المخزن الآمن مع حذف الكل أيضًا.
      expect(report.accountSessionCleared, isTrue);
      expect(accountStore.current, isNull);
      expect(report.summaryArabic, contains('جلسة الحساب الاختياري'));
      expect(report.prefsKeysRemoved, 4);
      expect(report.downloadsDeleted, isTrue);
      expect(report.filesDeleted, 9);
      expect(port.cancelled, managedNotificationIds(DateTime(2026, 12, 18)));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), isEmpty);
      expect(manager.surahState('test-reciter', 1).isDownloaded, isFalse);
      expect(await Directory('${dir.path}/recordings').exists(), isFalse);
      for (final name in ['audio', 'lessons', 'content_packs']) {
        expect(await Directory('${dir.path}/$name').exists(), isFalse);
      }
      expect(await File('${dir.path}/isghaa-backup.json').exists(), isFalse);
      expect(
        await File('${dir.path}/isghaa-progress-20261219.pdf').exists(),
        isFalse,
      );
      expect(await File('${dir.path}/keep.txt').exists(), isTrue);
      for (final name in kProgressShareTempDirNames) {
        expect(
          await Directory('${tempDir.path}/$name').exists(),
          isFalse,
          reason: name,
        );
      }
      manager.dispose();
    });

    test('حذف بلا مدير/منفذ مربوط يحذّر ولا يدّعي حذف ما لم يمسّه', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': localStateJson,
      });
      final dir = await Directory.systemTemp.createTemp('isghaa-wipe-warn-');
      addTearDown(() => dir.delete(recursive: true));
      final report = await wipeAllLocalData(
        documentsDirectory: () async => dir,
        temporaryDirectory: () async => dir,
      );
      expect(report.errorsArabic, isEmpty);
      // إشعارات + تنزيلات + هوية جهاز + جلسة حساب: أربع تحذيرات.
      expect(report.warningsArabic, hasLength(4));
      expect(report.deviceIdentityCleared, isFalse);
      expect(report.complete, isFalse);
      expect(report.summaryArabic, contains('غير مربوط'));
      expect(report.summaryArabic, isNot(contains('أُلغيت الإشعارات')));
    });
  });

  group('SettingsPage ويدجت', () {
    Future<({MemorySettingsStore store, SettingsController controller})>
    pumpPage(
      WidgetTester tester, {
      ReciterDownloadManager? manager,
      NotificationSettings? notificationSettings,
      ValueChanged<NotificationSettings>? onNotif,
      VoidCallback? onDataWiped,
      Future<Directory> Function()? wipeDir,
      MemoryDeviceTokenStore? deviceTokenStore,
    }) async {
      // عزل singleton الحالة المحلية: سلسلة عملياته من منطقة
      // fake-async لاختبار سابق (استعادة نسخة) لا تتقدم في هذا
      // الاختبار فتعلّق إعادة تحميل ما بعد الحذف الشامل قبل
      // تقريره، رغم نجاح الاختبار منفردًا.
      LocalStateController.instance.resetForTesting();
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      final controller = SettingsController(store: store);
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsPage(
            controller: controller,
            manager: manager,
            notificationSettings: notificationSettings,
            onNotificationSettingsChanged: onNotif,
            notificationPort: FakeNotificationPort(),
            notificationStore: MemoryNotificationSettingsStore(),
            locationStore: MemoryLocationChoiceStore(),
            onDataWiped: onDataWiped,
            wipeDocumentsDirectory: wipeDir,
            wipeTemporaryDirectory: wipeDir,
            deviceTokenStore: deviceTokenStore ?? MemoryDeviceTokenStore(),
            // مخزن جلسة الحساب الافتراضي مخزن منصة آمن لا يردّ في
            // بيئة الاختبار فيعلّق الحذف الشامل قبل تقريره؛ الذاكرة
            // هنا كما في توكن الجهاز أعلاه.
            accountSessionStore: MemoryAccountSessionStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (store: store, controller: controller);
    }

    testWidgets('الأقسام موجودة والمعاينة تتبع إعداد الخط وتحفظ', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final (:store, controller: _) = await pumpPage(tester);
      for (final title in const [
        'الإعدادات',
        'خط المصحف',
        'مواقيت الصلاة والإشعارات',
        'التنزيلات والكاش',
        'النسخ الاحتياطي والاستعادة',
        'الخصوصية وبياناتك',
      ]) {
        expect(find.text(title), findsWidgets, reason: title);
      }
      final preview = find.byKey(const ValueKey('settings-mushaf-preview'));
      expect(tester.widget<Text>(preview).style!.fontSize, 26);
      expect(tester.widget<Text>(preview).style!.fontFamily, quranFontFamily);

      final slider = tester.widget<Slider>(
        find.byKey(const ValueKey('settings-font-size')),
      );
      slider.onChanged!(36);
      await tester.pump();
      expect(tester.widget<Text>(preview).style!.fontSize, 36);
      slider.onChangeEnd!(36);
      await tester.pumpAndSettle();
      expect(store.current.mushafText.fontSize, 36);
    });

    testWidgets('طريقة الحساب والمذهب وسقف الكاش تُحفظ', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final (:store, controller: _) = await pumpPage(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings-method-isna')),
      );
      await tester.tap(find.byKey(const ValueKey('settings-method-isna')));
      await tester.pumpAndSettle();
      expect(store.current.calculationMethod, CalculationMethod.isna);
      await tester.tap(find.byKey(const ValueKey('settings-madhab-hanafi')));
      await tester.pumpAndSettle();
      expect(store.current.asrMadhab, AsrMadhab.hanafi);
      final capKey = ValueKey('settings-cap-${50 * 1024 * 1024}');
      await tester.scrollUntilVisible(
        find.byKey(capKey),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.byKey(capKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(capKey));
      await tester.pumpAndSettle();
      expect(store.current.cacheCapBytes, 50 * 1024 * 1024);
    });

    testWidgets('مفتاح إشعار صلاة يصل للمنسّق', (tester) async {
      SharedPreferences.setMockInitialValues({});
      NotificationSettings? received;
      await pumpPage(
        tester,
        notificationSettings: NotificationSettings(),
        onNotif: (s) => received = s,
      );
      final fajrTile = find.ancestor(
        of: find.text('صلاة الفجر'),
        matching: find.byType(SwitchListTile),
      );
      await tester.ensureVisible(fajrTile);
      await tester.tap(
        find.descendant(of: fajrTile, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(received, isNotNull);
      expect(received!.isEnabled(Prayer.fajr), isFalse);
    });

    testWidgets('الكاش: أرقام حقيقية ومسح غير المثبّت بتأكيد', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = testManager();
      await manager.downloadSurah('test-reciter', 1, pin: true);
      await manager.downloadSurah('test-reciter', 2);
      await pumpPage(tester, manager: manager);
      final used = find.byKey(const ValueKey('settings-cache-used'));
      await tester.ensureVisible(used);
      final total =
          testProfile().estimatedSurahBytes(1) +
          testProfile().estimatedSurahBytes(2);
      expect(tester.widget<Text>(used).data, contains(formatBytes(total)));
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings-clear-cache')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-clear-cache')));
      await tester.pumpAndSettle();
      expect(find.text('مسح الكاش غير المثبّت؟'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('settings-clear-cache-confirm')),
      );
      await tester.pumpAndSettle();
      expect(manager.surahState('test-reciter', 1).isDownloaded, isTrue);
      expect(manager.surahState('test-reciter', 2).isDownloaded, isFalse);
      await tester.pump(const Duration(seconds: 5));
      manager.dispose();
    });

    testWidgets('تصدير مشفّر بكلمة سر، وكلمة خاطئة تُرفض، واستعادة صالحة', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': localStateJson,
        'isghaa.dev_endpoint.api_key.v1': 'SECRET-KEY-123',
      });
      await pumpPage(tester);

      // Argon2id يعمل في isolate حقيقي بينما سلسلة الواجهة في منطقة
      // FakeAsync؛ نتناوب بين انتظار حقيقي (runAsync) وضخ إطارات
      // (pump) حتى يصل رد الـisolate ويظهر الحوار/الخطأ.
      Future<void> tapAndWait(Finder tap, Finder wait) async {
        await tester.tap(tap);
        for (var i = 0; i < 200 && wait.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();
      }

      final exportButton = find.byKey(const ValueKey('settings-export-backup'));
      await tester.ensureVisible(exportButton);
      await tester.pumpAndSettle();
      await tester.tap(exportButton);
      await tester.pumpAndSettle();
      // حوار كلمة السر أولًا، مع تحذير عدم الاسترجاع.
      expect(
        find.byKey(const ValueKey('settings-backup-password')),
        findsOneWidget,
      );
      expect(find.textContaining('لا توجد طريقة استرجاع'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('settings-backup-password')),
        'backup-pass-42',
      );
      await tester.enterText(
        find.byKey(const ValueKey('settings-backup-password-confirm')),
        'backup-pass-42',
      );
      await tapAndWait(
        find.byKey(const ValueKey('settings-backup-password-submit')),
        find.byKey(const ValueKey('settings-backup-json')),
      );
      final backupText = tester
          .widget<SelectableText>(
            find.byKey(const ValueKey('settings-backup-json')),
          )
          .data!;
      expect(backupText, contains('isghaa-backup'));
      expect(backupText, contains('xchacha20-poly1305'));
      expect(backupText, isNot(contains('SECRET-KEY-123')));
      expect(backupText, isNot(contains('2:255')));
      await tester.tap(find.text('إغلاق'));
      await tester.pumpAndSettle();

      // ملف تالف يُرفض برسالة ظاهرة ولا يغيّر شيئًا.
      final field = find.byKey(const ValueKey('settings-import-field'));
      await tester.ensureVisible(field);
      await tester.enterText(field, 'هذا ليس ملف نسخة');
      await tester.tap(find.byKey(const ValueKey('settings-import-backup')));
      await tester.pumpAndSettle();
      expect(find.textContaining('تالف أو ليس JSON'), findsOneWidget);

      // كلمة خاطئة للنسخة المشفّرة: رفض كلي والبيانات كما هي.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('isghaa.local_state.v1', '{"v":1}');
      await tester.enterText(field, backupText);
      await tester.tap(find.byKey(const ValueKey('settings-import-backup')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-backup-password')),
        'wrong-pass-99',
      );
      await tapAndWait(
        find.byKey(const ValueKey('settings-backup-password-submit')),
        find.textContaining('كلمة مرور النسخة غير صحيحة'),
      );
      expect(find.textContaining('كلمة مرور النسخة غير صحيحة'), findsOneWidget);
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');

      // الكلمة الصحيحة: تأكيد ثم استعادة.
      await tester.tap(find.byKey(const ValueKey('settings-import-backup')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-backup-password')),
        'backup-pass-42',
      );
      await tapAndWait(
        find.byKey(const ValueKey('settings-backup-password-submit')),
        find.text('استعادة هذه النسخة؟'),
      );
      expect(find.text('استعادة هذه النسخة؟'), findsOneWidget);
      expect(find.textContaining('أي شخص وصل إليه الملف'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('settings-restore-confirm')));
      await tester.pumpAndSettle();
      expect(prefs.getString('isghaa.local_state.v1'), localStateJson);
      expect(
        prefs.getString('isghaa.dev_endpoint.api_key.v1'),
        'SECRET-KEY-123',
      );
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('استيراد نسخة قديمة صريحة يعرض تحذير الترحيل', (tester) async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': '{"v":1}',
      });
      await pumpPage(tester);
      const legacy =
          '{"format":"isghaa-backup","version":1,"app":"إصغاء",'
          '"exportedAt":"2026-12-18T00:00:00.000Z","entries":{'
          '"isghaa.local_state.v1":{"type":"string","value":'
          '"{\\"v\\":1,\\"lastPosition\\":{\\"surah\\":2,\\"ayah\\":255},'
          '\\"bookmarks\\":[\\"2:255\\"],\\"memorized\\":[\\"1:1\\"]}"},'
          '"isghaa.hijri.offset_days.v1":{"type":"int","value":-1},'
          '"isghaa.language.v1":{"type":"string","value":"ar"}},'
          '"downloads":[],"checksum":"5a3795f8"}';
      final field = find.byKey(const ValueKey('settings-import-field'));
      await tester.ensureVisible(field);
      await tester.enterText(field, legacy);
      await tester.tap(find.byKey(const ValueKey('settings-import-backup')));
      await tester.pumpAndSettle();
      // لا حوار كلمة سر، بل تحذير صريح قبل الاستبدال.
      expect(find.text('استعادة هذه النسخة؟'), findsOneWidget);
      expect(find.textContaining('نسخة قديمة غير مشفّرة'), findsOneWidget);
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('isghaa.local_state.v1'), '{"v":1}');
    });

    testWidgets('حذف الكل بتأكيد مزدوج وكتابة «حذف»', (tester) async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': localStateJson,
      });
      final dir = Directory.systemTemp.createTempSync('isghaa-page-wipe-');
      addTearDown(() => dir.deleteSync(recursive: true));
      var wiped = false;
      await pumpPage(
        tester,
        onDataWiped: () => wiped = true,
        wipeDir: () async => dir,
      );
      expect(
        find.byKey(const ValueKey('settings-privacy-summary')),
        findsOneWidget,
      );
      final deleteButton = find.byKey(const ValueKey('settings-delete-all'));
      await tester.ensureVisible(deleteButton);
      await tester.pumpAndSettle();
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('حذف كل البيانات المحلية؟'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings-delete-all-step1')));
      await tester.pumpAndSettle();
      final confirm = find.byKey(const ValueKey('settings-delete-all-confirm'));
      // التأكيد الثاني مقفل قبل كتابة «حذف».
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(
        find.byKey(const ValueKey('settings-delete-all-type')),
        'حذف',
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      await tester.tap(confirm);
      // الحذف يلمس ملفات حقيقية؛ في fake-async نبدّل بين وقت حقيقي
      // وضخ إطارات حتى تصل نتائج IO ويظهر تقرير الحذف.
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (find.text('حذف جزئي').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();
      // مدير التنزيلات غير مربوط في هذا الاختبار، فالتقرير صادق:
      // حذف جزئي مع تحذير، لا ادعاء حذف كامل.
      expect(find.text('حذف جزئي'), findsOneWidget);
      expect(find.textContaining('تنزيلات القراء لم تُحذف'), findsOneWidget);
      expect(wiped, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), isEmpty);
      await tester.tap(find.text('حسنًا'));
      await tester.pumpAndSettle();
    });
  });
}
