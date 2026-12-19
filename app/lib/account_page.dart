// SPDX-License-Identifier: AGPL-3.0-or-later
/// واجهة الحساب الاختياري في «إصغاء» (المنطق في account_auth.dart).
///
/// - الضيف هو الأصل: القسم يشرح أن الاستخدام كامل بلا حساب،
///   وأن الحساب للمزامنة والعائلة لاحقًا فقط، ولا يحجب شيئًا.
/// - بناء غير مهيأ (بلا dart-define): رسالة صريحة ولا نموذج
///   دخول وهمي، ولا شبكة ولا قراءة مخزن.
/// - النموذج: بريد + كلمة مرور (إظهار/إخفاء)، تبديل دخول/إنشاء،
///   أخطاء مصنّفة بلغة الواجهة، وحالة انتظار تأكيد البريد.
/// - حدود صريحة في الواجهة نفسها: لا مزامنة بعد، لا استعادة
///   كلمة مرور بعد، لا حذف حساب داخل التطبيق بعد.
/// - كلمة المرور تُمسح من الحقل بعد نجاح العملية، ولا تُعرض
///   التوكنات أبدًا (البريد وحده عند الدخول).
///
/// الربط: [AccountSection] أعلى صفحة «الحساب والعائلة»، أو
/// [AccountPage] صفحة مستقلة. [controller] محقون للاختبارات.
library;

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart' show LiveRegionText;
import 'account_auth.dart';
import 'i18n.dart';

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
  const AccountPage({super.key, this.palette, this.controller});

  final AccountPalette? palette;
  final AccountController? controller;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('الحساب الاختياري'.tr(context.language))),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [AccountSection(palette: palette, controller: controller)],
        ),
      ),
    );
  }
}

/// بطاقة الحساب الاختياري بكل حالاتها.
class AccountSection extends StatefulWidget {
  const AccountSection({super.key, this.palette, this.controller});

  final AccountPalette? palette;

  /// محقون للاختبارات؛ الافتراضي إنتاجي (dart-define + مخزن آمن).
  final AccountController? controller;

  @override
  State<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends State<AccountSection> {
  late final AccountController _controller;
  late final bool _ownsController;
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _creating = false;
  bool _showPassword = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? AccountController.production();
    // استعادة كسولة عند فتح هذا القسم فقط؛ بلا إعداد لا تفعل
    // شيئًا (لا مخزن ولا شبكة)، فلا تكلفة على وضع الضيف.
    _controller.restore();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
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
      listenable: _controller,
      builder: (context, _) {
        final status = _controller.status;
        return Card(
          key: const ValueKey('account-section'),
          color: p.surface,
          child: Padding(
            padding: const EdgeInsets.all(16),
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
                const SizedBox(height: 8),
                Text(
                  'استخدامك كضيف كامل ومجاني دائمًا، وبياناتك على جهازك. الحساب اختياري فقط، وسيُستخدم لاحقًا لمزامنة تقدمك ومتابعة عائلتك بين أجهزتك؛ لا شيء في التطبيق محجوب خلفه.'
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
                      const SizedBox(width: 12),
                      Expanded(
                        child: LiveRegionText(
                          'جارٍ التحقق من جلسة محفوظة على هذا الجهاز…'.tr(lang),
                          style: TextStyle(color: p.muted, height: 1.6),
                        ),
                      ),
                    ],
                  )
                else if (_controller.isSignedIn)
                  _signedIn(p, lang)
                else
                  _form(p, lang),
                const SizedBox(height: 12),
                Text(
                  'حدود حالية صريحة: لا مزامنة بعد، ولا استعادة كلمة مرور داخل التطبيق بعد، ولا حذف حساب داخل التطبيق بعد. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.'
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
        const SizedBox(height: 8),
        Text(
          'جلستك محفوظة في مخزن جهازك الآمن. المزامنة لم تُفعَّل بعد؛ تقدمك وعائلتك ما زالا على هذا الجهاز فقط.'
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
          onPressed: _controller.isBusy ? null : _controller.signOut,
          icon: const Icon(Icons.logout_outlined),
          label: Text('تسجيل الخروج'.tr(lang)),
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
        if (_controller.hasSessionExpiredNotice) ...[
          _notice(
            p,
            Icons.schedule_outlined,
            'انتهت جلستك؛ سجّل الدخول مجددًا متى شئت. بياناتك المحلية كما هي.'
                .tr(lang),
          ),
          const SizedBox(height: 12),
        ],
        if (awaiting) ...[
          _notice(
            p,
            Icons.mark_email_unread_outlined,
            'أُنشئ حسابك. أكّد بريدك من رسالة التأكيد المرسلة إلى {0}، ثم سجّل الدخول هنا.'
                .trf(lang, [_controller.pendingConfirmationEmail ?? '']),
          ),
          const SizedBox(height: 12),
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
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('account-password'),
          controller: _passwordController,
          enabled: !busy,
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
          const SizedBox(height: 12),
          _errorText(p, lang),
        ],
        const SizedBox(height: 16),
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
