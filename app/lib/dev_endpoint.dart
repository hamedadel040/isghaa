// SPDX-License-Identifier: AGPL-3.0-or-later
// خيار تطوير مؤقت: ربط «إصغاء» بنفق Kaggle المؤقت
// (kaggle/muaalem_api_tunnel.py) لاختبار Quran Muaalem الحقيقي قبل
// وجود باك إند إنتاجي. هذا ليس مسار إنتاج أبدًا: رابط النفق عشوائي
// ويموت بانتهاء جلسة Kaggle، ولذلك:
//
// - لا يوجد أي رابط أو مفتاح مثبّت في الكود. المستخدم (المطوّر) يدخل
//   العنوان والمفتاح بنفسه في [DevEndpointSettingsView]، ويُحفظان
//   محليًا على هذا الجهاز فقط ([SharedPrefsDevEndpointStore])، ولا
//   يُرسلان إلا إلى العنوان الذي أدخله هو.
// - عقد النفق مختلف عن عقد الباك إند الإنتاجي في analysis_client.dart
//   (لا طابور ولا مهام): تحليل متزامن واحد. لذلك عميل منفصل هنا
//   ([DevTunnelClient]) حتى لا يُكسر عقد الباك إند القائم ولا
//   اختباراته:
//
//     GET  /health   بلا مصادقة -> {ok, model, device, dtype,
//                      load_seconds, temporary, note}
//     POST /analyze  multipart: file + surah + ayah_start + ayah_end
//                      + riwaya=hafs، بهيدر X-API-Key
//                    -> {ok, model, device, dtype, surah, ayah_start,
//                        ayah_end, riwaya, audio_seconds, latency_ms,
//                        predicted_phonemes, reference_phonemes,
//                        errors, error_count, sifat_count,
//                        advisory_ar, advisory_en}
//
// - التصحيح لحفص فقط: riwaya غير hafs تُرفض محليًا قبل أي رفع، حتى
//   لا يُحسب اختلاف رواية صحيح خطأً.
// - العنوان https فقط: الصوت والمفتاح لا يسافران بنص صريح أبدًا.
// - إشعار AI الإلزامي يأتي مع كل رد، وإن غاب من الرد يعرض العميل
//   نصًا احتياطيًا محليًا ([kDevAiAdvisoryAr]) فلا تظهر نتيجة بلا
//   إشعار.
// - بوابة إصدار صارمة: كل هذا الملف خلف [kDevTunnelEnabled] وهي
//   `kDebugMode` فقط. في profile/release لا يظهر قسم الإعدادات في
//   الدرج، ولا تُقرأ الإعدادات المحفوظة ولا تُستخدم في التسميع،
//   ولا يُبنى عميل نفق أصلًا؛ وأي عنوان/مفتاح قديم على الجهاز من
//   نسخة debug يُمسح ذاتيًا عند أول قراءة/فتح للتسميع في release
//   بدل أن يبقى سرًا نائمًا. معاملات `enabled` في الواجهات العامة
//   هنا seam للاختبارات فقط (محاكاة release داخل بيئة اختبار
//   debug)؛ كود الإنتاج لا يمرّرها أبدًا فيبقى الافتراضي الثابت
//   قابلًا للحذف وقت الترجمة (tree-shaking) في release.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'analysis_client.dart';
import 'i18n.dart';
import 'wav_audio.dart';

/// هل نفق التطوير متاح في هذه النسخة؟ debug فقط — لا profile ولا
/// release. ثابت وقت ترجمة، ففروع `if (kDevTunnelEnabled)` تُحذف
/// من ثنائي release ولا تبقى قابلة للوصول بأي إعداد محفوظ.
const bool kDevTunnelEnabled = kDebugMode;

/// إشعار AI الاحتياطي إن غاب `advisory_ar` من رد النفق. النص الأساسي
/// يأتي من الخادم نفسه مع كل تحليل.
const String kDevAiAdvisoryAr =
    'هذا المعلّم القرآني نموذج ذكاء اصطناعي قد يخطئ؛ فهو للإعانة فقط '
    'ولا يُعتمد عليه، وليس بديلاً عن معلّمٍ مُتقِنٍ مُجاز؛ لأنّ القرآن '
    'لا يُؤخذ إلا بالمشافهة.';

/// English rendering of [kDevAiAdvisoryAr], same meaning.
const String kDevAiAdvisoryEn =
    'This Quran teacher is an AI model that can make mistakes; it is '
    'only an aid and must not be relied upon, and it is no substitute '
    'for a qualified, certified teacher, for the Quran is taken only '
    'by direct oral transmission.';

/// حد رفع النفق كما في `kaggle/muaalem_api_tunnel.py`
/// (`MAX_UPLOAD_BYTES`): يُرفض محليًا قبل رفع بايت واحد.
const int kDevMaxUploadBytes = 25 * 1024 * 1024;

/// سقف قراءة جسم رد النفق: الردود JSON صغيرة، فلا يملأ رد شاذ
/// ذاكرة الجهاز.
const int kDevMaxResponseBytes = 5 * 1024 * 1024;

/// عدد آيات كل سورة بترقيم حفص (الفهرس 0 = الفاتحة)، مطابق
/// لبيانات المصحف المدمجة ولـ`backend/app/quran.py`؛ مجموعه 6236.
/// النفق نفسه لا يتحقق من نهاية النطاق داخل السورة، فبدون هذا
/// الفحص المحلي يصل طلب مستحيل إلى النموذج ويرجع 500 بدل رفض واضح.
const List<int> kDevAyahCounts = [
  7, 286, 200, 176, 120, 165, 206, 75, 129, 109, //
  123, 111, 43, 52, 99, 128, 111, 110, 98, 135,
  112, 78, 118, 64, 77, 227, 93, 88, 69, 60,
  34, 30, 73, 54, 45, 83, 182, 88, 75, 85,
  54, 53, 89, 59, 37, 35, 38, 29, 18, 45,
  60, 49, 62, 55, 78, 96, 29, 22, 24, 13,
  14, 11, 11, 18, 12, 12, 30, 52, 52, 44,
  28, 28, 20, 56, 40, 31, 50, 40, 46, 42,
  29, 19, 36, 25, 22, 17, 19, 26, 30, 20,
  15, 21, 11, 8, 8, 19, 5, 8, 8, 11,
  11, 8, 3, 9, 5, 4, 7, 3, 6, 3,
  5, 4, 5, 6,
];

// --- نموذج الإعدادات والتحقق ---

/// إعدادات نفق التطوير كما يدخلها المستخدم محليًا: عنوان https ومفتاح.
/// لا قيم افتراضية إطلاقًا؛ الفارغ يعني «غير مضبوط».
class DevEndpointSettings {
  const DevEndpointSettings({this.baseUrl = '', this.apiKey = ''});

  factory DevEndpointSettings.fromJson(Map<String, dynamic> json) =>
      DevEndpointSettings(
        baseUrl: _asString(json['base_url']),
        apiKey: _asString(json['api_key']),
      );

  /// عنوان النفق كما أُدخل (قد يحمل `/` أخيرة؛ [normalizedBaseUrl]
  /// ينظّفه). فارغ = غير مضبوط.
  final String baseUrl;

  /// مفتاح X-API-Key المؤقت. لا يُطبع ولا يُسجَّل أبدًا.
  final String apiKey;

  /// العنوان منظّفًا (بلا مسافات ولا `/` أخيرة)، أو null إن كان فارغًا
  /// أو غير صالح.
  Uri? get normalizedBaseUrl {
    if (validateBaseUrl(baseUrl) != null) return null;
    return Uri.parse(baseUrl.trim().replaceAll(RegExp(r'/+$'), ''));
  }

  /// مضبوط بما يكفي للتحليل: عنوان https صالح + مفتاح غير فارغ.
  bool get isConfigured =>
      normalizedBaseUrl != null && apiKey.trim().isNotEmpty;

