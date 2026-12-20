// SPDX-License-Identifier: AGPL-3.0-or-later
/// تنفيذ إنتاجي لاستعادة كلمة المرور وحذف الحساب عبر Supabase
/// (GoTrue REST + PostgREST RPC) بحزمة `http` الموجودة أصلًا،
/// بلا حزمة Supabase وبلا أي مفتاح في الكود.
///
/// التفعيل مشروط بإعداد وقت البناء ويفشل مغلقًا بدونه:
/// - الحذف: `ISGHAA_SUPABASE_URL` + `ISGHAA_SUPABASE_ANON_KEY`
///   (account_auth.dart) ومخطط خادمي مطبق فيه
///   `delete_my_account()` (supabase/migrations).
/// - الاستعادة: فوقه `ISGHAA_PASSWORD_RESET_REDIRECT_URL` رابط
///   عودة HTTPS واحد بمسار `/auth/reset-password`، يجب أن يكون
///   مسموحًا في إعدادات Supabase Auth وأن يفتح التطبيق بروابط
///   موثّقة (App Links/Universal Links على نطاق يملكه المشروع).
/// بلا ذلك: غير مفعّل صراحةً، لا شبكة ولا ادعاء إرسال/حذف.
///
/// أمان الاستعادة (PKCE S256):
/// - كل طلب يولّد مُتحققًا عشوائيًا (Random.secure) يُحفظ في
///   مخزن المنصة الآمن وحده بعمر ساعتين، ويُرسل تحدّيه فقط.
///   رابط الرسالة يحمل كودًا أحاديًا لا ينفع من يعترضه، وفتحه
///   على جهاز آخر بلا المُتحقق يفشل — يُقال للمستخدم صراحةً.
/// - روابط implicit (توكنات في fragment) مرفوضة دائمًا، ورابط
///   العودة يجب أن يطابق المضبوط أصلًا ومسارًا حرفيًا.
/// - لا تعداد حسابات: رد طلب الاستعادة محايد؛ أخطاء «لا حساب»
///   ورفض 4xx غير المعدل تُبتلع نجاحًا ظاهريًا، فلا يميّز الرد
///   وجود الحساب. (التوقيت خادمي؛ وCAPTCHA على الاستعادة غير
///   مدعوم عميلًا — لا تفعّله خادميًا قبل دعمه، وإلا صمتت
///   الرسائل خلف الحياد.)
/// - إكمالها: تبادل الكود بجلسة استعادة ذاكرةً فقط، تعيين كلمة
///   جديدة، ثم إبطال كل جلسات الحساب؛ فشل الإبطال يُعلن ولا
///   ينفي تغيير الكلمة. لا جلسة استعادة تُحفظ على الجهاز.
///
/// أمان الحذف:
/// - إعادة مصادقة بكلمة المرور أولًا والتحقق أن الجلسة الطازجة
///   لصاحب الحساب نفسه (معرّفًا وبريدًا)؛ توكن مسروق وحده لا
///   يحذف، وكلمة خاطئة لا تصل RPC أصلًا.
/// - الحذف نفسه RPC خادمي `delete_my_account()` (security
///   definer يحذف auth.users فيتسلسل لبياناته)؛ لا مفتاح خدمة
///   في التطبيق. غياب RPC (مخطط غير مطبق) = غير مفعّل صراحةً.
/// - النجاح برد خادمي ناجح فقط؛ المسح المحلي بعده وحده
///   (account_recovery.dart)، والفشل لا يمسّ شيئًا محليًا.
///   غموض شبكة بعد إرسال الحذف قد يعني أنه تمّ؛ إعادة المحاولة
///   عندها تفشل إعادة مصادقتها — الواجهة لا تدّعي يقينًا زائفًا
///   في رسالة كلمة المرور (انظر account_recovery.dart).
///
/// لا أسرار في سجلات: لا طباعة أصلًا هنا، والأخطاء مصنّفة بلا
/// نص خادمي خام، و[toString] للإعداد محجوب في account_auth.dart.
///
/// حدّ صريح: لم يُختبر ضد خادم Supabase حي بعد؛ الاختبارات
/// وهمية (HTTP محقون). قبل التفعيل لمستخدمين: تطبيق المخطط،
/// SMTP وقوالب رسائل، سماح رابط العودة، روابط تطبيق موثّقة،
/// واختبار حي كامل (docs/account-auth.md).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'account_auth.dart';
import 'account_recovery.dart';

