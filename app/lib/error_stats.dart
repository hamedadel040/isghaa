// SPDX-License-Identifier: AGPL-3.0-or-later
// إحصاءات أخطاء شخصية محلية لتطبيق «إصغاء»: سجلّ ملحوظات تسميع
// على الجهاز فقط، مربوط بأنواع أخطاء التجويد القائمة
// (TajweedErrorType في tajweed.dart) ودروسها، بلا شبكة وبلا حساب
// وبلا مقارنة بأحد.
//
// مصادر السجلّ:
// - تقارير تحليل فعلية مكتملة من الباك إند (AnalysisJob في
//   analysis_client.dart) لرواية حفص فقط. النتيجة التجريبية
//   (fake) لا تُسجَّل أبدًا، ونتائج خادم التجربة لا تُسجَّل: أخطاؤه
//   بلا أكواد أنواع تجويد ولا آية لكل خطأ، فتسجيلها إحصاءً مخترعًا.
// - علامات يدوية يضيفها المستخدم بنفسه (نوع + سورة + آية).
//
// كل جلسة تحليل مسجلة تُحفظ حتى لو بلا ملحوظات، لأن اتجاه التحسن
// بلا مقام (آيات سُمِّعت) مضلّل: كثرة التدرب وحدها ترفع العدد.
// الاتجاه معدل ملحوظات التحليل لكل ١٠٠ آية مسمّعة، آخر ٣٠ يومًا
// مقابل الـ٣٠ قبلها، ولا يُعرض إلا بحد أدنى من الجلسات والآيات
// في كل فترة. العلامات اليدوية تدخل التوزيع ولا تدخل المعدل
// (لا مقام لها).
//
// لا ادعاء دقة هنا: ملحوظة التحليل قد تصيب وقد تخطئ، والملحوظة
// غير مؤكدة الإسناد (alignmentUncertain ليست false صراحة) تُحفظ
// موسومة وتُعدّ على حدة في العرض. كود نوع غير معروف بعد يُحفظ
// بكوده الخام ويُعرض بتسمية عامة بلا درس، كما في error_report.dart
// — لا يُخترع له اسم حكم.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'analysis_client.dart';
import 'local_store.dart' show AyahPosition;
import 'tajweed.dart';

/// طابع زمني بصيغة الحفظ وحدها: `tryParse` كان يطبّع تاريخًا
/// مستحيلًا (٢٠٢٦-٠٢-٣١ ← ٣ مارس) وإزاحة مستحيلة (+99:99)
/// فينزاح يوم ملحوظة/جلسة مستعادة لأسبوع آخر في الاتجاه
/// صامتًا. المستحيل يُرفض فيسقط العنصر وحده كأي تلف،
/// لا يُعاد تأريخه (كنمط volunteers/circles).
DateTime? _parseTimestamp(Object? raw) {
  if (raw is! String || raw.length > 64) return null;
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d{1,6})?)?(Z|[+-]\d{2}:?\d{2})?$',
  ).firstMatch(raw);
  if (match == null) return null;
  final parts = [for (var i = 1; i <= 5; i++) int.parse(match.group(i)!)];
  final second = int.parse(match.group(6) ?? '0');
  final probe = DateTime.utc(
    parts[0],
    parts[1],
    parts[2],
    parts[3],
    parts[4],
    second,
  );
  if (probe.year != parts[0] ||
      probe.month != parts[1] ||
      probe.day != parts[2] ||
      probe.hour != parts[3] ||
      probe.minute != parts[4] ||
      probe.second != second ||
      !_isRealUtcOffset(match.group(7))) {
    return null;
  }
  return DateTime.tryParse(raw);
}

bool _isRealUtcOffset(String? offset) {
  if (offset == null || offset == 'Z') return true;
  final sign = offset.startsWith('-') ? -1 : 1;
  final digits = offset.substring(1).replaceAll(':', '');
  final minutes =
      sign *
      (int.parse(digits.substring(0, 2)) * 60 + int.parse(digits.substring(2)));
  return int.parse(digits.substring(2)) <= 59 &&
      minutes >= -12 * 60 &&
      minutes <= 14 * 60;
}

/// مصدر ملحوظة مسجلة.
enum ErrorNoteSource {
  /// من تقرير تحليل فعلي مكتمل (حفص، غير تجريبي).
  analysis,

  /// أضافها المستخدم بنفسه.
  manual,
}

/// ملحوظة تسميع واحدة محفوظة محليًا.
class ErrorNoteRecord {
  const ErrorNoteRecord({
    required this.id,
    required this.code,
    required this.surah,
    required this.ayah,
    required this.source,
    required this.at,
    this.wordIndex,
    this.severity,
    this.uncertain = false,
    this.jobId,
  });

  /// معرف ثابت داخل السجلّ (للحذف الفردي ومنع التكرار).
  final String id;