  /// رسالة عربية لسبب رفض العنوان، أو null إن كان صالحًا.
  ///
  /// الصالح: https فقط، مضيف غير فارغ، بلا بيانات اعتماد مضمّنة ولا
  /// query ولا fragment ولا مسافات. مسار بادئة (مثل `/api`) مسموح.
  static String? validateBaseUrl(
    String raw, [
    AppLanguage language = AppLanguage.ar,
  ]) {
    final value = raw.trim();
    if (value.isEmpty) return ('أدخل عنوان النفق أولًا.').tr(language);
    if (value.contains(RegExp(r'\s'))) {
      return ('العنوان يحتوي مسافات؛ انسخه كما هو من جلسة Kaggle.').tr(
        language,
      );
    }
    if (value.contains('\\')) {
      return ('العنوان يحتوي شرطة مائلة عكسية؛ انسخه كما هو من جلسة Kaggle.')
          .tr(language);
    }
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme) {
      return ('عنوان غير مفهوم. الصقه كاملًا كما ظهر في جلسة Kaggle.').tr(
        language,
      );
    }
    if (uri.scheme != 'https') {
      return ('العنوان يجب أن يبدأ بـ https:// حتى لا يسافر صوتك '
              'ومفتاحك بنص صريح.')
          .tr(language);
    }
    if (uri.host.isEmpty) return ('العنوان بلا مضيف صالح.').tr(language);
    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
      return ('منفذ العنوان خارج النطاق الصالح.').tr(language);
    }
    if (uri.userInfo.isNotEmpty) {
      return ('لا تضع بيانات اعتماد داخل العنوان؛ المفتاح في خانته.').tr(
        language,
      );
    }
    if (uri.hasQuery || uri.hasFragment) {
      return ('العنوان يجب أن يكون عنوان النفق الأساسي فقط، '
              'بلا إضافات بعد ؟ أو #.')
          .tr(language);
    }
    return null;
  }

  /// رسالة عربية لسبب رفض المفتاح، أو null إن كان مقبولًا شكليًا.
  /// صحة المفتاح الفعلية لا تظهر إلا عند أول تحليل (401).
  static String? validateApiKey(
    String raw, [
    AppLanguage language = AppLanguage.ar,
  ]) => raw.trim().isEmpty
      ? 'أدخل مفتاح النفق (X-API-Key) أولًا.'.tr(language)
      : null;

  Map<String, dynamic> toJson() => {
    'base_url': baseUrl.trim(),
    'api_key': apiKey.trim(),
  };

  @override
  bool operator ==(Object other) =>
      other is DevEndpointSettings &&
      other.baseUrl == baseUrl &&
      other.apiKey == apiKey;

  @override
  int get hashCode => Object.hash(baseUrl, apiKey);

  /// لا يكشف العنوان ولا المفتاح أبدًا، حتى في السجلات ورسائل
  /// الأخطاء: رابط النفق نفسه معلومة حساسة نسبيًا ما دام حيًا.
  @override
  String toString() =>
      'DevEndpointSettings('
      'baseUrl: ${baseUrl.isEmpty ? '(فارغ)' : '(محفوظ محليًا)'}, '
      'apiKey: ${apiKey.isEmpty ? '(فارغ)' : '(محفوظ محليًا)'})';
}

// --- الحفظ المحلي فقط ---

/// حفظ إعدادات النفق. التنفيذ الإنتاجي الوحيد هنا محلي على الجهاز؛
/// لا مزامنة ولا حساب ولا خادم وسيط.
abstract interface class DevEndpointStore {
  /// الإعدادات المحفوظة، أو فارغة إن لم يُضبط شيء بعد.
  Future<DevEndpointSettings> load();
  Future<void> save(DevEndpointSettings settings);

  /// مسح العنوان والمفتاح من الجهاز نهائيًا.
  Future<void> clear();
}

/// SharedPreferences على الجهاز فقط، بمفاتيح منفصلة عن حالة التطبيق
/// العامة حتى يسهل مسحها وحدها. ملحوظة صدق: SharedPreferences ليست
/// تخزينًا مشفّرًا؛ المفتاح مؤقت ويموت مع جلسة Kaggle، والويدجت
/// يصرّح بذلك ويتيح المسح في أي وقت.
class SharedPrefsDevEndpointStore implements DevEndpointStore {
  const SharedPrefsDevEndpointStore({this.enabled = kDevTunnelEnabled});

  /// بوابة debug (seam اختبارات؛ الإنتاج لا يمرّرها). عند الإغلاق:
  /// [load] يمسح أي إعداد قديم ويرجع فارغًا، و[save] لا يكتب شيئًا،
  /// بينما [clear] يعمل دائمًا حتى في release.
  final bool enabled;

  static const _baseUrlKey = 'isghaa.dev_endpoint.base_url.v1';
  static const _apiKeyKey = 'isghaa.dev_endpoint.api_key.v1';

  @override
  Future<DevEndpointSettings> load() async {
    if (!enabled) {
      // نسخة غير debug على جهاز كان عليه إعداد نفق من نسخة debug:
      // امسح السر القديم بدل قراءته أو تركه نائمًا على الجهاز.
      await clear();
      return const DevEndpointSettings();
    }
    final prefs = await SharedPreferences.getInstance();
    return DevEndpointSettings(
      baseUrl: safePrefsString(prefs, _baseUrlKey) ?? '',
      apiKey: safePrefsString(prefs, _apiKeyKey) ?? '',
    );
  }

  @override
  Future<void> save(DevEndpointSettings settings) async {
    if (!enabled) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_baseUrlKey, settings.baseUrl.trim());
    await prefs.setString(_apiKeyKey, settings.apiKey.trim());
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_baseUrlKey);
    await prefs.remove(_apiKeyKey);
  }
}

/// مخزن ذاكرة للاختبارات والمعاينات.
class MemoryDevEndpointStore implements DevEndpointStore {
  MemoryDevEndpointStore([this._settings = const DevEndpointSettings()]);

  DevEndpointSettings _settings;
  int saveCount = 0;
  int clearCount = 0;

  DevEndpointSettings get current => _settings;

  @override
  Future<DevEndpointSettings> load() async => _settings;

  @override
  Future<void> save(DevEndpointSettings settings) async {
    saveCount++;
    _settings = settings;
  }

  @override
  Future<void> clear() async {
    clearCount++;
    _settings = const DevEndpointSettings();
  }
}

// --- نماذج رد النفق ---

/// حالة النفق من GET /health (بلا مصادقة).
class DevTunnelHealth {
  const DevTunnelHealth({
    required this.ok,
    required this.model,
    required this.device,
    required this.dtype,
    required this.loadSeconds,
    required this.temporary,
    required this.note,
  });

  factory DevTunnelHealth.fromJson(Map<String, dynamic> json) =>
      DevTunnelHealth(
        ok: json['ok'] == true,
        model: _asString(json['model']),
        device: _asString(json['device']),
        dtype: _asString(json['dtype']),
        loadSeconds: _asDoubleOrNull(json['load_seconds']),
        temporary: json['temporary'] == true,
        note: _asString(json['note']),
      );

  final bool ok;
  final String model;

  /// cuda | cpu كما يعيده النفق.
  final String device;
  final String dtype;
  final double? loadSeconds;

  /// دائمًا true في عقد النفق: يموت بانتهاء جلسة Kaggle.
  final bool temporary;
  final String note;
}

/// خطأ تلاوة واحد من `explain_error` كما يعيده النفق.
///
/// الحقول الخام محفوظة كاملة في [raw] (قواعد التجويد المتداخلة
/// مثلًا)، والمفسَّر منها هنا ما تحتاجه الواجهة للعرض الأولي. لاحظ أن
/// الخادم يسمّي الفونيم المتوقع `preditected_ph` (خطأ إملائي في
/// مكتبة quran-transcript)؛ نقرأ الاسمين.
class DevRecitationError {
  const DevRecitationError({
    required this.uthmaniPos,
    required this.phPos,
    required this.errorType,
    required this.speechErrorType,
    required this.expectedPhonemes,
    required this.predictedPhonemes,
    required this.expectedLength,
    required this.predictedLength,
    required this.expectedTashkeel,
    required this.predictedTashkeel,
    required this.raw,
  });

  factory DevRecitationError.fromJson(Map<String, dynamic> json) =>
      DevRecitationError(
        uthmaniPos: _asIntPair(json['uthmani_pos']),
        phPos: _asIntPair(json['ph_pos']),
        errorType: _asString(json['error_type']),
        speechErrorType: _asString(json['speech_error_type']),
        expectedPhonemes: _asString(json['expected_ph']),
        predictedPhonemes: _asString(
          json['preditected_ph'] ?? json['predicted_ph'],
        ),
        expectedLength: _asInt(json['expected_len']),
        predictedLength: _asInt(json['predicted_len']),
        expectedTashkeel: _asStringOrNull(json['expected_tashkeel']),
        predictedTashkeel: _asStringOrNull(json['predicted_tashkeel']),
        raw: Map.unmodifiable(json),
      );

