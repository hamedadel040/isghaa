// إحصاءات وتقارير تقدم «إصغاء» — تجميع محلي فقط، بلا خادم وبلا حزم.
//
// ما البيانات المتاحة فعلًا اليوم (قُرئ قبل الكتابة):
// - LocalStore/LocalState: مجموعة الآيات المحفوظة والإشارات وآخر
//   موضع — بلا أي تواريخ وبلا جلسات. تصلح للإجماليات فقط.
// - خطة الحفظ (hifz_plan.dart، مفتاح main.dart: ‏isghaa_hifz_plan):
//   نطاقات محفوظة بيوم حفظها (learnedOn) وأحداث سبق/سبقي/منزل
//   مؤرخة. هذه هي السلسلة الزمنية الحقيقية الوحيدة حاليًا.
//   ملحوظة صدق: المحفوظ السابق لإنشاء الخطة لا تاريخ حفظ معروف
//   له (learnedOn عنده رجعي لتوجيه المنزل)، فيظهر كله في يوم
//   إنشاء الخطة؛ الواجهة تنبّه لذلك.
// - خطة الورد (wird.dart، مفتاح main.dart: ‏isghaa_wird_plan):
//   عدد أيام منجزة إجمالًا بلا تواريخ إنجاز لكل يوم؛ لكن إنجاز
//   كل يوم يُسجَّل مؤرخًا في [StatsLog] من قسم الورد في main.dart
//   (والتراجع عنه يحذف آخر تسجيل مطابق)، فتظهر آيات الورد في
//   الإحصاء اليومي من يوم تفعيل هذا الربط. الإنجازات الأقدم منه
//   تبقى في الإجمالي فقط، بلا اختراع تواريخ لها.
// - جلسات التسميع: إنهاء جلسة فيها تقييم فعلي أو دقيقة فأكثر
//   يُسجَّل [StatsKind.session] مرة واحدة من main.dart عند
//   onFinished (آياتها المقيّمة لا تدخل مجموع آيات الفترة، فلا
//   تُحسب مرتين مع حفظ/مراجعة خطة الحفظ).
// - الاختبارات: تُشتق من سجل النتائج القائم نفسه
//   (quiz.dart، مفتاح isghaa.quiz_history.v1، آخر ١٠٠ جلسة)
//   بلا تسجيل ثانٍ، فلا عدّ مزدوج ولا مصدرين يختلفان، وتظهر
//   جلسات سابقة لتفعيل الربط بتاريخها الحقيقي.
// - الأذكار: كل ضغطة عدّاد فعلية تزيد حدث اليوم الواحد
//   [StatsKind.adhkar] (تكرارات، وإتمام فئة عند اكتمالها) عبر
//   [incrementDailyStatsEvent]؛ إعادة ذكر بعد تصفير تُحسب
//   تكرارات جديدة لأنها قيلت فعلًا، والقفز/التصفير لا يُحسبان.
//   الاختبارات والأذكار محليتان فقط ولا تُزامَنان (انظر
//   plan_stats_sync.dart).
//
// الفترات نوافذ متدحرجة متماثلة حتى تكون المقارنة عادلة:
// أسبوع = آخر ٧ أيام مقابل الـ٧ التي قبلها، وشهر = آخر ٣٠ يومًا
// مقابل الـ٣٠ التي قبلها.

import 'dart:async' show Zone;
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'hifz_plan.dart' show HifzChunk, HifzEvent, HifzTaskKind;
import 'local_store.dart';
import 'wird.dart' show WirdPlan;
import 'i18n.dart';

/// نوع نشاط مؤرخ يدخل التقارير.
enum StatsKind {
  /// آيات حُفظت جديدًا.
  memorized,

  /// آيات ورد قراءة/مراجعة يومية.
  wird,

  /// مراجعة نطاق محفوظ (سبقي/منزل).
  review,

  /// جلسة تسميع/تحليل.
  session,

  /// جلسة اختبار منتهية (مشتقة من سجل النتائج، محلية فقط).
  quiz,

  /// أذكار اليوم (تكرارات وفئات مكتملة، محلية فقط).
  adhkar,
}

extension StatsKindLabel on StatsKind {
  String get arabicLabel => switch (this) {
    StatsKind.memorized => 'حفظ جديد',
    StatsKind.wird => 'ورد',
    StatsKind.review => 'مراجعة',
    StatsKind.session => 'جلسة تسميع',
    StatsKind.quiz => 'اختبار',
    StatsKind.adhkar => 'أذكار',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);
}