/// رابط عودة استعادة كلمة المرور وقت البناء، فارغ افتراضيًا.
const String kPasswordResetRedirectFromEnv = String.fromEnvironment(
  'ISGHAA_PASSWORD_RESET_REDIRECT_URL',
);

/// مسار رابط العودة الوحيد المقبول؛ يطابق توجيه التطبيق.
const String kPasswordResetPath = '/auth/reset-password';

/// عمر مُتحقق PKCE المحفوظ؛ بعده يُمسح ولا ينفع رابط قديم.
/// (صلاحية رابط الرسالة نفسها يحددها الخادم، غالبًا ساعة.)
const Duration kPasswordResetVerifierTtl = Duration(hours: 2);

/// تحقق رابط العودة المضبوط وقت البناء.
///
/// HTTPS إلزامي (روابط تطبيق موثّقة لا مخطط مخصص قابل للخطف)،
/// مسار [kPasswordResetPath] حرفيًا، بلا بيانات اعتماد ولا
/// استعلام ولا fragment. مضيف محلي http في debug وحده لاختبار
/// خادم تطوير. أي فساد = null وتفشل الاستعادة مغلقة.
Uri? parsePasswordResetRedirect(String raw) {
  final value = raw.trim();
  if (value.isEmpty || value.length > 512) return null;
  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
    return null;
  }
  if (uri.path != kPasswordResetPath) return null;
  if (uri.scheme == 'https') return uri;
  final localHost =
      uri.host == 'localhost' ||
      uri.host == '127.0.0.1' ||
      uri.host == '10.0.2.2';
  if (uri.scheme == 'http' && localHost && kDebugMode) return uri;
  return null;
}

/// استخراج رابط استعادة من اسم مسار Flutter (رابط عميق وارد).
///
/// يقبل المسار وحده (`/auth/reset-password?code=…`) فيركّبه على
/// أصل رابط العودة المضبوط، أو رابطًا كاملًا مطابقًا له. أي
/// مسار آخر = null (توجيه عادي لا علاقة له بالاستعادة).
Uri? passwordResetLinkFromRouteName(String routeName, Uri? redirectBase) {
  if (redirectBase == null || routeName.isEmpty || routeName.length > 4096) {
    return null;
  }
  final parsed = Uri.tryParse(routeName);
  if (parsed == null || parsed.path != kPasswordResetPath) return null;
  if (parsed.hasScheme) {
    return _sameOriginAndPath(parsed, redirectBase) ? parsed : null;
  }
  // Raw query, not queryParameters: the map collapses duplicate
  // keys (last wins), which would hide a second code/type from
  // _resetCodeFromLink's duplicate check downstream.
  return redirectBase.replace(
    query: parsed.hasQuery ? parsed.query : null,
    fragment: parsed.hasFragment ? parsed.fragment : null,
  );
}

bool _sameOriginAndPath(Uri a, Uri b) =>
    a.scheme == b.scheme &&
    a.host == b.host &&
    a.port == b.port &&
    a.path == b.path &&
    a.userInfo.isEmpty;

/// حفظ مُتحقق PKCE لطلب الاستعادة الجاري. سرّ قصير العمر:
/// مخزن المنصة الآمن وحده إنتاجيًا، ولا يدخل نسخًا احتياطيًا.
abstract interface class PasswordResetVerifierStore {
  Future<void> save(String verifier, DateTime createdAt);

  /// المُتحقق إن وُجد ولم يتجاوز [kPasswordResetVerifierTtl]
  /// عند [now]؛ المنتهي/المشوّه يُمسح ويعيد null.
  Future<String?> load(DateTime now);