  /// كود نوع الخطأ كما أرسله الباك إند أو اختاره المستخدم يدويًا.
  final String code;
  final int surah; // 1-114
  final int ayah; // داخل عدد آيات سورتها
  final int? wordIndex;

  /// low|medium|high كما أرسلها النموذج، أو null (يدوي/غير معروف).
  final String? severity;

  /// إسناد غير مؤكد: الباك إند لم يقل صراحة إن الإسناد مؤكد.
  final bool uncertain;
  final ErrorNoteSource source;
  final DateTime at;

  /// مهمة التحليل التي جاءت منها، أو null للعلامة اليدوية.
  final String? jobId;

  /// نوع معروف من أكواد التجويد القائمة، أو null لكود جديد.
  TajweedErrorType? get type => TajweedErrorType.fromCode(code);

  /// الدرس الذي يعالج هذا النوع، أو null لكود غير معروف.
  String? get lessonId => type?.lessonId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'code': code,
    'surah': surah,
    'ayah': ayah,
    if (wordIndex != null) 'wordIndex': wordIndex,
    if (severity != null) 'severity': severity,
    'uncertain': uncertain,
    'source': source.name,
    'at': at.toIso8601String(),
    if (jobId != null) 'jobId': jobId,
  };

  static final RegExp _codePattern = RegExp(r'^[a-z][a-z0-9_]{0,63}$');

  /// تحقق صارم: سجلّ مستعاد من نسخة احتياطية أو تالف لا يُدخل
  /// قيمًا شاذة إلى الإحصاءات؛ العنصر الفاسد يُسقَط وحده.
  static ErrorNoteRecord? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final code = json['code'];
    final surah = json['surah'];
    final ayah = json['ayah'];
    final source = ErrorNoteSource.values.asNameMap()[json['source']];
    final at = _parseTimestamp(json['at']);
    if (id is! String ||
        id.isEmpty ||
        id.length > 200 ||
        code is! String ||
        !_codePattern.hasMatch(code) ||
        surah is! int ||
        surah < 1 ||
        surah > 114 ||
        ayah is! int ||
        // آية خارج سورتها (٢٨٦ في سورة قصيرة من نسخة تالفة) موضع
        // مستحيل لا يدخل الإحصاءات.
        !AyahPosition.isValid(surah, ayah) ||
        source == null ||
        at == null ||
        at.year < 2000 ||
        at.year > 2100) {
      return null;
    }
    final wordIndex = json['wordIndex'];
    final severity = json['severity'];
    final jobId = json['jobId'];
    return ErrorNoteRecord(
      id: id,
      code: code,
      surah: surah,
      ayah: ayah,
      wordIndex: wordIndex is int && wordIndex >= 0 && wordIndex <= 10000
          ? wordIndex
          : null,
      severity: severity == 'low' || severity == 'medium' || severity == 'high'
          ? severity as String
          : null,
      uncertain: json['uncertain'] == true,
      source: source,
      at: at,
      jobId: jobId is String && jobId.isNotEmpty && jobId.length <= 200
          ? jobId
          : null,
    );
  }
}

/// جلسة تحليل مسجلة: مقام معدلات الاتجاه، وتُحفظ حتى بلا ملحوظات.
class AnalysisSessionRecord {
  const AnalysisSessionRecord({
    required this.jobId,
    required this.at,
    required this.surah,
    required this.ayahStart,
    required this.ayahEnd,
  });

  final String jobId;
  final DateTime at;
  final int surah;
  final int ayahStart;
  final int ayahEnd;

  int get ayahCount => ayahEnd - ayahStart + 1;

  Map<String, dynamic> toJson() => {
    'jobId': jobId,
    'at': at.toIso8601String(),
    'surah': surah,
    'ayahStart': ayahStart,
    'ayahEnd': ayahEnd,
  };

  static AnalysisSessionRecord? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final jobId = json['jobId'];
    final surah = json['surah'];
    final start = json['ayahStart'];
    final end = json['ayahEnd'];
    final at = _parseTimestamp(json['at']);
    if (jobId is! String ||
        jobId.isEmpty ||
        jobId.length > 200 ||
        surah is! int ||
        surah < 1 ||
        surah > 114 ||
        start is! int ||
        end is! int ||
        start < 1 ||
        end < start ||
        // نطاق يتجاوز سورتها ينفخ مقام المعدل بآيات غير موجودة.
        !AyahPosition.isValid(surah, end) ||
        at == null ||
        at.year < 2000 ||
        at.year > 2100) {
      return null;
    }
    return AnalysisSessionRecord(
      jobId: jobId,
      at: at,
      surah: surah,
      ayahStart: start,
      ayahEnd: end,
    );
  }
}

