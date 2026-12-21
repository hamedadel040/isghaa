// SPDX-License-Identifier: AGPL-3.0-or-later
// عميل Dart لعقد باك إند تحليل التلاوة في «إصغاء» كما هو
// (backend/app/main.py + backend/README.md):
//
//   GET  /health            حالة الخادم والنموذج (is_fake_model،
//                           وdevice_auth_enabled)
//   POST /v1/devices/register  هوية جهاز مجهولة -> 201 {device_id,
//                           device_token, expires_at}؛ تُطلب كسولًا
//                           عند أول تحليل فقط، لا عند فتح التطبيق
//                           ولا عند فحص الصحة (device_identity.dart)
//   POST /v1/analyze        multipart: file + surah + ayah_start +
//                           ayah_end + riwaya=hafs [+ duration_seconds]
//                           -> 202 {job_id, priority, over_quota,
//                              queue_position, poll_url, quota, ...}
//   GET  /v1/jobs/{job_id}  queued -> running -> succeeded | failed
//
// حقائق العقد التي يبني عليها العميل:
// - تجاوز الحصة اليومية لا يرفض الطلب أبدًا: يدخل طابورًا بأولوية
//   low مع over_quota=true ورسالة واضحة. الـ429 الحالي حد معدل
//   RATE_LIMITED (مشغول)، ورفض حصة صريح مستقبلي يصنَّف وحده.
// - امتلاء الطابور سعةً = 503 QUEUE_FULL مع Retry-After.
// - الخادم يدعم Idempotency-Key: العميل يرسل مفتاحًا ثابتًا
//   للمحاولة المنطقية نفسها، والخادم يربطه ببصمة المحتوى (الصوت +
//   النطاق) لكل هوية. إعادة رفع التسجيل نفسه — بنفس المفتاح أو
//   بمفتاح جديد — تعيد المهمة الأصلية (`idempotent_replay=true`)
//   بلا تحليل مكرر وبلا خصم حصة ثانٍ، وتصمد عبر إعادة تشغيل
//   الخادم مع مخزن Redis/Postgres الدائم (الذاكرة المحلية تنسى
//   عند إعادة التشغيل). نفس المفتاح بمحتوى مختلف = 409
//   IDEMPOTENCY_KEY_CONFLICT، وتكرار أثناء استلام الأول = 409
//   IDEMPOTENCY_IN_PROGRESS مع Retry-After يُعاد تلقائيًا بنفس
//   المفتاح. لذلك انقطاع/مهلة/رد غير مفهوم أثناء POST لم يعد
//   يمنع إعادة الرفع اليدوية: الاستئناف بنفس التسجيل آمن خادميًا
//   (لا إعادة تلقائية للشبكة حتى لا يُرفع الصوت مرارًا بلا داعٍ)،
//   وحتى لو فُقد المفتاح بإعادة تشغيل التطبيق فبصمة المحتوى
//   وحدها تستعيد المهمة. single-flight العميل للرفع المتزامن
//   المطابق باقٍ كحماية أولى. خادم التجربة المؤقت (نفق Kaggle،
//   dev_endpoint.dart) يشغّل الباك إند نفسه بهذا العقد حرفيًا،
//   فلا مسار تحليل ثانٍ ولا عقد موازٍ.
// - أخطاء موحدة: {detail:{code,message_ar,message_en}}.
// - نتيجة النموذج الوهمي موسومة is_fake=true في البيانات نفسها؛
//   [AnalysisReport.isExperimental] يعكسها ولا تُعرض كتصحيح حقيقي.
// - عقد v3 يضيف result.summary (عدّادات أخطاء مؤكدة/غير مؤكدة
//   الإسناد + تغطية تلاوة إرشادية) وحقول alignment_confidence/
//   alignment_uncertain لكل خطأ؛ غيابها = ثقة/اكتمال غير معروفين
//   ويُعاملان كغير مؤكدين في أي قرار (انظر hifz_ai_signal.dart).
// - التصحيح لحفص فقط: riwaya غير hafs تُرفض محليًا قبل أي رفع
//   وقبل أي تسجيل جهاز.
// - هوية الجهاز: التوكن يُرفق Authorization: Bearer بطلبات
//   التحليل والمهام، ويُحفظ في مخزن المنصة الآمن، ولا يُطبع أبدًا.
//   انتهاؤه/رفضه/إلغاؤه (401 DEVICE_TOKEN_EXPIRED/INVALID/REVOKED) يعيد التسجيل
//   مرة واحدة ثم يعيد الطلب مرة واحدة؛ الرفض الخادمي يحدث قبل
//   إنشاء أي مهمة فلا ازدواج في التحليل. بلا مخزن هوية (اختبارات/
//   مسار التوكن المشترك القديم) يبقى السلوك السابق كما هو.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'device_identity.dart';
import 'trial_gate.dart';
import 'i18n.dart';
import 'wav_audio.dart';

/// عنوان الباك إند: يُضبط وقت البناء بـ
/// `--dart-define=ISGHAA_API_BASE_URL=https://...` للإنتاج.
/// الافتراضي المحلي لمحاكي أندرويد (10.0.2.2 = جهاز التطوير) موجود
/// في debug فقط؛ في profile/release بلا dart-define العنوان فارغ
/// ويفشل العميل مغلقًا ([AnalysisClient] يرفض قبل أي طلب) بدل أن
/// يرسل صوت المستخدم لعنوان تطوير أو بنص صريح.
const String kDefaultAnalysisBaseUrl = String.fromEnvironment(
  'ISGHAA_API_BASE_URL',
  defaultValue: kDebugMode ? 'http://10.0.2.2:8000' : '',
);

/// تحليل ترويسة `Retry-After` (ثوانٍ أو تاريخ HTTP) بسقف سنة.
///
/// ثوانٍ ضخمة من خادم/وسيط مشوّه كانت تفيض [Duration] عند
/// تحويلها ميكروثانية فتصبح سالبة: إرشاد «بعد قليل» وإعادة
/// تلقائية فورية بدل انتظار طويل لا يُعاد ضمن سقف السياسة.
/// السقف هنا يحفظ المعنى (انتظار أطول من أي إعادة تلقائية)
/// بلا فيض، ويشترك فيه عميل الإنتاج وخادم التجربة.
Duration? parseRetryAfterHeader(String? value, {required DateTime now}) {
  const cap = Duration(days: 366);
  final raw = value?.trim() ?? '';
  if (raw.isEmpty) return null;
  final seconds = int.tryParse(raw);
  if (seconds != null) {
    if (seconds <= 0) return Duration.zero;
    return seconds >= cap.inSeconds ? cap : Duration(seconds: seconds);
  }
  try {
    final wait = HttpDate.parse(raw).difference(now.toUtc());
    if (wait <= Duration.zero) return Duration.zero;
    return wait > cap ? cap : wait;
  } on FormatException {
    return null;
  }
}

/// سقف رفع العميل (يطابق حد الباك إند الافتراضي) وسقف قراءة الرد.
const int kMaxAnalysisUploadBytes = 10 * 1024 * 1024;
const int kMaxAnalysisResponseBytes = 5 * 1024 * 1024;

/// اسم ملف آمن لترويسة multipart: اسم فقط بلا فواصل مسار (لا
/// يتسرب مسار الجهاز)، وبلا اقتباس/محارف تحكم تُحقن في الترويسة.
///
/// اسم لا يبقى منه بعد التنقية إلا محارف بديلة/نائبة (`__` من
/// محارف تحكم، أو `...`) لا هوية له: يرجع `recitation.wav`
/// بدل اسم فارغ المعنى قد يرفضه الخادم أو يخفي نوع الملف.
/// الطول مقصوص عند ١٢٨ محرفًا مع حفظ امتداد قصير، فلا تنتفخ
/// الترويسة باسم مزروع طويل.
String safeMultipartFilename(String filename) {
  var safe = filename
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'["\x00-\x1F\x7F]'), '_')
      .trim();
  if (safe.replaceAll(RegExp(r'[_\.\-\s]'), '').isEmpty) {
    return 'recitation.wav';
  }
  final runes = safe.runes.toList();
  if (runes.length > 128) {
    final dot = safe.lastIndexOf('.');
    final ext = dot > 0 ? safe.substring(dot) : '';
    final keepExt = ext.runes.length <= 10 ? ext : '';
    final head = String.fromCharCodes(runes.take(128 - keepExt.runes.length))
        .trimRight();
    safe = '$head$keepExt';
    if (safe.replaceAll(RegExp(r'[_\.\-\s]'), '').isEmpty) {
      return 'recitation.wav';
    }
  }
  return safe;
}

// --- نماذج البيانات ---

enum AnalysisJobStatus {
  queued,
  running,
  succeeded,
  failed,
  unknown;

  static AnalysisJobStatus parse(Object? value) => switch (value) {
    'queued' => AnalysisJobStatus.queued,
    'running' => AnalysisJobStatus.running,
    'succeeded' => AnalysisJobStatus.succeeded,
    'failed' => AnalysisJobStatus.failed,
    _ => AnalysisJobStatus.unknown,
  };

  bool get isTerminal =>
      this == AnalysisJobStatus.succeeded || this == AnalysisJobStatus.failed;

  /// ما زالت في الطابور أو قيد التحليل.
  bool get isPending =>
      this == AnalysisJobStatus.queued || this == AnalysisJobStatus.running;

  String get labelAr => switch (this) {
    AnalysisJobStatus.queued => 'في طابور التحليل',
    AnalysisJobStatus.running => 'جارٍ تحليل تلاوتك',
    AnalysisJobStatus.succeeded => 'اكتمل التحليل',
    AnalysisJobStatus.failed => 'فشل التحليل',
    AnalysisJobStatus.unknown => 'حالة غير معروفة',
  };

  String labelFor(AppLanguage language) => labelAr.tr(language);
}

enum AnalysisPriority {
  normal,
  low,
  unknown;

  static AnalysisPriority parse(Object? value) => switch (value) {
    'normal' => AnalysisPriority.normal,
    'low' => AnalysisPriority.low,
    _ => AnalysisPriority.unknown,
  };
}

/// لقطة الحصة اليومية كما يعيدها الباك إند.
class QuotaSnapshot {
  const QuotaSnapshot({
    required this.dailyLimitMinutes,
    required this.usedMinutes,
    required this.remainingMinutes,
    required this.overQuota,
  });

  factory QuotaSnapshot.fromJson(Map<String, dynamic> json) => QuotaSnapshot(
    dailyLimitMinutes: _asDouble(json['daily_limit_minutes']),
    usedMinutes: _asDouble(json['used_minutes']),
    remainingMinutes: _asDouble(json['remaining_minutes']),
    overQuota: json['over_quota'] == true,
  );

  final double dailyLimitMinutes;
  final double usedMinutes;
  final double remainingMinutes;

  /// تجاوز الحصة: الطلب مقبول لكن بأولوية أقل، لا مرفوض.
  final bool overQuota;
}

/// رد قبول طلب التحليل (202).
class AnalysisSubmission {
  const AnalysisSubmission({
    required this.jobId,
    required this.status,
    required this.priority,
    required this.overQuota,
    required this.queuePosition,
    required this.pollUrl,
    required this.quota,
    required this.messageAr,
    required this.messageEn,
    this.idempotentReplay = false,
  });

  factory AnalysisSubmission.fromJson(Map<String, dynamic> json) =>
      AnalysisSubmission(
        jobId: _asString(json['job_id']),
        status: AnalysisJobStatus.parse(json['status']),
        priority: AnalysisPriority.parse(json['priority']),
        overQuota: json['over_quota'] == true,
        queuePosition: _asInt(json['queue_position']),
        // غيابه = باك إند قديم؛ الافتراضي false آمن.
        idempotentReplay: json['idempotent_replay'] == true,
        pollUrl: _asString(json['poll_url']),
        quota: json['quota'] is Map<String, dynamic>
            ? QuotaSnapshot.fromJson(json['quota'] as Map<String, dynamic>)
            : null,
        messageAr: _asString(json['message_ar']),
        messageEn: _asString(json['message_en']),
      );

  final String jobId;
  final AnalysisJobStatus status;
  final AnalysisPriority priority;
  final bool overQuota;
  final int queuePosition;
  final String pollUrl;
  final QuotaSnapshot? quota;
  final String messageAr;
  final String messageEn;

  /// الخادم أعاد مهمة سابقة لنفس التسجيل (idempotency) بدل إنشاء
  /// تحليل جديد: لا خصم حصة إضافي، والمتابعة برقم المهمة نفسه.
  final bool idempotentReplay;

  /// دخل الطابور المتدرج منخفض الأولوية لتجاوز الحصة.
  bool get enteredGradualQueue => overQuota || priority == AnalysisPriority.low;
}

/// خطأ تلاوة واحد في تقرير النموذج.
///
/// العقد الموسع (v2) يضيف `position` اختياريًا:
/// `{surah, ayah, word_index, word_index_in_range}`. غيابه (باك إند
/// قديم) أو فساده لا يكسر شيئًا: نرجع للحقول المسطحة القديمة
/// (`ayah`/`word_index`) كما هي.
class RecitationErrorReport {
  const RecitationErrorReport({
    required this.ayah,
    required this.type,
    required this.severity,
    required this.messageAr,
    required this.messageEn,
    this.messageId = '',
    required this.wordIndex,
    required this.isFake,
    this.surah,
    this.wordIndexInRange,
    this.alignmentConfidence,
    this.alignmentUncertain,
    this.tajweedCodes = const [],
  });

  factory RecitationErrorReport.fromJson(Map<String, dynamic> json) {
    var position = _parsePosition(json['position']);
    // دفاع عميل إضافي فوق تحقق الباك إند: موضع يناقض الحقول
    // المسطحة (آية أو كلمة مختلفة) يُسقَط كله ونرجع للقديم، فلا
    // تُبرز كلمة خاطئة بناءً على عقد متناقض داخليًا.
    if (position != null &&
        ((json['ayah'] is num &&
                position.ayah != (json['ayah'] as num).toInt()) ||
            (json['word_index'] is num &&
                position.wordIndex != null &&
                position.wordIndex != (json['word_index'] as num).toInt()))) {
      position = null;
    }
    return RecitationErrorReport(
      // موضع صالح يتقدم على الحقول المسطحة؛ غير ذلك القديم كما هو.
      ayah: position?.ayah ?? _asInt(json['ayah']),
      type: _asString(json['type']),
      severity: _asString(json['severity']),
      messageAr: _asString(json['message_ar']),
      messageEn: _asString(json['message_en']),
      messageId: _asString(json['message_id']),
      wordIndex: position != null
          ? position.wordIndex
          : json['word_index'] == null
          ? null
          : _asInt(json['word_index']),
      isFake: json['is_fake'] == true,
      surah: position?.surah,
      wordIndexInRange: position?.wordIndexInRange,
      alignmentConfidence: _parseConfidence(json['alignment_confidence']),
      // غياب الحقل (باك إند قديم) = ثقة غير معروفة (null)، لا يقين؛
      // من يبني قرارًا على الثقة يعامل المجهول كغير مؤكد.
      alignmentUncertain: json['alignment_uncertain'] is bool
          ? json['alignment_uncertain'] as bool
          : null,
      tajweedCodes: _parseTajweedCodes(json['tajweed_codes']),
    );
  }

  final int ayah;
  final String type;

  /// low | medium | high (يحددها النموذج).
  final String severity;
  final String messageAr;
  final String messageEn;

  /// Indonesian model explanation when the server sends one.
  final String messageId;

  /// فهرس الكلمة (0-based) داخل الآية، أو null إن لم يُحدَّد.
  final int? wordIndex;

  /// من النموذج الوهمي التجريبي، لا تصحيح حقيقي.
  final bool isFake;

  /// سورة الموضع من العقد الموسع، أو null من باك إند قديم.
  final int? surah;

  /// فهرس الكلمة (0-based) عبر كلمات النطاق المطلوب كله، أو null
  /// إن لم يعرفه النموذج — لا يُستنتج محليًا من نص المصحف.
  final int? wordIndexInRange;

  /// ثقة إسناد الكلمة الإرشادية (٠–١) من الباك إند، أو null إن لم
  /// تُحسب/لم يرسلها باك إند قديم. ليست دقة مقيسة.
  final double? alignmentConfidence;

  /// هل تعذّر إسناد الملحوظة لكلمة واحدة بالضبط؟ null = الباك إند
  /// لم يقل (قديم)، ويُعامل كغير مؤكد في أي قرار، لا كيقين.
  final bool? alignmentUncertain;

