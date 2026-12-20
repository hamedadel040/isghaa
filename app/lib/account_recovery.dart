// SPDX-License-Identifier: AGPL-3.0-or-later
/// استعادة كلمة المرور وحذف الحساب الاختياري في «إصغاء» —
/// منطق خلف منفذ قابل للاختبار. التنفيذ الإنتاجي في
/// account_recovery_client.dart (Supabase GoTrue + RPC حذف)،
/// ولا يعمل إلا بإعداد وقت بناء كامل؛ بلا إعداد يبقى خاملًا
/// صريحًا كما كان، ولا اتصال حي مختبر بعد (اختبارات وهمية).
///
/// قواعد ثابتة لهذه الطبقة:
/// - الضيف/المحلي كامل دائمًا: الاستعادة والحذف طبقة حساب
///   اختيارية، وفشلهما أو غيابهما لا يحجب شيئًا ولا يمسّ
///   البيانات المحلية (تقدم/عائلة/أطفال/تسجيلات/إعدادات).
/// - التفعيل مشروط بالإعداد: حذف الحساب يحتاج إعداد Supabase
///   (عنوان + مفتاح عام) ومخططًا خادميًا مطبقًا فيه RPC الحذف؛
///   واستعادة كلمة المرور تحتاج فوقه رابط عودة HTTPS مضبوطًا
///   وقت البناء ومسموحًا خادميًا. أي نقص = غير مفعّل صراحةً في
///   الواجهة، لا بريد ولا حذف وهميان. لم يُختبر ضد خادم حي بعد.
/// - الاستعادة لا تكشف وجود الحساب: رسالة نجاح واحدة محايدة
///   («إن كان لهذا البريد حساب…»)، ولا نوع خطأ «حساب غير موجود»
///   أصلًا في هذه الطبقة؛ التنفيذ الخادمي المستقبلي يجب أن يرد
///   بنفس الشكل والتوقيت التقريبي للحساب الموجود وغير الموجود.
/// - حدود إعادة إرسال محلية: انتظار بين الطلبات وسقف طلبات في
///   نافذة زمنية، لا يُصفَّران بتغيير البريد المكتوب (منع إغراق
///   وتعداد حسابات)، فوق حدود المعدل الخادمية.
/// - الحذف تأكيد متعدد الخطوات: شرح ما يُحذف خادميًا وما يبقى
///   محليًا، ثم كتابة بريد الحساب وكلمة المرور وإقرار صريح، ثم
///   حذف عبر المنفذ. فشل الحذف لا يمسح الجلسة المحلية ولا
///   يدّعي نجاحًا، ويبقى قابلًا لإعادة المحاولة.
/// - لا حسابات أطفال محلية: ملفات العائلة المحلية ووضع الأطفال
///   سجلات على الجهاز يدخلها وليّ الأمر، وحذف حساب الولي لا
///   يحذفها محليًا. عائلة الخادم الاختيارية (family_sync.dart)
///   بياناتها الخادمية تتسلسل مع حذف الحساب (انظر شرح الحذف في
///   الواجهة)؛ موافقة مشاركة تقدم الطفل فيها مشروطة بـmigration
///   غير مطبقة حيًا بعد، فالمشاركة معطّلة مغلقة حتى تطبيقها.
/// - كلمة مرور تأكيد الحذف لا تُحفظ ولا تُطبع؛ تمرَّر للمنفذ
///   عند ضغط الزر فقط ثم تُنسى، والواجهة تمسح حقلها بعد النجاح.
///
/// عقد التنفيذ الخادمي (العميل في account_recovery_client.dart):
/// - الاستعادة: GoTrue `POST /auth/v1/recover` مع PKCE (S256)
///   ورابط عودة HTTPS واحد مضبوط وقت البناء؛ المُتحقق (verifier)
///   في مخزن الجهاز الآمن قصير العمر، فالرابط وحده لا يكفي ومن
///   يعترضه لا يملك شيئًا، وفتحه يجب أن يكون على الجهاز نفسه
///   الذي طلب الرسالة. إكمالها: تبادل الكود بجلسة استعادة
///   (`grant_type=pkce`) ثم `PUT /auth/v1/user` بكلمة جديدة ثم
///   إبطال كل الجلسات (`logout?scope=global`). يلزم خادميًا:
///   قالب رسالة عربي/إنجليزي، SMTP خاص، حدود معدل، وسماح رابط
///   العودة في إعدادات Auth، ونطاق روابط تطبيق موثّقة
///   (App Links/Universal Links) — كلها قبل التفعيل لمستخدمين.
/// - الحذف: إعادة مصادقة بكلمة المرور أولًا (توكن مسروق وحده
///   لا يحذف)، التحقق أن الجلسة الطازجة لصاحب الحساب نفسه، ثم
///   RPC `delete_my_account()` (security definer، يحذف
///   auth.users فيتسلسل لبياناته؛ انظر supabase/migrations).
///   لا مفتاح خدمة في التطبيق أبدًا، والنجاح لا يُعلن إلا برد
///   خادمي ناجح؛ غياب RPC (مخطط غير مطبق) = غير مفعّل صراحةً.
library;