/// لماذا سُجّلت نتيجة تحليل في الإحصاءات أو لم تُسجَّل.
enum ErrorStatsRecordStatus {
  /// سُجّلت الجلسة وملحوظاتها (قد تكون صفر ملحوظات).
  recorded,

  /// المهمة نفسها مسجلة من قبل؛ لا تكرار.
  alreadyRecorded,

  /// نتيجة تجريبية من نموذج وهمي: لا تدخل إحصاءات شخصية أبدًا.
  experimentalIgnored,

  /// رواية غير حفص: التصحيح الآلي لحفص فقط.
  notHafs,

  /// مهمة غير مكتملة أو بلا تقرير/صدى طلب/نطاق صالح: لا يُبنى
  /// إحصاء على بيانات ناقصة.
  incomplete,
}

class ErrorStatsRecordOutcome {
  const ErrorStatsRecordOutcome({
    required this.status,
    this.addedNotes = 0,
    this.skippedNotes = 0,
  });

  final ErrorStatsRecordStatus status;

  /// ملحوظات أُضيفت فعلًا (لرسالة رحيمة في شاشة التسميع).
  final int addedNotes;

  /// ملحوظات في التقرير أُسقطت لموضع شاذ أو خارج نطاق التسميع.
  final int skippedNotes;

  bool get recorded => status == ErrorStatsRecordStatus.recorded;
}

/// سجلّ ملحوظات التسميع وجلسات التحليل، قابل للحفظ محليًا.
class ErrorStatsLog {
  ErrorStatsLog({
    List<ErrorNoteRecord>? records,
    List<AnalysisSessionRecord>? sessions,
    this.seq = 0,
  }) : records = records ?? [],
       sessions = sessions ?? [];

  final List<ErrorNoteRecord> records;
  final List<AnalysisSessionRecord> sessions;

  /// عدّاد معرفات العلامات اليدوية حتى لا تتصادم بعد الاستعادة.
  int seq;

  /// سقوف حجم التخزين المحلي. عند التجاوز تُحذف أقدم جلسة
  /// بملحوظاتها معًا حتى لا يبقى مقام بلا بسط فيبدو المعدل
  /// أفضل زورًا؛ والعلامات اليدوية تُحذف الأقدم أولًا.
  static const int maxRecords = 2000;
  static const int maxSessions = 1000;

  bool get isEmpty => records.isEmpty && sessions.isEmpty;

  bool hasSession(String jobId) => sessions.any((s) => s.jobId == jobId);