DateTime statsDateOnly(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

String _formatDate(DateTime date) {
  final d = statsDateOnly(date);
  final month = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '${d.year.toString().padLeft(4, '0')}-$month-$day';
}

DateTime? _parseDate(Object? raw) {
  if (raw is! String) return null;
  final parts = raw.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null || year < 1 || year > 9999) {
    return null;
  }
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

/// نشاط واحد في يوم واحد. [ayahs] آياته، و[count] عدد الجلسات/
/// المراجعات/الفئات المكتملة، و[minutes] مدته إن عُرفت،
/// و[items] وحداته غير الآيات (أسئلة اختبار أو تكرارات أذكار)،
/// و[correct] صوابها إن كان لها صواب (أسئلة الاختبار).
class StatsEvent {
  StatsEvent({
    required DateTime date,
    required this.kind,
    this.ayahs = 0,
    this.count = 1,
    this.minutes = 0,
    this.items = 0,
    this.correct = 0,
  }) : date = statsDateOnly(date) {
    if (ayahs < 0 || count < 0 || minutes < 0 || items < 0 || correct < 0) {
      throw ArgumentError('stats counts must be >= 0');
    }
    if (correct > items) {
      throw ArgumentError('correct must not exceed items');
    }
  }

  final DateTime date;
  final StatsKind kind;
  final int ayahs;
  final int count;
  final int minutes;
  final int items;
  final int correct;

  /// حدث صفري بالكامل ليس نشاطًا (بيانات تالفة/مصنوعة).
  bool get isZero =>
      ayahs == 0 && count == 0 && minutes == 0 && items == 0 && correct == 0;

  Map<String, dynamic> toJson() => {
    'date': _formatDate(date),
    'kind': kind.name,
    'ayahs': ayahs,
    'count': count,
    'minutes': minutes,
    // صفراهما يُحذفان: سجل قديم بلا الحقلين يبقى كما هو نصيًا،
    // وإصدار أقدم يقرأ سجلًا جديدًا يتجاهلهما (لا ينهار).
    if (items > 0) 'items': items,
    if (correct > 0) 'correct': correct,
  };

  static StatsEvent? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final date = _parseDate(json['date']);
    final kind = StatsKind.values.asNameMap()[json['kind']];
    final ayahs = json['ayahs'];
    final count = json['count'];
    final minutes = json['minutes'];
    // غيابهما سجل قديم قبل الاختبارات/الأذكار: صفر لا رفض.
    final items = json['items'] ?? 0;
    final correct = json['correct'] ?? 0;
    if (date == null ||
        kind == null ||
        ayahs is! int ||
        count is! int ||
        minutes is! int ||
        items is! int ||
        correct is! int ||
        ayahs > 100000 ||
        count > 10000 ||
        minutes > 100000 ||
        items > 1000000 ||
        correct > items) {
      return null;
    }
    try {
      return StatsEvent(
        date: date,
        kind: kind,
        ayahs: ayahs,
        count: count,
        minutes: minutes,
        items: items,
        correct: correct,
      );
    } on ArgumentError {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is StatsEvent &&
      other.date == date &&
      other.kind == kind &&
      other.ayahs == ayahs &&
      other.count == count &&
      other.minutes == minutes &&
      other.items == items &&
      other.correct == correct;

  @override
  int get hashCode =>
      Object.hash(date, kind, ayahs, count, minutes, items, correct);
}

/// إجماليات غير مؤرخة من الحالة المحلية الحالية.
class StatsSnapshot {
  const StatsSnapshot({
    this.memorizedAyahs = 0,
    this.totalAyahs = LocalState.totalAyahs,
    this.bookmarks = 0,
    this.wirdCompletedDays = 0,
    this.wirdTotalDays = 0,
  });

  final int memorizedAyahs;
  final int totalAyahs;
  final int bookmarks;

  /// أيام ورد الختمة المنجزة/الكلية (بلا تواريخ — انظر رأس الملف).
  final int wirdCompletedDays;
  final int wirdTotalDays;

  double get memorizedFraction =>
      totalAyahs <= 0 ? 0 : (memorizedAyahs / totalAyahs).clamp(0, 1);

  double get wirdFraction =>
      wirdTotalDays <= 0 ? 0 : (wirdCompletedDays / wirdTotalDays).clamp(0, 1);

  factory StatsSnapshot.fromLocalState(LocalState state) => StatsSnapshot(
    memorizedAyahs: state.memorized.length,
    bookmarks: state.bookmarks.length,
  );

  StatsSnapshot withWirdPlan(WirdPlan? plan) => plan == null
      ? this
      : StatsSnapshot(
          memorizedAyahs: memorizedAyahs,
          totalAyahs: totalAyahs,
          bookmarks: bookmarks,
          wirdCompletedDays: plan.completedDays,
          wirdTotalDays: plan.totalDays,
        );
}

/// كل ما تحتاجه صفحة الإحصاءات: إجماليات + أحداث مؤرخة.
class StatsData {
  const StatsData({
    this.snapshot = const StatsSnapshot(),
    this.events = const [],
  });

  final StatsSnapshot snapshot;
  final List<StatsEvent> events;

  /// نشاط مؤرخ فعلي: حدث صفري وحده لا يصنع تاريخًا ولا رسمًا.
  bool get hasDatedHistory => events.any((e) => !e.isZero);
}

/// استخراج الأحداث المؤرخة من JSON خطة الحفظ المحفوظة، دون الحاجة
/// لفهرس المصحف (HifzPlan.decode يتطلبه؛ هنا نقرأ النطاقات والأحداث
/// فقط عبر fromJson العامة في hifz_plan.dart).
///
/// - نطاق سبق له حدث سبق = حدث حفظ جديد بيوم حدثه وعدد آياته.
/// - نطاق بلا حدث سبق هو محفوظ سابق ضُمّ للخطة: يوم learnedOn
///   عنده مؤرخ رجعيًا عمدًا ليدخل المنزل لا السبقي، فليس تاريخ
///   حفظ حقيقيًا؛ يظهر في يوم إنشاء الخطة كما تنبّه الواجهة،
///   لا قبل وجود الخطة فيصنع نشاطًا وسلسلة في الماضي.
/// - دمج مزامنة متداخل يبقي حدث النطاق الأصغر داخل نطاق
///   الاتحاد لا عند بدايته: يُحلّ الحدث بنطاقه الحاوي، وتُقسم
///   آيات الاتحاد عند بداية السبق الأصلي داخله.
/// - أحداث السبقي/المنزل = مراجعات بعدد آيات نطاقها الحاوي.
/// - حدث السبق لا يضيف آيات (نطاقه محسوب أصلًا أعلاه)
///   ويُحسب جلسة إنجاز فقط حتى لا يتضاعف الحفظ.
List<StatsEvent> statsEventsFromHifzJson(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final json = jsonDecode(raw);
    // غياب الإصدار وحده يُتسامح معه كما في قراءة الخطة نفسها
    // (HifzPlan._parseParts): خطة قديمة بلا حقل v تُفتح وتُقيَّم
    // في قسم الحفظ، فلا تختفي أحداثها من الإحصاءات وحدها.
    // إصدار حاضر غير الحالي يبقى مرفوضًا فلا يُفسَّر شكل مستقبلي.
    if (json is! Map<String, dynamic> ||
        (json['v'] != null && json['v'] != 1)) {
      return const [];
    }
    final rawChunks = json['chunks'];
    final rawEvents = json['events'];
    if (rawChunks is! List || rawEvents is! List) return const [];

    final events = <StatsEvent>[];
    final planStart = _parseDate(json['startDate']);
    // أحداث الخطة أولًا لتمييز نطاق السبق الحقيقي (له حدث سبق)
    // من المحفوظ السابق المضوم. السقف بسقف الخطة نفسها (٥٠٠٠٠)
    // ومن الأحدث: أخذ الأقدم كان يُسقط مراجعات وجلسات الفترة
    // الحالية من التقرير بعد نحو مئتي يوم من التقييم اليومي
    // المكثف، فتبدو الفترة خالية وهي ليست كذلك.
    final tailEvents = rawEvents.length > 50000
        ? rawEvents.sublist(rawEvents.length - 50000)
        : rawEvents;
    // حدث واحد لكل (يوم، نطاق) في خطة سليمة؛ مكرر في نسخة
    // تالفة لا يضاعف جلسة أو مراجعة في الإحصاء.
    final seenEvents = <(String, int)>{};
    final planEvents = <HifzEvent>[];
    for (final entry in tailEvents) {
      final event = HifzEvent.fromJson(entry);
      if (event == null) continue;
      if (!seenEvents.add((_formatDate(event.date), event.chunkStartGlobal))) {
        continue;
      }
      planEvents.add(event);
    }
    // حدود ضد خطة مصنوعة متضخمة: نطاقات لا تتجاوز آيات المصحف.
    final chunks = <HifzChunk>[];
    for (final entry in rawChunks.take(6236)) {
      final chunk = HifzChunk.fromJson(entry);
      if (chunk == null) continue;
      chunks.add(chunk);
    }
    // نطاقات متداخلة (بيانات مصنوعة/دمج؛ خطة سليمة لا تتداخل
    // أبدًا وHifzPlan.decode يرفضها) لا تضاعف آيات الحفظ: يُحسب
    // اتحاد النطاقات، وكل نطاق يضيف جزأه غير المغطى فقط بيومه.
    chunks.sort((a, b) {
      final byStart = a.startGlobal.compareTo(b.startGlobal);
      return byStart != 0 ? byStart : b.endGlobal.compareTo(a.endGlobal);
    });
    // النطاق الحاوي لكل موضع: دمج مزامنة متداخل يبقي حدث
    // النطاق الأصغر داخل نطاق الاتحاد لا عند بدايته، ومطابقة
    // البداية وحدها كانت تحسب مراجعته صفر آية وتنسب آيات
    // سبقه ليوم إنشاء الخطة قبل حدوثه. أول نطاق حاوٍ بترتيب
    // الفرز يملك الموضع، واتحاد-بحث «التالي غير المغطى» يبقي
    // الملء خطيًا مهما تداخلت نطاقات مصنوعة.
    final chunkIndexByGlobal = List<int?>.filled(6236, null);
    final nextUnfilled = [for (var i = 0; i <= 6236; i++) i];
    int findUnfilled(int x) {
      var root = x;
      while (nextUnfilled[root] != root) {
        root = nextUnfilled[root];
      }
      while (nextUnfilled[x] != root) {
        final next = nextUnfilled[x];
        nextUnfilled[x] = root;
        x = next;
      }
      return root;
    }

    for (var i = 0; i < chunks.length; i++) {
      var global = findUnfilled(chunks[i].startGlobal);
      while (global <= chunks[i].endGlobal) {
        chunkIndexByGlobal[global] = i;
        nextUnfilled[global] = global + 1;
        global = findUnfilled(global);
      }
    }
    // حدث لا يغطيه نطاق، أو مؤرخ قبل حفظ نطاقه الحاوي، لا
    // تنتجه عملية شرعية وترفضه قراءة الخطة نفسها؛ بقاؤه هنا
    // كان يصنع جلسة/مراجعة لعمل لم يحدث.
    final validEvents = <(HifzEvent, int)>[];
    // بدايات سبق كل نطاق حاوٍ وأبكر يوم لكل بداية، لتقسيم
    // آيات الاتحاد عند بداية السبق الأصلي داخلها.
    final sabaqByChunk = <int, Map<int, DateTime>>{};
    for (final event in planEvents) {
      final chunkIndex = chunkIndexByGlobal[event.chunkStartGlobal];
      if (chunkIndex == null ||
          event.date.isBefore(chunks[chunkIndex].learnedOn)) {
        continue;
      }
      validEvents.add((event, chunkIndex));
      if (event.kind == HifzTaskKind.sabaq) {
        final byStart = sabaqByChunk.putIfAbsent(chunkIndex, () => {});
        final known = byStart[event.chunkStartGlobal];
        if (known == null || event.date.isBefore(known)) {
          byStart[event.chunkStartGlobal] = event.date;
        }
      }
    }
    var coveredEnd = -1;
    for (var i = 0; i < chunks.length; i++) {
      final chunk = chunks[i];
      final freshStart = chunk.startGlobal > coveredEnd
          ? chunk.startGlobal
          : coveredEnd + 1;
      if (chunk.endGlobal >= freshStart) {
        final sabaqStarts = (sabaqByChunk[i]?.keys.toList() ?? <int>[])..sort();
        // مقاطع الجزء الجديد: ما قبل أول بداية سبق داخله محفوظ
        // سابق مضوم بيوم إنشاء الخطة (لا learnedOn الرجعي
        // المصنوع لتوجيه المنزل؛ وبلا startDate صالح يبقى
        // learnedOn كما كان)، وكل مقطع من بداية سبق بيوم حدثه.
        final segmentStarts = [
          freshStart,
          for (final start in sabaqStarts)
            if (start > freshStart && start <= chunk.endGlobal) start,
        ];
        for (var s = 0; s < segmentStarts.length; s++) {
          final segmentStart = segmentStarts[s];
          final segmentEnd = s + 1 < segmentStarts.length
              ? segmentStarts[s + 1] - 1
              : chunk.endGlobal;
          DateTime? sabaqDate;
          for (final start in sabaqStarts) {
            if (start > segmentStart) break;
            sabaqDate = sabaqByChunk[i]![start];
          }
          events.add(
            StatsEvent(
              date: sabaqDate ?? planStart ?? chunk.learnedOn,
              kind: StatsKind.memorized,
              ayahs: segmentEnd - segmentStart + 1,
              count: 0,
            ),
          );
        }
      }
      if (chunk.endGlobal > coveredEnd) coveredEnd = chunk.endGlobal;
    }
    for (final (event, chunkIndex) in validEvents) {
      switch (event.kind) {
        case HifzTaskKind.sabaq:
          events.add(
            StatsEvent(date: event.date, kind: StatsKind.session, count: 1),
          );
        case HifzTaskKind.sabqi || HifzTaskKind.manzil:
          events.add(
            StatsEvent(
              date: event.date,
              kind: StatsKind.review,
              ayahs: chunks[chunkIndex].ayahCount,
              count: 1,
            ),
          );
      }
    }
    return events;
  } catch (_) {
    // بيانات محلية تالفة لا تمنع عرض الإحصاءات.
    return const [];
  }
}

/// سجل نشاط محلي جديد (جلسات/ورد مؤرخ) تُضيف إليه الطبقات عند
/// الدمج. يُقصّ عند [maxEntries] الأحدث.
class StatsLog {
  StatsLog({List<StatsEvent>? entries}) : entries = entries ?? [];

  static const maxEntries = 5000;

  final List<StatsEvent> entries;

  void append(StatsEvent event) {
    entries.add(event);
    if (entries.length > maxEntries) {
      entries.removeRange(0, entries.length - maxEntries);
    }
  }

  /// حذف أحدث حدث مطابق للنوع وعدد الآيات (تراجع عن إنجاز ورد):
  /// يرجع false إن لم يوجد، فلا يُحذف نشاط آخر بالخطأ.
  bool removeLastMatching({required StatsKind kind, required int ayahs}) {
    for (var i = entries.length - 1; i >= 0; i--) {
      if (entries[i].kind == kind && entries[i].ayahs == ayahs) {
        entries.removeAt(i);
        return true;
      }
    }
    return false;
  }

  Map<String, dynamic> toJson() => {
    'v': 1,
    'entries': [for (final e in entries) e.toJson()],
  };

  String encode() => jsonEncode(toJson());

  static StatsLog decode(String? raw) {
    if (raw == null || raw.isEmpty) return StatsLog();
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic> || json['v'] != 1) return StatsLog();
      final rawEntries = json['entries'];
      if (rawEntries is! List) return StatsLog();
      // Keep the newest entries when over capacity (append() trims the
      // oldest; decode must not resurrect them by taking from the head).
      final tail = rawEntries.length > maxEntries
          ? rawEntries.sublist(rawEntries.length - maxEntries)
          : rawEntries;
      return StatsLog(
        entries: [for (final entry in tail) ?StatsEvent.fromJson(entry)],
      );
    } catch (_) {
      return StatsLog();
    }
  }
}