  /// موضع الخطأ في النص العثماني [بداية، نهاية] إن توفر.
  final List<int> uthmaniPos;

  /// موضع الخطأ في سلسلة الفونيمات [بداية، نهاية] إن توفر.
  final List<int> phPos;

  /// tajweed | normal | tashkeel.
  final String errorType;

  /// insert | delete | replace.
  final String speechErrorType;
  final String expectedPhonemes;
  final String predictedPhonemes;
  final int expectedLength;
  final int predictedLength;
  final String? expectedTashkeel;
  final String? predictedTashkeel;

  /// كائن الخطأ كاملًا كما جاء، لقواعد التجويد المتداخلة وغيرها.
  final Map<String, dynamic> raw;

  /// اسم نوع الخطأ بالعربية للعرض، بلا اختراع اسم حكم تجويد بعينه:
  /// النفق لا يرسل اسم الحكم في الحقول المفسرّة هنا.
  String get errorTypeLabelAr => switch (errorType) {
    'tajweed' => 'حكم تجويد',
    'tashkeel' => 'تشكيل',
    'normal' => 'حرف أو كلمة',
    _ => 'ملحوظة في التلاوة',
  };

  /// طبيعة الملحوظة بالعربية: زيادة/حذف/إبدال، أو فارغ إن لم تُعرف.
  String get speechErrorTypeLabelAr => switch (speechErrorType) {
    'insert' => 'زيادة',
    'delete' => 'حذف',
    'replace' => 'إبدال',
    _ => '',
  };

  /// عنوان الملحوظة للعرض، مثل «حذف — حكم تجويد».
  String get labelAr => speechErrorTypeLabelAr.isEmpty
      ? errorTypeLabelAr
      : '$speechErrorTypeLabelAr — $errorTypeLabelAr';

  String labelFor(AppLanguage language) {
    // Speech-error kinds are not UI verbs: حذف here is an omission in
    // the recitation, not the Delete button, so English is mapped by
    // kind instead of through the shared Arabic source text.
    final speech = switch (language) {
      AppLanguage.en => switch (speechErrorType) {
        'insert' => 'Addition',
        'delete' => 'Omission',
        'replace' => 'Substitution',
        _ => '',
      },
      AppLanguage.id => switch (speechErrorType) {
        'insert' => 'Tambahan',
        'delete' => 'Kekurangan',
        'replace' => 'Penggantian',
        _ => '',
      },
      AppLanguage.ar => speechErrorTypeLabelAr,
    };
    final type = errorTypeLabelAr.tr(language);
    return speechErrorTypeLabelAr.isEmpty ? type : '$speech — $type';
  }
}

/// نتيجة تحليل متزامن كاملة من POST /analyze.
class DevAnalysisResult {
  const DevAnalysisResult({
    required this.ok,
    required this.model,
    required this.device,
    required this.dtype,
    required this.surah,
    required this.ayahStart,
    required this.ayahEnd,
    required this.riwaya,
    required this.audioSeconds,
    required this.latencyMs,
    required this.predictedPhonemes,
    required this.referencePhonemes,
    required this.errors,
    required this.errorCount,
    required this.sifatCount,
    required this.advisoryAr,
    required this.advisoryEn,
  });

  factory DevAnalysisResult.fromJson(Map<String, dynamic> json) {
    final rawErrors = json['errors'];
    final errors = [
      if (rawErrors is List)
        for (final e in rawErrors)
          if (e is Map)
            DevRecitationError.fromJson(
              e.map((k, v) => MapEntry(k.toString(), v)),
            ),
    ];
    final advisoryAr = _capText(_asString(json['advisory_ar']).trim(), 1000);
    return DevAnalysisResult(
      ok: json['ok'] == true,
      model: _asString(json['model']),
      device: _asString(json['device']),
      dtype: _asString(json['dtype']),
      surah: _asInt(json['surah']),
      ayahStart: _asInt(json['ayah_start']),
      ayahEnd: _asInt(json['ayah_end']),
      riwaya: _asString(json['riwaya']),
      audioSeconds: _asDouble(json['audio_seconds']),
      latencyMs: _asInt(json['latency_ms']),
      predictedPhonemes: _asString(json['predicted_phonemes']),
      referencePhonemes: _asString(json['reference_phonemes']),
      errors: List.unmodifiable(errors),
      // القائمة المعروضة هي الحقيقة: error_count متناقض معها
      // (صفر مع ملحوظات، أو عدد بلا قائمة) كان يجعل الواجهة
      // تقول «لا أخطاء» فوق قائمة أخطاء أو العكس.
      errorCount: errors.length,
      sifatCount: _asInt(json['sifat_count']),
      // لا نتيجة بلا إشعار AI: احتياطي محلي إن غاب من الرد.
      advisoryAr: advisoryAr.isEmpty ? kDevAiAdvisoryAr : advisoryAr,
      advisoryEn: _capText(_asString(json['advisory_en']).trim(), 1000),
    );
  }

  final bool ok;
  final String model;
  final String device;
  final String dtype;
  final int surah;
  final int ayahStart;
  final int ayahEnd;
  final String riwaya;
  final double audioSeconds;

  /// زمن استدلال النموذج على الخادم بالملي ثانية.
  final int latencyMs;
  final String predictedPhonemes;
  final String referencePhonemes;
  final List<DevRecitationError> errors;
  final int errorCount;
  final int sifatCount;

  /// إشعار AI الإلزامي؛ الواجهة ملزمة بعرضه مع أي نتيجة.
  final String advisoryAr;
  final String advisoryEn;

  /// The mandatory AI advisory in [language]: the server's own text
  /// when sent, else the local fallback in that language.
  String advisoryFor(AppLanguage language) {
    if (language == AppLanguage.ar) return advisoryAr;
    if (advisoryEn.trim().isNotEmpty) return advisoryEn;
    return kDevAiAdvisoryEn;
  }
}

/// نص خادمي آمن للعرض: لا محارف تحكم ولا محارف اتجاه خادعة
/// (bidi overrides) تعيد ترتيب ما يراه المستخدم.
String _asString(Object? v) => v is String
    ? v.replaceAll(
        RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\u202A-\u202E\u2066-\u2069]'),
        '',
      )
    : '';
String? _asStringOrNull(Object? v) => v is String ? _asString(v) : null;

/// سقف طول بلا قصّ زوج بديل (surrogate) في منتصفه.
String _capText(String text, int maxRunes) => text.runes.length <= maxRunes
    ? text
    : '${String.fromCharCodes(text.runes.take(maxRunes))}…';
double _asDouble(Object? v) => v is num ? v.toDouble() : 0;
double? _asDoubleOrNull(Object? v) => v is num ? v.toDouble() : null;
int _asInt(Object? v) => v is num ? v.toInt() : 0;
List<int> _asIntPair(Object? v) => v is List
    ? List.unmodifiable([
        for (final e in v)
          if (e is num) e.toInt(),
      ])
    : const [];

// --- أخطاء النفق ---

/// المفتاح مرفوض (401): مفتاح خاطئ، أو جلسة/نفق جديد بمفتاح جديد.
/// لا إعادة قبل تصحيح العنوان/المفتاح.
class DevUnauthorizedException extends AnalysisClientException {
  const DevUnauthorizedException()
    : super(
        code: 'DEV_UNAUTHORIZED',
        kind: AnalysisErrorKind.unauthorized,
        messageAr:
            'رفض النفق المفتاح (401). تأكد أنك نسخت مفتاح جلسة Kaggle '
            'الحالية نفسها؛ كل جلسة جديدة لها عنوان ومفتاح جديدان. '
            'تسجيلك محفوظ على جهازك ولم يُحلَّل؛ صحّح المفتاح أولًا '
            'ثم أعد المحاولة.',
        messageEn:
            'The tunnel rejected the key (401). Make sure you copied the '
            'key from the current Kaggle session; each new session has a '
            'new address and key. Your recording is saved on your device '
            'and was not analyzed; fix the key first, then try again.',
        messageId:
            'Terowongan menolak kunci (401). Pastikan Anda menyalin '
            'kunci dari sesi Kaggle saat ini; setiap sesi baru memiliki '
            'alamat dan kunci baru. Rekaman Anda tersimpan di perangkat '
            'dan belum dianalisis; perbaiki kunci terlebih dahulu, lalu '
            'coba lagi.',
        statusCode: 401,
      );
}