  /// يسجل مهمة تحليل مكتملة: الجلسة دائمًا (المقام) وملحوظاتها
  /// الصالحة الموضع. انظر [ErrorStatsRecordStatus] لقواعد الرفض.
  ErrorStatsRecordOutcome recordAnalysisJob(
    AnalysisJob job, {
    required DateTime now,
  }) {
    final report = job.report;
    if (job.status != AnalysisJobStatus.succeeded ||
        report == null ||
        job.jobId.isEmpty ||
        // معرف أطول من سقف قراءة السجلّ (مع لاحقة «#i» لكل
        // ملحوظة) كان يُحفظ ثم يختفي عند إعادة الفتح فيُسجَّل
        // من جديد؛ رفضه هنا أصدق من حفظ لا يصمد.
        job.jobId.length > 190) {
      return const ErrorStatsRecordOutcome(
        status: ErrorStatsRecordStatus.incomplete,
      );
    }
    if (report.isExperimental || report.errors.any((e) => e.isExperimental)) {
      return const ErrorStatsRecordOutcome(
        status: ErrorStatsRecordStatus.experimentalIgnored,
      );
    }
    final request = job.request;
    if (request == null) {
      return const ErrorStatsRecordOutcome(
        status: ErrorStatsRecordStatus.incomplete,
      );
    }
    if (request.riwaya != 'hafs') {
      return const ErrorStatsRecordOutcome(
        status: ErrorStatsRecordStatus.notHafs,
      );
    }
    if (request.surah < 1 ||
        request.surah > 114 ||
        request.ayahStart < 1 ||
        request.ayahEnd < request.ayahStart ||
        !AyahPosition.isValid(request.surah, request.ayahEnd)) {
      return const ErrorStatsRecordOutcome(
        status: ErrorStatsRecordStatus.incomplete,
      );
    }
    if (hasSession(job.jobId)) {
      return const ErrorStatsRecordOutcome(
        status: ErrorStatsRecordStatus.alreadyRecorded,
      );
    }
    // ساعة خادم شاذة لا تُبنى عليها إحصاءات: اكتمال مستقبلي
    // بعيد كان يُقصى من كل فترة واتجاه حتى يحين، واكتمال خارج
    // نطاق قراءة السجلّ (قبل ٢٠٠٠/بعد ٢١٠٠) كان يختفي عند
    // إعادة الفتح. القريب ضمن سماح اختلاف الساعة يبقى كما هو،
    // والقديم المشروع (استئناف متابعة) يبقى بتاريخه.
    final finishedAt = job.finishedAt;
    final at =
        finishedAt == null ||
            finishedAt.isAfter(now.add(kErrorStatsFutureTolerance)) ||
            finishedAt.year < 2000 ||
            finishedAt.year > 2100
        ? now
        : finishedAt;
    var added = 0;
    var skipped = 0;
    for (var i = 0; i < report.errors.length; i++) {
      final error = report.errors[i];
      // سورة الملحوظة من عقدها الموسع إن وُجدت، وإلا سورة الطلب.
      // ملحوظة خارج نطاق الآيات المسمّعة فعلًا (سورة أخرى أو آية
      // قبل البداية/بعد النهاية) لا يمكن أن تكون من هذه التلاوة:
      // تُسقَط وحدها لا الجلسة كلها، حتى لا تنفخ بسط المعدل
      // بلا مقام يقابلها أو تُنسب لسورة لم تُسمَّع.
      final surah = error.surah ?? request.surah;
      if (surah != request.surah ||
          error.ayah < request.ayahStart ||
          error.ayah > request.ayahEnd ||
          !ErrorNoteRecord._codePattern.hasMatch(error.effectiveCode)) {
        skipped++;
        continue;
      }
      records.add(
        ErrorNoteRecord(
          id: '${job.jobId}#$i',
          // كود الحكم نفسه لا فئة المكتبة العامة، حتى تتجمع
          // الإحصاءات على الحكم وتُربط بدرسه.
          code: error.effectiveCode,
          surah: surah,
          ayah: error.ayah,
          wordIndex:
              error.wordIndex != null &&
                  error.wordIndex! >= 0 &&
                  error.wordIndex! <= 10000
              ? error.wordIndex
              : null,
          severity:
              error.severity == 'low' ||
                  error.severity == 'medium' ||
                  error.severity == 'high'
              ? error.severity
              : null,
          // المجهول غير مؤكد: لا يُعامل كيقين في أي عرض.
          uncertain: error.alignmentUncertain != false,
          source: ErrorNoteSource.analysis,
          at: at,
          jobId: job.jobId,
        ),
      );
      added++;
    }
    sessions.add(
      AnalysisSessionRecord(
        jobId: job.jobId,
        at: at,
        surah: request.surah,
        ayahStart: request.ayahStart,
        ayahEnd: request.ayahEnd,
      ),
    );
    _prune();
    return ErrorStatsRecordOutcome(
      status: ErrorStatsRecordStatus.recorded,
      addedNotes: added,
      skippedNotes: skipped,
    );
  }

  /// علامة يدوية من المستخدم نفسه. النوع من أكواد التجويد القائمة
  /// فقط (الواجهة تختار منها)، والموضع داخل المصحف.
  ErrorNoteRecord addManual({
    required TajweedErrorType type,
    required int surah,
    required int ayah,
    required DateTime now,
  }) {
    if (surah < 1 || surah > 114) {
      throw ArgumentError.value(surah, 'surah', 'السورة بين ١ و١١٤');
    }
    if (!AyahPosition.isValid(surah, ayah)) {
      throw ArgumentError.value(
        ayah,
        'ayah',
        'الآية بين ١ و${AyahPosition.ayahCounts[surah - 1]} في هذه السورة',
      );
    }
    seq++;
    final record = ErrorNoteRecord(
      id: 'manual-$seq-${now.microsecondsSinceEpoch}',
      code: type.code,
      surah: surah,
      ayah: ayah,
      source: ErrorNoteSource.manual,
      at: now,
    );
    records.add(record);
    _prune();
    return record;
  }

  /// حذف ملحوظة واحدة بمعرفها؛ يعيد هل وُجدت فعلًا.
  bool removeRecord(String id) {
    final before = records.length;
    records.removeWhere((r) => r.id == id);
    return records.length != before;
  }

  void clear() {
    records.clear();
    sessions.clear();
  }

  void _prune() {
    while (sessions.length > maxSessions) {
      _dropOldestSession();
    }
    while (records.length > maxRecords) {
      // الأقدم أولًا بين علامة يدوية وجلسة لها ملحوظات: جلسة بلا
      // ملحوظات مقامُ اتجاهٍ صافٍ، فلا تُحذف لمجرد أن العلامات
      // اليدوية تجاوزت السقف، وإلا ضاع المقام وبقي البسط.
      var oldestManual = -1;
      for (var i = 0; i < records.length; i++) {
        if (records[i].source == ErrorNoteSource.manual &&
            (oldestManual < 0 ||
                records[i].at.isBefore(records[oldestManual].at))) {
          oldestManual = i;
        }
      }
      final jobsWithNotes = {
        for (final r in records)
          if (r.jobId != null) r.jobId,
      };
      var oldestSession = -1;
      for (var i = 0; i < sessions.length; i++) {
        if (jobsWithNotes.contains(sessions[i].jobId) &&
            (oldestSession < 0 ||
                sessions[i].at.isBefore(sessions[oldestSession].at))) {
          oldestSession = i;
        }
      }
      if (oldestManual >= 0 &&
          (oldestSession < 0 ||
              !records[oldestManual].at.isAfter(sessions[oldestSession].at))) {
        records.removeAt(oldestManual);
      } else if (oldestSession >= 0) {
        _dropSessionAt(oldestSession);
      } else {
        // ملحوظات تحليل يتيمة بلا جلسة (استعادة جزئية): الأقدم أولًا.
        var oldest = 0;
        for (var i = 1; i < records.length; i++) {
          if (records[i].at.isBefore(records[oldest].at)) oldest = i;
        }
        records.removeAt(oldest);
      }
    }
  }