  /// أكواد أحكام التجويد (مفاتيح دروس التطبيق مثل `nun_ikhfa`)
  /// التي طابقها الباك إند من أسماء قواعد المكتبة بلا التباس.
  /// [type] وحده فئة المكتبة العامة (`tajweed`/`normal`/`tashkeel`)
  /// فلا يربط درسًا؛ غياب الحقل (باك إند أقدم) قائمة فارغة.
  final List<String> tajweedCodes;

  /// كود الحكم الفعّال للعرض/الدرس/الإحصاء: أول كود تجويد معروف
  /// الشكل إن كانت الفئة عامة، وإلا [type] كما هو (نموذج يرسل
  /// كود الدرس مباشرة في `type` يبقى كما كان).
  String get effectiveCode =>
      tajweedCodes.isNotEmpty &&
          (type == 'tajweed' ||
              type == 'normal' ||
              type == 'tashkeel' ||
              type.isEmpty)
      ? tajweedCodes.first
      : type;

  /// مؤكدة الإسناد بما يكفي لأي قرار: الباك إند قال صراحة إنها
  /// ليست غير مؤكدة. المجهول ليس مؤكدًا.
  bool get isCertain => alignmentUncertain == false;

  bool get isExperimental => isFake;

  /// هل حدّد الباك إند كلمة بعينها لهذه الملحوظة؟
  bool get hasWordPosition => wordIndex != null;
}

class _WordPosition {
  const _WordPosition({
    required this.surah,
    required this.ayah,
    required this.wordIndex,
    required this.wordIndexInRange,
  });

  final int surah;
  final int ayah;
  final int? wordIndex;
  final int? wordIndexInRange;
}

/// تحقق صارم من موضع العقد الموسع: أي قيمة شاذة (سورة خارج ١–١١٤،
/// آية/فهرس سالب، نوع غير رقمي) تُسقط الموضع كله ونرجع للقديم،
/// فلا تُبرز كلمة خاطئة بناءً على بيانات فاسدة.
_WordPosition? _parsePosition(Object? raw) {
  if (raw is! Map) return null;
  int? validInt(Object? value, {required int min, int? max}) {
    if (value is! num || value != value.roundToDouble()) return null;
    final parsed = value.toInt();
    if (parsed < min || (max != null && parsed > max)) return null;
    return parsed;
  }

  final surah = validInt(raw['surah'], min: 1, max: 114);
  final ayah = validInt(raw['ayah'], min: 1, max: 286);
  if (surah == null || ayah == null) return null;
  final wordIndex = raw['word_index'] == null
      ? null
      : validInt(raw['word_index'], min: 0);
  if (raw['word_index'] != null && wordIndex == null) return null;
  final inRange = raw['word_index_in_range'] == null
      ? null
      : validInt(raw['word_index_in_range'], min: 0);
  if (raw['word_index_in_range'] != null && inRange == null) return null;
  return _WordPosition(
    surah: surah,
    ayah: ayah,
    wordIndex: wordIndex,
    wordIndexInRange: inRange,
  );
}

/// ثقة إرشادية صالحة (عدد منتهٍ بين ٠ و١) أو null؛ أي قيمة شاذة
/// تُسقط الثقة كلها فتُعامل النتيجة كغير مؤكدة، لا كيقين.
double? _parseConfidence(Object? raw) =>
    raw is num && raw.isFinite && raw >= 0 && raw <= 1 ? raw.toDouble() : null;

final _tajweedCodePattern = RegExp(r'^[a-z][a-z0-9_]{0,63}$');

/// أكواد تجويد من العقد: قائمة محدودة بأكواد الشكل فقط، بلا تكرار؛
/// أي عنصر شاذ يُسقط وحده ولا يكسر التقرير ولا يُعرض نصًا.
List<String> _parseTajweedCodes(Object? raw) {
  if (raw is! List) return const [];
  final codes = <String>[];
  for (final item in raw) {
    if (item is String &&
        _tajweedCodePattern.hasMatch(item) &&
        !codes.contains(item)) {
      codes.add(item);
      if (codes.length >= 8) break;
    }
  }
  return List.unmodifiable(codes);
}

/// ملخص النتيجة (عقد v3): عدّادات ثقة موسومة وتغطية التلاوة،
/// محسوبة خادميًا من النتيجة نفسها لا درجة مخترعة من النموذج.
/// غيابه (باك إند أقدم) يعني أن اكتمال التلاوة غير معروف، فلا
/// تؤثر النتيجة في أي قرار كخطة الحفظ المتكيفة.
class AnalysisSummary {
  const AnalysisSummary({
    required this.rangeAyahCount,
    required this.totalErrors,
    required this.certainErrors,
    required this.uncertainErrors,
    required this.highSeverityCertainErrors,
    required this.referenceWordCount,
    required this.coverageRatio,
  });

  /// تحقق صارم: أي عدّاد شاذ أو متناقض (مؤكد+غير مؤكد ≠ الكل)
  /// يُسقط الملخص كله، فلا يُبنى قرار على أرقام متناقضة.
  static AnalysisSummary? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    int? count(String key) {
      final value = raw[key];
      return value is num &&
              value.isFinite &&
              value == value.roundToDouble() &&
              value >= 0
          ? value.toInt()
          : null;
    }

    final rangeAyahs = count('range_ayah_count');
    final total = count('total_errors');
    final certain = count('certain_errors');
    final uncertain = count('uncertain_errors');
    final highCertain = count('high_severity_certain_errors');
    if (rangeAyahs == null ||
        rangeAyahs < 1 ||
        total == null ||
        certain == null ||
        uncertain == null ||
        highCertain == null ||
        certain + uncertain != total ||
        highCertain > certain) {
      return null;
    }
    final words = raw['reference_word_count'] == null
        ? null
        : count('reference_word_count');
    if (raw['reference_word_count'] != null && (words == null || words < 1)) {
      return null;
    }
    final coverage = raw['coverage_ratio'] == null
        ? null
        : _parseConfidence(raw['coverage_ratio']);
    if (raw['coverage_ratio'] != null && coverage == null) return null;
    return AnalysisSummary(
      rangeAyahCount: rangeAyahs,
      totalErrors: total,
      certainErrors: certain,
      uncertainErrors: uncertain,
      highSeverityCertainErrors: highCertain,
      referenceWordCount: words,
      coverageRatio: coverage,
    );
  }

  final int rangeAyahCount;
  final int totalErrors;

  /// أخطاء مؤكدة الإسناد (غير موسومة uncertain).
  final int certainErrors;

  /// أخطاء تعذّر إسنادها لكلمة واحدة بالضبط.
  final int uncertainErrors;
  final int highSeverityCertainErrors;

  /// كلمات النطاق المرجعية، أو null إن لم يعرفها الباك إند.
  final int? referenceWordCount;

  /// نسبة الفونيمات المسموعة إلى المرجعية (٠–١): إشارة اكتمال
  /// إرشادية، لا دقة. null = اكتمال غير معروف = غير مؤكد.
  final double? coverageRatio;
}

/// تقرير أخطاء النموذج عند نجاح المهمة.
class AnalysisReport {
  const AnalysisReport({
    required this.modelName,
    required this.isFake,
    required this.errors,
    required this.warnings,
    this.contractVersion = 1,
    this.summary,
  });

  factory AnalysisReport.fromJson(Map<String, dynamic> json) => AnalysisReport(
    modelName: _asString(json['model_name']),
    isFake: json['is_fake'] == true,
    // غيابه = باك إند v1؛ الحقول القديمة تكفي دائمًا.
    contractVersion: json['contract_version'] is num
        ? (json['contract_version'] as num).toInt()
        : 1,
    // قائمة مشوّهة النوع (خريطة/نص من خادم شاذ) لا تنهار بالتقرير:
    // تُعامل كغيابها، فالنتيجة تُعرض بلا ملحوظات مخترعة.
    errors: [
      for (final e
          in json['errors'] is List ? json['errors'] as List : const [])
        if (e is Map<String, dynamic>) RecitationErrorReport.fromJson(e),
    ],
    warnings: [
      for (final w
          in json['warnings'] is List ? json['warnings'] as List : const [])
        if (w is String) w,
    ],
    // غيابه/فساده = باك إند أقدم أو متناقض؛ النتيجة تُعرض كما هي
    // لكنها لا تؤثر في خطة الحفظ (اكتمال غير معروف).
    summary: AnalysisSummary.fromJson(json['summary']),
  );

  final String modelName;

  /// موسوم في بيانات الباك إند نفسها: نتيجة نموذج وهمي للاختبار.
  final bool isFake;
  final List<RecitationErrorReport> errors;
  final List<String> warnings;

  /// نسخة عقد النتيجة (2 = مواضع كلمات، 3 = ملخص ثقة/تغطية)،
  /// 1 للباك إند القديم.
  final int contractVersion;

  /// ملخص الثقة والتغطية (v3)، أو null من باك إند أقدم/متناقض.
  final AnalysisSummary? summary;

  /// الواجهة ملزمة بإظهار وسم تجريبي واضح متى كان هذا true.
  bool get isExperimental => isFake;

  /// نص الوسم الجاهز للعرض، أو null لنتيجة نموذج حقيقي.
  String? get experimentalLabelAr => isFake
      ? 'نتيجة تجريبية من نموذج وهمي للاختبار — ليست تصحيحًا حقيقيًا لتلاوتك.'
      : null;

  String? experimentalLabelFor(AppLanguage language) =>
      experimentalLabelAr?.tr(language);
}

/// صدى طلب التحليل كما يعيده الباك إند مع المهمة.
class AnalysisRequestEcho {
  const AnalysisRequestEcho({
    required this.surah,
    required this.ayahStart,
    required this.ayahEnd,
    required this.riwaya,
    required this.durationSeconds,
  });

  factory AnalysisRequestEcho.fromJson(Map<String, dynamic> json) =>
      AnalysisRequestEcho(
        surah: _asInt(json['surah']),
        ayahStart: _asInt(json['ayah_start']),
        ayahEnd: _asInt(json['ayah_end']),
        riwaya: _asString(json['riwaya']),
        durationSeconds: _asDouble(json['duration_seconds']),
      );

  final int surah;
  final int ayahStart;
  final int ayahEnd;
  final String riwaya;
  final double durationSeconds;
}

/// مهمة تحليل بحالتها الحالية ونتيجتها إن اكتملت.
class AnalysisJob {
  const AnalysisJob({
    required this.jobId,
    required this.status,
    required this.priority,
    required this.overQuota,
    required this.request,
    required this.report,
    required this.error,
    required this.audioDeleted,
    required this.createdAt,
    required this.startedAt,
    required this.finishedAt,
  });

  factory AnalysisJob.fromJson(Map<String, dynamic> json) => AnalysisJob(
    jobId: _asString(json['job_id']),
    status: AnalysisJobStatus.parse(json['status']),
    priority: AnalysisPriority.parse(json['priority']),
    overQuota: json['over_quota'] == true,
    request: json['request'] is Map<String, dynamic>
        ? AnalysisRequestEcho.fromJson(json['request'] as Map<String, dynamic>)
        : null,
    report: json['result'] is Map<String, dynamic>
        ? AnalysisReport.fromJson(json['result'] as Map<String, dynamic>)
        : null,
    error: _asStringOrNull(json['error']),
    audioDeleted: json['audio_deleted'] == true,
    createdAt: _asDateTime(json['created_at']),
    startedAt: _asDateTime(json['started_at']),
    finishedAt: _asDateTime(json['finished_at']),
  );

  final String jobId;
  final AnalysisJobStatus status;
  final AnalysisPriority priority;
  final bool overQuota;
  final AnalysisRequestEcho? request;

  /// تقرير الأخطاء عند النجاح، وإلا null.
  final AnalysisReport? report;

  /// رسالة خطأ الخادم عند الفشل، وإلا null.
  final String? error;

  /// تأكيد الباك إند حذف الصوت المرفوع بعد التحليل.
  final bool audioDeleted;
  final DateTime? createdAt;
  final DateTime? startedAt;
  final DateTime? finishedAt;

  bool get isTerminal => status.isTerminal;
  bool get isPending => status.isPending;
  bool get isExperimental => report?.isExperimental ?? false;
}

/// حالة الباك إند من GET /health.
class BackendHealth {
  const BackendHealth({
    required this.status,
    required this.version,
    required this.modelBackend,
    required this.modelName,
    required this.isFakeModel,
    required this.maxConcurrency,
    required this.queueDepth,
    required this.runningJobs,
    required this.dailyQuotaMinutes,
    required this.deviceAuthEnabled,
    this.idempotencySupported = false,
    this.modelReady,
    this.warmupState = '',
  });

  factory BackendHealth.fromJson(Map<String, dynamic> json) => BackendHealth(
    status: _asString(json['status']),
    version: _asString(json['version']),
    modelBackend: _asString(json['model_backend']),
    modelName: _asString(json['model_name']),
    isFakeModel: json['is_fake_model'] == true,
    maxConcurrency: _asInt(json['max_concurrency']),
    queueDepth: _asInt(json['queue_depth']),
    runningJobs: _asInt(json['running_jobs']),
    dailyQuotaMinutes: _asDouble(json['daily_quota_minutes']),
    deviceAuthEnabled: json['device_auth_enabled'] == true,
    idempotencySupported: json['idempotency_supported'] == true,
    modelReady: json['model_ready'] is bool
        ? json['model_ready'] as bool
        : null,
    warmupState: _asString(json['warmup_state']),
  );

  final String status;
  final String version;
  final String modelBackend;
  final String modelName;

  /// النموذج العامل وهمي تجريبي، لا Quran Muaalem الحقيقي بعد.
  final bool isFakeModel;
  final int maxConcurrency;
  final int queueDepth;
  final int runningJobs;
  final double dailyQuotaMinutes;

  /// تسجيل هوية الجهاز مفعّل خادميًا (سر التوكن مضبوط). غيابه في
  /// رد قديم = false، ولا يعني وحده أن التسجيل سينجح.
  final bool deviceAuthEnabled;

  /// الخادم يحترم Idempotency-Key: إعادة رفع التسجيل نفسه تعيد
  /// المهمة الأصلية بلا خصم حصة ثانٍ. غيابه = باك إند قديم.
  final bool idempotencySupported;

  /// الموديل جاهز للتحليل فعلًا (اكتمل warmup)، أو null إن لم
  /// يعلنه الخادم (باك إند قديم): غيابه لا يعني الجاهزية ولا عدمها.
  /// خادم التجربة يرد على /health أثناء تحميل الأوزان، فهذا ما
  /// يفرّق «حي» عن «جاهز» في اختبار الاتصال.
  final bool? modelReady;

  /// pending | ready | failed | disabled كما يعلنها الخادم، أو فارغ.
  final String warmupState;

  bool get isExperimental => isFakeModel;
}

/// نص من رد الخادم أو فارغ: حقل مشوّه النوع (رقم/قائمة من خادم
/// شاذ أو وسيط) لا ينهار بتحويل قسري؛ غياب النص يفعّل مسارات
/// «رد غير مفهوم» القائمة (رقم مهمة فارغ مثلًا) بدل استثناء خام
/// لا تعرف الواجهة عرضه ولا إعادة المحاولة بعده.
String _asString(Object? v) => v is String ? v : '';
String? _asStringOrNull(Object? v) => v is String ? v : null;
double _asDouble(Object? v) => v is num ? v.toDouble() : 0;
int _asInt(Object? v) => v is num ? v.toInt() : 0;
DateTime? _asDateTime(Object? v) => v is String ? DateTime.tryParse(v) : null;

// --- الأخطاء والتصنيف وإعادة المحاولة ---

/// صنف خطأ التحليل كما يفهمه المستخدم والمنطق معًا.
///
/// الأصناف السبعة المطلوبة للعرض وإعادة المحاولة هي [noNetwork] و
/// [timeout] و[serverBusy] و[quotaRejected] و[invalidFile] و
/// [serverError] و[unreadableResponse]؛ [unauthorized] و
/// [notConfigured] و[invalidRequest] فروع لا يصح خلطها بها لأن
/// علاجها مختلف (مفتاح/إعداد/اختيار نطاق، لا انتظار ولا إعادة رفع).
enum AnalysisErrorKind {
  noNetwork,
  timeout,
  serverBusy,
  quotaRejected,
  invalidFile,
  invalidRequest,
  serverError,
  unreadableResponse,
  unauthorized,
  notConfigured,
}