/// تعذّر الوصول للنفق: غالبًا انتهت جلسة Kaggle فمات الرابط.
/// أثناء POST التحليل النتيجة غامضة فلا إعادة تلقائية؛ في GET
/// الصحة الإعادة آمنة ضمن السياسة.
class DevNetworkException extends AnalysisClientException {
  DevNetworkException({
    super.cause,
    super.mayHaveReachedServer = true,
    super.isAutoRetryable = false,
    super.canRetryManually = false,
    bool recordingContext = true,
    String? messageAr,
    String? messageEn,
    String? messageId,
  }) : super(
         code: 'DEV_NETWORK_ERROR',
         kind: AnalysisErrorKind.noNetwork,
         messageAr:
             messageAr ??
             'تعذّر الوصول إلى نفق التطوير. غالبًا انتهت جلسة Kaggle '
                 'فمات الرابط؛ شغّل جلسة جديدة وحدّث العنوان والمفتاح. '
                 '${analysisErrorGuidanceAr(kind: AnalysisErrorKind.noNetwork, mayHaveReachedServer: mayHaveReachedServer, canRetryManually: canRetryManually, recordingContext: recordingContext)}',
         messageEn:
             messageEn ??
             'Could not reach the development tunnel. The Kaggle '
                 'session has probably ended and the link died; start '
                 'a new session and update the address and key. '
                 '${analysisErrorGuidanceEn(kind: AnalysisErrorKind.noNetwork, mayHaveReachedServer: mayHaveReachedServer, canRetryManually: canRetryManually, recordingContext: recordingContext)}',
         messageId:
             messageId ??
             'Tidak dapat menjangkau terowongan pengembangan. Sesi '
                 'Kaggle mungkin telah berakhir dan tautannya mati; '
                 'mulai sesi baru dan perbarui alamat serta kunci. '
                 '${analysisErrorGuidanceId(kind: AnalysisErrorKind.noNetwork, mayHaveReachedServer: mayHaveReachedServer, canRetryManually: canRetryManually, recordingContext: recordingContext)}',
       );
}

/// انتهت مهلة النفق الإجمالية؛ أثناء التحليل قد يكون الموديل
/// يعمل فعلًا، فلا رفع مكرر تلقائيًا أو يدويًا للتسجيل نفسه مؤقتًا.
class DevTimeoutException extends DevNetworkException {
  DevTimeoutException({
    super.cause,
    super.mayHaveReachedServer = true,
    super.isAutoRetryable = false,
    super.canRetryManually = false,
    super.recordingContext = true,
  }) : super(
         messageAr:
             'انتهت مهلة انتظار نفق التطوير. '
             '${analysisErrorGuidanceAr(kind: AnalysisErrorKind.timeout, mayHaveReachedServer: mayHaveReachedServer, canRetryManually: canRetryManually, recordingContext: recordingContext)}',
         messageEn:
             'Timed out waiting for the development tunnel. '
             '${analysisErrorGuidanceEn(kind: AnalysisErrorKind.timeout, mayHaveReachedServer: mayHaveReachedServer, canRetryManually: canRetryManually, recordingContext: recordingContext)}',
         messageId:
             'Waktu menunggu terowongan pengembangan habis. '
             '${analysisErrorGuidanceId(kind: AnalysisErrorKind.timeout, mayHaveReachedServer: mayHaveReachedServer, canRetryManually: canRetryManually, recordingContext: recordingContext)}',
       );

  @override
  String get code => 'DEV_TIMEOUT';

  @override
  AnalysisErrorKind get kind => AnalysisErrorKind.timeout;
}

// --- عميل النفق ---

/// عميل نفق Kaggle المؤقت. [httpClient] قابل للحقن للاختبارات
/// (MockClient من package:http/testing.dart).
///
/// يُبنى من [DevEndpointSettings] مدخلة محليًا فقط؛ العنوان غير
/// الصالح يرمي [ArgumentError] عند البناء، فلا طلب يخرج لعنوان
/// http أو مشوّه أبدًا.
class DevTunnelClient {
  DevTunnelClient(
    DevEndpointSettings settings, {
    http.Client? httpClient,
    this.healthTimeout = const Duration(seconds: 15),
    // الاستدلال مقفل بقفل واحد على GPU النفق وقد ينتظر دوره؛ مهلة
    // سخية بدل قطع تحليل جارٍ فعلًا.
    this.analyzeTimeout = const Duration(minutes: 3),
    this.retryPolicy = const AnalysisRetryPolicy(),
    this.ambiguousSubmissionCooldown = const Duration(minutes: 10),
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
    String Function()? idempotencyKeyFactory,
    // بوابة debug (seam اختبارات؛ الإنتاج لا يمرّرها): خارج debug
    // يُرفض بناء العميل أصلًا، فلا يخرج أي طلب نفق من release حتى
    // لو استُدعي هذا المسار خطأً بإعدادات محفوظة قديمة.
    bool enabled = kDevTunnelEnabled,
  }) : _settings = settings,
       _http = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _delay = delay ?? Future<void>.delayed,
       _now = now ?? DateTime.now,
       _idempotencyKeyFactory = idempotencyKeyFactory ?? _newDevKey {
    if (!enabled) {
      if (_ownsHttpClient) _http.close();
      throw StateError('development tunnel is debug-only');
    }
    final error = DevEndpointSettings.validateBaseUrl(settings.baseUrl);
    if (error != null) {
      // بلا قيمة العنوان في الرسالة: لا يتسرب الرابط إلى سجل.
      throw ArgumentError('baseUrl: $error');
    }
  }

  final DevEndpointSettings _settings;
  final http.Client _http;
  final bool _ownsHttpClient;
  final Duration healthTimeout;
  final Duration analyzeTimeout;
  final AnalysisRetryPolicy retryPolicy;
  final Duration ambiguousSubmissionCooldown;
  final Future<void> Function(Duration) _delay;
  final DateTime Function() _now;
  final String Function() _idempotencyKeyFactory;
  final Map<String, Future<DevAnalysisResult>> _inFlight = {};
  final Map<String, String> _idempotencyKeys = {};
  final Map<String, DateTime> _ambiguous = {};

  Uri get baseUrl => _settings.normalizedBaseUrl!;

  /// تجهيز آخر رفع من ملف عبر النفق، كمسار الباك إند تمامًا:
  /// WAV PCM16 مقلّم الصمت الطويل/مطبّع الخفوت، والأصل لا يُمسّ.
  PreparedWavUpload? _lastPreparation;
  PreparedWavUpload? get lastPreparation => _lastPreparation;

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  /// GET /health بلا أي مصادقة (لا يُرسل المفتاح هنا أصلًا).
  /// نجاحها يثبت حياة النفق والنموذج، ولا يثبت صحة المفتاح.
  ///
  /// لا تُتبع إعادة التوجيه أبدًا في هذا العميل: المفتاح والصوت
  /// يذهبان إلى العنوان الذي أدخله المستخدم فقط، فلا يعيد توجيه
  /// 307/308 إرسالهما إلى مضيف آخر.
  Future<DevTunnelHealth> health({AnalysisRetryCallback? onRetry}) {
    return _withRetry(() async {
      final request = http.Request('GET', _uri('/health'))
        ..followRedirects = false;
      final response = await _sendCapped(
        request,
        healthTimeout,
        isSafeRead: true,
        recordingContext: false,
      );
      return DevTunnelHealth.fromJson(
        _decodeOrThrow(response, isSafeRead: true, recordingContext: false),
      );
    }, onRetry: onRetry);
  }

