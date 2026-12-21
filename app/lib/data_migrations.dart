// SPDX-License-Identifier: AGPL-3.0-or-later
/// ترقيات مخطط البيانات المحلية: إصدار مركزي، سلسلة خطوات
/// متسلسلة، نسخة احتياطية قبل الترقية، وتراجع آمن عند الفشل.
///
/// لماذا طبقة مركزية؟ كل مخزن محلي له مفتاح `isghaa.*.v1`
/// وdecoder متسامح، لكن بلا إصدار مخطط شامل لا توجد نقطة واحدة
/// تضمن: «هذه البيانات من إصدار قديم، رقّها خطوة خطوة قبل أن
/// يقرأها الكود الجديد، وإن فشلت أي خطوة أعد كل شيء كما كان
/// فلا يضيع تقدم المستخدم». هذه الطبقة هي تلك النقطة، وتعمل
/// مرة عند الإقلاع قبل `runApp` (انظر main.dart).
///
/// العقد (تفصيله في `docs/versioning-and-migrations.md`):
/// - علامة المخطط [kSchemaMarkerKey] عدد صحيح؛ غيابها = مخطط 0
///   (بيانات ما قبل هذه الطبقة، أو تثبيت جديد بلا بيانات).
/// - كل خطوة ترقّي من N إلى N+1 فقط، دالة نقية على لقطة
///   المفاتيح، عديمة الأثر عند إعادة تشغيلها (idempotent)،
///   وتحفظ الحقول/المفاتيح التي لا تفهمها كما هي؛ البيانات
///   التالفة تُترك لقارئها المتسامح ولا تُحذف هنا أبدًا.
/// - قبل أي كتابة بيانات تُحفظ لقطة كاملة (عدا الأسرار) في
///   [kMigrationBackupKey] ويُتحقق من قراءتها؛ فشل النسخ =
///   إلغاء الترقية بلا لمس أي تقدم.
/// - العلامة تُكتب أخيرًا بعد التحقق من كل مفتاح تغيّر. أي
///   فشل (خطوة ترمي، كتابة ترجع false، تحقق يختلف) = تراجع
///   كامل من اللقطة وإعادة العلامة لأصلها؛ فشل التراجع نفسه
///   يُعلن صراحة وتبقى النسخة الاحتياطية للمحاولة التالية.
/// - انهيار العملية في المنتصف آمن: العلامة ما تزال قديمة،
///   والنسخة الاحتياطية الأصلية لا تُدهس عند إعادة المحاولة
///   (تُحفظ إن كانت لنفس الترقية)، والخطوات idempotent.
/// - بيانات من إصدار أحدث (علامة > الحالي، كتخفيض إصدار
///   التطبيق) لا تُلمس إطلاقًا: لا ترقية ولا نسخ ولا حذف،
///   حتى لا يدهس كود قديم تقدمًا كتبه كود أحدث. علامة تالفة
///   (نوع خاطئ/سالبة) = إغلاق آمن بلا أي كتابة، لا تخمين.
/// - لا شيء هنا يمنع فتح التطبيق: كل نتيجة تُرجع في
///   [MigrationReport] والمستدعي يكمل الإقلاع مهما كانت.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// إصدار مخطط البيانات المحلية الحالي. مستقل عن إصدار التطبيق
/// (app_version.dart) وعن إصدار صيغة النسخة الاحتياطية
/// (settings.dart) وعن `v` داخل كل مخزن.
const int kLocalDataSchemaVersion = 2;

/// علامة إصدار المخطط على الجهاز (int). مسجلة في
/// `kLocalDataRegistry`؛ لا تدخل النسخة الاحتياطية ولا تُستعاد
/// منها ولا تحذفها الاستعادة.
const String kSchemaMarkerKey = 'isghaa.schema_version.v1';

/// خانة النسخة الاحتياطية قبل الترقية (JSON واحد، آخر ترقية
/// فقط). مسجلة في `kLocalDataRegistry` كبيانات شخصية لا تدخل
/// النسخة الاحتياطية للمستخدم (هي نسخة من بياناته أصلًا،
/// وإدخالها كان يضخّم الملف ويعيد إحياء حالة قديمة عند
/// الاستعادة)؛ يشملها الحذف الشامل ككل مفاتيح prefs.
const String kMigrationBackupKey = 'isghaa.migration_backup.v1';

