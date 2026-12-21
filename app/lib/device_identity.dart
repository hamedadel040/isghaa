// SPDX-License-Identifier: AGPL-3.0-or-later
// هوية جهاز مجهولة لطلبات التحليل في «إصغاء» — جهة التطبيق من عقد
// الباك إند (backend/app/device_auth.py + POST /v1/devices/register):
//
//   POST /v1/devices/register   بلا جسم وبلا مصادقة
//     -> 201 {device_id, device_token, token_type: "device",
//             issued_at, expires_at, expires_in_seconds,
//             daily_quota_minutes}
//     -> 503 DEVICE_REGISTRATION_DISABLED إن لم يُضبط سر الخادم
//     -> 429 RATE_LIMITED عند كثرة التسجيلات
//   POST /v1/analyze وGET /v1/jobs/{id}
//     بترويسة Authorization: Bearer <device_token>؛ الحصة وملكية
//     المهمة مربوطتان بالهوية داخل التوكن الموقّع فقط، وX-Client-Id
//     يُتجاهل خادميًا مع توكن الجهاز فلا نرسله أصلًا (لا ربط زائد).
//     انتهاء/رفض التوكن = 401 بكود DEVICE_TOKEN_EXPIRED أو
//     DEVICE_TOKEN_INVALID، وعندها يعيد التطبيق التسجيل مرة واحدة.
//
// قواعد هذه الطبقة:
// - لا حساب ولا بيانات شخصية: المعرّف يولّده الخادم عشوائيًا، ولا
//   نرسل أي معرّف جهاز/إعلاني من عندنا.
// - التسجيل كسول: لا يحدث إلا عند أول طلب تحليل فعلي (انظر
//   AnalysisClient)؛ فتح التطبيق أو فحص /health لا يسجّل شيئًا،
//   فمن لا يحلّل لا يترك هوية على الخادم ولا على جهازه.
// - التوكن سر: يُحفظ في مخزن المنصة الآمن (Android KeyStore /
//   iOS Keychain عبر flutter_secure_storage)، ولا يُطبع ولا يدخل
//   رسائل الأخطاء ولا النسخ الاحتياطي ولا أي تصدير. [toString]
//   هنا محجوب دائمًا.
// - فقدان التوكن أو انتهاؤه = هوية جديدة عند إعادة التسجيل؛ مهام
//   الهوية القديمة لا تعود قابلة للقراءة (سلوك خادمي مقصود وآمن).
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// هوية جهاز مسجلة: معرّف خادمي + توكن موقّع + لحظة انتهائه.
///
/// [token] لا يظهر في [toString] أبدًا، ولا يجوز تمريره لأي سجل أو
/// رسالة خطأ؛ استعماله الوحيد ترويسة Authorization لعنوان الباك
/// إند المضبوط.
class DeviceIdentity {
  const DeviceIdentity({
    required this.deviceId,
    required this.token,
    required this.expiresAt,
  });

  /// من رد `POST /v1/devices/register` (201). يرمي [FormatException]
  /// إن غاب التوكن أو كان نوعه غير `device` أو تعذّر تحديد الانتهاء؛
  /// الرد المشوّه لا يُحفظ ولا يُستعمل. [now] لحساب الانتهاء من
  /// `expires_in_seconds` إن غاب `expires_at` (ساعة الجهاز قد تنحرف،
  /// لذلك `expires_at` الخادمي هو الأساس متى وُجد).
  factory DeviceIdentity.fromRegisterJson(
    Map<String, dynamic> json, {
    required DateTime now,
  }) {
    final token = json['device_token'];
    final tokenType = json['token_type'];
    if (token is! String ||
        token.trim().isEmpty ||
        token.length > 8192 ||
        token.trim().contains(RegExp(r'\s'))) {
      throw const FormatException('device_token missing');
    }
    if (tokenType != null && tokenType != 'device') {
      throw const FormatException('unexpected token_type');
    }
    final deviceId = json['device_id'];
    final expiresAt = _parseExpiry(json, now);
    if (expiresAt == null) {
      throw const FormatException('device token expiry missing');
    }
    return DeviceIdentity(
      deviceId: deviceId is String && deviceId.length <= 256 ? deviceId : '',
      token: token.trim(),
      expiresAt: expiresAt,
    );
  }