  Future<T> _withRetry<T>(
    Future<T> Function() operation, {
    AnalysisRetryCallback? onRetry,
  }) async {
    var attempt = 1;
    while (true) {
      try {
        return await operation();
      } on AnalysisClientException catch (e) {
        if (!e.isAutoRetryable) rethrow;
        final delay = retryPolicy.delayAfter(
          failedAttempt: attempt,
          retryAfter: e.retryAfter,
        );
        if (delay == null) rethrow;
        onRetry?.call(
          AnalysisRetryNotice(
            error: e,
            nextAttempt: attempt + 1,
            maxAttempts: retryPolicy.maxAttempts,
            delay: delay,
          ),
        );
        await _delay(delay);
        attempt++;
      }
    }
  }

  /// يرفع ملف تسجيل من الجهاز لتحليل متزامن واحد عبر النفق.
  ///
  /// يتحقق من النطاق والرواية وحجم الملف قبل قراءته كاملًا في
  /// الذاكرة، فلا يُحمَّل ملف ضخم أصلًا.
  Future<DevAnalysisResult> analyzeRecording({
    required String filePath,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
    String riwaya = 'hafs',
    bool prepareAudio = true,
    AnalysisRetryCallback? onRetry,
  }) async {
    _validateRange(surah, ayahStart, ayahEnd, riwaya);
    final file = File(filePath);
    // فوق حد النفق قد يدخل بالتقليم، لكن ملفًا عملاقًا لا يُقرأ.
    if (await file.length() > 64 * 1024 * 1024) {
      _validateUploadSize(64 * 1024 * 1024 + 1);
    }
    final bytes = await file.readAsBytes();
    PreparedWavUpload? prepared;
    if (filePath.toLowerCase().endsWith('.wav')) {
      // كمسار الباك إند: تالف/فارغ/قصير يُرفض قبل أي رفع للنفق.
      final problem = validateWavRecordingBytes(bytes);
      if (problem != null) {
        throw ArgumentError.value(filePath, 'filePath', problem.messageAr);
      }
      if (prepareAudio) {
        prepared = prepareWavForUpload(bytes);
        _lastPreparation = prepared;
        if (prepared.changed &&
            prepared.preparedDuration < kMinRecordingDuration) {
          throw ArgumentError.value(
            filePath,
            'filePath',
            WavRecordingProblem.tooShort.messageAr,
          );
        }
      }
    }
    return analyzeBytes(
      bytes: prepared?.bytes ?? bytes,
      filename: filePath.split(RegExp(r'[/\\]')).last,
      surah: surah,
      ayahStart: ayahStart,
      ayahEnd: ayahEnd,
      riwaya: riwaya,
      onRetry: onRetry,
    );
  }

  /// كـ[analyzeRecording] لكن من بايتات في الذاكرة (اختبارات/مصادر أخرى).
  ///
  /// يرمي [ArgumentError] لرواية غير حفص أو نطاق غير صالح أو صوت
  /// فارغ/أكبر من حد النفق قبل أي رفع، و[DevUnauthorizedException]
  /// عند 401، و[DevNetworkException] عند تعذّر الوصول أو انتهاء
  /// المهلة الإجمالية، و[AnalysisClientException] لباقي أخطاء النفق.
  Future<DevAnalysisResult> analyzeBytes({
    required List<int> bytes,
    required String filename,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
    String riwaya = 'hafs',
    AnalysisRetryCallback? onRetry,
  }) async {
    _validateRange(surah, ayahStart, ayahEnd, riwaya);
    _validateUploadSize(bytes.length);
    final apiKey = _settings.apiKey.trim();
    if (apiKey.isEmpty) {
      throw const AnalysisClientException(
        code: 'DEV_API_KEY_MISSING',
        kind: AnalysisErrorKind.unauthorized,
        messageAr:
            'لا مفتاح محفوظ لنفق التطوير. تسجيلك محفوظ على جهازك '
            'ولم يُرفع؛ أدخل العنوان والمفتاح من إعدادات نفق '
            'التطوير أولًا ثم أعد المحاولة.',
        messageEn:
            'No development tunnel key is saved. Your recording is '
            'saved on your device and was not uploaded; enter the '
            'address and key in the development tunnel settings '
            'first, then try again.',
        messageId:
            'Tidak ada kunci terowongan pengembangan yang tersimpan. '
            'Rekaman Anda tersimpan di perangkat dan belum diunggah; '
            'masukkan alamat dan kunci di pengaturan terowongan '
            'pengembangan terlebih dahulu, lalu coba lagi.',
      );
    }
    _ambiguous.removeWhere((_, until) => !_now().isBefore(until));
    final fingerprint = await _fingerprint(
      bytes: bytes,
      surah: surah,
      ayahStart: ayahStart,
      ayahEnd: ayahEnd,
    );
    final inFlight = _inFlight[fingerprint];
    if (inFlight != null) return inFlight;
    final ambiguousUntil = _ambiguous[fingerprint];
    if (ambiguousUntil != null) {
      if (_now().isBefore(ambiguousUntil)) {
        throw AnalysisClientException(
          code: 'DEV_DUPLICATE_SUBMISSION_PREVENTED',
          kind: AnalysisErrorKind.timeout,
          mayHaveReachedServer: true,
          messageAr:
              'أوقفنا إعادة رفع التسجيل نفسه مؤقتًا. '
              '${analysisErrorGuidanceAr(kind: AnalysisErrorKind.timeout, mayHaveReachedServer: true)}',
          messageEn:
              'We temporarily blocked re-uploading the same recording. '
              '${analysisErrorGuidanceEn(kind: AnalysisErrorKind.timeout, mayHaveReachedServer: true)}',
          messageId:
              'Kami sementara memblokir pengunggahan ulang rekaman '
              'yang sama. '
              '${analysisErrorGuidanceId(kind: AnalysisErrorKind.timeout, mayHaveReachedServer: true)}',
        );
      }
      _ambiguous.remove(fingerprint);
      _idempotencyKeys.remove(fingerprint);
    }
    final future = _withRetry(
      () => _analyzeOnce(
        fingerprint: fingerprint,
        apiKey: apiKey,
        bytes: bytes,
        filename: filename,
        surah: surah,
        ayahStart: ayahStart,
        ayahEnd: ayahEnd,
      ),
      onRetry: onRetry,
    );
    _inFlight[fingerprint] = future;
    try {
      final result = await future;
      _idempotencyKeys.remove(fingerprint);
      return result;
    } on AnalysisClientException catch (e) {
      if (e.mayHaveReachedServer && !e.canRetryManually) {
        _ambiguous[fingerprint] = _now().add(ambiguousSubmissionCooldown);
      }
      rethrow;
    } finally {
      if (identical(_inFlight[fingerprint], future)) {
        _inFlight.remove(fingerprint);
      }
    }
  }

