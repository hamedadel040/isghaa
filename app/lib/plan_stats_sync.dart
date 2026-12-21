// SPDX-License-Identifier: AGPL-3.0-or-later
/// توسيع مزامنة التقدم: خطة الحفظ وإحصاءات نشاط آمنة (دمج نقي
/// ومنفذ محلي؛ المحرك والمحوّل البعيد في progress_sync.dart).
///
/// ما يُزامَن هنا بالضبط، وما لا يُزامَن أبدًا:
/// - خطة الحفظ (إعداداتها ونطاقاتها وأحداث إنجازها وحالة تكييفها
///   وأيام راحتها) بعد تنقية إلزامية: إشارات تسميع AI
///   (`aiSignals`، وفيها معرّفات طلبات تحليل) لا تغادر الجهاز
///   أبدًا، ومصدر آخر تعديل تكيفي (`lastSource`) يُحذف تقليلًا
///   للبيانات. عند كتابة خطة مدمجة محليًا تُعاد إشارات الجهاز
///   نفسه كما هي، فلا تمسحها المزامنة.
/// - إحصاءات آمنة = مجمّعات يومية فقط من سجل النشاط المحلي
///   (تاريخ + نوع نشاط + عدّات آيات/جلسات/دقائق). لا ملحوظات
///   أخطاء ولا آيات أخطأ فيها المستخدم ولا جلسات تحليل ولا
///   صوت: تلك طبقة `error_stats.dart` وتبقى محلية دائمًا،
///   لأنها أدقّ حساسية ولا حاجة لمزامنتها لاستمرار التقدم.
///   إحصاءات خطة الحفظ المشتقة (أحداثها ونطاقاتها) تسافر مع
///   الخطة نفسها ولا تُنسخ هنا حتى لا تُحسب مرتين.
/// - العائلة وإعدادات التطبيق والأذكار والورد والتسجيلات خارج
///   النطاق كما كانت. أحداث الاختبارات والأذكار في سجل النشاط
///   محلية فقط: لا تدخل لقطة المزامنة (قيد kind خادميًا لا
///   يعرفهما أصلًا) وتبقى في `preserved`، وصفّ بعيد بهما يُرفض.
///
/// حدود معلنة:
/// - المرحلة الموسّعة لاحقة للأساسية ومستقلة الفشل عنها: إن
///   غابت جداولها خادميًا (هجرة لم تُطبق) أو فسدت الخطة محليًا
///   تنجح مزامنة العلامات/الموضع وتُعلن الواجهة تعذّر الخطة/
///   الإحصاءات صراحة، ولا يُدّعى نجاح كامل.
/// - نطاقات الخطة تتحد ولا تُحذف بالمزامنة (لا حذف نطاق في
///   التطبيق أصلًا؛ إلغاء تعليم آية محفوظة لا يصغّر نطاقًا).
///   حذف الخطة كلها محليًا ينتشر فقط إن لم تتغير خادميًا عن
///   قاعدة آخر مزامنة؛ حذف مقابل تعديل = التعديل يفوز بلا فقدان.
/// - عدّات الإحصاءات لا تتضخم أبدًا: غيّرهما الطرفان في اليوم
///   نفسه فيؤخذ الأكبر لا المجموع، فقد تُنقص إضافة أصغر من جهاز
///   ثانٍ في اليوم نفسه. أمان العدّ قبل دقّته، وإعادة المحاولة
///   بعد فشل حفظ القاعدة لا تضاعف شيئًا.
/// - نافذة الإحصاءات المُزامَنة: آخر ١٠٩٥ يومًا وبسقف ٥٠٠٠
///   صف يومي؛ الأقدم يبقى محليًا فقط. خطة تتجاوز ٤MB قانونيًا
///   لا تُزامَن (تُعلن) وتبقى محلية كاملة.
/// - لم تُختبر ضد Supabase حي؛ جداولها في هجرة غير مطبقة بعد
///   (supabase/migrations) والاختبارات وهمية بالكامل.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'hifz_plan.dart';
import 'safe_prefs.dart';
import 'stats.dart';

/// سقف حجم خطة قانونية قابلة للمزامنة (بايتات UTF-8).
const int kPlanSyncMaxBytes = 4 * 1024 * 1024;

/// نافذة أيام الإحصاءات المُزامَنة وسقف صفوفها اليومية.
const int kSafeStatsWindowDays = 1095;
const int kSafeStatsMaxRows = 5000;

/// سقوف عدّات اليوم الواحد، مطابقة لقيود `stats_daily` خادميًا
/// ولحدود [StatsEvent.fromJson] محليًا.
const int kSafeStatsMaxAyahsPerDay = 100000;
const int kSafeStatsMaxCountPerDay = 10000;
const int kSafeStatsMaxMinutesPerDay = 100000;

String _formatDate(DateTime date) {
  final d = DateTime.utc(date.year, date.month, date.day);
  final month = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '${d.year.toString().padLeft(4, '0')}-$month-$day';
}

DateTime? _parseDate(Object? raw) {
  if (raw is! String || raw.length != 10) return null;
  final parts = raw.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return date;
}

bool _keysWithin(Map<String, dynamic> json, Set<String> allowed) =>
    json.keys.every(allowed.contains);