import 'package:flutter/foundation.dart';

import 'account_auth.dart'
    show AccountSession, isPlausibleEmail, kMinAccountPasswordLength;
import 'i18n.dart';

/// تصنيف أخطاء الاستعادة/الحذف لرسائل عربية/إنجليزية/إندونيسية
/// صادقة، بلا تسريب تفاصيل خادمية خام وبلا كشف وجود الحساب.
enum AccountRecoveryErrorKind {
  /// غير مفعّل في هذا البناء: لا بريد أُرسل ولا حساب حُذف.
  unavailable,

  /// بريد غير صالح الشكل (تحقق محلي من الشكل فقط).
  invalidEmail,

  /// انتظار محلي بين طلبات الاستعادة أو سقف النافذة.
  cooldown,

  /// تأكيد حذف ناقص (بريد/كلمة مرور/إقرار).
  incompleteConfirmation,

  /// كلمة مرور تأكيد الحذف خاطئة؛ لم يُحذف شيء.
  wrongPassword,

  /// حد معدل خادمي — انتظر ثم حاول.
  rateLimited,

  /// لا شبكة/مهلة؛ الجلسة والبيانات المحلية لا تُمسّ.
  network,

  /// الجلسة انتهت أو أُبطلت؛ سجّل الدخول مجددًا للحذف.
  sessionExpired,

  /// خطأ خادم غير مصنّف؛ لا تفاصيل خام ولا ادعاء نجاح.
  server,

  /// رابط عودة الاستعادة غير صالح/منتهٍ/مستهلَك، أو فُتح على
  /// جهاز غير الذي طلب الرسالة (لا مُتحقق PKCE هنا).
  invalidResetLink,

  /// كلمة المرور الجديدة قصيرة أو مرفوضة بسياسة الخادم.
  weakPassword,

  /// كلمتا المرور الجديدتان غير متطابقتين (تحقق محلي).
  passwordMismatch,
}

/// خطأ استعادة/حذف مصنّف؛ [messageFor] هي النص الوحيد المعروض.
/// [cooldownSeconds] لرسالة الانتظار فقط.
class AccountRecoveryException implements Exception {
  const AccountRecoveryException(this.kind, {this.cooldownSeconds = 0});

  final AccountRecoveryErrorKind kind;
  final int cooldownSeconds;