/// مفاتيح لا تدخل لقطة ما قبل الترقية أبدًا: أسرار لا يجوز
/// مضاعفة نسخها على الجهاز. اختبار حارس يطابقها مع مفاتيح
/// `secret` في سجلّ البيانات المحلية.
const Set<String> kMigrationExcludedKeys = {
  // نسخة أمان ما قبل الاسترجاع: لقطة داخل لقطة كانت تضخّم
  // النسخ وتعيد إحياء حالة استرجاع قديمة؛ الترقية لا تلمسها.
  'isghaa.pre_restore_safety.v1',
  'isghaa.dev_endpoint.base_url.v1',
  'isghaa.dev_endpoint.api_key.v1',
  'isghaa.trial_endpoint_api_key.v1',
  'isghaa.trial_device_identity.v1',
  'isghaa.password_reset_pkce.v1',
  'isghaa.device_identity.v1',
  'isghaa.account_session.v1',
};

/// سقف حجم اللقطة (أحرف JSON): فوقه تُلغى الترقية بلا كتابة
/// بدل مضاعفة بيانات متضخمة في خانة النسخ؛ القراء المتسامحون
/// يكملون العمل على المخطط القديم وتُعاد المحاولة لاحقًا.
const int kMigrationSnapshotMaxChars = 20 * 1024 * 1024;

/// واجهة prefs الدنيا التي يحتاجها المشغّل؛ تسمح بحقن فشل
/// الكتابة في الاختبارات دون قنوات منصة.
abstract interface class MigrationPrefs {
  Set<String> get keys;
  Object? get(String key);
  Future<bool> setString(String key, String value);
  Future<bool> setInt(String key, int value);
  Future<bool> setBool(String key, bool value);
  Future<bool> setDouble(String key, double value);
  Future<bool> setStringList(String key, List<String> value);
  Future<bool> remove(String key);
}

/// محوّل SharedPreferences الحقيقي.
class SharedPrefsMigrationPrefs implements MigrationPrefs {
  const SharedPrefsMigrationPrefs(this._prefs);

  final SharedPreferences _prefs;

  @override
  Set<String> get keys => _prefs.getKeys();

  @override
  Object? get(String key) => _prefs.get(key);

  @override
  Future<bool> setString(String key, String value) =>
      _prefs.setString(key, value);

  @override
  Future<bool> setInt(String key, int value) => _prefs.setInt(key, value);

  @override
  Future<bool> setBool(String key, bool value) => _prefs.setBool(key, value);

  @override
  Future<bool> setDouble(String key, double value) =>
      _prefs.setDouble(key, value);

  @override
  Future<bool> setStringList(String key, List<String> value) =>
      _prefs.setStringList(key, value);

  @override
  Future<bool> remove(String key) => _prefs.remove(key);
}

/// تحويل خطوة واحدة: لقطة مفاتيح ← لقطة جديدة. نقي،
/// idempotent، ويحفظ ما لا يفهمه.
typedef MigrationTransform = Map<String, Object?> Function(
  Map<String, Object?> snapshot,
);

/// خطوة ترقية من [fromVersion] إلى `fromVersion + 1`.
class LocalDataMigration {
  const LocalDataMigration({
    required this.fromVersion,
    required this.descriptionArabic,
    required this.transform,
  });

  final int fromVersion;
  final String descriptionArabic;
  final MigrationTransform transform;

  int get toVersion => fromVersion + 1;
}

/// سلسلة الترقيات المعتمدة، بترتيب الإصدار. إضافة خطوة جديدة
/// تكون بإلحاقها هنا ورفع [kLocalDataSchemaVersion] واختبارها
/// من fixture الإصدار السابق؛ لا تُعدَّل خطوة منشورة أبدًا.
const List<LocalDataMigration> kLocalDataMigrations = [
  LocalDataMigration(
    fromVersion: 0,
    descriptionArabic:
        'تقريب إحداثيات موقع الجهاز الدقيقة المحفوظة من إصدار '
        'أقدم إلى ~100م في مكانها (كانت تُقرَّب عند القراءة '
        'والتصدير فقط وتبقى الدقيقة على القرص).',
    transform: _migrate0To1,
  ),
  LocalDataMigration(
    fromVersion: 1,
    descriptionArabic:
        'ختم حالة العائلة القديمة بلا حقل v بالإصدار 1 صراحة '
        '(الشكل الذي كان قارئ العائلة يقبله ضمنيًا)، مع حفظ '
        'كل الحقول الأخرى كما هي.',
    transform: _migrate1To2,
  ),
];

