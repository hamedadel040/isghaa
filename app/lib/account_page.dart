// SPDX-License-Identifier: AGPL-3.0-or-later
/// واجهة الحساب الاختياري في «إصغاء» (المنطق في account_auth.dart).
///
/// - الضيف هو الأصل: القسم يشرح أن الاستخدام كامل بلا حساب،
///   وأن الحساب للمزامنة والعائلة لاحقًا فقط، ولا يحجب شيئًا.
/// - بناء غير مهيأ (بلا dart-define): رسالة صريحة ولا نموذج
///   دخول وهمي، ولا شبكة ولا قراءة مخزن.
/// - النموذج: بريد + كلمة مرور (إظهار/إخفاء)، تبديل دخول/إنشاء،
///   أخطاء مصنّفة بلغة الواجهة، وحالة انتظار تأكيد البريد.
/// - استعادة كلمة المرور وحذف الحساب: تدفقان كاملان خلف منفذ
///   account_recovery.dart بتنفيذ إنتاجي Supabase
///   (account_recovery_client.dart) مشروط بإعداد وقت البناء؛
///   بلا إعداد كامل تعلن الواجهة عدم التفعيل صراحةً ولا تدّعي
///   إرسال بريد أو حذف حساب. الاختبارات تحقن منفذًا وهميًا عبر
///   [AccountSection.recoveryPort].
/// - مزامنة التقدم (progress_sync_page.dart) داخل هذا القسم
///   بزر صريح فقط وحالات واضحة؛ لا مزامنة تلقائية.
/// - عائلة الخادم (family_sync_page.dart) داخل هذا القسم أيضًا
///   بأفعال صريحة وموافقة مشاركة لكل طفل؛ عائلة الجهاز
///   المحلية والأطفال المحليون لا يُرفعون أبدًا.
/// - كلمة المرور تُمسح من الحقل بعد نجاح العملية، ولا تُعرض
///   التوكنات أبدًا (البريد وحده عند الدخول).
///
/// الربط: [AccountSection] أعلى صفحة «الحساب والعائلة»، أو
/// [AccountPage] صفحة مستقلة. [controller] محقون للاختبارات.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart' show LiveRegionText;
import 'account_auth.dart';
import 'account_recovery.dart';
import 'account_recovery_client.dart';
import 'family_sync.dart';
import 'family_sync_page.dart';
import 'i18n.dart';
import 'progress_sync.dart';
import 'progress_sync_page.dart';
import 'design_system.dart';

/// ألوان بسيطة تُبنى من Palette التطبيق عند الربط، وإلا من ثيم
/// Material الحالي (نفس أسلوب صفحات الأقسام الفرعية).
class AccountPalette {
  const AccountPalette({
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

/// صفحة حساب مستقلة (قسم «الحساب والعائلة» يضمّن [AccountSection]
/// نفسه؛ هذه للوصول المباشر والاختبار).
class AccountPage extends StatelessWidget {
  const AccountPage({
    super.key,
    this.palette,
    this.controller,
    this.syncController,
    this.familySyncController,
    this.recoveryPort,
    this.onExportBackup,
  });

  final AccountPalette? palette;
  final AccountController? controller;

  /// متحكم مزامنة التقدم؛ محقون للاختبارات، والافتراضي إنتاجي
  /// مربوط بمتحكم الحساب الحي نفسه وإعداد البناء نفسه.
  final ProgressSyncController? syncController;

  /// متحكم عائلة الخادم محقون للاختبارات؛ الافتراضي إنتاجي
  /// مربوط بمتحكم الحساب الحي نفسه وإعداد Supabase نفسه.
  final FamilySyncController? familySyncController;

  /// منفذ الاستعادة/الحذف؛ الافتراضي إنتاجي مشروط بالإعداد.
  final AccountRecoveryPort? recoveryPort;

  /// فتح آلية النسخة الاحتياطية القائمة (الإعدادات) قبل الحذف،
  /// إن ربطها المستدعي؛ بلا ربط يُرشد الحوار نصيًا فقط.
  final VoidCallback? onExportBackup;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('الحساب الاختياري'.tr(context.language))),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            AccountSection(
              palette: palette,
              controller: controller,
              syncController: syncController,
              familySyncController: familySyncController,
              recoveryPort: recoveryPort,
              onExportBackup: onExportBackup,
            ),
          ],
        ),
      ),
    );
  }
}