  /// من JSON التخزين المحلي الآمن، أو null إن كان مشوّهًا/ناقصًا
  /// (عندها يعامل كأنه لا هوية ويُعاد التسجيل عند أول تحليل).
  static DeviceIdentity? fromStorageJson(String? raw, {DateTime? now}) {
    if (raw == null || raw.isEmpty || raw.length > 32768) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final token = decoded['device_token'];
      final rawExpiry = decoded['expires_at'];
      final expiresAt = rawExpiry is String
          ? DateTime.tryParse(rawExpiry)
          : null;
      if (token is! String ||
          token.trim().isEmpty ||
          token.length > 8192 ||
          token.trim().contains(RegExp(r'\s')) ||
          expiresAt == null ||
          // سقف السنة نفسه في _parseExpiry: انتهاء مخزّن أبعد
          // منه لا كتبه التطبيق، وقبوله يمنع إعادة التسجيل
          // الاستباقية ويترك توكنًا ميتًا يُرفض عند كل رفع.
          expiresAt.isAfter(
            (now ?? DateTime.now()).add(const Duration(days: 366)),
          )) {
        return null;
      }
      final deviceId = decoded['device_id'];
      return DeviceIdentity(
        deviceId: deviceId is String && deviceId.length <= 256 ? deviceId : '',
        token: token.trim(),
        expiresAt: expiresAt,
      );
    } catch (_) {
      return null;
    }
  }

  static DateTime? _parseExpiry(Map<String, dynamic> json, DateTime now) {
    final raw = json['expires_at'];
    if (raw is String && raw.length <= 64) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null &&
          parsed.isAfter(now) &&
          parsed.isBefore(now.add(const Duration(days: 366)))) {
        return parsed;
      }
      if (parsed != null &&
          !parsed.isBefore(now.add(const Duration(days: 366)))) {
        return null;
      }
      // انتهاء في الماضي (ساعة جهاز متقدمة أو رد مشوّه): لا يُحفظ
      // توكن «منتهٍ» يُعاد التسجيل بسببه عند كل تحليل؛ جرّب
      // expires_in_seconds أدناه، وإن غاب فالرد مرفوض.
    }
    final seconds = json['expires_in_seconds'];
    // سقف سنة: انتهاء أبعد من ذلك ردّ مشوّه/مصنع لا يُحفظ.
    if (seconds is num &&
        seconds.isFinite &&
        seconds > 0 &&
        seconds <= 366 * 24 * 3600) {
      return now.add(Duration(seconds: seconds.toInt()));
    }
    return null;
  }

  /// معرّف الجهاز كما ولّده الخادم (ليس سرًا بذاته، لكن لا يُعرض
  /// للمستخدم ولا يُرسل لأي جهة؛ الهوية الفعلية داخل التوكن).
  final String deviceId;

  /// التوكن الموقّع — سر، لا يُطبع أبدًا.
  final String token;

  /// لحظة انتهاء التوكن كما حددها الخادم.
  final DateTime expiresAt;

  /// صالح للاستعمال عند [now] مع هامش مبكر: توكن ينتهي خلال
  /// [skew] يُعامل منتهيًا فيُعاد التسجيل قبل رفع الصوت بدل أن
  /// يرفضه الخادم بعد الرفع. انحراف ساعة الجهاز الكبير قد يجعل
  /// هذا الحكم خاطئًا؛ شبكة الأمان هي إعادة التسجيل عند 401 فعلي.
  bool isUsableAt(
    DateTime now, {
    Duration skew = const Duration(seconds: 60),
  }) => now.isBefore(expiresAt.subtract(skew));

  /// JSON التخزين المحلي الآمن وحده؛ لا يُستعمل لأي تصدير/نسخ.
  String toStorageJson() => jsonEncode({
    'device_id': deviceId,
    'device_token': token,
    'expires_at': expiresAt.toUtc().toIso8601String(),
  });

  @override
  bool operator ==(Object other) =>
      other is DeviceIdentity &&
      other.deviceId == deviceId &&
      other.token == token &&
      other.expiresAt == expiresAt;

  @override
  int get hashCode => Object.hash(deviceId, token, expiresAt);

  /// محجوب دائمًا: لا التوكن ولا المعرّف في أي سجل أو رسالة.
  @override
  String toString() =>
      'DeviceIdentity(expiresAt: ${expiresAt.toIso8601String()}, '
      'token: (محفوظ محليًا))';
}

