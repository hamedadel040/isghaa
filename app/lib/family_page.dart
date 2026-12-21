/// صفحة «الحساب والعائلة» في «إصغاء» — ملفات محلية لولي الأمر
/// والأبناء، وفوقها قسم الحساب الاختياري (account_page.dart).
///
/// - بيانات العائلة المحلية على الجهاز فقط (JSON محلي) ولا
///   تُرفع أبدًا؛ عائلة الخادم الاختيارية قسم مستقل داخل قسم
///   الحساب بأفعال صريحة وموافقة مشاركة لكل طفل
///   (family_sync_page.dart)، والضيف كامل دائمًا.
/// - لوحة ولي أمر تلخّص الأبناء: آيات محفوظة، ورد، نقاط.
/// - تصدير/استيراد ملف محمي بكلمة مرور بتشفير قياسي AEAD
///   (Argon2id + ChaCha20-Poly1305، انظر family.dart).
///
/// الربط من درج «المجمع»: `const FamilyPage()`، أو مرّر [palette].
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accessibility.dart' show LiveRegionText;
import 'backup_restore.dart' show scrubKeyFromLocalCopies;
import 'account_auth.dart';
import 'account_page.dart';
import 'family.dart';
import 'family_sync.dart';
import 'i18n.dart';
import 'progress_sync.dart';
import 'design_system.dart';

/// ألوان بسيطة تُبنى من Palette التطبيق عند الربط، وإلا من ثيم Material
/// الحالي (نفس أسلوب صفحتَي «الأطفال» و«حول»).
class FamilyPalette {
  const FamilyPalette({
    required this.background,
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
  });

  final Color background;
  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;
}

class FamilyPage extends StatefulWidget {
  const FamilyPage({
    super.key,
    this.palette,
    this.store,
    this.exportWriter,
    this.accountController,
    this.progressSyncController,
    this.familySyncController,
  });

  final FamilyPalette? palette;

  /// متحكم الحساب الاختياري؛ محقون للاختبارات، والافتراضي
  /// إنتاجي خامل بلا إعداد dart-define (ضيف كامل، لا شبكة).
  final AccountController? accountController;

  /// متحكم مزامنة التقدم؛ محقون للاختبارات، والافتراضي إنتاجي
  /// داخل قسم الحساب مربوط بمتحكم الحساب الحي نفسه.
  final ProgressSyncController? progressSyncController;

  /// متحكم عائلة الخادم؛ محقون للاختبارات، والافتراضي إنتاجي
  /// داخل قسم الحساب مربوط بمتحكم الحساب الحي نفسه.
  final FamilySyncController? familySyncController;

  /// Injectable for tests; defaults to local SharedPreferences JSON.
  final FamilyStore? store;

  /// Writes the export text somewhere and returns a human-readable
  /// location. Injectable for tests; defaults to a file in the app
  /// documents directory. (Share-sheet/file-picker need packages that
  /// are not in pubspec yet — see integration notes.)
  final Future<String> Function(String contents)? exportWriter;

  @override
  State<FamilyPage> createState() => _FamilyPageState();
}

class _FamilyPageState extends State<FamilyPage> {
  late final FamilyStore _store = widget.store ?? SharedPrefsFamilyStore();

  FamilyState? _state;
  bool _loadError = false;
  String? _noticeTemplate;
  List<Object?> _noticeArgs = const [];

