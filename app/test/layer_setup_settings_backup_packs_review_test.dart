// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة طبقة التهيئة/الإعدادات/النسخ الاحتياطي/حزم المحتوى:
/// سباقات وفشل حفظ كان يُبتلع أو يُدّعى نجاحه.
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/account_auth.dart' show MemoryAccountSessionStore;
import 'package:muaalem_app/backup_restore.dart';
import 'package:muaalem_app/backup_restore_page.dart';
import 'package:muaalem_app/content_packs.dart';
import 'package:muaalem_app/data_migrations.dart' show kMigrationBackupKey;
import 'package:muaalem_app/device_identity.dart' show MemoryDeviceTokenStore;
import 'package:muaalem_app/kids.dart' show sha256Hex;
import 'package:muaalem_app/location.dart' show MemoryLocationChoiceStore;
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:muaalem_app/prayer_times.dart' show CalculationMethod;
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _BytesFetcher implements PackFetcher {
  _BytesFetcher(this.bytes);
  final List<int> bytes;

  @override
  Future<FetchResponse> fetch(Uri url, {required int rangeStart}) async =>
      FetchResponse(
        body: Stream.value(bytes.sublist(rangeStart)),
        resumed: rangeStart > 0,
      );
}

/// منصة تخزين ترفض كل كتابة بنتيجة false (لا برمي).
class _RefusingPrefsStore extends InMemorySharedPreferencesStore {
  _RefusingPrefsStore() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}

class _FailingSettingsStore implements SettingsStore {
  @override
  Future<AppSettings> load() async => AppSettings();

  @override
  Future<void> save(AppSettings settings) async =>
      throw StateError('disk full');
}

class _FailingNotificationStore implements NotificationSettingsStore {
  @override
  Future<NotificationSettings> load() async => NotificationSettings();

  @override
  Future<void> save(NotificationSettings settings) async =>
      throw StateError('disk full');
}

class _FakeNotificationPort implements NotificationPort {
  @override
  Future<void> initialize() async {}

  @override
  Future<bool?> requestPermissions({
    bool exactAlarm = false,
    bool force = false,
  }) async => true;

  @override
  Future<bool?> checkPermissions() async => true;

  @override
  Future<List<int>> pendingIds() async => const [];

  @override
  Future<void> cancel(int id) async {}

  @override
  Future<void> schedule(ScheduledNotification notification) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('حزم المحتوى: سباق التثبيت قيد الاستخدام', () {
    test('تثبيت أثناء فحص الشبكة لا يُدهس ببدء التنزيل', () async {
      final bytes = List<int>.generate(200, (i) => i % 256);
      final pack = ContentPack(
        id: 'translation-test',
        kind: PackKind.translation,
        titleAr: 'حزمة اختبار',
        titleNative: 'Test',
        version: '1.0.0',
        sourceNote: 'مصدر اختبار',
        files: [
          PackFile(
            name: 'test.json',
            sizeBytes: bytes.length,
            sha256: sha256Hex(bytes),
          ),
        ],
      );
      final store = InMemoryPackStore();
      final probe = Completer<NetworkKind>();
      final manager = ContentPackManager(
        store: store,
        catalog: [pack],
        fetcher: _BytesFetcher(bytes),
        baseUri: Uri.parse('https://packs.example.test/root/'),
        networkProbe: () => probe.future,
      );
      addTearDown(manager.dispose);

      final downloading = manager.download(pack.id);
      // التنزيل محجوز وينتظر الشبكة؛ القراءة تعلّم الحزمة قيد
      // الاستخدام في هذه اللحظة بالذات.
      await manager.setPinned(pack.id, true);
      probe.complete(NetworkKind.wifi);
      await downloading;

      expect(manager.stateOf(pack.id).status, PackStatus.installed);
      expect(
        manager.stateOf(pack.id).pinned,
        isTrue,
        reason: 'حزمة قيد الاستخدام لا تفقد تثبيتها بسباق بدء التنزيل',
      );
      final manifest = jsonDecode((await store.readManifest())!) as Map;
      expect((manifest[pack.id] as Map)['pinned'], isTrue);
    });
  });

