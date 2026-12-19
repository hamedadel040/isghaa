// طبقة إصدار ونسخ وترقيات بيانات وتراجع آمن.
//
// المبدأ المُختبَر: بيانات من نسخة قديمة تُرقّى بسلسلة خطوات
// متسلسلة بعد نسخة احتياطية قبل الترقية، وأي فشل (خطوة/كتابة/
// تحقق) يرجع بكل شيء كما كان دون فقد تقدم، وبيانات أحدث من
// التطبيق لا تُلمس إطلاقًا.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/app_version.dart';
import 'package:muaalem_app/data_migrations.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/progress_sync.dart';
import 'package:muaalem_app/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// prefs ذاكرة مع سجل كتابات وحقن فشل: كتابة ترجع false، أو
/// قيمة تُفسد بعد كتابتها (فشل تحقق)، أو كل الكتابات تفشل بعد
/// نقطة معينة (فشل تراجع).
class FakeMigrationPrefs implements MigrationPrefs {
  FakeMigrationPrefs([Map<String, Object?> initial = const {}])
    : store = Map.of(initial);

  final Map<String, Object?> store;
  final List<String> writeLog = [];

  /// مفاتيح ترجع كتابتها false ولا تُطبق.
  final Set<String> failKeys = {};

  /// مفاتيح تُكتب بقيمة فاسدة رغم رجوع true (تحقق يفشل).
  final Set<String> corruptKeys = {};

  /// بعد هذا العدد من الكتابات الناجحة تفشل كل كتابة تالية.
  int? failAfterWrites;
  var _writes = 0;

  bool _gate(String key) {
    writeLog.add(key);
    if (failKeys.contains(key)) return false;
    if (failAfterWrites != null && _writes >= failAfterWrites!) {
      return false;
    }
    _writes++;
    return true;
  }

  @override
  Set<String> get keys => store.keys.toSet();

  @override
  Object? get(String key) => store[key];

  Future<bool> _set(String key, Object? value) async {
    if (!_gate(key)) return false;
    store[key] = corruptKeys.contains(key) ? 'CORRUPT' : value;
    return true;
  }

  @override
  Future<bool> setString(String key, String value) => _set(key, value);

  @override
  Future<bool> setInt(String key, int value) => _set(key, value);

  @override
  Future<bool> setBool(String key, bool value) => _set(key, value);

  @override
  Future<bool> setDouble(String key, double value) => _set(key, value);

  @override
  Future<bool> setStringList(String key, List<String> value) =>
      _set(key, value);

  @override
  Future<bool> remove(String key) async {
    if (!_gate(key)) return false;
    store.remove(key);
    return true;
  }
}