/// عدّاد إبطال هوية الجهاز داخل العملية: أي مسح للهوية (حذف كل
/// البيانات من الإعدادات مثلًا، وهي شاشة منفصلة عن عميل التحليل
/// الحي) يرفعه، فيلاحظ [AnalysisClient] أن هويته المخزنة في الذاكرة
/// لم تعد صالحة ولا يعيد استعمال توكن مُسح من الجهاز. لا يحمل أي
/// قيمة سرية.
int _deviceIdentityEpoch = 0;
int get deviceIdentityEpoch => _deviceIdentityEpoch;
void _bumpDeviceIdentityEpoch() => _deviceIdentityEpoch++;

/// حفظ هوية الجهاز محليًا. قابل للاستبدال في الاختبارات؛ التنفيذ
/// الإنتاجي الوحيد [SecureDeviceTokenStore].
abstract interface class DeviceTokenStore {
  /// الهوية المحفوظة، أو null إن لم يُسجَّل جهاز بعد أو كان
  /// المحفوظ مشوّهًا.
  Future<DeviceIdentity?> load();

  Future<void> save(DeviceIdentity identity);

  /// مسح الهوية من الجهاز نهائيًا (التسجيل التالي هوية جديدة).
  Future<void> clear();
}

/// التخزين الآمن للمنصة عبر flutter_secure_storage (BSD-3):
/// Android KeyStore (AES-GCM بمفتاح ملفوف RSA-OAEP افتراضيًا)
/// وiOS Keychain. قيمة واحدة JSON تحت مفتاح مخصص، فلا تختلط
/// بحالة التطبيق العامة ولا تدخل النسخ الاحتياطي/التصدير.
/// مفتاح هوية جهاز خادم التجربة المؤقت في المخزن الآمن: خانة
/// منفصلة عن هوية الإنتاج حتى لا يُقدَّم توكن سكّه خادم تجربة
/// يدخله المستخدم لخادم الإنتاج أو العكس.
const String kTrialDeviceIdentityStorageKey = 'isghaa.trial_device_identity.v1';

/// مفتاح بوابة خادم التجربة (X-API-Key) في المخزن الآمن؛ يكتبه
/// dev_endpoint.dart، ويُمسح هنا مع «حذف كل البيانات».
const String kTrialEndpointApiKeyStorageKey =
    'isghaa.trial_endpoint_api_key.v1';

class SecureDeviceTokenStore implements DeviceTokenStore {
  const SecureDeviceTokenStore([
    this._storage = const FlutterSecureStorage(),
    this._key = _defaultKey,
  ]);

  /// مخزن هوية خادم التجربة المؤقت (خانة منفصلة، انظر أعلاه).
  const SecureDeviceTokenStore.trial([
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  ]) : this(storage, kTrialDeviceIdentityStorageKey);

  final FlutterSecureStorage _storage;
  final String _key;

  static const _defaultKey = 'isghaa.device_identity.v1';

  @override
  Future<DeviceIdentity?> load() async {
    final identity = DeviceIdentity.fromStorageJson(
      await _storage.read(key: _key),
    );
    return identity;
  }

  @override
  Future<void> save(DeviceIdentity identity) =>
      _storage.write(key: _key, value: identity.toStorageJson());

  @override
  Future<void> clear() async {
    await _storage.delete(key: _key);
    if (_key == _defaultKey) {
      // مسار «حذف كل البيانات» يمرّ بالمخزن الافتراضي وحده: امسح
      // معه هوية خادم التجربة ومفتاح بوابته حتى لا يبقى سر تجربة
      // حيًا بعد حذف كل شيء.
      await _storage.delete(key: kTrialDeviceIdentityStorageKey);
      await _storage.delete(key: kTrialEndpointApiKeyStorageKey);
    }
    _bumpDeviceIdentityEpoch();
  }
}

/// مخزن ذاكرة للاختبارات والمعاينات؛ لا يحفظ شيئًا على الجهاز.
class MemoryDeviceTokenStore implements DeviceTokenStore {
  MemoryDeviceTokenStore([this._identity]);

  DeviceIdentity? _identity;
  int loadCount = 0;
  int saveCount = 0;
  int clearCount = 0;

  DeviceIdentity? get current => _identity;

  @override
  Future<DeviceIdentity?> load() async {
    loadCount++;
    return _identity;
  }

  @override
  Future<void> save(DeviceIdentity identity) async {
    saveCount++;
    _identity = identity;
  }

  @override
  Future<void> clear() async {
    clearCount++;
    _identity = null;
    _bumpDeviceIdentityEpoch();
  }
}
