// SPDX-License-Identifier: AGPL-3.0-or-later
/// صفحة إكمال استعادة كلمة المرور من رابط عودة البريد.
///
/// - تُفتح من رابط عميق موثّق (`/auth/reset-password?code=…`)
///   عبر توجيه main.dart، أو مباشرة في الاختبارات. المنطق كله
///   في [PasswordResetCompletionController] والمنفذ الإنتاجي
///   account_recovery_client.dart (PKCE: الرابط وحده لا يكفي،
///   يجب فتحه على الجهاز الذي طلب الرسالة).
/// - جلسة الاستعادة ذاكرةً فقط ولا تُحفظ؛ بعد تغيير الكلمة
///   تُبطل كل جلسات الحساب ويسجّل المستخدم الدخول من جديد.
/// - رابط منتهٍ/مستهلَك/من جهاز آخر: رسالة صريحة تطلب رسالة
///   جديدة من هذا الجهاز، بلا نموذج وهمي. كلمة ضعيفة/شبكة:
///   إعادة محاولة بالجلسة نفسها بلا رابط جديد.
/// - حقولا الكلمة يُمسحان بعد النجاح، ولا تُعرض أي توكنات.
library;

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart' show LiveRegionText;
import 'account_recovery.dart';
import 'account_recovery_client.dart';
import 'i18n.dart';
import 'design_system.dart';

class PasswordResetPage extends StatefulWidget {
  const PasswordResetPage({super.key, required this.link, this.port});

  /// رابط العودة كما وصل من البريد (يحمل كود PKCE أحاديًا).
  final Uri link;

  /// محقون للاختبارات؛ الافتراضي إنتاجي مشروط بالإعداد.
  final AccountRecoveryPort? port;

  @override
  State<PasswordResetPage> createState() => _PasswordResetPageState();
}

class _PasswordResetPageState extends State<PasswordResetPage> {
  late final PasswordResetCompletionController _controller =
      PasswordResetCompletionController(
        port: widget.port ?? SupabaseAccountRecoveryPort.fromEnvironment(),
        link: widget.link,
      );
  final _passwordController = TextEditingController();
  final _confirmationController = TextEditingController();
  bool _showPassword = false;

  @override
  void initState() {
    super.initState();
    _controller.start();
  }

  @override
  void dispose() {
    _controller.dispose();
    _passwordController.dispose();
    _confirmationController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final ok = await _controller.submit(
      _passwordController.text,
      _confirmationController.text,
    );
    if (!mounted || !ok) return;
    _passwordController.clear();
    _confirmationController.clear();
    setState(() => _showPassword = false);
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.language;
    final scheme = Theme.of(context).colorScheme;
    return Directionality(
      textDirection: lang.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('استعادة كلمة المرور'.tr(lang))),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            Card(
              key: const ValueKey('password-reset-page'),
              child: Padding(
                padding: const EdgeInsets.all(DsSpacing.lg),
                child: ListenableBuilder(
                  listenable: _controller,
                  builder: (context, _) => _body(lang, scheme),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(AppLanguage lang, ColorScheme scheme) {
    final step = _controller.step;
    if (step == PasswordResetCompletionStep.exchanging) {
      return Row(
        children: [
          SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: scheme.primary,
            ),
          ),
          const SizedBox(width: DsSpacing.md),
          Expanded(
            child: LiveRegionText(
              'جارٍ التحقق من رابط الاستعادة…'.tr(lang),
              style: const TextStyle(height: 1.6),
            ),
          ),
        ],
      );
    }
    if (step == PasswordResetCompletionStep.done) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LiveRegionText(
            'غُيّرت كلمة مرورك. سجّل الدخول بها من قسم الحساب متى شئت؛ استخدامك كضيف كامل وبياناتك المحلية كما هي.'
                .tr(lang),
            key: const ValueKey('password-reset-done'),
            style: const TextStyle(height: 1.6),
          ),
          if (!_controller.allSessionsRevoked) ...[
            const SizedBox(height: 10),
            LiveRegionText(
              'تعذّر إبطال جلسات حسابك الأخرى تلقائيًا؛ إن شككت أن أحدًا يعرف كلمتك القديمة، راجع أجهزتك وسجّل الخروج منها.'
                  .tr(lang),
              key: const ValueKey('password-reset-revoke-failed'),
              style: const TextStyle(height: 1.6, fontWeight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: DsSpacing.lg),
          FilledButton(
            key: const ValueKey('password-reset-done-close'),
            onPressed: () => Navigator.of(context).maybePop(),
            child: Text('إغلاق'.tr(lang)),
          ),
        ],
      );
    }
    final busy = step == PasswordResetCompletionStep.updating;
    final canSubmit = _controller.canSubmit && !busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_controller.accountEmail != null &&
            _controller.accountEmail!.isNotEmpty)
          Text(
            'تعيين كلمة مرور جديدة لحساب {0}.'.trf(lang, [
              _controller.accountEmail!,
            ]),
            style: const TextStyle(height: 1.6),
          )
        else
          Text(
            'تعيين كلمة مرور جديدة لحسابك.'.tr(lang),
            style: const TextStyle(height: 1.6),
          ),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('password-reset-new-password'),
          controller: _passwordController,
          enabled: canSubmit,
          autofillHints: const [AutofillHints.newPassword],
          obscureText: !_showPassword,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          enableSuggestions: false,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            labelText: 'كلمة المرور الجديدة'.tr(lang),
            helperText: '٨ أحرف على الأقل؛ لا تُحفظ كلمة المرور على الجهاز.'.tr(
              lang,
            ),
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              key: const ValueKey('password-reset-visibility'),
              tooltip: _showPassword
                  ? 'إخفاء كلمة المرور'.tr(lang)
                  : 'إظهار كلمة المرور'.tr(lang),
              icon: Icon(
                _showPassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: canSubmit
                  ? () => setState(() => _showPassword = !_showPassword)
                  : null,
            ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: DsSpacing.md),
        TextField(
          key: const ValueKey('password-reset-confirm-password'),
          controller: _confirmationController,
          enabled: canSubmit,
          obscureText: !_showPassword,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          enableSuggestions: false,
          textDirection: TextDirection.ltr,
          onSubmitted: canSubmit ? (_) => _submit() : null,
          decoration: InputDecoration(
            labelText: 'تأكيد كلمة المرور الجديدة'.tr(lang),
            prefixIcon: const Icon(Icons.lock_outline),
            border: const OutlineInputBorder(),
          ),
        ),
        if (_controller.error != null) ...[
          const SizedBox(height: 14),
          LiveRegionText(
            _controller.error!.messageFor(lang),
            key: const ValueKey('password-reset-complete-error'),
            style: TextStyle(
              color: scheme.error,
              height: 1.6,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: DsSpacing.lg),
        FilledButton.icon(
          key: const ValueKey('password-reset-complete-submit'),
          onPressed: canSubmit ? _submit : null,
          icon: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : const Icon(Icons.lock_reset_outlined),
          label: Text(
            busy
                ? 'جارٍ التنفيذ…'.tr(lang)
                : 'تعيين كلمة المرور الجديدة'.tr(lang),
          ),
        ),
      ],
    );
  }
}