/// سياسة إعادة تلقائية محدودة: عدد محاولات كلي وتراجع أسي بسقف.
///
/// [maxDelay] سقف الانتظار الواحد أيضًا: `Retry-After` أطول منه لا
/// يُنتظر تلقائيًا (حصة يومية بعد ساعة مثلًا) بل يظهر للمستخدم
/// بموعد/إرشاد واضح. لا jitter عشوائي هنا حتى تكون الاختبارات
/// والسلوك حتميين؛ الخادم يفرض Retry-After عند الازدحام الحقيقي.
class AnalysisRetryPolicy {
  const AnalysisRetryPolicy({
    this.maxAttempts = 3,
    this.baseDelay = const Duration(milliseconds: 700),
    this.maxDelay = const Duration(seconds: 30),
  });

  /// المحاولات الكلية شاملة الأولى (3 = أولى + إعادتان كحد أقصى).
  final int maxAttempts;
  final Duration baseDelay;
  final Duration maxDelay;

  /// انتظار ما قبل المحاولة التالية، أو null إن لا إعادة تلقائية
  /// ضمن السقف. [failedAttempt] يبدأ من 1.
  Duration? delayAfter({required int failedAttempt, Duration? retryAfter}) {
    if (failedAttempt < 1 || failedAttempt >= maxAttempts) return null;
    if (maxDelay < Duration.zero) return null;
    if (retryAfter != null) {
      if (retryAfter > maxDelay) return null;
      return retryAfter < Duration.zero ? Duration.zero : retryAfter;
    }
    var delay =
        (baseDelay < Duration.zero ? Duration.zero : baseDelay) *
        (1 << (failedAttempt - 1).clamp(0, 10));
    if (delay > maxDelay) delay = maxDelay;
    return delay;
  }
}

/// إشعار إعادة تلقائية قادمة، لتعرض الواجهة سبب الانتظار بدل
/// مؤشر تحميل صامت.
class AnalysisRetryNotice {
  const AnalysisRetryNotice({
    required this.error,
    required this.nextAttempt,
    required this.maxAttempts,
    required this.delay,
  });

  final AnalysisClientException error;

  /// رقم المحاولة القادمة (2 لأول إعادة).
  final int nextAttempt;
  final int maxAttempts;
  final Duration delay;

  String messageFor(AppLanguage language) {
    final seconds = (delay.inMilliseconds / 1000).ceil();
    final waitAr = seconds <= 1 ? 'بعد لحظة' : 'بعد $seconds ثانية';
    final waitEn = seconds <= 1 ? 'in a moment' : 'in $seconds seconds';
    final waitId = seconds <= 1 ? 'sebentar lagi' : 'dalam $seconds detik';
    return switch (language) {
      AppLanguage.ar =>
        '${error.messageAr} سنعيد المحاولة تلقائيًا $waitAr '
            '(المحاولة $nextAttempt من $maxAttempts) دون رفع مكرر.',
      AppLanguage.en =>
        '${error.messageEn} We will retry automatically $waitEn '
            '(attempt $nextAttempt of $maxAttempts) without a '
            'duplicate upload.',
      AppLanguage.id =>
        '${error.messageFor(language)} Kami akan mencoba lagi secara '
            'otomatis $waitId (percobaan $nextAttempt dari $maxAttempts) '
            'tanpa unggahan ganda.',
    };
  }
}

typedef AnalysisRetryCallback = void Function(AnalysisRetryNotice notice);

String _waitHintAr(Duration? retryAfter) {
  if (retryAfter == null || retryAfter <= Duration.zero) return 'بعد قليل';
  final seconds = retryAfter.inSeconds;
  if (seconds < 60) return 'بعد نحو $seconds ثانية';
  final minutes = (seconds / 60).ceil();
  if (minutes < 60) return 'بعد نحو $minutes دقيقة';
  final hours = (minutes / 60).ceil();
  return 'بعد نحو $hours ساعة';
}

String _waitHintEn(Duration? retryAfter) {
  if (retryAfter == null || retryAfter <= Duration.zero) return 'shortly';
  final seconds = retryAfter.inSeconds;
  if (seconds < 60) return 'in about $seconds seconds';
  final minutes = (seconds / 60).ceil();
  if (minutes < 60) return 'in about $minutes minutes';
  final hours = (minutes / 60).ceil();
  return 'in about $hours hours';
}

/// إرشاد موحد يلحق برسالة الخطأ: هل التسجيل محفوظ؟ وهل يعيد
/// المستخدم المحاولة؟ مشترك بين الباك إند وخادم التجربة.
String analysisErrorGuidanceAr({
  required AnalysisErrorKind kind,
  Duration? retryAfter,
  bool mayHaveReachedServer = false,
  bool canRetryManually = false,
  bool recordingContext = true,
  bool idempotentResume = false,
}) {
  if (!recordingContext) {
    return canRetryManually
        ? 'يمكنك إعادة المحاولة بعد قليل.'
        : 'لا تعيد المحاولة قبل إصلاح السبب.';
  }
  if (mayHaveReachedServer && idempotentResume) {
    // الباك إند الإنتاجي يدعم Idempotency-Key + بصمة المحتوى:
    // الاستئناف بنفس التسجيل يعيد المهمة الأصلية إن كانت وصلت.
    return 'تسجيلك محفوظ على جهازك. قد تكون المحاولة السابقة وصلت '
        'الخادم، وإعادة رفع التسجيل نفسه آمنة: سيعيد الخادم طلبك '
        'السابق نفسه دون تحليل مكرر أو خصم حصة جديدة.';
  }
  if (mayHaveReachedServer && !canRetryManually) {
    return 'تسجيلك محفوظ على جهازك. قد تكون المحاولة السابقة وصلت '
        'الخادم، فلا ترفع التسجيل نفسه الآن حتى لا يتكرر التحليل؛ '
        'انتظر قليلًا أو سجّل من جديد.';
  }
  return switch (kind) {
    AnalysisErrorKind.noNetwork =>
      'تسجيلك محفوظ على جهازك ولم يبدأ تحليل جديد. تحقق من الاتصال '
          'ثم أعد المحاولة.',
    AnalysisErrorKind.timeout =>
      'تسجيلك محفوظ على جهازك. أعد المحاولة بعد قليل؛ وإن ظهرت '
          'نتيجة لاحقًا فلا ترفع التسجيل نفسه مرة أخرى.',
    AnalysisErrorKind.serverBusy =>
      'تسجيلك محفوظ على جهازك ولم يدخل التحليل بعد. أعد المحاولة '
          '${_waitHintAr(retryAfter)}.',
    AnalysisErrorKind.quotaRejected =>
      'تسجيلك محفوظ على جهازك ولم يُحلَّل. أعد المحاولة '
          '${_waitHintAr(retryAfter)} أو بعد تجدد الحصة.',
    AnalysisErrorKind.invalidFile =>
      'الملف محفوظ على جهازك لكن إعادة رفعه كما هو لن تنجح؛ سجّل '
          'من جديد أو قسّم التلاوة لمقاطع أقصر.',
    AnalysisErrorKind.invalidRequest =>
      'تسجيلك محفوظ على جهازك ولم يُرفع. صحّح الاختيار أولًا؛ '
          'إعادة المحاولة كما هي لن تنجح.',
    AnalysisErrorKind.serverError =>
      'تسجيلك محفوظ على جهازك. هذا خطأ من جهة الخادم؛ أعد '
          'المحاولة بعد قليل، وإن تكرر فانتظر إصلاح الخدمة.',
    AnalysisErrorKind.unreadableResponse =>
      'تسجيلك محفوظ على جهازك، لكن رد الخادم غير مفهوم فلا نعرف '
          'حالة الطلب. لا ترفع التسجيل نفسه الآن حتى لا يتكرر.',
    AnalysisErrorKind.unauthorized =>
      'تسجيلك محفوظ على جهازك ولم يُحلَّل. صحّح بيانات الدخول أو '
          'المفتاح أولًا ثم أعد المحاولة.',
    AnalysisErrorKind.notConfigured =>
      'تسجيلك محفوظ على جهازك ولم يُرفع لأي مكان. لا إعادة '
          'محاولة حتى تُضبط خدمة التحليل.',
  };
}

/// English counterpart of [analysisErrorGuidanceAr].
String analysisErrorGuidanceEn({
  required AnalysisErrorKind kind,
  Duration? retryAfter,
  bool mayHaveReachedServer = false,
  bool canRetryManually = false,
  bool recordingContext = true,
  bool idempotentResume = false,
}) {
  if (!recordingContext) {
    return canRetryManually
        ? 'You can try again shortly.'
        : 'Do not retry until the cause is fixed.';
  }
  if (mayHaveReachedServer && idempotentResume) {
    return 'Your recording is saved on your device. The previous '
        'attempt may have reached the server, and re-uploading the '
        'same recording is safe: the server returns your original '
        'request with no duplicate analysis or new quota charge.';
  }
  if (mayHaveReachedServer && !canRetryManually) {
    return 'Your recording is saved on your device. The previous '
        'attempt may have reached the server, so do not upload the '
        'same recording now or the analysis may be duplicated; wait '
        'a little or record again.';
  }
  return switch (kind) {
    AnalysisErrorKind.noNetwork =>
      'Your recording is saved on your device and no new analysis '
          'started. Check your connection, then try again.',
    AnalysisErrorKind.timeout =>
      'Your recording is saved on your device. Try again shortly; '
          'if a result appears later, do not upload the same '
          'recording again.',
    AnalysisErrorKind.serverBusy =>
      'Your recording is saved on your device and has not entered '
          'analysis yet. Try again ${_waitHintEn(retryAfter)}.',
    AnalysisErrorKind.quotaRejected =>
      'Your recording is saved on your device and was not analyzed. '
          'Try again ${_waitHintEn(retryAfter)} or after the quota '
          'renews.',
    AnalysisErrorKind.invalidFile =>
      'The file is saved on your device, but uploading it unchanged '
          'will not work; record again or split the recitation into '
          'shorter clips.',
    AnalysisErrorKind.invalidRequest =>
      'Your recording is saved on your device and was not uploaded. '
          'Fix the selection first; retrying unchanged will not work.',
    AnalysisErrorKind.serverError =>
      'Your recording is saved on your device. This is a server-side '
          'error; try again shortly, and if it repeats, wait for the '
          'service to be fixed.',
    AnalysisErrorKind.unreadableResponse =>
      'Your recording is saved on your device, but the server '
          'response was unreadable so the request state is unknown. '
          'Do not upload the same recording now or it may duplicate.',
    AnalysisErrorKind.unauthorized =>
      'Your recording is saved on your device and was not analyzed. '
          'Fix the sign-in details or key first, then try again.',
    AnalysisErrorKind.notConfigured =>
      'Your recording is saved on your device and was not uploaded '
          'anywhere. Do not retry until the analysis service is '
          'configured.',
  };
}

String _waitHintId(Duration? retryAfter) {
  if (retryAfter == null || retryAfter <= Duration.zero) {
    return 'sebentar lagi';
  }
  final seconds = retryAfter.inSeconds;
  if (seconds < 60) return 'dalam sekitar $seconds detik';
  final minutes = (seconds / 60).ceil();
  if (minutes < 60) return 'dalam sekitar $minutes menit';
  final hours = (minutes / 60).ceil();
  return 'dalam sekitar $hours jam';
}

/// Indonesian counterpart of [analysisErrorGuidanceAr].
String analysisErrorGuidanceId({
  required AnalysisErrorKind kind,
  Duration? retryAfter,
  bool mayHaveReachedServer = false,
  bool canRetryManually = false,
  bool recordingContext = true,
  bool idempotentResume = false,
}) {
  if (!recordingContext) {
    return canRetryManually
        ? 'Anda dapat mencoba lagi sebentar lagi.'
        : 'Jangan mencoba lagi sebelum penyebabnya diperbaiki.';
  }
  if (mayHaveReachedServer && idempotentResume) {
    return 'Rekaman Anda tersimpan di perangkat. Percobaan sebelumnya '
        'mungkin sudah sampai ke server, dan mengunggah ulang rekaman '
        'yang sama aman: server mengembalikan permintaan asli Anda '
        'tanpa analisis ganda atau potongan kuota baru.';
  }
  if (mayHaveReachedServer && !canRetryManually) {
    return 'Rekaman Anda tersimpan di perangkat. Percobaan sebelumnya '
        'mungkin sudah sampai ke server, jadi jangan unggah rekaman '
        'yang sama sekarang agar analisis tidak ganda; tunggu sebentar '
        'atau rekam lagi.';
  }
  return switch (kind) {
    AnalysisErrorKind.noNetwork =>
      'Rekaman Anda tersimpan di perangkat dan belum ada analisis baru '
          'yang dimulai. Periksa koneksi Anda, lalu coba lagi.',
    AnalysisErrorKind.timeout =>
      'Rekaman Anda tersimpan di perangkat. Coba lagi sebentar lagi; '
          'jika hasil muncul nanti, jangan unggah rekaman yang sama lagi.',
    AnalysisErrorKind.serverBusy =>
      'Rekaman Anda tersimpan di perangkat dan belum masuk analisis. '
          'Coba lagi ${_waitHintId(retryAfter)}.',
    AnalysisErrorKind.quotaRejected =>
      'Rekaman Anda tersimpan di perangkat dan belum dianalisis. Coba '
          'lagi ${_waitHintId(retryAfter)} atau setelah kuota diperbarui.',
    AnalysisErrorKind.invalidFile =>
      'Berkas tersimpan di perangkat, tetapi mengunggahnya apa adanya '
          'tidak akan berhasil; rekam lagi atau bagi bacaan menjadi '
          'klip yang lebih pendek.',
    AnalysisErrorKind.invalidRequest =>
      'Rekaman Anda tersimpan di perangkat dan belum diunggah. '
          'Perbaiki pilihan terlebih dahulu; mencoba lagi apa adanya '
          'tidak akan berhasil.',
    AnalysisErrorKind.serverError =>
      'Rekaman Anda tersimpan di perangkat. Ini kesalahan di sisi '
          'server; coba lagi sebentar lagi, dan jika berulang, tunggu '
          'layanan diperbaiki.',
    AnalysisErrorKind.unreadableResponse =>
      'Rekaman Anda tersimpan di perangkat, tetapi respons server '
          'tidak terbaca sehingga status permintaan tidak diketahui. '
          'Jangan unggah rekaman yang sama sekarang agar tidak ganda.',
    AnalysisErrorKind.unauthorized =>
      'Rekaman Anda tersimpan di perangkat dan belum dianalisis. '
          'Perbaiki data masuk atau kunci terlebih dahulu, lalu coba lagi.',
    AnalysisErrorKind.notConfigured =>
      'Rekaman Anda tersimpan di perangkat dan belum diunggah ke mana '
          'pun. Jangan mencoba lagi sampai layanan analisis diatur.',
  };
}

String _appendGuidance(String base, String guidance, String marker) {
  final trimmed = base.trim();
  if (trimmed.contains(marker)) return trimmed;
  if (trimmed.isEmpty) return guidance;
  final separator = RegExp(r'[.!؟…]$').hasMatch(trimmed) ? ' ' : '. ';
  return '$trimmed$separator$guidance';
}

/// خطأ من عميل التحليل، برسالة عربية/إنجليزية جاهزة للعرض، وكود
/// ثابت، وصنف يحدد الإرشاد وجواز الإعادة.
class AnalysisClientException implements Exception {
  const AnalysisClientException({
    required this.code,
    required this.messageAr,
    this.messageEn = '',
    this.messageId = '',
    this.statusCode,
    this.retryAfter,
    this.cause,
    this.kind = AnalysisErrorKind.serverError,
    this.isAutoRetryable = false,
    this.canRetryManually = false,
    this.mayHaveReachedServer = false,
  });

  /// كود الباك إند (QUEUE_FULL، RIWAYA_NOT_SUPPORTED_FOR_AI، …) أو
  /// كود محلي (NETWORK_ERROR، ANALYSIS_TIMEOUT، POLL_TIMEOUT).
  final String code;
  final String messageAr;
  final String messageEn;

  /// Indonesian message; empty falls back to the gettext translation
  /// of [messageAr], then to the Arabic original.
  final String messageId;
  final int? statusCode;

  /// من ترويسة Retry-After إن وجدت.
  final Duration? retryAfter;
  final Object? cause;
  final AnalysisErrorKind kind;

