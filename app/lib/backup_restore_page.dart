// SPDX-License-Identifier: AGPL-3.0-or-later
/// صفحة «الاسترجاع اليدوي» في «إصغاء»: استرجاع نسخة احتياطية
/// من ملف يختاره المستخدم أو نص يلصقه أو الملف المحفوظ داخل
/// التطبيق، مع معاينة فروق كاملة قبل الاستبدال وتأكيد صريح
/// ونسخة أمان قبل الاسترجاع وتراجع يدوي بعده، وحالة ترقيات
/// مخطط البيانات ونسخة ما قبل الترقية واسترجاعها اليدوي.
///
/// العقد الأمني في `backup_restore.dart`؛ هذه الصفحة عرض وتأكيد
/// فقط: لا كتابة قبل تحقق كامل من الملف (سلامة/إصدار/كلمة مرور)
/// ومعاينة وتأكيد، وملف تالف أو أحدث يُرفض برسالة واضحة دون
/// مساس بالبيانات. لا حساب ولا خادم ولا رفع لأي ملف.
library;

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_restore.dart';
import 'i18n.dart';
import 'reciters.dart' show ReciterDownloadManager;
import 'settings.dart';
import 'settings_page.dart' show BackupPasswordDialog;
import 'design_system.dart';

class BackupRestorePage extends StatefulWidget {
  const BackupRestorePage({
    super.key,
    this.service,
    this.backupService,
    this.prefsProvider,
    this.manager,
    this.pickBackupText,
    this.readSavedBackupText,
    this.onRestored,
  });

  /// خدمة الاسترجاع الآمن؛ الافتراضي مبنية على [backupService]
  /// و[prefsProvider] نفسيهما حتى تتشارك الصفحتان الحالة.
  final BackupRestoreService? service;
  final LocalBackupService? backupService;
  final Future<SharedPreferences> Function()? prefsProvider;

  /// مدير تنزيلات التطبيق نفسه لبيانات التنزيلات الوصفية؛ غيابه
  /// يُعلن في المعاينة تخطيًا لا نجاحًا وهميًا.
  final ReciterDownloadManager? manager;

  /// اختيار ملف نسخة وقراءة نصه؛ null عند إلغاء الاختيار.
  /// قابل للحقن للاختبارات، والافتراضي منتقي نظام التشغيل.
  final Future<String?> Function()? pickBackupText;

  /// قراءة `isghaa-backup.json` المحفوظ في مستندات التطبيق؛
  /// null إن لا ملف محفوظ. قابل للحقن للاختبارات.
  final Future<String?> Function()? readSavedBackupText;

  /// بعد أي استرجاع/تراجع ناجح: على المنسّق إعادة تحميل حالة
  /// الذاكرة وإعادة جدولة الإشعارات.
  final VoidCallback? onRestored;

  @override
  State<BackupRestorePage> createState() => _BackupRestorePageState();
}

class _BackupRestorePageState extends State<BackupRestorePage> {
  late final BackupRestoreService _service;
  final _pasteController = TextEditingController();

  LocalDataStatus? _status;
  RestorePreview? _migrationPreview;
  ParsedBackup? _parsed;
  RestorePreview? _preview;
  bool _loading = true;
  bool _busy = false;

  /// خطأ/نتيجة بصيغة قالب عربي + وسائط، حتى تتبع لغة الواجهة
  /// عند تبديلها والصفحة مفتوحة.
  ({String template, List<Object?> args})? _error;
  BackupException? _backupError;
  ({String template, List<Object?> args})? _result;

  AppLanguage get _lang => context.language;

  @override
  void initState() {
    super.initState();
    _service =
        widget.service ??
        BackupRestoreService(
          backupService: widget.backupService,
          prefsProvider: widget.prefsProvider,
        );
    _load();
  }