  void _dropOldestSession() {
    var oldest = 0;
    for (var i = 1; i < sessions.length; i++) {
      if (sessions[i].at.isBefore(sessions[oldest].at)) oldest = i;
    }
    _dropSessionAt(oldest);
  }

  void _dropSessionAt(int index) {
    final dropped = sessions.removeAt(index);
    records.removeWhere((r) => r.jobId == dropped.jobId);
  }

  String encode() => jsonEncode({
    'v': 1,
    'seq': seq,
    'records': [for (final r in records) r.toJson()],
    'sessions': [for (final s in sessions) s.toJson()],
  });

  static ErrorStatsLog decode(String? raw) {
    if (raw == null || raw.isEmpty) return ErrorStatsLog();
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic> || json['v'] != 1) {
        return ErrorStatsLog();
      }
      final seenIds = <String>{};
      final records = <ErrorNoteRecord>[];
      final rawRecords = json['records'];
      if (rawRecords is List) {
        // الأحدث في الذيل (الإضافة زمنية): قصّ الرأس كان يُسقط
        // أحدث الملحوظات من نسخة متضخمة ويُبقي الأقدم، عكس
        // _prune الذي يحذف الأقدم أولًا.
        final tail = rawRecords.length > maxRecords * 2
            ? rawRecords.sublist(rawRecords.length - maxRecords * 2)
            : rawRecords;
        for (final entry in tail) {
          final record = ErrorNoteRecord.fromJson(entry);
          if (record != null && seenIds.add(record.id)) records.add(record);
        }
      }
      final seenJobs = <String>{};
      final sessions = <AnalysisSessionRecord>[];
      final rawSessions = json['sessions'];
      if (rawSessions is List) {
        final tail = rawSessions.length > maxSessions * 2
            ? rawSessions.sublist(rawSessions.length - maxSessions * 2)
            : rawSessions;
        for (final entry in tail) {
          final session = AnalysisSessionRecord.fromJson(entry);
          if (session != null && seenJobs.add(session.jobId)) {
            sessions.add(session);
          }
        }
      }
      final seq = json['seq'];
      final log = ErrorStatsLog(
        records: records,
        sessions: sessions,
        seq: seq is int && seq >= 0 ? seq : 0,
      );
      log._prune();
      return log;
    } catch (_) {
      // بيانات محلية تالفة يجب ألا تمنع فتح الإحصاءات.
      return ErrorStatsLog();
    }
  }
}

/// واجهة تخزين سجلّ الإحصاءات (نفس نمط TajweedProgressStore).
abstract interface class ErrorStatsStore {
  Future<ErrorStatsLog> load();
  Future<void> save(ErrorStatsLog log);
}

/// تخزين دائم محلي عبر SharedPreferences، بلا حساب وبلا شبكة.
/// المفتاح مسجل في kLocalDataRegistry (settings.dart) فيدخل
/// النسخة الاحتياطية المشفرة ويشمله الحذف الشامل.
class SharedPrefsErrorStatsStore implements ErrorStatsStore {
  static const String key = 'isghaa.error_stats.v1';

  @override
  Future<ErrorStatsLog> load() async {
    final prefs = await SharedPreferences.getInstance();
    return ErrorStatsLog.decode(safePrefsString(prefs, key));
  }

  @override
  Future<void> save(ErrorStatsLog log) async {
    final prefs = await SharedPreferences.getInstance();
    // false = لم تصل القرص: تُرمى فتتراجع صفحة الإحصاءات
    // للحالة المحفوظة وتعلن الفشل، ولا تُسجَّل جلسة تحليل
    // كمحفوظة وهي ليست على القرص.
    if (!await prefs.setString(key, log.encode())) {
      throw StateError('error stats save failed');
    }
  }
}

/// تخزين في الذاكرة للاختبارات والمعاينة.
class MemoryErrorStatsStore implements ErrorStatsStore {
  MemoryErrorStatsStore([ErrorStatsLog? initial])
    : _log = initial ?? ErrorStatsLog();