  /// هل يجوز للعميل إعادة هذه العملية تلقائيًا دون خطر تكرار؟
  /// تُحسب بحسب العملية: GET أوسع من POST الرفع الغامض.
  final bool isAutoRetryable;

  /// هل يفيد أن يضغط المستخدم إعادة المحاولة للتسجيل نفسه بعد
  /// إصلاح/انتظار؟ false للملف غير الصالح وللنتيجة الغامضة.
  final bool canRetryManually;

  /// هل قد يكون الطلب وصل الخادم رغم غياب رد صالح؟ عندها إعادة
  /// الرفع قد تنشئ تحليلًا مكررًا.
  final bool mayHaveReachedServer;

  String messageFor(AppLanguage language) => switch (language) {
    AppLanguage.ar => messageAr,
    AppLanguage.en =>
      messageEn.trim().isNotEmpty ? messageEn : messageAr.tr(language),
    AppLanguage.id =>
      messageId.trim().isNotEmpty ? messageId : messageAr.tr(language),
  };

  @override
  String toString() =>
      'AnalysisClientException($code, ${kind.name}, HTTP $statusCode): '
      '$messageAr';
}

/// انقطاع شبكة/تعذّر وصول للخادم (لا رد صالح أصلًا).
///
/// أثناء رفع POST تكون النتيجة غامضة افتراضيًا
/// ([mayHaveReachedServer]) فلا إعادة تلقائية، لكن الإعادة اليدوية
/// بنفس التسجيل آمنة بفضل Idempotency-Key الخادمي
/// ([idempotentResume])؛ في GET/التسجيل قبل الرفع يمرّر المستدعي
/// غموضًا أقل وإعادة آمنة بحسب العملية.
class AnalysisNetworkException extends AnalysisClientException {
  AnalysisNetworkException({
    super.cause,
    super.mayHaveReachedServer = true,
    super.isAutoRetryable = false,
    super.canRetryManually = false,
    bool recordingContext = true,
    bool idempotentResume = false,
    String? messageAr,
    String? messageEn,
    String? messageId,
  }) : super(
         code: 'NETWORK_ERROR',
         kind: AnalysisErrorKind.noNetwork,
         messageAr:
             messageAr ??
             _appendGuidance(
               'تعذّر الاتصال بخادم التحليل. تحقق من اتصالك بالإنترنت.',
               analysisErrorGuidanceAr(
                 kind: AnalysisErrorKind.noNetwork,
                 mayHaveReachedServer: mayHaveReachedServer,
                 canRetryManually: canRetryManually,
                 recordingContext: recordingContext,
                 idempotentResume: idempotentResume,
               ),
               'محفوظ على جهازك',
             ),
         messageEn:
             messageEn ??
             _appendGuidance(
               'Could not reach the analysis server. Check your '
                   'internet connection.',
               analysisErrorGuidanceEn(
                 kind: AnalysisErrorKind.noNetwork,
                 mayHaveReachedServer: mayHaveReachedServer,
                 canRetryManually: canRetryManually,
                 recordingContext: recordingContext,
                 idempotentResume: idempotentResume,
               ),
               'saved on your device',
             ),
         messageId:
             messageId ??
             _appendGuidance(
               'Tidak dapat menjangkau server analisis. Periksa koneksi '
                   'internet Anda.',
               analysisErrorGuidanceId(
                 kind: AnalysisErrorKind.noNetwork,
                 mayHaveReachedServer: mayHaveReachedServer,
                 canRetryManually: canRetryManually,
                 recordingContext: recordingContext,
                 idempotentResume: idempotentResume,
               ),
               'tersimpan di perangkat',
             ),
       );
}

/// انتهت مهلة طلب واحد. أثناء الرفع النتيجة غامضة كالانقطاع تمامًا.
class AnalysisTimeoutException extends AnalysisNetworkException {
  AnalysisTimeoutException({
    super.cause,
    super.mayHaveReachedServer = true,
    super.isAutoRetryable = false,
    super.canRetryManually = false,
    super.recordingContext = true,
    super.idempotentResume = false,
  }) : super(
         messageAr: _appendGuidance(
           'انتهت مهلة انتظار خادم التحليل.',
           analysisErrorGuidanceAr(
             kind: AnalysisErrorKind.timeout,
             mayHaveReachedServer: mayHaveReachedServer,
             canRetryManually: canRetryManually,
             recordingContext: recordingContext,
             idempotentResume: idempotentResume,
           ),
           'محفوظ على جهازك',
         ),
         messageEn: _appendGuidance(
           'Timed out waiting for the analysis server.',
           analysisErrorGuidanceEn(
             kind: AnalysisErrorKind.timeout,
             mayHaveReachedServer: mayHaveReachedServer,
             canRetryManually: canRetryManually,
             recordingContext: recordingContext,
             idempotentResume: idempotentResume,
           ),
           'saved on your device',
         ),
         messageId: _appendGuidance(
           'Waktu menunggu server analisis habis.',
           analysisErrorGuidanceId(
             kind: AnalysisErrorKind.timeout,
             mayHaveReachedServer: mayHaveReachedServer,
             canRetryManually: canRetryManually,
             recordingContext: recordingContext,
             idempotentResume: idempotentResume,
           ),
           'tersimpan di perangkat',
         ),
       );

  @override
  String get code => 'ANALYSIS_TIMEOUT';

  @override
  AnalysisErrorKind get kind => AnalysisErrorKind.timeout;
}

/// الخادم مشغول/الطابور ممتلئ/حد معدل: رفض صريح قبل إنشاء مهمة،
/// فالإعادة بعد الانتظار آمنة ضمن سياسة محدودة.
class ServerBusyException extends AnalysisClientException {
  const ServerBusyException({
    required super.code,
    required super.messageAr,
    super.messageEn,
    super.messageId,
    super.statusCode,
    super.retryAfter,
    super.isAutoRetryable = true,
  }) : super(kind: AnalysisErrorKind.serverBusy, canRetryManually: true);
}

/// الطابور ممتلئ سعةً (503 QUEUE_FULL) — إعادة بعد [retryAfter].
class QueueFullException extends ServerBusyException {
  const QueueFullException({
    required super.messageAr,
    super.messageEn,
    super.messageId,
    super.retryAfter,
    super.isAutoRetryable,
  }) : super(code: 'QUEUE_FULL', statusCode: 503);
}

/// رفض حصة صريح 429. تجاوز الحصة اليومية في العقد الحالي لا يصل
/// هنا (يدخل طابورًا منخفض الأولوية)؛ هذا لرفض صريح مستقبلي أو
/// عقد آخر، ويختلف عن RATE_LIMITED المصنف مشغولًا.
class QuotaExceededException extends AnalysisClientException {
  const QuotaExceededException({
    required super.messageAr,
    super.messageEn,
    super.messageId,
    super.retryAfter,
    super.isAutoRetryable = false,
  }) : super(
         code: 'QUOTA_EXCEEDED',
         statusCode: 429,
         kind: AnalysisErrorKind.quotaRejected,
         canRetryManually: true,
       );
}

/// انتهت مهلة متابعة المهمة وهي ما زالت queued/running. المهمة
/// معروفة برقمها، فالعلاج استئناف المتابعة لا إعادة الرفع.
class AnalysisPollTimeoutException extends AnalysisClientException {
  AnalysisPollTimeoutException({required this.jobId, required this.lastStatus})
    : super(
        code: 'POLL_TIMEOUT',
        kind: AnalysisErrorKind.timeout,
        canRetryManually: true,
        mayHaveReachedServer: true,
        messageAr:
            'طال انتظار نتيجة التحليل (آخر حالة: ${lastStatus.labelAr}). '
            'تسجيلك محفوظ على جهازك، وطلبك وصل الخادم فعلًا؛ لا '
            'ترفعه من جديد، بل أعد المتابعة لاحقًا بنفس الطلب.',
        messageEn:
            'Timed out waiting for the analysis result. Your '
            'recording is saved on your device and the request did '
            'reach the server; do not upload it again, resume '
            'following up later with the same request.',
        messageId:
            'Waktu menunggu hasil analisis habis. Rekaman Anda '
            'tersimpan di perangkat dan permintaan sudah sampai ke '
            'server; jangan unggah lagi, lanjutkan pemantauan nanti '
            'dengan permintaan yang sama.',
      );

  final String jobId;
  final AnalysisJobStatus lastStatus;
}

// --- العميل ---

/// عميل باك إند التحليل. [httpClient] قابل للحقن للاختبارات
/// (MockClient من package:http/testing.dart).
class AnalysisClient {
  AnalysisClient({
    required this.baseUrl,
    http.Client? httpClient,
    this.apiToken,
    this.trialApiKey,
    this.clientId,
    this.deviceTokenStore,
    this.requestTimeout = const Duration(seconds: 30),
    this.pollInterval = const Duration(seconds: 2),
    this.pollTimeout = const Duration(minutes: 5),
    this.allowInsecureHttp = kDebugMode,
    this.retryPolicy = const AnalysisRetryPolicy(),
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
    String Function()? idempotencyKeyFactory,
  }) : _http = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _delay = delay ?? Future<void>.delayed,
       _now = now ?? DateTime.now,
       _idempotencyKeyFactory = idempotencyKeyFactory ?? _newIdempotencyKey;

  /// من `--dart-define=ISGHAA_API_BASE_URL=...` أو الافتراضي المحلي.
  /// عميل الإنتاج: هوية جهاز بمخزن المنصة الآمن افتراضيًا، ما لم
  /// يُمرَّر توكن مشترك قديم صراحة (عندها لا تسجيل جهاز أصلًا).
  /// مجرد بناء العميل لا يسجّل شيئًا؛ التسجيل عند أول تحليل فقط.
  factory AnalysisClient.fromEnvironment({
    http.Client? httpClient,
    String? apiToken,
    String? clientId,
    DeviceTokenStore? deviceTokenStore,
  }) => AnalysisClient(
    baseUrl: Uri.parse(kDefaultAnalysisBaseUrl),
    httpClient: httpClient,
    apiToken: apiToken,
    clientId: clientId,
    deviceTokenStore:
        deviceTokenStore ??
        ((apiToken == null || apiToken.isEmpty)
            ? const SecureDeviceTokenStore()
            : null),
  );

  final Uri baseUrl;
  final http.Client _http;
  final bool _ownsHttpClient;
  final Future<void> Function(Duration) _delay;

  /// توكن الباك إند إن كان مضبوطًا خادميًا (لا يُضمَّن سر إنتاجي في التطبيق).
  final String? apiToken;

  /// مفتاح بوابة خادم التجربة المؤقت (نفق Kaggle): يُرسل
  /// `X-API-Key` مع كل طلب — الصحة والتسجيل والتحليل والمتابعة —
  /// لأن البوابة تحرس كل المسارات. ليس مصادقة باك إند: هوية
  /// الجهاز تبقى هي المصادقة داخلها. يُدخله المستخدم محليًا في
  /// نسخة التجربة فقط (dev_endpoint.dart)، ولا يُطبع أبدًا ويُحجب
  /// من أي نص خادمي يصل الواجهة. غيابه = عميل إنتاج عادي حرفيًا.
  final String? trialApiKey;

  /// مفتاح الحصة اليومية (X-Client-Id) للمسار القديم فقط: مع توكن
  /// جهاز لا يُرسل أصلًا (الخادم يتجاهله، وإرساله ربط زائد).
  final String? clientId;

  /// مخزن هوية الجهاز؛ وجوده (بلا [apiToken]) يفعّل التسجيل
  /// الكسول عند أول تحليل. غيابه يبقي السلوك السابق حرفيًا.
  final DeviceTokenStore? deviceTokenStore;

  final DateTime Function() _now;

  /// الهوية الحالية في الذاكرة (بعد قراءة المخزن أو التسجيل)؛
  /// تبقى صالحة للجلسة حتى لو فشل الحفظ على الجهاز.
  DeviceIdentity? _identity;

  /// قيمة [deviceIdentityEpoch] عند تخزين [_identity] في الذاكرة؛
  /// مسح الهوية من أي شاشة (حذف كل البيانات) يرفع العدّاد فيُبطل
  /// هذه النسخة قبل الطلب التالي.
  int _identityEpoch = deviceIdentityEpoch;

  /// تسجيل/قراءة جارية، لتجميع طلبات التحليل المتزامنة الأولى
  /// على تسجيل واحد بدل سباق تسجيلات.
  Future<DeviceIdentity?>? _identityInFlight;

  /// هل الجارية إعادة تسجيل بعد رفض خادمي؟ طلب إعادة تسجيل
  /// ثانٍ متزامن يشاركها بدل تسجيل هوية أخرى تقلب التوكن تحت
  /// مهام الطلب الأول (متابعتها تصبح لمالك آخر). أما قراءة/
  /// تسجيل عادي جارٍ فقد يرجع بالتوكن المرفوض نفسه، فينتظره
  /// طالب الإعادة ثم يعيد التقييم بدل مشاركة نتيجته.
  bool _identityInFlightIsRefresh = false;

  bool get _deviceMode =>
      deviceTokenStore != null && (apiToken == null || apiToken!.isEmpty);

  /// تجهيز آخر رفع من ملف (تقليم صمت/تطبيع/مقاطع) للعرض والتشخيص،
  /// أو null إن لم يُرفع ملف بعد أو عُطّل التجهيز صراحة.
  PreparedWavUpload? _lastPreparation;
  PreparedWavUpload? get lastPreparation => _lastPreparation;
  void clearLastPreparation() => _lastPreparation = null;

  final Duration requestTimeout;
  final Duration pollInterval;
  final Duration pollTimeout;

  /// حدود الإعادة التلقائية الآمنة (عدد وتراجع وسقف Retry-After).
  final AnalysisRetryPolicy retryPolicy;

  final String Function() _idempotencyKeyFactory;

  /// رفع مطابق جارٍ: كل المستدعين المتزامنين يشاركون مستقبلًا
  /// واحدًا فلا يخرج رفعان مزدوجان بضغطتين/استدعاءين.
  final Map<String, Future<AnalysisSubmission>> _submissionsInFlight = {};

  /// مفتاح عدم تكرار ثابت للمحاولة المنطقية نفسها عبر الإعادات
  /// التلقائية واليدوية بعد رفض صريح. يُنسى عند النجاح، ويُقصّ
  /// عند [_maxRetainedIdempotencyKeys]: عميل طويل العمر وفشل
  /// متكرر لتسجيلات متمايزة كان يراكم بصمة+مفتاحًا لكل فشل بلا
  /// حد طوال الجلسة. الأقدم فشلًا يُنسى أولًا (إعادته اليدوية
  /// بعدها تبدأ محاولة منطقية جديدة، كنجاح سابق تمامًا).
  final Map<String, String> _idempotencyKeys = {};
  static const int _maxRetainedIdempotencyKeys = 32;

  /// السماح بعنوان http بنص صريح: debug فقط افتراضيًا (محاكي/محلي).
  /// خارج debug يجب أن يكون الباك إند https وإلا رُفض الطلب محليًا
  /// قبل إرسال أي صوت أو توكن. seam للاختبارات لمحاكاة release.
  final bool allowInsecureHttp;

  /// هل العنوان مضبوط وآمن لهذه النسخة؟ بلا عنوان لا شبكة أصلًا:
  /// الواجهة تعرض رسالة صادقة بدل محاولة اتصال محكومة بالفشل.
  bool get isConfigured {
    final scheme = baseUrl.scheme.toLowerCase();
    return baseUrl.host.isNotEmpty &&
        baseUrl.userInfo.isEmpty &&
        !baseUrl.hasQuery &&
        !baseUrl.hasFragment &&
        (scheme == 'https' || (allowInsecureHttp && scheme == 'http'));
  }

  /// يتحقق أن العنوان مضبوط وآمن لهذه النسخة، قبل أي طلب شبكة.
  void _ensureConfigured() {
    if (!isConfigured) {
      throw const AnalysisClientException(
        code: 'BACKEND_NOT_CONFIGURED',
        kind: AnalysisErrorKind.notConfigured,
        messageAr:
            'خدمة التحليل غير مضبوطة في هذه النسخة بعد. تسجيلك محفوظ '
            'على جهازك ولم يُرفع لأي مكان.',
        messageEn:
            'The analysis service is not configured in this build yet. '
            'Your recording is saved on your device and was not uploaded '
            'anywhere.',
        messageId:
            'Layanan analisis belum diatur di versi ini. Rekaman Anda '
            'tersimpan di perangkat dan belum diunggah ke mana pun.',
      );
    }
  }

