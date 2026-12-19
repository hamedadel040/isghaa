// SPDX-License-Identifier: AGPL-3.0-or-later
/// استعادة كلمة المرور وحذف الحساب الاختياري في «إصغاء» —
/// منطق خلف منفذ قابل للاختبار، بلا أي اتصال حي في هذا البناء.
///
/// قواعد ثابتة لهذه الطبقة:
/// - الضيف/المحلي كامل دائمًا: الاستعادة والحذف طبقة حساب
///   اختيارية، وفشلهما أو غيابهما لا يحجب شيئًا ولا يمسّ
///   البيانات المحلية (تقدم/عائلة/أطفال/تسجيلات/إعدادات).
/// - لا تنفيذ حي بعد: المنفذ الإنتاجي الوحيد هنا
///   [UnavailableAccountRecoveryPort]، فلا يُرسل بريد فعلي ولا
///   يُحذف حساب فعلي، والواجهة تقول ذلك صراحةً بدل ادعاء نجاح.
///   الاختبارات وحدها تحقن منفذًا وهميًا. قبل التفعيل لمستخدمين
///   يلزم تنفيذ خادمي حقيقي (انظر عقد المنفذ أدناه) واختبار حي
///   وتحديث سياسة الخصوصية بالمضيف وحقوق الحذف.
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
/// - لا حسابات أطفال في الكود: ملفات العائلة والأطفال سجلات
///   محلية يدخلها وليّ الأمر على الجهاز؛ حذف حساب الولي لا
///   يحذفها محليًا، ولا توجد بيانات عائلة خادمية بعد (لا مزامنة).
/// - كلمة مرور تأكيد الحذف لا تُحفظ ولا تُطبع؛ تمرَّر للمنفذ
///   عند ضغط الزر فقط ثم تُنسى، والواجهة تمسح حقلها بعد النجاح.
///
/// عقد التنفيذ الخادمي المستقبلي (غير مبني بعد):
/// - الاستعادة: طلب بريد إعادة تعيين من خادم الحساب المضبوط
///   (مثل GoTrue `POST /auth/v1/recover`) بقالب رسالة عربي/
///   إنجليزي وصفحة/رابط إعادة تعيين آمن منتهي الصلاحية، وردّ
///   موحّد لا يكشف وجود الحساب، وحدود معدل خادمية وSMTP خاص.
/// - الحذف: نقطة خادمية موثّقة بجلسة المستخدم نفسه (مثل Edge
///   Function تتحقق من JWT وكلمة المرور ثم تحذف مستخدم Auth
///   وبياناته الخادمية بمفتاح خدمة لا يصل التطبيق أبدًا)؛ حذف
///   مستخدم Supabase من العميل بالمفتاح العام غير ممكن ولا
///   يُحاوَل. يجب أن يكون الحذف ذرّيًا بقدر الإمكان وأن يردّ
///   نجاحًا فقط بعد اكتماله فعليًا.
library;

import 'package:flutter/foundation.dart';

import 'account_auth.dart' show isPlausibleEmail;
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
      'كلمة المرور غير صحيحة؛ لم يُحذف حسابك.'.tr(language),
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
  };

  @override
  String toString() => 'AccountRecoveryException(${kind.name})';
}

/// منفذ استعادة كلمة المرور وحذف الحساب: الواجهة الوحيدة التي
/// يعرفها المتحكمان والواجهة. لا تنفيذ حي في هذا البناء؛
/// الاختبارات تحقن وهميًا، والإنتاجي [UnavailableAccountRecoveryPort].
abstract interface class AccountRecoveryPort {
  /// هل الخدمة مفعّلة أصلًا؟ false = رسالة صريحة، لا ادعاء إرسال
  /// ولا حذف، ولا يُستدعى أيٌّ من الطريقتين.
  bool get isAvailable;

  /// طلب رسالة إعادة تعيين كلمة المرور لبريد.
  ///
  /// يجب أن ينجح بنفس الشكل سواء وُجد حساب بهذا البريد أم لا
  /// (لا كشف وجود)، وألا يرمي إلا أخطاء مصنّفة
  /// [AccountRecoveryException] (معدل/شبكة/خادم/غير مفعّل).
  Future<void> requestPasswordReset({required String email});

  /// حذف حساب صاحب الجلسة خادميًا بعد إعادة تأكيد كلمة المرور.
  ///
  /// النجاح يعني اكتمال الحذف الخادمي فعليًا (حساب المصادقة
  /// وبياناته الخادمية المرتبطة)؛ أي فشل يرمي خطأ مصنّفًا ولا
  /// يغيّر شيئًا محليًا. [accessToken] سرّ لا يُطبع ولا يُحفظ.
  Future<void> deleteAccount({
    required String accessToken,
    required String password,
  });
}

/// المنفذ الإنتاجي الحالي: غير مفعّل صراحةً. لا شبكة، لا بريد،
/// لا حذف — حتى يُبنى التنفيذ الخادمي ويُختبر حيًا.
class UnavailableAccountRecoveryPort implements AccountRecoveryPort {
  const UnavailableAccountRecoveryPort();

  @override
  bool get isAvailable => false;

  @override
  Future<void> requestPasswordReset({required String email}) async {
    throw const AccountRecoveryException(AccountRecoveryErrorKind.unavailable);
  }

  @override
  Future<void> deleteAccount({
    required String accessToken,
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
  bool get isAvailable => _port.isAvailable;
  bool get isSending => _status == PasswordResetStatus.sending;

  /// طلبات مقبولة داخل النافذة الحالية (للعرض/الاختبار).
  int get acceptedInWindow => _acceptedInWindow;

  /// المتبقي قبل قبول طلب آخر؛ صفر يعني مسموح الآن.
  Duration get remainingCooldown {
    final now = _clock();
    var remaining = Duration.zero;
    final last = _lastAcceptedAt;
    if (last != null) {
      final until = last.add(cooldown).difference(now);
      if (until > remaining) remaining = until;
    }
    final started = _windowStartedAt;
    if (started != null && _acceptedInWindow >= maxRequests) {
      final until = started.add(window).difference(now);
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
  });

  final AccountRecoveryPort _port;
  final String? Function() _accountEmail;
  final String? Function() _accessToken;
  final Future<void> Function() _onDeleted;

  AccountDeletionStep _step = AccountDeletionStep.explanation;
  AccountRecoveryException? _error;
  bool _acknowledged = false;
  String _typedEmail = '';
  bool _localClearFailed = false;
  bool _disposed = false;

  AccountDeletionStep get step => _step;
  AccountRecoveryException? get error => _error;
  bool get isAvailable => _port.isAvailable;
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
    final token = _accessToken();
    if (token == null || token.isEmpty) {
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
      await _port.deleteAccount(accessToken: token, password: password);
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