/// بيانات مخطط 0 كما كتبها إصدار ما قبل طبقة الترقيات: موقع
/// جهاز بإحداثيات دقيقة، عائلة بلا v، وتقدم حفظ/علامات/ثيم.
Map<String, Object?> legacyV0Fixture() => {
  'isghaa.local_state.v1': jsonEncode({
    'v': 1,
    'lastPosition': {'surah': 2, 'ayah': 255},
    'bookmarks': ['2:255', '36:1'],
    'memorized': ['1:1', '1:2', '112:1'],
  }),
  'isghaa.location_choice.v1': jsonEncode({
    'v': 1,
    'latitude': 30.0444201,
    'longitude': 31.2357116,
    'source': 'device',
    'labelArabic': 'موقعي الحالي',
    'cityId': null,
    'updatedAt': '2026-12-01T10:00:00.000',
    'futureField': 'يبقى كما هو',
  }),
  'isghaa.family.v1': jsonEncode({
    'members': [
      {
        'id': 'm1',
        'name': 'أحمد',
        'role': 'child',
        'age': 10,
        'progress': {
          'memorizedAyahs': 40,
          'wirdTargetAyahs': 10,
          'wirdDoneAyahs': 5,
          'points': 120,
          'updatedAt': '2026-12-01T10:00:00.000',
        },
        'createdAt': '2026-11-01T10:00:00.000',
      },
    ],
    'futureField': 7,
  }),
  'isghaa.theme.v1': 'night',
  'isghaa.hijri.offset_days.v1': 1,
  'isghaa.dev_endpoint.api_key.v1': 'SECRET-KEY',
  'isghaa_unknown_future': 'بيانات لا يعرفها هذا الإصدار',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('إصدار التطبيق', () {
    test('ثوابت الإصدار تطابق pubspec.yaml حرفيًا', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final match = RegExp(
        r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$',
        multiLine: true,
      ).firstMatch(pubspec);
      expect(match, isNotNull, reason: 'سطر version في pubspec');
      expect(kAppVersionName, match!.group(1));
      expect(kAppBuildNumber, int.parse(match.group(2)!));
      expect(kAppVersionLabel, '${match.group(1)}+${match.group(2)}');
    });

    test('سلسلة الترقيات متصلة من 0 حتى الإصدار الحالي', () {
      final froms = [for (final s in kLocalDataMigrations) s.fromVersion];
      expect(froms, [for (var i = 0; i < kLocalDataSchemaVersion; i++) i]);
    });

    test('مفاتيح الأسرار في السجل كلها مستثناة من لقطة الترقية', () {
      for (final item in kLocalDataRegistry) {
        if (item.sensitivity == LocalDataSensitivity.secret) {
          expect(kMigrationExcludedKeys, contains(item.key), reason: item.key);
        }
      }
      final marker = localDataItemForKey(kSchemaMarkerKey);
      final backup = localDataItemForKey(kMigrationBackupKey);
      expect(marker, isNotNull);
      expect(backup, isNotNull);
      expect(marker!.inBackup, isFalse);
      expect(backup!.inBackup, isFalse);
    });
  });

  group('ترقية متسلسلة من نسخ قديمة', () {
    test('مخطط 0 يرقّى خطوتين مع حفظ التقدم وحقول المستقبل', () async {
      final fixture = legacyV0Fixture();
      final prefs = FakeMigrationPrefs(fixture);

      final report = await runLocalDataMigrations(prefs);

      expect(report.outcome, MigrationOutcome.migrated);
      expect(report.fromVersion, 0);
      expect(report.toVersion, kLocalDataSchemaVersion);
      expect(report.backupTaken, isTrue);
      expect(report.changedKeys, [
        'isghaa.family.v1',
        'isghaa.location_choice.v1',
      ]);
      expect(prefs.store[kSchemaMarkerKey], kLocalDataSchemaVersion);

      // التقدم لم يُمس حرفيًا.
      expect(
        prefs.store['isghaa.local_state.v1'],
        fixture['isghaa.local_state.v1'],
      );
      expect(prefs.store['isghaa.theme.v1'], 'night');
      expect(prefs.store['isghaa.hijri.offset_days.v1'], 1);
      expect(
        prefs.store['isghaa_unknown_future'],
        'بيانات لا يعرفها هذا الإصدار',
      );
      final state = LocalState.decode(
        prefs.store['isghaa.local_state.v1'] as String,
      );
      expect(state.memorized.length, 3);
      expect(state.lastPosition, const AyahPosition(surah: 2, ayah: 255));

      // خطوة 0→1: إحداثيات دقيقة قُرّبت في مكانها، وبقية
      // الحقول (بما فيها المجهول) كما هي.
      final location = jsonDecode(
        prefs.store['isghaa.location_choice.v1'] as String,
      ) as Map<String, dynamic>;
      expect(location['latitude'], 30.044);
      expect(location['longitude'], 31.236);
      expect(location['futureField'], 'يبقى كما هو');
      expect(
        LocationChoice.decode(
          prefs.store['isghaa.location_choice.v1'] as String,
        )!.latitude,
        30.044,
      );

      // خطوة 1→2: عائلة بلا v خُتمت، وأعضاؤها وحقولها كما هي.
      final family = jsonDecode(
        prefs.store['isghaa.family.v1'] as String,
      ) as Map<String, dynamic>;
      expect(family['v'], 1);
      expect(family['futureField'], 7);
      expect(
        FamilyState.decode(prefs.store['isghaa.family.v1'] as String)
            .members
            .length,
        1,
      );
    });

    test('النسخة الاحتياطية تُكتب قبل أي كتابة بيانات وتحمل الأصل', () async {
      final fixture = legacyV0Fixture();
      final prefs = FakeMigrationPrefs(fixture);

      await runLocalDataMigrations(prefs);

      expect(prefs.writeLog.first, kMigrationBackupKey);
      // العلامة بعد كل كتابات البيانات (يليها فقط مسح دقة
      // الموقع من خانة النسخ نفسها).
      final markerAt = prefs.writeLog.indexOf(kSchemaMarkerKey);
      expect(markerAt, greaterThan(prefs.writeLog.indexOf('isghaa.family.v1')));
      expect(
        markerAt,
        greaterThan(prefs.writeLog.indexOf('isghaa.location_choice.v1')),
      );
      final backup = jsonDecode(
        prefs.store[kMigrationBackupKey] as String,
      ) as Map<String, dynamic>;
      expect(backup['fromVersion'], 0);
      expect(backup['toVersion'], kLocalDataSchemaVersion);
      final entries = backup['entries'] as Map<String, dynamic>;
      // بعد نجاح الترقية تُمسح دقة الإحداثيات من خانة النسخ
      // نفسها فلا تبقى مضاعفة على القرص؛ بقية الأصل كما هو.
      final slotLocation = jsonDecode(
        (entries['isghaa.location_choice.v1'] as Map)['value'] as String,
      ) as Map<String, dynamic>;
      expect(slotLocation['latitude'], 30.044);
      expect(
        prefs.store[kMigrationBackupKey] as String,
        isNot(contains('30.0444201')),
      );
      expect(
        (entries['isghaa.local_state.v1'] as Map)['value'],
        fixture['isghaa.local_state.v1'],
      );
      // السر لا يُضاعف في خانة النسخ أبدًا.
      expect(entries.containsKey('isghaa.dev_endpoint.api_key.v1'), isFalse);
      expect(
        prefs.store[kMigrationBackupKey] as String,
        isNot(contains('SECRET-KEY')),
      );
      expect(prefs.store['isghaa.dev_endpoint.api_key.v1'], 'SECRET-KEY');
    });

    test('مخطط 1 يرقّى خطوة واحدة فقط ولا يعيد خطوة الموقع', () async {
      final fixture = legacyV0Fixture()
        ..[kSchemaMarkerKey] = 1
        ..['isghaa.location_choice.v1'] = jsonEncode({
          'v': 1,
          'latitude': 30.044,
          'longitude': 31.236,
          'source': 'device',
          'labelArabic': 'موقعي الحالي',
        });
      final prefs = FakeMigrationPrefs(fixture);

      final report = await runLocalDataMigrations(prefs);

      expect(report.outcome, MigrationOutcome.migrated);
      expect(report.fromVersion, 1);
      expect(report.changedKeys, ['isghaa.family.v1']);
      expect(prefs.store[kSchemaMarkerKey], 2);
    });

    test('إعادة التشغيل عند الإصدار الحالي لا تكتب شيئًا', () async {
      final prefs = FakeMigrationPrefs(legacyV0Fixture());
      await runLocalDataMigrations(prefs);
      final writesAfterFirst = prefs.writeLog.length;
      final backupAfterFirst = prefs.store[kMigrationBackupKey];

      final report = await runLocalDataMigrations(prefs);

      expect(report.outcome, MigrationOutcome.upToDate);
      expect(prefs.writeLog.length, writesAfterFirst);
      expect(prefs.store[kMigrationBackupKey], backupAfterFirst);
    });

    test('تثبيت جديد بلا بيانات يكتب العلامة فقط بلا نسخة', () async {
      final prefs = FakeMigrationPrefs();

      final report = await runLocalDataMigrations(prefs);

      expect(report.outcome, MigrationOutcome.freshInstall);
      expect(prefs.store, {kSchemaMarkerKey: kLocalDataSchemaVersion});
    });

    test('بيانات تالفة لا تُحذف ولا تمنع الترقية', () async {
      final prefs = FakeMigrationPrefs({
        'isghaa.local_state.v1': '{"v":1,"memorized":[',
        'isghaa.location_choice.v1': 'not json',
        'isghaa.family.v1': '[1,2',
      });

      final report = await runLocalDataMigrations(prefs);

      expect(report.outcome, MigrationOutcome.migrated);
      expect(report.changedKeys, isEmpty);
      expect(prefs.store['isghaa.local_state.v1'], '{"v":1,"memorized":[');
      expect(prefs.store['isghaa.family.v1'], '[1,2');
    });
  });

  group('تراجع آمن عند الفشل دون فقد تقدم', () {
    test('خطوة ترمي في المنتصف: كل شيء كما كان والعلامة قديمة', () async {
      final fixture = legacyV0Fixture();
      final prefs = FakeMigrationPrefs(fixture);
      final steps = [
        kLocalDataMigrations[0],
        LocalDataMigration(
          fromVersion: 1,
          descriptionArabic: 'خطوة فاشلة للاختبار',
          transform: (_) => throw StateError('boom'),
        ),
      ];

      final report = await runLocalDataMigrations(prefs, steps: steps);

      expect(report.outcome, MigrationOutcome.rolledBack);
      expect(report.errorKind, 'step');
      for (final e in fixture.entries) {
        expect(prefs.store[e.key], e.value, reason: e.key);
      }
      expect(prefs.store.containsKey(kSchemaMarkerKey), isFalse);
      // النسخة الاحتياطية باقية للمحاولة التالية.
      expect(prefs.store.containsKey(kMigrationBackupKey), isTrue);
    });

    test('كتابة بيانات ترجع false: تراجع كامل من اللقطة', () async {
      final fixture = legacyV0Fixture();
      final prefs = FakeMigrationPrefs(fixture)
        ..failKeys.add('isghaa.family.v1');

      final report = await runLocalDataMigrations(prefs);

      expect(report.outcome, MigrationOutcome.rolledBack);
      expect(report.errorKind, 'write');
      // الموقع كُتب قبل فشل العائلة ثم رُجع لأصله الدقيق.
      expect(
        prefs.store['isghaa.location_choice.v1'],
        fixture['isghaa.location_choice.v1'],
      );
      expect(prefs.store['isghaa.family.v1'], fixture['isghaa.family.v1']);
      expect(
        prefs.store['isghaa.local_state.v1'],
        fixture['isghaa.local_state.v1'],
      );
      expect(prefs.store.containsKey(kSchemaMarkerKey), isFalse);
    });

    test('فشل تحقق بعد كتابة ناجحة ظاهريًا: تراجع كامل', () async {
      final fixture = legacyV0Fixture();
      final prefs = FakeMigrationPrefs(fixture)
        ..corruptKeys.add('isghaa.location_choice.v1');

      final report = await runLocalDataMigrations(prefs);

      expect(report.errorKind, 'verify');
      // التراجع أعاد كتابة الأصل لكن حقن الإفساد يفسده أيضًا،
      // فيُعلن فشل التراجع بصراحة بدل نجاح كاذب، والعلامة
      // لم تُكتب والنسخة الاحتياطية باقية.
      expect(report.outcome, MigrationOutcome.rollbackFailed);
      expect(prefs.store.containsKey(kSchemaMarkerKey), isFalse);
      expect(prefs.store.containsKey(kMigrationBackupKey), isTrue);
    });

    test('فشل كتابة النسخة الاحتياطية يلغي قبل لمس أي بيانات', () async {
      final fixture = legacyV0Fixture();
      final prefs = FakeMigrationPrefs(fixture)
        ..failKeys.add(kMigrationBackupKey);

      final report = await runLocalDataMigrations(prefs);

      expect(report.outcome, MigrationOutcome.backupFailed);
      expect(prefs.writeLog, [kMigrationBackupKey]);
      for (final e in fixture.entries) {
        expect(prefs.store[e.key], e.value, reason: e.key);
      }
    });

    test('فشل التراجع نفسه يُعلن وتبقى النسخة والعلامة القديمة', () async {
      final fixture = legacyV0Fixture();
      // نسخة + كتابة موقع تنجح، ثم كل شيء يفشل: كتابة العائلة
      // والتراجع معًا.
      final prefs = FakeMigrationPrefs(fixture)..failAfterWrites = 2;

      final report = await runLocalDataMigrations(prefs);

      expect(report.outcome, MigrationOutcome.rollbackFailed);
      expect(prefs.store.containsKey(kMigrationBackupKey), isTrue);
      expect(prefs.store.containsKey(kSchemaMarkerKey), isFalse);
      final backup = jsonDecode(
        prefs.store[kMigrationBackupKey] as String,
      ) as Map<String, dynamic>;
      final entries = backup['entries'] as Map<String, dynamic>;
      expect(
        (entries['isghaa.local_state.v1'] as Map)['value'],
        fixture['isghaa.local_state.v1'],
      );
    });

    test('انهيار في المنتصف: إعادة المحاولة لا تدهس النسخة الأصلية', () async {
      final fixture = legacyV0Fixture();
      // محاولة أولى كتبت النسخة والموقع ثم «انهارت» قبل العلامة.
      final first = FakeMigrationPrefs(fixture)..failAfterWrites = 2;
      final firstReport = await runLocalDataMigrations(first);
      expect(firstReport.outcome, MigrationOutcome.rollbackFailed);
      final originalBackup = first.store[kMigrationBackupKey];

      // إقلاع تالٍ بلا حقن فشل على الحالة الجزئية نفسها.
      final second = FakeMigrationPrefs(first.store);
      final report = await runLocalDataMigrations(second);

      expect(report.outcome, MigrationOutcome.migrated);
      expect(report.backupTaken, isFalse);
      // النسخة الأصلية لم تُدهس بلقطة الحالة الجزئية: تقدمها
      // الأصلي باقٍ (الفرق الوحيد مسح دقة الموقع بعد النجاح).
      final kept = jsonDecode(
        second.store[kMigrationBackupKey] as String,
      ) as Map<String, dynamic>;
      final original =
          jsonDecode(originalBackup as String) as Map<String, dynamic>;
      expect(kept['fromVersion'], original['fromVersion']);
      expect(
        (kept['entries'] as Map)['isghaa.local_state.v1'],
        (original['entries'] as Map)['isghaa.local_state.v1'],
      );
      expect(
        (kept['entries'] as Map)['isghaa.family.v1'],
        (original['entries'] as Map)['isghaa.family.v1'],
      );
      expect(second.store[kSchemaMarkerKey], kLocalDataSchemaVersion);
      final family = jsonDecode(
        second.store['isghaa.family.v1'] as String,
      ) as Map<String, dynamic>;
      expect(family['v'], 1);
    });
  });

  group('حماية من التخفيض والتلف', () {
    test('بيانات أحدث من التطبيق لا تُلمس إطلاقًا', () async {
      final fixture = legacyV0Fixture()
        ..[kSchemaMarkerKey] = kLocalDataSchemaVersion + 5;
      final prefs = FakeMigrationPrefs(fixture);

      final report = await runLocalDataMigrations(prefs);

      expect(report.outcome, MigrationOutcome.newerSchema);
      expect(prefs.writeLog, isEmpty);
      expect(prefs.store, fixture);
    });

    test('علامة تالفة النوع أو سالبة: إغلاق آمن بلا كتابة', () async {
      for (final bad in ['2', -1, 1.5, true]) {
        final prefs = FakeMigrationPrefs({
          ...legacyV0Fixture(),
          kSchemaMarkerKey: bad,
        });
        final report = await runLocalDataMigrations(prefs);
        expect(report.outcome, MigrationOutcome.corruptMarker, reason: '$bad');
        expect(prefs.writeLog, isEmpty, reason: '$bad');
      }
    });

    test('خطوة ناقصة في السلسلة: لا لمس لأي بيانات', () async {
      final prefs = FakeMigrationPrefs(legacyV0Fixture());

      final report = await runLocalDataMigrations(
        prefs,
        steps: [kLocalDataMigrations[1]],
      );

      expect(report.outcome, MigrationOutcome.missingStep);
      expect(prefs.writeLog, isEmpty);
    });
  });

  group('تكامل مع النسخة الاحتياطية للمستخدم', () {
    test(
      'العلامة وخانة النسخ لا تدخلان التصدير ولا تُحذفان بالاستعادة',
      () async {
        SharedPreferences.setMockInitialValues({
          for (final e in legacyV0Fixture().entries) e.key: e.value!,
          kSchemaMarkerKey: kLocalDataSchemaVersion,
          kMigrationBackupKey: '{"format":"isghaa-migration-backup"}',
        });
        final service = LocalBackupService();
        final exported = await service.exportJson(password: 'password-123');
        expect(exported, isNot(contains(kSchemaMarkerKey)));
        expect(exported, isNot(contains(kMigrationBackupKey)));

        final parsed = await service.parseAsync(
          exported,
          password: 'password-123',
        );
        await service.apply(parsed);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.get(kSchemaMarkerKey), kLocalDataSchemaVersion);
        expect(prefs.get(kMigrationBackupKey), isNotNull);
      },
    );

    test('استعادة نسخة قديمة تطبّع الموقع الدقيق والعائلة بلا v', () async {
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion,
      });
      final service = LocalBackupService();
      final legacy = jsonEncode({
        'format': 'isghaa-backup',
        'version': 1,
        'exportedAt': '2026-12-01T10:00:00.000Z',
        'entries': {
          'isghaa.location_choice.v1': {
            'type': 'string',
            'value': jsonEncode({
              'v': 1,
              'latitude': 30.0444201,
              'longitude': 31.2357116,
              'source': 'device',
              'labelArabic': 'موقعي الحالي',
            }),
          },
          'isghaa.family.v1': {
            'type': 'string',
            'value': jsonEncode({'members': []}),
          },
        },
        'downloads': [],
        // checksum يُحسب في خدمة النسخ؛ نسخة بلا بصمة صحيحة
        // تُرفض، لذا نبنيها عبر تصدير فعلي أدناه بدل التصنيع.
      });
      // مسار التصنيع اليدوي مرفوض بالبصمة كما يجب؛ الاستعادة
      // الفعلية تُختبر عبر تصدير من حالة قديمة ثم تطبيقها.
      await expectLater(
        service.parseAsync(legacy),
        throwsA(isA<BackupException>()),
      );

      SharedPreferences.setMockInitialValues({
        'isghaa.location_choice.v1': jsonEncode({
          'v': 1,
          'latitude': 30.0444201,
          'longitude': 31.2357116,
          'source': 'device',
          'labelArabic': 'موقعي الحالي',
        }),
        'isghaa.family.v1': jsonEncode({'members': []}),
      });
      final exported = await service.exportJson(password: 'password-123');
      SharedPreferences.setMockInitialValues({
        kSchemaMarkerKey: kLocalDataSchemaVersion,
      });
      final parsed = await service.parseAsync(
        exported,
        password: 'password-123',
      );
      await service.apply(parsed);
      final prefs = await SharedPreferences.getInstance();
      final location = jsonDecode(
        prefs.getString('isghaa.location_choice.v1')!,
      ) as Map<String, dynamic>;
      expect(location['latitude'], 30.044);
      final family = jsonDecode(
        prefs.getString('isghaa.family.v1')!,
      ) as Map<String, dynamic>;
      expect(family['v'], 1);
      expect(prefs.get(kSchemaMarkerKey), kLocalDataSchemaVersion);
    });

    test('حالة مزامنة بإصدار داخلي v2 تدخل النسخة وتُستعاد', () async {
      final syncState = ProgressSyncState(
        ownerId: 'owner-1',
        base: ProgressSnapshot(
          memorized: {const AyahPosition(surah: 1, ayah: 1)},
        ),
        knownTombstones: const {},
        lastSyncAt: DateTime.utc(2026, 12, 1),
        observedPosition: null,
        observedPositionAt: null,
      );
      expect(syncState.encode(), contains('"v":2'));
      SharedPreferences.setMockInitialValues({
        'isghaa.progress_sync.v1': syncState.encode(),
      });
      final service = LocalBackupService();
      final exported = await service.exportJson(password: 'password-123');
      final parsed = await service.parseAsync(
        exported,
        password: 'password-123',
      );
      expect(parsed.entries.keys, contains('isghaa.progress_sync.v1'));

      SharedPreferences.setMockInitialValues({});
      await service.apply(parsed);
      final prefs = await SharedPreferences.getInstance();
      final restored = ProgressSyncState.decodeStrict(
        prefs.getString('isghaa.progress_sync.v1'),
      );
      expect(restored, isNotNull);
      expect(restored!.ownerId, 'owner-1');
    });
  });
}