  Uri _uri(String path) {
    final base = baseUrl.toString().replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('$base$path');
  }

  /// ترويسة بوابة التجربة وحدها، للطلبات بلا مصادقة باك إند
  /// (الصحة/التسجيل): البوابة تحرسها أيضًا.
  Map<String, String> get _trialHeaders => {
    if (trialApiKey != null && trialApiKey!.isNotEmpty)
      'X-API-Key': trialApiKey!,
  };

  Map<String, String> _headers(String? deviceToken) {
    if (deviceToken != null && deviceToken.isNotEmpty) {
      return {'Authorization': 'Bearer $deviceToken', ..._trialHeaders};
    }
    return {
      if (apiToken != null && apiToken!.isNotEmpty)
        'Authorization': 'Bearer $apiToken',
      if (clientId != null && clientId!.isNotEmpty) 'X-Client-Id': clientId!,
      ..._trialHeaders,
    };
  }

  Future<BackendHealth> health({AnalysisRetryCallback? onRetry}) {
    // GET آمن تمامًا: إعادة شبكة/مهلة/مشغول/خادم ضمن السياسة.
    return _withRetry(() async {
      final json = await _getJson(
        _uri('/health'),
        withAuth: false,
        recordingContext: false,
      );
      final health = BackendHealth.fromJson(json);
      if (health.status.isEmpty) {
        throw _unreadableResponse(
          code: 'INVALID_RESPONSE',
          mayHaveReachedServer: false,
          isAutoRetryable: true,
          canRetryManually: true,
          recordingContext: false,
        );
      }
      return health;
    }, onRetry: onRetry);
  }

  /// حلقة إعادة واحدة لكل العمليات: لا تعيد إلا ما صُنّف آمنًا
  /// للعملية نفسها، وبعدد وانتظار محدودين من [retryPolicy].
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