/// بطاقة الحساب الاختياري بكل حالاتها.
class AccountSection extends StatefulWidget {
  const AccountSection({
    super.key,
    this.palette,
    this.controller,
    this.syncController,
    this.familySyncController,
    this.recoveryPort,
    this.onExportBackup,
  });

  final AccountPalette? palette;

  /// محقون للاختبارات؛ الافتراضي إنتاجي (dart-define + مخزن آمن).
  final AccountController? controller;

  /// متحكم مزامنة التقدم محقون للاختبارات؛ الافتراضي إنتاجي
  /// مربوط بمتحكم الحساب الحي نفسه (لا نسخة ثانية تتنازع توكن
  /// التحديث الدوّار) وإعداد Supabase نفسه وقت البناء.
  final ProgressSyncController? syncController;

  /// متحكم عائلة الخادم محقون للاختبارات؛ الافتراضي إنتاجي
  /// مربوط بمتحكم الحساب الحي نفسه وإعداد Supabase نفسه.
  final FamilySyncController? familySyncController;

  /// منفذ الاستعادة/الحذف محقون للاختبارات؛ الافتراضي إنتاجي
  /// Supabase مشروط بإعداد وقت البناء (يفشل مغلقًا بدونه).
  final AccountRecoveryPort? recoveryPort;

  /// فتح النسخة الاحتياطية القائمة قبل حذف الحساب إن رُبطت.
  final VoidCallback? onExportBackup;