/// لقطة خطة منقّاة وقانونية: بلا إشارات AI وبلا مصدر تعديل،
/// نطاقاتها مرتبة وأحداثها مرتبة، فالمساواة نصية حتمية.
/// أي مفتاح مجهول (إصدار مستقبلي) يرفض اللقطة كاملة بدل
/// إسقاطه صمتًا ثم إعادة دفع خطة ناقصة فوق الأصل.
class HifzPlanSyncSnapshot {
  HifzPlanSyncSnapshot._({
    required this.settings,
    required this.startDate,
    required this.chunks,
    required this.events,
    required this.adaptive,
  }) : canonical = jsonEncode({
         'v': 1,
         'settings': settings.toJson(),
         'startDate': _formatDate(startDate),
         'chunks': [for (final c in chunks) c.toJson()],
         'events': [for (final e in events) e.toJson()],
         'adaptive': adaptive.toJson(),
       });

  final HifzSettings settings;
  final DateTime startDate;
  final List<HifzChunk> chunks;
  final List<HifzEvent> events;

  /// حالة التكييف بلا `lastAdjustmentSource` دائمًا.
  final HifzAdaptiveState adaptive;

  /// الترميز القانوني الوحيد الذي يُدفع ويُحفظ قاعدةً ويُقارن.
  final String canonical;

  int get canonicalBytes => utf8.encode(canonical).length;
  bool get isTooLarge => canonicalBytes > kPlanSyncMaxBytes;

  Map<String, dynamic> toJson() =>
      jsonDecode(canonical) as Map<String, dynamic>;

  /// بصمة خفيفة لرصد وقت تغيّر الخطة محليًا (حسم تعارض إعدادات
  /// فقط، لا أمان فيها ولا تُعرض).
  String get observationHash {
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(canonical)) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash.toRadixString(16);
  }

  factory HifzPlanSyncSnapshot.fromParts({
    required HifzSettings settings,
    required DateTime startDate,
    required List<HifzChunk> chunks,
    required List<HifzEvent> events,
    required HifzAdaptiveState adaptive,
  }) {
    final sortedChunks = [...chunks]
      ..sort((a, b) => a.startGlobal.compareTo(b.startGlobal));
    final sortedEvents = [...events]
      ..sort((a, b) {
        final byDate = a.date.compareTo(b.date);
        if (byDate != 0) return byDate;
        final byChunk = a.chunkStartGlobal.compareTo(b.chunkStartGlobal);
        if (byChunk != 0) return byChunk;
        return a.kind.index.compareTo(b.kind.index);
      });
    // أيام الراحة بسقف قراءة JSON نفسه (٣٦٦٠) وبأحدثها: اتحاد
    // جهازين عند السقف كان ينتج لقطة مدمجة ترفضها قراءة الخطة
    // وقاعدة المزامنة معًا فتضيع الخطة عند إعادة الفتح.
    final sortedRest = adaptive.restDays.toSet().toList()..sort();
    final cappedRest = sortedRest.length <= 3660
        ? sortedRest
        : sortedRest.sublist(sortedRest.length - 3660);
    return HifzPlanSyncSnapshot._(
      settings: settings,
      startDate: DateTime.utc(startDate.year, startDate.month, startDate.day),
      chunks: List.unmodifiable(sortedChunks),
      events: List.unmodifiable(sortedEvents),
      adaptive: HifzAdaptiveState(
        enabled: adaptive.enabled,
        level: adaptive.level,
        restDays: List.unmodifiable(cappedRest),
        lastAdjustmentKind: adaptive.lastAdjustmentKind,
        lastAdjustmentOn: adaptive.lastAdjustmentOn,
      ),
    );
  }

  /// فك صارم من JSON خطة (محلي أو خادمي): تنقية إشارات AI
  /// ومصدر التعديل، ورفض أي مفتاح مجهول أو انحراف. التحقق
  /// الدلالي الكامل بقواعد الخطة نفسها ([HifzPlan.isValidJson]).
  static HifzPlanSyncSnapshot? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    if (!_keysWithin(raw, const {
      'v',
      'settings',
      'startDate',
      'chunks',
      'events',
      'adaptive',
      'aiSignals',
    })) {
      return null;
    }
    if (raw['v'] != 1) return null;
    final settingsRaw = raw['settings'];
    if (settingsRaw is! Map<String, dynamic> ||
        !_keysWithin(settingsRaw, const {
          'mode',
          'amountPerDay',
          'sabqiDays',
          'manzilCycleDays',
          'start',
          'direction',
        })) {
      return null;
    }
    final startRaw = settingsRaw['start'];
    if (startRaw is! Map<String, dynamic> ||
        !_keysWithin(startRaw, const {'surah', 'ayah'})) {
      return null;
    }
    final chunksRaw = raw['chunks'];
    final eventsRaw = raw['events'];
    if (chunksRaw is! List || eventsRaw is! List) return null;
    for (final entry in chunksRaw) {
      if (entry is! Map<String, dynamic> ||
          !_keysWithin(entry, const {
            's',
            'e',
            'learned',
            'interval',
            'ease',
            'reps',
            'lapses',
            'due',
            'reviewed',
          })) {
        return null;
      }
    }
    for (final entry in eventsRaw) {
      if (entry is! Map<String, dynamic> ||
          !_keysWithin(entry, const {'date', 'chunk', 'kind', 'outcome'})) {
        return null;
      }
    }
    final adaptiveRaw = raw['adaptive'];
    if (adaptiveRaw != null &&
        (adaptiveRaw is! Map<String, dynamic> ||
            !_keysWithin(adaptiveRaw, const {
              'enabled',
              'level',
              'restDays',
              'lastKind',
              'lastOn',
              'lastSource',
            }))) {
      return null;
    }
    // إشارات AI تُتحقق شكليًا ثم تُسقط: وجودها تالفًا يعني خطة
    // محلية تالفة لا تُزامَن، وسليمةً لا تغادر الجهاز أبدًا.
    final signalsRaw = raw['aiSignals'];
    if (signalsRaw != null) {
      if (signalsRaw is! List || signalsRaw.length > 366) return null;
      for (final entry in signalsRaw) {
        if (HifzAiSignal.fromJson(entry) == null) return null;
      }
    }
    if (!HifzPlan.isValidJson(raw)) return null;
    final settings = HifzSettings.fromJson(settingsRaw);
    final startDate = _parseDate(raw['startDate']);
    if (settings == null || startDate == null) return null;
    final chunks = <HifzChunk>[];
    for (final entry in chunksRaw) {
      final chunk = HifzChunk.fromJson(entry);
      if (chunk == null) return null;
      chunks.add(chunk);
    }
    final events = <HifzEvent>[];
    for (final entry in eventsRaw) {
      final event = HifzEvent.fromJson(entry);
      if (event == null) return null;
      events.add(event);
    }
    var adaptive = const HifzAdaptiveState();
    if (adaptiveRaw != null) {
      final parsed = HifzAdaptiveState.fromJson(adaptiveRaw);
      if (parsed == null) return null;
      adaptive = parsed;
    }
    return HifzPlanSyncSnapshot.fromParts(
      settings: settings,
      startDate: startDate,
      chunks: chunks,
      events: events,
      adaptive: adaptive,
    );
  }

  /// فك من نص الخطة المحفوظ محليًا؛ null غيابًا أو تلفًا (التمييز
  /// بينهما مسؤولية المنفذ المحلي بحضور النص أصلًا).
  static HifzPlanSyncSnapshot? fromLocalRaw(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  /// JSON الكتابة المحلية: اللقطة المدمجة مع إشارات AI الخاصة
  /// بهذا الجهاز كما هي في نصه الحالي (إن سلمت)، فلا تمسح
  /// المزامنة ما لا تُزامنه. مصدر التعديل لا يُعاد: اللقطة
  /// المنقّاة هي المرجع، وشرح المصدر يعود للعام بعد مزامنة.
  String encodeForLocalWrite(String? currentLocalRaw) {
    final json = toJson();
    if (currentLocalRaw != null && currentLocalRaw.isNotEmpty) {
      try {
        final current = jsonDecode(currentLocalRaw);
        if (current is Map<String, dynamic>) {
          final signals = current['aiSignals'];
          if (signals is List &&
              signals.length <= 366 &&
              signals.every((s) => HifzAiSignal.fromJson(s) != null)) {
            if (signals.isNotEmpty) json['aiSignals'] = signals;
          }
        }
      } catch (_) {
        // نص محلي تالف: تُكتب المدمجة نظيفة بلا إشارات.
      }
    }
    return jsonEncode(json);
  }

  @override
  bool operator ==(Object other) =>
      other is HifzPlanSyncSnapshot && other.canonical == canonical;

  @override
  int get hashCode => canonical.hashCode;

  @override
  String toString() =>
      'HifzPlanSyncSnapshot(chunks: ${chunks.length}, '
      'events: ${events.length})';
}

