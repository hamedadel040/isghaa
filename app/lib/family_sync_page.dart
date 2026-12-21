// SPDX-License-Identifier: AGPL-3.0-or-later
/// واجهة مزامنة العائلة الخادمية في «إصغاء» (المنطق في
/// family_sync.dart، والحساب في account_auth.dart).
///
/// - أفعال صريحة فقط: لا تحميل عند فتح القسم ولا مزامنة في
///   الخلفية، وعائلة الجهاز المحلية لا تُرفع أبدًا من هنا.
/// - موافقة مشاركة تقدم الطفل حوار مستقل بنص صريح (ما يُشارك،
///   لمن، ما لا يُشارك، الإلغاء وحذف الملخص) وخانة تأكيد
///   إلزامية قبل تفعيل زر المنح؛ قبول دعوة لا يمنح موافقة.
/// - كود الدعوة يُعرض مرة واحدة مع تحذير، ولا يُحفظ على الجهاز.
/// - الحذف بأنواعه (ملخص، موافقة، عضو، عائلة، مغادرة) خلف
///   تأكيد يشرح الأثر، وحذف العائلة بكتابة اسمها.
/// - لقطة حساب سابق تُمسح عند تبدّل الحساب قبل أي عرض.
///
/// حدّ صريح: لم تُختبر ضد Supabase حي وmigration الموافقة غير
/// مطبقة حيًا بعد؛ عند غيابها تعلن الواجهة تعطّل مشاركة تقدم
/// الأطفال وترفض الدفع (docs/family-sync.md).
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'accessibility.dart' show LiveRegionText;
import 'account_auth.dart';
import 'family.dart';
import 'family_sync.dart';
import 'i18n.dart';
import 'design_system.dart';

/// ألوان قسم مزامنة العائلة؛ من Palette التطبيق عند الربط وإلا
/// من ثيم Material الحالي (نفس أسلوب قسمي الحساب والمزامنة).
class FamilySyncPalette {
  const FamilySyncPalette({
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
}

/// رسالة فشل مزامنة العائلة الآمنة بلغة الواجهة؛ لا نص خادمي
/// خام ولا كود دعوة ولا معرّفات أبدًا.
extension FamilySyncErrorMessage on FamilySyncErrorKind {
  String messageFor(AppLanguage language) => switch (this) {
    FamilySyncErrorKind.notConfigured =>
      'مزامنة العائلة غير مهيأة في هذا البناء بعد؛ عائلتك على جهازك واستخدامك كضيف كامل.'
          .tr(language),
    FamilySyncErrorKind.notSignedIn =>
      'سجّل الدخول أولًا لاستخدام عائلة الخادم؛ استخدامك كضيف كامل وعائلتك المحلية على جهازك.'
          .tr(language),
    FamilySyncErrorKind.validation =>
      'تحقق من المدخلات: الاسم والعمر والأرقام ضمن الحدود الموضحة، ثم أعد المحاولة.'
          .tr(language),
    FamilySyncErrorKind.network =>
      'تعذّر الوصول إلى خادم العائلة؛ تحقق من الاتصال ثم أعد المحاولة. بياناتك المحلية كما هي.'
          .tr(language),
    FamilySyncErrorKind.rateLimited =>
      'محاولات كثيرة في وقت قصير؛ انتظر قليلًا ثم أعد المحاولة.'.tr(language),
    FamilySyncErrorKind.unauthorized =>
      'انتهت جلستك أو رفضها الخادم؛ سجّل الدخول مجددًا ثم أعد المحاولة.'.tr(
        language,
      ),
    FamilySyncErrorKind.forbidden =>
      'الخادم رفض هذا الفعل لصلاحيتك في هذه العائلة؛ حدّث القائمة ثم تحقق من دورك.'
          .tr(language),
    FamilySyncErrorKind.server =>
      'حدث خطأ في خادم العائلة؛ أعد المحاولة بعد قليل.'.tr(language),
    FamilySyncErrorKind.invalidServerData =>
      'وصلت بيانات غير متوقعة من الخادم فرفضناها كاملة؛ أعد المحاولة لاحقًا.'
          .tr(language),
    FamilySyncErrorKind.consentRequired =>
      'لا موافقة نشطة على مشاركة تقدم هذا الطفل، فلم يُرفع شيء. امنح الموافقة الصريحة أولًا إن أردت المشاركة.'
          .tr(language),
    FamilySyncErrorKind.consentUnavailable =>
      'موافقة مشاركة تقدم الأطفال غير مفعّلة على الخادم بعد، فلا يُرفع تقدم أي طفل. إدارة العائلة والدعوات تعمل، والمشاركة تنتظر تفعيل الموافقة خادميًا.'
          .tr(language),
    FamilySyncErrorKind.consentNotAllowed =>
      'هذا الحساب لا يملك منح هذه الموافقة أو تأكيدها أو إلغاءها؛ حدّث القائمة وتحقق من الدور.'
          .tr(language),
    FamilySyncErrorKind.invalidInvite =>
      'كود الدعوة غير صالح أو منتهٍ أو استُخدم من قبل؛ اطلب كودًا جديدًا من ولي الأمر.'
          .tr(language),
    FamilySyncErrorKind.alreadyMember =>
      'أنت عضو في هذه العائلة أصلًا؛ حدّث القائمة لتراها.'.tr(language),
    FamilySyncErrorKind.lastGuardian =>
      'هذا آخر ولي أمر في العائلة، فلا يُزال ولا يُخفَض دوره. ادعُ ولي أمر آخر أولًا أو احذف العائلة.'
          .tr(language),
    FamilySyncErrorKind.limitReached =>
      'بلغت حدًا خادميًا (أعضاء العائلة أو عدد عائلات ولي الأمر)؛ احذف ما لا تحتاجه ثم أعد المحاولة.'
          .tr(language),
    FamilySyncErrorKind.guardianControlledFields =>
      'النقاط وهدف الورد بيد ولي الأمر وقد تغيّرا على الخادم؛ حدّث القائمة ثم أعد المحاولة.'
          .tr(language),
    FamilySyncErrorKind.conflict =>
      'حدث تعارض على الخادم أثناء الفعل؛ حدّث القائمة ثم أعد المحاولة.'.tr(
        language,
      ),
    FamilySyncErrorKind.notFound =>
      'لم يعد هذا العنصر موجودًا على الخادم، ربما حُذف من جهاز آخر؛ حدّث القائمة.'
          .tr(language),
  };
}

String _formatDate(DateTime time, AppLanguage language) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  // وسيط نصي في trf يمر حرفيًا، فأرقام التاريخ بلغة الواجهة
  // هنا لا غربية دائمًا في واجهة عربية.
  return language.digits('${local.year}-${two(local.month)}-${two(local.day)}');
}

/// قسم عائلة الخادم داخل قسم الحساب. المتحكمان محقونان دائمًا
/// من قسم الحساب (الحيّان نفسهما) أو من الاختبارات الوهمية.
class FamilySyncSection extends StatefulWidget {
  const FamilySyncSection({
    super.key,
    required this.accountController,
    required this.familySyncController,
    this.palette,
  });