  @override
  State<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends State<AccountSection> {
  late final AccountController _controller;
  late final bool _ownsController;
  late final ProgressSyncController _syncController;
  late final bool _ownsSyncController;
  late final FamilySyncController _familySyncController;
  late final bool _ownsFamilySyncController;
  late final AccountRecoveryPort _recoveryPort =
      widget.recoveryPort ?? SupabaseAccountRecoveryPort.fromEnvironment();

  // متحكم الاستعادة يعيش بعمر القسم لا بعمر الحوار: إغلاق
  // الحوار وإعادة فتحه كان يصفّر تهدئة إعادة الإرسال وسقف
  // الطلبات، فيُرسل طلب جديد فورًا ويقتل مُتحقق PKCE للرسالة
  // السابقة التي قد تصل فعلًا.
  late final PasswordResetController _passwordResetController =
      PasswordResetController(port: _recoveryPort);
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _creating = false;
  bool _showPassword = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? AccountController.production();
    _ownsSyncController = widget.syncController == null;
    _syncController =
        widget.syncController ??
        ProgressSyncController.withAccount(
          account: _controller,
          config: SupabaseAuthConfig.fromEnvironment(),
        );
    _ownsFamilySyncController = widget.familySyncController == null;
    _familySyncController =
        widget.familySyncController ??
        FamilySyncController.withAccount(
          account: _controller,
          config: SupabaseAuthConfig.fromEnvironment(),
        );
    // استعادة كسولة عند فتح هذا القسم فقط؛ بلا إعداد لا تفعل
    // شيئًا (لا مخزن ولا شبكة)، فلا تكلفة على وضع الضيف.
    _controller.restore();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _passwordResetController.dispose();
    if (_ownsFamilySyncController) _familySyncController.dispose();
    if (_ownsSyncController) _syncController.dispose();
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  AccountPalette _palette(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return widget.palette ??
        AccountPalette(
          surface: scheme.surface,
          primary: scheme.primary,
          accent: scheme.secondary,
          text: scheme.onSurface,
          muted: scheme.onSurfaceVariant,
        );
  }

  Future<void> _showPasswordReset() {
    return showDialog<void>(
      context: context,
      builder: (_) => _PasswordResetDialog(
        controller: _passwordResetController,
        initialEmail: _emailController.text.trim(),
      ),
    );
  }

  Future<void> _showDeleteAccount() {
    return showDialog<void>(
      context: context,
      // لا إغلاق بالنقر خارجًا أثناء الحذف؛ الحوار نفسه يمنع
      // التراجع في خطوة التنفيذ.
      barrierDismissible: false,
      builder: (_) => _DeleteAccountDialog(
        port: _recoveryPort,
        accountController: _controller,
        onExportBackup: widget.onExportBackup,
      ),
    );
  }

  Future<void> _submit() async {
    final email = _emailController.text;
    final password = _passwordController.text;
    final ok = _creating
        ? await _controller.signUp(email: email, password: password)
        : await _controller.signIn(email: email, password: password);
    if (!mounted) return;
    if (ok) {
      // لا تبقى كلمة المرور في الحقل بعد نجاح العملية.
      _passwordController.clear();
      setState(() => _showPassword = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _palette(context);
    final lang = context.language;
    return ListenableBuilder(
      listenable: Listenable.merge([
        _controller,
        _syncController,
        _familySyncController,
      ]),
      builder: (context, _) {
        final status = _controller.status;
        return Card(
          key: const ValueKey('account-section'),
          color: p.surface,
          child: Padding(
            padding: const EdgeInsets.all(DsSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      _controller.isSignedIn
                          ? Icons.account_circle
                          : Icons.account_circle_outlined,
                      color: p.primary,
                      size: 28,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          'الحساب الاختياري'.tr(lang),
                          style: TextStyle(
                            color: p.text,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: DsSpacing.sm),
                Text(
                  'استخدامك كضيف كامل ومجاني دائمًا، وبياناتك على جهازك. الحساب اختياري فقط لمزامنة تقدمك عند ضغطك زر المزامنة بنفسك، ولا شيء في التطبيق محجوب خلفه.'
                      .tr(lang),
                  style: TextStyle(color: p.muted, height: 1.6),
                ),
                const SizedBox(height: 14),
                if (status == AccountStatus.notConfigured)
                  _notice(
                    p,
                    Icons.info_outline,
                    'الحساب غير مهيأ في هذا البناء بعد؛ الاستخدام كضيف كامل وكل بياناتك على جهازك.'
                        .tr(lang),
                  )
                else if (status == AccountStatus.restoring)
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
                          'جارٍ التحقق من جلسة محفوظة على هذا الجهاز…'.tr(lang),
                          style: TextStyle(color: p.muted, height: 1.6),
                        ),
                      ),
                    ],
                  )
                // جلسة قائمة مع عملية جارية (تحديث توكن لمزامنة
                // مثلًا) تبقى لوحة المسجّل معطّلة الأزرار، لا
                // نموذج دخول يظهر فجأة لمسجّل أصلًا.
                else if (_controller.session != null)
                  _signedIn(p, lang)
                else
                  _form(p, lang),
                const SizedBox(height: DsSpacing.lg),
                FamilySyncSection(
                  accountController: _controller,
                  familySyncController: _familySyncController,
                  palette: FamilySyncPalette(
                    surface: p.surface,
                    primary: p.primary,
                    accent: p.accent,
                    text: p.text,
                    muted: p.muted,
                  ),
                ),
                const SizedBox(height: DsSpacing.lg),
                ProgressSyncSection(
                  accountController: _controller,
                  syncController: _syncController,
                  palette: ProgressSyncPalette(
                    primary: p.primary,
                    accent: p.accent,
                    text: p.text,
                    muted: p.muted,
                  ),
                ),
                const SizedBox(height: DsSpacing.md),
                Text(
                  _recoveryPort.isAvailable
                      ? 'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وعائلة الخادم بأفعال صريحة وموافقة مشاركة لكل طفل. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.'
                            .tr(lang)
                      : (_recoveryPort.isPasswordResetAvailable ||
                            _recoveryPort.isAccountDeletionAvailable)
                      ? 'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وعائلة الخادم بأفعال صريحة وموافقة مشاركة لكل طفل، وبعض خدمات الحساب (استعادة كلمة المرور أو حذف الحساب) غير مفعّلة في هذا البناء بعد. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.'
                            .tr(lang)
                      : 'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وعائلة الخادم بأفعال صريحة وموافقة مشاركة لكل طفل، واستعادة كلمة المرور وحذف الحساب غير مفعّلين في هذا البناء بعد فلا يُرسل بريد ولا يُحذف حساب فعليًا. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.'
                            .tr(lang),
                  style: TextStyle(color: p.muted, fontSize: 13, height: 1.6),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _notice(AccountPalette p, IconData icon, String text) {
    return Row(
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
    );
  }

  Widget _signedIn(AccountPalette p, AppLanguage lang) {
    final email = _controller.user?.email ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _notice(
          p,
          Icons.check_circle_outline,
          email.isEmpty
              ? 'أنت مسجّل الدخول.'.tr(lang)
              : 'أنت مسجّل الدخول بـ{0}.'.trf(lang, [email]),
        ),
        const SizedBox(height: DsSpacing.sm),
        Text(
          'جلستك محفوظة في مخزن جهازك الآمن. عائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وتقدمك وعائلة الخادم لا يتحركان إلا بأفعالك الصريحة أدناه.'
              .tr(lang),
          style: TextStyle(color: p.muted, height: 1.6),
        ),
        if (_controller.error != null) ...[
          const SizedBox(height: 10),
          _errorText(p, lang),
        ],
        const SizedBox(height: 14),
        OutlinedButton.icon(
          key: const ValueKey('account-sign-out'),
          // لا خروج أثناء مزامنة جارية حتى لا تكتمل مزامنة بدأها
          // المستخدم بعد أن ظن أنه خرج.
          onPressed:
              _controller.isBusy ||
                  _syncController.isSyncing ||
                  _familySyncController.isBusy
              ? null
              : () async {
                  await _controller.signOut();
                  if (!mounted) return;
                  // جهاز مشترك: بريد السابق لا يبقى في النموذج.
                  _emailController.clear();
                  _passwordController.clear();
                  setState(() => _showPassword = false);
                },
          icon: const Icon(Icons.logout_outlined),
          label: Text('تسجيل الخروج'.tr(lang)),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const ValueKey('account-delete-open'),
          onPressed:
              _controller.isBusy ||
                  _syncController.isSyncing ||
                  _familySyncController.isBusy
              ? null
              : _showDeleteAccount,
          style: OutlinedButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
            side: BorderSide(color: Theme.of(context).colorScheme.error),
          ),
          icon: const Icon(Icons.person_remove_outlined),
          label: Text('حذف الحساب'.tr(lang)),
        ),
      ],
    );
  }

  Widget _errorText(AccountPalette p, AppLanguage lang) {
    final error = _controller.error!;
    return LiveRegionText(
      error.messageFor(lang),
      key: const ValueKey('account-error'),
      style: TextStyle(
        color: Theme.of(context).colorScheme.error,
        height: 1.6,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _form(AccountPalette p, AppLanguage lang) {
    final busy = _controller.isBusy;
    final awaiting =
        _controller.status == AccountStatus.awaitingEmailConfirmation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_controller.hasAccountDeletedNotice) ...[
          _notice(
            p,
            Icons.check_circle_outline,
            'حُذف حسابك. بياناتك المحلية على هذا الجهاز كما هي، واستخدامك كضيف كامل.'
                .tr(lang),
          ),
          const SizedBox(height: DsSpacing.md),
        ],
        if (_controller.hasSessionExpiredNotice) ...[
          _notice(
            p,
            Icons.schedule_outlined,
            'انتهت جلستك؛ سجّل الدخول مجددًا متى شئت. بياناتك المحلية كما هي.'
                .tr(lang),
          ),
          const SizedBox(height: DsSpacing.md),
        ],
        if (awaiting) ...[
          _notice(
            p,
            Icons.mark_email_unread_outlined,
            'أُنشئ حسابك. أكّد بريدك من رسالة التأكيد المرسلة إلى {0}، ثم سجّل الدخول هنا.'
                .trf(lang, [_controller.pendingConfirmationEmail ?? '']),
          ),
          const SizedBox(height: DsSpacing.md),
        ],
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(
              value: false,
              label: Text('تسجيل الدخول'.tr(lang)),
              icon: const Icon(Icons.login_outlined),
            ),
            ButtonSegment(
              value: true,
              label: Text('إنشاء حساب'.tr(lang)),
              icon: const Icon(Icons.person_add_outlined),
            ),
          ],
          selected: {_creating},
          onSelectionChanged: busy
              ? null
              : (selection) => setState(() => _creating = selection.first),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('account-email'),
          controller: _emailController,
          enabled: !busy,
          autofillHints: const [AutofillHints.email],
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          enableSuggestions: false,
          // البريد يُكتب LTR دائمًا حتى في الواجهة العربية.
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            labelText: 'البريد الإلكتروني'.tr(lang),
            prefixIcon: const Icon(Icons.mail_outline),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: DsSpacing.md),
        TextField(
          key: const ValueKey('account-password'),
          controller: _passwordController,
          enabled: !busy,
          // مدير كلمات مرور النظام يميّز الدخول من الإنشاء.
          autofillHints: [
            _creating ? AutofillHints.newPassword : AutofillHints.password,
          ],
          obscureText: !_showPassword,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          enableSuggestions: false,
          textDirection: TextDirection.ltr,
          onSubmitted: busy ? null : (_) => _submit(),
          decoration: InputDecoration(
            labelText: 'كلمة المرور'.tr(lang),
            helperText: _creating
                ? '٨ أحرف على الأقل؛ لا تُحفظ كلمة المرور على الجهاز.'.tr(lang)
                : null,
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              key: const ValueKey('account-password-visibility'),
              tooltip: _showPassword
                  ? 'إخفاء كلمة المرور'.tr(lang)
                  : 'إظهار كلمة المرور'.tr(lang),
              icon: Icon(
                _showPassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: busy
                  ? null
                  : () => setState(() => _showPassword = !_showPassword),
            ),
            border: const OutlineInputBorder(),
          ),
        ),
        if (_controller.error != null) ...[
          const SizedBox(height: DsSpacing.md),
          _errorText(p, lang),
        ],
        const SizedBox(height: DsSpacing.lg),
        FilledButton.icon(
          key: const ValueKey('account-submit'),
          onPressed: busy ? null : _submit,
          icon: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : Icon(
                  _creating ? Icons.person_add_outlined : Icons.login_outlined,
                ),
          label: Text(
            busy
                ? 'جارٍ التنفيذ…'.tr(lang)
                : _creating
                ? 'إنشاء الحساب'.tr(lang)
                : 'تسجيل الدخول'.tr(lang),
          ),
        ),
        if (!_creating) ...[
          const SizedBox(height: 6),
          TextButton.icon(
            key: const ValueKey('account-forgot-password'),
            onPressed: busy ? null : _showPasswordReset,
            icon: const Icon(Icons.lock_reset_outlined),
            label: Text('نسيت كلمة المرور؟'.tr(lang)),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          'بريدك وكلمة مرورك يُرسلان فقط عند ضغط الزر، إلى خادم الحساب المضبوط لهذا البناء، ولا يُحفظان على الجهاز. لا نبيع بياناتك ولا نعرض إعلانات.'
              .tr(lang),
          style: TextStyle(color: p.muted, fontSize: 13, height: 1.6),
        ),
      ],
    );
  }
}

/// حوار استعادة كلمة المرور: بريد فقط، رسالة نجاح محايدة لا
/// تؤكد وجود حساب، وعدّ تنازلي لإعادة الإرسال. منفذ غير مفعّل
/// = إعلان صريح بلا نموذج ولا ادعاء إرسال.
class _PasswordResetDialog extends StatefulWidget {
  const _PasswordResetDialog({
    required this.controller,
    required this.initialEmail,
  });

  /// مملوك لقسم الحساب (تهدئته تنجو من إغلاق الحوار)؛
  /// الحوار لا يتخلص منه.
  final PasswordResetController controller;
  final String initialEmail;

  @override
  State<_PasswordResetDialog> createState() => _PasswordResetDialogState();
}

class _PasswordResetDialogState extends State<_PasswordResetDialog> {
  PasswordResetController get _controller => widget.controller;
  late final TextEditingController _emailController = TextEditingController(
    text: widget.initialEmail,
  );
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncTicker);
    // تهدئة جارية من فتح سابق: العدّ التنازلي يعمل من أول إطار.
    _syncTicker();
  }