/// مصدر إعدادات الخطة المدمجة، للعرض والاختبار بلا محتوى.
enum PlanSettingsSource {
  unchanged,
  local,
  remote,
  conflictLocalWon,
  conflictRemoteWon,
}

/// نتيجة دمج خطة نقي.
class HifzPlanMergeResult {
  const HifzPlanMergeResult({
    required this.merged,
    required this.settingsSource,
    required this.chunksFromRemote,
    required this.chunksFromLocal,
    required this.eventsAdded,
  });

  /// null = لا خطة بعد الدمج (حذف منتشر أو لا خطة أصلًا).
  final HifzPlanSyncSnapshot? merged;
  final PlanSettingsSource settingsSource;

  /// نطاقات وصلت من الخادم لم تكن محليًا (ببدايتها) والعكس.
  final int chunksFromRemote;
  final int chunksFromLocal;

  /// أحداث في المدمجة لم تكن في المحلية.
  final int eventsAdded;
}

int _outcomeRank(ReviewOutcome outcome) => switch (outcome) {
  ReviewOutcome.struggled => 3,
  ReviewOutcome.passed => 2,
  ReviewOutcome.mastered => 1,
};

int _kindRank(HifzTaskKind kind) => switch (kind) {
  HifzTaskKind.sabaq => 3,
  HifzTaskKind.sabqi => 2,
  HifzTaskKind.manzil => 1,
};

/// نطاقان بنفس الحدود وحالة جدولة مختلفة: الأحدث مراجعة يفوز،
/// ثم الأكثر أدلة (تكرارات+تعثرات)، ثم الأطول فاصلًا، ثم
/// مقارنة قانونية حتمية. لا ساعة جهاز هنا: تواريخ أيام فقط.
HifzChunk _pickChunkState(HifzChunk a, HifzChunk b) {
  if (a == b) return a;
  final aReviewed = a.lastReviewedOn ?? a.learnedOn;
  final bReviewed = b.lastReviewedOn ?? b.learnedOn;
  if (aReviewed != bReviewed) return aReviewed.isAfter(bReviewed) ? a : b;
  final aEvidence = a.repetitions + a.lapses;
  final bEvidence = b.repetitions + b.lapses;
  if (aEvidence != bEvidence) return aEvidence > bEvidence ? a : b;
  if (a.intervalDays != b.intervalDays) {
    return a.intervalDays > b.intervalDays ? a : b;
  }
  return jsonEncode(a.toJson()).compareTo(jsonEncode(b.toJson())) <= 0 ? a : b;
}