abstract interface class StatsLogStore {
  Future<StatsLog> load();
  Future<void> save(StatsLog log);
}

class SharedPrefsStatsLogStore implements StatsLogStore {
  static const _key = 'isghaa.stats_log.v1';

  @override
  Future<StatsLog> load() async {
    final prefs = await SharedPreferences.getInstance();
    return StatsLog.decode(safePrefsString(prefs, _key));
  }

  @override
  Future<void> save(StatsLog log) async {
    final prefs = await SharedPreferences.getInstance();
    // false = لم تصل القرص: تُرمى كبقية مخازن الطبقة، وإلا
    // رجع removeLastStatsEvent بنجاح حذف لم يُحفظ فعاد الحدث
    // عند الفتح، وادّعى التسجيل نشاطًا لا وجود له على القرص.
    if (!await prefs.setString(_key, log.encode())) {
      throw StateError('stats log save failed');
    }
  }
}

class MemoryStatsLogStore implements StatsLogStore {
  MemoryStatsLogStore([StatsLog? initial]) : _log = initial ?? StatsLog();

  StatsLog _log;
  int saveCount = 0;

  @override
  Future<StatsLog> load() async => StatsLog.decode(_log.encode());

  @override
  Future<void> save(StatsLog log) async {
    saveCount++;
    _log = StatsLog.decode(log.encode());
  }
}