  /// المُتحقق مع وقت إنشائه الأصلي، حتى تعيده إعادةُ طلب فاشل
  /// بعمره الحقيقي لا بعمر جديد يمدّ صلاحيته ساعتين أخريين.
  Future<({String verifier, DateTime createdAt})?> loadRecord(DateTime now);

  Future<void> clear();
}

/// تنفيذ مخزن المنصة الآمن (Android KeyStore / iOS Keychain).
/// المفتاح معرّف في account_auth.dart لأن «حذف كل البيانات»
/// وتسجيل الخروج يمسحانه مع جلسة الحساب.
class SecurePasswordResetVerifierStore implements PasswordResetVerifierStore {
  const SecurePasswordResetVerifierStore([
    this._storage = const FlutterSecureStorage(),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<void> save(String verifier, DateTime createdAt) => _storage.write(
    key: kPasswordResetPkceStorageKey,
    value: jsonEncode({
      'verifier': verifier,
      'created_at': createdAt.toUtc().toIso8601String(),
    }),
  );

  @override
  Future<String?> load(DateTime now) async => (await loadRecord(now))?.verifier;

  @override
  Future<({String verifier, DateTime createdAt})?> loadRecord(
    DateTime now,
  ) async {
    final raw = await _storage.read(key: kPasswordResetPkceStorageKey);
    final record = decodePasswordResetVerifierRecord(raw, now);
    if (record == null && raw != null) await clear();
    return record;
  }

  @override
  Future<void> clear() => _storage.delete(key: kPasswordResetPkceStorageKey);
}

/// مخزن ذاكرة للاختبارات والمعاينات؛ لا يحفظ شيئًا على الجهاز.
class MemoryPasswordResetVerifierStore implements PasswordResetVerifierStore {
  String? _raw;
  int clearCount = 0;

  String? get raw => _raw;

  @override
  Future<void> save(String verifier, DateTime createdAt) async {
    _raw = jsonEncode({
      'verifier': verifier,
      'created_at': createdAt.toUtc().toIso8601String(),
    });
  }

  @override
  Future<String?> load(DateTime now) async => (await loadRecord(now))?.verifier;

  @override
  Future<({String verifier, DateTime createdAt})?> loadRecord(
    DateTime now,
  ) async {
    final record = decodePasswordResetVerifierRecord(_raw, now);
    if (record == null) _raw = null;
    return record;
  }

  @override
  Future<void> clear() async {
    clearCount++;
    _raw = null;
  }
}

/// فك مُتحقق محفوظ مع فحص الشكل والعمر؛ مشوّه/منتهٍ = null.
String? decodePasswordResetVerifier(String? raw, DateTime now) =>
    decodePasswordResetVerifierRecord(raw, now)?.verifier;

/// كالسابق مع وقت الإنشاء الأصلي، لإعادة حفظه بعمره الحقيقي.
({String verifier, DateTime createdAt})? decodePasswordResetVerifierRecord(
  String? raw,
  DateTime now,
) {
  if (raw == null || raw.isEmpty || raw.length > 1024) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return null;
    final verifier = decoded['verifier'];
    final createdRaw = decoded['created_at'];
    final createdAt = createdRaw is String
        ? DateTime.tryParse(createdRaw)
        : null;
    if (verifier is! String ||
        !RegExp(r'^[A-Za-z0-9\-._~]{43,128}$').hasMatch(verifier) ||
        createdAt == null ||
        now.isBefore(createdAt.subtract(const Duration(minutes: 5))) ||
        now.isAfter(createdAt.add(kPasswordResetVerifierTtl))) {
      return null;
    }
    return (verifier: verifier, createdAt: createdAt);
  } catch (_) {
    return null;
  }
}

/// توليد زوج PKCE: مُتحقق 64 حرفًا من 48 بايت عشوائي آمن،
/// وتحدّي S256 له. [random] محقون للاختبارات فقط.
Future<({String verifier, String challenge})> generatePkcePair({
  Random? random,
}) async {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(48, (_) => rng.nextInt(256));
  final verifier = base64Url.encode(bytes).replaceAll('=', '');
  final digest = await Sha256().hash(ascii.encode(verifier));
  final challenge = base64Url.encode(digest.bytes).replaceAll('=', '');
  return (verifier: verifier, challenge: challenge);
}

/// عميل Supabase لاستعادة كلمة المرور وحذف الحساب.
/// [httpClient]/[verifierStore]/[clock]/[random] محقونة
/// للاختبارات الوهمية؛ الإنتاجي من [fromEnvironment].
class SupabaseAccountRecoveryPort implements AccountRecoveryPort {
  SupabaseAccountRecoveryPort({
    required this.config,
    required this.redirectUri,
    PasswordResetVerifierStore? verifierStore,
    this._httpClient,
    DateTime Function()? clock,
    this._random,
    this.timeout = const Duration(seconds: 20),
  }) : _verifierStore =
           verifierStore ?? const SecurePasswordResetVerifierStore(),
       _clock = clock ?? DateTime.now;