  final AccountController accountController;
  final FamilySyncController familySyncController;
  final FamilySyncPalette? palette;

  @override
  State<FamilySyncSection> createState() => _FamilySyncSectionState();
}

class _FamilySyncSectionState extends State<FamilySyncSection> {
  String? _seenUserId;
  String? _noticeSource;
  List<Object?> _noticeArgs = const [];

  // Dialog controllers live in State (disposed with the section):
  // disposing them when showDialog returns would crash the exit
  // animation. The invite code field is cleared after every use.
  final _familyNameController = TextEditingController();
  final _displayNameController = TextEditingController();
  final _memberNameController = TextEditingController();
  final _ageController = TextEditingController();
  final _codeController = TextEditingController();
  final _memorizedController = TextEditingController();
  final _wirdTargetController = TextEditingController();
  final _wirdDoneController = TextEditingController();
  final _pointsController = TextEditingController();
  final _confirmNameController = TextEditingController();

  AccountController get _account => widget.accountController;
  FamilySyncController get _sync => widget.familySyncController;
  bool get _actionsEnabled =>
      _account.isSignedIn && !_account.isBusy && !_sync.isBusy;

  @override
  void initState() {
    super.initState();
    _seenUserId = _account.user?.id;
    _account.addListener(_onAccountChanged);
  }

