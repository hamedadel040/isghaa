// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة طبقة العائلة/الأطفال/الحسابات/المزامنة (ak):
/// - مخازن العائلة والأطفال وحالة مزامنة التقدم وخطة الحفظ كانت
///   تتجاهل `false` من SharedPreferences فتُعلن نجاحًا لم يصل
///   القرص (وحارس محاولات PIN يصفّره إعادة الفتح).
/// - أرقام غربية تتسرب لواجهة عربية: نجوم الأطفال، إحصاءات
///   لوحة العائلة، تاريخ الموافقة/الدعوة، ووقت آخر مزامنة.
/// - طابع انتهاء مخزّن أبعد من سقف القبول (جلسة حساب/هوية
///   جهاز) كان يمنع التجديد/إعادة التسجيل أبدًا.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/device_identity.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/kids_page.dart';
import 'package:muaalem_app/plan_stats_sync.dart';
import 'package:muaalem_app/progress_sync.dart';
import 'package:muaalem_app/progress_sync_page.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.flutter.io/shared_preferences');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mockPrefs({required bool writesSucceed}) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getAll' => <String, Object>{},
        'setString' || 'remove' => writesSucceed,
        _ => null,
      };
    });
    SharedPreferences.resetStatic();
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      SharedPreferences.resetStatic();
    });
  }

  group('مخازن لا تعلن نجاح حفظ كاذبًا', () {
    test('عائلة وأطفال: setString بـfalse يرمي', () async {
      mockPrefs(writesSucceed: false);
      await expectLater(
        SharedPrefsFamilyStore().save(FamilyState()),
        throwsStateError,
      );
      await expectLater(
        SharedPrefsKidsStore().save(KidsState()),
        throwsStateError,
      );
    });

    test('حالة مزامنة التقدم: حفظ ومسح بـfalse يرميان', () async {
      mockPrefs(writesSucceed: false);
      final store = SharedPrefsProgressSyncStateStore();
      await expectLater(
        store.save(
          ProgressSyncState(
            ownerId: 'u1',
            base: ProgressSnapshot(),
            knownTombstones: const {},
            lastSyncAt: DateTime.utc(2026, 12, 20),
            observedPosition: null,
            observedPositionAt: null,
          ),
        ),
        throwsStateError,
      );
      await expectLater(store.clear(), throwsStateError);
    });

    test('خطة الحفظ المدمجة: كتابة ومسح بـfalse يرميان', () async {
      mockPrefs(writesSucceed: false);
      final port = SharedPrefsLocalPlanStatsPort();
      await expectLater(port.savePlanRaw('{}'), throwsStateError);
      await expectLater(port.savePlanRaw(null), throwsStateError);
    });

    test('حفظ ناجح يمر كما هو', () async {
      mockPrefs(writesSucceed: true);
      await SharedPrefsFamilyStore().save(FamilyState());
      await SharedPrefsKidsStore().save(KidsState());
      await SharedPrefsLocalPlanStatsPort().savePlanRaw('{}');
    });
  });

  group('أرقام الواجهة بلغة الواجهة', () {
    test('وقت آخر مزامنة عربي الأرقام، وغربي في الإنجليزية', () {
      final time = DateTime(2026, 12, 20, 9, 5);
      expect(formatSyncTime(time, AppLanguage.ar), '٢٠٢٦-١٢-٢٠ ٠٩:٠٥');
      expect(formatSyncTime(time, AppLanguage.en), '2026-12-20 09:05');
    });

    testWidgets('نجوم الأطفال بأرقام عربية في الواجهة العربية', (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final data = await tester.runAsync(QuranData.load);
      final store = MemoryKidsStore(
        KidsState(
          profile: KidsProfile(nickname: 'نور', stars: 12),
          lock: ParentLock()..setPin('2468'),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: KidsPage(
            store: store,
            dataLoader: () async => data!,
            adhkarLoader: () async => throw StateError('no adhkar'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('١٢'), findsOneWidget);
      expect(find.text('12'), findsNothing);
    });
  });

  group('طابع انتهاء مخزّن مستحيل يسقط وحده', () {
    final now = DateTime.utc(2026, 12, 20, 12);

    String accountRaw(DateTime expiresAt) => jsonEncode({
      'user_id': 'u1',
      'email': 'a@example.com',
      'access_token': 'access-token',
      'refresh_token': 'refresh-token',
      'expires_at': expiresAt.toUtc().toIso8601String(),
    });

    String deviceRaw(DateTime expiresAt) => jsonEncode({
      'device_id': 'd1',
      'device_token': 'device-token',
      'expires_at': expiresAt.toUtc().toIso8601String(),
    });

    test('جلسة حساب بسنة 9999 مرفوضة، وضمن السقف مقبولة', () {
      expect(
        AccountSession.fromStorageJson(
          accountRaw(DateTime.utc(9999)),
          now: now,
        ),
        isNull,
      );
      expect(
        AccountSession.fromStorageJson(
          accountRaw(now.add(const Duration(hours: 1))),
          now: now,
        ),
        isNotNull,
      );
      // منتهية فعلًا تبقى مقبولة: التجديد بتوكن التحديث مسارها.
      expect(
        AccountSession.fromStorageJson(
          accountRaw(now.subtract(const Duration(hours: 1))),
          now: now,
        ),
        isNotNull,
      );
    });

    test('هوية جهاز بسنة 9999 مرفوضة، وضمن السقف مقبولة', () {
      expect(
        DeviceIdentity.fromStorageJson(deviceRaw(DateTime.utc(9999)), now: now),
        isNull,
      );
      expect(
        DeviceIdentity.fromStorageJson(
          deviceRaw(now.add(const Duration(days: 30))),
          now: now,
        ),
        isNotNull,
      );
    });
  });
}
