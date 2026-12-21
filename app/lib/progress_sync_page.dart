// SPDX-License-Identifier: AGPL-3.0-or-later
/// واجهة مزامنة تقدم الحساب الاختياري في «إصغاء» (المنطق في
/// progress_sync.dart، والحساب في account_auth.dart).
///
/// - زر صريح فقط: لا مزامنة عند فتح القسم ولا عند تسجيل الدخول
///   ولا في الخلفية. فتح القسم يقرأ حالة المزامنة المحلية وحدها
///   (بلا شبكة) لعرض آخر وقت ناجح أو اختلاف حساب/تلف حالة.
/// - حالات واضحة: غير مهيأ في البناء، غير مسجّل (الضيف كامل
///   والزر معطّل)، جاهز، جارٍ (الزر معطّل)، نجاح بوقت محلي
///   وعدّات فقط، فشل برسالة مصنّفة آمنة وزر إعادة محاولة.
/// - اختلاف حساب/تلف حالة محلية: لا إعادة محاولة عبثية؛ زر
///   إعادة ضبط خلف تأكيد يشرح أن تقدم الجهاز الحالي قد يُرفع
///   إلى الحساب الحالي عند أول مزامنة تالية، وأن إعادة الضبط
///   نفسها لا تحذف تقدمًا ولا ترسل شيئًا.
/// - لا أسرار في الواجهة: لا بريد هنا ولا توكن ولا معرّف حساب
///   ولا محتوى تقدم؛ عدّات علامات ووقت فقط. نتيجة/وقت حساب
///   سابق لا يظهران لحساب آخر على الجهاز نفسه.
/// - النطاق معلن قبل الضغط: آيات محفوظة وعلامات مرجعية وآخر
///   موضع قراءة وخطة حفظ منقّاة وإحصاءات نشاط يومية مجمّعة؛
///   العائلة وإعدادات التطبيق والأذكار وملحوظات الأخطاء
///   والتسجيلات وإشارات AI لا تُزامَن. فشل الخطة/الإحصاءات
///   وحده يظهر تعذّرًا جزئيًا معلنًا لا نجاحًا كاملًا صامتًا.
///
/// حدّ صريح: لم تُختبر المزامنة ضد Supabase حي والمخطط غير
/// مطبق على المشروع الحي بعد (docs/progress-sync.md)؛ الاختبارات
/// وهمية بالكامل. في بناء غير مهيأ تبقى الواجهة خاملة صراحةً.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart' show LiveRegionText;
import 'account_auth.dart';
import 'i18n.dart';
import 'progress_sync.dart';
import 'design_system.dart';

/// ألوان قسم المزامنة؛ تُبنى من Palette التطبيق عند الربط،
/// وإلا من ثيم Material الحالي (نفس أسلوب قسم الحساب).
class ProgressSyncPalette {
  const ProgressSyncPalette({
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
  });

  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;
}

/// رسالة فشل المزامنة الآمنة بلغة الواجهة. هذا النص وحده ما
/// يراه المستخدم؛ لا نص خادمي خام ولا تفاصيل داخلية أبدًا.
extension ProgressSyncErrorMessage on ProgressSyncErrorKind {
  String messageFor(AppLanguage language) => switch (this) {
    ProgressSyncErrorKind.notConfigured =>
      'المزامنة غير مهيأة في هذا البناء بعد؛ تقدمك على جهازك واستخدامك كضيف كامل.'
          .tr(language),
    ProgressSyncErrorKind.notSignedIn =>
      'سجّل الدخول أولًا لمزامنة تقدمك؛ استخدامك كضيف كامل وتقدمك على جهازك.'
          .tr(language),
    ProgressSyncErrorKind.accountMismatch =>
      'حالة المزامنة على هذا الجهاز مرتبطة بحساب آخر، فلم تُزامَن أي بيانات حمايةً لتقدمك. يمكنك إعادة ضبط حالة المزامنة بعد قراءة التنبيه.'
          .tr(language),
    ProgressSyncErrorKind.localSyncStateInvalid =>
      'حالة المزامنة المحفوظة على هذا الجهاز تالفة أو من إصدار غير معروف، فلم تُزامَن أي بيانات. يمكنك إعادة ضبطها بعد قراءة التنبيه؛ تقدمك المحلي لن يُحذف.'
          .tr(language),
    ProgressSyncErrorKind.network =>
      'تعذّر الوصول إلى خادم المزامنة؛ تحقق من الاتصال ثم أعد المحاولة. تقدمك المحلي كما هو.'
          .tr(language),
    ProgressSyncErrorKind.rateLimited =>
      'محاولات مزامنة كثيرة في وقت قصير؛ انتظر قليلًا ثم أعد المحاولة. تقدمك المحلي كما هو.'
          .tr(language),
    ProgressSyncErrorKind.unauthorized =>
      'انتهت جلستك أو رفضها الخادم؛ سجّل الدخول مجددًا ثم أعد المحاولة. تقدمك المحلي كما هو.'
          .tr(language),
    ProgressSyncErrorKind.server =>
      'حدث خطأ في خادم المزامنة؛ أعد المحاولة بعد قليل. تقدمك المحلي كما هو.'
          .tr(language),
    ProgressSyncErrorKind.invalidServerData =>
      'وصلت بيانات غير متوقعة من الخادم فرفضناها كاملة؛ تقدمك المحلي كما هو. أعد المحاولة لاحقًا.'
          .tr(language),
    ProgressSyncErrorKind.localStorage =>
      'تعذّر حفظ حالة المزامنة على هذا الجهاز؛ أعد المحاولة وستتقارب المزامنة بأمان دون فقدان تقدمك.'
          .tr(language),
    ProgressSyncErrorKind.planStatsUnavailable =>
      'مزامنة خطة الحفظ والإحصاءات غير مفعّلة على الخادم بعد؛ زومنت آياتك وموضعك فقط، وخطتك وإحصاءاتك على جهازك كما هي.'
          .tr(language),
    ProgressSyncErrorKind.localPlanInvalid =>
      'خطة الحفظ على هذا الجهاز تالفة أو من إصدار غير معروف، فلم تُزامَن ولم تُمسّ؛ زومنت آياتك وموضعك وإحصاءاتك.'
          .tr(language),
    ProgressSyncErrorKind.planTooLarge =>
      'خطة الحفظ على هذا الجهاز أكبر من حدّ المزامنة، فبقيت محلية كاملة ولم تُزامَن؛ زومنت آياتك وموضعك وإحصاءاتك.'
          .tr(language),
  };
}