Map<String, Object?> _migrate0To1(Map<String, Object?> snapshot) {
  final out = Map<String, Object?>.of(snapshot);
  final raw = out['isghaa.location_choice.v1'];
  if (raw is String) {
    out['isghaa.location_choice.v1'] = normalizeLegacyLocationValue(raw);
  }
  return out;
}

Map<String, Object?> _migrate1To2(Map<String, Object?> snapshot) {
  final out = Map<String, Object?>.of(snapshot);
  final raw = out['isghaa.family.v1'];
  if (raw is String) {
    out['isghaa.family.v1'] = stampLegacyFamilyValue(raw);
  }
  return out;
}

/// تقريب إحداثيات موقع جهاز دقيقة داخل JSON الموقع المحفوظ،
/// مع حفظ كل حقل آخر حرفيًا. قيمة تالفة/غير مفهومة/موقع يدوي
/// أو مدينة ترجع كما هي: الترقية لا تحذف ولا تخترع بيانات.
/// تُستخدم أيضًا عند استعادة نسخة قديمة حتى لا تعود إحداثيات
/// دقيقة إلى القرص بعد أن قرّبتها الترقية.
String normalizeLegacyLocationValue(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return raw;
    if (decoded['source'] != 'device') return raw;
    final lat = decoded['latitude'];
    final lng = decoded['longitude'];
    if (lat is! num || lng is! num) return raw;
    final roundedLat = double.parse(lat.toDouble().toStringAsFixed(3));
    final roundedLng = double.parse(lng.toDouble().toStringAsFixed(3));
    if (roundedLat == lat && roundedLng == lng) return raw;
    return jsonEncode({
      ...decoded,
      'latitude': roundedLat,
      'longitude': roundedLng,
    });
  } catch (_) {
    return raw;
  }
}

/// ختم حالة عائلة قديمة بلا `v` بـ`v: 1` (قارئ العائلة كان
/// يعامل غيابه كإصدار 1؛ الختم يجعل فحوص التصدير/الاستيراد
/// الصارمة متسقة). أي `v` موجود أو قيمة تالفة ترجع كما هي.
String stampLegacyFamilyValue(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return raw;
    if (decoded.containsKey('v')) return raw;
    return jsonEncode({'v': 1, ...decoded});
  } catch (_) {
    return raw;
  }
}

/// نتيجة تشغيل الترقيات عند الإقلاع.
enum MigrationOutcome {
  /// العلامة عند الإصدار الحالي أصلًا؛ لم يُكتب شيء.
  upToDate,

  /// تثبيت بلا بيانات سابقة؛ كُتبت العلامة فقط.
  freshInstall,

  /// اكتملت السلسلة وكُتبت العلامة أخيرًا بعد التحقق.
  migrated,

  /// بيانات من إصدار أحدث من هذا التطبيق؛ لم يُلمس شيء.
  newerSchema,

  /// علامة مخطط تالفة؛ إغلاق آمن بلا أي كتابة.
  corruptMarker,

  /// لا خطوة مسجلة لجزء من السلسلة؛ لم يُلمس شيء.
  missingStep,

  /// فشلت كتابة/تحقق النسخة الاحتياطية قبل الترقية (أو تجاوزت
  /// اللقطة سقف الحجم)؛ أُلغيت الترقية قبل لمس أي بيانات.
  backupFailed,

  /// فشلت خطوة/كتابة/تحقق، وتم التراجع كاملًا من اللقطة.
  rolledBack,

  /// فشل الترقية وفشل التراجع نفسه؛ النسخة الاحتياطية باقية
  /// في خانة النسخ والعلامة ما تزال قديمة للمحاولة التالية.
  rollbackFailed,
}

/// تقرير تشغيل واحد. بلا قيم بيانات: أسماء مفاتيح وأعداد فقط،
/// فيصلح للتسجيل التشخيصي دون تسريب تقدم المستخدم.
class MigrationReport {
  const MigrationReport({
    required this.outcome,
    required this.fromVersion,
    required this.toVersion,
    this.changedKeys = const [],
    this.backupTaken = false,
    this.errorKind,
  });

  final MigrationOutcome outcome;

  /// إصدار المخطط قبل التشغيل (0 عند غياب العلامة).
  final int fromVersion;

  /// الإصدار المستهدف ([kLocalDataSchemaVersion] عادة).
  final int toVersion;

  /// مفاتيح غيّرتها/أضافتها/حذفتها الترقية الناجحة، مرتبة.
  final List<String> changedKeys;