  String messageFor(AppLanguage language) => switch (kind) {
    AccountRecoveryErrorKind.unavailable =>
      'استعادة كلمة المرور وحذف الحساب غير مفعّلين في هذا البناء بعد؛ لم يُرسل بريد ولم يُحذف حساب. استخدامك كضيف كامل وبياناتك المحلية كما هي.'
          .tr(language),
    AccountRecoveryErrorKind.invalidEmail =>
      'أدخل بريدًا إلكترونيًا صحيحًا.'.tr(language),
    AccountRecoveryErrorKind.cooldown =>
      'انتظر {0} ثانية قبل طلب رسالة أخرى.'.trf(language, [cooldownSeconds]),
    AccountRecoveryErrorKind.incompleteConfirmation =>
      'أكمل التأكيد: اكتب بريد حسابك وكلمة مرورك وفعّل إقرار الحذف.'.tr(
        language,
      ),
    AccountRecoveryErrorKind.wrongPassword =>
      'كلمة المرور غير صحيحة أو تعذّر تأكيد حسابك، فلم نكمل الحذف. إن كنت حذفته قبل قليل وانقطع الاتصال فقد يكون الحذف قد تمّ؛ سجّل الخروج وحاول الدخول للتحقق.'
          .tr(language),
    AccountRecoveryErrorKind.rateLimited =>
      'محاولات كثيرة في وقت قصير؛ انتظر قليلًا ثم حاول مجددًا.'.tr(language),
    AccountRecoveryErrorKind.network =>
      'تعذّر الوصول إلى خادم الحساب؛ تحقق من الاتصال وحاول مجددًا. استخدامك كضيف لا يتأثر.'
          .tr(language),
    AccountRecoveryErrorKind.sessionExpired =>
      'انتهت جلستك؛ سجّل الدخول مجددًا متى شئت. بياناتك المحلية كما هي.'.tr(
        language,
      ),
    AccountRecoveryErrorKind.server =>
      'حدث خطأ في خادم الحساب؛ حاول مجددًا بعد قليل.'.tr(language),
    AccountRecoveryErrorKind.invalidResetLink =>
      'رابط الاستعادة غير صالح أو انتهت صلاحيته أو فُتح على جهاز آخر. اطلب رسالة جديدة من هذا الجهاز وافتح رابطها عليه نفسه.'
          .tr(language),
    AccountRecoveryErrorKind.weakPassword =>
      'كلمة المرور قصيرة أو مرفوضة؛ اختر كلمة أطول (٨ أحرف على الأقل).'.tr(
        language,
      ),
    AccountRecoveryErrorKind.passwordMismatch =>
      'كلمتا المرور غير متطابقتين؛ أعد كتابتهما.'.tr(language),
  };

  @override
  String toString() => 'AccountRecoveryException(${kind.name})';
}

/// منفذ استعادة كلمة المرور وحذف الحساب: الواجهة الوحيدة التي
/// يعرفها المتحكمان والواجهة. الإنتاجي
/// `SupabaseAccountRecoveryPort` (account_recovery_client.dart)
/// مشروط بإعداد وقت البناء؛ الاختبارات تحقن وهميًا، وبلا إعداد
/// [UnavailableAccountRecoveryPort].
abstract interface class AccountRecoveryPort {
  /// هل الخدمتان مفعّلتان معًا؟ (للنصوص العامة فقط؛ كل تدفق
  /// يسأل عن توفره هو حتى لا يحجب نقص رابط العودة حق الحذف.)
  bool get isAvailable;

  /// طلب رسالة الاستعادة وإكمالها مفعّلان (إعداد + رابط عودة).
  bool get isPasswordResetAvailable;

  /// حذف الحساب خادميًا مفعّل (إعداد Supabase؛ RPC خادميًا).
  bool get isAccountDeletionAvailable;

  /// طلب رسالة إعادة تعيين كلمة المرور لبريد.
  ///
  /// يجب أن ينجح بنفس الشكل سواء وُجد حساب بهذا البريد أم لا
  /// (لا كشف وجود)، وألا يرمي إلا أخطاء مصنّفة
  /// [AccountRecoveryException] (معدل/شبكة/خادم/غير مفعّل).
  Future<void> requestPasswordReset({required String email});

  /// تبادل رابط العودة (كود PKCE) بجلسة استعادة في الذاكرة
  /// فقط. رابط مشوّه/منتهٍ/مستهلَك/من جهاز آخر =
  /// [AccountRecoveryErrorKind.invalidResetLink]. الجلسة المعادة
  /// لا تُحفظ على الجهاز ولا تُعرض؛ استعمالها الوحيد تغيير
  /// كلمة المرور ثم إبطال الجلسات.
  Future<AccountSession> exchangePasswordResetLink(Uri link);

  /// تعيين كلمة مرور جديدة بجلسة الاستعادة وإبطال كل جلسات
  /// الحساب. كلمة ضعيفة خادميًا =
  /// [AccountRecoveryErrorKind.weakPassword] وتبقى جلسة
  /// الاستعادة صالحة لإعادة المحاولة بكلمة أقوى (الكود نفسه
  /// مستهلَك ولا يُعاد تبادله). يعيد true إن أُبطلت كل الجلسات
  /// فعلًا؛ false يعني غُيّرت الكلمة وتعذّر الإبطال الشامل
  /// (يُعلن للمستخدم، لا يُخفى ولا يُدّعى عكسه).
  Future<bool> completePasswordReset({
    required AccountSession recoverySession,
    required String newPassword,
  });