  ErrorStatsLog _log;
  int saveCount = 0;

  @override
  Future<ErrorStatsLog> load() async => ErrorStatsLog.decode(_log.encode());

  @override
  Future<void> save(ErrorStatsLog log) async {
    saveCount++;
    _log = ErrorStatsLog.decode(log.encode());
  }
}

/// يسجل مهمة تحليل في المخزن إن استحقت، ويحفظ فقط عند تغيير فعلي.
Future<ErrorStatsRecordOutcome> recordAnalysisJobToStore(
  ErrorStatsStore store,
  AnalysisJob job, {
  required DateTime now,
}) async {
  final log = await store.load();
  final outcome = log.recordAnalysisJob(job, now: now);
  if (outcome.recorded) await store.save(log);
  return outcome;
}

// --- تجميع الإحصاءات ---

/// توزيع نوع خطأ واحد داخل فترة.
class ErrorTypeStat {
  const ErrorTypeStat({
    required this.code,
    required this.total,
    required this.analysis,
    required this.manual,
    required this.uncertain,
    required this.lastAt,
  });

  final String code;
  final int total;
  final int analysis;
  final int manual;
  final int uncertain;
  final DateTime lastAt;

  TajweedErrorType? get type => TajweedErrorType.fromCode(code);
  String? get lessonId => type?.lessonId;
}

/// توزيع سورة واحدة داخل فترة.
class ErrorSurahStat {
  const ErrorSurahStat({
    required this.surah,
    required this.notes,
    required this.analysisNotes,
    required this.sessions,
    required this.ayahsRecited,
  });

  final int surah;

  /// كل الملحوظات في السورة (تحليل + يدوي) للعرض.
  final int notes;

  /// ملحوظات التحليل وحدها: بسط المعدل، فاليدوية بلا مقام.
  final int analysisNotes;

  /// جلسات تحليل في هذه السورة داخل الفترة (المقام).
  final int sessions;
  final int ayahsRecited;

  /// ملحوظات تحليل لكل ١٠٠ آية مسمّعة، أو null بلا جلسات
  /// (علامات يدوية فقط) فلا يُخترع معدل، واليدوية لا تنفخه.
  double? get notesPer100Ayahs =>
      ayahsRecited == 0 ? null : analysisNotes * 100 / ayahsRecited;
}

/// أسبوع واحد من آخر الأسابيع (توزيع زمني).
class ErrorWeekStat {
  const ErrorWeekStat({
    required this.start,
    required this.end,
    required this.analysisNotes,
    required this.manualNotes,
    required this.sessions,
  });

  /// أول يوم في الأسبوع (تاريخ محلي بلا وقت).
  final DateTime start;

  /// آخر يوم شاملًا.
  final DateTime end;
  final int analysisNotes;
  final int manualNotes;
  final int sessions;

  int get totalNotes => analysisNotes + manualNotes;
}

/// اتجاه معدل الملحوظات: آخر ٣٠ يومًا مقابل الـ٣٠ قبلها.
enum ErrorTrendDirection {
  /// بيانات غير كافية في إحدى الفترتين؛ لا حكم.
  notEnoughData,

  /// المعدل انخفض بوضوح.
  fewerNotes,

  /// المعدل قريب من السابق.
  steady,

  /// المعدل ارتفع؛ قد يعني مقاطع أصعب أو تدربًا أكثر، لا لوم.
  moreNotes,
}

class ErrorTrend {
  const ErrorTrend({
    required this.direction,
    required this.currentRate,
    required this.previousRate,
    required this.currentSessions,
    required this.previousSessions,
    required this.currentAyahs,
    required this.previousAyahs,
  });

  final ErrorTrendDirection direction;

  /// ملحوظات تحليل لكل ١٠٠ آية مسمّعة؛ null عند نقص البيانات.
  final double? currentRate;
  final double? previousRate;
  final int currentSessions;
  final int previousSessions;
  final int currentAyahs;
  final int previousAyahs;
}

/// ملخص إحصاءات جاهز للعرض لفترة مختارة.
class ErrorStatsSummary {
  const ErrorStatsSummary({
    required this.totalNotes,
    required this.analysisNotes,
    required this.manualNotes,
    required this.uncertainNotes,
    required this.sessions,
    required this.ayahsRecited,
    required this.byType,
    required this.bySurah,
    required this.weeks,
    required this.trend,
    required this.recent,
  });

  /// أعداد الفترة المختارة ([periodDays] أو الكل).
  final int totalNotes;
  final int analysisNotes;
  final int manualNotes;
  final int uncertainNotes;
  final int sessions;
  final int ayahsRecited;

  /// مرتبة بالأكثر تكرارًا ثم الأحدث.
  final List<ErrorTypeStat> byType;

  /// مرتبة بالأكثر ملحوظات ثم رقم السورة.
  final List<ErrorSurahStat> bySurah;