  /// هل كُتبت نسخة ما قبل الترقية في هذا التشغيل (false عند
  /// إعادة محاولة حافظت على نسخة المحاولة الأولى الأصلية).
  final bool backupTaken;

  /// صنف الخطأ عند الفشل (`step`/`write`/`verify`/`marker`/
  /// `snapshot-too-large`...)، بلا نص استثناء قد يحمل بيانات.
  final String? errorKind;

  bool get ok =>
      outcome == MigrationOutcome.upToDate ||
      outcome == MigrationOutcome.freshInstall ||
      outcome == MigrationOutcome.migrated;
}

bool _isSupportedValue(Object? value) =>
    value is String ||
    value is int ||
    value is bool ||
    value is double ||
    value is List<String>;

bool _valuesEqual(Object? a, Object? b) {
  if (a is List<String> && b is List<String>) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
  return a == b;
}

Map<String, Object?> _encodeEntry(Object? value) => switch (value) {
  final String v => {'type': 'string', 'value': v},
  final int v => {'type': 'int', 'value': v},
  final bool v => {'type': 'bool', 'value': v},
  final double v => {'type': 'double', 'value': v},
  final List<String> v => {'type': 'stringList', 'value': v},
  _ => throw StateError('unsupported snapshot value'),
};

Future<bool> _writeValue(MigrationPrefs prefs, String key, Object? value) =>
    switch (value) {
      final String v => prefs.setString(key, v),
      final int v => prefs.setInt(key, v),
      final bool v => prefs.setBool(key, v),
      final double v => prefs.setDouble(key, v),
      final List<String> v => prefs.setStringList(key, v),
      _ => Future.value(false),
    };

/// هل خانة النسخ الحالية نسخة أصلية لنفس هذه الترقية (انهيار
/// سابق في المنتصف)؟ عندها لا تُدهس: هي وحدها تحمل ما قبل أي
/// كتابة جزئية.
bool _existingBackupMatches(Object? raw, int from, int to) {
  if (raw is! String) return false;
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> &&
        decoded['format'] == 'isghaa-migration-backup' &&
        decoded['fromVersion'] == from &&
        decoded['toVersion'] == to &&
        decoded['entries'] is Map<String, dynamic>;
  } catch (_) {
    return false;
  }
}