  group('تنقية مفتاح من النسخ المحلية: هروب JSON', () {
    test('مفتاح مكتوب بهروب JSON داخل entries يُزال ويبقى غيره', () async {
      SharedPreferences.setMockInitialValues({
        kPreRestoreSafetyKey:
            '{"format":"isghaa-pre-restore-safety","version":1,'
            '"reason":"manualRestore",'
            '"createdAt":"2026-12-19T00:00:00.000Z","entries":{'
            '"isghaa\\u002ekids\\u002ev1":'
            '{"type":"string","value":"KIDS-DATA"},'
            '"isghaa.language.v1":{"type":"string","value":"ar"}},'
            '"downloads":[]}',
      });
      final prefs = await SharedPreferences.getInstance();
      expect(await scrubKeyFromLocalCopies(prefs, 'isghaa.kids.v1'), isTrue);
      final safety = prefs.getString(kPreRestoreSafetyKey)!;
      expect(safety, isNot(contains('KIDS-DATA')));
      expect(safety, contains('isghaa.language.v1'));
    });

    test('نسخة تالفة تذكر المفتاح بهروب JSON تُحذف كلها', () async {
      SharedPreferences.setMockInitialValues({
        kMigrationBackupKey: 'corrupt isghaa\\u002efamily\\u002ev1 FAMILY',
      });
      final prefs = await SharedPreferences.getInstance();
      expect(await scrubKeyFromLocalCopies(prefs, 'isghaa.family.v1'), isTrue);
      expect(prefs.containsKey(kMigrationBackupKey), isFalse);
    });

    test('ذكر المفتاح داخل قيمة نصية لا يدمّر نسخة أمان سليمة', () async {
      SharedPreferences.setMockInitialValues({
        kPreRestoreSafetyKey: jsonEncode({
          'format': 'isghaa-pre-restore-safety',
          'version': 1,
          'reason': 'manualRestore',
          'createdAt': '2026-12-19T00:00:00.000Z',
          'entries': {
            'isghaa.language.v1': {'type': 'string', 'value': 'isghaa.kids.v1'},
          },
          'downloads': <Object?>[],
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      expect(await scrubKeyFromLocalCopies(prefs, 'isghaa.kids.v1'), isTrue);
      expect(prefs.containsKey(kPreRestoreSafetyKey), isTrue);
    });
  });

  group('كتابة ترفضها المنصة بنتيجة false لا تُدّعى نجاحًا', () {
    setUp(() {
      SharedPreferencesStorePlatform.instance = _RefusingPrefsStore();
      SharedPreferences.resetStatic();
    });
    tearDown(() => SharedPreferences.setMockInitialValues({}));

    test('حفظ الإعدادات يرمي', () async {
      await expectLater(
        const SharedPrefsSettingsStore().save(AppSettings()),
        throwsStateError,
      );
    });

    test('حفظ اختيارات التهيئة وعلامتها يرمي', () async {
      const store = SharedPrefsOnboardingStore();
      await expectLater(
        store.saveProfile(
          const OnboardingProfile(
            goal: OnboardingGoal.juzAmma,
            level: OnboardingLevel.beginner,
            riwaya: OnboardingRiwaya.hafs,
            wird: OnboardingWird.onePage,
          ),
        ),
        throwsStateError,
      );
      await expectLater(store.markSeen(), throwsStateError);
    });
  });

  group('صفحة الإعدادات: فشل الحفظ يُعلن ويتراجع', () {
    Future<void> pumpSettings(
      WidgetTester tester, {
      required SettingsController controller,
      NotificationSettingsStore? notificationStore,
      ValueChanged<AppSettings>? onSettingsChanged,
      ValueChanged<NotificationSettings>? onNotif,
    }) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsPage(
            controller: controller,
            notificationPort: _FakeNotificationPort(),
            notificationStore:
                notificationStore ?? MemoryNotificationSettingsStore(),
            locationStore: MemoryLocationChoiceStore(),
            deviceTokenStore: MemoryDeviceTokenStore(),
            accountSessionStore: MemoryAccountSessionStore(),
            onSettingsChanged: onSettingsChanged,
            onNotificationSettingsChanged: onNotif,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('تغيير طريقة الحساب مع مخزن فاشل: تنبيه وتراجع', (
      tester,
    ) async {
      final controller = SettingsController(store: _FailingSettingsStore());
      var notified = false;
      await pumpSettings(
        tester,
        controller: controller,
        onSettingsChanged: (_) => notified = true,
      );
      final chip = find.byKey(const ValueKey('settings-method-isna'));
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();

      expect(
        find.text('تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'),
        findsOneWidget,
      );
      expect(controller.settings.calculationMethod, CalculationMethod.egyptian);
      expect(notified, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('تبديل إشعار مع مخزن فاشل: تنبيه وعودة المفتاح', (
      tester,
    ) async {
      final controller = SettingsController(store: MemorySettingsStore());
      var notified = false;
      await pumpSettings(
        tester,
        controller: controller,
        notificationStore: _FailingNotificationStore(),
        onNotif: (_) => notified = true,
      );
      final fajrTile = find.ancestor(
        of: find.text('صلاة الفجر'),
        matching: find.byType(SwitchListTile),
      );
      await tester.ensureVisible(fajrTile);
      final fajrSwitch = find.descendant(
        of: fajrTile,
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(fajrSwitch).value, isTrue);
      await tester.tap(fajrSwitch);
      await tester.pumpAndSettle();

      expect(
        find.text('تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'),
        findsOneWidget,
      );
      expect(tester.widget<Switch>(fajrSwitch).value, isTrue);
      expect(notified, isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  group('صفحة الاسترجاع: فشل حذف نسخة الأمان يُعلن', () {
    testWidgets('رمي التخزين عند الحذف لا يصعد ولا يدّعي نجاحًا', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        kPreRestoreSafetyKey: jsonEncode({
          'format': 'isghaa-pre-restore-safety',
          'version': 1,
          'reason': 'manualRestore',
          'createdAt': '2026-12-19T00:00:00.000Z',
          'entries': {
            'isghaa.language.v1': {'type': 'string', 'value': 'ar'},
          },
          'downloads': <Object?>[],
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      var calls = 0;
      Future<SharedPreferences> provider() async {
        calls++;
        // قراءة الحالة الأولى تنجح؛ الحذف نفسه يرمي.
        if (calls > 1) throw StateError('storage gone');
        return prefs;
      }

      await tester.pumpWidget(
        MaterialApp(home: BackupRestorePage(prefsProvider: provider)),
      );
      await tester.pumpAndSettle();
      final deleteButton = find.byKey(
        const ValueKey('manual-restore-delete-safety'),
      );
      await tester.ensureVisible(deleteButton);
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('manual-restore-delete-safety-confirm')),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('تعذّر حذف نسخة الأمان؛ ما تزال محفوظة على الجهاز.'),
        findsOneWidget,
      );
      expect(prefs.containsKey(kPreRestoreSafetyKey), isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
