// SPDX-License-Identifier: AGPL-3.0-or-later
/// الاسترجاع اليدوي الآمن في «إصغاء»: معاينة فروق قبل الاستبدال،
/// نسخة أمان على الجهاز قبل أي استرجاع، تحقق بعد التطبيق، تراجع
/// تلقائي عند الفشل، تراجع يدوي لاحق، واسترجاع يدوي لنسخة ما
/// قبل ترقية مخطط البيانات.
///
/// لماذا طبقة فوق `LocalBackupService.apply`؟ التطبيق المباشر كان
/// استبدالًا تسلسليًا: فشل كتابة في المنتصف يترك حالة جزئية بلا
/// طريق عودة، والمعاينة لم تكن تُظهر ما سيُحذف من الجهاز لأنه
/// غائب من النسخة. هنا العقد:
/// - [BackupRestoreService.preview] يقارن النسخة المتحقق منها
///   بحالة الجهاز الحالية (استبدال/إضافة/بلا تغيير/حذف) دون
///   كتابة أي شيء.
/// - قبل أي استبدال تُحفظ لقطة كاملة للحالة المؤهلة الحالية في
///   [kPreRestoreSafetyKey] ويُتحقق من قراءتها؛ فشل حفظها =
///   إلغاء الاسترجاع قبل لمس أي بيانات. اللقطة حرفية بأنواعها
///   (حتى قيمة تالفة النوع على الجهاز تُحفظ كما هي) لأنها بيانات
///   هذا الجهاز نفسه تعود إليه، لا ملف خارجي — لكن قائمة السماح
///   نفسها تسري: لا أسرار ولا مفاتيح مجهولة تدخلها أو تخرج منها.
/// - بعد التطبيق يُتحقق من كل مفتاح على القرص؛ أي فشل/اختلاف =
///   تراجع كامل من لقطة الأمان وتحقق منه، ويُعلن ذلك صراحة.
///   فشل التراجع نفسه يُعلن أيضًا وتبقى لقطة الأمان للمحاولة
///   اليدوية. انهيار العملية في المنتصف يترك اللقطة سليمة
///   للتراجع اليدوي من صفحة الاسترجاع.
/// - التراجع اليدوي نفسه يحفظ لقطة أمان جديدة للحالة الحالية
///   أولًا، فهو قابل للتراجع بدوره (تبادل، لا تدمير).
/// - نسخة ما قبل الترقية ([kMigrationBackupKey]) تُعايَن وتُسترجع
///   يدويًا بنفس العقد، مع حظر صريح إن كانت بيانات الجهاز من
///   مخطط أحدث من هذا التطبيق أو علامتها تالفة: لا دهس لبيانات
///   أحدث بكود أقدم. مفاتيحها المجهولة لهذا الإصدار لا تُكتب
///   (تُعدّ وتُعلن)، وعلامة المخطط لا تُلمس أبدًا هنا.
/// - بيانات تنزيلات القراء الوصفية: تُحفظ في اللقطة وتُعاد عبر
///   المدير عند التراجع، لكن مدير التنزيلات يدمج ولا يمسح
///   عناصر أضافتها النسخة، فتراجعها تقريبي معلن، لا كامل.
///   ملفات الصوت نفسها لا تدخل أي نسخة هنا أصلًا.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'data_migrations.dart'
    show
        kLocalDataSchemaVersion,
        kMigrationBackupKey,
        kSchemaMarkerKey,
        normalizeLegacyLocationValue,
        stampLegacyFamilyValue;
import 'reciters.dart' show ReciterDownloadManager;
import 'settings.dart';

/// خانة نسخة الأمان قبل الاسترجاع (JSON واحد، آخر استرجاع فقط).
/// مسجلة في `kLocalDataRegistry` كبيانات شخصية لا تدخل النسخة
/// الاحتياطية ولا تُستعاد منها، ومستثناة من لقطة ما قبل الترقية
/// حتى لا تتداخل اللقطات وتتضخم، ويشملها الحذف الشامل.
const String kPreRestoreSafetyKey = 'isghaa.pre_restore_safety.v1';

/// سقف حجم لقطة الأمان (أحرف JSON)؛ فوقه يُلغى الاسترجاع قبل
/// لمس البيانات بدل استرجاع بلا شبكة أمان.
const int kSafetySnapshotMaxChars = 20 * 1024 * 1024;

/// لماذا حُفظت نسخة الأمان الحالية.
enum SafetyReason {
  /// قبل استرجاع يدوي من نسخة احتياطية.
  manualRestore,

  /// قبل استرجاع يدوي لنسخة ما قبل ترقية البيانات.
  migrationRestore,

  /// قبل تراجع يدوي، فالتراجع نفسه قابل للتراجع.
  undoRestore,
}

