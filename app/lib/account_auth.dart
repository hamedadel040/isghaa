// SPDX-License-Identifier: AGPL-3.0-or-later
/// حساب اختياري في «إصغاء» عبر Supabase Auth (GoTrue REST) — عميل
/// التطبيق فقط، بلا أي حزمة جديدة: `http` و`flutter_secure_storage`
/// موجودتان أصلًا في pubspec، فلا مبرر لحزمة Supabase الثقيلة
/// (realtime/storage/postgrest لا نحتاجها في هذه الطبقة).
///
/// قواعد ثابتة لهذه الطبقة:
/// - الضيف/المحلي كامل دائمًا: الحساب اختياري فقط للمزامنة
///   والعائلة لاحقًا، ولا شيء في التطبيق يُحجب خلفه، ولا يُفرض
///   تسجيل عند الفتح أو في أي قسم.
/// - لا مفاتيح في الكود: عنوان المشروع والمفتاح العام (anon /
///   publishable) يُضبطان وقت البناء بـ `--dart-define` فقط
///   ([SupabaseAuthConfig.fromEnvironment]). بلا ضبطٍ تكون الطبقة
///   خاملة تمامًا: لا شبكة، لا قراءة مخزن، وحالة «غير مهيأة»
///   صريحة في الواجهة. المفتاح العام ليس سرًا (حمايته RLS
///   خادميًا)، لكنه لا يُكتب في المصدر حتى لا يرتبط البناء
///   المفتوح بمشروع بعينه؛ ومفتاح service_role ممنوع هنا منعًا
///   باتًا — لا يصل التطبيق أبدًا، ولو ضُبط خطأً مكان المفتاح
///   العام يرفضه [SupabaseAuthConfig.isConfigured] قبل أي طلب
///   (JWT بدور غير anon، أو مفتاح sb_secret_، أو مفتاح مشروع
///   آخر) فتفشل الطبقة مغلقة بدل شحن مفتاح يتجاوز RLS.
/// - كلمة المرور لا تُحفظ ولا تُطبع ولا تدخل رسائل الأخطاء؛
///   تُرسل HTTPS فقط إلى عنوان المشروع المضبوط عند فعل المستخدم
///   الصريح (تسجيل/دخول)، ثم تُنسى من الذاكرة بقدر ما يسمح Dart.
/// - توكنا الجلسة (access + refresh) أسرار: في مخزن المنصة الآمن
///   وحده ([SecureAccountSessionStore])، لا في SharedPreferences
///   ولا النسخ الاحتياطي ولا أي تصدير، و[toString] محجوب.
///   «حذف كل البيانات» يمسحهما (settings.dart).
/// - هذه الطبقة هوية وجلسة فقط؛ مزامنة التقدم (progress_sync.dart)
///   وعائلة الخادم (family_sync.dart) طبقتان منفصلتان بأفعال
///   صريحة فقط داخل قسم الحساب، والعائلة المحلية لا تُرفع أبدًا.
///   مخطط Supabase/RLS مطبق على المشروع الحي جزئيًا (migration
///   موافقة مشاركة تقدم الطفل غير مطبقة بعد فالمشاركة معطّلة
///   مغلقة)، لكن هذا العميل والمزامنة لم يُختبرا ضد خادم حي بعد،
///   واختبار RLS بمستخدمين حقيقيين جاهز ولم يُشغَّل
///   (supabase/RLS-REAL-USERS.md).
/// - استعادة كلمة المرور وحذف الحساب خلف منفذ في
///   account_recovery.dart وتنفيذهما الإنتاجي في
///   account_recovery_client.dart، مشروطين بإعداد وقت البناء
///   (الحذف بالإعدادين هنا، والاستعادة فوقهما رابط عودة HTTPS)؛
///   بلا إعداد كامل يبقيان غير مفعّلين صراحةً في الواجهة.
///
/// عقد GoTrue المستعمل (REST مباشرة):
///   POST {url}/auth/v1/signup            {email,password}
///     -> 200 {access_token,refresh_token,expires_in,user} إن كان
///        تأكيد البريد معطّلًا، أو {user, session:null} إن كان
///        مفعّلًا (ينتظر تأكيد البريد؛ لا جلسة بعد)
///   POST {url}/auth/v1/token?grant_type=password {email,password}
///     -> 200 جلسة | 400 invalid_credentials / email_not_confirmed
///   POST {url}/auth/v1/token?grant_type=refresh_token {refresh_token}
///     -> 200 جلسة جديدة (التدوير يبطل refresh القديم)
///   POST {url}/auth/v1/logout?scope=local  Bearer access_token
///     -> 204 (إبطال جلسة هذا الجهاز فقط، لا كل الأجهزة)
/// كل الطلبات بترويسة apikey = المفتاح العام المضبوط.
///
/// حدّ صريح: لم يُختبر هذا العميل ضد خادم Supabase حي بعد؛
/// الاختبارات وهمية بالكامل (منفذ HTTP محقون). قبل التفعيل
/// لمستخدمين: اختبار حي على مشروع فعلي + ضبط تأكيد البريد
/// وقوالب الرسائل وRLS (docs/account-auth.md).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'i18n.dart';

/// عنوان مشروع Supabase وقت البناء، فارغ افتراضيًا (خامل).
const String kSupabaseUrlFromEnv = String.fromEnvironment(
  'ISGHAA_SUPABASE_URL',
);

/// المفتاح العام (anon/publishable) وقت البناء، فارغ افتراضيًا.
/// ليس سرًا، لكنه لا يُكتب في المصدر (انظر ترويسة الملف).
const String kSupabaseAnonKeyFromEnv = String.fromEnvironment(
  'ISGHAA_SUPABASE_ANON_KEY',
);

/// إعداد Supabase Auth المضبوط وقت البناء.
///
/// [isConfigured] لا يتحقق إلا بعنوان HTTPS صالح ومفتاح عام
/// معقول الشكل؛ أي نقص/فساد = غير مهيأ وتفشل الطبقة مغلقة
/// قبل أي طلب شبكة، ويبقى وضع الضيف كاملًا.
class SupabaseAuthConfig {
  const SupabaseAuthConfig({required this.url, required this.anonKey});

  factory SupabaseAuthConfig.fromEnvironment() => const SupabaseAuthConfig(
    url: kSupabaseUrlFromEnv,
    anonKey: kSupabaseAnonKeyFromEnv,
  );

  /// عنوان المشروع كما ضُبط (قد يحمل `/` أخيرة تُنزع عند البناء).
  final String url;

  /// المفتاح العام anon/publishable — لا يُطبع أبدًا.
  final String anonKey;