  /// حذف حساب صاحب الجلسة خادميًا بعد إعادة تأكيد كلمة المرور.
  ///
  /// [email]/[expectedUserId] هوية الجلسة الحالية: التنفيذ يعيد
  /// المصادقة بكلمة المرور ويتحقق أن الجلسة الطازجة للشخص
  /// نفسه قبل الحذف، فتوكن مسروق وحده لا يحذف وحساب آخر لا
  /// يُحذف بالخطأ. النجاح يعني اكتمال الحذف الخادمي فعليًا؛
  /// أي فشل يرمي خطأ مصنّفًا ولا يغيّر شيئًا محليًا. الأسرار
  /// ([accessToken]/[password]) لا تُطبع ولا تُحفظ.
  Future<void> deleteAccount({
    required String accessToken,
    required String email,
    required String expectedUserId,
    required String password,
  });
}

/// منفذ غير مفعّل صراحةً (بناء بلا إعداد): لا شبكة، لا بريد،
/// لا حذف — والواجهة تعلن ذلك بدل ادعاء نجاح.
class UnavailableAccountRecoveryPort implements AccountRecoveryPort {
  const UnavailableAccountRecoveryPort();

  @override
  bool get isAvailable => false;

  @override
  bool get isPasswordResetAvailable => false;

  @override
  bool get isAccountDeletionAvailable => false;

  @override
  Future<void> requestPasswordReset({required String email}) async {
    throw const AccountRecoveryException(AccountRecoveryErrorKind.unavailable);
  }

  @override
  Future<AccountSession> exchangePasswordResetLink(Uri link) async {
    throw const AccountRecoveryException(AccountRecoveryErrorKind.unavailable);
  }

  @override
  Future<bool> completePasswordReset({
    required AccountSession recoverySession,
    required String newPassword,
  }) async {
    throw const AccountRecoveryException(AccountRecoveryErrorKind.unavailable);
  }

  @override
  Future<void> deleteAccount({
    required String accessToken,
    required String email,
    required String expectedUserId,
    required String password,
  }) async {
    throw const AccountRecoveryException(AccountRecoveryErrorKind.unavailable);
  }
}

/// انتظار إعادة إرسال رسالة الاستعادة بين طلبين ناجحين.
const Duration kPasswordResetCooldown = Duration(seconds: 60);

/// سقف طلبات الاستعادة الناجحة داخل [kPasswordResetWindow].
const int kPasswordResetMaxRequests = 3;

/// نافذة سقف طلبات الاستعادة، تبدأ من أول طلب ناجح.
const Duration kPasswordResetWindow = Duration(minutes: 15);

/// حالة تدفق استعادة كلمة المرور المعروضة.
enum PasswordResetStatus {
  /// لم يُطلب شيء بعد (أو أُعيد فتح التدفق).
  idle,

  /// طلب جارٍ عبر المنفذ.
  sending,

  /// قُبل الطلب؛ الرسالة المعروضة محايدة لا تؤكد وجود حساب.
  sentNotice,

  /// آخر محاولة فشلت بخطأ مصنّف؛ يمكن إعادة المحاولة.
  failed,
}

/// متحكم استعادة كلمة المرور: تحقق شكل محلي، حدود إعادة إرسال،
/// ورسالة محايدة لا تكشف وجود الحساب من عدمه.
///
/// - الساعة محقونة للاختبارات؛ لا مؤقّتات داخلية (الواجهة
///   تحدّث العدّ التنازلي وتنادي [refresh]).
/// - تغيير البريد لا يصفّر الانتظار/السقف، وطلب أثناء الإرسال
///   أو الانتظار لا يصل المنفذ أصلًا.
/// - فشل شبكة لا يستهلك من السقف ولا يبدأ انتظارًا؛ حد المعدل
///   الخادمي يبدأ الانتظار المحلي احترامًا له.
class PasswordResetController extends ChangeNotifier {
  PasswordResetController({
    required this._port,
    DateTime Function()? clock,
    this.cooldown = kPasswordResetCooldown,
    this.maxRequests = kPasswordResetMaxRequests,
    this.window = kPasswordResetWindow,
  }) : _clock = clock ?? DateTime.now;

  final AccountRecoveryPort _port;
  final DateTime Function() _clock;
  final Duration cooldown;
  final int maxRequests;
  final Duration window;