  factory SupabaseAccountRecoveryPort.fromEnvironment({
    http.Client? httpClient,
    PasswordResetVerifierStore? verifierStore,
  }) => SupabaseAccountRecoveryPort(
    config: SupabaseAuthConfig.fromEnvironment(),
    redirectUri: parsePasswordResetRedirect(kPasswordResetRedirectFromEnv),
    httpClient: httpClient,
    verifierStore: verifierStore,
  );

  final SupabaseAuthConfig config;

  /// رابط العودة المضبوط والمتحقق، أو null (استعادة خاملة).
  final Uri? redirectUri;
  final Duration timeout;
  final PasswordResetVerifierStore _verifierStore;
  final http.Client? _httpClient;
  final DateTime Function() _clock;
  final Random? _random;

  @override
  bool get isPasswordResetAvailable =>
      config.isConfigured && redirectUri != null;

  @override
  bool get isAccountDeletionAvailable => config.isConfigured;

  @override
  bool get isAvailable =>
      isPasswordResetAvailable && isAccountDeletionAvailable;

  Uri _endpoint(String path, [Map<String, String>? query]) =>
      config.baseUri!.replace(path: path, queryParameters: query);

  Map<String, String> _headers([String? accessToken]) => {
    'apikey': config.anonKey.trim(),
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    if (accessToken != null) 'Authorization': 'Bearer $accessToken',
  };