/// دمج نطاقين متداخلين بحدود مختلفة في نطاق اتحادهما بحالة
/// محافظة (مراجعة أبكر لا أبعد): الخطة ترفض التداخل أصلًا،
/// فإبقاؤهما معًا كان سيجعل المدمجة غير قابلة للقراءة.
HifzChunk _mergeOverlapping(HifzChunk a, HifzChunk b) {
  DateTime minDate(DateTime x, DateTime y) => x.isBefore(y) ? x : y;
  final reviewed = switch ((a.lastReviewedOn, b.lastReviewedOn)) {
    (null, null) => null,
    (final x?, null) => x,
    (null, final y?) => y,
    (final x?, final y?) => x.isAfter(y) ? x : y,
  };
  return HifzChunk(
    startGlobal: a.startGlobal < b.startGlobal ? a.startGlobal : b.startGlobal,
    endGlobal: a.endGlobal > b.endGlobal ? a.endGlobal : b.endGlobal,
    learnedOn: minDate(a.learnedOn, b.learnedOn),
    intervalDays: a.intervalDays < b.intervalDays
        ? a.intervalDays
        : b.intervalDays,
    easeFactor: a.easeFactor < b.easeFactor ? a.easeFactor : b.easeFactor,
    repetitions: a.repetitions < b.repetitions ? a.repetitions : b.repetitions,
    lapses: a.lapses > b.lapses ? a.lapses : b.lapses,
    dueOn: minDate(a.dueOn, b.dueOn),
    lastReviewedOn: reviewed,
  );
}

List<HifzChunk> _mergeChunks(List<HifzChunk> local, List<HifzChunk> remote) {
  final byRange = <(int, int), HifzChunk>{};
  for (final chunk in [...local, ...remote]) {
    final key = (chunk.startGlobal, chunk.endGlobal);
    final existing = byRange[key];
    byRange[key] = existing == null ? chunk : _pickChunkState(existing, chunk);
  }
  final sorted = byRange.values.toList()
    ..sort((a, b) => a.startGlobal.compareTo(b.startGlobal));
  final merged = <HifzChunk>[];
  for (final chunk in sorted) {
    if (merged.isNotEmpty && chunk.startGlobal <= merged.last.endGlobal) {
      merged[merged.length - 1] = _mergeOverlapping(merged.last, chunk);
    } else {
      merged.add(chunk);
    }
  }
  return merged;
}

List<HifzEvent> _mergeEvents(List<HifzEvent> local, List<HifzEvent> remote) {
  // حدث واحد لكل (يوم، بداية نطاق) ثابت محليًا بمنع التقييم
  // المزدوج؛ تعارض جهازين يُحسم محافظًا: التعثر قبل النجاح قبل
  // الإتقان، فلا يتضخم حمل ولا تُخفى صعوبة.
  final byKey = <(String, int), HifzEvent>{};
  for (final event in [...local, ...remote]) {
    final key = (_formatDate(event.date), event.chunkStartGlobal);
    final existing = byKey[key];
    if (existing == null) {
      byKey[key] = event;
      continue;
    }
    final rank = _outcomeRank(event.outcome)
        .compareTo(_outcomeRank(existing.outcome));
    if (rank > 0 ||
        (rank == 0 && _kindRank(event.kind) > _kindRank(existing.kind))) {
      byKey[key] = event;
    }
  }
  final events = byKey.values.toList()
    ..sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      return byDate != 0
          ? byDate
          : a.chunkStartGlobal.compareTo(b.chunkStartGlobal);
    });
  // سقف الخطة نفسها ٥٠٠٠٠ حدث؛ الاتحاد فوقه يبقي الأحدث.
  return events.length <= 50000
      ? events
      : events.sublist(events.length - 50000);
}