  /// يرفع ملف تسجيل من الجهاز ويدخله طابور التحليل (202).
  ///
  /// [durationSeconds] اختياري لـWAV (تُحسب خادميًا) ولازم لغيره حاليًا.
  /// يرمي [ArgumentError] لرواية غير حفص قبل أي رفع، و
  /// [QueueFullException]/[QuotaExceededException]/
  /// [AnalysisNetworkException]/[AnalysisClientException] عند الفشل.
  Future<AnalysisSubmission> submitRecording({
    required String filePath,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
    String riwaya = 'hafs',
    double? durationSeconds,
    bool prepareAudio = true,
    AnalysisRetryCallback? onRetry,
  }) async {
    final file = File(filePath);
    // سقف قراءة قبل التحميل في الذاكرة: التجهيز قد يقلّم ملفًا فوق
    // حد الرفع ليدخل فيه، لكن ملفًا عملاقًا لا يُقرأ أصلًا.
    if (await file.length() > 64 * 1024 * 1024) {
      throw ArgumentError.value(
        filePath,
        'filePath',
        'حجم التسجيل خارج الحد المسموح للرفع.',
      );
    }
    final bytes = await file.readAsBytes();
    final filename = filePath.split(RegExp(r'[/\\]')).last;
    // تجهيز محلي محافظ لنسخة الرفع فقط (تقليم صمت طويل/تطبيع
    // خفوت، WAV PCM16 نفسه الذي يفهمه الباك إند)؛ الأصل على
    // الجهاز لا يُمسّ، وأي صيغة/حالة غير آمنة ترجع للأصل حرفيًا.
    // [submitBytes] الخام لا يجهّز: بايتاته مسؤولية مستدعيها.
    PreparedWavUpload? prepared;
    if (filename.toLowerCase().endsWith('.wav')) {
      // ملف تالف/فارغ/قصير يُرفض محليًا قبل أي شبكة: رفعه يهدر
      // حصة وينتهي بخطأ خادم أقل وضوحًا. يشمل prepareAudio:false.
      final problem = validateWavRecordingBytes(bytes);
      if (problem != null) {
        throw ArgumentError.value(filePath, 'filePath', problem.messageAr);
      }
      if (prepareAudio) {
        prepared = prepareWavForUpload(bytes);
        _lastPreparation = prepared;
        // صمت طويل حول كلام أقل من ثانية: المجهَّز قصير وإن طال
        // الأصل، فلا يُرفع ما لا يصلح للتحليل.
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
    return submitBytes(
      bytes: prepared?.bytes ?? bytes,
      filename: filename,
      surah: surah,
      ayahStart: ayahStart,
      ayahEnd: ayahEnd,
      riwaya: riwaya,
      // مدة ما بعد التقليم، لا مدة أصل لم يعد هو المرفوع.
      durationSeconds: (prepared?.changed ?? false)
          ? prepared!.preparedDuration.inMilliseconds / 1000
          : durationSeconds,
      onRetry: onRetry,
    );
  }

  /// كـ[submitRecording] لكن من بايتات في الذاكرة (اختبارات/مصادر أخرى).
  ///
  /// حماية التكرار: بصمة SHA-256 للمحتوى والنطاق تجعل الرفع
  /// المطابق المتزامن single-flight، ومفتاح `Idempotency-Key`
  /// ثابت للمحاولة المنطقية نفسها عبر الإعادات التلقائية
  /// واليدوية. الخادم يربط المفتاح ببصمة محتواه هو، فإعادة رفع
  /// التسجيل نفسه بعد نتيجة غامضة (انقطاع/مهلة/رد غير مفهوم
  /// أثناء POST) تستأنف المهمة الأصلية بلا تحليل مكرر أو خصم
  /// حصة ثانٍ — لا حظر عميل بعد اليوم. الرفض الصريح
  /// المشغول/الحصة/قيد الاستلام يُعاد تلقائيًا ضمن [retryPolicy].
  Future<AnalysisSubmission> submitBytes({
    required List<int> bytes,
    required String filename,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
    String riwaya = 'hafs',
    double? durationSeconds,
    AnalysisRetryCallback? onRetry,
  }) async {
    _validateRange(surah, ayahStart, ayahEnd, riwaya);
    // مدة NaN/لانهائية/غير موجبة كانت تسافر في الحقل وبصمة
    // عدم التكرار وترجع خطأ خادم غامضًا؛ تُرفض محليًا قبل أي شبكة.
    if (durationSeconds != null &&
        (!durationSeconds.isFinite || durationSeconds <= 0)) {
      throw ArgumentError.value(
        durationSeconds,
        'durationSeconds',
        'مدة التسجيل غير صالحة.',
      );
    }
    if (bytes.isEmpty || bytes.length > kMaxAnalysisUploadBytes) {
      throw ArgumentError.value(
        bytes.length,
        'bytes',
        'حجم التسجيل خارج الحد المسموح للرفع.',
      );
    }
    final safeName = safeMultipartFilename(filename);
    final fingerprint = await _submissionFingerprint(
      bytes: bytes,
      surah: surah,
      ayahStart: ayahStart,
      ayahEnd: ayahEnd,
      riwaya: riwaya,
      durationSeconds: durationSeconds,
    );
    final inFlight = _submissionsInFlight[fingerprint];
    if (inFlight != null) return inFlight;
    final future = _submitWithSafeRetry(
      fingerprint: fingerprint,
      bytes: bytes,
      safeName: safeName,
      surah: surah,
      ayahStart: ayahStart,
      ayahEnd: ayahEnd,
      riwaya: riwaya,
      durationSeconds: durationSeconds,
      onRetry: onRetry,
    );
    _submissionsInFlight[fingerprint] = future;
    try {
      final submission = await future;
      _idempotencyKeys.remove(fingerprint);
      return submission;
    } finally {
      // المفتاح يبقى محفوظًا عند الفشل: الإعادة اليدوية بنفس
      // التسجيل تستعمل المفتاح نفسه فيستأنف الخادم مهمته الأصلية.
      // يُنسى فقط عند نجاح القبول (أعلاه).
      if (identical(_submissionsInFlight[fingerprint], future)) {
        _submissionsInFlight.remove(fingerprint);
      }
    }
  }

  Future<String> _submissionFingerprint({
    required List<int> bytes,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
    required String riwaya,
    required double? durationSeconds,
  }) async {
    final metadata = utf8.encode(
      'isghaa-analysis-v1|$surah|$ayahStart|$ayahEnd|$riwaya|'
      '${durationSeconds ?? ''}|${bytes.length}|',
    );
    final sink = Sha256().newHashSink()
      ..add(metadata)
      ..add(bytes)
      ..close();
    final digest = await sink.hash();
    return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<AnalysisSubmission> _submitWithSafeRetry({
    required String fingerprint,
    required List<int> bytes,
    required String safeName,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
    required String riwaya,
    required double? durationSeconds,
    AnalysisRetryCallback? onRetry,
  }) async {
    final idempotencyKey = _idempotencyKeys.putIfAbsent(
      fingerprint,
      _idempotencyKeyFactory,
    );
    // قصّ بعد الإضافة: لا يُقصّ مفتاح هذا الرفع ولا رفع جارٍ
    // آخر (بصمته في _submissionsInFlight) حتى لا تنقسم محاولة
    // منطقية؛ هذا الرفع لم يُسجَّل جاريًا بعد لحظة القصّ.
    while (_idempotencyKeys.length > _maxRetainedIdempotencyKeys) {
      final evictable = _idempotencyKeys.keys.where(
        (key) => key != fingerprint && !_submissionsInFlight.containsKey(key),
      );
      if (evictable.isEmpty) break;
      _idempotencyKeys.remove(evictable.first);
    }
    var tokenRefreshUsed = false;
    return _withRetry(() async {
      // التحقق المحلي كله قبل هذه النقطة: طلب مرفوض محليًا لا
      // يسجّل جهازًا ولا يلمس الشبكة. التسجيل الكسول عند أول
      // تحليل فعلي فقط، وخطأه قبل الرفع فلا غموض في التسجيل.
      final token = await _deviceToken();
      try {
        return await _submitOnce(
          token: token,
          idempotencyKey: idempotencyKey,
          bytes: bytes,
          safeName: safeName,
          surah: surah,
          ayahStart: ayahStart,
          ayahEnd: ayahEnd,
          riwaya: riwaya,
          durationSeconds: durationSeconds,
        );
      } on AnalysisClientException catch (e) {
        if (tokenRefreshUsed || !_isDeviceTokenRejection(e, token)) {
          rethrow;
        }
        // التوكن منتهٍ/مرفوض خادميًا: إعادة تسجيل واحدة وإعادة
        // رفع واحدة بنفس مفتاح عدم التكرار. الرفض في مصادقة
        // الخادم قبل إنشاء المهمة، فلا تحليل مزدوج. رفض ثانٍ
        // يظهر كما هو بلا حلقة تسجيل.
        tokenRefreshUsed = true;
        final fresh = await _deviceToken(
          forceRefresh: true,
          failedToken: token,
        );
        return _submitOnce(
          token: fresh,
          idempotencyKey: idempotencyKey,
          bytes: bytes,
          safeName: safeName,
          surah: surah,
          ayahStart: ayahStart,
          ayahEnd: ayahEnd,
          riwaya: riwaya,
          durationSeconds: durationSeconds,
        );
      }
    }, onRetry: onRetry);
  }

  Future<AnalysisSubmission> _submitOnce({
    required String? token,
    required String idempotencyKey,
    required List<int> bytes,
    required String safeName,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
    required String riwaya,
    required double? durationSeconds,
  }) async {
    final request = http.MultipartRequest('POST', _uri('/v1/analyze'))
      ..followRedirects = false
      ..headers.addAll(_headers(token))
      // ثابت عبر إعادات المحاولة المنطقية نفسها؛ الخادم يربطه
      // ببصمة المحتوى فيعيد المهمة الأصلية عند التكرار.
      ..headers['Idempotency-Key'] = idempotencyKey
      ..fields['surah'] = '$surah'
      ..fields['ayah_start'] = '$ayahStart'
      ..fields['ayah_end'] = '$ayahEnd'
      ..fields['riwaya'] = riwaya
      ..files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: safeName),
      );
    if (durationSeconds != null) {
      request.fields['duration_seconds'] = '$durationSeconds';
    }
    final response = await _send(request, isSubmission: true);
    final submission = AnalysisSubmission.fromJson(
      _decodeOrThrow(response, isSubmission: true),
    );
    if (submission.jobId.trim().isEmpty) {
      // 202 بلا رقم طلب: قد تكون مهمة أُنشئت ولا نستطيع متابعتها؛
      // إعادة الرفع اليدوية بنفس المفتاح/التسجيل تستعيدها خادميًا.
      throw _unreadableResponse(
        code: 'INVALID_RESPONSE',
        mayHaveReachedServer: true,
        isAutoRetryable: false,
        canRetryManually: true,
        idempotentResume: true,
      );
    }
    return submission;
  }

  void _validateRange(int surah, int ayahStart, int ayahEnd, String riwaya) {
    if (riwaya != 'hafs') {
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
  }

  /// قراءة مهمة واحدة منطقيًا؛ GET آمن فتُعاد أخطاء الشبكة/
  /// المهلة/المشغول/الخادم/الرد غير المفهوم ضمن [retryPolicy].
  Future<AnalysisJob> getJob(String jobId, {AnalysisRetryCallback? onRetry}) =>
      _withRetry(() => _getJobOnce(jobId), onRetry: onRetry);

  Future<AnalysisJob> _getJobOnce(String jobId) async {
    final uri = _uri('/v1/jobs/${Uri.encodeComponent(jobId)}');
    final token = await _deviceToken();
    try {
      return _parseJob(await _getJson(uri, deviceToken: token));
    } on AnalysisClientException catch (e) {
      if (!_isDeviceTokenRejection(e, token)) rethrow;
      // ملحوظة حدّ صريح: إعادة التسجيل هوية جديدة، ومهمة الهوية
      // القديمة لا تعود قابلة للقراءة بها (ملكية خادمية صارمة)؛
      // عندها يظهر خطأ الخادم التالي كما هو بدل إخفائه.
      final fresh = await _deviceToken(forceRefresh: true, failedToken: token);
      return _parseJob(await _getJson(uri, deviceToken: fresh));
    }
  }

  AnalysisJob _parseJob(Map<String, dynamic> json) {
    final job = AnalysisJob.fromJson(json);
    if (job.jobId.trim().isEmpty || job.status == AnalysisJobStatus.unknown) {
      throw _unreadableResponse(
        code: 'INVALID_RESPONSE',
        mayHaveReachedServer: true,
        isAutoRetryable: true,
        // المتابعة برقم الطلب آمنة؛ إعادة الرفع ليست العلاج.
        canRetryManually: true,
      );
    }
    return job;
  }

  /// يتابع المهمة حتى succeeded/failed أو انتهاء المهلة.
  ///
  /// [onUpdate] يُستدعى مع كل حالة مقروءة. أخطاء GET العابرة
  /// (شبكة/مهلة/مشغول/خادم/رد غير مفهوم) لا تُسقط المتابعة ولا
  /// تسبب إعادة رفع: تراجع زمني متزايد بسقف حتى مهلة المتابعة،
  /// ثم [AnalysisPollTimeoutException]. خطأ غير قابل للإعادة
  /// (مهمة غير موجودة/مصادقة) يظهر فورًا.
  Future<AnalysisJob> pollJob(
    String jobId, {
    Duration? timeout,
    Duration? interval,
    int? maxAttempts,
    void Function(AnalysisJob job)? onUpdate,
    AnalysisRetryCallback? onRetry,
  }) async {
    final deadline = _now().add(timeout ?? pollTimeout);
    // انتظار صفر/سالب كان حلقة متابعة بلا نوم تطرق الخادم حتى
    // المهلة؛ الحد الأدنى يحفظ الإيقاع مهما مرّر المستدعي.
    final requestedWait = interval ?? pollInterval;
    final baseWait = requestedWait < const Duration(milliseconds: 50)
        ? const Duration(milliseconds: 50)
        : requestedWait;
    var wait = baseWait;
    var lastStatus = AnalysisJobStatus.unknown;
    var attempts = 0;
    while (true) {
      attempts++;
      AnalysisClientException? transient;
      try {
        // محاولة GET واحدة هنا؛ حلقة المتابعة نفسها هي إعادة
        // المحاولة، فلا تتضاعف الإعادات داخل getJob.
        final job = await _getJobOnce(jobId);
        lastStatus = job.status;
        onUpdate?.call(job);
        if (job.isTerminal) return job;
        wait = baseWait;
      } on AnalysisClientException catch (e) {
        if (!e.isAutoRetryable) rethrow;
        transient = e;
      }
      if ((maxAttempts != null && attempts >= maxAttempts) ||
          !_now().isBefore(deadline)) {
        throw AnalysisPollTimeoutException(
          jobId: jobId,
          lastStatus: lastStatus,
        );
      }
      var delay = wait;
      final retryAfter = transient?.retryAfter;
      if (retryAfter != null && retryAfter > delay) delay = retryAfter;
      final remaining = deadline.difference(_now());
      if (delay > remaining) delay = remaining;
      if (delay < Duration.zero) delay = Duration.zero;
      if (transient != null) {
        onRetry?.call(
          AnalysisRetryNotice(
            error: transient,
            nextAttempt: attempts + 1,
            maxAttempts: maxAttempts ?? attempts + 1,
            delay: delay,
          ),
        );
      }
      await _delay(delay);
      // تراجع متزايد بسقف 10 ثوانٍ (أو ضعف الأساس إن كان أكبر
      // صراحة من المستدعي)، ويعود للأساس عند رد صالح.
      final cap = baseWait > const Duration(seconds: 10)
          ? baseWait
          : const Duration(seconds: 10);
      wait = wait * 2 > cap ? cap : wait * 2;
    }
  }

  /// رفع + متابعة حتى النتيجة في خطوة واحدة.
  Future<AnalysisJob> analyzeRecording({
    required String filePath,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
    String riwaya = 'hafs',
    double? durationSeconds,
    bool prepareAudio = true,
    void Function(AnalysisSubmission submission)? onSubmission,
    void Function(AnalysisJob job)? onUpdate,
    AnalysisRetryCallback? onRetry,
  }) async {
    final submission = await submitRecording(
      filePath: filePath,
      surah: surah,
      ayahStart: ayahStart,
      ayahEnd: ayahEnd,
      riwaya: riwaya,
      durationSeconds: durationSeconds,
      prepareAudio: prepareAudio,
      onRetry: onRetry,
    );
    onSubmission?.call(submission);
    return pollJob(submission.jobId, onUpdate: onUpdate, onRetry: onRetry);
  }

  // --- هوية الجهاز (تسجيل كسول عند أول تحليل فقط) ---

  /// هل هذا رفض توكن جهاز يستحق إعادة تسجيل واحدة؟ فقط في وضع
  /// الجهاز وبعد إرسال توكن فعلًا، وبأكواد العقد الأربعة. الإلغاء
  /// (REVOKED) منها: الخادم يقول «سجّل من جديد» وإلغاؤه يقطع هوية
  /// واحدة لا الشخص، وبدون إعادة التسجيل يبقى صاحب جهاز سليم
  /// محبوسًا بتوكن ملغي حتى انتهائه (لا مسار مسح في الواجهة).
  /// رفض التوكن المشترك القديم لا يعيد تسجيلًا أبدًا.
  bool _isDeviceTokenRejection(AnalysisClientException e, String? token) =>
      _deviceMode &&
      token != null &&
      token.isNotEmpty &&
      e.statusCode == 401 &&
      (e.code == 'DEVICE_TOKEN_EXPIRED' ||
          e.code == 'DEVICE_TOKEN_INVALID' ||
          e.code == 'DEVICE_TOKEN_REVOKED' ||
          e.code == 'UNAUTHORIZED');

  /// توكن جهاز صالح للطلب التالي، أو null خارج وضع الجهاز.
  ///
  /// الترتيب: ذاكرة الجلسة، ثم المخزن الآمن، ثم تسجيل جديد — ولا
  /// يُستدعى إلا من مسارَي التحليل والمهام، فلا تسجيل عند فتح
  /// التطبيق أو فحص الصحة. [forceRefresh] بعد رفض خادمي: يمسح
  /// الهوية المرفوضة ويسجّل من جديد، إلا إن كانت هوية أحدث قد
  /// حلّت محلها أثناء ذلك (طلب متزامن سبقنا) فتُستعمل هي.
  Future<String?> _deviceToken({
    bool forceRefresh = false,
    String? failedToken,
  }) async {
    if (!_deviceMode) return null;
    _ensureConfigured();
    while (true) {
      if (_identityEpoch != deviceIdentityEpoch) {
        // مُسحت الهوية من خارج هذا العميل (حذف كل البيانات): النسخة
        // في الذاكرة ميتة، والطلب التالي يعيد القراءة/التسجيل من جديد.
        _identity = null;
        _identityEpoch = deviceIdentityEpoch;
      }
      final cached = _identity;
      if (cached != null && cached.isUsableAt(_now())) {
        if (!forceRefresh || cached.token != failedToken) {
          return cached.token;
        }
      }
      final inFlight = _identityInFlight;
      if (inFlight != null) {
        // إعادة تسجيل جارية يشاركها كل طالب (عادي أو إعادة):
        // هوية واحدة للكل. قراءة عادية جارية يشاركها الطالب
        // العادي فقط؛ طالب الإعادة ينتظرها ثم يعيد التقييم،
        // فقد ترجع بالتوكن المرفوض نفسه من المخزن.
        final joinable = !forceRefresh || _identityInFlightIsRefresh;
        final DeviceIdentity? identity;
        try {
          identity = await inFlight;
        } catch (_) {
          if (joinable) rethrow;
          continue;
        }
        if (identity == null) throw _identityClearedException;
        if (joinable && !(forceRefresh && identity.token == failedToken)) {
          return identity.token;
        }
        continue;
      }
      final future = _loadOrRegister(forceRefresh: forceRefresh);
      _identityInFlight = future;
      _identityInFlightIsRefresh = forceRefresh;
      try {
        final identity = await future;
        if (identity == null) {
          // لا يحدث إلا بمسح هوية متزامن (حذف كل البيانات): نفشل
          // مغلقًا قبل أي رفع بدل إرسال صوت بلا مصادقة.
          throw _identityClearedException;
        }
        return identity.token;
      } finally {
        if (identical(_identityInFlight, future)) {
          _identityInFlight = null;
          _identityInFlightIsRefresh = false;
        }
      }
    }
  }

  static const _identityClearedException = AnalysisClientException(
    code: 'DEVICE_IDENTITY_CLEARED',
    kind: AnalysisErrorKind.unauthorized,
    canRetryManually: true,
    messageAr:
        'مُسحت هوية الجهاز أثناء التحضير للتحليل؛ لم يُرفع '
        'تسجيلك. حاول مجددًا إن أردت التحليل.',
    messageEn:
        'The device identity was cleared while preparing the '
        'analysis; your recording was not uploaded. Try again '
        'if you want to analyze it.',
    messageId:
        'Identitas perangkat dihapus saat menyiapkan analisis; '
        'rekaman Anda belum diunggah. Coba lagi jika ingin '
        'menganalisisnya.',
  );

  Future<DeviceIdentity?> _loadOrRegister({required bool forceRefresh}) async {
    final store = deviceTokenStore!;
    var epochAtStart = deviceIdentityEpoch;
    if (forceRefresh) {
      _identity = null;
      try {
        await store.clear();
      } catch (_) {
        // فشل المسح لا يمنع التسجيل الجديد؛ الحفظ التالي يستبدل.
      }
      // مسحنا نحن يرفع العدّاد مرة واحدة؛ رفعٌ ثانٍ أثناءه مسح
      // خارجي (حذف كل البيانات) فلا تُسجَّل هوية جديدة بعده.
      if (deviceIdentityEpoch > epochAtStart + 1) return null;
      // الأساس الجديد من هنا، وأي مسح خارجي لاحق أثناء
      // التسجيل هو ما يجب أن يوقف الحفظ.
      epochAtStart = deviceIdentityEpoch;
    } else {
      try {
        final stored = await store.load();
        if (deviceIdentityEpoch != epochAtStart) {
          // مُسحت الهوية أثناء قراءتها: لقطة ما قبل المسح لا
          // تُبعث في الذاكرة ولا تُستعمل للرفع، ولا تُسجَّل
          // هوية جديدة بعد حذف شامل.
          return null;
        }
        if (stored != null && stored.isUsableAt(_now())) {
          _identity = stored;
          _identityEpoch = deviceIdentityEpoch;
          return stored;
        }
      } catch (_) {
        // مخزن آمن غير مقروء (تبدّل مفتاح المنصة مثلًا): يعامل
        // كلا هوية، والتسجيل الجديد يستبدل المحفوظ.
      }
    }
    final identity = await _registerDevice();
    if (deviceIdentityEpoch != epochAtStart) {
      // مُسحت الهوية (حذف كل البيانات) أثناء التسجيل: لا تُحفظ
      // الهوية الجديدة ولا تُستعمل، حتى لا يبعث الحذف توكنًا بعده.
      return null;
    }
    _identity = identity;
    _identityEpoch = deviceIdentityEpoch;
    try {
      await store.save(identity);
    } catch (_) {
      // فشل الحفظ لا يُسقط تحليلًا جاهزًا: الهوية في ذاكرة الجلسة
      // وتُستعمل لباقيها، والجلسة التالية تسجّل من جديد.
    }
    if (deviceIdentityEpoch != epochAtStart) {
      // مسح وقع أثناء الحفظ نفسه: أعد مسح ما كُتب للتو.
      _identity = null;
      try {
        await store.clear();
      } catch (_) {}
      return null;
    }
    return identity;
  }

  /// `POST /v1/devices/register` بلا جسم وبلا أي مصادقة أو معرّف
  /// من عندنا؛ الخادم يولّد الهوية. أخطاؤه بعقد الخطأ الموحد
  /// (503 DEVICE_REGISTRATION_DISABLED، 429 RATE_LIMITED مع
  /// Retry-After — ليست حصة تحليل فلا تتحول QuotaExceeded).
  Future<DeviceIdentity> _registerDevice() async {
    final request = http.Request('POST', _uri('/v1/devices/register'))
      ..followRedirects = false
      ..headers['Accept'] = 'application/json'
      // التسجيل نفسه خلف بوابة التجربة، وإلا سكّ أي عابر هويات.
      ..headers.addAll(_trialHeaders);
    final response = await _send(request, isRegistration: true);
    final json = _decodeOrThrow(
      response,
      quotaSemantics: false,
      isRegistration: true,
    );
    try {
      return DeviceIdentity.fromRegisterJson(json, now: _now());
    } on FormatException {
      // بلا أي قيمة من الرد في الرسالة: قد يحمل توكنًا مشوّهًا.
      throw const AnalysisClientException(
        code: 'DEVICE_REGISTRATION_INVALID_RESPONSE',
        kind: AnalysisErrorKind.unreadableResponse,
        canRetryManually: true,
        messageAr:
            'رد خادم التحليل على تسجيل الجهاز غير مفهوم. تسجيلك '
            'محفوظ على جهازك ولم يُرفع.',
        messageEn:
            'The analysis server returned an unreadable device '
            'registration response. Your recording is saved on your '
            'device and was not uploaded.',
        messageId:
            'Server analisis mengembalikan respons pendaftaran '
            'perangkat yang tidak terbaca. Rekaman Anda tersimpan di '
            'perangkat dan belum diunggah.',
      );
    }
  }

  /// مسح هوية الجهاز من الذاكرة والمخزن الآمن، بلا أي طلب شبكة.
  /// التحليل التالي يسجّل هوية جديدة (ومهام القديمة لا تعود
  /// قابلة للقراءة). لواجهة خصوصية/إعدادات مستقبلية.
  Future<void> clearDeviceIdentity() async {
    _identity = null;
    final store = deviceTokenStore;
    if (store != null) await store.clear();
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    bool withAuth = true,
    String? deviceToken,
    bool recordingContext = true,
  }) async {
    _ensureConfigured();
    // لا اتباع لإعادة التوجيه: التوكن يذهب للعنوان المضبوط فقط،
    // فلا يحوّله 307/308 لمضيف آخر.
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll(withAuth ? _headers(deviceToken) : _trialHeaders);
    final response = await _send(
      request,
      isSafeRead: true,
      recordingContext: recordingContext,
    );
    return _decodeOrThrow(
      response,
      isSafeRead: true,
      recordingContext: recordingContext,
    );
  }

  /// إرسال واحد بمهلة وسقف رد. تصنيف النقل بحسب العملية:
  /// - GET آمن: شبكة/مهلة قابلة لإعادة تلقائية.
  /// - POST رفع: شبكة/مهلة غامضة (قد وصلت) فلا إعادة تلقائية،
  ///   لكن الإعادة اليدوية بنفس التسجيل آمنة (idempotency خادمي).
  /// - POST تسجيل جهاز قبل الرفع: لا غموض في التسجيل، لكن لا
  ///   إعادة تلقائية للشبكة حتى لا تتحول محاولة تحليل واحدة
  ///   لعدة تسجيلات هوية؛ المستخدم يعيد يدويًا بأمان.
  Future<http.Response> _send(
    http.BaseRequest request, {
    bool isSubmission = false,
    bool isSafeRead = false,
    bool isRegistration = false,
    bool recordingContext = true,
  }) async {
    _ensureConfigured();
    try {
      final streamed = await _http.send(request).timeout(requestTimeout);
      // سقف قراءة الرد: رد شاذ/ضخم لا يملأ ذاكرة الجهاز. ومهلة
      // كلية للقراءة كلها: مهلة الخمول وحدها لا تقطع خادمًا يقطّر
      // بايتًا قبل كل مهلة فيعلّق المتابعة بلا نهاية عملية.
      final chunks = <int>[];
      final readWatch = Stopwatch()..start();
      await for (final chunk in streamed.stream.timeout(requestTimeout)) {
        if (readWatch.elapsed > requestTimeout) {
          throw TimeoutException(
            'analysis response read exceeded total timeout',
            requestTimeout,
          );
        }
        chunks.addAll(chunk);
        if (chunks.length > kMaxAnalysisResponseBytes) {
          throw _unreadableResponse(
            code: 'RESPONSE_TOO_LARGE',
            statusCode: streamed.statusCode,
            mayHaveReachedServer: isSubmission || isSafeRead,
            isAutoRetryable: isSafeRead,
            canRetryManually: true,
            recordingContext: recordingContext,
            idempotentResume: isSubmission,
          );
        }
      }
      return http.Response.bytes(
        chunks,
        streamed.statusCode,
        headers: streamed.headers,
        request: streamed.request,
      );
    } on AnalysisClientException {
      rethrow;
    } on TimeoutException catch (e) {
      throw AnalysisTimeoutException(
        cause: e,
        mayHaveReachedServer: isSubmission,
        isAutoRetryable: isSafeRead,
        canRetryManually: true,
        recordingContext: recordingContext,
        idempotentResume: isSubmission,
      );
    } on IOException catch (e) {
      // SocketException وHandshakeException (TLS) وHttpException
      // كلها IOException: حصر التصنيف في Socket وحده كان يترك
      // فشل TLS يهرب خامًا من العميل ويعلّق المتحكم في
      // uploading بلا خطأ مصنّف ولا زر إعادة.
      throw AnalysisNetworkException(
        cause: e,
        mayHaveReachedServer: isSubmission,
        isAutoRetryable: isSafeRead,
        canRetryManually: true,
        recordingContext: recordingContext,
        idempotentResume: isSubmission,
      );
    } on http.ClientException catch (e) {
      throw AnalysisNetworkException(
        cause: e,
        mayHaveReachedServer: isSubmission,
        isAutoRetryable: isSafeRead,
        canRetryManually: true,
        recordingContext: recordingContext,
        idempotentResume: isSubmission,
      );
    }
  }

  AnalysisClientException _unreadableResponse({
    required String code,
    int? statusCode,
    required bool mayHaveReachedServer,
    required bool isAutoRetryable,
    required bool canRetryManually,
    bool recordingContext = true,
    bool idempotentResume = false,
  }) => AnalysisClientException(
    code: code,
    statusCode: statusCode,
    kind: AnalysisErrorKind.unreadableResponse,
    mayHaveReachedServer: mayHaveReachedServer,
    isAutoRetryable: isAutoRetryable,
    canRetryManually: canRetryManually,
    messageAr: _appendGuidance(
      'رد غير مفهوم من خادم التحليل.',
      analysisErrorGuidanceAr(
        kind: AnalysisErrorKind.unreadableResponse,
        mayHaveReachedServer: mayHaveReachedServer,
        canRetryManually: canRetryManually,
        recordingContext: recordingContext,
        idempotentResume: idempotentResume,
      ),
      'محفوظ على جهازك',
    ),
    messageEn: _appendGuidance(
      'Unparseable response from the analysis server.',
      analysisErrorGuidanceEn(
        kind: AnalysisErrorKind.unreadableResponse,
        mayHaveReachedServer: mayHaveReachedServer,
        canRetryManually: canRetryManually,
        recordingContext: recordingContext,
        idempotentResume: idempotentResume,
      ),
      'saved on your device',
    ),
    messageId: _appendGuidance(
      'Respons server analisis tidak terbaca.',
      analysisErrorGuidanceId(
        kind: AnalysisErrorKind.unreadableResponse,
        mayHaveReachedServer: mayHaveReachedServer,
        canRetryManually: canRetryManually,
        recordingContext: recordingContext,
        idempotentResume: idempotentResume,
      ),
      'tersimpan di perangkat',
    ),
  );

  Map<String, dynamic> _decodeOrThrow(
    http.Response response, {
    bool quotaSemantics = true,
    bool isSubmission = false,
    bool isSafeRead = false,
    bool isRegistration = false,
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
        throw _unreadableResponse(
          code: 'INVALID_RESPONSE',
          statusCode: response.statusCode,
          mayHaveReachedServer: isSubmission || isSafeRead,
          isAutoRetryable: isSafeRead,
          canRetryManually: true,
          recordingContext: recordingContext,
          idempotentResume: isSubmission,
        );
      }
      return json;
    }
    // خطأ موحد: {detail:{code,message_ar,message_en}}
    final detail = json?['detail'];
    var code = 'HTTP_${response.statusCode}';
    String? serverAr;
    String? serverEn;
    String? serverId;
    if (detail is Map<String, dynamic>) {
      code = _asString(detail['code']).isEmpty
          ? code
          : _asString(detail['code']);
      serverAr = _asStringOrNull(detail['message_ar']);
      serverEn = _asStringOrNull(detail['message_en']);
      serverId = _asStringOrNull(detail['message_id']);
    } else if (detail is String && detail.isNotEmpty) {
      serverEn = detail;
    }
    // خادم شاذ قد يصدي التوكن أو محارف تحكم/اتجاه؛ لا تصل للواجهة.
    serverAr = serverAr == null ? null : _sanitizeServerText(serverAr);
    serverEn = serverEn == null ? null : _sanitizeServerText(serverEn);
    serverId = serverId == null ? null : _sanitizeServerText(serverId);
    if (serverAr != null && serverAr.isEmpty) serverAr = null;
    if (serverEn != null && serverEn.isEmpty) serverEn = null;
    if (serverId != null && serverId.isEmpty) serverId = null;
    final retryAfter = _parseRetryAfter(response.headers['retry-after']);
    final classified = _classifyHttpError(
      statusCode: response.statusCode,
      code: code,
      quotaSemantics: quotaSemantics,
      isSubmission: isSubmission,
      isSafeRead: isSafeRead,
      isRegistration: isRegistration,
      retryAfter: retryAfter,
    );
    final baseAr =
        serverAr ??
        switch (classified.kind) {
          AnalysisErrorKind.serverBusy => 'خادم التحليل مشغول مؤقتًا.',
          AnalysisErrorKind.quotaRejected => 'بلغت حد التحليل المسموح مؤقتًا.',
          AnalysisErrorKind.invalidFile =>
            'ملف التسجيل غير صالح للتحليل بصيغته أو حجمه الحالي.',
          AnalysisErrorKind.invalidRequest => 'طلب التحليل غير صالح.',
          AnalysisErrorKind.unauthorized => 'رفض خادم التحليل بيانات الدخول.',
          AnalysisErrorKind.timeout => 'انتهت مهلة انتظار خادم التحليل.',
          AnalysisErrorKind.unreadableResponse =>
            'رد غير مفهوم من خادم التحليل.',
          _ => 'حدث خطأ في خادم التحليل (${response.statusCode}).',
        };
    final baseEn =
        serverEn ??
        switch (classified.kind) {
          AnalysisErrorKind.serverBusy =>
            'The analysis server is temporarily busy.',
          AnalysisErrorKind.quotaRejected =>
            'You have temporarily reached the analysis limit.',
          AnalysisErrorKind.invalidFile =>
            'The recording file is not valid for analysis in its '
                'current format or size.',
          AnalysisErrorKind.invalidRequest =>
            'The analysis request is invalid.',
          AnalysisErrorKind.unauthorized =>
            'The analysis server rejected the sign-in details.',
          AnalysisErrorKind.timeout =>
            'Timed out waiting for the analysis server.',
          AnalysisErrorKind.unreadableResponse =>
            'Unparseable response from the analysis server.',
          _ =>
            'The analysis server returned an error '
                '(${response.statusCode}).',
        };
    // Indonesian: server message_id when sent; else a known gettext
    // translation of the Arabic server text; else a local base by
    // kind (server explanation stays in its source language).
    final translatedAr = serverAr?.tr(AppLanguage.id);
    final baseId =
        serverId ??
        (translatedAr != null && translatedAr != serverAr
            ? translatedAr
            : switch (classified.kind) {
                AnalysisErrorKind.serverBusy =>
                  'Server analisis sedang sibuk sementara.',
                AnalysisErrorKind.quotaRejected =>
                  'Anda telah mencapai batas analisis untuk sementara.',
                AnalysisErrorKind.invalidFile =>
                  'Berkas rekaman tidak valid untuk dianalisis dalam '
                      'format atau ukuran saat ini.',
                AnalysisErrorKind.invalidRequest =>
                  'Permintaan analisis tidak valid.',
                AnalysisErrorKind.unauthorized =>
                  'Server analisis menolak data masuk.',
                AnalysisErrorKind.timeout =>
                  'Waktu menunggu server analisis habis.',
                AnalysisErrorKind.unreadableResponse =>
                  'Respons server analisis tidak terbaca.',
                _ =>
                  'Server analisis mengembalikan kesalahan '
                      '(${response.statusCode}).',
              });
    final messageAr = _appendGuidance(
      baseAr,
      analysisErrorGuidanceAr(
        kind: classified.kind,
        retryAfter: retryAfter,
        mayHaveReachedServer: classified.mayHaveReachedServer,
        canRetryManually: classified.canRetryManually,
        recordingContext: recordingContext,
        idempotentResume: isSubmission && classified.mayHaveReachedServer,
      ),
      'محفوظ على جهازك',
    );
    final messageEn = _appendGuidance(
      baseEn,
      analysisErrorGuidanceEn(
        kind: classified.kind,
        retryAfter: retryAfter,
        mayHaveReachedServer: classified.mayHaveReachedServer,
        canRetryManually: classified.canRetryManually,
        recordingContext: recordingContext,
        idempotentResume: isSubmission && classified.mayHaveReachedServer,
      ),
      'saved on your device',
    );
    final messageId = _appendGuidance(
      baseId,
      analysisErrorGuidanceId(
        kind: classified.kind,
        retryAfter: retryAfter,
        mayHaveReachedServer: classified.mayHaveReachedServer,
        canRetryManually: classified.canRetryManually,
        recordingContext: recordingContext,
        idempotentResume: isSubmission && classified.mayHaveReachedServer,
      ),
      'tersimpan di perangkat',
    );
    if (response.statusCode == 503 && code == 'QUEUE_FULL') {
      throw QueueFullException(
        messageAr: messageAr,
        messageEn: messageEn,
        messageId: messageId,
        retryAfter: retryAfter,
        isAutoRetryable: classified.isAutoRetryable,
      );
    }
    if (classified.kind == AnalysisErrorKind.quotaRejected) {
      throw QuotaExceededException(
        messageAr: messageAr,
        messageEn: messageEn,
        messageId: messageId,
        retryAfter: retryAfter,
        isAutoRetryable: classified.isAutoRetryable,
      );
    }
    if (classified.kind == AnalysisErrorKind.serverBusy) {
      throw ServerBusyException(
        code: code,
        messageAr: messageAr,
        messageEn: messageEn,
        messageId: messageId,
        statusCode: response.statusCode,
        retryAfter: retryAfter,
        isAutoRetryable: classified.isAutoRetryable,
      );
    }
    throw AnalysisClientException(
      code: code,
      messageAr: messageAr,
      messageEn: messageEn,
      messageId: messageId,
      statusCode: response.statusCode,
      retryAfter: retryAfter,
      kind: classified.kind,
      isAutoRetryable: classified.isAutoRetryable,
      canRetryManually: classified.canRetryManually,
      mayHaveReachedServer: classified.mayHaveReachedServer,
    );
  }