/// عمليات السجل متسلسلة داخل العملية: تسجيلان متزامنان
/// (ورد + جلسة) كانا يقرآن النسخة نفسها فيضيع أحدهما عند الحفظ.
Future<void> _statsLogQueue = Future<void>.value();

Future<void> _enqueueStatsLogOp(Future<void> Function() op) {
  // الطابور يعمل في المنطقة الجذر لا منطقة المستدعي: عملية
  // غير منتظرة (تسجيل جلسة تسميع) بدأت في منطقة زمن وهمي
  // لاختبار ويدجت كانت تعلق عند انتهاء الاختبار وتسدّ الطابور
  // لكل تسجيل لاحق في العملية نفسها (فشل CI 2026-12-21 في
  // رحلة الورد بعد رحلة التسميع). في التطبيق الحقيقي منطقة
  // واحدة أصلًا فلا يتغير سلوك.
  return Zone.root.run(() {
    final run = _statsLogQueue.then((_) => op());
    // فشل عملية لا يعطّل ما بعدها.
    _statsLogQueue = run.catchError((Object _) {});
    return run;
  });
}

/// تسجيل نشاط اليوم في السجل المحلي (نقطة الدمج لطبقات التسميع
/// والورد: تُستدعى بعد جلسة أو إنجاز ورد).
Future<void> recordStatsEvent(StatsEvent event, {StatsLogStore? store}) {
  final effective = store ?? SharedPrefsStatsLogStore();
  return _enqueueStatsLogOp(() async {
    final log = await effective.load();
    log.append(event);
    await effective.save(log);
  });
}