  Future<String> _fingerprint({
    required List<int> bytes,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
  }) async {
    final sink = Sha256().newHashSink()
      ..add(utf8.encode('isghaa-dev|$surah|$ayahStart|$ayahEnd|'))
      ..add(bytes)
      ..close();
    final digest = await sink.hash();
    return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<DevAnalysisResult> _analyzeOnce({
    required String fingerprint,
    required String apiKey,
    required List<int> bytes,
    required String filename,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
  }) async {
    final idempotencyKey = _idempotencyKeys.putIfAbsent(
      fingerprint,
      _idempotencyKeyFactory,
    );
    final request = http.MultipartRequest('POST', _uri('/analyze'))
      ..followRedirects = false
      ..headers['X-API-Key'] = apiKey
      // النفق الحالي يتجاهله؛ ثباته عبر الإعادات يجهّز العقد لأي
      // دعم خادمي لاحق، والحماية الفعلية هنا عميلية.
      ..headers['Idempotency-Key'] = idempotencyKey
      ..fields['surah'] = '$surah'
      ..fields['ayah_start'] = '$ayahStart'
      ..fields['ayah_end'] = '$ayahEnd'
      // حرفيًا كما يقبل النفق: hafs فقط بعد قصّ المسافات وخفض
      // الحروف خادميًا؛ نرسل الصورة المعيارية نفسها.
      ..fields['riwaya'] = 'hafs'
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: _safeFilename(filename),
        ),
      );
    final response = await _sendCapped(
      request,
      analyzeTimeout,
      isSubmission: true,
    );
    final result = DevAnalysisResult.fromJson(
      _decodeOrThrow(response, isSubmission: true),
    );
    if (!result.ok) {
      throw _unreadable(isSubmission: true);
    }
    // نتيجة لا تصدي نطاق الطلب (وسيط/نفق آخر/رد مختلط) لا
    // تُنسب لهذا التسجيل: ملحوظات سورة أخرى على آيات هذه السورة
    // أسوأ من خطأ صريح غامض يمنع إعادة الرفع المكررة.
    if (result.surah != surah ||
        result.ayahStart != ayahStart ||
        result.ayahEnd != ayahEnd ||
        result.riwaya.trim().toLowerCase() != 'hafs') {
      throw _unreadable(isSubmission: true);
    }
    return result;
  }

  AnalysisClientException _unreadable({
    bool isSubmission = false,
    bool isSafeRead = false,
    bool recordingContext = true,
    String code = 'DEV_INVALID_RESPONSE',
    int? statusCode,
  }) => AnalysisClientException(
    code: code,
    statusCode: statusCode,
    kind: AnalysisErrorKind.unreadableResponse,
    mayHaveReachedServer: isSubmission || isSafeRead,
    isAutoRetryable: isSafeRead,
    canRetryManually: !isSubmission,
    messageAr:
        'رد غير مفهوم من نفق التطوير. '
        '${analysisErrorGuidanceAr(kind: AnalysisErrorKind.unreadableResponse, mayHaveReachedServer: isSubmission, canRetryManually: !isSubmission, recordingContext: recordingContext)}',
    messageEn:
        'Unparseable response from the development tunnel. '
        '${analysisErrorGuidanceEn(kind: AnalysisErrorKind.unreadableResponse, mayHaveReachedServer: isSubmission, canRetryManually: !isSubmission, recordingContext: recordingContext)}',
    messageId:
        'Respons terowongan pengembangan tidak terbaca. '
        '${analysisErrorGuidanceId(kind: AnalysisErrorKind.unreadableResponse, mayHaveReachedServer: isSubmission, canRetryManually: !isSubmission, recordingContext: recordingContext)}',
  );

  /// يرسل الطلب ويقرأ الجسم بسقف حجم، بمهلة إجمالية واحدة تشمل
  /// الإرسال والانتظار والقراءة معًا (لا مهلة مضاعفة).
  Future<http.Response> _sendCapped(
    http.BaseRequest request,
    Duration timeout, {
    bool isSubmission = false,
    bool isSafeRead = false,
    bool recordingContext = true,
  }) async {
    final watch = Stopwatch()..start();
    Duration remaining() {
      final left = timeout - watch.elapsed;
      if (left <= Duration.zero) throw TimeoutException('development tunnel');
      return left;
    }

    try {
      final streamed = await _http.send(request).timeout(remaining());
      final chunks = <int>[];
      await (() async {
        await for (final chunk in streamed.stream) {
          if (watch.elapsed > timeout) {
            throw TimeoutException('development tunnel');
          }
          chunks.addAll(chunk);
          if (chunks.length > kDevMaxResponseBytes) {
            throw _unreadable(
              code: 'DEV_RESPONSE_TOO_LARGE',
              statusCode: streamed.statusCode,
              isSubmission: isSubmission,
              isSafeRead: isSafeRead,
              recordingContext: recordingContext,
            );
          }
        }
      })().timeout(remaining());
      return http.Response.bytes(
        chunks,
        streamed.statusCode,
        headers: streamed.headers,
        request: request,
        isRedirect: streamed.isRedirect,
        persistentConnection: streamed.persistentConnection,
        reasonPhrase: streamed.reasonPhrase,
      );
    } on AnalysisClientException {
      rethrow;
    } on TimeoutException catch (e) {
      throw DevTimeoutException(
        cause: e,
        mayHaveReachedServer: isSubmission,
        isAutoRetryable: isSafeRead,
        canRetryManually: !isSubmission,
        recordingContext: recordingContext,
      );
    } on SocketException catch (e) {
      throw DevNetworkException(
        cause: e,
        mayHaveReachedServer: isSubmission,
        isAutoRetryable: isSafeRead,
        canRetryManually: !isSubmission,
        recordingContext: recordingContext,
      );
    } on http.ClientException catch (e) {
      throw DevNetworkException(
        cause: e,
        mayHaveReachedServer: isSubmission,
        isAutoRetryable: isSafeRead,
        canRetryManually: !isSubmission,
        recordingContext: recordingContext,
      );
    }
  }

  void _validateUploadSize(int length) {
    if (length <= 0) {
      throw ArgumentError('ملف الصوت فارغ؛ سجّل تلاوتك أولًا.');
    }
    if (length > kDevMaxUploadBytes) {
      throw ArgumentError(
        'حجم الصوت يتجاوز حد نفق التطوير '
        '(${kDevMaxUploadBytes ~/ (1024 * 1024)}MB)؛ قسّم التلاوة '
        'عند الوقفات إلى مقاطع أقصر.',
      );
    }
  }

  /// اسم ملف بلا مسار: لا يتسرب مسار الجهاز أو اسم مستخدمه إلى
  /// خادم النفق في ترويسة multipart.
  String _safeFilename(String filename) {
    final base = filename.split(RegExp(r'[/\\]')).last.trim();
    return base.isEmpty ? 'recitation.wav' : base;
  }

  void _validateRange(int surah, int ayahStart, int ayahEnd, String riwaya) {
    // النفق يقبل hafs بعد strip/lower فقط (لا أسماء عربية كما في
    // الباك إند الإنتاجي)؛ نطابق عقده حرفيًا.
    if (riwaya.trim().toLowerCase() != 'hafs') {
      throw ArgumentError.value(
        riwaya,
        'riwaya',
        'التصحيح بالذكاء الاصطناعي متاح حاليًا لرواية حفص فقط، حتى لا '
            'يُحسب اختلاف رواية صحيح خطأً.',
      );
    }
    if (surah < 1 || surah > 114) {
      throw ArgumentError.value(surah, 'surah', 'رقم السورة بين ١ و١١٤');
    }
    if (ayahStart < 1 || ayahEnd < ayahStart) {
      throw ArgumentError('نطاق آيات غير صالح: $ayahStart–$ayahEnd');
    }
    final ayahCount = kDevAyahCounts[surah - 1];
    if (ayahEnd > ayahCount) {
      throw ArgumentError(
        'نهاية النطاق ($ayahEnd) تتجاوز آيات السورة ($ayahCount).',
      );
    }
  }

  Map<String, dynamic> _decodeOrThrow(
    http.Response response, {
    bool isSubmission = false,
    bool isSafeRead = false,
    bool recordingContext = true,
  }) {
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      json = null;
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (json == null) {
        throw _unreadable(
          statusCode: response.statusCode,
          isSubmission: isSubmission,
          isSafeRead: isSafeRead,
          recordingContext: recordingContext,
        );
      }
      return json;
    }
    if (response.statusCode == 401) {
      throw const DevUnauthorizedException();
    }
    // أخطاء FastAPI: {detail: "نص"} غالبًا، وقائمة عند تحقق الحقول.
    // النص يُنقّى: لا مفتاح/رابط/محارف خادعة تصل للواجهة.
    final detail = json?['detail'];
    final rawDetail = detail is String && detail.isNotEmpty
        ? detail
        : detail is Map
        ? _asString(detail['message_en'])
        : detail is List
        ? detail.map((e) => e.toString()).join('; ')
        : '';
    final detailText = _sanitizeServerText(rawDetail);
    final retryAfter = _parseRetryAfter(response.headers['retry-after']);
    final status = response.statusCode;
    final lower = detailText.toLowerCase();
    final (
      kind,
      isAutoRetryable,
      canRetryManually,
      mayHaveReachedServer,
    ) = switch (status) {
      408 => (
        AnalysisErrorKind.timeout,
        isSafeRead,
        !isSubmission,
        isSubmission,
      ),
      413 || 415 => (AnalysisErrorKind.invalidFile, false, false, false),
      400 || 422 => (
        lower.contains('hafs') ||
                lower.contains('riwaya') ||
                lower.contains('ayah') ||
                lower.contains('surah') ||
                lower.contains('range')
            ? AnalysisErrorKind.invalidRequest
            : AnalysisErrorKind.invalidFile,
        false,
        false,
        false,
      ),
      403 => (AnalysisErrorKind.unauthorized, false, false, false),
      429 => (
        lower.contains('quota')
            ? AnalysisErrorKind.quotaRejected
            : AnalysisErrorKind.serverBusy,
        // بلا Retry-After أو بموعد أبعد من السقف لا إعادة تلقائية.
        retryAfter != null && retryAfter <= retryPolicy.maxDelay,
        true,
        false,
      ),
      503 => (
        AnalysisErrorKind.serverBusy,
        // 503 صريح بموعد/سبب ازدحام يُعاد؛ العام أثناء الرفع قد
        // يخفي وصولًا للتحليل فلا إعادة مكررة.
        isSafeRead ||
            ((retryAfter != null && retryAfter <= retryPolicy.maxDelay) ||
                lower.contains('busy') ||
                lower.contains('queue') ||
                lower.contains('full') ||
                lower.contains('not ready')),
        !isSubmission ||
            retryAfter != null ||
            lower.contains('busy') ||
            lower.contains('queue') ||
            lower.contains('full') ||
            lower.contains('not ready'),
        isSubmission &&
            retryAfter == null &&
            !lower.contains('busy') &&
            !lower.contains('queue') &&
            !lower.contains('full') &&
            !lower.contains('not ready'),
      ),
      502 || 504 => (
        AnalysisErrorKind.serverError,
        isSafeRead,
        !isSubmission,
        isSubmission,
      ),
      >= 500 => (AnalysisErrorKind.serverError, isSafeRead, true, false),
      _ => (AnalysisErrorKind.serverError, false, false, false),
    };
    final baseAr = switch (kind) {
      AnalysisErrorKind.serverBusy => 'نفق التطوير مشغول مؤقتًا ($status).',
      AnalysisErrorKind.quotaRejected =>
        'رفض النفق الطلب لبلوغ حد مؤقت ($status).',
      AnalysisErrorKind.invalidFile =>
        'ملف التسجيل غير صالح للتحليل عبر النفق ($status).',
      AnalysisErrorKind.invalidRequest =>
        'طلب التحليل عبر النفق غير صالح ($status).',
      AnalysisErrorKind.timeout => 'انتهت مهلة انتظار نفق التطوير ($status).',
      AnalysisErrorKind.unauthorized =>
        'رفض نفق التطوير بيانات الدخول ($status).',
      _ => 'رفض نفق التطوير الطلب ($status).',
    };
    final baseEn = detailText.isEmpty
        ? 'The development tunnel rejected the request ($status).'
        : 'The development tunnel rejected the request ($status): '
              '$detailText';
    // Server detail text stays in its source language for Indonesian.
    final baseId = switch (kind) {
      AnalysisErrorKind.serverBusy =>
        'Terowongan pengembangan sedang sibuk sementara ($status).',
      AnalysisErrorKind.quotaRejected =>
        'Terowongan menolak permintaan karena batas sementara ($status).',
      AnalysisErrorKind.invalidFile =>
        'Berkas rekaman tidak valid untuk dianalisis melalui '
            'terowongan ($status).',
      AnalysisErrorKind.invalidRequest =>
        'Permintaan analisis melalui terowongan tidak valid ($status).',
      AnalysisErrorKind.timeout =>
        'Waktu menunggu terowongan pengembangan habis ($status).',
      AnalysisErrorKind.unauthorized =>
        'Terowongan pengembangan menolak data masuk ($status).',
      _ => 'Terowongan pengembangan menolak permintaan ($status).',
    };
    throw AnalysisClientException(
      code: 'DEV_HTTP_$status',
      messageAr:
          '$baseAr ${analysisErrorGuidanceAr(kind: kind, retryAfter: retryAfter, mayHaveReachedServer: mayHaveReachedServer, canRetryManually: canRetryManually, recordingContext: recordingContext)}',
      messageEn:
          '$baseEn ${analysisErrorGuidanceEn(kind: kind, retryAfter: retryAfter, mayHaveReachedServer: mayHaveReachedServer, canRetryManually: canRetryManually, recordingContext: recordingContext)}',
      messageId:
          '$baseId ${analysisErrorGuidanceId(kind: kind, retryAfter: retryAfter, mayHaveReachedServer: mayHaveReachedServer, canRetryManually: canRetryManually, recordingContext: recordingContext)}',
      statusCode: status,
      retryAfter: retryAfter,
      kind: kind,
      isAutoRetryable: isAutoRetryable,
      canRetryManually: canRetryManually,
      mayHaveReachedServer: mayHaveReachedServer,
    );
  }

  Duration? _parseRetryAfter(String? value) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty) return null;
    final seconds = int.tryParse(raw);
    if (seconds != null) {
      return seconds <= 0 ? Duration.zero : Duration(seconds: seconds);
    }
    try {
      final wait = HttpDate.parse(raw).difference(_now().toUtc());
      return wait <= Duration.zero ? Duration.zero : wait;
    } on FormatException {
      return null;
    }
  }

  String _sanitizeServerText(String text) {
    var cleaned = text;
    final apiKey = _settings.apiKey.trim();
    if (apiKey.isNotEmpty) cleaned = cleaned.replaceAll(apiKey, '(محذوف)');
    final baseUrl = _settings.baseUrl.trim();
    if (baseUrl.isNotEmpty) cleaned = cleaned.replaceAll(baseUrl, '(محذوف)');
    cleaned = cleaned.replaceAll(
      RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\u202A-\u202E\u2066-\u2069]'),
      '',
    );
    cleaned = cleaned.trim();
    cleaned = _capText(cleaned, 300);
    return cleaned;
  }

  /// يغلق عميل HTTP إن كان هذا العميل مالكه (لم يُحقن من الخارج).
  void close() {
    if (_ownsHttpClient) _http.close();
  }
}