  ({
    AnalysisErrorKind kind,
    bool isAutoRetryable,
    bool canRetryManually,
    bool mayHaveReachedServer,
  })
  _classifyHttpError({
    required int statusCode,
    required String code,
    required bool quotaSemantics,
    required bool isSubmission,
    required bool isSafeRead,
    required bool isRegistration,
    required Duration? retryAfter,
  }) {
    final upper = code.toUpperCase();
    const invalidFileCodes = {
      'UNSUPPORTED_AUDIO_FORMAT',
      'EMPTY_AUDIO',
      'AUDIO_TOO_LARGE',
      'AUDIO_TOO_LONG',
      'DURATION_REQUIRED',
      'INVALID_AUDIO',
      'INVALID_FILE',
    };
    const invalidRequestCodes = {
      'RIWAYA_NOT_SUPPORTED_FOR_AI',
      'INVALID_SURAH',
      'INVALID_AYAH_RANGE',
      'AYAH_OUT_OF_RANGE',
      'INVALID_CLIENT_ID',
      'VALIDATION_ERROR',
      // مفتاح مستعمل لمحتوى مختلف أو مفتاح مشوّه: إعادة الرفع
      // كما هي لن تنجح؛ يلزم تسجيل/اختيار جديد.
      'IDEMPOTENCY_KEY_CONFLICT',
      'INVALID_IDEMPOTENCY_KEY',
    };
    const busyCodes = {
      'QUEUE_FULL',
      'MODEL_NOT_READY',
      'SERVICE_UNAVAILABLE',
      'RATE_LIMITED',
      'SERVER_BUSY',
      'TOO_MANY_REQUESTS',
      // تكرار وصل أثناء استلام الأول: إعادة تلقائية بنفس المفتاح
      // بعد Retry-After تعيد المهمة الأصلية.
      'IDEMPOTENCY_IN_PROGRESS',
    };
    // 502/504 من وسيط أثناء الرفع قد يخفي قبولًا خادميًا؛ غامض.
    final gatewayAmbiguous =
        isSubmission && (statusCode == 502 || statusCode == 504);
    if (invalidFileCodes.contains(upper) ||
        statusCode == 413 ||
        statusCode == 415) {
      return (
        kind: AnalysisErrorKind.invalidFile,
        isAutoRetryable: false,
        canRetryManually: false,
        mayHaveReachedServer: false,
      );
    }
    if (invalidRequestCodes.contains(upper) ||
        statusCode == 400 ||
        statusCode == 422) {
      return (
        kind: AnalysisErrorKind.invalidRequest,
        isAutoRetryable: false,
        canRetryManually: false,
        mayHaveReachedServer: false,
      );
    }
    if (statusCode == 401 || statusCode == 403) {
      return (
        kind: AnalysisErrorKind.unauthorized,
        isAutoRetryable: false,
        canRetryManually: false,
        mayHaveReachedServer: false,
      );
    }
    if (statusCode == 408) {
      return (
        kind: AnalysisErrorKind.timeout,
        isAutoRetryable: isSafeRead,
        canRetryManually: true,
        mayHaveReachedServer: isSubmission,
      );
    }
    final isQuota =
        quotaSemantics &&
        statusCode == 429 &&
        (upper.contains('QUOTA') || upper == 'HTTP_429');
    if (isQuota) {
      return (
        kind: AnalysisErrorKind.quotaRejected,
        // حصة بلا موعد واضح لا تُطرق كل ثوانٍ؛ بموعد ضمن السقف
        // فقط تتحقق السياسة من الانتظار الفعلي.
        isAutoRetryable:
            retryAfter != null &&
            retryAfter <= retryPolicy.maxDelay &&
            !isRegistration,
        canRetryManually: true,
        mayHaveReachedServer: false,
      );
    }
    if (busyCodes.contains(upper) || statusCode == 429 || statusCode == 503) {
      // DEVICE_REGISTRATION_DISABLED إعداد خادمي لا ازدحام عابر.
      final disabled = upper == 'DEVICE_REGISTRATION_DISABLED';
      // 503 عام بلا كود عقد معروف قد يأتي من وسيط بعد وصول الرفع؛
      // لا يعامل كرفض صريح آمن الإعادة إلا في قراءة آمنة.
      final genericBusy = statusCode == 503 && !busyCodes.contains(upper);
      final retryWithinCap =
          retryAfter == null || retryAfter <= retryPolicy.maxDelay;
      return (
        kind: disabled
            ? AnalysisErrorKind.serverError
            : AnalysisErrorKind.serverBusy,
        isAutoRetryable:
            !disabled &&
            !isRegistration &&
            retryWithinCap &&
            (!genericBusy || isSafeRead),
        canRetryManually: true,
        mayHaveReachedServer: genericBusy && isSubmission,
      );
    }
    if (statusCode >= 500) {
      return (
        kind: AnalysisErrorKind.serverError,
        // GET يعاد؛ POST الرفع لا يعاد تلقائيًا لخطأ خادم عام قد
        // يخفي أثرًا جانبيًا، لكن الإعادة اليدوية بنفس التسجيل
        // آمنة حتى لو كان وسيطًا غامضًا (idempotency خادمي).
        isAutoRetryable: isSafeRead,
        canRetryManually: true,
        mayHaveReachedServer: gatewayAmbiguous || isSafeRead,
      );
    }
    return (
      kind: AnalysisErrorKind.serverError,
      isAutoRetryable: false,
      canRetryManually: false,
      mayHaveReachedServer: false,
    );
  }

  String _sanitizeServerText(String text) {
    var cleaned = _stripSecrets(text);
    cleaned = cleaned.replaceAll(
      RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\u202A-\u202E\u2066-\u2069]'),
      '',
    );
    cleaned = cleaned.trim();
    const maxLength = 300;
    if (cleaned.runes.length > maxLength) {
      cleaned = '${String.fromCharCodes(cleaned.runes.take(maxLength))}…';
    }
    return cleaned;
  }

  String _stripSecrets(String text) {
    var cleaned = text;
    for (final secret in [_identity?.token, apiToken, trialApiKey]) {
      if (secret != null && secret.isNotEmpty) {
        cleaned = cleaned.replaceAll(secret, '(محذوف)');
      }
    }
    return cleaned;
  }

  Duration? _parseRetryAfter(String? value) =>
      parseRetryAfterHeader(value, now: _now());

  /// يغلق عميل HTTP إن كان هذا العميل مالكه (لم يُحقن من الخارج).
  void close() {
    if (_ownsHttpClient) _http.close();
  }
}

String _newIdempotencyKey() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // UUID v4
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int start, int end) => bytes
      .sublist(start, end)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-'
      '${hex(10, 16)}';
}

// --- متحكم حالات للواجهة ---

/// مرحلة التحليل كما تراها الواجهة.
enum AnalysisPhase {
  idle,
  uploading,
  retrying,
  queued,
  running,
  succeeded,
  failed,
  error,
}

/// متحكم تحليل جاهز للربط بالواجهة: رفع، طابور (عادي/متدرج منخفض
/// الأولوية عند تجاوز الحصة)، نتيجة موسومة تجريبيًا إن كانت وهمية،
/// وأخطاء شبكة/امتلاء/مهلة برسائل عربية — بلا رمي استثناءات للواجهة.
///
/// ```dart
/// final analysis = AnalysisController(
///   AnalysisClient.fromEnvironment(), // هوية جهاز آمنة افتراضيًا
/// );
/// await analysis.analyzeRecording(
///   filePath: recording.recordingPath!,
///   surah: session.surahNumber,
///   ayahStart: session.fromAyah,
///   ayahEnd: session.toAyah,
/// );
/// if (analysis.report?.isExperimental ?? false) { /* وسم تجريبي */ }
/// ```
class AnalysisController extends ChangeNotifier {
  AnalysisController(
    this.client, {
    this.trialEntryAvailable = kDevTunnelEnabled,
  });

  final AnalysisClient client;