/// معلومات نسخة الأمان المحفوظة، بلا قيم بيانات.
class SafetySnapshotInfo {
  const SafetySnapshotInfo({
    required this.createdAt,
    required this.reason,
    required this.entryCount,
    required this.downloadsCount,
  });

  final DateTime? createdAt;
  final SafetyReason reason;
  final int entryCount;
  final int downloadsCount;
}

/// معلومات نسخة ما قبل الترقية المحفوظة، بلا قيم بيانات.
class MigrationBackupInfo {
  const MigrationBackupInfo({
    required this.createdAt,
    required this.fromVersion,
    required this.toVersion,
    required this.knownItems,
    required this.unknownCount,
  });

  final DateTime? createdAt;
  final int fromVersion;
  final int toVersion;

  /// عناصر معروفة لهذا الإصدار داخل النسخة (قابلة للاسترجاع).
  final List<LocalDataItem> knownItems;

  /// مفاتيح لا يعرفها هذا الإصدار؛ لا تُكتب عند الاسترجاع.
  final int unknownCount;

  int get entryCount => knownItems.length + unknownCount;
}

/// حالة مخطط البيانات على الجهاز كما تراها صفحة الاسترجاع.
enum LocalSchemaState {
  /// العلامة عند الإصدار المدعوم الحالي.
  upToDate,

  /// علامة أقدم (أو غائبة مع بيانات): الترقية تعمل عند الإقلاع
  /// التالي، والاسترجاع اليدوي ما يزال ممكنًا بحذر معلن.
  pendingUpgrade,

  /// لا علامة ولا بيانات: تثبيت جديد.
  freshInstall,

  /// بيانات من إصدار أحدث من هذا التطبيق؛ لا تُلمس ترقياتها.
  newerThanApp,

  /// علامة تالفة (نوع خاطئ/سالبة)؛ إغلاق آمن.
  corruptMarker,
}

/// لقطة حالة البيانات والنسخ المحلية لصفحة الاسترجاع.
class LocalDataStatus {
  const LocalDataStatus({
    required this.schemaState,
    required this.deviceSchemaVersion,
    required this.supportedSchemaVersion,
    required this.safety,
    required this.safetyCorrupt,
    required this.migrationBackup,
    required this.migrationBackupCorrupt,
  });

  final LocalSchemaState schemaState;

  /// علامة المخطط على الجهاز؛ null عند غيابها أو تلفها.
  final int? deviceSchemaVersion;
  final int supportedSchemaVersion;

  final SafetySnapshotInfo? safety;

  /// خانة أمان موجودة لكن غير قابلة للقراءة/التحقق.
  final bool safetyCorrupt;

  final MigrationBackupInfo? migrationBackup;

  /// خانة نسخة ما قبل ترقية موجودة لكن غير قابلة للقراءة/التحقق.
  final bool migrationBackupCorrupt;
}

/// معاينة فروق استرجاع: ما سيحدث لكل عنصر قبل أي كتابة.
class RestorePreview {
  const RestorePreview({
    required this.replace,
    required this.add,
    required this.unchanged,
    required this.remove,
    required this.downloadsCount,
    required this.downloadsWillApply,
  });

  /// موجود على الجهاز وسيُستبدل بقيمة النسخة المختلفة.
  final List<LocalDataItem> replace;

  /// غير موجود على الجهاز وسيُضاف من النسخة.
  final List<LocalDataItem> add;

  /// موجود وقيمته مطابقة للنسخة؛ لا تغيير فعلي.
  final List<LocalDataItem> unchanged;

  /// موجود على الجهاز وغائب من النسخة؛ سيُحذف (استبدال كامل).
  final List<LocalDataItem> remove;

  /// بيانات تنزيلات وصفية داخل النسخة.
  final int downloadsCount;

  /// هل سيطبّقها مدير مربوط فعلًا، أم ستُتخطى معلنة؟
  final bool downloadsWillApply;

  bool get hasRemovals => remove.isNotEmpty;
  bool get changesAnything =>
      replace.isNotEmpty || add.isNotEmpty || remove.isNotEmpty;
}

/// نتيجة استرجاع آمن ناجح.
class SafeRestoreResult {
  const SafeRestoreResult({required this.report, required this.safety});

  final RestoreReport report;

  /// نسخة الأمان التي حُفظت قبل الاستبدال (للتراجع اليدوي).
  final SafetySnapshotInfo safety;
}