/// دمج خطة ثلاثي حتمي. [base] null = أول مزامنة موسّعة لهذا
/// الجهاز/الحساب (أو قاعدة v1 قبل التوسيع).
///
/// - غياب/حذف: محلي مطابق للقاعدة = الخادمي يفوز بما فيه
///   حذفه؛ خادمي مطابق = المحلي بما فيه حذفه؛ حذف مقابل
///   تعديل = التعديل يفوز. أول مزامنة: غائب طرف = الحاضر.
/// - النطاقات والأحداث وأيام الراحة تتحد دائمًا (لا فقدان
///   تقدم) بقواعد [_mergeChunks]/[_mergeEvents]، وأيام الراحة
///   ثلاثية حتى ينتشر إلغاؤها.
/// - الإعدادات وتاريخ البدء وحالة التكييف العددية: غيّرها طرف
///   واحد عن القاعدة فيفوز؛ غيّرها الطرفان مختلفًا فالأحدث
///   بطابع كاتبها ([localChangedAt] رصد محلي مقابل
///   `client_updated_at` الخادمي)، التعادل أو غياب الرصد
///   للخادم. أول مزامنة وخطتان مختلفتا الإعدادات: الخادمية،
///   لأن خطة الجهاز الجديد قد تكون افتراضية مولّدة تلقائيًا
///   لا اختيارًا، بينما نطاقاتها وأحداثها تتحد مع ذلك.
HifzPlanMergeResult mergeHifzPlan({
  required HifzPlanSyncSnapshot? base,
  required HifzPlanSyncSnapshot? local,
  required HifzPlanSyncSnapshot? remote,
  required DateTime? localChangedAt,
  required DateTime? remoteClientUpdatedAt,
}) {
  HifzPlanMergeResult whole(
    HifzPlanSyncSnapshot? merged,
    PlanSettingsSource source,
  ) => HifzPlanMergeResult(
    merged: merged,
    settingsSource: source,
    chunksFromRemote: merged == null
        ? 0
        : merged.chunks
              .where(
                (c) =>
                    !(local?.chunks.any(
                          (l) => l.startGlobal == c.startGlobal,
                        ) ??
                        false),
              )
              .length,
    chunksFromLocal: merged == null
        ? 0
        : merged.chunks
              .where(
                (c) =>
                    !(remote?.chunks.any(
                          (r) => r.startGlobal == c.startGlobal,
                        ) ??
                        false),
              )
              .length,
    eventsAdded: merged == null
        ? 0
        : merged.events
              .where((e) => !(local?.events.contains(e) ?? false))
              .length,
  );

  if (local == remote) {
    return whole(local, PlanSettingsSource.unchanged);
  }
  if (base != null && local == base) {
    return whole(remote, PlanSettingsSource.remote);
  }
  if (base != null && remote == base) {
    return whole(local, PlanSettingsSource.local);
  }
  if (local == null) return whole(remote, PlanSettingsSource.remote);
  if (remote == null) return whole(local, PlanSettingsSource.local);

  // خطتان حاضرتان مختلفتان: اتحاد التقدم وحسم الإعدادات.
  final localSettingsKey = jsonEncode({
    'settings': local.settings.toJson(),
    'startDate': _formatDate(local.startDate),
  });
  final remoteSettingsKey = jsonEncode({
    'settings': remote.settings.toJson(),
    'startDate': _formatDate(remote.startDate),
  });
  final baseSettingsKey = base == null
      ? null
      : jsonEncode({
          'settings': base.settings.toJson(),
          'startDate': _formatDate(base.startDate),
        });

  final bool settingsFromLocal;
  final PlanSettingsSource settingsSource;
  if (localSettingsKey == remoteSettingsKey) {
    settingsFromLocal = true;
    settingsSource = PlanSettingsSource.unchanged;
  } else if (baseSettingsKey != null && localSettingsKey == baseSettingsKey) {
    settingsFromLocal = false;
    settingsSource = PlanSettingsSource.remote;
  } else if (baseSettingsKey != null && remoteSettingsKey == baseSettingsKey) {
    settingsFromLocal = true;
    settingsSource = PlanSettingsSource.local;
  } else if (base == null) {
    settingsFromLocal = false;
    settingsSource = PlanSettingsSource.conflictRemoteWon;
  } else {
    final localWins =
        localChangedAt != null &&
        (remoteClientUpdatedAt == null ||
            localChangedAt.isAfter(remoteClientUpdatedAt));
    settingsFromLocal = localWins;
    settingsSource = localWins
        ? PlanSettingsSource.conflictLocalWon
        : PlanSettingsSource.conflictRemoteWon;
  }
  final settingsSide = settingsFromLocal ? local : remote;

  // حالة التكييف العددية ثلاثية مستقلة؛ تعارضها يتبع حسم
  // الإعدادات نفسه حتى لا تختلط حالتان من زمنين.
  String adaptiveKey(HifzAdaptiveState a) => jsonEncode({
    'enabled': a.enabled,
    'level': a.level,
    'lastKind': a.lastAdjustmentKind?.name,
    'lastOn': a.lastAdjustmentOn == null
        ? null
        : _formatDate(a.lastAdjustmentOn!),
  });
  final localAdaptiveKey = adaptiveKey(local.adaptive);
  final remoteAdaptiveKey = adaptiveKey(remote.adaptive);
  final baseAdaptiveKey = base == null ? null : adaptiveKey(base.adaptive);
  final HifzAdaptiveState adaptiveSide;
  if (localAdaptiveKey == remoteAdaptiveKey) {
    adaptiveSide = local.adaptive;
  } else if (baseAdaptiveKey != null && localAdaptiveKey == baseAdaptiveKey) {
    adaptiveSide = remote.adaptive;
  } else if (baseAdaptiveKey != null && remoteAdaptiveKey == baseAdaptiveKey) {
    adaptiveSide = local.adaptive;
  } else {
    adaptiveSide = settingsFromLocal ? local.adaptive : remote.adaptive;
  }

  final baseRest = base?.adaptive.restDays.toSet() ?? const <DateTime>{};
  final localRest = local.adaptive.restDays.toSet();
  final remoteRest = remote.adaptive.restDays.toSet();
  final mergedRest = base == null
      ? {...localRest, ...remoteRest}
      : {
          ...localRest.intersection(remoteRest),
          ...localRest.difference(baseRest),
          ...remoteRest.difference(baseRest),
        };

  final merged = HifzPlanSyncSnapshot.fromParts(
    settings: settingsSide.settings,
    startDate: settingsSide.startDate,
    chunks: _mergeChunks(local.chunks, remote.chunks),
    events: _mergeEvents(local.events, remote.events),
    adaptive: HifzAdaptiveState(
      enabled: adaptiveSide.enabled,
      level: adaptiveSide.level,
      restDays: mergedRest.toList()..sort(),
      lastAdjustmentKind: adaptiveSide.lastAdjustmentKind,
      lastAdjustmentOn: adaptiveSide.lastAdjustmentOn,
    ),
  );
  return whole(merged, settingsSource);
}