  @override
  Future<void> requestPasswordReset({required String email}) async {
    if (!isPasswordResetAvailable) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.unavailable,
      );
    }
    if (!isPlausibleEmail(email)) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.invalidEmail,
      );
    }
    final pair = await generatePkcePair(random: _random);
    // مُتحقق طلب سابق لم يُستعمل بعد: طلب جديد فاشل (شبكة/معدل/
    // خادم) لا يقتل رابط الرسالة السابقة التي قد تصل فعلًا.
    ({String verifier, DateTime createdAt})? previousVerifier;
    try {
      previousVerifier = await _verifierStore.loadRecord(_clock());
    } catch (_) {
      previousVerifier = null;
    }
    // الحفظ قبل الإرسال: رسالة بلا مُتحقق محفوظ رابطها ميت،
    // ففشل الحفظ يوقف الطلب صراحةً بدل إرسال عديم النفع.
    try {
      await _verifierStore.save(pair.verifier, _clock());
    } catch (_) {
      throw const AccountRecoveryException(AccountRecoveryErrorKind.server);
    }
    final http.Response response;
    try {
      response = await _send(
        (client) => client.post(
          _endpoint('/auth/v1/recover', {
            'redirect_to': redirectUri.toString(),
          }),
          headers: _headers(),
          body: jsonEncode({
            'email': email.trim(),
            'code_challenge': pair.challenge,
            'code_challenge_method': 's256',
          }),
        ),
      );
    } catch (_) {
      await _restoreVerifier(previousVerifier);
      rethrow;
    }
    if (_isSuccess(response.statusCode)) return;
    final kind = _classify(response);
    if (kind == AccountRecoveryErrorKind.rateLimited ||
        kind == AccountRecoveryErrorKind.server) {
      await _restoreVerifier(previousVerifier);
      throw AccountRecoveryException(kind);
    }
    // حياد ضد التعداد: «لا حساب» وأي رفض 4xx آخر (عدا المعدل)
    // يظهران نجاحًا محايدًا؛ شكل البريد تحقق محليًا أصلًا.
  }

  @override
  Future<AccountSession> exchangePasswordResetLink(Uri link) async {
    if (!isPasswordResetAvailable) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.unavailable,
      );
    }
    final code = _resetCodeFromLink(link);
    final String? verifier;
    try {
      verifier = await _verifierStore.load(_clock());
    } catch (_) {
      throw const AccountRecoveryException(AccountRecoveryErrorKind.server);
    }
    if (verifier == null) {
      // جهاز آخر أو طلب منتهٍ أو مُسح: لا تبادل بلا مُتحقق.
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.invalidResetLink,
      );
    }
    final response = await _send(
      (client) => client.post(
        _endpoint('/auth/v1/token', {'grant_type': 'pkce'}),
        headers: _headers(),
        body: jsonEncode({'auth_code': code, 'code_verifier': verifier}),
      ),
    );
    if (!_isSuccess(response.statusCode)) {
      final kind = _classify(response);
      if (kind == AccountRecoveryErrorKind.rateLimited ||
          kind == AccountRecoveryErrorKind.server) {
        // عابر: المُتحقق يبقى لإعادة محاولة الرابط نفسه.
        throw AccountRecoveryException(kind);
      }
      // رفض حاسم (كود منتهٍ/مستهلَك/غير مطابق): المُتحقق ميت.
      await _clearVerifierQuietly();
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.invalidResetLink,
      );
    }
    final session = _sessionFrom(response);
    await _clearVerifierQuietly();
    return session;
  }

  @override
  Future<bool> completePasswordReset({
    required AccountSession recoverySession,
    required String newPassword,
  }) async {
    if (!isPasswordResetAvailable) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.unavailable,
      );
    }
    if (newPassword.length < kMinAccountPasswordLength ||
        newPassword.length > 256) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.weakPassword,
      );
    }
    final response = await _send(
      (client) => client.put(
        _endpoint('/auth/v1/user'),
        headers: _headers(recoverySession.accessToken),
        body: jsonEncode({'password': newPassword}),
      ),
    );
    if (!_isSuccess(response.statusCode)) {
      final kind = _classify(response);
      throw AccountRecoveryException(
        kind == AccountRecoveryErrorKind.sessionExpired ||
                kind == AccountRecoveryErrorKind.wrongPassword
            ? AccountRecoveryErrorKind.invalidResetLink
            : kind,
      );
    }
    // غُيّرت الكلمة: إبطال كل الجلسات (بما فيها جلسة الاستعادة
    // وأي جلسة مسروقة) أفضل-جهد مُعلن النتيجة، لا شرط نجاح.
    try {
      final logout = await _send(
        (client) => client.post(
          _endpoint('/auth/v1/logout', {'scope': 'global'}),
          headers: _headers(recoverySession.accessToken),
        ),
      );
      return _isSuccess(logout.statusCode);
    } on AccountRecoveryException {
      return false;
    }
  }

  @override
  Future<void> deleteAccount({
    required String accessToken,
    required String email,
    required String expectedUserId,
    required String password,
  }) async {
    if (!isAccountDeletionAvailable) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.unavailable,
      );
    }
    if (accessToken.trim().isEmpty ||
        email.trim().isEmpty ||
        expectedUserId.trim().isEmpty ||
        password.isEmpty) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.sessionExpired,
      );
    }
    // ١) إعادة مصادقة: كلمة المرور وحدها تفتح الحذف، والجلسة
    // الطازجة يجب أن تكون لصاحب الحساب الحالي نفسه.
    final reauth = await _send(
      (client) => client.post(
        _endpoint('/auth/v1/token', {'grant_type': 'password'}),
        headers: _headers(),
        body: jsonEncode({'email': email.trim(), 'password': password}),
      ),
    );
    if (!_isSuccess(reauth.statusCode)) {
      final kind = _classify(reauth);
      throw AccountRecoveryException(
        kind == AccountRecoveryErrorKind.sessionExpired ||
                kind == AccountRecoveryErrorKind.invalidResetLink
            ? AccountRecoveryErrorKind.wrongPassword
            : kind,
      );
    }
    final fresh = _sessionFrom(reauth);
    if (fresh.user.id != expectedUserId ||
        fresh.user.email.trim().toLowerCase() != email.trim().toLowerCase()) {
      // جلسة شخص آخر: لا حذف أبدًا، وخطأ عام بلا تفاصيل،
      // وإبطال الجلسة الطازجة حتى لا تبقى حية بلا صاحب يعرفها.
      await _logoutQuietly(fresh.accessToken);
      throw const AccountRecoveryException(AccountRecoveryErrorKind.server);
    }
    // ٢) الحذف الخادمي الذرّي عبر RPC (يتسلسل لبيانات الحساب).
    final http.Response response;
    try {
      response = await _send(
        (client) => client.post(
          _endpoint('/rest/v1/rpc/delete_my_account'),
          headers: _headers(fresh.accessToken),
          body: '{}',
        ),
      );
    } catch (_) {
      // غموض شبكة: قد يكون الحذف تمّ وقد لا يكون؛ في الحالين
      // لا تبقى جلسة إعادة المصادقة الطازجة حية بلا صاحب يعرفها.
      await _logoutQuietly(fresh.accessToken);
      rethrow;
    }
    if (_isSuccess(response.statusCode)) return;
    // فشل الحذف: إبطال جلسة إعادة المصادقة الطازجة أفضل-جهد
    // حتى لا تبقى جلسة إضافية حية؛ الجلسة الأصلية محليًا كما
    // هي ويبقى الحذف قابلًا لإعادة المحاولة.
    await _logoutQuietly(fresh.accessToken);
    final kind = _classify(response, rpc: true);
    // رفض RPC عام (400/422) ليس رابط استعادة: لا رسالة مضللة
    // في حوار الحذف عن رابط لم يُفتح أصلًا.
    throw AccountRecoveryException(
      kind == AccountRecoveryErrorKind.invalidResetLink
          ? AccountRecoveryErrorKind.server
          : kind,
    );
  }

  /// استخراج كود PKCE من رابط عودة مطابق للمضبوط حرفيًا.
  /// توكنات fragment (implicit) وأخطاء الخادم وأي معامل غريب
  /// كلها رابط غير صالح، ولا يُطبع الرابط ولا الكود أبدًا.
  String _resetCodeFromLink(Uri link) {
    final base = redirectUri!;
    if (!_sameOriginAndPath(link, base) || link.hasFragment) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.invalidResetLink,
      );
    }
    final params = link.queryParametersAll;
    for (final key in params.keys) {
      if (key != 'code' && key != 'type') {
        throw const AccountRecoveryException(
          AccountRecoveryErrorKind.invalidResetLink,
        );
      }
    }
    final types = params['type'];
    if (types != null && (types.length != 1 || types.single != 'recovery')) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.invalidResetLink,
      );
    }
    final codes = params['code'];
    final code = codes != null && codes.length == 1 ? codes.single : '';
    if (!RegExp(r'^[A-Za-z0-9\-._~]{16,512}$').hasMatch(code)) {
      throw const AccountRecoveryException(
        AccountRecoveryErrorKind.invalidResetLink,
      );
    }
    return code;
  }

  Future<void> _logoutQuietly(String accessToken) async {
    try {
      await _send(
        (client) => client.post(
          _endpoint('/auth/v1/logout', {'scope': 'local'}),
          headers: _headers(accessToken),
        ),
      );
    } catch (_) {
      // أفضل-جهد صامت: لا يغيّر نتيجة العملية الأصلية.
    }
  }

  /// إعادة مُتحقق الطلب السابق بعد فشل طلب جديد لم تُرسل
  /// رسالته، أو مسح الجديد إن لم يكن سابق. أفضل-جهد صامت.
  Future<void> _restoreVerifier(
    ({String verifier, DateTime createdAt})? previousVerifier,
  ) async {
    try {
      if (previousVerifier == null) {
        await _verifierStore.clear();
      } else {
        // بوقت إنشائه الأصلي: إعادة الحفظ الآن كانت تمدّ عمر
        // المُتحقق ساعتين من لحظة الطلب الفاشل لا من طلبه.
        await _verifierStore.save(
          previousVerifier.verifier,
          previousVerifier.createdAt,
        );
      }
    } catch (_) {}
  }

  Future<void> _clearVerifierQuietly() async {
    try {
      await _verifierStore.clear();
    } catch (_) {
      // انتهاء عمره ساعتين سيمسحه؛ لا نكسر تدفقًا نجح لأجله.
    }
  }

  bool _isSuccess(int status) => status >= 200 && status < 300;

  AccountSession _sessionFrom(http.Response response) {
    final json = _jsonBody(response);
    if (json == null) {
      throw const AccountRecoveryException(AccountRecoveryErrorKind.server);
    }
    try {
      return AccountSession.fromAuthJson(json, now: _clock());
    } on FormatException {
      throw const AccountRecoveryException(AccountRecoveryErrorKind.server);
    }
  }

  Map<String, dynamic>? _jsonBody(http.Response response) {
    if (response.bodyBytes.length > 256 * 1024) return null;
    try {
      final decoded = jsonDecode(response.body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<http.Response> _send(
    Future<http.Response> Function(http.Client client) run,
  ) async {
    final injected = _httpClient;
    try {
      if (injected != null) return await run(injected).timeout(timeout);
      final client = http.Client();
      try {
        return await run(client).timeout(timeout);
      } finally {
        client.close();
      }
    } on AccountRecoveryException {
      rethrow;
    } catch (_) {
      // مهلة/DNS/TLS/مقبس: شبكة في وجه المستخدم، بلا تفاصيل.
      throw const AccountRecoveryException(AccountRecoveryErrorKind.network);
    }
  }

  /// تصنيف خطأ GoTrue/PostgREST من رموزه دون عرض أي منها.
  /// [rpc] يميّز غياب دالة الحذف (مخطط غير مطبق) عن خطأ خادم.
  AccountRecoveryErrorKind _classify(
    http.Response response, {
    bool rpc = false,
  }) {
    final status = response.statusCode;
    if (status == 429) return AccountRecoveryErrorKind.rateLimited;
    final json = _jsonBody(response);
    final haystack = [
      json?['error_code'],
      json?['code'],
      json?['error'],
      json?['msg'],
      json?['message'],
      json?['error_description'],
      json?['hint'],
    ].whereType<String>().join(' ').toLowerCase();
    if (rpc &&
        (status == 404 ||
            haystack.contains('pgrst202') ||
            haystack.contains('could not find the function'))) {
      return AccountRecoveryErrorKind.unavailable;
    }
    if (haystack.contains('weak_password') ||
        haystack.contains('password should be') ||
        haystack.contains('password is too') ||
        haystack.contains('same_password') ||
        haystack.contains('different from the old password')) {
      return AccountRecoveryErrorKind.weakPassword;
    }
    if (haystack.contains('over_email_send_rate_limit') ||
        haystack.contains('over_request_rate_limit') ||
        haystack.contains('rate limit')) {
      return AccountRecoveryErrorKind.rateLimited;
    }
    if (haystack.contains('invalid_credentials') ||
        haystack.contains('invalid login credentials') ||
        haystack.contains('invalid_grant') ||
        haystack.contains('email_not_confirmed') ||
        haystack.contains('email not confirmed')) {
      // في إعادة مصادقة الحذف يعني كلمة خاطئة (يحوّلها المستدعي
      // من sessionExpired)؛ لا رسالة تكشف أكثر من ذلك.
      return AccountRecoveryErrorKind.sessionExpired;
    }
    if (status == 401 || status == 403) {
      return AccountRecoveryErrorKind.sessionExpired;
    }
    if (status == 400 || status == 404 || status == 422) {
      return AccountRecoveryErrorKind.invalidResetLink;
    }
    return AccountRecoveryErrorKind.server;
  }
}