/// وقت محلي مقروء `YYYY-MM-DD HH:MM` بلا حزمة تنسيق جديدة.
String formatSyncTime(DateTime time, AppLanguage language) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  // وسيط نصي في trf يمر حرفيًا، فأرقام الوقت بلغة الواجهة هنا.
  return language.digits(
    '${local.year}-${two(local.month)}-${two(local.day)} '
    '${two(local.hour)}:${two(local.minute)}',
  );
}

/// بطاقة مزامنة التقدم داخل قسم الحساب. المتحكمان محقونان
/// دائمًا من قسم الحساب (الحيّان نفسهما، لا نسخ ثانية تتنازع
/// توكن التحديث الدوّار) أو من الاختبارات الوهمية.
class ProgressSyncSection extends StatefulWidget {
  const ProgressSyncSection({
    super.key,
    required this.accountController,
    required this.syncController,
    this.palette,
  });

  final AccountController accountController;
  final ProgressSyncController syncController;
  final ProgressSyncPalette? palette;

  @override
  State<ProgressSyncSection> createState() => _ProgressSyncSectionState();
}

class _ProgressSyncSectionState extends State<ProgressSyncSection> {
  String? _seenUserId;
  bool _wasSignedIn = false;

  @override
  void initState() {
    super.initState();
    _seenUserId = widget.accountController.user?.id;
    _wasSignedIn = widget.accountController.isSignedIn;
    widget.accountController.addListener(_onAccountChanged);
    // قراءة محلية فقط عند الفتح وبحساب مسجّل؛ بلا حساب لا
    // نقرأ حتى حالة المزامنة، ولا شبكة هنا في أي حال.
    if (_wasSignedIn) {
      unawaited(
        widget.syncController.refreshStatus(expectedOwnerId: _seenUserId),
      );
    }
  }