/// خدمة الاسترجاع اليدوي الآمن فوق [LocalBackupService].
class BackupRestoreService {
  BackupRestoreService({
    LocalBackupService? backupService,
    Future<SharedPreferences> Function()? prefsProvider,
    DateTime Function()? clock,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
       _clock = clock ?? DateTime.now,
       _backup =
           backupService ?? LocalBackupService(prefsProvider: prefsProvider);

  final Future<SharedPreferences> Function() _prefsProvider;
  final DateTime Function() _clock;
  final LocalBackupService _backup;

  LocalBackupService get backupService => _backup;

  /// عمليات الاستبدال/التراجع/الحذف متسلسلة: نداءان متزامنان
  /// (ضغطة مزدوجة، أو تراجع أثناء استرجاع) لا يتشابكان على
  /// خانة الأمان نفسها فيدهس أحدهما لقطة الآخر أو يطبّق فوق
  /// حالة نصف مكتوبة. المعاينة والحالة قراءتان لا تدخلان الطابور.
  Future<void> _mutationQueue = Future<void>.value();

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final result = _mutationQueue.then((_) => operation());
    _mutationQueue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  // --- الحالة والمعاينة ---------------------------------------------------

  Future<LocalDataStatus> status() async {
    final prefs = await _prefsProvider();
    final markerRaw = prefs.get(kSchemaMarkerKey);
    final LocalSchemaState state;
    int? deviceVersion;
    if (markerRaw != null && (markerRaw is! int || markerRaw < 0)) {
      state = LocalSchemaState.corruptMarker;
    } else {
      deviceVersion = markerRaw as int?;
      final from = deviceVersion ?? 0;
      if (from > kLocalDataSchemaVersion) {
        state = LocalSchemaState.newerThanApp;
      } else if (from == kLocalDataSchemaVersion) {
        state = LocalSchemaState.upToDate;
      } else if (markerRaw == null && !_hasAnyEligibleData(prefs)) {
        state = LocalSchemaState.freshInstall;
      } else {
        state = LocalSchemaState.pendingUpgrade;
      }
    }
    final safetyRaw = prefs.get(kPreRestoreSafetyKey);
    final safety = _parseSafety(safetyRaw);
    final migrationRaw = prefs.get(kMigrationBackupKey);
    final migration = _parseMigrationBackup(migrationRaw);
    return LocalDataStatus(
      schemaState: state,
      deviceSchemaVersion: deviceVersion,
      supportedSchemaVersion: kLocalDataSchemaVersion,
      safety: safety?.info,
      safetyCorrupt: safetyRaw != null && safety == null,
      migrationBackup: migration?.info,
      migrationBackupCorrupt: migrationRaw != null && migration == null,
    );
  }

  bool _hasAnyEligibleData(SharedPreferences prefs) => kLocalDataRegistry.any(
    (item) => item.inBackup && prefs.containsKey(item.key),
  );

  /// معاينة فروق نسخة متحقق منها مقابل حالة الجهاز، بلا كتابة.
  Future<RestorePreview> preview(
    ParsedBackup backup, {
    ReciterDownloadManager? manager,
  }) async {
    final prefs = await _prefsProvider();
    return _diff(
      prefs,
      {
        for (final e in backup.entries.entries)
          e.key: _normalizedForWrite(e.key, e.value),
      },
      downloadsCount: backup.downloads.length,
      downloadsWillApply: manager != null,
    );
  }

  /// معاينة فروق نسخة ما قبل الترقية، أو null إن لا نسخة صالحة.
  Future<RestorePreview?> previewMigrationBackup({
    ReciterDownloadManager? manager,
  }) async {
    final prefs = await _prefsProvider();
    final parsed = _parseMigrationBackup(prefs.get(kMigrationBackupKey));
    if (parsed == null) return null;
    return _diff(
      prefs,
      {
        for (final e in parsed.knownEntries.entries)
          e.key: _normalizedForWrite(e.key, e.value),
      },
      downloadsCount: 0,
      downloadsWillApply: manager != null,
    );
  }

  RestorePreview _diff(
    SharedPreferences prefs,
    Map<String, Object?> incoming, {
    required int downloadsCount,
    required bool downloadsWillApply,
  }) {
    final replace = <LocalDataItem>[];
    final add = <LocalDataItem>[];
    final unchanged = <LocalDataItem>[];
    final remove = <LocalDataItem>[];
    for (final item in kLocalDataRegistry) {
      if (!item.inBackup) continue;
      final present = prefs.containsKey(item.key);
      if (!incoming.containsKey(item.key)) {
        if (present) remove.add(item);
        continue;
      }
      if (!present) {
        add.add(item);
      } else if (_valuesEqual(prefs.get(item.key), incoming[item.key])) {
        unchanged.add(item);
      } else {
        replace.add(item);
      }
    }
    return RestorePreview(
      replace: replace,
      add: add,
      unchanged: unchanged,
      remove: remove,
      downloadsCount: downloadsCount,
      downloadsWillApply: downloadsWillApply,
    );
  }

  // --- الاسترجاع الآمن -----------------------------------------------------

  /// تطبيق نسخة متحقق منها بعقد الأمان الكامل: لقطة قبل، تطبيق،
  /// تحقق بعد، تراجع تلقائي عند أي فشل.
  ///
  /// يرمي [BackupException] بـ[BackupErrorKind.safetyCopyFailed]
  /// إن تعذّر حفظ اللقطة (لم يُلمس شيء)، وبـ
  /// [BackupErrorKind.restoreRolledBack] إن فشل التطبيق وتم
  /// التراجع كاملًا، وبـ[BackupErrorKind.restoreRollbackFailed]
  /// إن فشل التراجع نفسه (اللقطة باقية للتراجع اليدوي).
  Future<SafeRestoreResult> applyWithSafety(
    ParsedBackup backup, {
    ReciterDownloadManager? manager,
  }) => _enqueue(() => _applyWithSafety(backup, manager: manager));

  Future<SafeRestoreResult> _applyWithSafety(
    ParsedBackup backup, {
    ReciterDownloadManager? manager,
  }) async {
    final prefs = await _prefsProvider();
    final safety = await _captureSafety(
      prefs,
      reason: SafetyReason.manualRestore,
      manager: manager,
    );
    try {
      final report = await _backup.apply(backup, manager: manager);
      _verifyApplied(prefs, backup);
      return SafeRestoreResult(report: report, safety: safety.info);
    } catch (_) {
      await _rollbackOrThrow(prefs, safety, manager: manager);
      throw const BackupException(
        'فشل الاسترجاع في المنتصف، فأُعيدت بياناتك السابقة كاملة من نسخة الأمان. لم يضع شيء.',
        'The restore failed midway, so your previous data was fully '
            'brought back from the safety copy. Nothing was lost.',
        BackupErrorKind.restoreRolledBack,
      );
    }
  }

  /// التراجع اليدوي لآخر استرجاع من نسخة الأمان المحفوظة.
  /// الحالة الحالية تُحفظ لقطة أمان جديدة أولًا، فالتراجع نفسه
  /// قابل للتراجع. يرمي إن لا نسخة أمان صالحة.
  Future<SafeRestoreResult> undoLastRestore({
    ReciterDownloadManager? manager,
  }) => _enqueue(() => _undoLastRestore(manager: manager));

  Future<SafeRestoreResult> _undoLastRestore({
    ReciterDownloadManager? manager,
  }) async {
    final prefs = await _prefsProvider();
    final previous = _parseSafety(prefs.get(kPreRestoreSafetyKey));
    if (previous == null) {
      throw const BackupException(
        'لا توجد نسخة أمان صالحة للتراجع إليها. لم يُغيَّر أي شيء.',
        'There is no valid safety copy to undo to. Nothing was changed.',
      );
    }
    final safety = await _captureSafety(
      prefs,
      reason: SafetyReason.undoRestore,
      manager: manager,
    );
    try {
      final report = await _applySnapshot(prefs, previous, manager: manager);
      return SafeRestoreResult(report: report, safety: safety.info);
    } catch (_) {
      await _rollbackOrThrow(prefs, safety, manager: manager);
      throw const BackupException(
        'فشل التراجع في المنتصف، فأُعيدت حالتك قبل التراجع كاملة. لم يضع شيء.',
        'The undo failed midway, so your pre-undo state was fully '
            'brought back. Nothing was lost.',
        BackupErrorKind.restoreRolledBack,
      );
    }
  }

  /// استرجاع يدوي لنسخة ما قبل ترقية البيانات بنفس عقد الأمان.
  ///
  /// محظور صراحة إن كانت بيانات الجهاز من مخطط أحدث من هذا
  /// التطبيق أو علامة المخطط تالفة أو النسخة نفسها لترقية أحدث
  /// مما يدعمه التطبيق. خانة النسخة تبقى بعد الاسترجاع (حذفها
  /// قرار مستقل في الواجهة)، وعلامة المخطط لا تُلمس.
  Future<SafeRestoreResult> restoreMigrationBackup({
    ReciterDownloadManager? manager,
  }) => _enqueue(() => _restoreMigrationBackup(manager: manager));

  Future<SafeRestoreResult> _restoreMigrationBackup({
    ReciterDownloadManager? manager,
  }) async {
    final prefs = await _prefsProvider();
    final status = await this.status();
    if (status.schemaState == LocalSchemaState.newerThanApp) {
      throw const BackupException(
        'بيانات هذا الجهاز من إصدار أحدث من التطبيق؛ حدّث التطبيق أولًا. لم يُلمس أي شيء.',
        'This device\'s data is from a newer app version; update the '
            'app first. Nothing was touched.',
        BackupErrorKind.unsupportedVersion,
      );
    }
    if (status.schemaState == LocalSchemaState.corruptMarker) {
      throw const BackupException(
        'علامة إصدار البيانات على الجهاز تالفة؛ لم يُلمس أي شيء حتى لا تضيع بياناتك.',
        'The data-version marker on this device is corrupt; nothing '
            'was touched so your data is not lost.',
      );
    }
    final parsed = _parseMigrationBackup(prefs.get(kMigrationBackupKey));
    if (parsed == null) {
      throw const BackupException(
        'لا توجد نسخة ما قبل ترقية صالحة لاسترجاعها. لم يُغيَّر أي شيء.',
        'There is no valid pre-upgrade copy to restore. Nothing was changed.',
      );
    }
    if (parsed.info.toVersion > kLocalDataSchemaVersion) {
      throw const BackupException(
        'نسخة ما قبل الترقية هذه لترقية أحدث مما يدعمه هذا التطبيق؛ حدّث التطبيق أولًا. لم يُلمس أي شيء.',
        'This pre-upgrade copy belongs to an upgrade newer than this '
            'app supports; update the app first. Nothing was touched.',
        BackupErrorKind.unsupportedVersion,
      );
    }
    final safety = await _captureSafety(
      prefs,
      reason: SafetyReason.migrationRestore,
      manager: manager,
    );
    try {
      final report = await _applySnapshot(
        prefs,
        _Snapshot(
          info: safety.info,
          entries: {
            for (final e in parsed.knownEntries.entries)
              e.key: _normalizedForWrite(e.key, e.value),
          },
          downloads: const [],
        ),
        manager: manager,
        downloadsSkipped: parsed.info.unknownCount,
      );
      return SafeRestoreResult(report: report, safety: safety.info);
    } catch (_) {
      await _rollbackOrThrow(prefs, safety, manager: manager);
      throw const BackupException(
        'فشل استرجاع نسخة ما قبل الترقية في المنتصف، فأُعيدت بياناتك السابقة كاملة من نسخة الأمان. لم يضع شيء.',
        'Restoring the pre-upgrade copy failed midway, so your '
            'previous data was fully brought back from the safety '
            'copy. Nothing was lost.',
        BackupErrorKind.restoreRolledBack,
      );
    }
  }

  /// حذف نسخة الأمان المحفوظة بطلب صريح من المستخدم.
  Future<bool> deleteSafetyCopy() => _enqueue(_deleteSafetyCopy);

  Future<bool> _deleteSafetyCopy() async {
    final prefs = await _prefsProvider();
    if (!prefs.containsKey(kPreRestoreSafetyKey)) return true;
    return prefs.remove(kPreRestoreSafetyKey);
  }

  /// حذف نسخة ما قبل الترقية بطلب صريح من المستخدم.
  Future<bool> deleteMigrationBackup() => _enqueue(_deleteMigrationBackup);

  Future<bool> _deleteMigrationBackup() async {
    final prefs = await _prefsProvider();
    if (!prefs.containsKey(kMigrationBackupKey)) return true;
    return prefs.remove(kMigrationBackupKey);
  }

  // --- لقطة الأمان والتراجع ------------------------------------------------

  Future<_Snapshot> _captureSafety(
    SharedPreferences prefs, {
    required SafetyReason reason,
    ReciterDownloadManager? manager,
  }) async {
    final entries = <String, Object?>{};
    for (final item in kLocalDataRegistry) {
      if (!item.inBackup) continue;
      if (!prefs.containsKey(item.key)) continue;
      final value = prefs.get(item.key);
      if (value == null || !_isSupportedValue(value)) {
        throw const BackupException(
          'تعذّر حفظ نسخة أمان من بياناتك الحالية، فأُلغي الاسترجاع قبل لمس أي شيء.',
          'A safety copy of your current data could not be saved, so '
              'the restore was canceled before touching anything.',
          BackupErrorKind.safetyCopyFailed,
        );
      }
      entries[item.key] = value is List<String>
          ? List<String>.of(value)
          : value;
    }
    final downloads = manager?.toJson() ?? const <Map<String, Object?>>[];
    final createdAt = _clock().toUtc();
    final String json;
    try {
      json = jsonEncode({
        'format': 'isghaa-pre-restore-safety',
        'version': 1,
        'reason': reason.name,
        'createdAt': createdAt.toIso8601String(),
        'entries': {
          for (final e in entries.entries) e.key: _encodeEntry(e.value),
        },
        'downloads': downloads,
      });
    } catch (_) {
      // بيانات وصفية/قيم لا يقبلها JSON: إلغاء مهيكل قبل اللمس،
      // لا استثناء خام يصل الواجهة بلا معنى.
      throw const BackupException(
        'تعذّر حفظ نسخة أمان من بياناتك الحالية، فأُلغي الاسترجاع قبل لمس أي شيء.',
        'A safety copy of your current data could not be saved, so '
            'the restore was canceled before touching anything.',
        BackupErrorKind.safetyCopyFailed,
      );
    }
    if (json.length > kSafetySnapshotMaxChars) {
      throw const BackupException(
        'بياناتك الحالية أكبر من أن تُحفظ نسخة أمان منها على الجهاز، فأُلغي الاسترجاع قبل لمس أي شيء.',
        'Your current data is too large to keep a safety copy of on '
            'this device, so the restore was canceled before '
            'touching anything.',
        BackupErrorKind.safetyCopyFailed,
      );
    }
    final bool written;
    try {
      written = await prefs.setString(kPreRestoreSafetyKey, json);
    } catch (_) {
      throw const BackupException(
        'تعذّر حفظ نسخة أمان من بياناتك الحالية، فأُلغي الاسترجاع قبل لمس أي شيء.',
        'A safety copy of your current data could not be saved, so '
            'the restore was canceled before touching anything.',
        BackupErrorKind.safetyCopyFailed,
      );
    }
    if (!written || prefs.get(kPreRestoreSafetyKey) != json) {
      throw const BackupException(
        'تعذّر حفظ نسخة أمان من بياناتك الحالية، فأُلغي الاسترجاع قبل لمس أي شيء.',
        'A safety copy of your current data could not be saved, so '
            'the restore was canceled before touching anything.',
        BackupErrorKind.safetyCopyFailed,
      );
    }
    return _Snapshot(
      info: SafetySnapshotInfo(
        createdAt: createdAt.toLocal(),
        reason: reason,
        entryCount: entries.length,
        downloadsCount: downloads.length,
      ),
      entries: entries,
      downloads: downloads,
    );
  }

  /// تطبيق لقطة (أمان/ما قبل ترقية) استبدالًا كاملًا للمؤهل، مع
  /// تحقق قراءة بعده. يرمي عند أي فشل كتابة/تحقق.
  Future<RestoreReport> _applySnapshot(
    SharedPreferences prefs,
    _Snapshot snapshot, {
    ReciterDownloadManager? manager,
    int downloadsSkipped = 0,
  }) async {
    for (final e in snapshot.entries.entries) {
      if (!await _writeValue(prefs, e.key, e.value)) {
        throw StateError('snapshot write failed');
      }
    }
    final removed = <String>[];
    for (final item in kLocalDataRegistry) {
      if (!item.inBackup) continue;
      if (!snapshot.entries.containsKey(item.key) &&
          prefs.containsKey(item.key)) {
        if (!await prefs.remove(item.key)) {
          throw StateError('snapshot remove failed');
        }
        removed.add(item.key);
      }
    }
    for (final item in kLocalDataRegistry) {
      if (!item.inBackup) continue;
      final expected = snapshot.entries[item.key];
      final actual = prefs.get(item.key);
      final matches = snapshot.entries.containsKey(item.key)
          ? _valuesEqual(actual, expected)
          : actual == null && !prefs.containsKey(item.key);
      if (!matches) throw StateError('snapshot verify failed');
    }
    var downloadsRestored = 0;
    var skipped = downloadsSkipped;
    if (snapshot.downloads.isNotEmpty) {
      if (manager == null) {
        skipped += snapshot.downloads.length;
      } else {
        downloadsRestored = manager.restore(snapshot.downloads);
        skipped += snapshot.downloads.length - downloadsRestored;
      }
    }
    return RestoreReport(
      restoredKeys: snapshot.entries.keys.toList(),
      removedKeys: removed,
      downloadsRestored: downloadsRestored,
      downloadsSkipped: skipped,
    );
  }

  void _verifyApplied(SharedPreferences prefs, ParsedBackup backup) {
    for (final item in kLocalDataRegistry) {
      if (!item.inBackup) continue;
      if (backup.entries.containsKey(item.key)) {
        final expected = _normalizedForWrite(
          item.key,
          backup.entries[item.key],
        );
        if (!_valuesEqual(prefs.get(item.key), expected)) {
          throw StateError('restore verify failed');
        }
      } else if (prefs.containsKey(item.key)) {
        throw StateError('restore verify failed');
      }
    }
  }

  Future<void> _rollbackOrThrow(
    SharedPreferences prefs,
    _Snapshot safety, {
    ReciterDownloadManager? manager,
  }) async {
    try {
      await _applySnapshot(prefs, safety, manager: manager);
    } catch (_) {
      throw const BackupException(
        'فشل الاسترجاع وفشل التراجع التلقائي أيضًا. نسخة الأمان ما تزال محفوظة على الجهاز؛ جرّب التراجع اليدوي من صفحة الاسترجاع ولا تحذف بيانات التطبيق.',
        'The restore failed and the automatic rollback failed too. '
            'The safety copy is still on this device; try the manual '
            'undo on the restore page and do not clear the app data.',
        BackupErrorKind.restoreRollbackFailed,
      );
    }
  }

  // --- قراءة الخانات بتحقق صارم ---------------------------------------------

  _Snapshot? _parseSafety(Object? raw) {
    if (raw is! String || raw.length > kSafetySnapshotMaxChars) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    final map = decoded;
    if (map['format'] != 'isghaa-pre-restore-safety' || map['version'] != 1) {
      return null;
    }
    final reason = SafetyReason.values
        .where((r) => r.name == map['reason'])
        .firstOrNull;
    if (reason == null) return null;
    final entries = _decodeAllowlistedEntries(map['entries']);
    if (entries == null) return null;
    final downloads = _decodeDownloads(map['downloads']);
    if (downloads == null) return null;
    return _Snapshot(
      info: SafetySnapshotInfo(
        createdAt: _parseDate(map['createdAt']),
        reason: reason,
        entryCount: entries.length,
        downloadsCount: downloads.length,
      ),
      entries: entries,
      downloads: downloads,
    );
  }

  _MigrationSnapshot? _parseMigrationBackup(Object? raw) {
    if (raw is! String || raw.length > kSafetySnapshotMaxChars) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic> ||
        decoded['format'] != 'isghaa-migration-backup') {
      return null;
    }
    final from = decoded['fromVersion'];
    final to = decoded['toVersion'];
    final rawEntries = decoded['entries'];
    if (from is! int || to is! int || from < 0 || to < from) return null;
    if (rawEntries is! Map<String, dynamic>) return null;
    final known = <String, Object?>{};
    final knownItems = <LocalDataItem>[];
    var unknown = 0;
    for (final e in rawEntries.entries) {
      final item = localDataItemForKey(e.key);
      if (item == null || !item.inBackup) {
        // مجهول أو غير مؤهل (علامة/خانة/سرّ): لا يُكتب أبدًا.
        unknown++;
        continue;
      }
      final value = _decodeEntry(e.value);
      if (value == _invalidEntry) return null;
      known[e.key] = value;
      knownItems.add(item);
    }
    return _MigrationSnapshot(
      info: MigrationBackupInfo(
        createdAt: _parseDate(decoded['createdAt']),
        fromVersion: from,
        toVersion: to,
        knownItems: knownItems,
        unknownCount: unknown,
      ),
      knownEntries: known,
    );
  }

  /// مدخلات خانة أمان: قائمة سماح المؤهل فقط، أنواع مدعومة،
  /// حدود حجم. أي عنصر غريب يُبطل الخانة كلها (لا تطبيق جزئي).
  Map<String, Object?>? _decodeAllowlistedEntries(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    if (raw.length > kLocalDataRegistry.length) return null;
    final entries = <String, Object?>{};
    for (final e in raw.entries) {
      final item = localDataItemForKey(e.key);
      if (item == null || !item.inBackup) return null;
      final value = _decodeEntry(e.value);
      if (value == _invalidEntry) return null;
      entries[e.key] = value;
    }
    return entries;
  }

  List<Map<String, Object?>>? _decodeDownloads(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List<dynamic> || raw.length > 114 * 16) return null;
    final downloads = <Map<String, Object?>>[];
    for (final entry in raw) {
      if (entry is! Map<String, dynamic>) return null;
      downloads.add(Map<String, Object?>.from(entry));
    }
    return downloads;
  }

