// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة طبقة العبادة/المعرفة/المجمع (aj): مخازن كانت تتجاهل
/// `false` من SharedPreferences فتعلن نجاحًا لم يصل القرص —
/// موقع الصلاة/القبلة (حفظًا ومسحًا، وإعلانًا في البطاقة) وسجل
/// إحصاء الورد (تسجيلًا وحذف تراجع) — وطابع تحديث موقع مستحيل
/// كان يُطبَّع ليوم آخر بدل إسقاطه وحده.
library;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/stats.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingLocationStore implements LocationChoiceStore {
  @override
  Future<LocationChoice?> load() async => null;

  @override
  Future<void> save(LocationChoice choice) async =>
      throw StateError('disk full');

  @override
  Future<void> clear() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.flutter.io/shared_preferences');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// قناة تردّ بـfalse على الكتابة/المسح كما تفعل المنصة عند
  /// تعذّر الوصول للقرص، مع بيانات ابتدائية اختيارية.
  void mockPrefs({
    Map<String, Object> initial = const {},
    required bool writesSucceed,
  }) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getAll' => initial,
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

  group('مخزن الموقع لا يعلن نجاحًا كاذبًا', () {
    test('setString بـfalse يرمي، والحفظ التالي لا يتسمم', () async {
      var succeed = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'getAll' => <String, Object>{},
          'setString' => succeed,
          _ => null,
        };
      });
      SharedPreferences.resetStatic();
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        SharedPreferences.resetStatic();
      });

      const store = SharedPrefsLocationChoiceStore();
      await expectLater(
        store.save(LocationChoice.defaultCairo),
        throwsStateError,
      );
      succeed = true;
      await store.save(LocationChoice.defaultCairo);
    });

    test('remove بـfalse يرمي بدل ادعاء مسح لم يحدث', () async {
      mockPrefs(writesSucceed: false);
      await expectLater(
        const SharedPrefsLocationChoiceStore().clear(),
        throwsStateError,
      );
    });

    test('طابع تحديث مستحيل يسقط وحده ولا ينزاح ليوم آخر', () {
      Map<String, dynamic> json(String updatedAt) => {
        'v': 1,
        'latitude': 30.0,
        'longitude': 31.0,
        'source': 'manual',
        'labelArabic': 'مكان',
        'updatedAt': updatedAt,
      };
      final impossible = LocationChoice.fromJson(
        json('2026-02-31T10:00:00.000'),
      );
      expect(impossible, isNotNull);
      expect(impossible!.updatedAt, isNull);
      expect(
        LocationChoice.fromJson(json('2026-02-28T10:00:00.000+99:99'))!
            .updatedAt,
        isNull,
      );
      expect(LocationChoice.fromJson(json('ليس تاريخًا'))!.updatedAt, isNull);
      expect(
        LocationChoice.fromJson(json('2026-02-28T10:00:00.000'))!.updatedAt,
        DateTime(2026, 2, 28, 10),
      );
    });
  });

  testWidgets('بطاقة الموقع تعلن فشل الحفظ وتبقي اختيار الجلسة', (
    tester,
  ) async {
    LocationChoice? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LocationPickerCard(
              store: _FailingLocationStore(),
              onChanged: (choice) => changed = choice,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final saveButton = find.byKey(const ValueKey('saveManualLocationButton'));
    await tester.ensureVisible(saveButton);
    await tester.pump();
    await tester.tap(saveButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(changed, isNotNull);
    expect(find.textContaining('تعذّر الحفظ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('سجل إحصاء الورد لا يعلن نجاحًا كاذبًا', () {
    test('تسجيل حدث ورد بـsetString false يرمي', () async {
      mockPrefs(writesSucceed: false);
      await expectLater(
        recordStatsEvent(
          StatsEvent(
            date: DateTime(2026, 12, 20),
            kind: StatsKind.wird,
            ayahs: 10,
          ),
        ),
        throwsStateError,
      );
    });

    test('حذف تراجع لم يُحفظ يرمي بدل رجوع true', () async {
      final log = StatsLog(
        entries: [
          StatsEvent(
            date: DateTime(2026, 12, 20),
            kind: StatsKind.wird,
            ayahs: 10,
          ),
        ],
      );
      mockPrefs(
        initial: {'flutter.isghaa.stats_log.v1': log.encode()},
        writesSucceed: false,
      );
      await expectLater(
        removeLastStatsEvent(kind: StatsKind.wird, ayahs: 10),
        throwsStateError,
      );
    });
  });
}