  // Dialog controllers live in State (disposed with the page): disposing
  // them when showDialog returns would crash the exit animation.
  final _nameController = TextEditingController();
  final _ageController = TextEditingController();
  final _memorizedController = TextEditingController();
  final _wirdTargetController = TextEditingController();
  final _wirdDoneController = TextEditingController();
  final _pointsController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordAgainController = TextEditingController();
  final _importTextController = TextEditingController();
  final _importPasswordController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _nameController,
      _ageController,
      _memorizedController,
      _wirdTargetController,
      _wirdDoneController,
      _pointsController,
      _passwordController,
      _passwordAgainController,
      _importTextController,
      _importPasswordController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final state = await _store.load();
      if (mounted) {
        setState(() {
          _state = state;
          _loadError = false;
        });
      }
    } catch (_) {
      // فشل تحميل لا يعلّق الصفحة على مؤشر تحميل أبدي ولا
      // يحجب قسم الحساب بصمت: خطأ صريح وزر إعادة محاولة.
      if (mounted) setState(() => _loadError = true);
    }
  }

  /// حفظ يعلن فشله بإشعار خطأ بدل رميه أو ادعاء نجاح لم يصل
  /// القرص؛ التغيير يبقى في الذاكرة لهذه الجلسة وحفظ لاحق
  /// ناجح يثبّته.
  Future<bool> _persist([
    String? notice,
    List<Object?> noticeArgs = const [],
  ]) async {
    var saved = true;
    try {
      await _store.save(_state!);
    } catch (_) {
      saved = false;
    }
    if (mounted) {
      setState(() {
        _noticeTemplate = saved
            ? notice
            : 'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.';
        _noticeArgs = saved ? noticeArgs : const [];
      });
    }
    return saved;
  }

  FamilyPalette _palette(BuildContext context) {
    if (widget.palette != null) return widget.palette!;
    final scheme = Theme.of(context).colorScheme;
    return FamilyPalette(
      background: scheme.surface,
      surface: scheme.surfaceContainerHighest,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = _palette(context);
    final state = _state;
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        backgroundColor: palette.background,
        appBar: AppBar(
          title: Text('العائلة'.tr(context.language)),
          backgroundColor: palette.background,
          foregroundColor: palette.text,
          actions: [
            IconButton(
              tooltip: 'تصدير محمي بكلمة مرور'.tr(context.language),
              icon: const Icon(Icons.upload_file_outlined),
              onPressed: state == null ? null : () => _exportDialog(palette),
            ),
            IconButton(
              tooltip: 'استيراد ملف عائلة'.tr(context.language),
              icon: const Icon(Icons.download_outlined),
              onPressed: state == null ? null : () => _importDialog(palette),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: state == null ? null : () => _memberDialog(palette),
          icon: const Icon(Icons.person_add_alt_1_outlined),
          label: Text('إضافة فرد'.tr(context.language)),
        ),
        body: state == null
            ? (_loadError
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            LiveRegionText(
                              'تعذّر تحميل البيانات المحلية.'.tr(
                                context.language,
                              ),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 18,
                                color: palette.text,
                              ),
                            ),
                            const SizedBox(height: DsSpacing.lg),
                            FilledButton(
                              key: const ValueKey('family-load-retry'),
                              onPressed: () {
                                setState(() => _loadError = false);
                                _load();
                              },
                              child: Text('حاول مجددًا'.tr(context.language)),
                            ),
                          ],
                        ),
                      ),
                    )
                  : const Center(child: CircularProgressIndicator()))
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                children: [
                  if (_noticeTemplate != null) ...[
                    Card(
                      color: palette.surface,
                      child: ListTile(
                        leading: Icon(
                          Icons.info_outline,
                          color: palette.primary,
                        ),
                        title: Text(
                          _noticeTemplate!.trf(context.language, _noticeArgs),
                        ),
                      ),
                    ),
                    const SizedBox(height: DsSpacing.md),
                  ],
                  _dashboard(palette, state),
                  // Children with no registered guardian (possible
                  // via import or deleting the guardian): say so and
                  // point at the fix instead of presenting the
                  // dashboard as supervised.
                  if (state.children.isNotEmpty && state.guardians.isEmpty) ...[
                    const SizedBox(height: DsSpacing.md),
                    Card(
                      color: palette.surface,
                      child: ListTile(
                        leading: Icon(
                          Icons.shield_outlined,
                          color: palette.accent,
                        ),
                        title: Text(
                          'يوجد أبناء بلا ولي أمر مسجَّل: أضف فردًا بدور «ولي أمر» لمتابعتهم والإشراف عليهم.'
                              .tr(context.language),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: DsSpacing.xl),
                  Text(
                    'أولياء الأمور'.tr(context.language),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: DsSpacing.sm),
                  if (state.guardians.isEmpty)
                    Text(
                      'لا يوجد ولي أمر بعد — أضف فردًا بدور «ولي أمر».'.tr(
                        context.language,
                      ),
                      style: TextStyle(color: palette.muted),
                    ),
                  for (final m in state.guardians) _memberTile(palette, m),
                  const SizedBox(height: DsSpacing.xl),
                  Text(
                    'الأبناء'.tr(context.language),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: DsSpacing.sm),
                  if (state.children.isEmpty)
                    Text(
                      'لا يوجد أبناء بعد — أضف فردًا بدور «ابن/ابنة» لتتبّع تقدمه.'
                          .tr(context.language),
                      style: TextStyle(color: palette.muted),
                    ),
                  for (final m in state.childrenByProgress)
                    _memberTile(palette, m),
                  const SizedBox(height: 24),
                  // الحساب الاختياري بعد العائلة المحلية: اللوحة
                  // والأبناء هم الفعل الرئيسي، والضيف كامل دائمًا،
                  // والقسم خامل صراحةً في بناء غير مهيأ.
                  AccountSection(
                    palette: AccountPalette(
                      surface: palette.surface,
                      primary: palette.primary,
                      accent: palette.accent,
                      text: palette.text,
                      muted: palette.muted,
                    ),
                    controller: widget.accountController,
                    syncController: widget.progressSyncController,
                    familySyncController: widget.familySyncController,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'بيانات العائلة المحلية هذه محفوظة على هذا الجهاز فقط ولا تُرفع أبدًا، حتى مع تسجيل الدخول. عائلة الخادم الاختيارية في قسم الحساب أعلاه مساحة مستقلة بأفعال صريحة وموافقة مشاركة لكل طفل. استخدم التصدير المحمي بكلمة مرور لنقل العائلة المحلية أو حفظ نسخة احتياطية.'
                        .tr(context.language),
                    style: TextStyle(color: palette.muted, fontSize: 13),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _dashboard(FamilyPalette palette, FamilyState state) {
    final percent = (state.averageWirdFraction * 100).round();
    Widget stat(String label, String value, IconData icon) => Expanded(
      child: Card(
        color: palette.surface,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: 14,
            horizontal: DsSpacing.sm,
          ),
          child: Column(
            children: [
              Icon(icon, color: palette.primary),
              const SizedBox(height: 6),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.muted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DsSectionHeader(title: 'لوحة ولي الأمر'.tr(context.language)),
        const SizedBox(height: 10),
        Row(
          children: [
            stat(
              'أبناء'.tr(context.language),
              context.digits(state.childrenCount),
              Icons.family_restroom,
            ),
            stat(
              'آيات محفوظة'.tr(context.language),
              context.digits(state.totalMemorizedAyahs),
              Icons.menu_book_outlined,
            ),
            stat(
              'نقاط'.tr(context.language),
              context.digits(state.totalPoints),
              Icons.stars_outlined,
            ),
            stat(
              'إنجاز الورد'.tr(context.language),
              '${context.digits(percent)}٪',
              Icons.today_outlined,
            ),
          ],
        ),
      ],
    );
  }

  Widget _memberTile(FamilyPalette palette, FamilyMember member) {
    final p = member.progress;
    return Card(
      color: palette.surface,
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: palette.primary,
                  foregroundColor: palette.background,
                  child: Icon(
                    member.role == FamilyRole.guardian
                        ? Icons.shield_outlined
                        : Icons.child_care_outlined,
                  ),
                ),
                const SizedBox(width: DsSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member.name,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '${member.role.labelFor(context.language)}'
                        '${member.age != null ? ' • ${'{0} سنة'.trf(context.language, [member.age])}' : ''}',
                        style: TextStyle(color: palette.muted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'تعديل الفرد'.tr(context.language),
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _memberDialog(palette, existing: member),
                ),
                IconButton(
                  tooltip: 'حذف الفرد'.tr(context.language),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _deleteDialog(palette, member),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'محفوظ: {0} آية ({1}٪ من المصحف) • ورد اليوم: {2}/{3} آية • نقاط: {4}'
                  .trf(context.language, [
                    p.memorizedAyahs,
                    (p.memorizedFraction * 100).toStringAsFixed(1),
                    p.wirdDoneAyahs,
                    p.wirdTargetAyahs,
                    p.points,
                  ]),
            ),
            const SizedBox(height: DsSpacing.sm),
            LinearProgressIndicator(
              value: p.wirdFraction,
              color: palette.accent,
              backgroundColor: palette.background,
            ),
            const SizedBox(height: 6),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: () => _progressDialog(palette, member),
                icon: const Icon(Icons.trending_up_outlined),
                label: Text('تحديث التقدم'.tr(context.language)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _memberDialog(
    FamilyPalette palette, {
    FamilyMember? existing,
  }) async {
    _nameController.text = existing?.name ?? '';
    _ageController.text = existing?.age?.toString() ?? '';
    // The first member defaults to guardian: the family is set up
    // by the parent first, then children are added under them.
    var role =
        existing?.role ??
        (_state!.members.isEmpty ? FamilyRole.guardian : FamilyRole.child);
    var guardianConsent = false;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: context.language.textDirection,
          child: AlertDialog(
            title: Text(
              existing == null
                  ? 'إضافة فرد'.tr(context.language)
                  : 'تعديل فرد'.tr(context.language),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: _nameController,
                  decoration: InputDecoration(
                    labelText: 'الاسم'.tr(context.language),
                  ),
                ),
                const SizedBox(height: DsSpacing.md),
                DropdownButtonFormField<FamilyRole>(
                  initialValue: role,
                  decoration: InputDecoration(
                    labelText: 'الدور'.tr(context.language),
                  ),
                  items: [
                    for (final r in FamilyRole.values)
                      DropdownMenuItem(
                        value: r,
                        child: Text(r.labelFor(context.language)),
                      ),
                  ],
                  onChanged: (value) =>
                      setDialogState(() => role = value ?? role),
                ),
                const SizedBox(height: DsSpacing.md),
                TextField(
                  controller: _ageController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'العمر (اختياري)'.tr(context.language),
                  ),
                ),
                // Adding a child (or turning a member into one)
                // needs the guardian's explicit consent; editing an
                // existing child does not re-ask.
                if (role == FamilyRole.child &&
                    existing?.role != FamilyRole.child) ...[
                  const SizedBox(height: DsSpacing.sm),
                  CheckboxListTile(
                    key: const ValueKey('family-child-consent'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: guardianConsent,
                    onChanged: (v) =>
                        setDialogState(() => guardianConsent = v ?? false),
                    title: Text(
                      'أنا ولي أمر هذا الابن/الابنة أو أضيفه بموافقة ولي أمره.'
                          .tr(context.language),
                    ),
                  ),
                ],
                if (error != null) ...[
                  const SizedBox(height: DsSpacing.md),
                  LiveRegionText(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text('إلغاء'.tr(context.language)),
              ),
              FilledButton(
                onPressed: () async {
                  final ageText = _ageController.text.trim();
                  final age = ageText.isEmpty
                      ? null
                      : parseLocalizedInt(ageText);
                  if (ageText.isNotEmpty && age == null) {
                    setDialogState(
                      () => error = 'العمر يجب أن يكون رقمًا.'.tr(
                        context.language,
                      ),
                    );
                    return;
                  }
                  if (role == FamilyRole.child &&
                      existing?.role != FamilyRole.child &&
                      !guardianConsent) {
                    setDialogState(
                      () => error =
                          'يلزم تأكيد موافقة ولي الأمر قبل إضافة ابن/ابنة.'.tr(
                            context.language,
                          ),
                    );
                    return;
                  }
                  if (role == FamilyRole.guardian && age != null && age < 18) {
                    setDialogState(
                      () => error = 'ولي الأمر يجب أن يكون بالغًا (١٨ سنة فأكثر) إن ذُكر عمره.'
                          .tr(context.language),
                    );
                    return;
                  }
                  try {
                    if (existing == null) {
                      _state!.addMember(
                        name: _nameController.text,
                        role: role,
                        age: age,
                      );
                    } else {
                      _state!.updateMember(
                        existing.id,
                        name: _nameController.text,
                        role: role,
                        age: age,
                        clearAge: age == null,
                      );
                    }
                  } on ArgumentError {
                    setDialogState(
                      () => error = 'تحقق من الاسم (١–٤٠ حرفًا) والعمر (١–١٢٠).'
                          .tr(context.language),
                    );
                    return;
                  }
                  Navigator.pop(dialogContext);
                  await _persist(
                    existing == null ? 'تمت إضافة الفرد.' : 'تم حفظ التعديل.',
                  );
                },
                child: Text('حفظ'.tr(context.language)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _deleteDialog(FamilyPalette palette, FamilyMember member) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: context.language.textDirection,
        child: AlertDialog(
          title: Text('حذف فرد؟'.tr(context.language)),
          content: Text(
            'سيُحذف «{0}» وتقدمه من هذا الجهاز نهائيًا.'.trf(context.language, [
              member.name,
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text('إلغاء'.tr(context.language)),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text('حذف'.tr(context.language)),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      _state!.removeMember(member.id);
      final saved = await _persist('تم حذف «{0}».', [member.name]);
      // «من هذا الجهاز نهائيًا» تشمل نسختَي الأمان/الترقية على
      // الجهاز، كما في حذف ملف الأطفال: نسخة قديمة تحمل العائلة
      // قبل الحذف كانت تُحيي المحذوف عند أي استعادة. بقية
      // العائلة حية في المخزن الرئيسي، والنسخة التالية تلتقطها.
      // مخزن محقون للاختبار لا نسخ له في التفضيلات.
      if (saved && widget.store == null) {
        var scrubbed = false;
        try {
          scrubbed = await scrubKeyFromLocalCopies(
            await SharedPreferences.getInstance(),
            'isghaa.family.v1',
          );
        } catch (_) {
          scrubbed = false;
        }
        if (!scrubbed && mounted) {
          setState(() {
            _noticeTemplate = 'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.';
            _noticeArgs = const [];
          });
        }
      }
    }
  }

  Future<void> _progressDialog(
    FamilyPalette palette,
    FamilyMember member,
  ) async {
    final p = member.progress;
    _memorizedController.text = '${p.memorizedAyahs}';
    _wirdTargetController.text = '${p.wirdTargetAyahs}';
    _wirdDoneController.text = '${p.wirdDoneAyahs}';
    _pointsController.text = '${p.points}';
    String? error;
    Widget field(TextEditingController c, String label) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label),
      ),
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: context.language.textDirection,
          child: AlertDialog(
            title: Text('تقدم {0}'.trf(context.language, [member.name])),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  field(
                    _memorizedController,
                    'آيات محفوظة (٠–٦٢٣٦)'.tr(context.language),
                  ),
                  field(
                    _wirdTargetController,
                    'هدف ورد اليوم (آيات)'.tr(context.language),
                  ),
                  field(
                    _wirdDoneController,
                    'منجز ورد اليوم (آيات)'.tr(context.language),
                  ),
                  field(_pointsController, 'النقاط'.tr(context.language)),
                  if (error != null)
                    LiveRegionText(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text('إلغاء'.tr(context.language)),
              ),
              FilledButton(
                onPressed: () async {
                  int? parse(TextEditingController c) =>
                      parseLocalizedInt(c.text);
                  final memorized = parse(_memorizedController);
                  final target = parse(_wirdTargetController);
                  final done = parse(_wirdDoneController);
                  final points = parse(_pointsController);
                  if ([memorized, target, done, points].contains(null)) {
                    setDialogState(
                      () => error = 'كل القيم يجب أن تكون أرقامًا.'.tr(
                        context.language,
                      ),
                    );
                    return;
                  }
                  try {
                    _state!.updateProgress(
                      member.id,
                      MemberProgress(
                        memorizedAyahs: memorized!,
                        wirdTargetAyahs: target!,
                        wirdDoneAyahs: done!,
                        points: points!,
                      ),
                    );
                  } on ArgumentError {
                    setDialogState(
                      () => error = 'قيم غير صالحة: المحفوظ والورد ٠–٦٢٣٦، والنقاط ٠–١٠٠٠٠٠٠٠.'
                          .tr(context.language),
                    );
                    return;
                  }
                  Navigator.pop(dialogContext);
                  await _persist('تم تحديث تقدم «{0}».', [member.name]);
                },
                child: Text('حفظ'.tr(context.language)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<String> _writeExportFile(String contents) async {
    if (widget.exportWriter != null) return widget.exportWriter!(contents);
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/isghaa-family-export.json');
    await file.writeAsString(contents);
    return file.path;
  }

  Future<void> _exportDialog(FamilyPalette palette) async {
    _passwordController.clear();
    _passwordAgainController.clear();
    String? error;
    String? exported;
    String? location;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: context.language.textDirection,
          child: AlertDialog(
            title: Text('تصدير العائلة'.tr(context.language)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'يُحفظ ملف مشفَّر بكلمة مرور بتشفير قياسي (Argon2id + ChaCha20-Poly1305) مع تحقق سلامة يرفض أي تعديل. التطبيق نفسه لم يُدقَّق أمنيًا من جهة خارجية بعد — احتفظ بالملف وكلمة المرور في مكان آمن، فبدون كلمة المرور لا يمكن استرجاع البيانات.'
                        .tr(context.language),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    controller: _passwordController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'كلمة المرور (٨ أحرف على الأقل)'.tr(
                        context.language,
                      ),
                    ),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    controller: _passwordAgainController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'تأكيد كلمة المرور'.tr(context.language),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: DsSpacing.md),
                    LiveRegionText(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  if (exported != null) ...[
                    const SizedBox(height: DsSpacing.md),
                    Text('تم الحفظ في: {0}'.trf(context.language, [location])),
                    const SizedBox(height: DsSpacing.sm),
                    SelectableText(
                      exported!,
                      maxLines: 4,
                      style: const TextStyle(fontSize: 11),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: exported!));
                        setDialogState(() => error = null);
                      },
                      icon: const Icon(Icons.copy_outlined),
                      label: Text('نسخ نص التصدير'.tr(context.language)),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text('إغلاق'.tr(context.language)),
              ),
              FilledButton(
                onPressed: () async {
                  if (_passwordController.text !=
                      _passwordAgainController.text) {
                    setDialogState(
                      () => error = 'كلمتا المرور غير متطابقتين.'.tr(
                        context.language,
                      ),
                    );
                    return;
                  }
                  try {
                    final text = await exportFamily(
                      _state!,
                      _passwordController.text,
                    );
                    final where = await _writeExportFile(text);
                    if (!dialogContext.mounted) return;
                    setDialogState(() {
                      exported = text;
                      location = where;
                      error = null;
                    });
                  } on FamilyImportException catch (e) {
                    if (!dialogContext.mounted) return;
                    setDialogState(
                      () => error = e.messageFor(context.language),
                    );
                  } catch (_) {
                    if (!dialogContext.mounted) return;
                    setDialogState(
                      () => error = 'تعذّر حفظ ملف التصدير على الجهاز.'.tr(
                        context.language,
                      ),
                    );
                  }
                },
                child: Text('تصدير'.tr(context.language)),
              ),
            ],
          ),
        ),
      ),
    );
    // كلمتا مرور التصدير لا تبقيان في متحكمات الصفحة بعد الإغلاق.
    _passwordController.clear();
    _passwordAgainController.clear();
  }

  Future<void> _importDialog(FamilyPalette palette) async {
    _importTextController.clear();
    _importPasswordController.clear();
    String? error;
    var merge = true;
    var guardianConsent = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: context.language.textDirection,
          child: AlertDialog(
            title: Text('استيراد العائلة'.tr(context.language)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'الصق نص ملف التصدير وأدخل كلمة مروره. يُتحقق من سلامة الملف أولًا؛ كلمة خاطئة أو ملف معدَّل يُرفض كليًا.'
                        .tr(context.language),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    controller: _importTextController,
                    minLines: 3,
                    maxLines: 6,
                    decoration: InputDecoration(
                      labelText: 'نص ملف التصدير'.tr(context.language),
                    ),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    controller: _importPasswordController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'كلمة مرور الملف'.tr(context.language),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'دمج مع الحالي (بدل الاستبدال)'.tr(context.language),
                    ),
                    value: merge,
                    onChanged: (v) => setDialogState(() => merge = v),
                  ),
                  // الاستيراد لا يضيف أبناء جددًا بلا موافقة ولي
                  // أمر صريحة، كالإضافة اليدوية تمامًا؛ تُفرض فقط
                  // إن حمل الملف أبناء غير قائمين على الجهاز
                  // (familyImportNeedsGuardianConsent).
                  CheckboxListTile(
                    key: const ValueKey('family-import-consent'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: guardianConsent,
                    onChanged: (v) =>
                        setDialogState(() => guardianConsent = v ?? false),
                    title: Text(
                      'أنا ولي أمر هذا الابن/الابنة أو أضيفه بموافقة ولي أمره.'
                          .tr(context.language),
                    ),
                  ),
                  if (error != null)
                    LiveRegionText(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text('إلغاء'.tr(context.language)),
              ),
              FilledButton(
                onPressed: () async {
                  try {
                    final imported = await importFamily(
                      _importTextController.text,
                      _importPasswordController.text,
                    );
                    // Dialog closed while deriving: discard the import
                    // rather than merging silently without persisting.
                    if (!dialogContext.mounted) return;
                    if (!guardianConsent &&
                        familyImportNeedsGuardianConsent(
                          current: _state!,
                          imported: imported,
                        )) {
                      setDialogState(
                        () => error =
                            'يلزم تأكيد موافقة ولي الأمر قبل إضافة ابن/ابنة.'
                                .tr(context.language),
                      );
                      return;
                    }
                    final String notice;
                    final List<Object?> noticeArgs;
                    if (merge) {
                      final result = _state!.mergeFrom(imported);
                      notice = 'تم الاستيراد والدمج: أُضيف {0}، وحُدّث {1}.';
                      noticeArgs = [result.added, result.updated];
                    } else {
                      _state = imported;
                      notice = 'تم الاستيراد واستبدال البيانات الحالية.';
                      noticeArgs = const [];
                    }
                    if (!dialogContext.mounted) return;
                    Navigator.pop(dialogContext);
                    await _persist(notice, noticeArgs);
                  } on FamilyImportException catch (e) {
                    if (!dialogContext.mounted) return;
                    setDialogState(
                      () => error = e.messageFor(context.language),
                    );
                  } on ArgumentError {
                    // سقف الأعضاء عند الدمج: لا شيء تغيّر.
                    if (!dialogContext.mounted) return;
                    setDialogState(
                      () => error = 'الدمج يتجاوز حد أفراد العائلة على هذا الجهاز، فلم يُستورد شيء. احذف أفرادًا لا تحتاجهم أو استبدل البيانات بدل الدمج.'
                          .tr(context.language),
                    );
                  }
                },
                child: Text('استيراد'.tr(context.language)),
              ),
            ],
          ),
        ),
      ),
    );
    // نص الاستيراد وكلمة مروره لا يبقيان بعد الإغلاق.
    _importTextController.clear();
    _importPasswordController.clear();
  }
}