String _newDevKey() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int a, int b) => bytes
      .sublist(a, b)
      .map((e) => e.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-'
      '${hex(10, 16)}';
}

/// يبني عميل نفق من الإعدادات المحفوظة محليًا، أو null إن لم تُضبط
/// بعد (الحالة الطبيعية لأي مستخدم عادي). للمنسّق عند الربط:
///
/// ```dart
/// final devClient = await loadDevTunnelClient();
/// ```
Future<DevTunnelClient?> loadDevTunnelClient({
  DevEndpointStore? store,
  http.Client? httpClient,
  bool enabled = kDevTunnelEnabled,
}) async {
  if (!enabled) {
    // خارج debug: لا قراءة للإعداد ولا بناء عميل، ومسح أي سر قديم.
    try {
      await (store ?? const SharedPrefsDevEndpointStore()).clear();
    } catch (_) {
      // فشل المسح لا يفتح النفق؛ يبقى غير متاح في هذه النسخة.
    }
    return null;
  }
  final settings = await (store ?? const SharedPrefsDevEndpointStore()).load();
  if (!settings.isConfigured) return null;
  return DevTunnelClient(settings, httpClient: httpClient);
}

// --- ويدجت الإعدادات ---

/// إعدادات نفق التطوير (عربي RTL): إدخال العنوان والمفتاح، حفظهما
/// محليًا فقط، اختبار الاتصال، ومسحهما.
///
/// [store] و[clientFactory] قابلان للحقن للاختبارات. [onChanged]
/// يُستدعى بعد الحفظ (بالإعدادات) وبعد المسح (بـnull) ليعيد المنسّق
/// بناء عميل التحليل إن أراد.
class DevEndpointSettingsView extends StatefulWidget {
  const DevEndpointSettingsView({
    super.key,
    this.store,
    this.clientFactory,
    this.onChanged,
    this.enabled = kDevTunnelEnabled,
  });

  /// بوابة debug (seam اختبارات؛ الإنتاج لا يمرّرها). عند الإغلاق
  /// الويدجت خامل تمامًا: لا يعرض شيئًا، ولا يقرأ الإعداد المحفوظ
  /// (فلا يظهر سر قديم)، ولا يحفظ ولا يختبر اتصالًا.
  final bool enabled;

  final DevEndpointStore? store;

  /// يبني عميلًا من إعدادات مدخلة لاختبار الاتصال (MockClient في
  /// الاختبارات). الافتراضي [DevTunnelClient] حقيقي.
  final DevTunnelClient Function(DevEndpointSettings settings)? clientFactory;

  final ValueChanged<DevEndpointSettings?>? onChanged;

  @override
  State<DevEndpointSettingsView> createState() =>
      _DevEndpointSettingsViewState();
}