  /// آخر ٨ أسابيع، الأقدم أولًا.
  final List<ErrorWeekStat> weeks;
  final ErrorTrend trend;

  /// أحدث الملحوظات في الفترة (حتى ٢٠)، الأحدث أولًا.
  final List<ErrorNoteRecord> recent;

  List<ErrorTypeStat> get mostFrequent => byType.take(3).toList();
}

/// أدنى بيانات لعرض اتجاه: جلسات وآيات في كل فترة من الفترتين.
const int kErrorTrendMinSessions = 3;
const int kErrorTrendMinAyahs = 20;

/// نسبة تغير المعدل التي تُعد اتجاهًا واضحًا لا ضجيجًا.
const double kErrorTrendChangeRatio = 0.15;

/// سماح اختلاف ساعة الجهاز: تاريخ مستقبلي قريب يُحسب ضمن
/// الأحدث، أما البعيد (نسخة مستعادة بساعة شاذة) فلا يدخل
/// فترة ولا اتجاهًا ولا أسبوعًا حتى يحين وقته فعلًا، ويظهر
/// في «كل الوقت» فقط حيث يمكن حذفه.
const Duration kErrorStatsFutureTolerance = Duration(days: 1);

/// يبني ملخص الإحصاءات. [periodDays] null يعني كل الوقت؛ وإلا
/// آخر [periodDays] يومًا من [now] (المستقبل القريب من اختلاف
/// ساعة جهاز مستعاد يُحسب ضمن الأحدث لا يُسقَط).
ErrorStatsSummary buildErrorStatsSummary(
  ErrorStatsLog log, {
  required DateTime now,
  int? periodDays,
}) {
  final start = periodDays == null
      ? null
      : now.subtract(Duration(days: periodDays));
  final futureLimit = now.add(kErrorStatsFutureTolerance);
  bool inPeriod(DateTime at) =>
      start == null || (!at.isBefore(start) && !at.isAfter(futureLimit));

  final records = [
    for (final r in log.records)
      if (inPeriod(r.at)) r,
  ];
  final sessions = [
    for (final s in log.sessions)
      if (inPeriod(s.at)) s,
  ];

  // توزيع النوع.
  final typeAcc = <String, ({int a, int m, int u, DateTime last})>{};
  for (final r in records) {
    final prev = typeAcc[r.code];
    typeAcc[r.code] = (
      a: (prev?.a ?? 0) + (r.source == ErrorNoteSource.analysis ? 1 : 0),
      m: (prev?.m ?? 0) + (r.source == ErrorNoteSource.manual ? 1 : 0),
      u: (prev?.u ?? 0) + (r.uncertain ? 1 : 0),
      last: prev == null || r.at.isAfter(prev.last) ? r.at : prev.last,
    );
  }
  final byType =
      [
        for (final e in typeAcc.entries)
          ErrorTypeStat(
            code: e.key,
            total: e.value.a + e.value.m,
            analysis: e.value.a,
            manual: e.value.m,
            uncertain: e.value.u,
            lastAt: e.value.last,
          ),
      ]..sort((a, b) {
        final byTotal = b.total.compareTo(a.total);
        return byTotal != 0 ? byTotal : b.lastAt.compareTo(a.lastAt);
      });

  // توزيع السورة: ملحوظاتها وجلساتها وآياتها المسمّعة.
  final surahNotes = <int, int>{};
  final surahAnalysisNotes = <int, int>{};
  for (final r in records) {
    surahNotes[r.surah] = (surahNotes[r.surah] ?? 0) + 1;
    if (r.source == ErrorNoteSource.analysis) {
      surahAnalysisNotes[r.surah] = (surahAnalysisNotes[r.surah] ?? 0) + 1;
    }
  }
  final surahSessions = <int, int>{};
  final surahAyahs = <int, int>{};
  for (final s in sessions) {
    surahSessions[s.surah] = (surahSessions[s.surah] ?? 0) + 1;
    surahAyahs[s.surah] = (surahAyahs[s.surah] ?? 0) + s.ayahCount;
  }
  final bySurah =
      [
        for (final surah in {...surahNotes.keys, ...surahSessions.keys})
          ErrorSurahStat(
            surah: surah,
            notes: surahNotes[surah] ?? 0,
            analysisNotes: surahAnalysisNotes[surah] ?? 0,
            sessions: surahSessions[surah] ?? 0,
            ayahsRecited: surahAyahs[surah] ?? 0,
          ),
      ]..sort((a, b) {
        final byNotes = b.notes.compareTo(a.notes);
        return byNotes != 0 ? byNotes : a.surah.compareTo(b.surah);
      });

  final recent = [...records]..sort((a, b) => b.at.compareTo(a.at));

  return ErrorStatsSummary(
    totalNotes: records.length,
    analysisNotes: records
        .where((r) => r.source == ErrorNoteSource.analysis)
        .length,
    manualNotes: records
        .where((r) => r.source == ErrorNoteSource.manual)
        .length,
    uncertainNotes: records.where((r) => r.uncertain).length,
    sessions: sessions.length,
    ayahsRecited: sessions.fold(0, (sum, s) => sum + s.ayahCount),
    byType: byType,
    bySurah: bySurah,
    weeks: _weeks(log, now),
    trend: _trend(log, now),
    recent: recent.take(20).toList(),
  );
}