  @override
  void didUpdateWidget(FamilySyncSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.accountController, widget.accountController)) {
      oldWidget.accountController.removeListener(_onAccountChanged);
      widget.accountController.addListener(_onAccountChanged);
      _seenUserId = _account.user?.id;
    }
  }

  @override
  void dispose() {
    _account.removeListener(_onAccountChanged);
    for (final controller in [
      _familyNameController,
      _displayNameController,
      _memberNameController,
      _ageController,
      _codeController,
      _memorizedController,
      _wirdTargetController,
      _wirdDoneController,
      _pointsController,
      _confirmNameController,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _onAccountChanged() {
    final userId = _account.user?.id;
    if (userId != _seenUserId) {
      // تبدّل حساب أو خروج: لقطة السابق وإشعاره لا يظهران للجديد.
      _seenUserId = userId;
      _noticeSource = null;
      _noticeArgs = const [];
      _codeController.clear();
      _sync.clearForAccountChange();
    }
  }

  FamilySyncPalette _palette(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return widget.palette ??
        FamilySyncPalette(
          surface: scheme.surfaceContainerHighest,
          primary: scheme.primary,
          accent: scheme.secondary,
          text: scheme.onSurface,
          muted: scheme.onSurfaceVariant,
        );
  }

  void _setNotice(String source, [List<Object?> args = const []]) {
    if (!mounted) return;
    setState(() {
      _noticeSource = source;
      _noticeArgs = args;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = _palette(context);
    final lang = context.language;
    return ListenableBuilder(
      listenable: Listenable.merge([_account, _sync]),
      builder: (context, _) {
        final snapshot = _sync.snapshot;
        // لقطة حساب آخر لا تُعرض أبدًا وإن تأخر مسحها.
        final visibleSnapshot =
            snapshot != null && snapshot.userId == _account.user?.id
            ? snapshot
            : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.family_restroom, color: p.primary, size: 26),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      'عائلة الخادم (اختيارية)'.tr(lang),
                      style: TextStyle(
                        color: p.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: DsSpacing.sm),
            Text(
              'عائلة مستقلة على الخادم لأولياء الأمور والأبناء المرتبطين بحسابات، بأفعال صريحة فقط. عائلتك المحلية على هذا الجهاز لا تُرفع أبدًا من هنا، وتقدم أي طفل لا يُشارك إلا بموافقة صريحة مسجلة يمكن إلغاؤها وحذف ملخصها في أي وقت.'
                  .tr(lang),
              style: TextStyle(color: p.muted, height: 1.6),
            ),
            const SizedBox(height: DsSpacing.md),
            if (_account.status == AccountStatus.notConfigured ||
                !_sync.isConfigured)
              _notice(
                p,
                Icons.info_outline,
                FamilySyncErrorKind.notConfigured.messageFor(lang),
              )
            else if (!_account.isSignedIn)
              _notice(
                p,
                Icons.lock_outline,
                FamilySyncErrorKind.notSignedIn.messageFor(lang),
              )
            else ...[
              if (_sync.isBusy)
                Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: p.primary,
                      ),
                    ),
                    const SizedBox(width: DsSpacing.md),
                    Expanded(
                      child: LiveRegionText(
                        'جارٍ تنفيذ فعل العائلة على الخادم…'.tr(lang),
                        style: TextStyle(color: p.muted, height: 1.6),
                      ),
                    ),
                  ],
                ),
              if (_noticeSource != null) ...[
                const SizedBox(height: DsSpacing.sm),
                _notice(
                  p,
                  Icons.check_circle_outline,
                  _noticeSource!.trf(lang, _noticeArgs),
                ),
              ],
              if (_sync.lastError != null) ...[
                const SizedBox(height: DsSpacing.sm),
                _notice(
                  p,
                  Icons.error_outline,
                  _sync.lastError!.messageFor(lang),
                ),
              ],
              if (visibleSnapshot != null &&
                  !visibleSnapshot.consentAvailable) ...[
                const SizedBox(height: DsSpacing.sm),
                _notice(
                  p,
                  Icons.shield_outlined,
                  FamilySyncErrorKind.consentUnavailable.messageFor(lang),
                ),
              ],
              if (_sync.snapshotStale && visibleSnapshot != null) ...[
                const SizedBox(height: DsSpacing.sm),
                _notice(
                  p,
                  Icons.warning_amber_outlined,
                  'القائمة المعروضة قديمة لأن إعادة تحميلها فشلت؛ حدّثها قبل أي فعل جديد.'
                      .tr(lang),
                ),
              ],
              const SizedBox(height: DsSpacing.md),
              Wrap(
                spacing: DsSpacing.sm,
                runSpacing: DsSpacing.sm,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('family-sync-load'),
                    onPressed: _actionsEnabled
                        ? () async {
                            if (await _sync.load()) {
                              _setNotice('حُمّلت عائلاتك من الخادم.');
                            }
                          }
                        : null,
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: Text(
                      (visibleSnapshot == null
                              ? 'تحميل عائلاتي من الخادم'
                              : 'تحديث القائمة')
                          .tr(lang),
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('family-sync-create'),
                    onPressed: _actionsEnabled
                        ? () => _createFamilyDialog(p)
                        : null,
                    icon: const Icon(Icons.group_add_outlined),
                    label: Text('إنشاء عائلة خادمية'.tr(lang)),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('family-sync-accept'),
                    onPressed: _actionsEnabled
                        ? () => _acceptInviteDialog(p)
                        : null,
                    icon: const Icon(Icons.mail_outline),
                    label: Text('قبول دعوة'.tr(lang)),
                  ),
                ],
              ),
              if (visibleSnapshot != null) ...[
                const SizedBox(height: DsSpacing.lg),
                if (visibleSnapshot.families.isEmpty)
                  Text(
                    'لا عائلات خادمية لهذا الحساب بعد. أنشئ عائلة أو اقبل دعوة ولي أمر.'
                        .tr(lang),
                    style: TextStyle(color: p.muted, height: 1.6),
                  ),
                for (final view in visibleSnapshot.families)
                  _familyCard(p, view, visibleSnapshot),
              ],
            ],
          ],
        );
      },
    );
  }

  Widget _notice(FamilySyncPalette p, IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.all(DsSpacing.md),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(DsRadius.sm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: p.accent, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: LiveRegionText(
              text,
              style: TextStyle(color: p.text, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }

  Widget _familyCard(
    FamilySyncPalette p,
    ServerFamilyView view,
    FamilySnapshot snapshot,
  ) {
    final lang = context.language;
    return Card(
      color: p.surface,
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      view.family.name,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                Chip(
                  avatar: Icon(
                    view.iAmGuardian
                        ? Icons.shield_outlined
                        : Icons.child_care_outlined,
                    size: 18,
                  ),
                  label: Text(
                    (view.iAmGuardian ? 'أنت ولي أمر' : 'أنت ابن/ابنة').tr(
                      lang,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: DsSpacing.sm),
            Wrap(
              spacing: DsSpacing.xs,
              runSpacing: DsSpacing.xs,
              children: [
                if (view.iAmGuardian) ...[
                  TextButton.icon(
                    onPressed: _actionsEnabled
                        ? () => _renameFamilyDialog(p, view)
                        : null,
                    icon: const Icon(Icons.edit_outlined),
                    label: Text('إعادة تسمية'.tr(lang)),
                  ),
                  TextButton.icon(
                    onPressed: _actionsEnabled
                        ? () => _addManagedChildDialog(p, view)
                        : null,
                    icon: const Icon(Icons.person_add_alt_1_outlined),
                    label: Text('إضافة طفل بلا حساب'.tr(lang)),
                  ),
                  TextButton.icon(
                    onPressed: _actionsEnabled
                        ? () => _createInviteDialog(p, view)
                        : null,
                    icon: const Icon(Icons.mark_email_unread_outlined),
                    label: Text('دعوة بحساب'.tr(lang)),
                  ),
                ],
                TextButton.icon(
                  onPressed: _actionsEnabled
                      ? () => _leaveFamily(p, view)
                      : null,
                  icon: const Icon(Icons.logout_outlined),
                  label: Text('مغادرة العائلة'.tr(lang)),
                ),
                if (view.iAmGuardian)
                  TextButton.icon(
                    onPressed: _actionsEnabled
                        ? () => _deleteFamilyDialog(p, view)
                        : null,
                    icon: const Icon(Icons.delete_forever_outlined),
                    label: Text('حذف العائلة'.tr(lang)),
                  ),
              ],
            ),
            const Divider(height: 24),
            for (final member in view.members)
              _memberTile(p, view, member, snapshot),
            if (view.iAmGuardian && view.invites.isNotEmpty) ...[
              const Divider(height: 24),
              Text(
                'الدعوات القائمة'.tr(lang),
                style: TextStyle(color: p.text, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              for (final invite in view.invites) _inviteTile(p, view, invite),
            ],
          ],
        ),
      ),
    );
  }

  Widget _memberTile(
    FamilySyncPalette p,
    ServerFamilyView view,
    ServerFamilyMember member,
    FamilySnapshot snapshot,
  ) {
    final lang = context.language;
    final summary = view.progressByMemberId[member.id];
    final consent = view.consentByMemberId[member.id];
    final status = view.consentStatusOf(
      member,
      consentAvailable: snapshot.consentAvailable,
    );
    final kindLabel = member.isGuardian
        ? 'ولي أمر'.tr(lang)
        : member.isGuardianManagedChild
        ? 'طفل يديره ولي أمر (بلا حساب)'.tr(lang)
        : 'طفل مرتبط بحساب'.tr(lang);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: p.primary,
                foregroundColor: p.surface,
                child: Icon(
                  member.isGuardian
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
                      member.isMe
                          ? '{0} (أنت)'.trf(lang, [member.displayName])
                          : member.displayName,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '$kindLabel'
                      '${member.ageYears != null ? ' • ${'{0} سنة'.trf(lang, [member.ageYears])}' : ''}',
                      style: TextStyle(color: p.muted),
                    ),
                  ],
                ),
              ),
              _memberActionsMenu(p, view, member, snapshot),
            ],
          ),
          const SizedBox(height: 6),
          // ملخص طفل بلا موافقة نشطة (صف سابق لتفعيل الموافقة
          // خادميًا مثلًا) لا يُعرض لغير صاحب المقعد ولو وصل في
          // اللقطة: الموافقة شرط العرض كما هي شرط الدفع، وصاحب
          // المقعد وحده يرى ملخصه هو. حذف الصف يبقى متاحًا من
          // قائمة الإجراءات.
          if (summary != null &&
              member.isChild &&
              !member.isMe &&
              status != ConsentStatus.active)
            Text(
              'ملخص موجود على الخادم لكنه محجوب حتى تفعيل موافقة مشاركة نشطة.'
                  .tr(lang),
              style: TextStyle(color: p.muted),
            )
          else if (summary != null)
            Text(
              'محفوظ: {0} آية ({1}٪ من المصحف) • ورد اليوم: {2}/{3} آية • نقاط: {4}'
                  .trf(lang, [
                    summary.progress.memorizedAyahs,
                    (summary.progress.memorizedFraction * 100).toStringAsFixed(
                      1,
                    ),
                    summary.progress.wirdDoneAyahs,
                    summary.progress.wirdTargetAyahs,
                    summary.progress.points,
                  ]),
              style: TextStyle(color: p.text, height: 1.5),
            )
          else
            Text(
              'لا ملخص تقدم مشارك على الخادم.'.tr(lang),
              style: TextStyle(color: p.muted),
            ),
          if (member.isChild) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(
                  switch (status) {
                    ConsentStatus.active => Icons.verified_user_outlined,
                    ConsentStatus.pendingGuardianConfirmation =>
                      Icons.hourglass_top_outlined,
                    ConsentStatus.notGranted => Icons.block_outlined,
                    ConsentStatus.unavailable => Icons.shield_outlined,
                  },
                  size: 18,
                  color: p.accent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(switch (status) {
                    ConsentStatus.active => 'موافقة مشاركة نشطة منذ {0}'.trf(
                      lang,
                      [_formatDate(consent!.grantedAt, lang)],
                    ),
                    ConsentStatus.pendingGuardianConfirmation =>
                      'بانتظار تأكيد ولي الأمر بعد منح صاحب المقعد'.tr(lang),
                    ConsentStatus.notGranted =>
                      'لا موافقة مشاركة: تقدم هذا الطفل لا يُرفع'.tr(lang),
                    ConsentStatus.unavailable =>
                      'الموافقة غير مفعّلة خادميًا بعد: لا مشاركة'.tr(lang),
                  }, style: TextStyle(color: p.muted)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _inviteTile(
    FamilySyncPalette p,
    ServerFamilyView view,
    FamilyInviteInfo invite,
  ) {
    final lang = context.language;
    final usable = invite.isUsableAt(DateTime.now());
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.mark_email_unread_outlined, color: p.accent),
      title: Text(
        (invite.role == FamilyRole.guardian
                ? 'دعوة بدور ولي أمر'
                : 'دعوة بدور ابن/ابنة')
            .tr(lang),
        style: TextStyle(color: p.text),
      ),
      subtitle: Text(
        (usable
                ? 'صالحة حتى {0} • استخدام واحد'
                : 'منتهية أو مستخدمة • انتهت {0}')
            .trf(lang, [_formatDate(invite.expiresAt, lang)]),
        style: TextStyle(color: p.muted),
      ),
      trailing: IconButton(
        tooltip: 'إلغاء الدعوة'.tr(lang),
        icon: const Icon(Icons.cancel_outlined),
        onPressed: _actionsEnabled
            ? () async {
                final confirmed = await _confirmDialog(
                  p,
                  title: 'إلغاء هذه الدعوة؟',
                  body: 'سيتوقف كودها عن العمل فورًا ولا يستطيع أحد الانضمام به. يمكنك إنشاء دعوة جديدة عند الحاجة.',
                  confirmLabel: 'إلغاء الدعوة',
                );
                if (confirmed &&
                    await _sync.revokeInvite(inviteId: invite.id)) {
                  _setNotice('أُلغيت الدعوة.');
                }
              }
            : null,
      ),
    );
  }

  Widget _memberActionsMenu(
    FamilySyncPalette p,
    ServerFamilyView view,
    ServerFamilyMember member,
    FamilySnapshot snapshot,
  ) {
    final lang = context.language;
    final consent = view.consentByMemberId[member.id];
    final status = view.consentStatusOf(
      member,
      consentAvailable: snapshot.consentAvailable,
    );
    final summary = view.progressByMemberId[member.id];
    final items = <PopupMenuEntry<String>>[
      if (snapshot.consentAvailable &&
          consent == null &&
          canGrantConsent(
            member: member,
            iAmGuardianOfFamily: view.iAmGuardian,
          ))
        PopupMenuItem(
          value: 'grant',
          child: Text('منح موافقة مشاركة التقدم'.tr(lang)),
        ),
      if (snapshot.consentAvailable &&
          canConfirmConsent(
            member: member,
            consent: consent,
            iAmGuardianOfFamily: view.iAmGuardian,
          ))
        PopupMenuItem(
          value: 'confirm',
          child: Text('تأكيد موافقة ولي الأمر'.tr(lang)),
        ),
      if (snapshot.consentAvailable &&
          canRevokeConsent(
            member: member,
            consent: consent,
            iAmGuardianOfFamily: view.iAmGuardian,
          ))
        PopupMenuItem(
          value: 'revoke',
          child: Text('إلغاء الموافقة وحذف الملخص'.tr(lang)),
        ),
      if ((member.isChild &&
              status == ConsentStatus.active &&
              (view.iAmGuardian || member.isMe)) ||
          (member.isGuardian && member.isMe))
        PopupMenuItem(
          value: 'push',
          child: Text('تحديث الملخص المشارك'.tr(lang)),
        ),
      if (summary != null && (view.iAmGuardian || member.isMe))
        PopupMenuItem(
          value: 'deleteProgress',
          child: Text('حذف الملخص من الخادم'.tr(lang)),
        ),
      if (view.iAmGuardian)
        PopupMenuItem(value: 'edit', child: Text('تعديل الاسم/العمر'.tr(lang))),
      if (view.iAmGuardian &&
          member.isLinkedChild &&
          (member.ageYears == null || member.ageYears! >= kFamilyAdultAgeYears))
        PopupMenuItem(
          value: 'promote',
          child: Text('ترقية إلى ولي أمر'.tr(lang)),
        ),
      if (view.iAmGuardian && member.isGuardian)
        PopupMenuItem(
          value: 'demote',
          child: Text('خفض إلى ابن/ابنة'.tr(lang)),
        ),
      if (view.iAmGuardian && member.isLinkedChild)
        PopupMenuItem(value: 'unlink', child: Text('فك ربط الحساب'.tr(lang))),
      if (view.iAmGuardian && !member.isMe)
        PopupMenuItem(
          value: 'remove',
          child: Text('إزالة من العائلة'.tr(lang)),
        ),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    return PopupMenuButton<String>(
      key: ValueKey('family-sync-member-actions-${member.id}'),
      tooltip: 'إجراءات {0}'.trf(lang, [member.displayName]),
      enabled: _actionsEnabled,
      itemBuilder: (context) => items,
      onSelected: (action) async {
        switch (action) {
          case 'grant':
            await _grantConsentDialog(p, view, member);
          case 'confirm':
            final confirmed = await _confirmDialog(
              p,
              title: 'تأكيد موافقة ولي الأمر؟',
              body: 'منح صاحب المقعد موافقته على مشاركة ملخص تقدمه (آيات محفوظة وورد ونقاط فقط) مع أولياء أمور هذه العائلة. تأكيدك كولي أمر يفعّل المشاركة، ويمكن إلغاؤها وحذف الملخص في أي وقت.',
              confirmLabel: 'تأكيد الموافقة',
            );
            if (confirmed &&
                await _sync.confirmConsent(view: view, member: member)) {
              _setNotice('فُعّلت موافقة مشاركة التقدم.');
            }
          case 'revoke':
            final confirmed = await _confirmDialog(
              p,
              title: 'إلغاء الموافقة وحذف الملخص؟',
              body: 'ستتوقف مشاركة تقدم هذا الطفل فورًا ويُحذف ملخصه من الخادم نهائيًا. البيانات المحلية على الأجهزة لا تُمس، ويمكن منح موافقة جديدة لاحقًا.',
              confirmLabel: 'إلغاء وحذف',
              destructive: true,
            );
            if (confirmed &&
                await _sync.revokeConsent(view: view, member: member)) {
              _setNotice('أُلغيت الموافقة وحُذف الملخص من الخادم.');
            }
          case 'push':
            await _pushProgressDialog(p, view, member);
          case 'deleteProgress':
            final confirmed = await _confirmDialog(
              p,
              title: 'حذف الملخص من الخادم؟',
              body: 'سيُحذف ملخص التقدم المشارك لهذا العضو من الخادم، وتبقى الموافقة كما هي فيمكن دفع ملخص جديد لاحقًا. البيانات المحلية لا تُمس.',
              confirmLabel: 'حذف الملخص',
              destructive: true,
            );
            if (confirmed &&
                await _sync.deleteProgress(view: view, member: member)) {
              _setNotice('حُذف الملخص من الخادم.');
            }
          case 'edit':
            await _editMemberDialog(p, view, member);
          case 'promote':
            final confirmed = await _confirmDialog(
              p,
              title: 'ترقية إلى ولي أمر؟',
              body: 'سيصبح هذا الحساب ولي أمر في العائلة: يرى ملخصات الأبناء المشاركة بموافقة، ويدير الأعضاء والدعوات. لا ترقية إلا لحساب تثق به تمامًا.',
              confirmLabel: 'ترقية',
            );
            if (confirmed &&
                await _sync.updateMember(
                  member: member,
                  role: FamilyRole.guardian,
                )) {
              _setNotice('رُقّي العضو إلى ولي أمر.');
            }
          case 'demote':
            final confirmed = await _confirmDialog(
              p,
              title: 'خفض إلى ابن/ابنة؟',
              body: 'سيفقد هذا الحساب صلاحيات ولي الأمر، ويُحذف ملخص تقدمه المشارك وموافقته إن وجدت لأن أساس المشاركة تغيّر. آخر ولي أمر لا يُخفَض.',
              confirmLabel: 'خفض الدور',
              destructive: true,
            );
            if (confirmed &&
                await _sync.updateMember(
                  member: member,
                  role: FamilyRole.child,
                )) {
              _setNotice('خُفض دور العضو إلى ابن/ابنة.');
            }
          case 'unlink':
            final confirmed = await _confirmDialog(
              p,
              title: 'فك ربط الحساب؟',
              body: 'سيصبح المقعد طفلًا يديره ولي أمر بلا حساب، وتُحذف موافقة المشاركة وملخص التقدم من الخادم لأن أساس الموافقة تغيّر. حساب الطفل وتقدمه الشخصي لا يُمسّان.',
              confirmLabel: 'فك الربط',
              destructive: true,
            );
            if (confirmed && await _sync.unlinkMember(memberId: member.id)) {
              _setNotice('فُك ربط الحساب عن المقعد.');
            }
          case 'remove':
            final confirmed = await _confirmDialog(
              p,
              title: 'إزالة من العائلة؟',
              body: 'سيُحذف مقعد هذا العضو وملخص تقدمه وموافقته من الخادم نهائيًا. إن كان مرتبطًا بحساب بقي حسابه وتقدمه الشخصي كما هما خارج العائلة.',
              confirmLabel: 'إزالة العضو',
              destructive: true,
            );
            if (confirmed && await _sync.removeMember(memberId: member.id)) {
              _setNotice('أُزيل العضو من العائلة.');
            }
        }
      },
    );
  }

  Future<void> _leaveFamily(FamilySyncPalette p, ServerFamilyView view) async {
    final confirmed = await _confirmDialog(
      p,
      title: 'مغادرة هذه العائلة؟',
      body: view.iAmGuardian
          ? 'ستفقد صلاحيات ولي الأمر في هذه العائلة. إن كنت آخر ولي أمر فلن تتم المغادرة: ادعُ ولي أمر آخر أولًا أو احذف العائلة. حسابك وتقدمك الشخصي لا يُمسّان.'
          : 'سيُحذف مقعدك وملخص تقدمك المشارك وموافقتك من هذه العائلة نهائيًا. حسابك وتقدمك الشخصي على جهازك لا يُمسّان.',
      confirmLabel: 'مغادرة',
      destructive: true,
    );
    if (confirmed && await _sync.removeMember(memberId: view.mySeat.id)) {
      _setNotice('غادرت العائلة.');
    }
  }

  /// حوار تأكيد موحد؛ النصوص عربية مصدرية تُترجم عند العرض.
  Future<bool> _confirmDialog(
    FamilySyncPalette p, {
    required String title,
    required String body,
    required String confirmLabel,
    bool destructive = false,
  }) async {
    final lang = context.language;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: lang.textDirection,
        child: AlertDialog(
          title: Semantics(header: true, child: Text(title.tr(lang))),
          content: Text(body.tr(lang), style: const TextStyle(height: 1.6)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('إلغاء'.tr(lang)),
            ),
            FilledButton(
              key: const ValueKey('family-sync-confirm'),
              style: destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: Theme.of(dialogContext)
                          .colorScheme
                          .error,
                    )
                  : null,
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(confirmLabel.tr(lang)),
            ),
          ],
        ),
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _createFamilyDialog(FamilySyncPalette p) async {
    final lang = context.language;
    _familyNameController.clear();
    _displayNameController.clear();
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: lang.textDirection,
          child: AlertDialog(
            title: Semantics(
              header: true,
              child: Text('إنشاء عائلة خادمية'.tr(lang)),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'ستصبح ولي أمر هذه العائلة. لا يُرفع أي تقدم طفل عند الإنشاء؛ المشاركة لاحقًا بموافقة صريحة لكل طفل.'
                        .tr(lang),
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    key: const ValueKey('family-sync-family-name'),
                    controller: _familyNameController,
                    maxLength: kFamilyNameMaxLength,
                    decoration: InputDecoration(
                      labelText: 'اسم العائلة'.tr(lang),
                    ),
                  ),
                  TextField(
                    controller: _displayNameController,
                    maxLength: kFamilyMemberNameMaxLength,
                    decoration: InputDecoration(
                      labelText: 'اسمك في العائلة (اختياري)'.tr(lang),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: DsSpacing.sm),
                    LiveRegionText(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text('إلغاء'.tr(lang)),
              ),
              FilledButton(
                key: const ValueKey('family-sync-create-submit'),
                onPressed: () async {
                  if (validateFamilyInputName(
                        _familyNameController.text,
                        maxLength: kFamilyNameMaxLength,
                      ) ==
                      null) {
                    setDialogState(
                      () =>
                          error = 'اسم العائلة مطلوب ضمن الحد الموضح.'.tr(lang),
                    );
                    return;
                  }
                  final display = _displayNameController.text.trim();
                  Navigator.of(dialogContext).pop();
                  if (await _sync.createFamily(
                    name: _familyNameController.text,
                    displayName: display.isEmpty ? null : display,
                  )) {
                    _setNotice('أُنشئت العائلة الخادمية.');
                  }
                },
                child: Text('إنشاء العائلة'.tr(lang)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _acceptInviteDialog(FamilySyncPalette p) async {
    final lang = context.language;
    _codeController.clear();
    _displayNameController.clear();
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: lang.textDirection,
          child: AlertDialog(
            title: Semantics(
              header: true,
              child: Text('قبول دعوة عائلة'.tr(lang)),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'قبول الدعوة انضمام إلى العائلة فقط، وليس موافقة على مشاركة تقدمك. لن يُشارك ملخص تقدمك إلا بموافقة صريحة منفصلة منك، ويمكنك مغادرة العائلة في أي وقت.'
                        .tr(lang),
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    key: const ValueKey('family-sync-invite-code'),
                    controller: _codeController,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: 'كود الدعوة'.tr(lang),
                    ),
                  ),
                  TextField(
                    controller: _displayNameController,
                    maxLength: kFamilyMemberNameMaxLength,
                    decoration: InputDecoration(
                      labelText: 'اسمك في العائلة (اختياري)'.tr(lang),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: DsSpacing.sm),
                    LiveRegionText(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  _codeController.clear();
                  Navigator.of(dialogContext).pop();
                },
                child: Text('إلغاء'.tr(lang)),
              ),
              FilledButton(
                key: const ValueKey('family-sync-accept-submit'),
                onPressed: () async {
                  final code = _codeController.text;
                  if (!isPlausibleInviteCode(code)) {
                    setDialogState(
                      () => error = FamilySyncErrorKind.invalidInvite
                          .messageFor(lang),
                    );
                    return;
                  }
                  final display = _displayNameController.text.trim();
                  Navigator.of(dialogContext).pop();
                  final ok = await _sync.acceptInvite(
                    code: code,
                    displayName: display.isEmpty ? null : display,
                  );
                  _codeController.clear();
                  if (ok) {
                    _setNotice(
                      'انضممت إلى العائلة. تقدمك غير مشارك حتى تمنح موافقة صريحة.',
                    );
                  }
                },
                child: Text('انضمام'.tr(lang)),
              ),
            ],
          ),
        ),
      ),
    );
    _codeController.clear();
  }

  Future<void> _renameFamilyDialog(
    FamilySyncPalette p,
    ServerFamilyView view,
  ) async {
    final lang = context.language;
    _familyNameController.text = view.family.name;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: lang.textDirection,
        child: AlertDialog(
          title: Semantics(
            header: true,
            child: Text('إعادة تسمية العائلة'.tr(lang)),
          ),
          content: TextField(
            controller: _familyNameController,
            maxLength: kFamilyNameMaxLength,
            decoration: InputDecoration(labelText: 'اسم العائلة'.tr(lang)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('إلغاء'.tr(lang)),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                if (await _sync.renameFamily(
                  familyId: view.family.id,
                  name: _familyNameController.text,
                )) {
                  _setNotice('أُعيدت تسمية العائلة.');
                }
              },
              child: Text('حفظ'.tr(lang)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteFamilyDialog(
    FamilySyncPalette p,
    ServerFamilyView view,
  ) async {
    final lang = context.language;
    _confirmNameController.clear();
    var matches = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: lang.textDirection,
          child: AlertDialog(
            title: Semantics(
              header: true,
              child: Text('حذف العائلة نهائيًا؟'.tr(lang)),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'سيُحذف من الخادم نهائيًا: العائلة وكل مقاعدها وملخصات تقدمها وموافقاتها ودعواتها. حسابات الأعضاء وتقدمهم الشخصي وبياناتهم المحلية لا تُمس. اكتب اسم العائلة للتأكيد.'
                        .tr(lang),
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    key: const ValueKey('family-sync-delete-name'),
                    controller: _confirmNameController,
                    decoration: InputDecoration(
                      labelText: 'اسم العائلة'.tr(lang),
                    ),
                    onChanged: (value) => setDialogState(
                      () => matches = value.trim() == view.family.name,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text('إلغاء'.tr(lang)),
              ),
              FilledButton(
                key: const ValueKey('family-sync-delete-submit'),
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: matches
                    ? () async {
                        Navigator.of(dialogContext).pop();
                        if (await _sync.deleteFamily(
                          familyId: view.family.id,
                        )) {
                          _setNotice('حُذفت العائلة من الخادم.');
                        }
                      }
                    : null,
                child: Text('حذف العائلة نهائيًا'.tr(lang)),
              ),
            ],
          ),
        ),
      ),
    );
    _confirmNameController.clear();
  }

  Future<void> _addManagedChildDialog(
    FamilySyncPalette p,
    ServerFamilyView view,
  ) async {
    final lang = context.language;
    _memberNameController.clear();
    _ageController.clear();
    var attested = false;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: lang.textDirection,
          child: AlertDialog(
            title: Semantics(
              header: true,
              child: Text('إضافة طفل بلا حساب'.tr(lang)),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'مقعد لطفل قاصر تديره أنت بلا حساب له. إضافة المقعد وحدها لا ترفع أي تقدم؛ المشاركة بعدها بموافقة صريحة منفصلة. البالغ ينضم بدعوة بحسابه ويوافق بنفسه.'
                        .tr(lang),
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    key: const ValueKey('family-sync-child-name'),
                    controller: _memberNameController,
                    maxLength: kFamilyMemberNameMaxLength,
                    decoration: InputDecoration(
                      labelText: 'اسم الطفل'.tr(lang),
                    ),
                  ),
                  TextField(
                    controller: _ageController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'العمر (اختياري)'.tr(lang),
                    ),
                  ),
                  CheckboxListTile(
                    key: const ValueKey('family-sync-child-attest'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: attested,
                    onChanged: (value) =>
                        setDialogState(() => attested = value ?? false),
                    title: Text(
                      'أنا ولي أمر هذا الطفل القاصر، وأضيفه بموافقتي كولي أمره.'
                          .tr(lang),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: DsSpacing.sm),
                    LiveRegionText(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text('إلغاء'.tr(lang)),
              ),
              FilledButton(
                key: const ValueKey('family-sync-child-submit'),
                onPressed: attested
                    ? () async {
                        final ageText = _ageController.text.trim();
                        final age = ageText.isEmpty
                            ? null
                            : parseLocalizedInt(ageText);
                        if (validateFamilyInputName(
                                  _memberNameController.text,
                                  maxLength: kFamilyMemberNameMaxLength,
                                ) ==
                                null ||
                            (ageText.isNotEmpty && age == null) ||
                            !isValidFamilyAge(age) ||
                            (age != null && age >= kFamilyAdultAgeYears)) {
                          setDialogState(
                            () => error = 'تحقق من اسم الطفل وعمره: قاصر دون ١٨ إن ذُكر العمر.'
                                .tr(lang),
                          );
                          return;
                        }
                        Navigator.of(dialogContext).pop();
                        if (await _sync.addManagedChild(
                          familyId: view.family.id,
                          displayName: _memberNameController.text,
                          ageYears: age,
                        )) {
                          _setNotice(
                            'أُضيف مقعد الطفل. تقدمه غير مشارك حتى تمنح موافقة صريحة.',
                          );
                        }
                      }
                    : null,
                child: Text('إضافة الطفل'.tr(lang)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editMemberDialog(
    FamilySyncPalette p,
    ServerFamilyView view,
    ServerFamilyMember member,
  ) async {
    final lang = context.language;
    _memberNameController.text = member.displayName;
    _ageController.text = member.ageYears?.toString() ?? '';
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: lang.textDirection,
          child: AlertDialog(
            title: Semantics(
              header: true,
              child: Text('تعديل الاسم/العمر'.tr(lang)),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'تغيير العمر قد يغيّر أساس موافقة المشاركة فيحذف الخادم الموافقة أو الملخص حمايةً للطفل، ويلزم منح جديد صريح عند الحاجة.'
                        .tr(lang),
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    controller: _memberNameController,
                    maxLength: kFamilyMemberNameMaxLength,
                    decoration: InputDecoration(labelText: 'الاسم'.tr(lang)),
                  ),
                  TextField(
                    controller: _ageController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'العمر (اختياري)'.tr(lang),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: DsSpacing.sm),
                    LiveRegionText(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text('إلغاء'.tr(lang)),
              ),
              FilledButton(
                onPressed: () async {
                  final ageText = _ageController.text.trim();
                  final age = ageText.isEmpty
                      ? null
                      : parseLocalizedInt(ageText);
                  if (validateFamilyInputName(
                            _memberNameController.text,
                            maxLength: kFamilyMemberNameMaxLength,
                          ) ==
                          null ||
                      (ageText.isNotEmpty && age == null) ||
                      !isValidFamilyAge(age)) {
                    setDialogState(
                      () => error = 'تحقق من الاسم والعمر ضمن الحدود الموضحة.'
                          .tr(lang),
                    );
                    return;
                  }
                  Navigator.of(dialogContext).pop();
                  if (await _sync.updateMember(
                    member: member,
                    displayName: _memberNameController.text,
                    ageYears: age,
                    clearAge: age == null,
                  )) {
                    _setNotice('حُدّث العضو.');
                  }
                },
                child: Text('حفظ'.tr(lang)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _createInviteDialog(
    FamilySyncPalette p,
    ServerFamilyView view,
  ) async {
    final lang = context.language;
    var role = FamilyRole.child;
    var validFor = const Duration(hours: 48);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: lang.textDirection,
          child: AlertDialog(
            title: Semantics(header: true, child: Text('دعوة بحساب'.tr(lang))),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'كود أحادي الاستخدام ينضم به حساب واحد بالدور المختار. من يملك الكود يستطيع الانضمام حتى انتهائه، فشاركه مع صاحبه فقط. الانضمام لا يشارك تقدم المنضم؛ الموافقة خطوة منفصلة منه.'
                        .tr(lang),
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  RadioGroup<FamilyRole>(
                    groupValue: role,
                    onChanged: (value) =>
                        setDialogState(() => role = value ?? role),
                    child: Column(
                      children: [
                        RadioListTile<FamilyRole>(
                          contentPadding: EdgeInsets.zero,
                          value: FamilyRole.child,
                          title: Text('ابن/ابنة'.tr(lang)),
                        ),
                        RadioListTile<FamilyRole>(
                          contentPadding: EdgeInsets.zero,
                          value: FamilyRole.guardian,
                          title: Text('ولي أمر'.tr(lang)),
                          subtitle: Text(
                            'حساس ككلمة مرور: يرى ملخصات الأبناء المشاركة ويدير العائلة.'
                                .tr(lang),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: DsSpacing.sm),
                  DropdownButtonFormField<Duration>(
                    initialValue: validFor,
                    decoration: InputDecoration(
                      labelText: 'صلاحية الكود'.tr(lang),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: const Duration(hours: 24),
                        child: Text('٢٤ ساعة'.tr(lang)),
                      ),
                      DropdownMenuItem(
                        value: const Duration(hours: 48),
                        child: Text('٤٨ ساعة'.tr(lang)),
                      ),
                      DropdownMenuItem(
                        value: const Duration(days: 7),
                        child: Text('٧ أيام'.tr(lang)),
                      ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => validFor = value ?? validFor),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text('إلغاء'.tr(lang)),
              ),
              FilledButton(
                key: const ValueKey('family-sync-invite-submit'),
                onPressed: () async {
                  Navigator.of(dialogContext).pop();
                  final code = await _sync.createInvite(
                    familyId: view.family.id,
                    role: role,
                    validFor: validFor,
                  );
                  if (code != null && mounted) {
                    await _showInviteCodeDialog(p, code);
                  }
                },
                child: Text('إنشاء الكود'.tr(lang)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showInviteCodeDialog(FamilySyncPalette p, String code) async {
    final lang = context.language;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Directionality(
        textDirection: lang.textDirection,
        child: AlertDialog(
          title: Semantics(header: true, child: Text('كود الدعوة'.tr(lang))),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'يُعرض هذا الكود مرة واحدة ولا يُحفظ على الجهاز. شاركه مع صاحب الدعوة فقط، وألغِ الدعوة من القائمة إن وصل لغيره.'
                      .tr(lang),
                  style: const TextStyle(height: 1.6),
                ),
                const SizedBox(height: DsSpacing.md),
                SelectableText(
                  code,
                  key: const ValueKey('family-sync-invite-code-shown'),
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 15),
                ),
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (dialogContext.mounted) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(content: Text('نُسخ الكود.'.tr(lang))),
                  );
                }
              },
              icon: const Icon(Icons.copy_outlined),
              label: Text('نسخ الكود'.tr(lang)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('تم'.tr(lang)),
            ),
          ],
        ),
      ),
    );
  }

  /// حوار منح الموافقة: نص صريح وخانة تأكيد إلزامية. صياغتان:
  /// ولي أمر عن طفل مُدار، وصاحب مقعد مرتبط عن نفسه.
  Future<void> _grantConsentDialog(
    FamilySyncPalette p,
    ServerFamilyView view,
    ServerFamilyMember member,
  ) async {
    final lang = context.language;
    var agreed = false;
    final managed = member.isGuardianManagedChild;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: lang.textDirection,
          child: AlertDialog(
            title: Semantics(
              header: true,
              child: Text('موافقة مشاركة تقدم الطفل'.tr(lang)),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    (managed
                            ? 'بصفتك ولي أمر {0}، ستمنح موافقة صريحة على مشاركة ملخص تقدمه مع أولياء أمور هذه العائلة على الخادم.'
                            : 'ستمنح موافقة صريحة على مشاركة ملخص تقدمك مع أولياء أمور هذه العائلة على الخادم.')
                        .trf(lang, [member.displayName]),
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'يُشارك فقط: عدد الآيات المحفوظة، وهدف الورد ومنجزه، والنقاط. لا تُشارك الآيات المفصلة ولا التسجيلات ولا ملحوظات الأخطاء ولا الموقع، وتبقى بيانات الجهاز المحلية كما هي.'
                        .tr(lang),
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    (member.isLinkedChild && member.statesMinorAge
                            ? 'لأن العمر المذكور دون ١٨، لن تفعّل المشاركة إلا بعد تأكيد ولي أمر في العائلة أيضًا. ويمكن إلغاء الموافقة وحذف الملخص من الخادم في أي وقت.'
                            : 'يمكن إلغاء هذه الموافقة وحذف الملخص من الخادم في أي وقت، من صاحب المقعد أو أي ولي أمر في العائلة.')
                        .tr(lang),
                    style: const TextStyle(height: 1.6),
                  ),
                  CheckboxListTile(
                    key: const ValueKey('family-sync-consent-agree'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: agreed,
                    onChanged: (value) =>
                        setDialogState(() => agreed = value ?? false),
                    title: Text(
                      (managed
                              ? 'أنا ولي أمر هذا الطفل القاصر، وأوافق على مشاركة ملخص تقدمه كما هو موضح.'
                              : 'أفهم ما سيُشارك ولمن، وأوافق على مشاركة ملخص تقدمي كما هو موضح.')
                          .tr(lang),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text('إلغاء'.tr(lang)),
              ),
              FilledButton(
                key: const ValueKey('family-sync-consent-submit'),
                onPressed: agreed
                    ? () async {
                        Navigator.of(dialogContext).pop();
                        if (await _sync.grantConsent(
                          view: view,
                          member: member,
                        )) {
                          _setNotice(
                            member.isLinkedChild && member.statesMinorAge
                                ? 'سُجلت موافقتك وبانتظار تأكيد ولي الأمر.'
                                : 'سُجلت موافقة المشاركة. لم يُرفع تقدم بعد؛ ادفع الملخص بفعل صريح.',
                          );
                        }
                      }
                    : null,
                child: Text('منح الموافقة'.tr(lang)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pushProgressDialog(
    FamilySyncPalette p,
    ServerFamilyView view,
    ServerFamilyMember member,
  ) async {
    final lang = context.language;
    final current = view.progressByMemberId[member.id]?.progress;
    _memorizedController.text = '${current?.memorizedAyahs ?? 0}';
    _wirdTargetController.text = '${current?.wirdTargetAyahs ?? 0}';
    _wirdDoneController.text = '${current?.wirdDoneAyahs ?? 0}';
    _pointsController.text = '${current?.points ?? 0}';
    // مرتبط يدفع ملخصه: النقاط والهدف بيد ولي الأمر خادميًا،
    // فيبقيان كما هما ولا يُحرَّران هنا.
    final guardianControlledLocked = member.isLinkedChild && member.isMe;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: lang.textDirection,
          child: AlertDialog(
            title: Semantics(
              header: true,
              child: Text('تحديث الملخص المشارك'.tr(lang)),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'سيُرفع هذا الملخص فقط إلى الخادم ويراه أولياء أمور العائلة. أرقامك المحلية على الجهاز لا تتغير.'
                        .tr(lang),
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  _numberField(
                    _memorizedController,
                    'آيات محفوظة (٠–٦٢٣٦)'.tr(lang),
                  ),
                  _numberField(
                    _wirdTargetController,
                    'هدف ورد اليوم بالآيات'.tr(lang),
                    enabled: !guardianControlledLocked,
                  ),
                  _numberField(
                    _wirdDoneController,
                    'منجز ورد اليوم بالآيات'.tr(lang),
                  ),
                  _numberField(
                    _pointsController,
                    'نقاط تشجيعية'.tr(lang),
                    enabled: !guardianControlledLocked,
                  ),
                  if (guardianControlledLocked) ...[
                    const SizedBox(height: DsSpacing.sm),
                    Text(
                      'النقاط وهدف الورد يضبطهما ولي الأمر، فيبقيان كما هما على الخادم.'
                          .tr(lang),
                      style: TextStyle(color: p.muted, height: 1.6),
                    ),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: DsSpacing.sm),
                    LiveRegionText(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text('إلغاء'.tr(lang)),
              ),
              FilledButton(
                key: const ValueKey('family-sync-push-submit'),
                onPressed: () async {
                  final memorized = parseLocalizedInt(
                    _memorizedController.text,
                  );
                  final target = parseLocalizedInt(_wirdTargetController.text);
                  final done = parseLocalizedInt(_wirdDoneController.text);
                  final points = parseLocalizedInt(_pointsController.text);
                  if (memorized == null ||
                      target == null ||
                      done == null ||
                      points == null) {
                    setDialogState(
                      () => error = 'كل الحقول أرقام ضمن الحدود الموضحة.'.tr(
                        lang,
                      ),
                    );
                    return;
                  }
                  final MemberProgress progress;
                  try {
                    progress = MemberProgress(
                      memorizedAyahs: memorized,
                      wirdTargetAyahs: target,
                      wirdDoneAyahs: done,
                      points: points,
                    );
                  } on ArgumentError {
                    setDialogState(
                      () => error = 'كل الحقول أرقام ضمن الحدود الموضحة.'.tr(
                        lang,
                      ),
                    );
                    return;
                  }
                  Navigator.of(dialogContext).pop();
                  if (await _sync.pushProgress(
                    view: view,
                    member: member,
                    progress: progress,
                  )) {
                    _setNotice('رُفع الملخص المشارك إلى الخادم.');
                  }
                },
                child: Text('رفع الملخص'.tr(lang)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _numberField(
    TextEditingController controller,
    String label, {
    bool enabled = true,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        enabled: enabled,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label),
      ),
    );
  }
}
