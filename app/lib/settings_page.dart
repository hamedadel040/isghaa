/// صفحة «الإعدادات» الكاملة لتطبيق «إصغاء» عربيًا RTL.
///
/// الأقسام: خط المصحف مع معاينة حية، المواقيت (طريقة حساب/مذهب/موقع)
/// والإشعارات (بطاقة `notifications.dart` القائمة بلا تكرار)،
/// التنزيلات والكاش، النسخ الاحتياطي والاستعادة، الخصوصية وحذف كل
/// البيانات المحلية بتأكيد مزدوج.
///
/// الربط (يتركه المنسّق في main.dart):
/// ```dart
/// SettingsPage(
///   controller: settingsController,          // واحد يعيش مع التطبيق
///   manager: reciterDownloadManager,         // مدير التطبيق نفسه
///   notificationPort: notificationsPort,     // للأذونات وإلغاء الجدولة
///   onSettingsChanged: (_) => reschedule(),  // طريقة/مذهب/سقف تغيّرت
///   onNotificationSettingsChanged: (s) => scheduler.applySettings(...),
///   onLocationChanged: (_) => reschedule(),
///   onRestored: () => reloadAllState(),
///   onDataWiped: () => reloadAllState(),
/// )
/// ```
/// بلا تمرير: تُنشأ مخازن SharedPreferences الافتراضية وتحفظ الصفحة
/// بنفسها، لكن إعادة جدولة الإشعارات وإعادة تحميل حالة الذاكرة بعد
/// استعادة/حذف تبقى مسؤولية المنسّق عبر الـcallbacks أعلاه. بلا
/// [manager] يعرض قسم الكاش السقف المحفوظ فقط ويصرّح أن التنزيلات
/// غير مربوطة بعد، بدل عرض أرقام وهمية من مدير ثانٍ فارغ.
library;

import 'dart:io';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accessibility.dart' show ensureContrastOnAll;
import 'app_update.dart';
import 'account_auth.dart';
import 'audio_library.dart';
import 'backup_restore.dart';
import 'backup_restore_page.dart';
import 'device_identity.dart';
import 'focus_mode.dart' show FocusReadingSettings;
import 'i18n.dart';
import 'language_switcher.dart';
import 'legal.dart';
import 'local_store.dart' show LocalStateController;
import 'location.dart';
import 'notifications.dart';
import 'prayer_times.dart';
import 'reciters.dart';
import 'settings.dart';
import 'design_system.dart';

/// ألوان بسيطة للصفحة، تُبنى من Palette التطبيق عند الربط، وإن لم
/// تُمرَّر أُخذت من ثيم Material الحالي (نفس أسلوب بقية الصفحات).
class SettingsPalette {
  const SettingsPalette({
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
  });

  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;