  /// العنوان المنظّف بلا شرطة أخيرة، أو null إن كان غير صالح.
  ///
  /// HTTPS إلزامي (كلمات مرور وتوكنات لا تسافر بنص صريح)، ولا
  /// بيانات اعتماد مضمّنة في العنوان، ولا مسار/استعلام: عنوان
  /// مشروع Supabase أصلٌ (origin) فقط. المضيف المحلي مسموح في
  /// debug وحده لاختبار خادم تطوير محلي (supabase start).
  Uri? get baseUri {
    final raw = url.trim();
    if (raw.isEmpty || raw.length > 512) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      return null;
    }
    if (uri.path.isNotEmpty && uri.path != '/') return null;
    final localHost =
        uri.host == 'localhost' ||
        uri.host == '127.0.0.1' ||
        uri.host == '10.0.2.2';
    if (uri.scheme == 'https') {
      // لا منفذ غريب على مضيف عام؟ منفذ صريح مسموح (وكيل عكسي
      // ذاتي الاستضافة)، لكن بلا مسار كما أعلاه.
      return uri.replace(path: '');
    }
    if (uri.scheme == 'http' && localHost && kDebugMode) {
      return uri.replace(path: '');
    }
    return null;
  }

  bool get isConfigured {
    final base = baseUri;
    final key = anonKey.trim();
    if (base == null ||
        key.length < 20 ||
        key.length > 4096 ||
        key.contains(RegExp(r'\s'))) {
      return false;
    }
    return _isPublicKeyFor(key, base);
  }

  /// المفتاح العام وحده مقبول: `sb_publishable_…` الحديث، أو JWT
  /// قديم بدور `anon` حصرًا. أي JWT بدور آخر (service_role
  /// خصوصًا — يتجاوز RLS) أو `sb_secret_…` أو JWT مشوّه يُرفض،
  /// فلا يتحول خطأ ضبط وقت البناء إلى مفتاح مميز داخل التطبيق.
  /// المفتاح المبهم غير JWT مقبول (وكيل/استضافة ذاتية) ما دام
  /// ليس بصيغة سرية معروفة. وإن حمل JWT حقل `ref` وكان المضيف
  /// `<ref>.supabase.co` وجب تطابقهما: مفتاح مشروع آخر خطأ ضبط
  /// يفشل مغلقًا بدل أخطاء خادمية غامضة. فك الحمولة قراءة فقط
  /// بلا تحقق توقيع — الغرض رفض المميز، والخادم وحده يتحقق.
  static bool _isPublicKeyFor(String key, Uri base) {
    if (key.startsWith('sb_secret_')) return false;
    if (key.startsWith('sb_publishable_')) return key.length >= 30;
    final parts = key.split('.');
    if (parts.length != 3) return true;
    try {
      var payload = parts[1].replaceAll('-', '+').replaceAll('_', '/');
      payload = payload.padRight((payload.length + 3) ~/ 4 * 4, '=');
      final decoded = jsonDecode(utf8.decode(base64Decode(payload)));
      if (decoded is! Map<String, dynamic>) return false;
      if (decoded['role'] != 'anon') return false;
      final ref = decoded['ref'];
      if (ref is String &&
          ref.isNotEmpty &&
          base.host.endsWith('.supabase.co') &&
          base.host.split('.').first != ref) {
        return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  String toString() =>
      'SupabaseAuthConfig(configured: $isConfigured, '
      'host: ${baseUri?.host ?? '—'}, anonKey: (مضبوط وقت البناء))';
}

/// مستخدم الحساب كما يعيده GoTrue (حقول العرض فقط).
class AccountUser {
  const AccountUser({required this.id, required this.email});

  /// معرّف المستخدم الخادمي (UUID)؛ ليس سرًا لكن لا يُعرض.
  final String id;

  /// البريد كما سجّله المستخدم؛ يُعرض له وحده في قسم الحساب.
  final String email;

  @override
  bool operator ==(Object other) =>
      other is AccountUser && other.id == id && other.email == email;

  @override
  int get hashCode => Object.hash(id, email);

  @override
  String toString() => 'AccountUser(email: $email)';
}

/// جلسة حساب حية: توكن وصول قصير + توكن تحديث دوّار + انتهاء.
///
/// التوكنان أسرار: لا يظهران في [toString] ولا في أي رسالة خطأ،
/// واستعمالهما الوحيد ترويسات طلبات Supabase المضبوطة.
class AccountSession {
  const AccountSession({
    required this.user,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  /// من رد GoTrue (دخول/تسجيل بلا تأكيد/تحديث). يرمي
  /// [FormatException] إن نقص توكن أو انتهاء معقول؛ الرد المشوّه
  /// لا يُحفظ ولا يُستعمل. [now] لحساب الانتهاء من `expires_in`
  /// (ثوانٍ) إن غاب `expires_at` (epoch ثوانٍ في GoTrue).
  factory AccountSession.fromAuthJson(
    Map<String, dynamic> json, {
    required DateTime now,
  }) {
    final access = json['access_token'];
    final refresh = json['refresh_token'];
    if (!_looksLikeToken(access) || !_looksLikeToken(refresh)) {
      throw const FormatException('session tokens missing');
    }
    final userJson = json['user'];
    if (userJson is! Map<String, dynamic>) {
      throw const FormatException('session user missing');
    }
    final id = userJson['id'];
    final email = userJson['email'];
    if (id is! String || id.isEmpty || id.length > 128) {
      throw const FormatException('session user id missing');
    }
    final expiresAt = _parseExpiry(json, now);
    if (expiresAt == null) {
      throw const FormatException('session expiry missing');
    }
    return AccountSession(
      user: AccountUser(
        id: id,
        email: email is String && email.length <= 320 ? email : '',
      ),
      accessToken: (access as String).trim(),
      refreshToken: (refresh as String).trim(),
      expiresAt: expiresAt,
    );
  }

  /// من JSON المخزن الآمن، أو null إن كان مشوّهًا/ناقصًا (عندها
  /// يعامل كأنه لا جلسة ويبقى المستخدم ضيفًا كاملًا).
  static AccountSession? fromStorageJson(String? raw, {DateTime? now}) {
    if (raw == null || raw.isEmpty || raw.length > 32768) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final access = decoded['access_token'];
      final refresh = decoded['refresh_token'];
      final rawExpiry = decoded['expires_at'];
      final expiresAt = rawExpiry is String
          ? DateTime.tryParse(rawExpiry)
          : null;
      final id = decoded['user_id'];
      final email = decoded['email'];
      // سقف الانتهاء نفسه في fromAuthJson: طابع مخزّن أبعد من
      // ٣٠ يومًا لا يمكن أن يكون جلسة كتبها التطبيق، وقبوله
      // كان يمنع التجديد أبدًا فتُرفض المزامنة 401 بلا مخرج
      // إلا خروج يدوي، رغم بقاء توكن تحديث صالح.
      if (!_looksLikeToken(access) ||
          !_looksLikeToken(refresh) ||
          expiresAt == null ||
          expiresAt.isAfter(
            (now ?? DateTime.now()).add(const Duration(days: 30)),
          ) ||
          id is! String ||
          id.isEmpty ||
          id.length > 128) {
        return null;
      }
      return AccountSession(
        user: AccountUser(
          id: id,
          email: email is String && email.length <= 320 ? email : '',
        ),
        accessToken: (access as String).trim(),
        refreshToken: (refresh as String).trim(),
        expiresAt: expiresAt,
      );
    } catch (_) {
      return null;
    }
  }

  static bool _looksLikeToken(Object? value) =>
      value is String &&
      value.trim().isNotEmpty &&
      value.length <= 8192 &&
      !value.contains(RegExp(r'\s'));

  static DateTime? _parseExpiry(Map<String, dynamic> json, DateTime now) {
    // سقف ٣٠ يومًا: انتهاء أبعد من ذلك ردّ مشوّه/مصنع لا يُحفظ
    // (توكن وصول Supabase الافتراضي ساعة واحدة).
    final cap = now.add(const Duration(days: 30));
    final epoch = json['expires_at'];
    if (epoch is num && epoch.isFinite && epoch > 0) {
      // الحد قبل البناء: epoch ضخم (رد خادم/وسيط مشوّه) كان
      // يرمي RangeError من DateTime بدل FormatException التي
      // يعالجها المستدعي، فينهار الدخول بدل رفض الرد.
      if (epoch * 1000 >= cap.millisecondsSinceEpoch) return null;
      return DateTime.fromMillisecondsSinceEpoch(
        (epoch * 1000).round(),
        isUtc: true,
      );
    }
    final seconds = json['expires_in'];
    if (seconds is num &&
        seconds.isFinite &&
        seconds > 0 &&
        seconds <= 30 * 24 * 3600) {
      return now.add(Duration(seconds: seconds.toInt()));
    }
    return null;
  }

  final AccountUser user;

  /// سر — لا يُطبع أبدًا.
  final String accessToken;

  /// سر دوّار — لا يُطبع أبدًا؛ استعماله يبطله خادميًا.
  final String refreshToken;

  /// لحظة انتهاء توكن الوصول كما حددها الخادم.
  final DateTime expiresAt;

  /// توكن الوصول ما زال صالحًا عند [now] مع هامش مبكر: جلسة
  /// تنتهي خلال [skew] تُحدَّث قبل الاستعمال بدل أن تُرفض.
  bool isAccessUsableAt(
    DateTime now, {
    Duration skew = const Duration(seconds: 60),
  }) => now.isBefore(expiresAt.subtract(skew));

  /// JSON المخزن الآمن وحده؛ لا يُستعمل لأي تصدير/نسخ احتياطي.
  String toStorageJson() => jsonEncode({
    'user_id': user.id,
    'email': user.email,
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'expires_at': expiresAt.toUtc().toIso8601String(),
  });

  @override
  bool operator ==(Object other) =>
      other is AccountSession &&
      other.user == user &&
      other.accessToken == accessToken &&
      other.refreshToken == refreshToken &&
      other.expiresAt == expiresAt;

  @override
  int get hashCode => Object.hash(user, accessToken, refreshToken, expiresAt);

  /// محجوب دائمًا: لا توكنات في أي سجل أو رسالة.
  @override
  String toString() =>
      'AccountSession(email: ${user.email}, '
      'expiresAt: ${expiresAt.toIso8601String()}, tokens: (محفوظة محليًا))';
}

/// نتيجة إنشاء حساب: جلسة فورية، أو انتظار تأكيد البريد.
sealed class SignUpOutcome {
  const SignUpOutcome();
}

/// تأكيد البريد معطّل خادميًا: جلسة حية فورًا.
class SignUpSignedIn extends SignUpOutcome {
  const SignUpSignedIn(this.session);
  final AccountSession session;
}

/// تأكيد البريد مفعّل: أُنشئ الحساب ولا جلسة بعد حتى يؤكد
/// المستخدم بريده ثم يسجّل الدخول. لا ندّعي دخولًا لم يحدث.
class SignUpNeedsEmailConfirmation extends SignUpOutcome {
  const SignUpNeedsEmailConfirmation(this.email);
  final String email;
}

/// تصنيف أخطاء الحساب لرسائل عربية/إنجليزية/إندونيسية صادقة،
/// بلا تسريب تفاصيل خادمية خام أو أسرار للمستخدم أو السجلات.
enum AccountErrorKind {
  /// البناء غير مهيأ (لا عنوان/مفتاح وقت البناء) — لا شبكة أصلًا.
  notConfigured,

  /// بريد غير صالح الشكل (تحقق محلي أو خادمي).
  invalidEmail,

  /// كلمة مرور أقصر من الحد الأدنى أو مرفوضة بسياسة الخادم.
  weakPassword,

  /// بيانات دخول خاطئة. رسالة واحدة للبريد/كلمة المرور معًا
  /// حتى لا نكشف أيّهما الخطأ (ولا وجود الحساب من عدمه).
  invalidCredentials,

  /// الحساب موجود لكن بريده غير مؤكد بعد.
  emailNotConfirmed,

  /// بريد مسجل أصلًا عند إنشاء حساب جديد.
  emailAlreadyRegistered,

  /// حد معدل خادمي (محاولات كثيرة) — انتظر ثم حاول.
  rateLimited,

  /// لا شبكة/مهلة/تعذّر وصول؛ الجلسة المحلية لا تُمسّ.
  network,

  /// الجلسة انتهت أو أُبطلت خادميًا؛ يعود المستخدم ضيفًا كاملًا.
  sessionExpired,

  /// رد خادمي غير مفهوم أو خطأ خادم؛ لا تفاصيل خام.
  server,
}

/// خطأ حساب مصنّف؛ [messageFor] هي النص الوحيد المعروض.
class AccountAuthException implements Exception {
  const AccountAuthException(this.kind);

  final AccountErrorKind kind;

  /// رسالة المستخدم بلغة الواجهة. المصدر عربي ويُترجم عبر
  /// kEnglishUi/kIndonesianUi كبقية نصوص الأقسام الفرعية.
  String messageFor(AppLanguage language) => switch (kind) {
    AccountErrorKind.notConfigured =>
      'الحساب غير مهيأ في هذا البناء بعد؛ الاستخدام كضيف كامل وكل بياناتك على جهازك.'
          .tr(language),
    AccountErrorKind.invalidEmail => 'أدخل بريدًا إلكترونيًا صحيحًا.'.tr(
      language,
    ),
    AccountErrorKind.weakPassword =>
      'كلمة المرور قصيرة أو مرفوضة؛ اختر كلمة أطول (٨ أحرف على الأقل).'.tr(
        language,
      ),
    AccountErrorKind.invalidCredentials =>
      'البريد أو كلمة المرور غير صحيحة.'.tr(language),
    AccountErrorKind.emailNotConfirmed =>
      'بريدك غير مؤكد بعد؛ افتح رسالة التأكيد في بريدك ثم سجّل الدخول.'.tr(
        language,
      ),
    AccountErrorKind.emailAlreadyRegistered =>
      'هذا البريد مسجل أصلًا؛ سجّل الدخول بدل إنشاء حساب جديد.'.tr(language),
    AccountErrorKind.rateLimited =>
      'محاولات كثيرة في وقت قصير؛ انتظر قليلًا ثم حاول مجددًا.'.tr(language),
    AccountErrorKind.network =>
      'تعذّر الوصول إلى خادم الحساب؛ تحقق من الاتصال وحاول مجددًا. استخدامك كضيف لا يتأثر.'
          .tr(language),
    AccountErrorKind.sessionExpired =>
      'انتهت جلستك؛ سجّل الدخول مجددًا متى شئت. بياناتك المحلية كما هي.'.tr(
        language,
      ),
    AccountErrorKind.server =>
      'حدث خطأ في خادم الحساب؛ حاول مجددًا بعد قليل.'.tr(language),
  };

  @override
  String toString() => 'AccountAuthException(${kind.name})';
}

/// تحقق محلي خفيف من شكل البريد قبل أي شبكة: يرفض الفراغ
/// والمسافات وغياب `@`/النطاق، ولا يدّعي أكثر من الشكل —
/// الحسم للخادم وتأكيد البريد.
bool isPlausibleEmail(String email) {
  final value = email.trim();
  if (value.isEmpty || value.length > 320) return false;
  if (value.contains(RegExp(r'\s'))) return false;
  final at = value.indexOf('@');
  if (at <= 0 || at != value.lastIndexOf('@')) return false;
  final domain = value.substring(at + 1);
  return domain.contains('.') &&
      !domain.startsWith('.') &&
      !domain.endsWith('.') &&
      !domain.contains('..');
}

/// الحد الأدنى المحلي لكلمة المرور؛ سياسة الخادم قد تكون أشد
/// وتُترجم رسالتها إلى [AccountErrorKind.weakPassword].
const int kMinAccountPasswordLength = 8;

/// منفذ مصادقة الحساب: الواجهة الوحيدة التي تعرفها الطبقة
/// العليا (المتحكم والواجهة). التنفيذ الإنتاجي
/// [SupabaseAuthClient]؛ الاختبارات تستعمل وهميًا بلا شبكة.
abstract interface class AccountAuthPort {
  /// هل البناء مهيأ أصلًا؟ false = خامل، لا شبكة ولا مخزن.
  bool get isConfigured;

  /// إنشاء حساب ببريد وكلمة مرور.
  Future<SignUpOutcome> signUp({
    required String email,
    required String password,
  });

  /// تسجيل دخول ببريد وكلمة مرور -> جلسة حية.
  Future<AccountSession> signIn({
    required String email,
    required String password,
  });

  /// تحديث جلسة بتوكن التحديث الدوّار -> جلسة جديدة.
  /// انتهاء/إبطال التوكن = [AccountErrorKind.sessionExpired].
  Future<AccountSession> refresh(String refreshToken);

  /// إبطال جلسة هذا الجهاز خادميًا (scope=local). أفضل-جهد:
  /// فشله لا يمنع الخروج المحلي أبدًا.
  Future<void> signOut(String accessToken);
}

/// عميل Supabase Auth (GoTrue) عبر REST مباشرة بحزمة `http`
/// الموجودة أصلًا. [httpClient] محقون للاختبارات الوهمية؛
/// الإنتاجي ينشئ عميلًا لكل طلب ويغلقه (لا اتصال دائم).
class SupabaseAuthClient implements AccountAuthPort {
  SupabaseAuthClient({
    required this.config,
    this._httpClient,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 20),
  }) : _clock = clock ?? DateTime.now;

  factory SupabaseAuthClient.fromEnvironment({http.Client? httpClient}) =>
      SupabaseAuthClient(
        config: SupabaseAuthConfig.fromEnvironment(),
        httpClient: httpClient,
      );

  final SupabaseAuthConfig config;
  final Duration timeout;
  final http.Client? _httpClient;
  final DateTime Function() _clock;

  @override
  bool get isConfigured => config.isConfigured;

  Uri _endpoint(String path, [Map<String, String>? query]) =>
      config.baseUri!.replace(path: path, queryParameters: query);

  Map<String, String> get _headers => {
    'apikey': config.anonKey.trim(),
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  @override
  Future<SignUpOutcome> signUp({
    required String email,
    required String password,
  }) async {
    _validateCredentials(email, password);
    final json = await _postJson(_endpoint('/auth/v1/signup'), {
      'email': email.trim(),
      'password': password,
    });
    // جلسة فورية إن كان تأكيد البريد معطّلًا؛ وإلا {user} بلا
    // توكنات. التمييز بوجود access_token لا بشكل الرد الكلي.
    if (json['access_token'] is String) {
      return SignUpSignedIn(_sessionFrom(json));
    }
    // انتظار التأكيد يُدّعى فقط برد GoTrue المفهوم: مستخدم
    // بمعرّف وبريد يطابق المطلوب (بلا حساسية حالة) ولا جلسة.
    // جسم فارغ/مشوّه أو بريد شخص آخر كان يظهر «أُنشئ حسابك
    // وأكّد بريدك» بلا أي دليل إنشاء.
    final user = json['user'];
    final userId = user is Map<String, dynamic> ? user['id'] : null;
    final confirmedEmail = user is Map<String, dynamic> ? user['email'] : null;
    if (json['session'] != null ||
        userId is! String ||
        userId.isEmpty ||
        userId.length > 128 ||
        confirmedEmail is! String ||
        !isPlausibleEmail(confirmedEmail) ||
        confirmedEmail.trim().toLowerCase() != email.trim().toLowerCase()) {
      throw const AccountAuthException(AccountErrorKind.server);
    }
    return SignUpNeedsEmailConfirmation(confirmedEmail.trim());
  }

  @override
  Future<AccountSession> signIn({
    required String email,
    required String password,
  }) async {
    _validateCredentials(email, password);
    final json = await _postJson(
      _endpoint('/auth/v1/token', {'grant_type': 'password'}),
      {'email': email.trim(), 'password': password},
    );
    return _sessionFrom(json);
  }

  @override
  Future<AccountSession> refresh(String refreshToken) async {
    _requireConfigured();
    if (refreshToken.trim().isEmpty) {
      throw const AccountAuthException(AccountErrorKind.sessionExpired);
    }
    try {
      final json = await _postJson(
        _endpoint('/auth/v1/token', {'grant_type': 'refresh_token'}),
        {'refresh_token': refreshToken},
      );
      return _sessionFrom(json);
    } on AccountAuthException catch (e) {
      // رفض توكن التحديث (منتهٍ/مُبطل/مُدوَّر أصلًا) يعني جلسة
      // ميتة لا خطأ بيانات دخول؛ الشبكة/المعدل يبقيان كما هما
      // حتى لا نمسح جلسة قد تعود صالحة عند عودة الاتصال.
      // خطأ خادم عابر (5xx/رد مشوّه) ليس موت جلسة: يبقى
      // sessionExpired لرفض التوكن الصريح وحده، وإلا مسح عطل
      // خادمي مؤقت جلسة صالحة وأعلن انتهاءً لم يحدث.
      if (e.kind == AccountErrorKind.invalidCredentials) {
        throw const AccountAuthException(AccountErrorKind.sessionExpired);
      }
      rethrow;
    }
  }

  @override
  Future<void> signOut(String accessToken) async {
    _requireConfigured();
    // أفضل-جهد بلا رمي: الخروج المحلي يتم مهما حدث هنا.
    try {
      await _send(
        (client) => client.post(
          _endpoint('/auth/v1/logout', {'scope': 'local'}),
          headers: {..._headers, 'Authorization': 'Bearer $accessToken'},
        ),
      );
    } catch (_) {
      // صامت مقصودًا: لا أسرار ولا تفاصيل في أي سجل.
    }
  }

  void _validateCredentials(String email, String password) {
    _requireConfigured();
    if (!isPlausibleEmail(email)) {
      throw const AccountAuthException(AccountErrorKind.invalidEmail);
    }
    if (password.length < kMinAccountPasswordLength || password.length > 256) {
      throw const AccountAuthException(AccountErrorKind.weakPassword);
    }
  }

  void _requireConfigured() {
    if (!isConfigured) {
      throw const AccountAuthException(AccountErrorKind.notConfigured);
    }
  }

  AccountSession _sessionFrom(Map<String, dynamic> json) {
    try {
      return AccountSession.fromAuthJson(json, now: _clock());
    } on FormatException {
      throw const AccountAuthException(AccountErrorKind.server);
    }
  }

  Future<http.Response> _send(
    Future<http.Response> Function(http.Client client) run,
  ) async {
    final injected = _httpClient;
    if (injected != null) return run(injected).timeout(timeout);
    final client = http.Client();
    try {
      return await run(client).timeout(timeout);
    } finally {
      client.close();
    }
  }

  /// POST JSON وتصنيف كل فشل؛ لا يُعاد نص الخادم الخام أبدًا.
  Future<Map<String, dynamic>> _postJson(
    Uri uri,
    Map<String, Object?> body,
  ) async {
    _requireConfigured();
    final http.Response response;
    try {
      response = await _send(
        (client) => client.post(uri, headers: _headers, body: jsonEncode(body)),
      );
    } on TimeoutException {
      throw const AccountAuthException(AccountErrorKind.network);
    } on http.ClientException {
      throw const AccountAuthException(AccountErrorKind.network);
    } catch (_) {
      // أي فشل نقل آخر (DNS/TLS/مقبس) شبكةٌ في وجه المستخدم؛
      // لا تفاصيل داخلية تتسرب.
      throw const AccountAuthException(AccountErrorKind.network);
    }
    if (response.bodyBytes.length > 256 * 1024) {
      throw const AccountAuthException(AccountErrorKind.server);
    }
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      json = null;
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (json == null) {
        throw const AccountAuthException(AccountErrorKind.server);
      }
      return json;
    }
    throw AccountAuthException(_classifyError(response.statusCode, json));
  }

  /// تصنيف خطأ GoTrue من `error_code`/`code`/`msg` دون عرض أي
  /// منها. الأشكال المعروفة: {error_code,msg} حديثًا،
  /// و{error,error_description} قديمًا، و{code,message} أحيانًا.
  AccountErrorKind _classifyError(int status, Map<String, dynamic>? json) {
    if (status == 429) return AccountErrorKind.rateLimited;
    final code = [
      json?['error_code'],
      json?['code'],
      json?['error'],
    ].whereType<String>().join(' ').toLowerCase();
    final message = [
      json?['msg'],
      json?['message'],
      json?['error_description'],
    ].whereType<String>().join(' ').toLowerCase();
    final haystack = '$code $message';
    if (haystack.contains('email_not_confirmed') ||
        haystack.contains('email not confirmed')) {
      return AccountErrorKind.emailNotConfirmed;
    }
    if (haystack.contains('user_already_exists') ||
        haystack.contains('already registered') ||
        haystack.contains('already exists')) {
      return AccountErrorKind.emailAlreadyRegistered;
    }
    if (haystack.contains('weak_password') ||
        haystack.contains('password should be') ||
        haystack.contains('password is too')) {
      return AccountErrorKind.weakPassword;
    }
    if (haystack.contains('invalid_credentials') ||
        haystack.contains('invalid login credentials') ||
        haystack.contains('invalid_grant')) {
      return AccountErrorKind.invalidCredentials;
    }
    if (haystack.contains('validation_failed') ||
        haystack.contains('invalid email') ||
        haystack.contains('unable to validate email')) {
      return AccountErrorKind.invalidEmail;
    }
    if (status == 400 || status == 401 || status == 403) {
      // رفض مصادقة غير مصنّف: رسالة بيانات الدخول العامة آمنة
      // ولا تكشف وجود الحساب من عدمه.
      return AccountErrorKind.invalidCredentials;
    }
    return AccountErrorKind.server;
  }
}

/// حفظ جلسة الحساب محليًا. قابل للاستبدال في الاختبارات؛
/// التنفيذ الإنتاجي الوحيد [SecureAccountSessionStore].
abstract interface class AccountSessionStore {
  /// الجلسة المحفوظة، أو null إن لم يسجّل أحد أو كان المحفوظ
  /// مشوّهًا (عندها ضيف كامل، لا عطل).
  Future<AccountSession?> load();

  Future<void> save(AccountSession session);

  /// مسح الجلسة من الجهاز نهائيًا (خروج/حذف شامل/انتهاء).
  Future<void> clear();
}

/// عدّاد إبطال جلسة الحساب داخل العملية: أي مسح للجلسة من
/// شاشة أخرى («حذف كل البيانات» في الإعدادات) يرفعه، فيلاحظ
/// [AccountController] أن نسخته في الذاكرة لم تعد صالحة ولا
/// يعيد استعمال توكن مُسح من الجهاز. لا يحمل أي قيمة سرية.
final ValueNotifier<int> _accountSessionEpochNotifier = ValueNotifier<int>(0);
int get accountSessionEpoch => _accountSessionEpochNotifier.value;
void _bumpAccountSessionEpoch() => _accountSessionEpochNotifier.value++;

/// مفتاح مُتحقق PKCE لطلب استعادة كلمة مرور جارٍ في المخزن
/// الآمن (account_recovery_client.dart). معرّف هنا لأن مسح
/// جلسة الحساب (خروج/حذف شامل/حذف حساب) يلغيه معها: طلب
/// استعادة معلّق لا ينجو من مسح بيانات الحساب على الجهاز.
const String kPasswordResetPkceStorageKey = 'isghaa.password_reset_pkce.v1';

/// جلسة الحساب في مخزن المنصة الآمن عبر flutter_secure_storage
/// (Android KeyStore / iOS Keychain)، قيمة JSON واحدة تحت مفتاح
/// مخصص فلا تختلط بحالة التطبيق ولا تدخل النسخ الاحتياطي.
class SecureAccountSessionStore implements AccountSessionStore {
  const SecureAccountSessionStore([
    this._storage = const FlutterSecureStorage(),
  ]);

  final FlutterSecureStorage _storage;

  static const String storageKey = 'isghaa.account_session.v1';

  @override
  Future<AccountSession?> load() async =>
      AccountSession.fromStorageJson(await _storage.read(key: storageKey));

  @override
  Future<void> save(AccountSession session) =>
      _storage.write(key: storageKey, value: session.toStorageJson());

  @override
  Future<void> clear() async {
    await _storage.delete(key: storageKey);
    await _storage.delete(key: kPasswordResetPkceStorageKey);
    _bumpAccountSessionEpoch();
  }
}

/// مخزن ذاكرة للاختبارات والمعاينات؛ لا يحفظ شيئًا على الجهاز.
class MemoryAccountSessionStore implements AccountSessionStore {
  MemoryAccountSessionStore([this._session]);

  AccountSession? _session;
  int loadCount = 0;
  int saveCount = 0;
  int clearCount = 0;

  AccountSession? get current => _session;

  @override
  Future<AccountSession?> load() async {
    loadCount++;
    return _session;
  }

  @override
  Future<void> save(AccountSession session) async {
    saveCount++;
    _session = session;
  }

  @override
  Future<void> clear() async {
    clearCount++;
    _session = null;
    _bumpAccountSessionEpoch();
  }
}

/// حالة الحساب المعروضة. الضيف هو الأصل الكامل؛ بقية الحالات
/// طبقة اختيارية فوقه لا تحجب شيئًا.
enum AccountStatus {
  /// البناء غير مهيأ: لا حساب أصلًا في هذا البناء، ضيف كامل.
  notConfigured,

  /// لم تُقرأ الجلسة المحفوظة بعد (لحظة فتح قسم الحساب فقط؛
  /// لا ينتظرها أي قسم آخر).
  restoring,

  /// ضيف: لا جلسة، والاستخدام كامل محليًا.
  guest,

  /// عملية جارية (دخول/تسجيل/خروج/تحديث).
  busy,

  /// مسجّل الدخول بجلسة حية.
  signedIn,

  /// أُنشئ الحساب وينتظر تأكيد البريد؛ لا جلسة بعد.
  awaitingEmailConfirmation,
}

/// متحكم الحساب الاختياري: يستعيد الجلسة كسولًا عند فتح قسم
/// الحساب فقط، ويحدّثها عند الحاجة، ويعود ضيفًا عند انتهائها.
///
/// - لا يُنشأ ولا يُستدعى عند فتح التطبيق؛ لا شبكة إلا بفعل
///   مستخدم صريح أو تحديث جلسة محفوظة منتهية الوصول عند فتح
///   قسم الحساب نفسه.
/// - فشل شبكة عند التحديث لا يمسح الجلسة (قد تعود صالحة)؛
///   رفض خادمي صريح يمسحها ويعلن الانتهاء مرة واحدة.
/// - عملية واحدة في كل مرة: ضغطة مزدوجة لا تطلق طلبين.
class AccountController extends ChangeNotifier {
  AccountController({
    required AccountAuthPort auth,
    required this._store,
    DateTime Function()? clock,
  }) : _auth = auth,
       _clock = clock ?? DateTime.now,
       _status = auth.isConfigured
           ? AccountStatus.restoring
           : AccountStatus.notConfigured {
    // مسح خارجي (حذف شامل من الإعدادات) يُسقط نسخة الذاكرة فورًا
    // لا عند أول استعمال تالٍ: قسم عائلة/مزامنة حي تحت شاشة
    // الإعدادات كان يعرض لقطة حساب مُسحت بياناته حتى تفاعل تالٍ.
    _accountSessionEpochNotifier.addListener(_syncWithExternalClear);
  }

  /// الإنتاجي: إعداد dart-define + مخزن المنصة الآمن.
  factory AccountController.production() => AccountController(
    auth: SupabaseAuthClient.fromEnvironment(),
    store: const SecureAccountSessionStore(),
  );

  final AccountAuthPort _auth;
  final AccountSessionStore _store;
  final DateTime Function() _clock;

  AccountStatus _status;
  AccountSession? _session;
  AccountAuthException? _error;
  String? _pendingConfirmationEmail;
  bool _sessionExpiredNotice = false;
  bool _accountDeletedNotice = false;
  bool _restoreStarted = false;

  /// استعادة جارية يشاركها كل منتظر (دخول/تسجيل أثناءها ينتظر
  /// نتيجتها بدل أن يُرفض صامتًا أو يدهس جلستها).
  Future<void>? _restoreFuture;
  int _seenEpoch = accountSessionEpoch;

  /// تحديث جلسة جارٍ يشاركه كل طالب جلسة صالحة (مزامنة تقدم
  /// وعائلة معًا مثلًا) بدل أن يرجع الثاني بلا جلسة أو يدور
  /// توكن التحديث مرتين فيبطل أحدهما الآخر.
  Future<AccountSession?>? _refreshInFlight;
  Object? _refreshFailureHandledFor;
  bool _disposed = false;

  AccountStatus get status => _status;

  /// الجلسة الحية إن وُجدت؛ التوكنات لا تُعرض في الواجهة.
  AccountSession? get session => _session;

  AccountUser? get user => _session?.user;

  bool get isSignedIn => _status == AccountStatus.signedIn && _session != null;

  bool get isBusy => _status == AccountStatus.busy;

  /// آخر خطأ مصنّف للعرض؛ يُمسح عند بدء عملية جديدة.
  AccountAuthException? get error => _error;

  /// بريد ينتظر التأكيد بعد إنشاء حساب (للعرض فقط).
  String? get pendingConfirmationEmail => _pendingConfirmationEmail;

  /// انتهت جلسة محفوظة وعدنا ضيوفًا: إشعار يُعرض مرة ويُستهلك.
  bool get hasSessionExpiredNotice => _sessionExpiredNotice;

  void consumeSessionExpiredNotice() {
    if (!_sessionExpiredNotice) return;
    _sessionExpiredNotice = false;
    _notify();
  }

  /// حُذف الحساب خادميًا عبر تدفق الحذف (account_recovery.dart)
  /// وعدنا ضيوفًا: إشعار يُعرض في قسم الحساب حتى عملية جديدة.
  bool get hasAccountDeletedNotice => _accountDeletedNotice;

  /// مسح الجلسة المحلية بعد حذف خادمي مؤكد فقط (يناديه تدفق
  /// الحذف عند نجاح منفذه؛ أبدًا عند فشله). البيانات المحلية
  /// الأخرى لا تُمسّ، والاستخدام كضيف كامل فورًا.
  Future<void> handleAccountDeleted() async {
    await _clearLocalSession();
    _pendingConfirmationEmail = null;
    _sessionExpiredNotice = false;
    _accountDeletedNotice = true;
    _setGuest();
  }

  /// استعادة كسولة عند فتح قسم الحساب: قراءة المخزن الآمن،
  /// وتحديث توكن الوصول المنتهي مرة واحدة. بلا إعداد لا يحدث
  /// شيء أصلًا (لا مخزن ولا شبكة). آمنة عند التكرار.
  Future<void> restore() {
    if (!_auth.isConfigured) return Future<void>.value();
    final running = _restoreFuture;
    if (running != null) return running;
    if (_restoreStarted) return Future<void>.value();
    _restoreStarted = true;
    late final Future<void> future;
    future = _restore().whenComplete(() {
      if (identical(_restoreFuture, future)) _restoreFuture = null;
    });
    _restoreFuture = future;
    return future;
  }

  Future<void> _restore() async {
    _seenEpoch = accountSessionEpoch;
    final epochAtStart = accountSessionEpoch;
    final AccountSession? saved;
    try {
      saved = await _store.load();
    } catch (_) {
      // مخزن آمن معطّل لا يكسر شيئًا: ضيف كامل، ويمكن الدخول
      // من جديد (الحفظ عندها قد يفشل ويُعلن وقتها).
      _setGuest();
      return;
    }
    if (accountSessionEpoch != epochAtStart) {
      // مُسحت بيانات الحساب أثناء القراءة (حذف شامل): لا تُبعث
      // جلسة قرأناها قبل المسح، وتُعاد الاستعادة عند فتح تالٍ.
      _restoreStarted = false;
      _setGuest();
      return;
    }
    if (saved == null) {
      _setGuest();
      return;
    }
    if (saved.isAccessUsableAt(_clock())) {
      _session = saved;
      _status = AccountStatus.signedIn;
      _notify();
      return;
    }
    // توكن وصول منتهٍ: تحديث واحد بتوكن التحديث الدوّار.
    // الجلسة المحفوظة تُسند قبل التحديث حتى تبقى لوحة المسجّل
    // ظاهرة أثناءه (busy يعطّل أزرارها) بدل نموذج دخول يظهر
    // فجأة لمسجّل أصلًا؛ isSignedIn يبقى false حتى ينجح
    // التحديث، وفشله يمسحها عبر مساراته تحت.
    _session = saved;
    try {
      final refreshed = await _refreshAndPersist(saved.refreshToken);
      if (refreshed == null) {
        // مسح خارجي أثناء التحديث: الجلسة الجديدة تُركت عمدًا.
        _restoreStarted = false;
        _setGuest();
      }
    } on AccountAuthException catch (e) {
      if (e.kind == AccountErrorKind.sessionExpired) {
        await _clearLocalSession();
        _sessionExpiredNotice = true;
        _setGuest();
      } else {
        // شبكة/معدل: الجلسة المحفوظة تبقى لمحاولة لاحقة،
        // والمستخدم ضيف كامل في هذه الأثناء بلا حجب.
        _error = e;
        _setGuest(keepError: true);
        _restoreStarted = false;
      }
    }
  }

  /// دخول/تسجيل قبل أي استعادة أو أثناءها: انتظر الاستعادة
  /// أولًا (تبدأ هنا إن لم تبدأ) بدل رفض صامت لمجرد أن قسم
  /// الحساب لم يُفتح بعد، وبدل دهس جلسة تستعيدها. فشل
  /// الاستعادة نفسه لا يحجب محاولة صريحة من المستخدم.
  Future<void> _awaitRestore() async {
    if (_status != AccountStatus.restoring) return;
    try {
      await restore();
    } catch (_) {
      // _beginOperation يرفض إن بقيت الحالة restoring.
    }
  }

  /// إنشاء حساب. نجاح بجلسة = دخول فوري؛ نجاح بتأكيد بريد =
  /// حالة انتظار صريحة بلا جلسة مدّعاة.
  Future<bool> signUp({required String email, required String password}) async {
    await _awaitRestore();
    if (!_beginOperation()) return false;
    final epochAtStart = accountSessionEpoch;
    try {
      final outcome = await _auth.signUp(email: email, password: password);
      if (accountSessionEpoch != epochAtStart) {
        // مُسحت بيانات الحساب أثناء العملية: لا جلسة ولا حالة
        // انتظار تُبعث بعد المسح. الحساب نفسه أُنشئ خادميًا،
        // فيرجع نجاحًا لتمسح الواجهة كلمة المرور من حقلها.
        _setGuest();
        return true;
      }
      switch (outcome) {
        case SignUpSignedIn(:final session):
          await _persist(session);
        case SignUpNeedsEmailConfirmation(:final email):
          _pendingConfirmationEmail = email;
          _status = AccountStatus.awaitingEmailConfirmation;
          _notify();
      }
      return true;
    } on AccountAuthException catch (e) {
      if (accountSessionEpoch != epochAtStart) {
        _setGuest();
        return false;
      }
      _failOperation(e);
      return false;
    } catch (_) {
      // منفذ يرمي غير المصنّف لا يعلّق الواجهة في «جارٍ» أبدًا.
      if (accountSessionEpoch != epochAtStart) {
        _setGuest();
        return false;
      }
      _failOperation(const AccountAuthException(AccountErrorKind.server));
      return false;
    }
  }

  Future<bool> signIn({required String email, required String password}) async {
    await _awaitRestore();
    if (!_beginOperation()) return false;
    final epochAtStart = accountSessionEpoch;
    try {
      final session = await _auth.signIn(email: email, password: password);
      if (accountSessionEpoch != epochAtStart) {
        // مسح خارجي أثناء الدخول: الجلسة الناجحة خادميًا لا
        // تُحفظ ولا تُستعمل بعد المسح، ويرجع نجاحًا لتمسح
        // الواجهة كلمة المرور؛ الحالة المعروضة ضيف صراحةً.
        _setGuest();
        return true;
      }
      await _persist(session);
      return true;
    } on AccountAuthException catch (e) {
      if (accountSessionEpoch != epochAtStart) {
        _setGuest();
        return false;
      }
      _failOperation(e);
      return false;
    } catch (_) {
      if (accountSessionEpoch != epochAtStart) {
        _setGuest();
        return false;
      }
      _failOperation(const AccountAuthException(AccountErrorKind.server));
      return false;
    }
  }

  /// خروج: إبطال خادمي أفضل-جهد ثم مسح محلي دائمًا. بيانات
  /// الجهاز المحلية (تقدم/عائلة) لا تُمسّ؛ يعود ضيفًا كاملًا.
  Future<void> signOut() async {
    // خروج أثناء تحديث جلسة لا يُبتلع صامتًا فيبقى المستخدم
    // مسجّلًا بعد ظنه أنه خرج: انتظر التحديث ثم اخرج بالجلسة
    // الناتجة. عملية أخرى جارية (دخول مثلًا) تمنع الخروج كما
    // كانت، والواجهة تعطل الزر أثناءها.
    final refreshing = _refreshInFlight;
    if (refreshing != null) {
      try {
        await refreshing;
      } catch (_) {
        // فشل التحديث تعالجه مساراته؛ الخروج يكمل بما تبقى.
      }
    }
    final session = _session;
    if (session == null || isBusy) return;
    _status = AccountStatus.busy;
    _error = null;
    _notify();
    try {
      await _auth.signOut(session.accessToken);
    } catch (_) {
      // منفذ يرمي رغم عقد أفضل-جهد لا يعلّق الواجهة في busy
      // ولا يبقي جلسة ظنّ صاحبها أنه خرج: المسح المحلي يتم.
    }
    await _clearLocalSession();
    _setGuest();
  }

  /// جلسة صالحة للاستعمال الآن (لمزامنة مستقبلية): تحدّث توكن
  /// الوصول المنتهي مرة واحدة. null = ضيف/منتهية/غير مهيأ،
  /// ولا يحجب ذلك أي استخدام محلي.
  Future<AccountSession?> validSession() async {
    _syncWithExternalClear();
    // طالب ثانٍ أثناء التحديث يشارك نتيجته بدل «لا جلسة» كاذبة
    // أو تدوير ثانٍ لتوكن التحديث يبطل الأول.
    final refreshing = _refreshInFlight;
    if (refreshing != null) {
      try {
        return await refreshing;
      } on AccountAuthException catch (e) {
        await _handleRefreshFailure(e, refreshing);
        return null;
      }
    }
    // عملية حساب أخرى جارية (دخول/خروج): لا تُسلَّم جلسة قديمة
    // لمزامنة تبدأ أثناء تبدّل الهوية.
    if (isBusy) return null;
    final session = _session;
    if (session == null || !_auth.isConfigured) return null;
    if (session.isAccessUsableAt(_clock())) return session;
    final future = _refreshAndPersist(session.refreshToken);
    try {
      return await future;
    } on AccountAuthException catch (e) {
      await _handleRefreshFailure(e, future);
      return null;
    }
  }

  /// تحديث واحد مشترك: يرمي [AccountAuthException] مصنّفة عند
  /// الفشل، ويرجع null إن مُسحت بيانات الحساب خارجيًا أثناء
  /// التحديث فتُركت الجلسة الجديدة عمدًا بلا حفظ ولا استعمال.
  Future<AccountSession?> _refreshAndPersist(String refreshToken) {
    final running = _refreshInFlight;
    if (running != null) return running;
    final epochAtStart = accountSessionEpoch;
    _status = AccountStatus.busy;
    _notify();
    late final Future<AccountSession?> future;
    future = () async {
      try {
        final refreshed = await _auth.refresh(refreshToken);
        if (accountSessionEpoch != epochAtStart) {
          // لا تبقى الواجهة «جارٍ» بعد مسح خارجي أثناء التحديث.
          _setGuest();
          return null;
        }
        await _persist(refreshed);
        // مسح أثناء حفظ الجلسة نفسها يعالجه _persist بإعادة
        // المسح؛ عندها لا جلسة تُسلَّم لطالبها.
        return accountSessionEpoch == epochAtStart ? refreshed : null;
      } on AccountAuthException {
        rethrow;
      } catch (_) {
        throw const AccountAuthException(AccountErrorKind.server);
      } finally {
        if (identical(_refreshInFlight, future)) _refreshInFlight = null;
      }
    }();
    _refreshInFlight = future;
    return future;
  }

  Future<void> _handleRefreshFailure(
    AccountAuthException e,
    Object refreshFuture,
  ) async {
    // منتظرون متعددون لنفس التحديث: معالجة فشله مرة واحدة.
    if (identical(_refreshFailureHandledFor, refreshFuture)) return;
    _refreshFailureHandledFor = refreshFuture;
    if (_status != AccountStatus.busy) return;
    if (e.kind == AccountErrorKind.sessionExpired) {
      // المسح والإشعار يقوم بهما مسار الاستعادة عند الحاجة؛
      // هنا جلسة قائمة ماتت: امسحها وعد ضيفًا مع إشعار.
      await _clearLocalSession();
      _sessionExpiredNotice = true;
      _setGuest();
    } else {
      // شبكة/معدل/خادم: الجلسة القائمة تبقى لمحاولة لاحقة.
      _error = e;
      _status = _session != null ? AccountStatus.signedIn : AccountStatus.guest;
      _notify();
    }
  }

  bool _beginOperation() {
    _syncWithExternalClear();
    // لا عملية دخول/تسجيل فوق استعادة جارية: نتيجتها كانت
    // ستدهس جلسة الدخول الجديد أو تعيد ضيفًا فوقه.
    if (isBusy || _status == AccountStatus.restoring) return false;
    if (!_auth.isConfigured) {
      _error = const AccountAuthException(AccountErrorKind.notConfigured);
      _status = AccountStatus.notConfigured;
      _notify();
      return false;
    }
    _error = null;
    _sessionExpiredNotice = false;
    _accountDeletedNotice = false;
    _status = AccountStatus.busy;
    _notify();
    return true;
  }

  void _failOperation(AccountAuthException e) {
    _error = e;
    // فشل دخول/تسجيل لا يطرد جلسة قائمة ولا يحوّل الضيف لشيء
    // آخر؛ يعود لحالته السابقة مع رسالة الخطأ.
    _status = _session != null
        ? AccountStatus.signedIn
        : (_pendingConfirmationEmail != null
              ? AccountStatus.awaitingEmailConfirmation
              : AccountStatus.guest);
    _notify();
  }

  Future<void> _persist(AccountSession session) async {
    final epochAtStart = accountSessionEpoch;
    _session = session;
    _pendingConfirmationEmail = null;
    _error = null;
    _status = AccountStatus.signedIn;
    _seenEpoch = epochAtStart;
    try {
      await _store.save(session);
      if (accountSessionEpoch != epochAtStart) {
        // مُسحت بيانات الحساب أثناء الحفظ نفسه: أعد مسح ما
        // كتبناه للتو حتى لا تنجو جلسة من حذف شامل.
        try {
          await _store.clear();
        } catch (_) {}
        _seenEpoch = accountSessionEpoch;
        _setGuest();
        return;
      }
    } catch (_) {
      // جلسة حية في الذاكرة حتى إغلاق التطبيق؛ فشل الحفظ لا
      // يلغي دخولًا نجح خادميًا، لكنه لا يُخفى: عند إعادة الفتح
      // سيكون ضيفًا ويعيد الدخول. لا رسالة خطأ مضللة هنا لأن
      // الدخول نفسه نجح.
    }
    _notify();
  }

  Future<void> _clearLocalSession() async {
    _session = null;
    try {
      await _store.clear();
    } catch (_) {
      // المسح المحلي أفضل-جهد عند تعطل المخزن؛ الذاكرة مُسحت
      // والخروج من الواجهة تم. «حذف كل البيانات» يعيد المحاولة
      // ويبلّغ بفشله صراحة هناك.
    }
    _seenEpoch = accountSessionEpoch;
  }

  void _setGuest({bool keepError = false}) {
    _session = null;
    if (!keepError) _error = null;
    _status = _auth.isConfigured
        ? AccountStatus.guest
        : AccountStatus.notConfigured;
    _notify();
  }

  /// مسح خارجي (حذف شامل) أثناء حياة المتحكم: إسقاط نسخة
  /// الذاكرة فورًا عند أول استعمال تالٍ. لا الجلسة وحدها:
  /// بريد انتظار التأكيد وإشعارا الانتهاء/الحذف بقايا حساب
  /// سابق أيضًا، وبقاؤها بعد مسح شامل يعرض بريدًا لم يعد
  /// على الجهاز أي أثر له.
  void _syncWithExternalClear() {
    if (_seenEpoch == accountSessionEpoch) return;
    _seenEpoch = accountSessionEpoch;
    final hadState =
        _session != null ||
        _pendingConfirmationEmail != null ||
        _sessionExpiredNotice ||
        _accountDeletedNotice;
    _session = null;
    _pendingConfirmationEmail = null;
    _sessionExpiredNotice = false;
    _accountDeletedNotice = false;
    if (hadState &&
        _status != AccountStatus.busy &&
        _status != AccountStatus.restoring) {
      _status = _auth.isConfigured
          ? AccountStatus.guest
          : AccountStatus.notConfigured;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _accountSessionEpochNotifier.removeListener(_syncWithExternalClear);
    super.dispose();
  }
}