  DateTime? _parseDate(Object? raw) =>
      raw is String ? DateTime.tryParse(raw)?.toLocal() : null;
}

class _Snapshot {
  const _Snapshot({
    required this.info,
    required this.entries,
    required this.downloads,
  });

  final SafetySnapshotInfo info;
  final Map<String, Object?> entries;
  final List<Map<String, Object?>> downloads;
}

class _MigrationSnapshot {
  const _MigrationSnapshot({required this.info, required this.knownEntries});

  final MigrationBackupInfo info;
  final Map<String, Object?> knownEntries;
}

const Object _invalidEntry = Object();

bool _isSupportedValue(Object? value) =>
    value is String ||
    value is int ||
    value is bool ||
    // double غير منتهٍ (NaN/Infinity من بيانات تالفة/مستقبلية)
    // لا يقبله JSON: عدّه مدعومًا كان يجعل jsonEncode يرمي
    // استثناء خامًا بدل رفض مهيكل قبل لمس أي بيانات.
    (value is double && value.isFinite) ||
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

Object? _decodeEntry(Object? raw) {
  if (raw is! Map<String, dynamic>) return _invalidEntry;
  final value = raw['value'];
  return switch (raw['type']) {
    'string' => value is String ? value : _invalidEntry,
    'int' => value is int ? value : _invalidEntry,
    'bool' => value is bool ? value : _invalidEntry,
    'double' =>
      value is num && value.isFinite ? value.toDouble() : _invalidEntry,
    'stringList' =>
      value is List<dynamic> && value.every((e) => e is String)
          ? [for (final e in value) e as String]
          : _invalidEntry,
    _ => _invalidEntry,
  };
}