  factory SettingsPalette.fromTheme(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SettingsPalette(
      surface: scheme.surface,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }
}

/// آيات المعاينة: الفاتحة ٢-٤ بنص تنزيل المحلي نفسه
/// (`assets/quran/quran.json`، CC BY 3.0).
const List<String> kSettingsPreviewAyahs = [
  'ٱلْحَمْدُ لِلَّهِ رَبِّ ٱلْعَٰلَمِينَ',
  'ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
  'مَٰلِكِ يَوْمِ ٱلدِّينِ',
];

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    this.controller,
    this.manager,
    this.notificationSettings,
    this.onNotificationSettingsChanged,
    this.notificationPort,
    this.notificationStore,
    this.locationStore,
    this.onLocationChanged,
    this.palette,
    this.onSettingsChanged,
    this.onRestored,
    this.onDataWiped,
    this.backupService,
    this.prefsProvider,
    this.saveBackupFile,
    this.wipeDocumentsDirectory,
    this.wipeTemporaryDirectory,
    this.deviceTokenStore,
    this.accountSessionStore,
    this.themeModeName,
    this.onThemeModeNameChanged,
  });

  /// حامل الإعدادات؛ إن لم يُمرَّر أنشأت الصفحة واحدًا بمخزن الجهاز.
  final SettingsController? controller;

  /// مدير تنزيلات التطبيق نفسه لقسم الكاش والحذف/النسخ.
  final ReciterDownloadManager? manager;

  /// إعدادات إشعارات مضبوطة من الخارج (وضع متحكَّم فيه)؛ بلا تمرير
  /// تحمّلها الصفحة من [notificationStore] وتحفظ كل تغيير فيه.
  final NotificationSettings? notificationSettings;
  final ValueChanged<NotificationSettings>? onNotificationSettingsChanged;

  /// منفذ الإشعارات لطلب الأذونات عند التفعيل وإلغاء الجدولة عند
  /// الحذف الشامل.
  final NotificationPort? notificationPort;
  final NotificationSettingsStore? notificationStore;

  final LocationChoiceStore? locationStore;
  final ValueChanged<LocationChoice>? onLocationChanged;

  final SettingsPalette? palette;

  /// يُستدعى بعد حفظ أي تغيير في [AppSettings] (خط/سقف/طريقة/مذهب).
  final ValueChanged<AppSettings>? onSettingsChanged;

  /// بعد استعادة ناجحة: على المنسّق إعادة تحميل حالة الذاكرة
  /// وإعادة جدولة الإشعارات.
  final VoidCallback? onRestored;

  /// بعد حذف شامل: على المنسّق إعادة تحميل حالة الذاكرة حتى لا
  /// تعود بيانات محذوفة من نسخ في الذاكرة.
  final VoidCallback? onDataWiped;

  final LocalBackupService? backupService;
  final Future<SharedPreferences> Function()? prefsProvider;

  /// كتابة ملف النسخة؛ الافتراضي `isghaa-backup.json` في مستندات
  /// التطبيق ويعيد مساره. قابل للحقن للاختبارات.
  final Future<String> Function(String json)? saveBackupFile;

  /// مجلد المستندات للحذف الشامل؛ قابل للحقن للاختبارات.
  final Future<Directory> Function()? wipeDocumentsDirectory;

  /// مجلد الذاكرة المؤقتة للحذف الشامل (نسخة تقرير PDF المؤقتة
  /// لمشاركة النظام)؛ قابل للحقن للاختبارات.
  final Future<Directory> Function()? wipeTemporaryDirectory;

  /// مخزن هوية الجهاز (رمز التحليل) لجرد الخصوصية والحذف
  /// الشامل؛ الافتراضي مخزن المنصة الآمن نفسه الذي يستعمله عميل
  /// التحليل، فلا يبقى التوكن حيًا بعد «حذف كل البيانات».
  final DeviceTokenStore? deviceTokenStore;

  /// مخزن جلسة الحساب الاختياري لجرد الخصوصية والحذف الشامل؛
  /// الافتراضي مخزن المنصة الآمن نفسه الذي يستعمله قسم الحساب،
  /// فلا تبقى الجلسة حية بعد «حذف كل البيانات».
  final AccountSessionStore? accountSessionStore;

  /// اسم الثيم الحالي (dawn/night/paper/contrast/contrastDark) و
  /// callback تغييره من المنسّق في main.dart، الذي يحفظ الاختيار
  /// ويعيد بناء التطبيق به. غيابهما يخفي قسم الثيم (اختبارات/معاينة).
  final String? themeModeName;
  final ValueChanged<String>? onThemeModeNameChanged;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final SettingsController _controller;
  late final bool _ownsController;
  late final LocalBackupService _backup;
  late final NotificationPort _notifPort;
  final _importController = TextEditingController();

  bool _loaded = false;
  bool _loadFailed = false;
  bool _busy = false;
  bool _draggingFont = false;

  MushafTextSettings _draftText = MushafTextSettings();
  FocusReadingSettings _draftFocus = FocusReadingSettings();
  NotificationSettings? _notifSettings;

  /// حالة إذن إشعارات النظام لتنبيه الرفض في بطاقة الإشعارات.
  bool? _notifPermission;
  LocalDataInventory? _inventory;

  /// هل توجد هوية جهاز محفوظة؟ null = تعذّر الفحص (لا ندّعي غيابها).
  bool? _deviceIdentityPresent;

  /// هل توجد جلسة حساب اختياري محفوظة؟ null = تعذّر الفحص.
  bool? _accountSessionPresent;
  String? _importError;

  bool get _notifControlled => widget.notificationSettings != null;

  AppStrings get _s => context.strings;
  AppLanguage get _lang => context.language;

  NotificationSettings get _effectiveNotif =>
      widget.notificationSettings ?? _notifSettings ?? NotificationSettings();

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? SettingsController();
    _backup =
        widget.backupService ??
        LocalBackupService(prefsProvider: widget.prefsProvider);
    // منفذ حقيقي افتراضيًا حتى يعمل طلب الإذن وإلغاء الجدولة عند
    // الحذف دون ربط إضافي؛ المنسّق يمرّر منفذه إن وُجد.
    _notifPort = widget.notificationPort ?? FlutterLocalNotificationsPort();
    _controller.addListener(_onControllerChanged);
    widget.manager?.addListener(_onManagerChanged);
    _load();
  }

  @override
  void didUpdateWidget(SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      oldWidget.manager?.removeListener(_onManagerChanged);
      widget.manager?.addListener(_onManagerChanged);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    widget.manager?.removeListener(_onManagerChanged);
    if (_ownsController) _controller.dispose();
    _importController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {
      if (!_draggingFont) {
        _draftText = _controller.settings.mushafText;
        _draftFocus = _controller.settings.focusReading;
      }
    });
  }

  void _onManagerChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      await _controller.load();
      if (!_notifControlled) {
        _notifSettings =
            await (widget.notificationStore ??
                    SharedPrefsNotificationSettingsStore())
                .load();
      }
      await _refreshInventory();
      await _refreshNotifPermission();
      if (!mounted) return;
      setState(() {
        _draftText = _controller.settings.mushafText;
        _draftFocus = _controller.settings.focusReading;
        _loaded = true;
        _loadFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _loadFailed = true;
      });
    }
  }

  DeviceTokenStore get _deviceTokenStore =>
      widget.deviceTokenStore ?? const SecureDeviceTokenStore();

  AccountSessionStore get _accountSessionStore =>
      widget.accountSessionStore ?? const SecureAccountSessionStore();

  Future<void> _refreshInventory() async {
    final prefs =
        await (widget.prefsProvider ?? SharedPreferences.getInstance)();
    if (mounted) setState(() => _inventory = inventoryLocalData(prefs));
    // فحص هوية الجهاز لا يحجب تحميل الصفحة: مخزن آمن بطيء/عالق
    // لا يجب أن يعلّق الإعدادات كلها؛ النتيجة تصل متى وصلت.
    _deviceTokenStore.load().then(
      (identity) {
        if (mounted) {
          setState(() => _deviceIdentityPresent = identity != null);
        }
      },
      onError: (_) {
        // تعذّر الفحص: لا ندّعي الحضور ولا الغياب.
        if (mounted) setState(() => _deviceIdentityPresent = null);
      },
    );
    // جلسة الحساب الاختياري بالمثل: فحص لا يحجب الصفحة، ولا
    // يُعرض منها إلا وجودها (لا بريد ولا توكنات في الجرد).
    _accountSessionStore.load().then(
      (session) {
        if (mounted) {
          setState(() => _accountSessionPresent = session != null);
        }
      },
      onError: (_) {
        if (mounted) setState(() => _accountSessionPresent = null);
      },
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveSettings(AppSettings settings) async {
    try {
      await _controller.update(settings);
    } catch (_) {
      // فشل الحفظ: المتحكم تراجع في الذاكرة، والمستخدم يُعلَم
      // صراحة بدل خطأ غير معالَج وتغيير يبدو محفوظًا ثم يختفي.
      _snack('تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(_lang));
      return;
    }
    widget.onSettingsChanged?.call(settings);
    await _refreshInventory();
  }

  // --- خط المصحف -------------------------------------------------------

  Widget _fontSection(SettingsPalette p) {
    final draft = _draftText;
    Widget sliderRow({
      required String label,
      required String valueLabel,
      required double value,
      required double min,
      required double max,
      required int divisions,
      required ValueChanged<double> onChanged,
      required Key key,
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // العنوان يلفّ عند خط كبير/عرض ضيق بدل دفع القيمة
              // خارج البطاقة (فيض أثبتته مصفوفة الإجهاد).
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(color: p.text, fontSize: 15),
                ),
              ),
              const SizedBox(width: DsSpacing.md),
              Text(valueLabel, style: TextStyle(color: p.muted, fontSize: 13)),
            ],
          ),
          // اسم السلايدر لقارئ الشاشة هو عنوانه الظاهر نفسه؛
          // label وحده قيمة (مثل حجم خط) بلا معنى منفردًا.
          Semantics(
            label: label,
            child: Slider(
              key: key,
              value: value,
              min: min,
              max: max,
              divisions: divisions,
              label: valueLabel,
              onChanged: (v) {
                _draggingFont = true;
                onChanged(v);
              },
              onChangeEnd: (_) async {
                _draggingFont = false;
                await _saveSettings(
                  _controller.settings.copyWith(
                    mushafText: _draftText,
                    focusReading: _draftFocus,
                  ),
                );
              },
            ),
          ),
        ],
      );
    }

    return _section(
      p,
      title: _s.settingsFontTitle,
      subtitle: _s.settingsFontSubtitle,
      children: [
        sliderRow(
          key: const ValueKey('settings-font-size'),
          label: _s.settingsFontSize,
          valueLabel: draft.fontSize.round().toString(),
          value: draft.fontSize,
          min: MushafTextSettings.minFontSize,
          max: MushafTextSettings.maxFontSize,
          divisions: 26,
          onChanged: (v) =>
              setState(() => _draftText = draft.copyWith(fontSize: v)),
        ),
        sliderRow(
          key: const ValueKey('settings-line-height'),
          label: _s.settingsLineHeight,
          valueLabel: draft.lineHeight.toStringAsFixed(2),
          value: draft.lineHeight,
          min: MushafTextSettings.minLineHeight,
          max: MushafTextSettings.maxLineHeight,
          divisions: 24,
          onChanged: (v) =>
              setState(() => _draftText = draft.copyWith(lineHeight: v)),
        ),
        sliderRow(
          key: const ValueKey('settings-ayah-spacing'),
          label: _s.settingsAyahSpacing,
          valueLabel: draft.ayahSpacing.round().toString(),
          value: draft.ayahSpacing,
          min: MushafTextSettings.minAyahSpacing,
          max: MushafTextSettings.maxAyahSpacing,
          divisions: 32,
          onChanged: (v) =>
              setState(() => _draftText = draft.copyWith(ayahSpacing: v)),
        ),
        const Divider(),
        Text(
          'خط وضع التركيز'.tr(context.language),
          style: TextStyle(color: p.text, fontSize: 15),
        ),
        sliderRow(
          key: const ValueKey('settings-focus-font-size'),
          label: _s.settingsFontSize,
          valueLabel: _draftFocus.fontSize.round().toString(),
          value: _draftFocus.fontSize,
          min: FocusReadingSettings.minFontSize,
          max: FocusReadingSettings.maxFontSize,
          divisions: 32,
          onChanged: (v) =>
              setState(() => _draftFocus = _draftFocus.copyWith(fontSize: v)),
        ),
        const SizedBox(height: DsSpacing.sm),
        Container(
          padding: const EdgeInsets.all(DsSpacing.lg),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(DsRadius.md),
            border: Border.all(color: p.muted.withValues(alpha: 0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _s.settingsPreviewLabel,
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
              const SizedBox(height: DsSpacing.sm),
              for (var i = 0; i < kSettingsPreviewAyahs.length; i++) ...[
                if (i > 0) SizedBox(height: draft.ayahSpacing),
                Directionality(
                  textDirection: TextDirection.rtl,
                  child: Text(
                    '${kSettingsPreviewAyahs[i]}  ۝${i + 2}',
                    key: i == 0
                        ? const ValueKey('settings-mushaf-preview')
                        : null,
                    style: draft.ayahTextStyle(color: p.text),
                  ),
                ),
              ],
            ],
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('settings-font-reset'),
            icon: const Icon(Icons.restart_alt),
            label: Text(_s.settingsResetDefaults),
            onPressed: _busy
                ? null
                : () async {
                    final defaults = MushafTextSettings();
                    final focusDefaults = FocusReadingSettings();
                    setState(() {
                      _draftText = defaults;
                      _draftFocus = focusDefaults;
                    });
                    await _saveSettings(
                      _controller.settings.copyWith(
                        mushafText: defaults,
                        focusReading: focusDefaults,
                      ),
                    );
                  },
          ),
        ),
      ],
    );
  }

  // --- المواقيت والإشعارات ---------------------------------------------

  Future<void> _refreshNotifPermission() async {
    try {
      final granted = await _notifPort.checkPermissions();
      if (mounted) setState(() => _notifPermission = granted);
    } catch (_) {
      // تعذّر الفحص: لا تنبيه رفض بلا يقين.
    }
  }

  Future<void> _onNotifChanged(NotificationSettings settings) async {
    if (!_notifControlled) {
      final previous = _notifSettings;
      setState(() => _notifSettings = settings);
      try {
        await (widget.notificationStore ??
                SharedPrefsNotificationSettingsStore())
            .save(settings);
      } catch (_) {
        // فشل الحفظ: عودة للسابق وإعلان، لا واجهة تدّعي إعدادًا
        // ليس على القرص ولا منسّق يُبلَّغ بتغيير لم يُحفظ.
        if (mounted) setState(() => _notifSettings = previous);
        _snack('تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(_lang));
        return;
      }
      await _refreshInventory();
    }
    if (settings.anyEnabled) {
      try {
        await _notifPort.requestPermissions(exactAlarm: true);
      } catch (_) {
        // رفض/تعذّر الإذن لا يلغي حفظ الإعداد؛ الجدولة نفسها بيد المنسّق.
      }
      await _refreshNotifPermission();
    }
    widget.onNotificationSettingsChanged?.call(settings);
  }

  Widget _prayerSection(SettingsPalette p) {
    final settings = _controller.settings;
    return _section(
      p,
      title: _s.settingsPrayerTitle,
      subtitle: _s.settingsPrayerSubtitle,
      children: [
        Text(
          _s.settingsCalcMethod,
          style: TextStyle(color: p.text, fontSize: 15),
        ),
        const SizedBox(height: DsSpacing.sm),
        Wrap(
          spacing: DsSpacing.sm,
          runSpacing: DsSpacing.sm,
          children: [
            for (final method in CalculationMethod.values)
              ChoiceChip(
                key: ValueKey('settings-method-${method.name}'),
                label: Text(method.nameForLanguage(_lang)),
                selected: settings.calculationMethod == method,
                onSelected: _busy
                    ? null
                    : (_) => _saveSettings(
                        settings.copyWith(calculationMethod: method),
                      ),
              ),
          ],
        ),
        const SizedBox(height: DsSpacing.lg),
        Text(
          _s.settingsAsrMadhab,
          style: TextStyle(color: p.text, fontSize: 15),
        ),
        const SizedBox(height: DsSpacing.sm),
        Wrap(
          spacing: DsSpacing.sm,
          children: [
            for (final madhab in AsrMadhab.values)
              ChoiceChip(
                key: ValueKey('settings-madhab-${madhab.name}'),
                label: Text(madhab.nameForLanguage(_lang)),
                selected: settings.asrMadhab == madhab,
                onSelected: _busy
                    ? null
                    : (_) =>
                          _saveSettings(settings.copyWith(asrMadhab: madhab)),
              ),
          ],
        ),
        const SizedBox(height: DsSpacing.sm),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(_s.worshipLocation),
          subtitle: Text(_s.settingsLocationSubtitle),
          children: [
            LocationPickerCard(
              store:
                  widget.locationStore ??
                  const SharedPrefsLocationChoiceStore(),
              palette: LocationPalette(
                surface: p.surface,
                primary: p.primary,
                accent: p.accent,
                text: p.text,
                muted: p.muted,
              ),
              onChanged: (choice) async {
                await _refreshInventory();
                widget.onLocationChanged?.call(choice);
              },
            ),
          ],
        ),
        const SizedBox(height: DsSpacing.sm),
        NotificationSettingsCard(
          settings: _effectiveNotif,
          permissionGranted: _notifPermission,
          onRequestPermission: () async {
            try {
              // زر صريح: force حتى بعد رفض سابق في الجلسة.
              await _notifPort.requestPermissions(
                exactAlarm: true,
                force: true,
              );
            } catch (_) {
              // الرفض يبقى ظاهرًا في التنبيه؛ لا خطأ يصعد.
            }
            await _refreshNotifPermission();
            widget.onNotificationSettingsChanged?.call(_effectiveNotif);
          },
          onChanged: _onNotifChanged,
        ),
      ],
    );
  }

  // --- التنزيلات والكاش -------------------------------------------------

  Future<void> _changeCap(int capBytes) async {
    await _saveSettings(_controller.settings.copyWith(cacheCapBytes: capBytes));
    // إن فشل حفظ السقف تراجع المتحكم؛ فرض سقف غير محفوظ على
    // الكاش حذفٌ بلا قرار محفوظ يقابله.
    if (_controller.settings.cacheCapBytes != capBytes) return;
    final manager = widget.manager;
    if (manager != null) {
      final CacheClearResult result;
      try {
        result = await enforceCacheCapBytes(manager, capBytes);
      } catch (_) {
        _snack(_s.settingsCacheClearError);
        return;
      }
      if (result.deletedSurahs > 0) {
        _snack(
          _s.fmt(_s.settingsCacheCapAppliedTemplate, {
            'count': result.deletedSurahs,
            'size': formatBytes(result.freedBytes),
          }),
        );
      }
    }
  }

  Future<void> _clearCache(CacheUsage usage) async {
    final manager = widget.manager;
    if (manager == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_s.settingsCacheClearTitle),
        content: Text(
          _s.fmt(_s.settingsCacheClearBodyTemplate, {
            'clearable': formatBytes(usage.clearableBytes),
            'count': usage.clearableSurahs,
            'pinned': formatBytes(usage.pinnedBytes),
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(_s.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('settings-clear-cache-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(_s.settingsCacheClearConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = await clearUnpinnedCache(manager);
      _snack(
        _s.fmt(_s.settingsCacheClearedTemplate, {
          'size': formatBytes(result.freedBytes),
          'count': result.deletedSurahs,
          'skipped': result.skippedDownloading > 0
              ? _s.fmt(_s.settingsCacheClearSkippedSuffixTemplate, {
                  'count': result.skippedDownloading,
                })
              : '',
        }),
      );
    } catch (_) {
      _snack(_s.settingsCacheClearError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _cacheSection(SettingsPalette p) {
    final settings = _controller.settings;
    final manager = widget.manager;
    final usage = manager == null
        ? null
        : cacheUsageOf(manager, capBytes: settings.cacheCapBytes);
    return _section(
      p,
      title: _s.settingsCacheTitle,
      subtitle: _s.settingsCacheSubtitle,
      children: [
        if (usage == null)
          Text(
            _s.settingsCacheNotWired,
            style: TextStyle(color: p.muted, fontSize: 14, height: 1.6),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  _s.fmt(_s.settingsCacheUsedTemplate, {
                    'size': formatBytes(usage.totalBytes),
                  }),
                  key: const ValueKey('settings-cache-used'),
                  style: TextStyle(
                    color: p.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: DsSpacing.md),
              Text(
                _s.fmt(_s.settingsCacheCapTemplate, {
                  'size': formatBytes(usage.capBytes),
                }),
                style: TextStyle(color: p.muted, fontSize: 14),
              ),
            ],
          ),
          const SizedBox(height: DsSpacing.sm),
          LinearProgressIndicator(
            value: usage.fractionOfCap,
            minHeight: 8,
            borderRadius: BorderRadius.circular(DsRadius.pill),
          ),
          const SizedBox(height: 10),
          Text(
            [
              _s.fmt(_s.settingsCachePinnedTemplate, {
                'size': formatBytes(usage.pinnedBytes),
                'count': usage.pinnedSurahs,
              }),
              _s.fmt(_s.settingsCacheUnpinnedTemplate, {
                'size': formatBytes(usage.unpinnedBytes),
                'count': usage.unpinnedSurahs,
                'clearable': formatBytes(usage.clearableBytes),
              }),
              if (usage.downloadingSurahs > 0)
                _s.fmt(_s.settingsCacheDownloadingTemplate, {
                  'count': usage.downloadingSurahs,
                }),
              if (usage.overCap) _s.settingsCacheOverCap,
              if (!manager!.downloadsEnabled) _s.settingsCacheDownloadsDisabled,
            ].join('\n'),
            style: TextStyle(color: p.muted, fontSize: 14, height: 1.7),
          ),
          const SizedBox(height: DsSpacing.sm),
          for (final profile in manager.profiles)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(profile.name),
              subtitle: Text(
                _s.fmt(_s.settingsDownloadedSurahsTemplate, {
                  'count': manager.downloadedSurahCount(profile.id),
                  'size': formatBytes(manager.storedBytes(profile.id)),
                }),
              ),
            ),
        ],
        const SizedBox(height: DsSpacing.md),
        Text(
          _s.settingsCacheCapLabel,
          style: TextStyle(color: p.text, fontSize: 15),
        ),
        const SizedBox(height: DsSpacing.sm),
        Wrap(
          spacing: DsSpacing.sm,
          runSpacing: DsSpacing.sm,
          children: [
            for (final cap in AppSettings.cacheCapOptions)
              ChoiceChip(
                key: ValueKey('settings-cap-$cap'),
                label: Text(formatBytes(cap)),
                selected: settings.cacheCapBytes == cap,
                onSelected: _busy ? null : (_) => _changeCap(cap),
              ),
          ],
        ),
        if (usage != null) ...[
          const SizedBox(height: DsSpacing.md),
          OutlinedButton.icon(
            key: const ValueKey('settings-clear-cache'),
            icon: const Icon(Icons.cleaning_services_outlined),
            label: Text(_s.settingsCacheClearUnpinned),
            onPressed: _busy || usage.clearableBytes == 0
                ? null
                : () => _clearCache(usage),
          ),
        ],
      ],
    );
  }

  // --- النسخ الاحتياطي ---------------------------------------------------

  Future<String> _defaultSaveBackupFile(String json) async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/isghaa-backup.json');
    await file.writeAsString(json);
    return file.path;
  }

  Future<void> _exportBackup() async {
    // التصدير مشفّر دائمًا: كلمة مرور + تأكيد قبل أي إنشاء.
    final password = await showDialog<String>(
      context: context,
      builder: (_) => const BackupPasswordDialog(confirm: true),
    );
    if (password == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final json = await _backup.exportJson(
        password: password,
        manager: widget.manager,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(_s.settingsBackupYourCopy),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_s.settingsBackupWarning),
                  const SizedBox(height: DsSpacing.md),
                  SelectableText(
                    json,
                    key: const ValueKey('settings-backup-json'),
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(_s.commonClose),
            ),
            TextButton.icon(
              key: const ValueKey('settings-backup-copy'),
              icon: const Icon(Icons.copy_outlined),
              label: Text(_s.commonCopy),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: json));
                _snack(_s.settingsBackupCopied);
              },
            ),
            FilledButton.icon(
              key: const ValueKey('settings-backup-save-file'),
              icon: const Icon(Icons.save_outlined),
              label: Text(_s.settingsBackupSaveFile),
              onPressed: () async {
                try {
                  final path =
                      await (widget.saveBackupFile ?? _defaultSaveBackupFile)(
                        json,
                      );
                  _snack(
                    _s.fmt(_s.settingsBackupSavedTemplate, {'path': path}),
                  );
                } catch (_) {
                  _snack(_s.settingsBackupSaveError);
                }
              },
            ),
          ],
        ),
      );
    } catch (_) {
      _snack(_s.settingsBackupCreateError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importBackup() async {
    // النسخة المشفّرة تطلب كلمة مرورها؛ القديمة الصريحة تمر بمسار
    // الترحيل ويظهر تحذيرها في ملخص التأكيد قبل أي استبدال.
    String? password;
    if (LocalBackupService.isEncryptedBackup(_importController.text)) {
      password = await showDialog<String>(
        context: context,
        builder: (_) => const BackupPasswordDialog(confirm: false),
      );
      if (password == null || !mounted) return;
    }
    final ParsedBackup parsed;
    setState(() => _busy = true);
    try {
      parsed = await _backup.parseAsync(
        _importController.text,
        password: password,
      );
    } on BackupException catch (e) {
      // كلمة خاطئة/ملف تالف: لم يُكتب أي شيء، والخطأ يظهر هنا.
      if (mounted) {
        setState(() {
          _busy = false;
          _importError = e.messageForCode(_lang.code);
        });
      }
      return;
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _importError = _s.settingsBackupRestoreError;
        });
      }
      return;
    }
    if (!mounted) return;
    // معاينة فروق قبل الاستبدال: ما سيُستبدل ويُضاف ويُحذف من
    // الجهاز لأنه غائب من النسخة، لا ملخص النسخة وحدها.
    final restoreService = BackupRestoreService(
      backupService: _backup,
      prefsProvider: widget.prefsProvider,
    );
    final RestorePreview preview;
    try {
      preview = await restoreService.preview(parsed, manager: widget.manager);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _importError = _s.settingsBackupRestoreError;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    setState(() => _importError = null);
    String titles(List<LocalDataItem> items) => items
        .map((item) => item.titleForCode(_lang.code))
        .join(_lang.listSeparator);
    final diffLines = [
      if (preview.replace.isNotEmpty)
        '${'سيُستبدل'.tr(_lang)}: ${titles(preview.replace)}',
      if (preview.add.isNotEmpty)
        '${'سيُضاف'.tr(_lang)}: ${titles(preview.add)}',
      if (preview.remove.isNotEmpty)
        '${'سيُحذف من الجهاز لأنه غائب من النسخة'.tr(_lang)}: '
            '${titles(preview.remove)}',
    ];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_s.settingsBackupRestoreTitle),
        content: SingleChildScrollView(
          child: Text(
            [
              parsed.summaryForCode(_lang.code),
              ...diffLines,
              'قبل الاستبدال تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز، ويمكنك التراجع إليها من صفحة الاسترجاع اليدوي.'
                  .tr(_lang),
            ].join('\n\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(_s.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('settings-restore-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(_s.settingsBackupRestore),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      // استرجاع آمن: نسخة أمان قبل، تحقق بعد، تراجع تلقائي عند
      // الفشل — لا استبدال مباشر بلا شبكة أمان.
      final report = (await restoreService.applyWithSafety(
        parsed,
        manager: widget.manager,
      )).report;
      await _controller.reload();
      await _reloadLiveProgress();
      if (!_notifControlled) {
        _notifSettings =
            await (widget.notificationStore ??
                    SharedPrefsNotificationSettingsStore())
                .load();
      }
      await _refreshInventory();
      _importController.clear();
      widget.onRestored?.call();
      _snack(
        _s.fmt(_s.settingsBackupRestoredTemplate, {
          'count': report.restoredKeys.length,
          'skipped': report.downloadsSkipped > 0
              ? _s.settingsBackupRestoreSkippedSuffix
              : '',
        }),
      );
    } on BackupException catch (e) {
      // فشل مع تراجع كامل/نسخة أمان متعذرة: الرسالة الصادقة
      // نفسها، لا خطأ عام يخفي أن بياناتك عادت كما كانت.
      _snack(e.messageForCode(_lang.code));
      await _refreshInventory();
    } catch (_) {
      _snack(_s.settingsBackupRestoreError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _backupSection(SettingsPalette p) {
    return _section(
      p,
      title: _s.settingsBackupTitle,
      subtitle: _s.settingsBackupSubtitle,
      children: [
        FilledButton.icon(
          key: const ValueKey('settings-export-backup'),
          icon: const Icon(Icons.backup_outlined),
          label: Text(_s.settingsBackupCreate),
          onPressed: _busy ? null : _exportBackup,
        ),
        const SizedBox(height: DsSpacing.sm),
        OutlinedButton.icon(
          key: const ValueKey('settings-open-manual-restore'),
          icon: const Icon(Icons.history_outlined),
          label: Text('الاسترجاع اليدوي ونسخ الأمان والترقيات'.tr(_lang)),
          onPressed: _busy
              ? null
              : () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => BackupRestorePage(
                        backupService: _backup,
                        prefsProvider: widget.prefsProvider,
                        manager: widget.manager,
                        onRestored: () async {
                          await _controller.reload();
                          await _reloadLiveProgress();
                          if (!_notifControlled) {
                            _notifSettings =
                                await (widget.notificationStore ??
                                        SharedPrefsNotificationSettingsStore())
                                    .load();
                          }
                          await _refreshInventory();
                          widget.onRestored?.call();
                        },
                      ),
                    ),
                  );
                  await _refreshInventory();
                },
        ),
        const SizedBox(height: DsSpacing.lg),
        TextField(
          key: const ValueKey('settings-import-field'),
          controller: _importController,
          textDirection: TextDirection.ltr,
          minLines: 3,
          maxLines: 6,
          decoration: InputDecoration(
            labelText: _s.settingsBackupImportLabel,
            hintText: '{"format": "isghaa-backup", ...}',
            border: const OutlineInputBorder(),
            errorText: _importError,
          ),
        ),
        const SizedBox(height: DsSpacing.sm),
        Wrap(
          spacing: DsSpacing.sm,
          runSpacing: DsSpacing.sm,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('settings-import-paste'),
              icon: const Icon(Icons.content_paste_outlined),
              label: Text(_s.settingsBackupPaste),
              onPressed: _busy
                  ? null
                  : () async {
                      final data = await Clipboard.getData(
                        Clipboard.kTextPlain,
                      );
                      if (data?.text != null) {
                        setState(() {
                          _importController.text = data!.text!;
                          _importError = null;
                        });
                      }
                    },
            ),
            FilledButton.icon(
              key: const ValueKey('settings-import-backup'),
              icon: const Icon(Icons.restore_outlined),
              label: Text(_s.settingsBackupVerifyRestore),
              onPressed: _busy ? null : _importBackup,
            ),
          ],
        ),
      ],
    );
  }

  // --- الخصوصية والحذف ---------------------------------------------------

  /// حالة التقدم الحية (singleton) تُعاد قراءتها من المخزن بعد
  /// حذف شامل/استعادة، وإلا بعث أول تبديل تالٍ تقدمًا مُسح أو
  /// دهس تقدمًا استُعيد. فشلها لا ينفي نجاح الحذف/الاستعادة
  /// نفسه؛ القراءة التالية من المخزن عند إعادة الفتح تصحح.
  Future<void> _reloadLiveProgress() async {
    try {
      await LocalStateController.instance.reloadFromStore();
    } catch (_) {}
  }

  Future<void> _deleteAll() async {
    final first = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_s.settingsDeleteAllTitle),
        content: Text(
          _s.fmt(_s.settingsDeleteAllBodyTemplate, {
            'downloads': widget.manager == null
                ? ''
                : _s.settingsDeleteDownloadsSegment,
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(_s.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('settings-delete-all-step1'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(_s.settingsDeleteContinue),
          ),
        ],
      ),
    );
    if (first != true || !mounted) return;

    final second = await showDialog<bool>(
      context: context,
      builder: (_) => const _DeleteConfirmDialog(),
    );
    if (second != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final report = await wipeAllLocalData(
        prefsProvider: widget.prefsProvider,
        manager: widget.manager,
        notificationPort: _notifPort,
        documentsDirectory: widget.wipeDocumentsDirectory,
        temporaryDirectory: widget.wipeTemporaryDirectory,
        deviceTokenStore: _deviceTokenStore,
        accountSessionStore: _accountSessionStore,
      );
      await _controller.reload();
      await _reloadLiveProgress();
      if (!_notifControlled) _notifSettings = NotificationSettings();
      await _refreshInventory();
      widget.onDataWiped?.call();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            report.complete ? _s.settingsDeleteDone : _s.settingsDeletePartial,
          ),
          content: Text(report.summaryForCode(_lang.code)),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(_s.commonOk),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// حذف بند واحد (أطفال/عائلة) من جرد الخصوصية بتأكيد صريح:
  /// يزيل مفتاحه من التخزين المحلي وحده ويحدّث الجرد. هذا طريق
  /// استرجاع نسيان رقم ولي الأمر دون مسح التطبيق كله.
  Future<void> _deleteSingleItem(LocalDataItem item) async {
    final title = item.titleForCode(_lang.code);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: _lang.textDirection,
        child: AlertDialog(
          title: Text('حذف بيانات {0}؟'.trf(_lang, [title])),
          content: Text(
            'ستُحذف هذه البيانات من هذا الجهاز نهائيًا وحدها، ولا تُمس بقية بياناتك. لا يمكن التراجع.'
                .tr(_lang),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(_s.commonCancel),
            ),
            FilledButton(
              key: const ValueKey('settings-delete-single-confirm'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('حذف'.tr(_lang)),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final prefs =
          await (widget.prefsProvider ?? SharedPreferences.getInstance)();
      // الحذف النهائي يشمل نسخة البند داخل نسخة أمان ما قبل
      // الاسترجاع ونسخة ما قبل الترقية على الجهاز، وإلا بقيت
      // بيانات الطفل/العائلة قابلة للاسترجاع بعد إعلان حذفها.
      final removed = await prefs.remove(item.key);
      final scrubbed = await scrubKeyFromLocalCopies(prefs, item.key);
      await _refreshInventory();
      _snack(
        removed && scrubbed
            ? 'حُذفت بيانات {0}.'.trf(_lang, [title])
            : 'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(_lang),
      );
    } catch (_) {
      // رمي من التخزين نفسه: لا نجاح مُدّعى ولا خطأ غير معالَج.
      _snack('تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(_lang));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// شارة «لا يدخل النسخة» تحت وصف البلاطة لا في trailing:
  /// Chip في trailing يستهلك عرض البلاطة كله عند عرض ضيق/خط كبير
  /// فينهار تخطيط ListTile، ونص الشريحة نفسه لا يلفّ. الشارة هنا
  /// نص عادي يلفّ داخل حدوده مهما كبر الخط.
  Widget _notInBackupBadge(SettingsPalette p) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: DsSpacing.xs,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(DsRadius.pill),
          border: Border.all(color: p.muted),
        ),
        child: Text(
          _s.settingsPrivacyNotInBackup,
          style: TextStyle(color: p.muted, fontSize: 12),
        ),
      ),
    );
  }

  Widget _privacySection(SettingsPalette p) {
    final inventory = _inventory;
    return _section(
      p,
      title: _s.settingsPrivacyTitle,
      subtitle: _s.settingsPrivacySubtitle,
      children: [
        const LegalLinksCard(),
        const SizedBox(height: DsSpacing.lg),
        if (inventory == null)
          const Center(child: CircularProgressIndicator())
        else ...[
          Text(
            _s.fmt(_s.settingsPrivacySummaryTemplate, {
              'count': inventory.presentCount,
              'size': formatBytes(inventory.totalApproxBytes),
            }),
            key: const ValueKey('settings-privacy-summary'),
            style: TextStyle(color: p.text, fontSize: 14, height: 1.6),
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(_s.settingsPrivacyDetails),
            children: [
              const SizedBox(height: DsSpacing.sm),
              for (final entry in inventory.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(
                    entry.present
                        ? Icons.check_circle_outline
                        : Icons.circle_outlined,
                    color: entry.present ? p.primary : p.muted,
                    size: 20,
                  ),
                  // Kids/family data can be deleted on its own —
                  // e.g. a forgotten parent PIN is recovered by
                  // deleting only kids mode and setting it up again,
                  // without wiping the whole app.
                  trailing:
                      entry.present &&
                          (entry.item.key == 'isghaa.kids.v1' ||
                              entry.item.key == 'isghaa.family.v1')
                      ? IconButton(
                          key: ValueKey('settings-delete-${entry.item.key}'),
                          tooltip: 'حذف هذه البيانات وحدها'.tr(_lang),
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: _busy
                              ? null
                              : () => _deleteSingleItem(entry.item),
                        )
                      : null,
                  title: Text(entry.item.titleForCode(_lang.code)),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.present
                            ? entry.item.sensitivity ==
                                      LocalDataSensitivity.secret
                                  ? _s.fmt(
                                      _s.settingsPrivacySecretSavedTemplate,
                                      {
                                        'description': entry.item
                                            .descriptionForCode(_lang.code),
                                      },
                                    )
                                  : _s.fmt(
                                      _s.settingsPrivacySavedSizeTemplate,
                                      {
                                        'description': entry.item
                                            .descriptionForCode(_lang.code),
                                        'size': formatBytes(entry.approxBytes),
                                      },
                                    )
                            : _s.fmt(_s.settingsPrivacyNotSavedTemplate, {
                                'description': entry.item.descriptionForCode(
                                  _lang.code,
                                ),
                              }),
                      ),
                      if (!entry.item.inBackup) ...[
                        const SizedBox(height: 6),
                        _notInBackupBadge(p),
                      ],
                    ],
                  ),
                ),
            ],
          ),
          ListTile(
            key: const ValueKey('settings-privacy-device-identity'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(
              _deviceIdentityPresent == true
                  ? Icons.check_circle_outline
                  : Icons.circle_outlined,
              color: _deviceIdentityPresent == true ? p.primary : p.muted,
              size: 20,
            ),
            title: Text(_s.settingsPrivacyDeviceIdentityTitle),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _deviceIdentityPresent == true
                      ? _s.settingsPrivacyDeviceIdentitySaved
                      : _s.settingsPrivacyDeviceIdentityNotSaved,
                ),
                const SizedBox(height: 6),
                _notInBackupBadge(p),
              ],
            ),
          ),
          ListTile(
            key: const ValueKey('settings-privacy-account-session'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(
              _accountSessionPresent == true
                  ? Icons.check_circle_outline
                  : Icons.circle_outlined,
              color: _accountSessionPresent == true ? p.primary : p.muted,
              size: 20,
            ),
            title: Text('جلسة الحساب الاختياري'.tr(_lang)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _accountSessionPresent == true
                      ? 'محفوظة في مخزن جهازك الآمن (توكنا دخول فقط، بلا كلمة مرور)؛ تُمسح بتسجيل الخروج أو «حذف كل البيانات»، ولا تدخل النسخة الاحتياطية.'
                            .tr(_lang)
                      : 'لا جلسة حساب محفوظة على هذا الجهاز؛ الاستخدام كضيف كامل.'
                            .tr(_lang),
                ),
                const SizedBox(height: 6),
                _notInBackupBadge(p),
              ],
            ),
          ),
          if (inventory.unknownKeys.isNotEmpty)
            Text(
              _s.fmt(_s.settingsPrivacyUnknownKeysTemplate, {
                'keys': inventory.unknownKeys.join(
                  _lang == AppLanguage.ar ? '، ' : ', ',
                ),
              }),
              style: TextStyle(
                // accent الخام كنص 13px: 2.90:1 على خلفية dawn
                // و4.06:1 على خلفية paper — تحت حد AA للنص.
                color: ensureContrastOnAll(p.accent, [
                  Theme.of(context).scaffoldBackgroundColor,
                  p.surface,
                ]),
                fontSize: 13,
                height: 1.6,
              ),
            ),
        ],
        const SizedBox(height: DsSpacing.lg),
        OutlinedButton.icon(
          key: const ValueKey('settings-delete-all'),
          icon: const Icon(Icons.delete_forever_outlined),
          label: Text(_s.settingsDeleteAll),
          style: OutlinedButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: _busy ? null : _deleteAll,
        ),
      ],
    );
  }

  // --- هيكل الصفحة --------------------------------------------------------

  Widget _section(
    SettingsPalette p, {
    required String title,
    required String subtitle,
    required List<Widget> children,
  }) {
    return Card(
      color: p.surface,
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(
                color: p.text,
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: DsSpacing.md),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _themeSection(SettingsPalette p) {
    final s = _s;
    return _section(
      p,
      title: s.themeTitle,
      subtitle: s.settingsThemeSubtitle,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final entry in [
              ('dawn', s.themeDawn),
              ('night', s.themeNight),
              ('paper', s.themePaper),
              ('contrast', s.themeContrast),
              ('contrastDark', s.themeContrastDark),
            ])
              ChoiceChip(
                label: Text(entry.$2),
                selected: widget.themeModeName == entry.$1,
                onSelected: (_) =>
                    widget.onThemeModeNameChanged?.call(entry.$1),
              ),
          ],
        ),
      ],
    );
  }

  Widget _languageSection(SettingsPalette p) {
    return _section(
      p,
      title: _s.language,
      subtitle: _s.settingsLanguageSubtitle,
      children: const [LanguageSwitcher(showLabel: false)],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette ?? SettingsPalette.fromTheme(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text(_s.commonSettings)),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : _loadFailed
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_s.settingsLoadError),
                    const SizedBox(height: DsSpacing.md),
                    FilledButton(
                      onPressed: () {
                        setState(() => _loaded = false);
                        _load();
                      },
                      child: Text(_s.commonRetry),
                    ),
                  ],
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(DsSpacing.lg),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _languageSection(p),
                          if (widget.onThemeModeNameChanged != null) ...[
                            const SizedBox(height: DsSpacing.lg),
                            _themeSection(p),
                          ],
                          const SizedBox(height: DsSpacing.lg),
                          _fontSection(p),
                          const SizedBox(height: DsSpacing.lg),
                          _prayerSection(p),
                          const SizedBox(height: DsSpacing.lg),
                          _backupSection(p),
                          const SizedBox(height: DsSpacing.lg),
                          _privacySection(p),
                          const SizedBox(height: DsSpacing.lg),
                          _cacheSection(p),
                          if (kSelfUpdateEnabled) ...[
                            const SizedBox(height: DsSpacing.lg),
                            const AppUpdateCard(),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// حوار التأكيد الثاني للحذف الشامل: يملك متحكم الحقل ويتخلص منه
/// في dispose الخاص به، لا أثناء أنيميشن إغلاق الحوار.
class _DeleteConfirmDialog extends StatefulWidget {
  const _DeleteConfirmDialog();

  @override
  State<_DeleteConfirmDialog> createState() => _DeleteConfirmDialogState();
}

class _DeleteConfirmDialogState extends State<_DeleteConfirmDialog> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final typed = _typed.text.trim();
    // Accept the confirmation word in either language, whatever the
    // current UI language is.
    final confirmed = typed == 'حذف' || typed.toUpperCase() == 'DELETE';
    return AlertDialog(
      title: Text(s.settingsDeleteFinalTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            s.fmt(s.settingsDeleteTypePromptTemplate, {
              'word': s.settingsDeleteTypeWord,
            }),
          ),
          const SizedBox(height: DsSpacing.md),
          TextField(
            key: const ValueKey('settings-delete-all-type'),
            controller: _typed,
            autofocus: true,
            decoration: InputDecoration(
              hintText: s.settingsDeleteTypeWord,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(s.commonCancel),
        ),
        FilledButton(
          key: const ValueKey('settings-delete-all-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: confirmed ? () => Navigator.of(context).pop(true) : null,
          child: Text(s.settingsDeleteEverything),
        ),
      ],
    );
  }
}