  PasswordResetStatus _status = PasswordResetStatus.idle;
  AccountRecoveryException? _error;
  DateTime? _windowStartedAt;
  DateTime? _lastAcceptedAt;
  int _acceptedInWindow = 0;
  bool _disposed = false;

  PasswordResetStatus get status => _status;
  AccountRecoveryException? get error => _error;
  bool get isAvailable => _port.isPasswordResetAvailable;
  bool get isSending => _status == PasswordResetStatus.sending;

  /// طلبات مقبولة داخل النافذة الحالية (للعرض/الاختبار).
  int get acceptedInWindow => _acceptedInWindow;

  /// المتبقي قبل قبول طلب آخر؛ صفر يعني مسموح الآن.
  Duration get remainingCooldown {
    final now = _clock();
    var remaining = Duration.zero;
    final last = _lastAcceptedAt;
    if (last != null) {
      // ساعة رجعت للخلف بعد طلب مقبول: الباقي لا يتجاوز
      // التهدئة نفسها في العرض، وإعادة التثبيت في
      // _expireWindowIfNeeded تجعله ينقضي فعلًا بدل حبس
      // الاستعادة مدة انزياح الساعة كاملة.
      var until = last.add(cooldown).difference(now);
      if (until > cooldown) until = cooldown;
      if (until > remaining) remaining = until;
    }
    final started = _windowStartedAt;
    if (started != null && _acceptedInWindow >= maxRequests) {
      var until = started.add(window).difference(now);
      if (until > window) until = window;
      if (until > remaining) remaining = until;
    }
    return remaining;
  }

  bool get canRequest =>
      isAvailable && !isSending && remainingCooldown == Duration.zero;

  /// إعادة حساب العدّ التنازلي وإشعار الواجهة (تناديها الواجهة
  /// دوريًا أثناء الانتظار فقط).
  void refresh() {
    _expireWindowIfNeeded();
    _notify();
  }

  /// طلب رسالة إعادة تعيين. true = قُبل الطلب وعُرض الإشعار
  /// المحايد؛ لا يعني أبدًا تأكيد وجود حساب أو وصول بريد.
  Future<bool> requestReset(String email) async {
    if (isSending) return false;
    if (!isAvailable) {
      return _fail(
        const AccountRecoveryException(AccountRecoveryErrorKind.unavailable),
      );
    }
    if (!isPlausibleEmail(email)) {
      return _fail(
        const AccountRecoveryException(AccountRecoveryErrorKind.invalidEmail),
      );
    }
    _expireWindowIfNeeded();
    final remaining = remainingCooldown;
    if (remaining > Duration.zero) {
      return _fail(
        AccountRecoveryException(
          AccountRecoveryErrorKind.cooldown,
          cooldownSeconds: (remaining.inMilliseconds / 1000).ceil(),
        ),
      );
    }
    _status = PasswordResetStatus.sending;
    _error = null;
    _notify();
    try {
      await _port.requestPasswordReset(email: email.trim());
    } on AccountRecoveryException catch (e) {
      if (e.kind == AccountRecoveryErrorKind.rateLimited) {
        // احترام حد المعدل الخادمي محليًا أيضًا.
        _lastAcceptedAt = _clock();
      }
      return _fail(e);
    } catch (_) {
      // أي فشل غير مصنّف من تنفيذ مستقبلي: رسالة خادم عامة،
      // بلا تفاصيل خام وبلا كشف وجود حساب.
      return _fail(
        const AccountRecoveryException(AccountRecoveryErrorKind.server),
      );
    }
    final now = _clock();
    _windowStartedAt ??= now;
    _lastAcceptedAt = now;
    _acceptedInWindow++;
    _status = PasswordResetStatus.sentNotice;
    _error = null;
    _notify();
    return true;
  }

  bool _fail(AccountRecoveryException e) {
    _error = e;
    _status = PasswordResetStatus.failed;
    _notify();
    return false;
  }