List<ErrorWeekStat> _weeks(ErrorStatsLog log, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  return [
    for (var i = 7; i >= 0; i--)
      () {
        // أيام تقويمية لا مدد ٢٤ ساعة: طرح Duration من منتصف
        // ليل محلي عبر انتقال التوقيت الصيفي يزيح البداية إلى
        // ٢٣:٠٠ من اليوم السابق، فيُحسب مساؤه داخل الأسبوع
        // ويُعرض تاريخ نهاية قبل يومه (نفس درس wird.dart).
        final start = DateTime(today.year, today.month, today.day - 7 * i - 6);
        final endExclusive = DateTime(start.year, start.month, start.day + 7);
        // الأسبوع الأخير سقفه سماح اختلاف الساعة فقط: مستقبل
        // قريب يُحسب ضمن الأحدث، وبعيد لا يلوث الأسبوع الحالي.
        final futureLimit = now.add(kErrorStatsFutureTolerance);
        bool inWeek(DateTime at) =>
            !at.isBefore(start) &&
            (i == 0 ? !at.isAfter(futureLimit) : at.isBefore(endExclusive));
        return ErrorWeekStat(
          start: start,
          end: DateTime(start.year, start.month, start.day + 6),
          analysisNotes: log.records
              .where(
                (r) => r.source == ErrorNoteSource.analysis && inWeek(r.at),
              )
              .length,
          manualNotes: log.records
              .where((r) => r.source == ErrorNoteSource.manual && inWeek(r.at))
              .length,
          sessions: log.sessions.where((s) => inWeek(s.at)).length,
        );
      }(),
  ];
}

ErrorTrend _trend(ErrorStatsLog log, DateTime now) {
  final currentStart = now.subtract(const Duration(days: 30));
  final previousStart = now.subtract(const Duration(days: 60));
  final futureLimit = now.add(kErrorStatsFutureTolerance);
  bool inCurrent(DateTime at) =>
      !at.isBefore(currentStart) && !at.isAfter(futureLimit);
  bool inPrevious(DateTime at) =>
      !at.isBefore(previousStart) && at.isBefore(currentStart);

  int notes(bool Function(DateTime) window) => log.records
      .where((r) => r.source == ErrorNoteSource.analysis && window(r.at))
      .length;
  int sessionCount(bool Function(DateTime) window) =>
      log.sessions.where((s) => window(s.at)).length;
  int ayahs(bool Function(DateTime) window) => log.sessions
      .where((s) => window(s.at))
      .fold(0, (sum, s) => sum + s.ayahCount);

  final currentSessions = sessionCount(inCurrent);
  final previousSessions = sessionCount(inPrevious);
  final currentAyahs = ayahs(inCurrent);
  final previousAyahs = ayahs(inPrevious);
  final enough =
      currentSessions >= kErrorTrendMinSessions &&
      previousSessions >= kErrorTrendMinSessions &&
      currentAyahs >= kErrorTrendMinAyahs &&
      previousAyahs >= kErrorTrendMinAyahs;
  if (!enough) {
    return ErrorTrend(
      direction: ErrorTrendDirection.notEnoughData,
      currentRate: null,
      previousRate: null,
      currentSessions: currentSessions,
      previousSessions: previousSessions,
      currentAyahs: currentAyahs,
      previousAyahs: previousAyahs,
    );
  }
  final currentRate = notes(inCurrent) * 100 / currentAyahs;
  final previousRate = notes(inPrevious) * 100 / previousAyahs;
  final ErrorTrendDirection direction;
  if (previousRate == 0) {
    direction = currentRate == 0
        ? ErrorTrendDirection.steady
        : ErrorTrendDirection.moreNotes;
  } else {
    final change = (currentRate - previousRate) / previousRate;
    direction = change <= -kErrorTrendChangeRatio
        ? ErrorTrendDirection.fewerNotes
        : change >= kErrorTrendChangeRatio
        ? ErrorTrendDirection.moreNotes
        : ErrorTrendDirection.steady;
  }
  return ErrorTrend(
    direction: direction,
    currentRate: currentRate,
    previousRate: previousRate,
    currentSessions: currentSessions,
    previousSessions: previousSessions,
    currentAyahs: currentAyahs,
    previousAyahs: previousAyahs,
  );
}