  @override
  void didUpdateWidget(ProgressSyncSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.accountController, widget.accountController)) {
      oldWidget.accountController.removeListener(_onAccountChanged);
      widget.accountController.addListener(_onAccountChanged);
      _seenUserId = widget.accountController.user?.id;
      _wasSignedIn = widget.accountController.isSignedIn;
      if (_wasSignedIn) {
        unawaited(
          widget.syncController.refreshStatus(expectedOwnerId: _seenUserId),
        );
      }
    }
  }

  @override
  void dispose() {
    widget.accountController.removeListener(_onAccountChanged);
    super.dispose();
  }

  void _onAccountChanged() {
    final account = widget.accountController;
    final userId = account.user?.id;
    final signedIn = account.isSignedIn;
    if (userId != _seenUserId) {
      // تبدّل حساب (أو خروج/دخول): نتيجة ووقت السابق لا يظهران
      // للجديد، ثم تُقرأ الحالة المحلية لاكتشاف اختلاف الحساب
      // قبل أي ضغطة مزامنة.
      _seenUserId = userId;
      _wasSignedIn = signedIn;
      widget.syncController.clearTransientStatus();
      if (signedIn) {
        unawaited(widget.syncController.refreshStatus(expectedOwnerId: userId));
      }
      return;
    }
    if (signedIn && !_wasSignedIn) {
      // اكتملت استعادة الجلسة أو عملية حساب لنفس المستخدم.
      unawaited(widget.syncController.refreshStatus(expectedOwnerId: userId));
    }
    _wasSignedIn = signedIn;
  }

  ProgressSyncPalette _palette(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return widget.palette ??
        ProgressSyncPalette(
          primary: scheme.primary,
          accent: scheme.secondary,
          text: scheme.onSurface,
          muted: scheme.onSurfaceVariant,
        );
  }

  Future<void> _confirmReset() async {
    final lang = context.language;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: lang.textDirection,
        child: AlertDialog(
          key: const ValueKey('progress-sync-reset-dialog'),
          title: Semantics(
            header: true,
            child: Text('إعادة ضبط حالة المزامنة؟'.tr(lang)),
          ),
          content: Text(
            'لن يُحذف تقدمك على هذا الجهاز ولن تُرسل أي بيانات الآن. لكن عند أول مزامنة تالية سيُدمج تقدم هذا الجهاز الحالي مع حسابك الحالي وقد يُرفع إليه، فلا تتابع إن كان هذا التقدم يخص شخصًا آخر.'
                .tr(lang),
            style: const TextStyle(height: 1.6),
          ),
          actions: [
            TextButton(
              key: const ValueKey('progress-sync-reset-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('إلغاء'.tr(lang)),
            ),
            FilledButton(
              key: const ValueKey('progress-sync-reset-confirm'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('إعادة الضبط'.tr(lang)),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) {
      await widget.syncController.resetSyncState();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _palette(context);
    final lang = context.language;
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.accountController,
        widget.syncController,
      ]),
      builder: (context, _) {
        final account = widget.accountController;
        final sync = widget.syncController;
        final syncing = sync.isSyncing;
        final failed = sync.status == ProgressSyncStatus.failed;
        final error = sync.lastError;
        final needsReset =
            failed &&
            (error == ProgressSyncErrorKind.accountMismatch ||
                error == ProgressSyncErrorKind.localSyncStateInvalid);
        final canSync =
            account.isSignedIn && !account.isBusy && !syncing && !needsReset;

        final IconData statusIcon;
        final String statusText;
        var statusIsError = false;
        if (syncing) {
          statusIcon = Icons.sync_outlined;
          statusText = 'جارٍ مزامنة تقدمك… لا تغلق التطبيق حتى تنتهي.'.tr(lang);
        } else if (account.status == AccountStatus.notConfigured) {
          statusIcon = Icons.cloud_off_outlined;
          statusText = ProgressSyncErrorKind.notConfigured.messageFor(lang);
        } else if (account.status == AccountStatus.restoring) {
          statusIcon = Icons.hourglass_empty_outlined;
          statusText = 'جارٍ التحقق من جلستك قبل إتاحة المزامنة…'.tr(lang);
        } else if (account.isBusy) {
          statusIcon = Icons.hourglass_empty_outlined;
          statusText = 'جارٍ تنفيذ عملية حساب…'.tr(lang);
        } else if (!account.isSignedIn) {
          statusIcon = Icons.person_outline;
          statusText = 'غير مسجّل الدخول: المزامنة متاحة بعد تسجيل الدخول فقط، واستخدامك كضيف كامل وتقدمك محفوظ على جهازك.'
              .tr(lang);
        } else if (failed && error != null) {
          statusIcon = Icons.error_outline;
          statusText = error.messageFor(lang);
          statusIsError = true;
        } else if (sync.status == ProgressSyncStatus.succeeded &&
            sync.lastSyncAt != null) {
          statusIcon = Icons.cloud_done_outlined;
          statusText = 'نجحت المزامنة في {0}.'.trf(lang, [
            formatSyncTime(sync.lastSyncAt!, lang),
          ]);
        } else {
          statusIcon = Icons.cloud_upload_outlined;
          statusText =
              'جاهز للمزامنة. لن يحدث شيء حتى تضغط الزر؛ لا مزامنة تلقائية.'.tr(
                lang,
              );
        }

        final outcome = sync.lastOutcome;
        final showOutcomeCounts =
            sync.status == ProgressSyncStatus.succeeded &&
            outcome != null &&
            outcome.ownerId == account.user?.id;
        final showLastSyncAt =
            account.isSignedIn &&
            !syncing &&
            sync.status != ProgressSyncStatus.succeeded &&
            sync.lastSyncAt != null &&
            !needsReset;

        return Container(
          key: const ValueKey('progress-sync-section'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            border: Border.all(color: p.muted.withValues(alpha: 0.45)),
            borderRadius: BorderRadius.circular(DsRadius.sm),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.sync_outlined, color: p.primary, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        'مزامنة تقدمي'.tr(lang),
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
                'تُزامَن فقط الآيات المحفوظة والإشارات المرجعية وآخر موضع قراءة وخطة الحفظ وإحصاءات نشاط يومية مجمّعة لحسابك، ولا تُزامَن العائلة أو إعدادات التطبيق أو الأذكار أو ملحوظات الأخطاء أو التسجيلات أو إشارات تسميع الذكاء الاصطناعي.'
                    .tr(lang),
                style: TextStyle(color: p.muted, height: 1.6),
              ),
              const SizedBox(height: DsSpacing.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (syncing)
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: p.primary,
                      ),
                    )
                  else
                    Icon(
                      statusIcon,
                      color: statusIsError
                          ? Theme.of(context).colorScheme.error
                          : p.accent,
                      size: 22,
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LiveRegionText(
                      statusText,
                      key: const ValueKey('progress-sync-status'),
                      style: TextStyle(
                        color: statusIsError
                            ? Theme.of(context).colorScheme.error
                            : p.text,
                        height: 1.6,
                        fontWeight: statusIsError
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                ],
              ),
              if (showLastSyncAt) ...[
                const SizedBox(height: DsSpacing.sm),
                Text(
                  'آخر مزامنة ناجحة: {0}'.trf(lang, [
                    formatSyncTime(sync.lastSyncAt!, lang),
                  ]),
                  key: const ValueKey('progress-sync-last-at'),
                  style: TextStyle(color: p.muted, height: 1.6),
                ),
              ],
              if (showOutcomeCounts) ...[
                const SizedBox(height: DsSpacing.sm),
                Text(
                  'رُفعت {0} علامة ونُزّلت {1} علامة.'.trf(lang, [
                    outcome.merge.pushedMarks,
                    outcome.merge.pulledMarks,
                  ]),
                  key: const ValueKey('progress-sync-counts'),
                  style: TextStyle(color: p.muted, height: 1.6),
                ),
                if (outcome.merge.deletedLocally > 0 ||
                    outcome.merge.deletedRemotely > 0) ...[
                  const SizedBox(height: DsSpacing.xs),
                  Text(
                    'حُذفت {0} علامة على هذا الجهاز و{1} على الخادم احترامًا لحذف صريح من أحد أجهزتك.'
                        .trf(lang, [
                          outcome.merge.deletedLocally,
                          outcome.merge.deletedRemotely,
                        ]),
                    style: TextStyle(color: p.muted, height: 1.6),
                  ),
                ],
                if (outcome.localEditPreserved) ...[
                  const SizedBox(height: DsSpacing.xs),
                  Text(
                    'غيّرت تقدمك أثناء المزامنة؛ حُفظ تعديلك على هذا الجهاز وسيُزامَن عند ضغطك الزر مجددًا.'
                        .tr(lang),
                    style: TextStyle(color: p.muted, height: 1.6),
                  ),
                ],
                if (outcome.extended case final extended?) ...[
                  const SizedBox(height: DsSpacing.xs),
                  if (extended.hasFailure)
                    Text(
                      extended.firstError!.messageFor(lang),
                      key: const ValueKey('progress-sync-extended-error'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        height: 1.6,
                        fontWeight: FontWeight.w600,
                      ),
                    )
                  else
                    Text(
                      'زومنت خطة الحفظ وإحصاءات النشاط اليومية أيضًا.'.tr(lang),
                      key: const ValueKey('progress-sync-extended-ok'),
                      style: TextStyle(color: p.muted, height: 1.6),
                    ),
                ],
              ],
              const SizedBox(height: 14),
              FilledButton.icon(
                key: const ValueKey('progress-sync-button'),
                onPressed: canSync
                    ? () => unawaited(widget.syncController.syncNow())
                    : null,
                icon: syncing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : const Icon(Icons.sync_outlined),
                label: Text(
                  syncing
                      ? 'جارٍ مزامنة التقدم…'.tr(lang)
                      : failed && !needsReset
                      ? 'إعادة المحاولة'.tr(lang)
                      : sync.status == ProgressSyncStatus.succeeded
                      ? 'مزامنة التقدم مجددًا'.tr(lang)
                      : 'مزامنة التقدم الآن'.tr(lang),
                ),
              ),
              if (needsReset && account.isSignedIn) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const ValueKey('progress-sync-reset'),
                  onPressed: syncing ? null : _confirmReset,
                  icon: const Icon(Icons.restart_alt_outlined),
                  label: Text('إعادة ضبط حالة المزامنة'.tr(lang)),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