  void _expireWindowIfNeeded() {
    // رجوع ساعة الجهاز بعد طلب مقبول كان يجمّد التهدئة
    // والنافذة مدة الانزياح (يوم كامل مثلًا): تُزاح المراسي
    // بمقدار الانزياح نفسه فيبقى المنقضي كما هو وتنقضي
    // التهدئة بعد مدتها الحقيقية من لحظة الرصد، بلا منح
    // طلبات إضافية داخل النافذة.
    final now = _clock();
    final last = _lastAcceptedAt;
    if (last != null && last.isAfter(now)) {
      final skew = last.difference(now);
      _lastAcceptedAt = now;
      final startedAt = _windowStartedAt;
      if (startedAt != null) _windowStartedAt = startedAt.subtract(skew);
    } else {
      final startedAt = _windowStartedAt;
      if (startedAt != null && startedAt.isAfter(now)) {
        _windowStartedAt = now;
      }
    }
    final started = _windowStartedAt;
    if (started != null && !_clock().isBefore(started.add(window))) {
      _windowStartedAt = null;
      _acceptedInWindow = 0;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// خطوات تدفق حذف الحساب متعدد التأكيد.
enum AccountDeletionStep {
  /// شرح ما يُحذف خادميًا وما يبقى محليًا وخيار النسخة قبل الحذف.
  explanation,

  /// كتابة بريد الحساب وكلمة المرور وإقرار صريح.
  confirmation,

  /// حذف جارٍ عبر المنفذ؛ لا تراجع ولا ضغطة ثانية.
  deleting,

  /// اكتمل الحذف الخادمي ومُسحت الجلسة المحلية.
  deleted,

  /// فشل الحذف؛ الحساب والجلسة والبيانات المحلية كما هي،
  /// ويمكن إعادة المحاولة من خطوة التأكيد.
  failed,
}

/// متحكم حذف الحساب: آلة خطوات صريحة خلف [AccountRecoveryPort].
///
/// - [accountEmail]/[accessToken] قارئان لحظيان من جلسة الحساب
///   (لا نسخ محفوظة هنا)، و[onDeleted] يمسح الجلسة المحلية بعد
///   نجاح الحذف الخادمي فقط — أبدًا قبله أو عند فشله.
/// - لا حذف بلا: إقرار مفعّل + بريد مكتوب يطابق بريد الحساب
///   (بلا حساسية حالة/مسافات طرفية) + كلمة مرور غير فارغة.
/// - كلمة المرور تمرَّر كوسيط لحظة الحذف ولا تُحفظ في المتحكم.
class AccountDeletionController extends ChangeNotifier {
  AccountDeletionController({
    required this._port,
    required this._accountEmail,
    required this._accessToken,
    required this._onDeleted,
    String? Function()? accountUserId,
  }) : _accountUserId = accountUserId ?? (() => null);

  final AccountRecoveryPort _port;
  final String? Function() _accountEmail;
  final String? Function() _accessToken;
  final String? Function() _accountUserId;
  final Future<void> Function() _onDeleted;

  AccountDeletionStep _step = AccountDeletionStep.explanation;
  AccountRecoveryException? _error;
  bool _acknowledged = false;
  String _typedEmail = '';
  bool _localClearFailed = false;
  bool _disposed = false;

  AccountDeletionStep get step => _step;
  AccountRecoveryException? get error => _error;
  bool get isAvailable => _port.isAccountDeletionAvailable;
  bool get acknowledged => _acknowledged;
  bool get isDeleting => _step == AccountDeletionStep.deleting;

  /// حُذف الحساب خادميًا لكن مسح الجلسة المحلية تعثّر؛ الواجهة
  /// تعلن ذلك وتوجّه لتسجيل الخروج/حذف البيانات بدل ادعاء كمال.
  bool get localClearFailed => _localClearFailed;

  /// البريد المكتوب يطابق بريد الحساب الحالي.
  bool get typedEmailMatches {
    final expected = _accountEmail()?.trim().toLowerCase() ?? '';
    return expected.isNotEmpty && _typedEmail.trim().toLowerCase() == expected;
  }

  /// جاهزية التأكيد عدا كلمة المرور (حقلها في الواجهة).
  bool get confirmationReady => _acknowledged && typedEmailMatches;

  void proceedToConfirmation() {
    if (_step != AccountDeletionStep.explanation || !isAvailable) return;
    _error = null;
    _step = AccountDeletionStep.confirmation;
    _notify();
  }

  void backToExplanation() {
    if (_step != AccountDeletionStep.confirmation &&
        _step != AccountDeletionStep.failed) {
      return;
    }
    _error = null;
    _step = AccountDeletionStep.explanation;
    _notify();
  }

  void setAcknowledged(bool value) {
    if (isDeleting || _step == AccountDeletionStep.deleted) return;
    _acknowledged = value;
    _notify();
  }

  void setTypedEmail(String value) {
    if (isDeleting || _step == AccountDeletionStep.deleted) return;
    _typedEmail = value;
    _notify();
  }

  /// تنفيذ الحذف بعد التأكيد الكامل. true فقط عند اكتمال الحذف
  /// الخادمي؛ كل فشل يبقي الجلسة والبيانات المحلية كما هي.
  Future<bool> deleteAccount(String password) async {
    if (isDeleting || _step == AccountDeletionStep.deleted) return false;
    if (!isAvailable) {
      return _fail(
        const AccountRecoveryException(AccountRecoveryErrorKind.unavailable),
      );
    }
    // لا حذف من خطوة الشرح مباشرة ولو مُلئ التأكيد برمجيًا:
    // المرور بخطوة التأكيد الصريحة جزء من الحماية لا زخرفة واجهة.
    if (_step != AccountDeletionStep.confirmation &&
        _step != AccountDeletionStep.failed) {
      return false;
    }
    final token = _accessToken();
    final email = _accountEmail();
    final userId = _accountUserId();
    if (token == null ||
        token.isEmpty ||
        email == null ||
        email.isEmpty ||
        userId == null ||
        userId.isEmpty) {
      return _fail(
        const AccountRecoveryException(AccountRecoveryErrorKind.sessionExpired),
      );
    }
    if (!confirmationReady || password.isEmpty) {
      return _fail(
        const AccountRecoveryException(
          AccountRecoveryErrorKind.incompleteConfirmation,
        ),
      );
    }
    _step = AccountDeletionStep.deleting;
    _error = null;
    _notify();
    try {
      await _port.deleteAccount(
        accessToken: token,
        email: email,
        expectedUserId: userId,
        password: password,
      );
    } on AccountRecoveryException catch (e) {
      return _fail(e);
    } catch (_) {
      return _fail(
        const AccountRecoveryException(AccountRecoveryErrorKind.server),
      );
    }
    // نجاح خادمي مؤكد من المنفذ: الآن فقط تُمسح الجلسة المحلية.
    // البيانات المحلية الأخرى لا تُمسّ أبدًا بهذا التدفق.
    try {
      await _onDeleted();
    } catch (_) {
      _localClearFailed = true;
    }
    _acknowledged = false;
    _typedEmail = '';
    _error = null;
    _step = AccountDeletionStep.deleted;
    _notify();
    return true;
  }

  bool _fail(AccountRecoveryException e) {
    _error = e;
    // الفشل يعيد لخطوة التأكيد قابلة لإعادة المحاولة، عدا غياب
    // الجلسة/التفعيل فيبقى الشرح ظاهرًا مع رسالة الخطأ.
    _step =
        e.kind == AccountRecoveryErrorKind.unavailable ||
            e.kind == AccountRecoveryErrorKind.sessionExpired
        ? AccountDeletionStep.explanation
        : AccountDeletionStep.failed;
    _notify();
    return false;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// خطوات إكمال استعادة كلمة المرور من رابط العودة.
enum PasswordResetCompletionStep {
  /// تبادل كود الرابط بجلسة استعادة جارٍ.
  exchanging,

  /// جلسة الاستعادة جاهزة؛ بانتظار كلمة مرور جديدة.
  ready,

  /// تعيين الكلمة الجديدة وإبطال الجلسات جارٍ.
  updating,

  /// غُيّرت كلمة المرور؛ يسجّل المستخدم الدخول بها من جديد.
  done,

  /// فشل مصنّف. إن كانت جلسة الاستعادة جاهزة أصلًا (كلمة
  /// ضعيفة/شبكة) تبقى إعادة المحاولة ممكنة بلا رابط جديد؛
  /// وإن فشل التبادل نفسه فلا إعادة إلا برسالة جديدة.
  failed,
}

/// متحكم إكمال الاستعادة: يبادل رابط العودة مرة واحدة، يحتفظ
/// بجلسة الاستعادة في الذاكرة فقط، ويعيّن كلمة جديدة.
///
/// - الكود أحادي الاستعمال: فشل تعيين الكلمة (ضعيفة/شبكة) لا
///   يعيد تبادل الرابط، بل يعيد التعيين بالجلسة نفسها.
/// - كلمة المرور الجديدة لا تُحفظ في المتحكم؛ تمرَّر لحظة
///   التعيين فقط، والواجهة تمسح حقليها بعد النجاح.
/// - عند النجاح تُنسى جلسة الاستعادة من الذاكرة ولا تُحفظ على
///   الجهاز؛ الدخول التالي بكلمة المرور الجديدة إثباتها.
class PasswordResetCompletionController extends ChangeNotifier {
  PasswordResetCompletionController({required this._port, required this._link});

  final AccountRecoveryPort _port;
  final Uri _link;

  PasswordResetCompletionStep _step = PasswordResetCompletionStep.exchanging;
  AccountRecoveryException? _error;
  AccountSession? _recoverySession;
  bool _allSessionsRevoked = false;
  bool _started = false;
  bool _disposed = false;

  PasswordResetCompletionStep get step => _step;
  AccountRecoveryException? get error => _error;
  bool get isAvailable => _port.isPasswordResetAvailable;

  /// بريد صاحب جلسة الاستعادة للعرض فقط (تأكيد لمن نغيّر).
  String? get accountEmail => _recoverySession?.user.email;

  /// هل أُبطلت كل جلسات الحساب بعد تغيير الكلمة فعلًا؟
  bool get allSessionsRevoked => _allSessionsRevoked;

  bool get canSubmit =>
      _recoverySession != null &&
      (_step == PasswordResetCompletionStep.ready ||
          _step == PasswordResetCompletionStep.failed);

  /// تبادل الرابط مرة واحدة عند فتح صفحة الإكمال. آمنة عند
  /// التكرار (لا تبادل ثانٍ لكود مستهلَك).
  Future<void> start() async {
    if (_started) return;
    _started = true;
    if (!isAvailable) {
      _fail(
        const AccountRecoveryException(AccountRecoveryErrorKind.unavailable),
      );
      return;
    }
    try {
      final session = await _port.exchangePasswordResetLink(_link);
      if (_disposed) return;
      _recoverySession = session;
      _error = null;
      _step = PasswordResetCompletionStep.ready;
      _notify();
    } on AccountRecoveryException catch (e) {
      _fail(e);
    } catch (_) {
      _fail(const AccountRecoveryException(AccountRecoveryErrorKind.server));
    }
  }

  /// تعيين كلمة مرور جديدة بعد تأكيد مطابق. true عند اكتمال
  /// التغيير خادميًا؛ كل فشل يبقي إمكان إعادة المحاولة ما دامت
  /// جلسة الاستعادة حية.
  Future<bool> submit(String newPassword, String confirmation) async {
    final session = _recoverySession;
    if (session == null || !canSubmit) return false;
    if (newPassword.length < kMinAccountPasswordLength ||
        newPassword.length > 256) {
      _fail(
        const AccountRecoveryException(AccountRecoveryErrorKind.weakPassword),
      );
      return false;
    }
    if (newPassword != confirmation) {
      _fail(
        const AccountRecoveryException(
          AccountRecoveryErrorKind.passwordMismatch,
        ),
      );
      return false;
    }
    _step = PasswordResetCompletionStep.updating;
    _error = null;
    _notify();
    try {
      _allSessionsRevoked = await _port.completePasswordReset(
        recoverySession: session,
        newPassword: newPassword,
      );
    } on AccountRecoveryException catch (e) {
      // جلسة استعادة ميتة (رابط منتهٍ/غير مفعّل/انتهت الجلسة):
      // لا نموذج إعادة محاولة عبثي بالجلسة نفسها؛ الحل رسالة
      // جديدة. كلمة ضعيفة/شبكة/خادم تبقي الجلسة لإعادة المحاولة.
      if (e.kind == AccountRecoveryErrorKind.invalidResetLink ||
          e.kind == AccountRecoveryErrorKind.unavailable ||
          e.kind == AccountRecoveryErrorKind.sessionExpired) {
        _recoverySession = null;
      }
      _fail(e);
      return false;
    } catch (_) {
      _fail(const AccountRecoveryException(AccountRecoveryErrorKind.server));
      return false;
    }
    _recoverySession = null;
    _error = null;
    _step = PasswordResetCompletionStep.done;
    _notify();
    return true;
  }

  void _fail(AccountRecoveryException e) {
    _error = e;
    _step = PasswordResetCompletionStep.failed;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _recoverySession = null;
    super.dispose();
  }
}