  @override
  void dispose() {
    _pasteController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final status = await _service.status();
      final migrationPreview = status.migrationBackup == null
          ? null
          : await _service.previewMigrationBackup(manager: widget.manager);
      if (!mounted) return;
      setState(() {
        _status = status;
        _migrationPreview = migrationPreview;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = (
          template: 'تعذّرت قراءة حالة البيانات المحلية على هذا الجهاز.',
          args: const [],
        );
      });
    }
  }

  void _setError(String template, [List<Object?> args = const []]) {
    setState(() {
      _error = (template: template, args: args);
      _backupError = null;
      _result = null;
    });
  }

  void _setBackupError(BackupException e) {
    setState(() {
      _backupError = e;
      _error = null;
      _result = null;
    });
  }

  void _setResult(String template, [List<Object?> args = const []]) {
    setState(() {
      _result = (template: template, args: args);
      _error = null;
      _backupError = null;
    });
  }

  String _date(DateTime? value) {
    if (value == null) return 'وقت غير معروف'.tr(_lang);
    String two(int n) => n.toString().padLeft(2, '0');
    return _lang.digits(
      '${value.year}-${two(value.month)}-${two(value.day)} '
      '${two(value.hour)}:${two(value.minute)}',
    );
  }

  // --- التحقق والمعاينة -----------------------------------------------------

  Future<void> _verify(String raw) async {
    String? password;
    if (LocalBackupService.isEncryptedBackup(raw)) {
      password = await showDialog<String>(
        context: context,
        builder: (_) => const BackupPasswordDialog(confirm: false),
      );
      if (password == null || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final parsed = await _service.backupService.parseAsync(
        raw,
        password: password,
      );
      final preview = await _service.preview(parsed, manager: widget.manager);
      if (!mounted) return;
      setState(() {
        _parsed = parsed;
        _preview = preview;
        _error = null;
        _backupError = null;
        _result = null;
      });
    } on BackupException catch (e) {
      // ملف تالف/كلمة خاطئة/إصدار أحدث: لم يُكتب أي شيء.
      if (mounted) {
        setState(() {
          _parsed = null;
          _preview = null;
        });
        _setBackupError(e);
      }
    } catch (_) {
      if (mounted) {
        _setError('تعذّر التحقق من النسخة؛ لم يُغيَّر أي شيء من بياناتك.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFile() async {
    setState(() => _busy = true);
    final String? raw;
    try {
      raw = await (widget.pickBackupText ?? _defaultPickBackupText)();
    } on _BackupFileTooLarge {
      if (mounted) {
        setState(() => _busy = false);
        _setError('الملف أكبر من أن يكون نسخة إصغاء صالحة؛ لم يُغيَّر أي شيء.');
      }
      return;
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        _setError(
          'تعذّرت قراءة الملف المختار؛ تأكد أنه ملف نسخة إصغاء نصي. لم يُغيَّر أي شيء.',
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (raw == null) return; // إلغاء الاختيار
    await _verify(raw);
  }

  Future<String?> _defaultPickBackupText() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'اختر ملف النسخة الاحتياطية'.tr(_lang),
      type: FileType.custom,
      allowedExtensions: const ['json', 'txt'],
    );
    if (files.isEmpty) return null;
    final bytes = <int>[];
    await for (final chunk in files.first.readAsByteStream()) {
      bytes.addAll(chunk);
      if (bytes.length > LocalBackupService.maxBackupChars) {
        throw const _BackupFileTooLarge();
      }
    }
    return utf8.decode(bytes);
  }

  Future<void> _useSavedFile() async {
    setState(() => _busy = true);
    final String? raw;
    try {
      raw = await (widget.readSavedBackupText ?? _defaultReadSaved)();
    } on _BackupFileTooLarge {
      if (mounted) {
        setState(() => _busy = false);
        _setError('الملف أكبر من أن يكون نسخة إصغاء صالحة؛ لم يُغيَّر أي شيء.');
      }
      return;
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        _setError(
          'تعذّرت قراءة الملف المختار؛ تأكد أنه ملف نسخة إصغاء نصي. لم يُغيَّر أي شيء.',
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (raw == null) {
      _setError(
        'لا توجد نسخة محفوظة داخل التطبيق بعد؛ أنشئ نسخة من الإعدادات واحفظها ملفًا، أو اختر ملفًا من جهازك.',
      );
      return;
    }
    await _verify(raw);
  }

  Future<String?> _defaultReadSaved() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/isghaa-backup.json');
    if (!await file.exists()) return null;
    if (await file.length() > LocalBackupService.maxBackupChars) {
      throw const _BackupFileTooLarge();
    }
    return file.readAsString();
  }

  // --- التأكيد والتنفيذ ------------------------------------------------------

  Future<bool> _confirm({
    required String title,
    required String body,
    required String confirmLabel,
    required String confirmKey,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: _lang.textDirection,
        child: AlertDialog(
          title: Text(title.tr(_lang)),
          content: SingleChildScrollView(child: Text(body)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('إلغاء'.tr(_lang)),
            ),
            FilledButton(
              key: ValueKey(confirmKey),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(confirmLabel.tr(_lang)),
            ),
          ],
        ),
      ),
    );
    return confirmed == true && mounted;
  }

  String _previewCounts(RestorePreview preview) => 'سيُستبدل {0} عنصرًا، ويُضاف {1}، ويُحذف من الجهاز {2} عنصرًا غائبًا من النسخة، ويبقى {3} بلا تغيير.'
      .trf(_lang, [
        _lang.digits(preview.replace.length),
        _lang.digits(preview.add.length),
        _lang.digits(preview.remove.length),
        _lang.digits(preview.unchanged.length),
      ]);

  Future<void> _restoreParsed() async {
    final parsed = _parsed;
    final preview = _preview;
    if (parsed == null || preview == null) return;
    final confirmed = await _confirm(
      title: 'تأكيد الاسترجاع',
      body:
          '${_previewCounts(preview)}\n\n'
          '${'قبل الاستبدال تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز، ويمكنك التراجع إليها بعد الاسترجاع من هذه الصفحة. الأسرار والمفاتيح غير المعروفة لا تُمس.'.tr(_lang)}',
      confirmLabel: 'استرجاع الآن',
      confirmKey: 'manual-restore-confirm',
    );
    if (!confirmed) return;
    setState(() => _busy = true);
    try {
      final result = await _service.applyWithSafety(
        parsed,
        manager: widget.manager,
      );
      if (!mounted) return;
      setState(() {
        _parsed = null;
        _preview = null;
        _pasteController.clear();
      });
      if (result.report.downloadsSkipped > 0) {
        _setResult(
          'تم الاسترجاع: استُعيد {0} عنصرًا وحُذف {1} عنصرًا غائبًا من النسخة، وتُخطيت بيانات تنزيلات وصفية لعدد {2} سورة. نسخة أمان من حالتك قبل الاسترجاع محفوظة على الجهاز للتراجع عند الحاجة.',
          [
            _lang.digits(result.report.restoredKeys.length),
            _lang.digits(result.report.removedKeys.length),
            _lang.digits(result.report.downloadsSkipped),
          ],
        );
      } else {
        _setResult(
          'تم الاسترجاع: استُعيد {0} عنصرًا وحُذف {1} عنصرًا غائبًا من النسخة. نسخة أمان من حالتك قبل الاسترجاع محفوظة على الجهاز للتراجع عند الحاجة.',
          [
            _lang.digits(result.report.restoredKeys.length),
            _lang.digits(result.report.removedKeys.length),
          ],
        );
      }
      widget.onRestored?.call();
      await _load();
    } on BackupException catch (e) {
      if (mounted) _setBackupError(e);
      await _load();
    } catch (_) {
      if (mounted) {
        _setError('تعذّر الاسترجاع؛ راجع نسخة الأمان أدناه للتراجع إن لزم.');
      }
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undo() async {
    final confirmed = await _confirm(
      title: 'التراجع عن آخر استرجاع؟',
      body: 'ستعود بياناتك إلى ما كانت عليه قبل آخر استرجاع. حالتك الحالية تُحفظ نسخة أمان جديدة أولًا، فيمكنك التراجع عن هذا التراجع أيضًا.'
          .tr(_lang),
      confirmLabel: 'تراجع الآن',
      confirmKey: 'manual-restore-undo-confirm',
    );
    if (!confirmed) return;
    setState(() => _busy = true);
    try {
      final result = await _service.undoLastRestore(manager: widget.manager);
      if (!mounted) return;
      _setResult('تم التراجع: عادت {0} عناصر إلى حالتها قبل آخر استرجاع.', [
        _lang.digits(result.report.restoredKeys.length),
      ]);
      widget.onRestored?.call();
      await _load();
    } on BackupException catch (e) {
      if (mounted) _setBackupError(e);
      await _load();
    } catch (_) {
      if (mounted) _setError('تعذّر التراجع؛ بياناتك الحالية لم تتغير.');
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreMigration() async {
    final preview = _migrationPreview;
    final info = _status?.migrationBackup;
    if (preview == null || info == null) return;
    final confirmed = await _confirm(
      title: 'استرجاع نسخة ما قبل الترقية؟',
      body:
          '${_previewCounts(preview)}\n\n'
          '${'هذه نسخة تلقائية من بياناتك قبل ترقية شكلها عند تحديث التطبيق. قبل الاستبدال تُحفظ نسخة أمان من حالتك الحالية، ورقم إصدار البيانات نفسه لا يتغير.'.tr(_lang)}'
          '${info.unknownCount > 0 ? '\n\n${'فيها {0} عناصر لا يعرفها هذا الإصدار من التطبيق؛ لن تُكتب وستبقى النسخة محفوظة كما هي.'.trf(_lang, [_lang.digits(info.unknownCount)])}' : ''}',
      confirmLabel: 'استرجاع الآن',
      confirmKey: 'manual-restore-migration-confirm',
    );
    if (!confirmed) return;
    setState(() => _busy = true);
    try {
      final result = await _service.restoreMigrationBackup(
        manager: widget.manager,
      );
      if (!mounted) return;
      _setResult(
        'تم استرجاع نسخة ما قبل الترقية: استُعيد {0} عنصرًا. نسخة أمان من حالتك قبل الاسترجاع محفوظة للتراجع عند الحاجة.',
        [_lang.digits(result.report.restoredKeys.length)],
      );
      widget.onRestored?.call();
      await _load();
    } on BackupException catch (e) {
      if (mounted) _setBackupError(e);
      await _load();
    } catch (_) {
      if (mounted) {
        _setError('تعذّر الاسترجاع؛ راجع نسخة الأمان أدناه للتراجع إن لزم.');
      }
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteSafety() async {
    final confirmed = await _confirm(
      title: 'حذف نسخة الأمان؟',
      body: 'ستُحذف نسخة الأمان المحفوظة على الجهاز نهائيًا، ولن يمكنك التراجع عن آخر استرجاع بعدها. بياناتك الحالية لا تتغير.'
          .tr(_lang),
      confirmLabel: 'حذف نسخة الأمان',
      confirmKey: 'manual-restore-delete-safety-confirm',
    );
    if (!confirmed) return;
    setState(() => _busy = true);
    try {
      final ok = await _service.deleteSafetyCopy();
      if (!mounted) return;
      if (ok) {
        _setResult('حُذفت نسخة الأمان من الجهاز.');
      } else {
        _setError('تعذّر حذف نسخة الأمان؛ ما تزال محفوظة على الجهاز.');
      }
      await _load();
    } catch (_) {
      // بلا إعادة تحميل: الحالة المعروضة (النسخة موجودة) ما
      // تزال صحيحة، وإعادة قراءة فاشلة كانت ستدهس هذا الخطأ.
      if (mounted) {
        _setError('تعذّر حذف نسخة الأمان؛ ما تزال محفوظة على الجهاز.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteMigration() async {
    final confirmed = await _confirm(
      title: 'حذف نسخة ما قبل الترقية؟',
      body: 'ستُحذف النسخة التلقائية المحفوظة قبل ترقية بياناتك نهائيًا، ولن يمكنك استرجاعها بعدها. بياناتك الحالية لا تتغير.'
          .tr(_lang),
      confirmLabel: 'حذف النسخة',
      confirmKey: 'manual-restore-delete-migration-confirm',
    );
    if (!confirmed) return;
    setState(() => _busy = true);
    try {
      final ok = await _service.deleteMigrationBackup();
      if (!mounted) return;
      if (ok) {
        _setResult('حُذفت نسخة ما قبل الترقية من الجهاز.');
      } else {
        _setError('تعذّر حذف نسخة ما قبل الترقية؛ ما تزال محفوظة على الجهاز.');
      }
      await _load();
    } catch (_) {
      if (mounted) {
        _setError('تعذّر حذف نسخة ما قبل الترقية؛ ما تزال محفوظة على الجهاز.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // --- البناء ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Directionality(
      textDirection: _lang.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('الاسترجاع اليدوي'.tr(_lang))),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(DsSpacing.lg),
                children: [
                  Text(
                    'استرجع نسختك الاحتياطية أو نسخة ما قبل ترقية البيانات بمعاينة كاملة قبل أي استبدال. قبل كل استرجاع تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز وحده، فلا يضيع تقدمك إن فشل شيء أو غيّرت رأيك.'
                        .tr(_lang),
                  ),
                  const SizedBox(height: DsSpacing.lg),
                  if (_backupError != null)
                    _banner(
                      scheme.errorContainer,
                      scheme.onErrorContainer,
                      Icons.error_outline,
                      _backupError!.messageForCode(_lang.code),
                      key: 'manual-restore-error',
                    ),
                  if (_error != null)
                    _banner(
                      scheme.errorContainer,
                      scheme.onErrorContainer,
                      Icons.error_outline,
                      _error!.template.trf(_lang, _error!.args),
                      key: 'manual-restore-error',
                    ),
                  if (_result != null)
                    _banner(
                      scheme.primaryContainer,
                      scheme.onPrimaryContainer,
                      Icons.check_circle_outline,
                      _result!.template.trf(_lang, _result!.args),
                      key: 'manual-restore-result',
                    ),
                  if (_status == null) ...[
                    OutlinedButton.icon(
                      key: const ValueKey('manual-restore-retry-load'),
                      icon: const Icon(Icons.refresh_outlined),
                      label: Text('إعادة المحاولة'.tr(_lang)),
                      onPressed: _busy
                          ? null
                          : () {
                              setState(() => _loading = true);
                              _load();
                            },
                    ),
                    const SizedBox(height: DsSpacing.lg),
                  ],
                  _sourceCard(scheme),
                  const SizedBox(height: DsSpacing.lg),
                  if (_parsed != null && _preview != null) ...[
                    _previewCard(scheme),
                    const SizedBox(height: DsSpacing.lg),
                  ],
                  _safetyCard(scheme),
                  const SizedBox(height: DsSpacing.lg),
                  _migrationCard(scheme),
                ],
              ),
      ),
    );
  }

  Widget _banner(
    Color background,
    Color foreground,
    IconData icon,
    String text, {
    required String key,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Semantics(
        liveRegion: true,
        child: Container(
          key: ValueKey(key),
          padding: const EdgeInsets.all(DsSpacing.md),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(DsRadius.sm),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: foreground),
              const SizedBox(width: DsSpacing.sm),
              Expanded(
                child: Text(text, style: TextStyle(color: foreground)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(ColorScheme scheme, String title, List<Widget> children) {
    return Card(
      color: scheme.surfaceContainerLowest,
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title.tr(_lang),
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: DsSpacing.md),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _sourceCard(ColorScheme scheme) {
    return _card(scheme, 'استرجاع من نسخة احتياطية', [
      Wrap(
        spacing: DsSpacing.sm,
        runSpacing: DsSpacing.sm,
        children: [
          FilledButton.icon(
            key: const ValueKey('manual-restore-pick-file'),
            icon: const Icon(Icons.folder_open_outlined),
            label: Text('اختر ملف نسخة'.tr(_lang)),
            onPressed: _busy ? null : _pickFile,
          ),
          OutlinedButton.icon(
            key: const ValueKey('manual-restore-saved-file'),
            icon: const Icon(Icons.save_outlined),
            label: Text('النسخة المحفوظة داخل التطبيق'.tr(_lang)),
            onPressed: _busy ? null : _useSavedFile,
          ),
        ],
      ),
      const SizedBox(height: DsSpacing.lg),
      TextField(
        key: const ValueKey('manual-restore-paste-field'),
        controller: _pasteController,
        textDirection: TextDirection.ltr,
        minLines: 3,
        maxLines: 6,
        decoration: InputDecoration(
          labelText: 'أو الصق محتوى النسخة هنا'.tr(_lang),
          hintText: '{"format": "isghaa-backup", ...}',
          border: const OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: DsSpacing.sm),
      Wrap(
        spacing: DsSpacing.sm,
        runSpacing: DsSpacing.sm,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('manual-restore-paste'),
            icon: const Icon(Icons.content_paste_outlined),
            label: Text('لصق من الحافظة'.tr(_lang)),
            onPressed: _busy
                ? null
                : () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    if (data?.text != null && mounted) {
                      setState(() => _pasteController.text = data!.text!);
                    }
                  },
          ),
          FilledButton.icon(
            key: const ValueKey('manual-restore-verify'),
            icon: const Icon(Icons.fact_check_outlined),
            label: Text('تحقق ومعاينة'.tr(_lang)),
            onPressed: _busy ? null : () => _verify(_pasteController.text),
          ),
        ],
      ),
      const SizedBox(height: DsSpacing.sm),
      Text(
        'التحقق لا يكتب أي شيء: ملف تالف أو كلمة مرور خاطئة أو نسخة من إصدار أحدث تُرفض كليًا وتبقى بياناتك كما هي.'
            .tr(_lang),
        style: TextStyle(color: scheme.onSurfaceVariant),
      ),
    ]);
  }

  Widget _diffGroup(
    ColorScheme scheme,
    IconData icon,
    String titleTemplate,
    List<LocalDataItem> items, {
    bool warning = false,
  }) {
    if (items.isEmpty) return const SizedBox.shrink();
    final color = warning ? scheme.error : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  titleTemplate.trf(_lang, [_lang.digits(items.length)]),
                  style: TextStyle(fontWeight: FontWeight.bold, color: color),
                ),
              ),
            ],
          ),
          const SizedBox(height: DsSpacing.xs),
          Text(
            items
                .map((item) => item.titleForCode(_lang.code))
                .join(_lang.listSeparator),
          ),
        ],
      ),
    );
  }

  Widget _previewCard(ColorScheme scheme) {
    final parsed = _parsed!;
    final preview = _preview!;
    final status = _status;
    return _card(scheme, 'معاينة قبل الاستبدال', [
      Container(
        key: const ValueKey('manual-restore-preview'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('نسخة بتاريخ {0}.'.trf(_lang, [_date(parsed.exportedAt)])),
            const SizedBox(height: DsSpacing.xs),
            Text(
              parsed.encrypted
                  ? 'نسخة مشفّرة بكلمة مرور، تحققنا من سلامتها وفككناها بنجاح.'
                        .tr(_lang)
                  : 'تحذير: هذه نسخة قديمة غير مشفّرة؛ أي شخص وصل إليه الملف كان يستطيع قراءته. بعد الاسترجاع أنشئ نسخة مشفّرة جديدة واحذف الملف القديم.'
                        .tr(_lang),
              style: parsed.encrypted ? null : TextStyle(color: scheme.error),
            ),
            if (preview.downloadsCount > 0) ...[
              const SizedBox(height: DsSpacing.xs),
              Text(
                preview.downloadsWillApply
                    ? 'فيها بيانات وصفية لتنزيلات {0} سورة (بلا ملفات صوت) ستُستعاد معها.'
                          .trf(_lang, [_lang.digits(preview.downloadsCount)])
                    : 'فيها بيانات وصفية لتنزيلات {0} سورة، لكن مدير التنزيلات غير مربوط بهذه الشاشة فستُتخطى وحدها.'
                          .trf(_lang, [_lang.digits(preview.downloadsCount)]),
              ),
            ],
            if (status?.schemaState == LocalSchemaState.newerThanApp) ...[
              const SizedBox(height: DsSpacing.sm),
              Text(
                'تنبيه: بيانات هذا الجهاز من إصدار أحدث من التطبيق. الاسترجاع سيستبدلها ببيانات النسخة، ونسخة الأمان قبل الاسترجاع تحفظ الحالية للتراجع.'
                    .tr(_lang),
                style: TextStyle(color: scheme.error),
              ),
            ],
            _diffGroup(
              scheme,
              Icons.swap_horiz_outlined,
              'سيُستبدل ({0})',
              preview.replace,
            ),
            _diffGroup(
              scheme,
              Icons.add_circle_outline,
              'سيُضاف ({0})',
              preview.add,
            ),
            _diffGroup(
              scheme,
              Icons.remove_circle_outline,
              'سيُحذف من الجهاز لأنه غائب من النسخة ({0})',
              preview.remove,
              warning: true,
            ),
            _diffGroup(
              scheme,
              Icons.check_circle_outline,
              'بلا تغيير ({0})',
              preview.unchanged,
            ),
            const SizedBox(height: DsSpacing.md),
            Text(
              'قبل الاستبدال تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز، ويمكنك التراجع إليها بعد الاسترجاع من هذه الصفحة.'
                  .tr(_lang),
            ),
            const SizedBox(height: DsSpacing.md),
            Wrap(
              spacing: DsSpacing.sm,
              runSpacing: DsSpacing.sm,
              children: [
                FilledButton.icon(
                  key: const ValueKey('manual-restore-apply'),
                  icon: const Icon(Icons.restore_outlined),
                  label: Text('استرجاع هذه النسخة'.tr(_lang)),
                  onPressed: _busy ? null : _restoreParsed,
                ),
                OutlinedButton(
                  key: const ValueKey('manual-restore-cancel-preview'),
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _parsed = null;
                          _preview = null;
                        }),
                  child: Text('إلغاء المعاينة'.tr(_lang)),
                ),
              ],
            ),
          ],
        ),
      ),
    ]);
  }

  String _safetyReasonLabel(SafetyReason reason) => switch (reason) {
    SafetyReason.manualRestore => 'حُفظت قبل استرجاع يدوي'.tr(_lang),
    SafetyReason.migrationRestore => 'حُفظت قبل استرجاع نسخة ما قبل الترقية'.tr(
      _lang,
    ),
    SafetyReason.undoRestore => 'حُفظت قبل تراجع يدوي'.tr(_lang),
  };

  Widget _safetyCard(ColorScheme scheme) {
    final status = _status;
    final safety = status?.safety;
    return _card(scheme, 'نسخة الأمان والتراجع', [
      if (status?.safetyCorrupt ?? false)
        Text(
          'توجد نسخة أمان على الجهاز لكنها تالفة ولا يمكن التراجع إليها. الاسترجاع التالي سيستبدلها بنسخة أمان جديدة سليمة قبل أي استبدال.'
              .tr(_lang),
          style: TextStyle(color: scheme.error),
        )
      else if (safety == null)
        Text(
          'لا توجد نسخة أمان بعد؛ تُحفظ تلقائيًا قبل أول استرجاع يدوي.'.tr(
            _lang,
          ),
        )
      else ...[
        Text(
          'نسخة أمان بتاريخ {0} فيها {1} عنصرًا. {2}.'.trf(_lang, [
            _date(safety.createdAt),
            _lang.digits(safety.entryCount),
            _safetyReasonLabel(safety.reason),
          ]),
        ),
        const SizedBox(height: DsSpacing.md),
        Wrap(
          spacing: DsSpacing.sm,
          runSpacing: DsSpacing.sm,
          children: [
            FilledButton.icon(
              key: const ValueKey('manual-restore-undo'),
              icon: const Icon(Icons.undo_outlined),
              label: Text(
                (safety.reason == SafetyReason.undoRestore
                        ? 'العودة إلى ما قبل التراجع'
                        : 'التراجع عن آخر استرجاع')
                    .tr(_lang),
              ),
              onPressed: _busy ? null : _undo,
            ),
            OutlinedButton.icon(
              key: const ValueKey('manual-restore-delete-safety'),
              icon: const Icon(Icons.delete_outline),
              label: Text('حذف نسخة الأمان'.tr(_lang)),
              onPressed: _busy ? null : _deleteSafety,
            ),
          ],
        ),
      ],
    ]);
  }

  String _schemaStateText(LocalDataStatus status) =>
      switch (status.schemaState) {
        LocalSchemaState.upToDate =>
          'بياناتك على أحدث شكل يدعمه هذا التطبيق (إصدار البيانات {0}).'.trf(
            _lang,
            [_lang.digits(status.supportedSchemaVersion)],
          ),
        LocalSchemaState.pendingUpgrade =>
          'بياناتك على شكل أقدم (إصدار البيانات {0} من {1}) وستُرقّى تلقائيًا عند فتح التطبيق التالي، مع نسخة احتياطية قبل الترقية.'
              .trf(_lang, [
                _lang.digits(status.deviceSchemaVersion ?? 0),
                _lang.digits(status.supportedSchemaVersion),
              ]),
        LocalSchemaState.freshInstall =>
          'لا بيانات محلية سابقة على هذا الجهاز بعد.'.tr(_lang),
        LocalSchemaState.newerThanApp =>
          'بيانات هذا الجهاز من إصدار أحدث من التطبيق (إصدار البيانات {0}، وهذا التطبيق يدعم {1}). حدّث التطبيق؛ لن نلمس بياناتك الأحدث.'
              .trf(_lang, [
                _lang.digits(status.deviceSchemaVersion ?? 0),
                _lang.digits(status.supportedSchemaVersion),
              ]),
        LocalSchemaState.corruptMarker =>
          'علامة إصدار البيانات على الجهاز تالفة؛ لن نلمس بياناتك حتى لا تضيع، واسترجاع نسخة ما قبل الترقية محظور.'
              .tr(_lang),
      };

  Widget _migrationCard(ColorScheme scheme) {
    final status = _status;
    if (status == null) return const SizedBox.shrink();
    final info = status.migrationBackup;
    final preview = _migrationPreview;
    final blocked =
        status.schemaState == LocalSchemaState.newerThanApp ||
        status.schemaState == LocalSchemaState.corruptMarker;
    return _card(scheme, 'ترقيات البيانات ونسخة ما قبل الترقية', [
      Text(_schemaStateText(status)),
      if (status.schemaState == LocalSchemaState.pendingUpgrade &&
          info != null) ...[
        const SizedBox(height: DsSpacing.xs),
        Text(
          'ملحوظة: استرجاع نسخة ما قبل الترقية الآن لا يوقف الترقية التلقائية عند فتح التطبيق التالي؛ ستُرقّى البيانات المسترجعة من جديد مع نسخة احتياطية قبلها.'
              .tr(_lang),
        ),
      ],
      const SizedBox(height: DsSpacing.md),
      if (status.migrationBackupCorrupt)
        Text(
          'توجد نسخة ما قبل ترقية على الجهاز لكنها تالفة ولا يمكن استرجاعها. بياناتك الحالية لا تتأثر بها.'
              .tr(_lang),
          style: TextStyle(color: scheme.error),
        )
      else if (info == null)
        Text(
          'لا توجد نسخة ما قبل ترقية محفوظة؛ تُحفظ تلقائيًا قبل ترقية شكل بياناتك عند تحديث التطبيق.'
              .tr(_lang),
        )
      else ...[
        Text(
          'نسخة ما قبل ترقية بتاريخ {0}، من إصدار بيانات {1} إلى {2}، فيها {3} عناصر معروفة لهذا التطبيق.'
              .trf(_lang, [
                _date(info.createdAt),
                _lang.digits(info.fromVersion),
                _lang.digits(info.toVersion),
                _lang.digits(info.knownItems.length),
              ]),
        ),
        if (info.unknownCount > 0) ...[
          const SizedBox(height: DsSpacing.xs),
          Text(
            'فيها {0} عناصر لا يعرفها هذا الإصدار من التطبيق؛ لن تُكتب عند الاسترجاع وستبقى النسخة محفوظة كما هي.'
                .trf(_lang, [_lang.digits(info.unknownCount)]),
          ),
        ],
        if (preview != null) ...[
          _diffGroup(
            scheme,
            Icons.swap_horiz_outlined,
            'سيُستبدل ({0})',
            preview.replace,
          ),
          _diffGroup(
            scheme,
            Icons.add_circle_outline,
            'سيُضاف ({0})',
            preview.add,
          ),
          _diffGroup(
            scheme,
            Icons.remove_circle_outline,
            'سيُحذف من الجهاز لأنه غائب من النسخة ({0})',
            preview.remove,
            warning: true,
          ),
          _diffGroup(
            scheme,
            Icons.check_circle_outline,
            'بلا تغيير ({0})',
            preview.unchanged,
          ),
        ],
        const SizedBox(height: DsSpacing.md),
        Wrap(
          spacing: DsSpacing.sm,
          runSpacing: DsSpacing.sm,
          children: [
            FilledButton.icon(
              key: const ValueKey('manual-restore-migration-apply'),
              icon: const Icon(Icons.history_outlined),
              label: Text('استرجاع نسخة ما قبل الترقية'.tr(_lang)),
              onPressed: _busy || blocked ? null : _restoreMigration,
            ),
            OutlinedButton.icon(
              key: const ValueKey('manual-restore-delete-migration'),
              icon: const Icon(Icons.delete_outline),
              label: Text('حذف نسخة ما قبل الترقية'.tr(_lang)),
              onPressed: _busy ? null : _deleteMigration,
            ),
          ],
        ),
      ],
    ]);
  }
}

class _BackupFileTooLarge implements Exception {
  const _BackupFileTooLarge();
}