class _DevEndpointSettingsViewState extends State<DevEndpointSettingsView> {
  late final DevEndpointStore _store =
      widget.store ?? const SharedPrefsDevEndpointStore();
  final _urlController = TextEditingController();
  final _keyController = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _showKey = false;
  bool _hasSaved = false;
  // Stored as Arabic source templates so a language switch re-renders
  // them; display goes through tr/trf/messageFor.
  String? _urlError;
  String? _keyError;
  String? _statusTemplate;
  List<Object?> _statusArgs = const [];
  AnalysisClientException? _statusException;
  bool _statusIsError = false;

  bool get _hasStatus => _statusTemplate != null || _statusException != null;

  String _statusText(AppLanguage language) =>
      _statusException?.messageFor(language) ??
      _statusTemplate!.trf(language, _statusArgs);

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _loadSaved();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _loadSaved() async {
    try {
      final saved = await _store.load();
      if (!mounted) return;
      setState(() {
        _urlController.text = saved.baseUrl;
        _keyController.text = saved.apiKey;
        _hasSaved = saved.isConfigured;
        _loading = false;
      });
    } catch (_) {
      // فشل قراءة التخزين المحلي لا يعلّق الواجهة على مؤشر تحميل
      // ولا يكشف تفاصيل؛ يعامل كغير مضبوط ويمكن الإدخال من جديد.
      if (!mounted) return;
      setState(() => _loading = false);
      _setStatus(
        'تعذّرت قراءة الإعدادات المحفوظة على هذا الجهاز؛ أدخلها من جديد.',
        isError: true,
      );
    }
  }

  DevEndpointSettings get _entered => DevEndpointSettings(
    baseUrl: _urlController.text.trim(),
    apiKey: _keyController.text.trim(),
  );

  void _setStatus(
    String template, {
    List<Object?> args = const [],
    bool isError = false,
  }) {
    setState(() {
      _statusTemplate = template;
      _statusArgs = args;
      _statusException = null;
      _statusIsError = isError;
    });
  }

  void _setStatusException(AnalysisClientException error) {
    setState(() {
      _statusException = error;
      _statusTemplate = null;
      _statusArgs = const [];
      _statusIsError = true;
    });
  }

  void _clearStatus() {
    _statusTemplate = null;
    _statusException = null;
    _statusArgs = const [];
  }

  Future<void> _save() async {
    if (!widget.enabled) return;
    final settings = _entered;
    final urlError = DevEndpointSettings.validateBaseUrl(settings.baseUrl);
    final keyError = DevEndpointSettings.validateApiKey(settings.apiKey);
    setState(() {
      _urlError = urlError;
      _keyError = keyError;
    });
    if (urlError != null || keyError != null) {
      _setStatus('راجع الحقول المظللة قبل الحفظ.', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _store.save(settings);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus('تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.', isError: true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hasSaved = true;
    });
    _setStatus(
      'حُفظ العنوان والمفتاح على هذا الجهاز فقط. اختبر الاتصال للتأكد أن النفق حي.',
    );
    widget.onChanged?.call(settings);
  }

  Future<void> _testConnection() async {
    if (!widget.enabled) return;
    final settings = _entered;
    final urlError = DevEndpointSettings.validateBaseUrl(settings.baseUrl);
    setState(() => _urlError = urlError);
    if (urlError != null) {
      _setStatus('صحّح العنوان أولًا ثم اختبر الاتصال.', isError: true);
      return;
    }
    setState(() => _busy = true);
    final DevTunnelClient client;
    try {
      client =
          widget.clientFactory?.call(settings) ?? DevTunnelClient(settings);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus('تعذّر بناء عميل النفق من العنوان المدخل.', isError: true);
      return;
    }
    try {
      final health = await client.health();
      if (!mounted) return;
      _setStatus(
        health.ok
            ? 'النفق حي: النموذج {0} على {1} ({2}). هذا نفق مؤقت يموت بانتهاء جلسة Kaggle. تنبيه: اختبار الصحة لا يتحقق من المفتاح؛ خطأ المفتاح يظهر عند أول تحليل (401).'
                  .trf(context.language, [
                    health.model,
                    health.device,
                    health.dtype,
                  ])
            : 'رد النفق لكنه غير جاهز بعد. انتظر اكتمال تحميل النموذج في جلسة Kaggle ثم أعد الاختبار.',
        isError: !health.ok,
      );
    } on AnalysisClientException catch (e) {
      if (!mounted) return;
      _setStatusException(e);
    } catch (_) {
      if (!mounted) return;
      _setStatus(
        'تعذّر اختبار الاتصال بالنفق؛ تأكد من العنوان وأن جلسة Kaggle ما زالت تعمل.',
        isError: true,
      );
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    if (!widget.enabled) return;
    setState(() => _busy = true);
    try {
      await _store.clear();
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus(
        'تعذّر مسح الإعدادات من هذا الجهاز؛ حاول مجددًا.',
        isError: true,
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hasSaved = false;
      _urlController.clear();
      _keyController.clear();
      _urlError = null;
      _keyError = null;
    });
    _setStatus('مُسح العنوان والمفتاح من هذا الجهاز نهائيًا.');
    widget.onChanged?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: _loading
          ? Center(
              child: Semantics(
                label: 'جارٍ تحميل إعدادات نفق التطوير'.tr(context.language),
                child: CircularProgressIndicator(),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'نفق تطوير Kaggle (مؤقت)'.tr(context.language),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'خيار للمطوّر لاختبار النموذج الحقيقي قبل وجود خادم إنتاجي، وليس جزءًا من الاستخدام العادي للتطبيق المجاني. الصق العنوان والمفتاح من جلسة Kaggle الحالية؛ يُحفظان على هذا الجهاز فقط (بلا تشفير إضافي)، ولا يُرسلان إلا إلى هذا العنوان، ويموتان بانتهاء الجلسة. بعد الحفظ يستخدم زر «حلّل تلاوتي» في التسميع هذا النفق. التحليل لحفص فقط.'
                      .tr(context.language),
                  style: TextStyle(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('devEndpointUrlField'),
                  controller: _urlController,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'عنوان النفق (https)'.tr(context.language),
                    hintText: 'https://…',
                    errorText: _urlError?.tr(context.language),
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {
                    // تحديث فوري لزر المسح، ومسح حالة قديمة لم تعد
                    // تصف الحقول الحالية.
                    _urlError = null;
                    _clearStatus();
                  }),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('devEndpointKeyField'),
                  controller: _keyController,
                  textDirection: TextDirection.ltr,
                  obscureText: !_showKey,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) {
                    if (!_busy) _save();
                  },
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'مفتاح النفق (X-API-Key)'.tr(context.language),
                    errorText: _keyError?.tr(context.language),
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: _showKey
                          ? 'إخفاء المفتاح'.tr(context.language)
                          : 'إظهار المفتاح'.tr(context.language),
                      icon: Icon(
                        _showKey
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: () => setState(() => _showKey = !_showKey),
                    ),
                  ),
                  onChanged: (_) => setState(() {
                    _keyError = null;
                    _clearStatus();
                  }),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('devEndpointSave'),
                      onPressed: _busy ? null : _save,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      icon: const Icon(Icons.save_outlined),
                      label: Text('حفظ على هذا الجهاز'.tr(context.language)),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('devEndpointTest'),
                      onPressed: _busy ? null : _testConnection,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      icon: const Icon(Icons.network_check_outlined),
                      label: Text('اختبار الاتصال'.tr(context.language)),
                    ),
                    if (_hasSaved ||
                        _urlController.text.isNotEmpty ||
                        _keyController.text.isNotEmpty)
                      OutlinedButton.icon(
                        key: const ValueKey('devEndpointClear'),
                        onPressed: _busy ? null : _clear,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                        icon: const Icon(Icons.delete_outline),
                        label: Text(
                          'مسح العنوان والمفتاح'.tr(context.language),
                        ),
                      ),
                  ],
                ),
                if (_busy) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(minHeight: 4),
                ],
                if (_hasStatus) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          _statusIsError
                              ? Icons.error_outline
                              : Icons.check_circle_outline,
                          size: 20,
                          color: _statusIsError
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _statusText(context.language),
                            style: TextStyle(
                              color: _statusIsError
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.onSurfaceVariant,
                              height: 1.6,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