/// حذف أحدث حدث مطابق (تراجع عن إنجاز ورد سُجّل خطأً).
Future<bool> removeLastStatsEvent({
  required StatsKind kind,
  required int ayahs,
  StatsLogStore? store,
}) async {
  final effective = store ?? SharedPrefsStatsLogStore();
  var removed = false;
  await _enqueueStatsLogOp(() async {
    final log = await effective.load();
    removed = log.removeLastMatching(kind: kind, ayahs: ayahs);
    if (removed) await effective.save(log);
  });
  return removed;
}

/// زيادة حدث اليوم الواحد من نوعه بدل إلحاق حدث لكل ضغطة:
/// أذكار اليوم حدث واحد تزيد تكراراته (وإتمام فئاته) مع كل
/// ضغطة عدّاد فعلية، فلا يمتلئ السجل بآلاف الأسطر ولا يُعدّ
/// النشاط نفسه مرتين. زيادة صفرية لا تكتب شيئًا.
Future<void> incrementDailyStatsEvent({
  required DateTime date,
  required StatsKind kind,
  int ayahs = 0,
  int count = 0,
  int minutes = 0,
  int items = 0,
  int correct = 0,
  StatsLogStore? store,
}) {
  if (ayahs == 0 && count == 0 && minutes == 0 && items == 0 && correct == 0) {
    return Future<void>.value();
  }
  final effective = store ?? SharedPrefsStatsLogStore();
  final day = statsDateOnly(date);
  return _enqueueStatsLogOp(() async {
    final log = await effective.load();
    final index = log.entries.lastIndexWhere(
      (e) => e.kind == kind && e.date == day,
    );
    if (index < 0) {
      log.append(
        StatsEvent(
          date: day,
          kind: kind,
          ayahs: ayahs,
          count: count,
          minutes: minutes,
          items: items,
          correct: correct,
        ),
      );
    } else {
      final old = log.entries[index];
      log.entries[index] = StatsEvent(
        date: day,
        kind: kind,
        ayahs: old.ayahs + ayahs,
        count: old.count + count,
        minutes: old.minutes + minutes,
        items: old.items + items,
        correct: old.correct + correct,
      );
    }
    await effective.save(log);
  });
}