  /// هل يستطيع المستخدم إدخال خادم تجربة بنفسه في هذه النسخة؟
  /// يغيّر رسالة «غير مضبوط» فقط لتدلّه على مكان الإدخال بدل
  /// إغلاق الباب؛ لا يفتح أي شبكة بذاته.
  final bool trialEntryAvailable;

  AnalysisPhase _phase = AnalysisPhase.idle;
  AnalysisSubmission? _submission;
  AnalysisJob? _job;
  AnalysisClientException? _error;
  AnalysisRetryNotice? _retryNotice;
  ({
    String filePath,
    int surah,
    int ayahStart,
    int ayahEnd,
    String riwaya,
    int fileSize,
    DateTime? modified,
  })?
  _lastRequest;

  AnalysisPhase get phase => _phase;
  AnalysisSubmission? get submission => _submission;
  AnalysisJob? get job => _job;
  AnalysisClientException? get error => _error;
  AnalysisRetryNotice? get retryNotice => _retryNotice;

  /// زر إعادة المحاولة يفيد الآن: خطأ صريح قابل للإعادة، أو مهمة
  /// معروفة تُستأنف متابعتها، أو مهمة فشلت على الخادم.
  bool get canRetryManually =>
      _phase == AnalysisPhase.failed || (_error?.canRetryManually ?? false);

  /// تقرير الأخطاء عند النجاح، وإلا null.
  AnalysisReport? get report => _job?.report;

  bool get isBusy =>
      _starting ||
      _phase == AnalysisPhase.uploading ||
      _phase == AnalysisPhase.retrying ||
      _phase == AnalysisPhase.queued ||
      _phase == AnalysisPhase.running;

  /// تجاوز الحصة فدخل الطابور المتدرج (مقبول، أولوية أقل).
  bool get enteredGradualQueue =>
      _submission?.enteredGradualQueue ?? _job?.overQuota ?? false;

  int? get queuePosition => _submission?.queuePosition;

  /// النتيجة الحالية تجريبية وهمية ويجب وسمها كذلك في الواجهة.
  bool get isExperimental => report?.isExperimental ?? false;

  /// تجهيز آخر رفع (مقاطع عند الوقفات/تقليم/تطبيع) إن وجد.
  PreparedWavUpload? get lastPreparation => client.lastPreparation;

  /// رسالة عربية جاهزة للعرض بحسب المرحلة.
  String? get messageAr => switch (_phase) {
    AnalysisPhase.idle => null,
    AnalysisPhase.uploading => 'جارٍ رفع تسجيلك للتحليل…',
    AnalysisPhase.retrying =>
      _retryNotice?.messageFor(AppLanguage.ar) ?? 'جارٍ إعادة المحاولة بأمان…',
    AnalysisPhase.queued =>
      enteredGradualQueue
          ? 'تجاوزت حصتك اليومية، فدخل طلبك طابورًا متدرجًا بأولوية أقل '
                'بدل رفضه؛ سيُحلَّل عند توفر سعة.'
          : 'طلبك في طابور التحليل…',
    AnalysisPhase.running => 'جارٍ تحليل تلاوتك…',
    AnalysisPhase.succeeded => report?.experimentalLabelAr ?? 'اكتمل التحليل.',
    AnalysisPhase.failed =>
      'فشل التحليل على الخادم. تسجيلك محفوظ على جهازك، ويمكنك '
          'إعادة المحاولة؛ لن يُرفع التسجيل مرتين في الوقت نفسه.',
    AnalysisPhase.error => _error?.messageAr,
  };

  /// [messageAr] in the UI language.
  String? messageFor(AppLanguage language) => switch (_phase) {
    AnalysisPhase.error => _error?.messageFor(language),
    AnalysisPhase.retrying => _retryNotice?.messageFor(language),
    AnalysisPhase.succeeded =>
      report?.experimentalLabelFor(language) ?? 'اكتمل التحليل.'.tr(language),
    _ => messageAr?.tr(language),
  };

  void _set(AnalysisPhase phase) {
    _phase = phase;
    if (!_disposed) notifyListeners();
  }

  /// يرفع ويتابع حتى النهاية. يعيد المهمة النهائية أو null عند خطأ
  /// (التفاصيل في [error] و[messageAr]). لا يرمي للواجهة.
  ///
  /// إن كان الطلب السابق وصل الخادم برقم مهمة معروف ثم انقطعت
  /// المتابعة/طالت، فالضغطة التالية للتسجيل نفسه تستأنف متابعة
  /// المهمة نفسها ولا ترفع نسخة ثانية. تغيّر الملف (حجم/تعديل)
  /// أو النطاق يعني طلبًا جديدًا.
  Future<AnalysisJob?> analyzeRecording({
    required String filePath,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
    String riwaya = 'hafs',
    double? durationSeconds,
  }) async {
    if (_disposed || isBusy || _starting) return null;
    // يُضبط متزامنًا قبل أي await: ضغطتان متتاليتان أثناء قراءة
    // بيانات الملف لا تبدآن تحليلين متوازيين يتصارعان على الحالة.
    _starting = true;
    try {
      return await _analyzeRecording(
        filePath: filePath,
        surah: surah,
        ayahStart: ayahStart,
        ayahEnd: ayahEnd,
        riwaya: riwaya,
        durationSeconds: durationSeconds,
      );
    } finally {
      _starting = false;
    }
  }

  bool _starting = false;

  /// بعد [dispose] لا إشعار: تحليل جارٍ قد يكمل بعد إغلاق
  /// الشاشة، وnotifyListeners بعد dispose يرمي في وجه المستدعي.
  bool _disposed = false;

  Future<AnalysisJob?> _analyzeRecording({
    required String filePath,
    required int surah,
    required int ayahStart,
    required int ayahEnd,
    String riwaya = 'hafs',
    double? durationSeconds,
  }) async {
    // نسخة بلا خادم تحليل مضبوط (عنوان فارغ أو عنوان محاكي
    // التطوير في بناء تجربة على هاتف حقيقي): رسالة صادقة فورًا
    // بدل انتظار شبكة ثم لوم اتصال المستخدم (تقييم 2026-12-21).
    final host = client.baseUrl.host;
    if (host.isEmpty || host == '10.0.2.2') {
      _submission = null;
      _job = null;
      _retryNotice = null;
      _error = AnalysisClientException(
        code: 'SERVICE_NOT_CONFIGURED',
        kind: AnalysisErrorKind.invalidRequest,
        messageAr: trialEntryAvailable
            ? 'خدمة تحليل التلاوة غير مفعّلة بعد؛ تسجيلك محفوظ على '
                  'جهازك ولم يُرفع. إن كنت تشغّل خادم تجربة Kaggle '
                  'فأدخل رابطه ومفتاحه من «إعدادات تجربة التحليل» في '
                  'الدرج، ثم حلّل من جديد. التسميع اليدوي يعمل كاملًا.'
            : 'خدمة تحليل التلاوة غير مفعّلة في هذه النسخة بعد؛ '
                  'تسجيلك محفوظ على جهازك ولم يُرفع. التسميع اليدوي '
                  'يعمل كاملًا.',
        messageEn: trialEntryAvailable
            ? 'Recitation analysis is not enabled yet; your recording '
                  'is saved on your device and was not uploaded. If '
                  'you are running a Kaggle trial server, enter its '
                  'address and key under “Trial analysis settings” in '
                  'the drawer, then analyze again. Manual tasmee '
                  'works fully.'
            : 'Recitation analysis is not enabled in this build yet; '
                  'your recording is saved on your device and was not '
                  'uploaded. Manual tasmee works fully.',
        messageId: trialEntryAvailable
            ? 'Analisis bacaan belum diaktifkan; rekaman Anda '
                  'tersimpan di perangkat dan tidak diunggah. Jika '
                  'Anda menjalankan server uji Kaggle, masukkan '
                  'alamat dan kuncinya di “Pengaturan analisis uji” '
                  'pada laci, lalu analisis lagi. Tasmi manual '
                  'berfungsi penuh.'
            : 'Analisis bacaan belum diaktifkan di versi ini; '
                  'rekaman Anda tersimpan di perangkat dan tidak '
                  'diunggah. Tasmi manual berfungsi penuh.',
      );
      _set(AnalysisPhase.error);
      return null;
    }
    final stat = await File(filePath).stat();
    final sameRequest =
        _lastRequest != null &&
        _lastRequest!.filePath == filePath &&
        _lastRequest!.surah == surah &&
        _lastRequest!.ayahStart == ayahStart &&
        _lastRequest!.ayahEnd == ayahEnd &&
        _lastRequest!.riwaya == riwaya &&
        _lastRequest!.fileSize == stat.size &&
        _lastRequest!.modified == stat.modified;
    final resumeJobId =
        sameRequest &&
            _submission != null &&
            _error != null &&
            _error!.mayHaveReachedServer &&
            _error!.canRetryManually
        ? _submission!.jobId
        : null;
    if (resumeJobId == null) {
      _submission = null;
      _job = null;
    }
    _error = null;
    _retryNotice = null;
    _lastRequest = (
      filePath: filePath,
      surah: surah,
      ayahStart: ayahStart,
      ayahEnd: ayahEnd,
      riwaya: riwaya,
      fileSize: stat.size,
      modified: stat.modified,
    );
    _set(resumeJobId == null ? AnalysisPhase.uploading : AnalysisPhase.queued);
    void onRetry(AnalysisRetryNotice notice) {
      _retryNotice = notice;
      _set(AnalysisPhase.retrying);
    }

    void onUpdate(AnalysisJob update) {
      _job = update;
      _retryNotice = null;
      _set(switch (update.status) {
        AnalysisJobStatus.queued => AnalysisPhase.queued,
        AnalysisJobStatus.running => AnalysisPhase.running,
        AnalysisJobStatus.succeeded => AnalysisPhase.succeeded,
        AnalysisJobStatus.failed => AnalysisPhase.failed,
        AnalysisJobStatus.unknown => _phase,
      });
    }

    try {
      final job = resumeJobId != null
          ? await client.pollJob(
              resumeJobId,
              onUpdate: onUpdate,
              onRetry: onRetry,
            )
          : await client.analyzeRecording(
              filePath: filePath,
              surah: surah,
              ayahStart: ayahStart,
              ayahEnd: ayahEnd,
              riwaya: riwaya,
              durationSeconds: durationSeconds,
              onSubmission: (submission) {
                _submission = submission;
                _retryNotice = null;
                _set(AnalysisPhase.queued);
              },
              onUpdate: onUpdate,
              onRetry: onRetry,
            );
      _job = job;
      _retryNotice = null;
      _set(
        job.status == AnalysisJobStatus.succeeded
            ? AnalysisPhase.succeeded
            : AnalysisPhase.failed,
      );
      return job;
    } on AnalysisClientException catch (e) {
      _error = e;
      _retryNotice = null;
      _set(AnalysisPhase.error);
      return null;
    } on ArgumentError catch (e) {
      final rawAr = e.message?.toString() ?? 'طلب تحليل غير صالح.';
      final isFile =
          rawAr.contains('حجم التسجيل') ||
          rawAr.contains('حجم الصوت') ||
          rawAr.contains('ملف الصوت فارغ') ||
          rawAr.contains('ملف الصوت تالف') ||
          rawAr.contains('ملف الصوت قصير');
      final kind = isFile
          ? AnalysisErrorKind.invalidFile
          : AnalysisErrorKind.invalidRequest;
      final rawEn = localizedValidationMessageEn(rawAr);
      final rawId = localizedValidationMessageId(rawAr);
      _error = AnalysisClientException(
        code: isFile ? 'INVALID_FILE' : 'INVALID_REQUEST',
        kind: kind,
        messageAr: _appendGuidance(
          rawAr,
          analysisErrorGuidanceAr(kind: kind),
          'محفوظ على جهازك',
        ),
        messageEn: _appendGuidance(
          rawEn.isEmpty ? 'The analysis request is invalid.' : rawEn,
          analysisErrorGuidanceEn(kind: kind),
          'saved on your device',
        ),
        messageId: _appendGuidance(
          rawId.isEmpty ? 'Permintaan analisis tidak valid.' : rawId,
          analysisErrorGuidanceId(kind: kind),
          'tersimpan di perangkat',
        ),
      );
      _retryNotice = null;
      _set(AnalysisPhase.error);
      return null;
    } on FileSystemException {
      _error = const AnalysisClientException(
        code: 'RECORDING_NOT_FOUND',
        kind: AnalysisErrorKind.invalidFile,
        messageAr:
            'لم يُعثر على ملف التسجيل على الجهاز، فلا يوجد ما يُرفع. '
            'سجّل مجددًا؛ إعادة المحاولة كما هي لن تنجح.',
        messageEn:
            'The recording file was not found on this device, so '
            'there is nothing to upload. Record again; retrying '
            'unchanged will not work.',
        messageId:
            'Berkas rekaman tidak ditemukan di perangkat ini, jadi '
            'tidak ada yang diunggah. Rekam lagi; mencoba lagi apa '
            'adanya tidak akan berhasil.',
      );
      _retryNotice = null;
      _set(AnalysisPhase.error);
      return null;
    } catch (_) {
      // عقد المتحكم «لا يرمي للواجهة»: أي فشل غير مصنّف من
      // عميل/مخزن هوية مخصص ينتهي خطأ خادم معلنًا، لا مرحلة
      // uploading معلّقة تمنع أي محاولة تالية. لا تفاصيل خام.
      _error = const AnalysisClientException(
        code: 'INTERNAL_ERROR',
        kind: AnalysisErrorKind.serverError,
        canRetryManually: true,
        messageAr:
            'حدث خطأ غير متوقع أثناء التحليل. تسجيلك محفوظ على '
            'جهازك، ويمكنك إعادة المحاولة.',
        messageEn:
            'An unexpected error occurred during analysis. Your '
            'recording is saved on your device and you can retry.',
        messageId:
            'Terjadi kesalahan tak terduga selama analisis. Rekaman '
            'Anda tersimpan di perangkat dan Anda dapat mencoba lagi.',
      );
      _retryNotice = null;
      _set(AnalysisPhase.error);
      return null;
    }
  }

  void reset() {
    // تصفير أثناء تحليل جارٍ كان يخفي حالته ثم تصل نتيجته فوق
    // سياق جديد؛ التحليل الجاري يُترك يكمل، ومن يعرضه مسؤول عن
    // نسبته لجلسته (انظر حارس النطاق في شاشة التسميع).
    if (_disposed || isBusy) return;
    _submission = null;
    _job = null;
    _error = null;
    _retryNotice = null;
    _lastRequest = null;
    client.clearLastPreparation();
    _set(AnalysisPhase.idle);
  }

  @override
  void dispose() {
    _disposed = true;
    client.close();
    super.dispose();
  }
}

/// English for the client-side validation messages thrown as
/// [ArgumentError] (Hafs lock, surah/range/size), whose Arabic text is
/// the API contract. Unknown messages return '' so [messageFor] falls
/// back to the Arabic original instead of inventing a translation.
String localizedValidationMessageEn(String messageAr) {
  final range = RegExp(r'^نطاق آيات غير صالح: (\d+)–(\d+)$')
      .firstMatch(messageAr);
  if (range != null) {
    return 'Invalid ayah range: ${range.group(1)}–${range.group(2)}';
  }
  final end = RegExp(r'^نهاية النطاق \((\d+)\) تتجاوز آيات السورة \((\d+)\)\.$')
      .firstMatch(messageAr);
  if (end != null) {
    return 'The range end (${end.group(1)}) exceeds the surah\'s ayahs '
        '(${end.group(2)}).';
  }
  final known = messageAr.tr(AppLanguage.en);
  return known == messageAr ? '' : known;
}

/// Indonesian counterpart of [localizedValidationMessageEn].
String localizedValidationMessageId(String messageAr) {
  final range = RegExp(r'^نطاق آيات غير صالح: (\d+)–(\d+)$')
      .firstMatch(messageAr);
  if (range != null) {
    return 'Rentang ayat tidak valid: ${range.group(1)}–${range.group(2)}';
  }
  final end = RegExp(r'^نهاية النطاق \((\d+)\) تتجاوز آيات السورة \((\d+)\)\.$')
      .firstMatch(messageAr);
  if (end != null) {
    return 'Akhir rentang (${end.group(1)}) melebihi ayat surah '
        '(${end.group(2)}).';
  }
  final known = messageAr.tr(AppLanguage.id);
  return known == messageAr ? '' : known;
}