/// مجمّع نشاط يوم واحد ونوع واحد: عدّات فقط، لا محتوى.
class SafeStatsDay {
  const SafeStatsDay({
    required this.date,
    required this.kind,
    required this.ayahs,
    required this.count,
    required this.minutes,
  });

  final DateTime date;
  final StatsKind kind;
  final int ayahs;
  final int count;
  final int minutes;

  String get key => '${_formatDate(date)}:${kind.name}';
  bool get isZero => ayahs == 0 && count == 0 && minutes == 0;

  Map<String, dynamic> toJson() => {
    'date': _formatDate(date),
    'kind': kind.name,
    'ayahs': ayahs,
    'count': count,
    'minutes': minutes,
  };

  static SafeStatsDay? fromJsonStrict(Object? raw) {
    if (raw is! Map<String, dynamic> ||
        !_keysWithin(raw, const {
          'date',
          'kind',
          'ayahs',
          'count',
          'minutes',
        })) {
      return null;
    }
    final date = _parseDate(raw['date']);
    final kind = StatsKind.values.asNameMap()[raw['kind']];
    // الاختبارات والأذكار محليتان فقط: صفّ بعيد بهما لا يصنعه
    // خادم سليم (قيد kind) ولا يُقبل حقنًا في السجل المحلي.
    if (kind == StatsKind.quiz || kind == StatsKind.adhkar) return null;
    final ayahs = raw['ayahs'];
    final count = raw['count'];
    final minutes = raw['minutes'];
    if (date == null ||
        kind == null ||
        ayahs is! int ||
        count is! int ||
        minutes is! int ||
        ayahs < 0 ||
        ayahs > kSafeStatsMaxAyahsPerDay ||
        count < 0 ||
        count > kSafeStatsMaxCountPerDay ||
        minutes < 0 ||
        minutes > kSafeStatsMaxMinutesPerDay) {
      return null;
    }
    return SafeStatsDay(
      date: date,
      kind: kind,
      ayahs: ayahs,
      count: count,
      minutes: minutes,
    );
  }

  StatsEvent toStatsEvent() => StatsEvent(
    date: date,
    kind: kind,
    ayahs: ayahs,
    count: count,
    minutes: minutes,
  );

  @override
  bool operator ==(Object other) =>
      other is SafeStatsDay &&
      other.date == date &&
      other.kind == kind &&
      other.ayahs == ayahs &&
      other.count == count &&
      other.minutes == minutes;

  @override
  int get hashCode => Object.hash(date, kind, ayahs, count, minutes);
}

/// لقطة إحصاءات آمنة: صفوف يومية غير صفرية بمفاتيح فريدة،
/// بسقف [kSafeStatsMaxRows] أحدثها دائمًا: اتحاد نافذتي جهازين
/// مزاحتين زمنيًا كان يتجاوز السقف، فتُحفظ قاعدة مزامنة يرفضها
/// فكّها الصارم عند الفتح التالي وتضيع حالة المزامنة كلها.
class SafeStatsSnapshot {
  SafeStatsSnapshot(Iterable<SafeStatsDay> days)
    : days = Map.unmodifiable(_capped(days));

  static Map<String, SafeStatsDay> _capped(Iterable<SafeStatsDay> days) {
    final byKey = <String, SafeStatsDay>{
      for (final day in days)
        if (!day.isZero) day.key: day,
    };
    if (byKey.length <= kSafeStatsMaxRows) return byKey;
    final sorted = byKey.values.toList()
      ..sort((a, b) {
        final byDate = a.date.compareTo(b.date);
        return byDate != 0 ? byDate : a.kind.index.compareTo(b.kind.index);
      });
    return {
      for (final day in sorted.sublist(sorted.length - kSafeStatsMaxRows))
        day.key: day,
    };
  }

  static final empty = SafeStatsSnapshot(const []);

  final Map<String, SafeStatsDay> days;

  bool get isEmpty => days.isEmpty;

  List<SafeStatsDay> get sortedDays =>
      days.values.toList()..sort((a, b) => a.key.compareTo(b.key));

  List<Map<String, dynamic>> toJson() => [
    for (final day in sortedDays) day.toJson(),
  ];

  static SafeStatsSnapshot? fromJsonStrict(Object? raw) {
    if (raw is! List || raw.length > kSafeStatsMaxRows) return null;
    final days = <SafeStatsDay>[];
    final seen = <String>{};
    for (final entry in raw) {
      final day = SafeStatsDay.fromJsonStrict(entry);
      if (day == null || day.isZero || !seen.add(day.key)) return null;
      days.add(day);
    }
    return SafeStatsSnapshot(days);
  }