/// حدث جلسة تسميع منتهية، أو null إن لم يحدث نشاط فعلي
/// (فتح وإنهاء فورًا بلا تقييم آية ولا دقيقة): جلسة فارغة لا
/// تصنع يوم نشاط ولا سلسلة. آياتها المقيّمة للعرض في الجلسات
/// فقط ولا تدخل مجموع آيات الفترة (انظر _totalsBetween)، فلا
/// تُحسب مرتين مع حفظ/مراجعة خطة الحفظ إن قيّمها بعدها.
StatsEvent? tasmeeSessionStatsEvent({
  required DateTime date,
  required int markedAyahs,
  required Duration elapsed,
}) {
  final minutes = elapsed.inMinutes;
  if (markedAyahs <= 0 && minutes <= 0) return null;
  return StatsEvent(
    date: date,
    kind: StatsKind.session,
    ayahs: markedAyahs < 0 ? 0 : markedAyahs,
    count: 1,
    minutes: minutes < 0 ? 0 : minutes,
  );
}

/// مفاتيح خطتَي الورد والحفظ كما يحفظهما main.dart حاليًا.
/// إن تغيّرت هناك يجب تحديثها هنا (اقتران موثّق، لا خفي).
const statsWirdPlanPrefsKey = 'isghaa_wird_plan';
const statsHifzPlanPrefsKey = 'isghaa_hifz_plan';

/// مفتاح سجل نتائج الاختبارات كما يحفظه quiz.dart
/// (`SharedPrefsQuizScoreStore`). الاشتقاق هنا يقرأ JSON
/// مباشرة بدل استيراد quiz.dart: quiz يستورد adhkar وadhkar
/// يستورد هذا الملف لتسجيل تكراراته، فالاستيراد المباشر
/// دورة. الحقول المقروءة وحدودها مرآة QuizResultRecord.
const statsQuizHistoryPrefsKey = 'isghaa.quiz_history.v1';

/// أحداث الاختبارات مشتقة من سجل النتائج القائم: جلسة واحدة
/// لكل سجل منتهٍ بتاريخه، بلا تسجيل ثانٍ في سجل النشاط فلا
/// عدّ مزدوج. سجل تالف/مستحيل يُتخطى وحده.
List<StatsEvent> statsEventsFromQuizHistoryJson(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final json = jsonDecode(raw);
    if (json is! Map<String, dynamic> || json['v'] != 1) return const [];
    final records = json['records'];
    if (records is! List) return const [];
    final events = <StatsEvent>[];
    // سقف السجل نفسه (١٠٠) من الأحدث: أقدم منها لا يبقى في
    // التاريخ أصلًا فلا يُخترع له حدث.
    for (final entry in records.take(100)) {
      if (entry is! Map<String, dynamic>) continue;
      final finishedAt = entry['finishedAt'];
      final questionCount = entry['questionCount'];
      final correctCount = entry['correctCount'];
      final duration = entry['durationSeconds'];
      final date = finishedAt is String ? DateTime.tryParse(finishedAt) : null;
      if (date == null ||
          date.year < 2000 ||
          date.year > 2100 ||
          questionCount is! int ||
          correctCount is! int ||
          questionCount < 1 ||
          questionCount > 1000 ||
          correctCount < 0 ||
          correctCount > questionCount) {
        continue;
      }
      events.add(
        StatsEvent(
          date: date,
          kind: StatsKind.quiz,
          count: 1,
          minutes: duration is int && duration >= 0 && duration <= 86400
              ? duration ~/ 60
              : 0,
          items: questionCount,
          correct: correctCount,
        ),
      );
    }
    return events;
  } catch (_) {
    return const [];
  }
}