Future<bool> _writeValue(SharedPreferences prefs, String key, Object? value) =>
    switch (value) {
      final String v => prefs.setString(key, v),
      final int v => prefs.setInt(key, v),
      final bool v => prefs.setBool(key, v),
      final double v => prefs.setDouble(key, v),
      final List<String> v => prefs.setStringList(key, v),
      _ => Future.value(false),
    };

/// نفس تطبيع `LocalBackupService.apply` عند الكتابة، حتى تطابق
/// المعاينة والتحقق ما يُكتب فعلًا (لا إحداثيات دقيقة ولا عائلة
/// بلا إصدار تعود إلى القرص من نسخة قديمة).
Object? _normalizedForWrite(String key, Object? value) => switch ((
  key,
  value,
)) {
  ('isghaa.location_choice.v1', final String v) => normalizeLegacyLocationValue(
    v,
  ),
  ('isghaa.family.v1', final String v) => stampLegacyFamilyValue(v),
  // نفس تنقية كتابة المفضلة في LocalBackupService.apply،
  // حتى تطابق المعاينة والتحقق ما يُكتب فعلًا.
  (kDrawerFavoritesKey, final List<dynamic> v) => sanitizedDrawerFavorites(v),
  _ => value,
};

/// تنقية مفتاح بيانات واحد من النسختين المحليتين على الجهاز
/// (نسخة أمان ما قبل الاسترجاع ونسخة ما قبل الترقية): حذف
/// بيانات الأطفال/العائلة وحدها كان يزيل مفتاحها الحي ويبقي
/// نسخة كاملة منها داخل النسختين قابلة للاسترجاع، رغم إعلان
/// الحذف نهائيًا. هنا يُزال مدخل المفتاح من كل نسخة مع تحقق
/// قراءة، وتبقى بقية مدخلات النسخة كما هي. نسخة تالفة الشكل
/// تحمل المفتاح ولا تقبل التنقية تُحذف كلها (هي غير قابلة
/// للاسترجاع أصلًا بتحقق القراءة الصارم) فلا تبقى بيانات
/// الطفل على الجهاز بحجة تلف النسخة. يرجع false عند أي فشل
/// كتابة/تحقق فلا يُدّعى حذف نهائي لم يكتمل.
Future<bool> scrubKeyFromLocalCopies(
  SharedPreferences prefs,
  String key,
) async {
  var ok = true;
  for (final copyKey in [kPreRestoreSafetyKey, kMigrationBackupKey]) {
    final raw = prefs.get(copyKey);
    if (raw == null) continue;
    if (raw is! String) {
      // نوع غريب في خانة نسخة: لا يُقرأ ولا يُسترجع، ويُزال
      // حتى لا يبقى محتوى مجهول بعد حذف معلن نهائيًا.
      ok = await prefs.remove(copyKey) && ok;
      continue;
    }
    Map<String, dynamic>? decoded;
    try {
      final parsed = jsonDecode(raw);
      if (parsed is Map<String, dynamic>) decoded = parsed;
    } catch (_) {
      decoded = null;
    }
    final entries = decoded?['entries'];
    if (decoded == null || entries is! Map<String, dynamic>) {
      // نسخة تالفة الشكل: تُحذف كلها إن حملت المفتاح، ولو
      // مكتوبًا بهروب JSON ‏(‎\u002e‎ بدل النقطة) فالنص الخام
      // لا يحتوي المفتاح حرفيًا بينما فكّها عند الاسترجاع
      // كان سيعيده. فكّ الهروب للكشف فقط.
      if (_mentionsKey(raw, key)) {
        ok = await prefs.remove(copyKey) && ok;
      }
      continue;
    }
    // الشكل سليم: الحكم للمدخلات المفكوكة نفسها، فمفتاح مكتوب
    // بهروب JSON داخل entries يُكشف ويُزال، وذكر المفتاح داخل
    // قيمة نصية لا يدمّر نسخة أمان لا تحمل مدخله.
    if (!entries.containsKey(key)) continue;
    entries.remove(key);
    final rewritten = jsonEncode(decoded);
    try {
      final written = await prefs.setString(copyKey, rewritten);
      ok = written && prefs.get(copyKey) == rewritten && ok;
    } catch (_) {
      ok = false;
    }
  }
  return ok;
}

/// هل يذكر نص خام [key] حرفيًا أو بهروب JSON ‏(‎\uXXXX‎)؟
/// للكشف في نسخة تالفة لا تقبل الفكّ الكامل فقط.
bool _mentionsKey(String raw, String key) {
  if (raw.contains(key)) return true;
  final unescaped = raw.replaceAllMapped(
    RegExp(r'\\u([0-9a-fA-F]{4})'),
    (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
  );
  return unescaped.contains(key);
}