  void _syncTicker() {
    final waiting = _controller.remainingCooldown > Duration.zero;
    if (waiting && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        _controller.refresh();
      });
    } else if (!waiting) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _controller.removeListener(_syncTicker);
    _emailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.language;
    final scheme = Theme.of(context).colorScheme;
    return Directionality(
      textDirection: lang.textDirection,
      child: AlertDialog(
        key: const ValueKey('password-reset-dialog'),
        title: Semantics(
          header: true,
          child: Text('استعادة كلمة المرور'.tr(lang)),
        ),
        content: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: _controller,
            builder: (context, _) {
              if (!_controller.isAvailable) {
                return LiveRegionText(
                  const AccountRecoveryException(
                    AccountRecoveryErrorKind.unavailable,
                  ).messageFor(lang),
                  key: const ValueKey('password-reset-unavailable'),
                  style: const TextStyle(height: 1.6),
                );
              }
              final sent = _controller.status == PasswordResetStatus.sentNotice;
              final remaining = _controller.remainingCooldown;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'اكتب بريد حسابك وسنطلب من خادم الحساب إرسال رسالة لإعادة تعيين كلمة المرور. لن نؤكد هنا وجود حساب بهذا البريد من عدمه حمايةً لخصوصيتك.'
                        .tr(lang),
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    key: const ValueKey('password-reset-email'),
                    controller: _emailController,
                    enabled: !_controller.isSending,
                    autofillHints: const [AutofillHints.email],
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.done,
                    autocorrect: false,
                    enableSuggestions: false,
                    textDirection: TextDirection.ltr,
                    onSubmitted: _controller.canRequest
                        ? (_) => _controller.requestReset(_emailController.text)
                        : null,
                    decoration: InputDecoration(
                      labelText: 'البريد الإلكتروني'.tr(lang),
                      prefixIcon: const Icon(Icons.mail_outline),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (sent) ...[
                    const SizedBox(height: 14),
                    LiveRegionText(
                      'إن كان لهذا البريد حساب في «إصغاء»، فستصلك رسالة لإعادة تعيين كلمة المرور. تحقق من بريدك ومجلد الرسائل غير المرغوبة، وافتح رابط الرسالة على هذا الجهاز نفسه الذي طلبتها منه، ولا تشاركه مع أحد؛ الرابط مؤقت، وإن انتهت صلاحيته اطلب رسالة جديدة.'
                          .tr(lang),
                      key: const ValueKey('password-reset-sent'),
                      style: const TextStyle(height: 1.6),
                    ),
                  ],
                  if (_controller.error != null) ...[
                    const SizedBox(height: 14),
                    LiveRegionText(
                      _controller.error!.messageFor(lang),
                      key: const ValueKey('password-reset-error'),
                      style: TextStyle(
                        color: scheme.error,
                        height: 1.6,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (remaining > Duration.zero) ...[
                    const SizedBox(height: 10),
                    LiveRegionText(
                      'يمكنك طلب رسالة أخرى بعد {0} ثانية.'.trf(lang, [
                        (remaining.inMilliseconds / 1000).ceil(),
                      ]),
                      key: const ValueKey('password-reset-cooldown'),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('password-reset-close'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text('إغلاق'.tr(lang)),
          ),
          if (_controller.isAvailable)
            ListenableBuilder(
              listenable: _controller,
              builder: (context, _) => FilledButton.icon(
                key: const ValueKey('password-reset-submit'),
                onPressed: _controller.canRequest
                    ? () => _controller.requestReset(_emailController.text)
                    : null,
                icon: _controller.isSending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : const Icon(Icons.mark_email_read_outlined),
                label: Text(
                  _controller.isSending
                      ? 'جارٍ التنفيذ…'.tr(lang)
                      : _controller.status == PasswordResetStatus.sentNotice
                      ? 'إعادة إرسال الرسالة'.tr(lang)
                      : 'إرسال رسالة الاستعادة'.tr(lang),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// حوار حذف الحساب متعدد الخطوات: شرح خادمي/محلي وخيار نسخة
/// قبل الحذف، ثم تأكيد ببريد الحساب وكلمة المرور وإقرار صريح،
/// ثم نتيجة صادقة. الفشل لا يمسّ الجلسة ولا البيانات المحلية.
class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog({
    required this.port,
    required this.accountController,
    this.onExportBackup,
  });

  final AccountRecoveryPort port;
  final AccountController accountController;
  final VoidCallback? onExportBackup;

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  late final AccountDeletionController _controller = AccountDeletionController(
    port: widget.port,
    accountEmail: () => widget.accountController.user?.email,
    accessToken: () => widget.accountController.session?.accessToken,
    accountUserId: () => widget.accountController.user?.id,
    onDeleted: widget.accountController.handleAccountDeleted,
  );
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _showPassword = false;

  @override
  void dispose() {
    _controller.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    final ok = await _controller.deleteAccount(_passwordController.text);
    if (!mounted) return;
    if (ok) {
      _passwordController.clear();
      setState(() => _showPassword = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.language;
    final scheme = Theme.of(context).colorScheme;
    return Directionality(
      textDirection: lang.textDirection,
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final step = _controller.step;
          return PopScope(
            canPop: !_controller.isDeleting,
            child: AlertDialog(
              key: const ValueKey('account-delete-dialog'),
              title: Semantics(
                header: true,
                child: Text('حذف الحساب'.tr(lang)),
              ),
              content: SingleChildScrollView(
                child: switch (step) {
                  AccountDeletionStep.explanation => _explanation(lang),
                  AccountDeletionStep.confirmation ||
                  AccountDeletionStep.deleting ||
                  AccountDeletionStep.failed => _confirmation(lang, scheme),
                  AccountDeletionStep.deleted => _deleted(lang),
                },
              ),
              actions: _actions(context, lang, scheme),
            ),
          );
        },
      ),
    );
  }

  Widget _bullet(IconData icon, String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(height: 1.6))),
        ],
      ),
    );
  }

  Widget _explanation(AppLanguage lang) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _bullet(
          Icons.cloud_off_outlined,
          'يُحذف خادميًا نهائيًا: حسابك وبريدك وجلستك وأي بيانات خادمية مرتبطة بالحساب، ومنها تقدمك المُزامَن ومقاعدك في عائلات الخادم وموافقات منحتها ودعوات أنشأتها. إن كنت ولي الأمر الوحيد حُذفت العائلة كلها بملخصاتها، وإن بقي أولياء آخرون بقيت العائلة بدونك.'
              .tr(lang),
          scheme.error,
        ),
        _bullet(
          Icons.phone_android_outlined,
          'يبقى على هذا الجهاز كما هو: تقدمك وخططك وعائلتك وأطفالك وتسجيلاتك وإعداداتك، ويستمر استخدامك كضيف كاملًا. ملفات الأطفال محلية بلا حسابات أطفال، فلا تُحذف بحذف حساب وليّ الأمر؛ لحذف البيانات المحلية استخدم «حذف كل البيانات» في الإعدادات.'
              .tr(lang),
          scheme.primary,
        ),
        _bullet(
          Icons.backup_outlined,
          'قبل الحذف يمكنك حفظ نسخة احتياطية محلية مشفرة من الإعدادات، وتصدير ملف العائلة المحمي بكلمة مرور من صفحة العائلة.'
              .tr(lang),
          scheme.primary,
        ),
        if (widget.onExportBackup != null) ...[
          OutlinedButton.icon(
            key: const ValueKey('account-delete-export-first'),
            onPressed: () {
              Navigator.of(context).pop();
              widget.onExportBackup!();
            },
            icon: const Icon(Icons.backup_outlined),
            label: Text('حفظ نسخة احتياطية أولًا'.tr(lang)),
          ),
          const SizedBox(height: 10),
        ],
        if (!_controller.isAvailable)
          LiveRegionText(
            const AccountRecoveryException(AccountRecoveryErrorKind.unavailable)
                .messageFor(lang),
            key: const ValueKey('account-delete-unavailable'),
            style: const TextStyle(height: 1.6, fontWeight: FontWeight.w600),
          )
        else if (_controller.error != null)
          LiveRegionText(
            _controller.error!.messageFor(lang),
            key: const ValueKey('account-delete-error'),
            style: TextStyle(
              color: scheme.error,
              height: 1.6,
              fontWeight: FontWeight.w600,
            ),
          ),
      ],
    );
  }

  Widget _confirmation(AppLanguage lang, ColorScheme scheme) {
    final busy = _controller.isDeleting;
    final email = widget.accountController.user?.email ?? '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'لتأكيد الحذف النهائي لحساب {0}، اكتب بريد الحساب وكلمة مرورك وفعّل الإقرار.'
              .trf(lang, [email]),
          style: const TextStyle(height: 1.6),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('account-delete-email'),
          controller: _emailController,
          enabled: !busy,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          enableSuggestions: false,
          textDirection: TextDirection.ltr,
          onChanged: _controller.setTypedEmail,
          decoration: InputDecoration(
            labelText: 'بريد الحساب'.tr(lang),
            prefixIcon: const Icon(Icons.mail_outline),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: DsSpacing.md),
        TextField(
          key: const ValueKey('account-delete-password'),
          controller: _passwordController,
          enabled: !busy,
          obscureText: !_showPassword,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          enableSuggestions: false,
          textDirection: TextDirection.ltr,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'كلمة المرور'.tr(lang),
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              tooltip: _showPassword
                  ? 'إخفاء كلمة المرور'.tr(lang)
                  : 'إظهار كلمة المرور'.tr(lang),
              icon: Icon(
                _showPassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: busy
                  ? null
                  : () => setState(() => _showPassword = !_showPassword),
            ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: DsSpacing.sm),
        CheckboxListTile(
          key: const ValueKey('account-delete-acknowledge'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _controller.acknowledged,
          onChanged: busy
              ? null
              : (value) => _controller.setAcknowledged(value ?? false),
          title: Text(
            'أفهم أن حذف الحساب نهائي ولا يمكن التراجع عنه، وأن بياناتي المحلية ستبقى على هذا الجهاز.'
                .tr(lang),
            style: const TextStyle(height: 1.6),
          ),
        ),
        if (_controller.step == AccountDeletionStep.failed) ...[
          const SizedBox(height: 10),
          LiveRegionText(
            'لم يكتمل الحذف؛ حسابك وجلستك وبياناتك المحلية كما هي.'.tr(lang),
            key: const ValueKey('account-delete-failed'),
            style: TextStyle(
              color: scheme.error,
              height: 1.6,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (_controller.error != null) ...[
          const SizedBox(height: DsSpacing.sm),
          LiveRegionText(
            _controller.error!.messageFor(lang),
            key: const ValueKey('account-delete-error'),
            style: TextStyle(color: scheme.error, height: 1.6),
          ),
        ],
      ],
    );
  }

  Widget _deleted(AppLanguage lang) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LiveRegionText(
          'حُذف حسابك نهائيًا. بياناتك المحلية على هذا الجهاز كما هي، واستخدامك كضيف كامل ومجاني.'
              .tr(lang),
          key: const ValueKey('account-delete-done'),
          style: const TextStyle(height: 1.6),
        ),
        if (_controller.localClearFailed) ...[
          const SizedBox(height: 10),
          LiveRegionText(
            'تعذّر مسح جلسة الحساب من مخزن هذا الجهاز الآمن؛ سجّل الخروج أو استخدم «حذف كل البيانات» في الإعدادات لمسحها.'
                .tr(lang),
            key: const ValueKey('account-delete-local-clear-failed'),
            style: const TextStyle(height: 1.6, fontWeight: FontWeight.w600),
          ),
        ],
      ],
    );
  }

  List<Widget> _actions(
    BuildContext context,
    AppLanguage lang,
    ColorScheme scheme,
  ) {
    final step = _controller.step;
    if (step == AccountDeletionStep.deleted) {
      return [
        FilledButton(
          key: const ValueKey('account-delete-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text('إغلاق'.tr(lang)),
        ),
      ];
    }
    if (step == AccountDeletionStep.explanation) {
      return [
        TextButton(
          key: const ValueKey('account-delete-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text('إلغاء'.tr(lang)),
        ),
        if (_controller.isAvailable)
          FilledButton(
            key: const ValueKey('account-delete-continue'),
            onPressed: _controller.proceedToConfirmation,
            child: Text('متابعة الحذف'.tr(lang)),
          ),
      ];
    }
    final ready =
        _controller.confirmationReady &&
        _passwordController.text.isNotEmpty &&
        !_controller.isDeleting;
    return [
      TextButton(
        key: const ValueKey('account-delete-back'),
        onPressed: _controller.isDeleting
            ? null
            : _controller.backToExplanation,
        child: Text('رجوع'.tr(lang)),
      ),
      FilledButton.icon(
        key: const ValueKey('account-delete-confirm'),
        onPressed: ready ? _delete : null,
        style: FilledButton.styleFrom(
          backgroundColor: scheme.error,
          foregroundColor: scheme.onError,
        ),
        icon: _controller.isDeleting
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            : const Icon(Icons.person_remove_outlined),
        label: Text(
          _controller.isDeleting
              ? 'جارٍ حذف الحساب…'.tr(lang)
              : 'حذف الحساب نهائيًا'.tr(lang),
        ),
      ),
    ];
  }
}