/// تحميل كل البيانات المحلية للإحصاءات: LocalState + خطة الورد +
/// أحداث خطة الحفظ + سجل النشاط + اختبارات مشتقة من سجل
/// النتائج. كل مصدر غائب/تالف يُتخطى بهدوء.
Future<StatsData> loadLocalStatsData({
  LocalStore? localStore,
  StatsLogStore? statsLogStore,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final local = await (localStore ?? SharedPrefsLocalStore()).load();
  final wirdPlan = WirdPlan.decode(
    safePrefsString(prefs, statsWirdPlanPrefsKey),
  );
  final hifzEvents = statsEventsFromHifzJson(
    safePrefsString(prefs, statsHifzPlanPrefsKey),
  );
  final log = await (statsLogStore ?? SharedPrefsStatsLogStore()).load();
  final quizEvents = statsEventsFromQuizHistoryJson(
    safePrefsString(prefs, statsQuizHistoryPrefsKey),
  );
  return StatsData(
    snapshot: StatsSnapshot.fromLocalState(local).withWirdPlan(wirdPlan),
    events: [...hifzEvents, ...log.entries, ...quizEvents],
  );
}

/// فترة التقرير: نافذة متدحرجة تنتهي اليوم.
enum StatsPeriod {
  week(days: 7, bucketDays: 1),
  month(days: 30, bucketDays: 5);

  const StatsPeriod({required this.days, required this.bucketDays});

  final int days;

  /// أيام كل عمود في الرسم (أسبوع: يوم/عمود، شهر: ٥ أيام/عمود).
  final int bucketDays;

  String get arabicLabel => switch (this) {
    StatsPeriod.week => 'آخر ٧ أيام',
    StatsPeriod.month => 'آخر ٣٠ يومًا',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);
}

/// مجاميع فترة أو عمود واحد.
class StatsTotals {
  const StatsTotals({
    this.memorizedAyahs = 0,
    this.wirdAyahs = 0,
    this.reviewAyahs = 0,
    this.reviews = 0,
    this.sessions = 0,
    this.minutes = 0,
    this.quizzes = 0,
    this.quizQuestions = 0,
    this.quizCorrect = 0,
    this.adhkarCategories = 0,
    this.adhkarRepetitions = 0,
    this.activeDays = 0,
  });

  final int memorizedAyahs;
  final int wirdAyahs;
  final int reviewAyahs;
  final int reviews;
  final int sessions;

  /// دقائق جلسات التسميع وحدها (مدة الاختبار لا تدخلها).
  final int minutes;
  final int quizzes;
  final int quizQuestions;
  final int quizCorrect;

  /// فئات أذكار أُتمّت وتكرارات قيلت فعلًا بضغطات العدّاد.
  final int adhkarCategories;
  final int adhkarRepetitions;

  /// أيام فيها أي نشاط.
  final int activeDays;

  int get totalAyahs => memorizedAyahs + wirdAyahs + reviewAyahs;
}

/// عمود واحد في الرسم: فترة جزئية بمجاميعها.
class StatsBucket {
  const StatsBucket({
    required this.start,
    required this.end,
    required this.totals,
  });

  /// أول يوم في العمود وآخر يوم (شاملًا الطرفين).
  final DateTime start;
  final DateTime end;
  final StatsTotals totals;
}

/// تقرير فترة كاملة مع مقارنة بالفترة السابقة المماثلة.
class StatsReport {
  const StatsReport({
    required this.period,
    required this.start,
    required this.end,
    required this.buckets,
    required this.totals,
    required this.previousTotals,
  });

  final StatsPeriod period;

  /// أول يوم وآخر يوم (اليوم) في النافذة الحالية.
  final DateTime start;
  final DateTime end;
  final List<StatsBucket> buckets;
  final StatsTotals totals;

  /// مجاميع النافذة السابقة مباشرة بنفس الطول.
  final StatsTotals previousTotals;

  /// نسبة التغير عن الفترة السابقة (0.5 = +٥٠٪)؛ null إن كانت
  /// السابقة صفرًا فلا معنى للنسبة.
  static double? _delta(int current, int previous) =>
      previous == 0 ? null : (current - previous) / previous;

  double? get memorizedDelta =>
      _delta(totals.memorizedAyahs, previousTotals.memorizedAyahs);
  double? get wirdDelta => _delta(totals.wirdAyahs, previousTotals.wirdAyahs);
  double? get totalAyahsDelta =>
      _delta(totals.totalAyahs, previousTotals.totalAyahs);
  double? get sessionsDelta => _delta(totals.sessions, previousTotals.sessions);
  double? get quizzesDelta => _delta(totals.quizzes, previousTotals.quizzes);
  double? get adhkarDelta =>
      _delta(totals.adhkarRepetitions, previousTotals.adhkarRepetitions);
  double? get activeDaysDelta =>
      _delta(totals.activeDays, previousTotals.activeDays);
}

StatsTotals _totalsBetween(
  List<StatsEvent> events,
  DateTime from,
  DateTime to,
) {
  var memorized = 0;
  var wird = 0;
  var reviewAyahs = 0;
  var reviews = 0;
  var sessions = 0;
  var minutes = 0;
  var quizzes = 0;
  var quizQuestions = 0;
  var quizCorrect = 0;
  var adhkarCategories = 0;
  var adhkarRepetitions = 0;
  final active = <DateTime>{};
  for (final e in events) {
    if (e.date.isBefore(from) || e.date.isAfter(to)) continue;
    // حدث صفري بالكامل ليس نشاطًا: لا يصنع يومًا نشطًا من لا شيء.
    if (!e.isZero) active.add(e.date);
    switch (e.kind) {
      case StatsKind.memorized:
        memorized += e.ayahs;
      case StatsKind.wird:
        wird += e.ayahs;
      case StatsKind.review:
        reviewAyahs += e.ayahs;
        reviews += e.count;
      case StatsKind.session:
        sessions += e.count;
        minutes += e.minutes;
      case StatsKind.quiz:
        quizzes += e.count;
        quizQuestions += e.items;
        quizCorrect += e.correct;
      case StatsKind.adhkar:
        adhkarCategories += e.count;
        adhkarRepetitions += e.items;
    }
  }
  return StatsTotals(
    memorizedAyahs: memorized,
    wirdAyahs: wird,
    reviewAyahs: reviewAyahs,
    reviews: reviews,
    sessions: sessions,
    minutes: minutes,
    quizzes: quizzes,
    quizQuestions: quizQuestions,
    quizCorrect: quizCorrect,
    adhkarCategories: adhkarCategories,
    adhkarRepetitions: adhkarRepetitions,
    activeDays: active.length,
  );
}

/// بناء تقرير [period] المنتهي في [today] (شاملًا) من أحداث مؤرخة.
/// أحداث المستقبل بعد [today] تُتجاهل.
StatsReport buildStatsReport(
  List<StatsEvent> events, {
  required StatsPeriod period,
  required DateTime today,
}) {
  final end = statsDateOnly(today);
  final start = end.subtract(Duration(days: period.days - 1));
  final previousEnd = start.subtract(const Duration(days: 1));
  final previousStart = previousEnd.subtract(Duration(days: period.days - 1));

  final buckets = <StatsBucket>[];
  var cursor = start;
  while (!cursor.isAfter(end)) {
    final bucketEnd = cursor.add(Duration(days: period.bucketDays - 1));
    final clampedEnd = bucketEnd.isAfter(end) ? end : bucketEnd;
    buckets.add(
      StatsBucket(
        start: cursor,
        end: clampedEnd,
        totals: _totalsBetween(events, cursor, clampedEnd),
      ),
    );
    cursor = clampedEnd.add(const Duration(days: 1));
  }

  return StatsReport(
    period: period,
    start: start,
    end: end,
    buckets: buckets,
    totals: _totalsBetween(events, start, end),
    previousTotals: _totalsBetween(events, previousStart, previousEnd),
  );
}

/// سلسلة أيام النشاط المتتالية المنتهية اليوم أو أمس.
/// حدث صفري لا يصنع يومًا، وحدث مؤرخ غدًا (سفر عبر المناطق
/// الزمنية أو انزياح ساعة الجهاز) يُحسب اليومَ لا كاسرًا
/// للسلسلة: لا عقاب على اختلاف التوقيت. أما مستقبل بعيد
/// (ساعة مستعادة شاذة) فلا يصنع نشاط اليوم من لا شيء.
int statsStreakDays(List<StatsEvent> events, DateTime today) {
  final todayDate = statsDateOnly(today);
  final tomorrow = todayDate.add(const Duration(days: 1));
  final days = {
    for (final e in events)
      if (!e.isZero && !e.date.isAfter(tomorrow))
        e.date.isAfter(todayDate) ? todayDate : e.date,
  };
  var cursor = todayDate;
  if (!days.contains(cursor)) {
    cursor = cursor.subtract(const Duration(days: 1));
    if (!days.contains(cursor)) return 0;
  }
  var streak = 0;
  while (days.contains(cursor)) {
    streak++;
    cursor = cursor.subtract(const Duration(days: 1));
  }
  return streak;
}