  /// تجميع سجل النشاط المحلي في نافذة المزامنة. ما خارجها
  /// (أقدم من النافذة، مستقبلي بأكثر من يوم، قبل ٢٠٢٠، أو فوق
  /// سقف الصفوف) يرجع في `preserved` كما هو محليًا فقط ولا
  /// يُحذف ولا يُزامَن.
  static ({SafeStatsSnapshot snapshot, List<StatsEvent> preserved}) aggregate(
    List<StatsEvent> entries, {
    required DateTime today,
  }) {
    final todayOnly = DateTime.utc(today.year, today.month, today.day);
    final earliest = todayOnly.subtract(
      const Duration(days: kSafeStatsWindowDays),
    );
    final latest = todayOnly.add(const Duration(days: 1));
    final floor = DateTime.utc(2020);
    bool inWindow(DateTime date) =>
        !date.isBefore(earliest) &&
        !date.isAfter(latest) &&
        !date.isBefore(floor);

    final sums = <String, SafeStatsDay>{};
    for (final entry in entries) {
      // محليتان فقط: لا تُزامَنان وتبقيان في preserved أدناه.
      if (entry.kind == StatsKind.quiz || entry.kind == StatsKind.adhkar) {
        continue;
      }
      if (!inWindow(entry.date)) continue;
      final key = '${_formatDate(entry.date)}:${entry.kind.name}';
      final existing = sums[key];
      int clamp(int value, int cap) => value > cap ? cap : value;
      sums[key] = SafeStatsDay(
        date: entry.date,
        kind: entry.kind,
        ayahs: clamp(
          (existing?.ayahs ?? 0) + entry.ayahs,
          kSafeStatsMaxAyahsPerDay,
        ),
        count: clamp(
          (existing?.count ?? 0) + entry.count,
          kSafeStatsMaxCountPerDay,
        ),
        minutes: clamp(
          (existing?.minutes ?? 0) + entry.minutes,
          kSafeStatsMaxMinutesPerDay,
        ),
      );
    }
    final nonzero = sums.values.where((d) => !d.isZero).toList()
      ..sort((a, b) => b.key.compareTo(a.key));
    final kept = nonzero.take(kSafeStatsMaxRows).toList();
    final keptKeys = {for (final day in kept) day.key};
    final preserved = [
      for (final entry in entries)
        if (!keptKeys.contains('${_formatDate(entry.date)}:${entry.kind.name}'))
          entry,
    ];
    return (snapshot: SafeStatsSnapshot(kept), preserved: preserved);
  }