/// تشغيل سلسلة الترقيات حتى [currentVersion]. لا يرمي أبدًا:
/// كل فشل يرجع في [MigrationReport] والتطبيق يفتح على أي حال
/// بقرائه المتسامحين. [steps]/[currentVersion] seam اختبارات
/// وحقن فشل؛ الإنتاج يستخدم الافتراضيات.
Future<MigrationReport> runLocalDataMigrations(
  MigrationPrefs prefs, {
  int currentVersion = kLocalDataSchemaVersion,
  List<LocalDataMigration> steps = kLocalDataMigrations,
  Set<String> excludedKeys = kMigrationExcludedKeys,
  DateTime Function()? clock,
}) async {
  MigrationReport report(
    MigrationOutcome outcome,
    int from, {
    List<String> changedKeys = const [],
    bool backupTaken = false,
    String? errorKind,
  }) => MigrationReport(
    outcome: outcome,
    fromVersion: from,
    toVersion: currentVersion,
    changedKeys: changedKeys,
    backupTaken: backupTaken,
    errorKind: errorKind,
  );

  final Object? markerRaw;
  try {
    markerRaw = prefs.get(kSchemaMarkerKey);
  } catch (_) {
    return report(MigrationOutcome.corruptMarker, 0, errorKind: 'marker-read');
  }
  if (markerRaw != null && markerRaw is! int) {
    return report(MigrationOutcome.corruptMarker, 0, errorKind: 'marker');
  }
  final from = (markerRaw as int?) ?? 0;
  if (from < 0 || from > 1000000) {
    return report(MigrationOutcome.corruptMarker, 0, errorKind: 'marker');
  }
  if (from == currentVersion) {
    return report(MigrationOutcome.upToDate, from);
  }
  if (from > currentVersion) {
    // تخفيض إصدار التطبيق فوق بيانات أحدث: لا لمس إطلاقًا.
    return report(MigrationOutcome.newerSchema, from);
  }

  // السلسلة كاملة قبل أي كتابة: خطوة ناقصة = إغلاق آمن.
  final chain = <LocalDataMigration>[];
  for (var v = from; v < currentVersion; v++) {
    final step = steps.where((s) => s.fromVersion == v).firstOrNull;
    if (step == null) {
      return report(MigrationOutcome.missingStep, from, errorKind: 'step');
    }
    chain.add(step);
  }

  // لقطة كل ما قد تلمسه الترقية (عدا الأسرار والعلامة وخانة
  // النسخ نفسها). مفاتيح مجهولة تدخل اللقطة للتراجع الكامل
  // لكن الخطوات لا تغيّرها إلا إن عرفتها صراحة.
  final snapshot = <String, Object?>{};
  try {
    for (final key in prefs.keys) {
      if (key == kSchemaMarkerKey ||
          key == kMigrationBackupKey ||
          excludedKeys.contains(key)) {
        continue;
      }
      final value = prefs.get(key);
      if (value == null) continue;
      if (!_isSupportedValue(value)) {
        return report(
          MigrationOutcome.backupFailed,
          from,
          errorKind: 'unsupported-value',
        );
      }
      snapshot[key] = value is List<String> ? List<String>.of(value) : value;
    }
  } catch (_) {
    return report(
      MigrationOutcome.backupFailed,
      from,
      errorKind: 'snapshot-read',
    );
  }

  if (markerRaw == null && snapshot.isEmpty) {
    // تثبيت جديد: لا بيانات تُنسخ ولا تُرقّى، العلامة فقط.
    try {
      if (await prefs.setInt(kSchemaMarkerKey, currentVersion) &&
          prefs.get(kSchemaMarkerKey) == currentVersion) {
        return report(MigrationOutcome.freshInstall, from);
      }
    } catch (_) {
      // يسقط للفشل أدناه؛ الإقلاع التالي يعيد المحاولة.
    }
    return report(
      MigrationOutcome.backupFailed,
      from,
      errorKind: 'marker-write',
    );
  }

  // النسخة الاحتياطية قبل أي كتابة بيانات، مع تحقق قراءة.
  var backupTaken = false;
  try {
    if (!_existingBackupMatches(
      prefs.get(kMigrationBackupKey),
      from,
      currentVersion,
    )) {
      final backupJson = jsonEncode({
        'format': 'isghaa-migration-backup',
        'fromVersion': from,
        'toVersion': currentVersion,
        'createdAt': (clock ?? DateTime.now)().toUtc().toIso8601String(),
        'entries': {
          for (final e in snapshot.entries) e.key: _encodeEntry(e.value),
        },
      });
      if (backupJson.length > kMigrationSnapshotMaxChars) {
        return report(
          MigrationOutcome.backupFailed,
          from,
          errorKind: 'snapshot-too-large',
        );
      }
      if (!await prefs.setString(kMigrationBackupKey, backupJson) ||
          prefs.get(kMigrationBackupKey) != backupJson) {
        return report(
          MigrationOutcome.backupFailed,
          from,
          errorKind: 'backup-write',
        );
      }
      backupTaken = true;
    }
  } catch (_) {
    return report(
      MigrationOutcome.backupFailed,
      from,
      errorKind: 'backup-write',
    );
  }

  Future<bool> rollback(Map<String, Object?> attempted) async {
    try {
      var ok = true;
      // كتابة ما اختلف فقط: مفتاح لم يتغير (أو فشلت كتابته
      // أصلًا فبقي على أصله) لا يحتاج إعادة كتابة قد تفشل
      // وحدها وتحوّل تراجعًا ناجحًا فعليًا إلى فشل معلن.
      for (final e in snapshot.entries) {
        if (!_valuesEqual(prefs.get(e.key), e.value) &&
            !await _writeValue(prefs, e.key, e.value)) {
          ok = false;
        }
      }
      for (final key in attempted.keys) {
        if (!snapshot.containsKey(key) && prefs.keys.contains(key)) {
          if (!await prefs.remove(key)) ok = false;
        }
      }
      // العلامة لأصلها إن تغيرت: قيمة قديمة أو غياب كامل.
      if (prefs.get(kSchemaMarkerKey) != markerRaw) {
        if (markerRaw == null) {
          if (!await prefs.remove(kSchemaMarkerKey)) ok = false;
        } else if (!await prefs.setInt(kSchemaMarkerKey, from)) {
          ok = false;
        }
      }
      // تحقق التراجع فعليًا لا بالادعاء.
      for (final e in snapshot.entries) {
        if (!_valuesEqual(prefs.get(e.key), e.value)) ok = false;
      }
      if (prefs.get(kSchemaMarkerKey) != markerRaw) ok = false;
      return ok;
    } catch (_) {
      return false;
    }
  }

  // حساب النتيجة كاملة في الذاكرة قبل لمس القرص.
  final Map<String, Object?> migrated;
  try {
    var current = Map<String, Object?>.of(snapshot);
    for (final step in chain) {
      current = step.transform(Map<String, Object?>.of(current));
      for (final e in current.entries) {
        if (e.key == kSchemaMarkerKey ||
            e.key == kMigrationBackupKey ||
            excludedKeys.contains(e.key) ||
            !_isSupportedValue(e.value)) {
          throw StateError('migration step produced forbidden entry');
        }
      }
    }
    migrated = current;
  } catch (_) {
    // لم يُكتب شيء بعد؛ التراجع شكلي لكنه يثبت الحالة كما كانت.
    final restored = await rollback(snapshot);
    return report(
      restored ? MigrationOutcome.rolledBack : MigrationOutcome.rollbackFailed,
      from,
      backupTaken: backupTaken,
      errorKind: 'step',
    );
  }

  final changedKeys = <String>[
    for (final key in {...snapshot.keys, ...migrated.keys})
      if (!snapshot.containsKey(key) ||
          !migrated.containsKey(key) ||
          !_valuesEqual(snapshot[key], migrated[key]))
        key,
  ]..sort();

  // الكتابة ثم التحقق ثم العلامة أخيرًا؛ أي فشل = تراجع كامل.
  String? failure;
  try {
    for (final key in changedKeys) {
      final ok = migrated.containsKey(key)
          ? await _writeValue(prefs, key, migrated[key])
          : await prefs.remove(key);
      if (!ok) {
        failure = 'write';
        break;
      }
    }
    if (failure == null) {
      for (final key in changedKeys) {
        final actual = prefs.get(key);
        final matches = migrated.containsKey(key)
            ? _valuesEqual(actual, migrated[key])
            : actual == null && !prefs.keys.contains(key);
        if (!matches) {
          failure = 'verify';
          break;
        }
      }
    }
    if (failure == null &&
        (!await prefs.setInt(kSchemaMarkerKey, currentVersion) ||
            prefs.get(kSchemaMarkerKey) != currentVersion)) {
      failure = 'marker';
    }
  } catch (_) {
    failure ??= 'write';
  }

  if (failure != null) {
    final restored = await rollback(migrated);
    return report(
      restored ? MigrationOutcome.rolledBack : MigrationOutcome.rollbackFailed,
      from,
      backupTaken: backupTaken,
      errorKind: failure,
    );
  }

  // نجحت الترقية: خانة النسخ تبقى لاسترجاع لاحق عند اكتشاف
  // عيب كامن، لكن إحداثيات موقع دقيقة لا تبقى مضاعفة فيها بعد
  // أن قرّبتها الترقية على القرص (خصوصية). فشل المسح لا يفشل
  // ترقية ناجحة؛ الخانة تبقى نسخة صالحة كما هي.
  try {
    final rawBackup = prefs.get(kMigrationBackupKey);
    if (rawBackup is String) {
      final decoded = jsonDecode(rawBackup);
      if (decoded is Map<String, dynamic> &&
          decoded['entries'] is Map<String, dynamic>) {
        final entries = decoded['entries'] as Map<String, dynamic>;
        final location = entries['isghaa.location_choice.v1'];
        if (location is Map<String, dynamic> && location['value'] is String) {
          final scrubbed = normalizeLegacyLocationValue(
            location['value'] as String,
          );
          if (scrubbed != location['value']) {
            location['value'] = scrubbed;
            await prefs.setString(kMigrationBackupKey, jsonEncode(decoded));
          }
        }
      }
    }
  } catch (_) {
    // مسح خصوصية أفضل-جهد بعد نجاح مؤكد، لا شرط نجاح.
  }

  return report(
    MigrationOutcome.migrated,
    from,
    changedKeys: changedKeys,
    backupTaken: backupTaken,
  );
}

/// نقطة إقلاع الإنتاج: SharedPreferences الحقيقي، ولا ترمي
/// أبدًا حتى لو فشل فتح prefs نفسه (التطبيق يفتح، والترقية
/// تُعاد في الإقلاع التالي).
Future<MigrationReport> runLocalDataMigrationsAtStartup() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return await runLocalDataMigrations(SharedPrefsMigrationPrefs(prefs));
  } catch (_) {
    return const MigrationReport(
      outcome: MigrationOutcome.backupFailed,
      fromVersion: 0,
      toVersion: kLocalDataSchemaVersion,
      errorKind: 'prefs-open',
    );
  }
}