/// حوار كلمة مرور النسخة الاحتياطية: إنشاء (مع تأكيد) أو فك تشفير.
/// عام لإعادة استخدامه في صفحة الاسترجاع اليدوي بنفس العقد.
/// يملك متحكماته ويتخلص منها في dispose الخاص به. يعيد كلمة المرور
/// أو null عند الإلغاء؛ لا يحفظها في أي مكان.
class BackupPasswordDialog extends StatefulWidget {
  const BackupPasswordDialog({super.key, required this.confirm});

  /// true عند إنشاء نسخة جديدة (حقل تأكيد + حد أدنى للطول)،
  /// false عند استعادة نسخة مشفّرة قائمة.
  final bool confirm;

  @override
  State<BackupPasswordDialog> createState() => BackupPasswordDialogState();
}

class BackupPasswordDialogState extends State<BackupPasswordDialog> {
  final _password = TextEditingController();
  final _again = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _again.dispose();
    super.dispose();
  }

  void _submit() {
    final language = context.language;
    if (widget.confirm &&
        _password.text.length < LocalBackupService.minPasswordLength) {
      setState(
        () => _error = 'كلمة المرور قصيرة: ٨ أحرف على الأقل.'.tr(language),
      );
      return;
    }
    if (widget.confirm && _password.text != _again.text) {
      setState(() => _error = 'كلمتا المرور غير متطابقتين.'.tr(language));
      return;
    }
    if (!widget.confirm && _password.text.isEmpty) {
      setState(() => _error = 'أدخل كلمة مرور النسخة.'.tr(language));
      return;
    }
    Navigator.of(context).pop(_password.text);
  }

  @override
  Widget build(BuildContext context) {
    final language = context.language;
    return Directionality(
      textDirection: language.textDirection,
      child: AlertDialog(
        title: Text('كلمة مرور النسخة الاحتياطية'.tr(language)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.confirm
                    ? 'اختر كلمة مرور لتشفير النسخة (Argon2id + XChaCha20-Poly1305). بدونها لا يمكن استعادة النسخة أبدًا، ولا توجد طريقة استرجاع؛ احفظها في مكان آمن منفصل عن الملف.'
                          .tr(language)
                    : 'أدخل كلمة مرور هذه النسخة المشفّرة لاستعادتها. كلمة خاطئة أو ملف معدَّل يُرفض كليًا دون مساس ببياناتك.'
                          .tr(language),
              ),
              const SizedBox(height: DsSpacing.md),
              TextField(
                key: const ValueKey('settings-backup-password'),
                controller: _password,
                obscureText: true,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'كلمة المرور (٨ أحرف على الأقل)'.tr(language),
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _submit(),
              ),
              if (widget.confirm) ...[
                const SizedBox(height: DsSpacing.md),
                TextField(
                  key: const ValueKey('settings-backup-password-confirm'),
                  controller: _again,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'تأكيد كلمة المرور'.tr(language),
                    border: const OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: DsSpacing.md),
                Text(
                  _error!,
                  key: const ValueKey('settings-backup-password-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('إلغاء'.tr(language)),
          ),
          FilledButton(
            key: const ValueKey('settings-backup-password-submit'),
            onPressed: _submit,
            child: Text(
              widget.confirm
                  ? 'إنشاء النسخة المشفّرة'.tr(language)
                  : 'فك التشفير والتحقق'.tr(language),
            ),
          ),
        ],
      ),
    );
  }
}