  @override
  bool operator ==(Object other) {
    if (other is! SafeStatsSnapshot || other.days.length != days.length) {
      return false;
    }
    for (final entry in days.entries) {
      if (other.days[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAllUnordered(days.values);
}

/// دفعة دفع إحصاءات: upsert صفوف وحذف مفاتيح، idempotent.
class SafeStatsPush {
  const SafeStatsPush({this.upsertDays = const [], this.deleteKeys = const {}});

  final List<SafeStatsDay> upsertDays;

  /// مفاتيح `YYYY-MM-DD:kind` لحذفها خادميًا.
  final Set<String> deleteKeys;

  bool get isEmpty => upsertDays.isEmpty && deleteKeys.isEmpty;
}

/// نتيجة دمج إحصاءات نقي.
class SafeStatsMergeResult {
  const SafeStatsMergeResult({
    required this.merged,
    required this.push,
    required this.pulledRows,
    required this.pushedRows,
  });

  final SafeStatsSnapshot merged;
  final SafeStatsPush push;
  final int pulledRows;
  final int pushedRows;
}

/// دمج إحصاءات ثلاثي لكل (يوم، نوع) ولكل عدّاد على حدة:
/// غيّره طرف واحد عن القاعدة فيفوز (بما فيه تصفيره بحذف
/// السجل)، غيّره الطرفان فيؤخذ الأكبر لا المجموع حتى لا
/// تتضخم العدّات عند إعادة محاولة أو تاريخ متماثل على جهازين.
/// أول مزامنة (قاعدة فارغة/غائبة) بالأكبر أيضًا للسبب نفسه؛
/// ثمنه نقص إضافة أصغر متزامنة في اليوم نفسه، معلن أعلاه.
SafeStatsMergeResult mergeSafeStats({
  required SafeStatsSnapshot? base,
  required SafeStatsSnapshot local,
  required SafeStatsSnapshot remote,
}) {
  final baseDays = base?.days ?? const <String, SafeStatsDay>{};
  final keys = {...baseDays.keys, ...local.days.keys, ...remote.days.keys};
  final mergedDays = <SafeStatsDay>[];

  int pick(int baseValue, int localValue, int remoteValue) {
    if (localValue == remoteValue) return localValue;
    if (localValue == baseValue) return remoteValue;
    if (remoteValue == baseValue) return localValue;
    return localValue > remoteValue ? localValue : remoteValue;
  }

  for (final key in keys) {
    final baseDay = baseDays[key];
    final localDay = local.days[key];
    final remoteDay = remote.days[key];
    final template = localDay ?? remoteDay ?? baseDay!;
    final mergedDay = SafeStatsDay(
      date: template.date,
      kind: template.kind,
      ayahs: pick(
        baseDay?.ayahs ?? 0,
        localDay?.ayahs ?? 0,
        remoteDay?.ayahs ?? 0,
      ),
      count: pick(
        baseDay?.count ?? 0,
        localDay?.count ?? 0,
        remoteDay?.count ?? 0,
      ),
      minutes: pick(
        baseDay?.minutes ?? 0,
        localDay?.minutes ?? 0,
        remoteDay?.minutes ?? 0,
      ),
    );
    if (!mergedDay.isZero) mergedDays.add(mergedDay);
  }

  final merged = SafeStatsSnapshot(mergedDays);
  // العدّ بعد سقف اللقطة: صف أسقطه السقف لا يُحسب مسحوبًا أو
  // مدفوعًا كأنه وصل، وحذفه من الطرف الآخر يظهر في deleteKeys.
  int changedRows(Map<String, SafeStatsDay> side) => {
    ...merged.days.keys,
    ...side.keys,
  }.where((key) => merged.days[key] != side[key]).length;
  final pulled = changedRows(local.days);
  final pushed = changedRows(remote.days);
  final upsert = [
    for (final day in merged.sortedDays)
      if (remote.days[day.key] != day) day,
  ];
  final deleteKeys = {
    for (final key in remote.days.keys)
      if (!merged.days.containsKey(key)) key,
  };
  return SafeStatsMergeResult(
    merged: merged,
    push: SafeStatsPush(upsertDays: upsert, deleteKeys: deleteKeys),
    pulledRows: pulled,
    pushedRows: pushed,
  );
}

/// بيانات الخطة/الإحصاءات المحلية كما يقرأها المحرك.
class LocalPlanStatsData {
  const LocalPlanStatsData({
    required this.planRaw,
    required this.planPresent,
    required this.statsEntries,
  });

  /// نص الخطة المحفوظ؛ null إن غابت أو كان نوعها المحفوظ خاطئًا.
  final String? planRaw;

  /// هل يوجد مفتاح خطة أصلًا؟ حاضر بنص غير قابل للفك = تلف
  /// يفشل جزء الخطة مغلقًا، وغائب = لا خطة (قد تُنزَّل).
  final bool planPresent;

  final List<StatsEvent> statsEntries;
}

/// منفذ الخطة/الإحصاءات المحلي الذي يقرأه المحرك ويكتبه.
abstract interface class LocalPlanStatsPort {
  Future<LocalPlanStatsData> load();

  /// كتابة نص خطة كامل (بإشارات AI المحلية أصلًا) أو حذفه.
  Future<void> savePlanRaw(String? raw);

  Future<void> saveStatsEntries(List<StatsEvent> entries);
}

/// الربط الإنتاجي بمفاتيح التطبيق القائمة نفسها: خطة الحفظ
/// (`isghaa_hifz_plan` كما في main/onboarding وstats.dart)
/// وسجل النشاط (`isghaa.stats_log.v1`). لا مفاتيح جديدة هنا؛
/// قاعدة الدمج الموسّعة داخل حالة المزامنة المسجلة أصلًا.
class SharedPrefsLocalPlanStatsPort implements LocalPlanStatsPort {
  SharedPrefsLocalPlanStatsPort({StatsLogStore? statsStore})
    : _statsStore = statsStore ?? SharedPrefsStatsLogStore();

  final StatsLogStore _statsStore;

  @override
  Future<LocalPlanStatsData> load() async {
    final prefs = await SharedPreferences.getInstance();
    final log = await _statsStore.load();
    return LocalPlanStatsData(
      planRaw: safePrefsString(prefs, statsHifzPlanPrefsKey),
      planPresent: prefs.containsKey(statsHifzPlanPrefsKey),
      statsEntries: log.entries,
    );
  }

  @override
  Future<void> savePlanRaw(String? raw) async {
    final prefs = await SharedPreferences.getInstance();
    // خطة مدمجة لم تصل القرص لا تُعلن مطبقة محليًا: قاعدة
    // المزامنة كانت ستتقدّم فوقها فيُقرأ غيابها حذفًا محليًا.
    final saved = raw == null
        ? await prefs.remove(statsHifzPlanPrefsKey)
        : await prefs.setString(statsHifzPlanPrefsKey, raw);
    if (!saved) {
      throw StateError('hifz plan save failed');
    }
  }

  @override
  Future<void> saveStatsEntries(List<StatsEvent> entries) async {
    final sorted = [...entries]
      ..sort((a, b) {
        final byDate = a.date.compareTo(b.date);
        return byDate != 0 ? byDate : a.kind.index.compareTo(b.kind.index);
      });
    final kept = sorted.length <= StatsLog.maxEntries
        ? sorted
        : sorted.sublist(sorted.length - StatsLog.maxEntries);
    await _statsStore.save(StatsLog(entries: kept));
  }
}

/// منفذ ذاكرة للاختبارات والمعاينات.
class MemoryLocalPlanStatsPort implements LocalPlanStatsPort {
  MemoryLocalPlanStatsPort({this.planRaw, List<StatsEvent>? statsEntries})
    : statsEntries = statsEntries ?? [];

  String? planRaw;
  List<StatsEvent> statsEntries;
  int planSaveCount = 0;
  int statsSaveCount = 0;
  bool failSave = false;

  @override
  Future<LocalPlanStatsData> load() async => LocalPlanStatsData(
    planRaw: planRaw,
    planPresent: planRaw != null,
    statsEntries: [...statsEntries],
  );

  @override
  Future<void> savePlanRaw(String? raw) async {
    if (failSave) throw StateError('disk');
    planSaveCount++;
    planRaw = raw;
  }

  @override
  Future<void> saveStatsEntries(List<StatsEvent> entries) async {
    if (failSave) throw StateError('disk');
    statsSaveCount++;
    statsEntries = [...entries];
  }
}
