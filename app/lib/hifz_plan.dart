import 'dart:convert';
import 'dart:math' as math;

import 'local_store.dart';
import 'wird.dart';

// خطة الحفظ: سبق / سبقي / منزل + مراجعة متباعدة (SRS).
//
// النموذج تقليدي في تقسيم اليوم إلى ثلاث مهام، مع جدولة متباعدة لكل نطاق:
// - السبق: مقدار جديد كل يوم (آيات أو صفحات يختارها المستخدم)، يبدأ دائمًا
//   من أول فجوة غير محفوظة في اتجاه الخطة، فلا تتكوّن فجوات ولا يتكرر محفوظ.
// - السبقي: دروس الأيام القريبة الماضية (افتراضيًا آخر ٧ أيام) تُراجع يوميًا.
// - المنزل: المحفوظ القديم مقسّم دوريًا على أيام دورة (افتراضيًا ٧) بحيث
//   يُراجع كله مرة في كل دورة، ويُضاف إليه بسقف يومي وأولوية للأطول
//   بلا مراجعة أي نطاق فات استحقاقه أو طال بلا مراجعة خارج حصة
//   اليوم؛ الباقي ينتظر دوره ولا يسقط شيء بالتأخر ولا يتكوّن جدار.
//
// كل نطاق محفوظ (chunk) له فاصل مراجعة يطول مع النجاح/الإتقان ويقصر مع
// التعثر (أسلوب SM-2 مبسّط مثبّت على الفجوة الفعلية منذ آخر مراجعة،
// فلا ينفخ السبقي اليومي والمنزل الأسبوعي الفاصل فوق ما أثبته
// التذكّر)، وموعد استحقاق = آخر مراجعة + الفاصل. المنزل الدوري قد
// يقدّم مراجعة نطاق قبل استحقاقه المتباعد؛ الفاصل يحدّد الاستحقاق
// الإضافي عند التأخر، لا يلغي الدورة.
//
// الحالة كلها محلية وقابلة للحفظ JSON عبر encode/decode كما في WirdPlan؛
// الحفظ الفعلي (SharedPreferences مثلًا) مسؤولية المنسّق في main.dart.
// التواريخ تُعامل كأيام فقط (UTC منتصف الليل) لتجنب انزياح التوقيت الصيفي.

/// طريقة تحديد مقدار السبق اليومي.
enum HifzAmountMode {
  /// عدد آيات ثابت كل يوم.
  ayahs,

  /// عدد صفحات مصحف ثابت كل يوم (يُكمل الصفحة التي يبدأ منها).
  pages,
}

/// اتجاه التقدم في المصحف.
enum HifzDirection {
  /// من نقطة البداية إلى آخر المصحف، ثم يلتف لملء أي فجوات متبقية.
  forward,

  /// من نقطة البداية إلى أول المصحف (مثل الحفظ من الناس رجوعًا)،
  /// ثم يلتف لملء أي فجوات متبقية.
  backward,
}

/// نتيجة تسميع نطاق واحد.
enum ReviewOutcome {
  /// إتقان: الفاصل يطول أكثر وسهولة النطاق ترتفع.
  mastered,

  /// نجاح: الفاصل يطول بالمعدل المعتاد.
  passed,

  /// تعثر: الفاصل يقصر لمراجعة قريبة (بسقف أسبوع) وسهولة النطاق تنخفض.
  struggled,
}

/// نوع مهمة اليوم.
enum HifzTaskKind { sabaq, sabqi, manzil }

/// اتجاه آخر تعديل تكيفي للحمل.
enum HifzAdjustmentKind { lightened, increased }

/// مصدر النتائج التي قادت آخر تعديل تكيفي، لشرح رحيم يميز
/// التقييم اليدوي من تسميع AI. [mixed] = الاثنان معًا.
enum HifzAdjustmentSource { manual, ai, mixed }

/// إشارة نتيجة تسميع AI مؤكدة بما يكفي لتغذية تكييف الحمل وحده.
///
/// لا تقيّم نطاقًا ولا تمسّ فواصل المراجعة المتباعدة ولا تعلّم
/// مهمة منجزة: أثرها الوحيد في [_adaptAfter] كصوت واحد ضمن
/// النتائج الأخيرة. اشتقاقها من نتيجة التحليل (واستبعاد غير
/// المؤكد والتجريبي) في hifz_ai_signal.dart؛ هنا تُحفظ فقط.
/// [jobId] لمنع احتساب النتيجة نفسها مرتين (إعادة تشغيل/استئناف).
class HifzAiSignal {
  const HifzAiSignal({
    required this.date,
    required this.outcome,
    required this.jobId,
  });

  final DateTime date;
  final ReviewOutcome outcome;
  final String jobId;

  Map<String, dynamic> toJson() => {
    'date': _formatDate(date),
    'outcome': outcome.name,
    'job': jobId,
  };

  static HifzAiSignal? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final date = _parseDate(json['date']);
    final outcome = ReviewOutcome.values.asNameMap()[json['outcome']];
    final job = json['job'];
    if (date == null ||
        outcome == null ||
        job is! String ||
        job.isEmpty ||
        job.length > 128) {
      return null;
    }
    return HifzAiSignal(date: date, outcome: outcome, jobId: job);
  }

  @override
  bool operator ==(Object other) =>
      other is HifzAiSignal &&
      other.date == date &&
      other.outcome == outcome &&
      other.jobId == jobId;

  @override
  int get hashCode => Object.hash(date, outcome, jobId);
}

/// حالة التكييف الرحيم للحمل وأيام الراحة.
///
/// المستوى [level] من ‎-3‎ إلى ‎+2‎: كل خطوة ‎٢٠٪‎ من مقدار السبق الذي
/// اختاره المستخدم، فالسقف ‎+٤٠٪‎ والأرضية ‎٤٠٪‎ من المقدار، ولا يتجاوز
/// التكييف اختيار المستخدم بأكثر من ذلك أبدًا. عند مستوى سالب يتسع
/// السبقي وتقصر دورة المنزل فيزيد وزن المراجعة بدل الجديد. إيقاف
/// [enabled] يعيد الحمل فورًا إلى اختيار المستخدم كما هو، ويبقى
/// المستوى محفوظًا إن أعاد التفعيل. أيام الراحة [restDays] بلا مهام
/// وبلا لوم، ولا تمسّ التقدم ولا تكسر سلسلة الأيام.
class HifzAdaptiveState {
  const HifzAdaptiveState({
    this.enabled = true,
    this.level = 0,
    this.restDays = const [],
    this.lastAdjustmentKind,
    this.lastAdjustmentOn,
    this.lastAdjustmentSource,
  });

  static const int minLevel = -3;
  static const int maxLevel = 2;

  final bool enabled;
  final int level;
  final List<DateTime> restDays;
  final HifzAdjustmentKind? lastAdjustmentKind;
  final DateTime? lastAdjustmentOn;

  /// مصدر نتائج آخر تعديل؛ null لنسخ قديمة قبل تمييز المصدر،
  /// فيُستخدم الشرح العام بلا نسبة ليدوي أو AI.
  final HifzAdjustmentSource? lastAdjustmentSource;

  HifzAdaptiveState copyWith({
    bool? enabled,
    int? level,
    List<DateTime>? restDays,
    HifzAdjustmentKind? lastAdjustmentKind,
    DateTime? lastAdjustmentOn,
    HifzAdjustmentSource? lastAdjustmentSource,
  }) => HifzAdaptiveState(
    enabled: enabled ?? this.enabled,
    level: level ?? this.level,
    restDays: restDays ?? this.restDays,
    lastAdjustmentKind: lastAdjustmentKind ?? this.lastAdjustmentKind,
    lastAdjustmentOn: lastAdjustmentOn ?? this.lastAdjustmentOn,
    lastAdjustmentSource: lastAdjustmentSource ?? this.lastAdjustmentSource,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'level': level,
    'restDays': [for (final d in restDays) _formatDate(d)],
    if (lastAdjustmentKind != null) 'lastKind': lastAdjustmentKind!.name,
    if (lastAdjustmentOn != null) 'lastOn': _formatDate(lastAdjustmentOn!),
    if (lastAdjustmentSource != null) 'lastSource': lastAdjustmentSource!.name,
  };

  static HifzAdaptiveState? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final enabled = json['enabled'];
    final level = json['level'];
    final rawRest = json['restDays'];
    if (enabled is! bool ||
        level is! int ||
        level < minLevel ||
        level > maxLevel ||
        rawRest is! List<dynamic> ||
        rawRest.length > 3660) {
      return null;
    }
    final rest = <DateTime>{};
    for (final entry in rawRest) {
      final date = _parseDate(entry);
      if (date == null) return null;
      rest.add(date);
    }
    HifzAdjustmentKind? kind;
    if (json['lastKind'] != null) {
      kind = HifzAdjustmentKind.values.asNameMap()[json['lastKind']];
      if (kind == null) return null;
    }
    DateTime? lastOn;
    if (json['lastOn'] != null) {
      lastOn = _parseDate(json['lastOn']);
      if (lastOn == null) return null;
    }
    HifzAdjustmentSource? source;
    if (json['lastSource'] != null) {
      source = HifzAdjustmentSource.values.asNameMap()[json['lastSource']];
      if (source == null) return null;
    }
    return HifzAdaptiveState(
      enabled: enabled,
      level: level,
      restDays: List.unmodifiable(rest.toList()..sort()),
      lastAdjustmentKind: kind,
      lastAdjustmentOn: lastOn,
      lastAdjustmentSource: source,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HifzAdaptiveState &&
      other.enabled == enabled &&
      other.level == level &&
      // أيام الراحة مجموعة لا قائمة مرتبة: الترتيب لا يغيّر
      // المعنى، والتكرار لا يصنع يومًا آخر. المقارنة القديمة
      // (طول + احتواء) ساوَت [أ،أ] بـ[أ،ب]، وhash المرتب
      // خالف المساواة فدخلت النسختان مجموعة واحدة معًا.
      other.restDays.toSet().length == restDays.toSet().length &&
      other.restDays.toSet().containsAll(restDays) &&
      other.lastAdjustmentKind == lastAdjustmentKind &&
      other.lastAdjustmentOn == lastAdjustmentOn &&
      other.lastAdjustmentSource == lastAdjustmentSource;

  @override
  int get hashCode => Object.hash(
    enabled,
    level,
    Object.hashAllUnordered(restDays.toSet()),
    lastAdjustmentKind,
    lastAdjustmentOn,
    lastAdjustmentSource,
  );
}

/// إعدادات خطة الحفظ كما يختارها المستخدم.
class HifzSettings {
  factory HifzSettings({
    HifzAmountMode mode = HifzAmountMode.ayahs,
    int amountPerDay = 10,
    int sabqiDays = 7,
    int manzilCycleDays = 7,
    AyahPosition start = const AyahPosition(surah: 1, ayah: 1),
    HifzDirection direction = HifzDirection.forward,
  }) {
    if (amountPerDay < 1 || amountPerDay > 6236) {
      throw ArgumentError.value(
        amountPerDay,
        'amountPerDay',
        'must be 1..6236',
      );
    }
    if (sabqiDays < 0 || sabqiDays > 30) {
      throw ArgumentError.value(sabqiDays, 'sabqiDays', 'must be 0..30');
    }
    if (manzilCycleDays < 1 || manzilCycleDays > 30) {
      throw ArgumentError.value(
        manzilCycleDays,
        'manzilCycleDays',
        'must be 1..30',
      );
    }
    return HifzSettings._(
      mode: mode,
      amountPerDay: amountPerDay,
      sabqiDays: sabqiDays,
      manzilCycleDays: manzilCycleDays,
      start: start,
      direction: direction,
    );
  }

  const HifzSettings._({
    required this.mode,
    required this.amountPerDay,
    required this.sabqiDays,
    required this.manzilCycleDays,
    required this.start,
    required this.direction,
  });

  final HifzAmountMode mode;

  /// مقدار السبق اليومي: آيات أو صفحات حسب [mode].
  final int amountPerDay;

  /// عدد أيام الدروس القريبة التي تدخل السبقي (0 = بلا سبقي).
  final int sabqiDays;

  /// طول دورة المنزل بالأيام: يُراجع المحفوظ القديم كله مرة كل دورة.
  final int manzilCycleDays;

  /// أول آية يبدأ منها السبق.
  final AyahPosition start;
  final HifzDirection direction;

  HifzSettings copyWith({
    HifzAmountMode? mode,
    int? amountPerDay,
    int? sabqiDays,
    int? manzilCycleDays,
    AyahPosition? start,
    HifzDirection? direction,
  }) => HifzSettings(
    mode: mode ?? this.mode,
    amountPerDay: amountPerDay ?? this.amountPerDay,
    sabqiDays: sabqiDays ?? this.sabqiDays,
    manzilCycleDays: manzilCycleDays ?? this.manzilCycleDays,
    start: start ?? this.start,
    direction: direction ?? this.direction,
  );

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'amountPerDay': amountPerDay,
    'sabqiDays': sabqiDays,
    'manzilCycleDays': manzilCycleDays,
    'start': start.toJson(),
    'direction': direction.name,
  };

  static HifzSettings? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final mode = HifzAmountMode.values.asNameMap()[json['mode']];
    final direction = HifzDirection.values.asNameMap()[json['direction']];
    final amount = json['amountPerDay'];
    final sabqi = json['sabqiDays'];
    final cycle = json['manzilCycleDays'];
    final start = AyahPosition.fromJson(json['start']);
    if (mode == null ||
        direction == null ||
        amount is! int ||
        sabqi is! int ||
        cycle is! int ||
        start == null) {
      return null;
    }
    try {
      return HifzSettings(
        mode: mode,
        amountPerDay: amount,
        sabqiDays: sabqi,
        manzilCycleDays: cycle,
        start: start,
        direction: direction,
      );
    } on ArgumentError {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is HifzSettings &&
      other.mode == mode &&
      other.amountPerDay == amountPerDay &&
      other.sabqiDays == sabqiDays &&
      other.manzilCycleDays == manzilCycleDays &&
      other.start == start &&
      other.direction == direction;

  @override
  int get hashCode => Object.hash(
    mode,
    amountPerDay,
    sabqiDays,
    manzilCycleDays,
    start,
    direction,
  );
}

/// نطاق محفوظ واحد (درس سبق سابق أو جزء من محفوظ سابق للخطة)،
/// وله حالة جدولة متباعدة خاصة به.
class HifzChunk {
  const HifzChunk({
    required this.startGlobal,
    required this.endGlobal,
    required this.learnedOn,
    required this.intervalDays,
    required this.easeFactor,
    required this.repetitions,
    required this.lapses,
    required this.dueOn,
    this.lastReviewedOn,
  });

  /// موضع أول/آخر آية في المصحف كله (0-based، شامل الطرفين).
  final int startGlobal;
  final int endGlobal;

  /// يوم حفظ النطاق أول مرة (أو يوم افتراضي للمحفوظ السابق للخطة).
  final DateTime learnedOn;

  /// فاصل المراجعة الحالي بالأيام.
  final int intervalDays;

  /// عامل السهولة (SM-2): يرتفع بالإتقان وينخفض بالتعثر.
  final double easeFactor;

  /// عدد المراجعات الناجحة المتتالية تقريبًا (ينقص عند التعثر).
  final int repetitions;

  /// عدد مرات التعثر.
  final int lapses;

  /// موعد الاستحقاق المتباعد القادم.
  final DateTime dueOn;
  final DateTime? lastReviewedOn;

  int get ayahCount => endGlobal - startGlobal + 1;

  HifzChunk copyWith({
    int? intervalDays,
    double? easeFactor,
    int? repetitions,
    int? lapses,
    DateTime? dueOn,
    DateTime? lastReviewedOn,
  }) => HifzChunk(
    startGlobal: startGlobal,
    endGlobal: endGlobal,
    learnedOn: learnedOn,
    intervalDays: intervalDays ?? this.intervalDays,
    easeFactor: easeFactor ?? this.easeFactor,
    repetitions: repetitions ?? this.repetitions,
    lapses: lapses ?? this.lapses,
    dueOn: dueOn ?? this.dueOn,
    lastReviewedOn: lastReviewedOn ?? this.lastReviewedOn,
  );

  Map<String, dynamic> toJson() => {
    's': startGlobal,
    'e': endGlobal,
    'learned': _formatDate(learnedOn),
    'interval': intervalDays,
    'ease': easeFactor,
    'reps': repetitions,
    'lapses': lapses,
    'due': _formatDate(dueOn),
    if (lastReviewedOn != null) 'reviewed': _formatDate(lastReviewedOn!),
  };

  static HifzChunk? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final s = json['s'], e = json['e'];
    final interval = json['interval'];
    final ease = json['ease'];
    final reps = json['reps'], lapses = json['lapses'];
    final learned = _parseDate(json['learned']);
    final due = _parseDate(json['due']);
    // reviewed حاضر تالف لا يُبتلع كأنه غائب: غيابه يعني «لا
    // مراجعة فعلية» فيُحسب الاستحقاق من learned/due، وابتلاع
    // تاريخ مراجعة حقيقي مشوّه يغيّر الفاصل التالي صمتًا.
    final reviewed = _parseDate(json['reviewed']);
    if (json['reviewed'] != null && reviewed == null) return null;
    if (s is! int ||
        e is! int ||
        s < 0 ||
        e < s ||
        e > 6235 ||
        interval is! int ||
        interval < 1 ||
        interval > 365 ||
        ease is! num ||
        !ease.isFinite ||
        ease < 1.0 ||
        ease > 3.0 ||
        reps is! int ||
        reps < 0 ||
        reps > 100000 ||
        lapses is! int ||
        lapses < 0 ||
        lapses > 100000 ||
        learned == null ||
        due == null) {
      return null;
    }
    // تواريخ مستحيلة في كل عملية شرعية (سبق/تقييم/ضمّ/دمج
    // متداخل): مراجعة قبل الحفظ، أو استحقاق لا يتجاوز يوم
    // الحفظ. قبولها كان يبني استحقاقًا فائتًا منذ الحفظ أو
    // فجوة مراجعة سالبة تُثبّت على يوم فيقصّر الفاصل صمتًا.
    if (!due.isAfter(learned) ||
        (reviewed != null && reviewed.isBefore(learned))) {
      return null;
    }
    return HifzChunk(
      startGlobal: s,
      endGlobal: e,
      learnedOn: learned,
      intervalDays: interval,
      easeFactor: ease.toDouble(),
      repetitions: reps,
      lapses: lapses,
      dueOn: due,
      lastReviewedOn: reviewed,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HifzChunk &&
      other.startGlobal == startGlobal &&
      other.endGlobal == endGlobal &&
      other.learnedOn == learnedOn &&
      other.intervalDays == intervalDays &&
      other.easeFactor == easeFactor &&
      other.repetitions == repetitions &&
      other.lapses == lapses &&
      other.dueOn == dueOn &&
      other.lastReviewedOn == lastReviewedOn;

  @override
  int get hashCode => Object.hash(
    startGlobal,
    endGlobal,
    learnedOn,
    intervalDays,
    easeFactor,
    repetitions,
    lapses,
    dueOn,
    lastReviewedOn,
  );
}

/// حدث إنجاز: إتمام سبق أو تقييم نطاق في يوم معين.
/// يُستخدم لتعليم مهام اليوم كمنجزة، ومنع التقييم المزدوج في اليوم نفسه،
/// وحساب سلسلة الأيام المتتالية.
class HifzEvent {
  const HifzEvent({
    required this.date,
    required this.chunkStartGlobal,
    required this.kind,
    required this.outcome,
  });

  final DateTime date;

  /// بداية النطاق المنجز؛ للسبق هي بداية درس اليوم.
  final int chunkStartGlobal;
  final HifzTaskKind kind;
  final ReviewOutcome outcome;

  Map<String, dynamic> toJson() => {
    'date': _formatDate(date),
    'chunk': chunkStartGlobal,
    'kind': kind.name,
    'outcome': outcome.name,
  };

  static HifzEvent? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final date = _parseDate(json['date']);
    final chunk = json['chunk'];
    final kind = HifzTaskKind.values.asNameMap()[json['kind']];
    final outcome = ReviewOutcome.values.asNameMap()[json['outcome']];
    if (date == null ||
        chunk is! int ||
        chunk < 0 ||
        chunk > 6235 ||
        kind == null ||
        outcome == null) {
      return null;
    }
    return HifzEvent(
      date: date,
      chunkStartGlobal: chunk,
      kind: kind,
      outcome: outcome,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HifzEvent &&
      other.date == date &&
      other.chunkStartGlobal == chunkStartGlobal &&
      other.kind == kind &&
      other.outcome == outcome;

  @override
  int get hashCode => Object.hash(date, chunkStartGlobal, kind, outcome);
}

/// نطاق واحد داخل مهمة اليوم، جاهز للعرض والتقييم.
class HifzRange {
  const HifzRange({
    required this.kind,
    required this.startGlobal,
    required this.endGlobal,
    required this.start,
    required this.end,
    required this.startPage,
    required this.endPage,
    required this.done,
    this.chunk,
    this.overdue = false,
  });

  final HifzTaskKind kind;
  final int startGlobal;
  final int endGlobal;
  final AyahPosition start;
  final AyahPosition end;
  final int startPage;
  final int endPage;

  /// أُنجز/قُيّم اليوم بالفعل.
  final bool done;

  /// النطاق المحفوظ صاحب هذا النطاق؛ null للسبق قبل إنجازه.
  final HifzChunk? chunk;

  /// مراجعة إضافية ذات أولوية: فات استحقاقها أو طالت بلا
  /// مراجعة، لا حصة دورة اليوم.
  final bool overdue;

  int get ayahCount => endGlobal - startGlobal + 1;
  int get pageCount => endPage - startPage + 1;
}

/// مهام يوم واحد: السبق والسبقي والمنزل.
class HifzDayTasks {
  const HifzDayTasks({
    required this.date,
    required this.sabaq,
    required this.sabqi,
    required this.manzil,
    this.isRestDay = false,
    this.deferredOverdueCount = 0,
  });

  /// يوم راحة اختاره المستخدم: لا مهام، بلا لوم وبلا أثر على التقدم.
  final bool isRestDay;

  /// مستحق متأخر لم يُعرض اليوم لسقف العرض اليومي، ينتظر دوره
  /// في الأيام التالية بالأولوية؛ لا يسقط ولا يُحذف أبدًا.
  final int deferredOverdueCount;

  final DateTime date;

  /// سبق اليوم؛ null إن اكتمل حفظ المصحف كله.
  /// إن أُنجز اليوم يظهر منجزًا ولا يُولّد سبق ثانٍ في اليوم نفسه.
  final HifzRange? sabaq;
  final List<HifzRange> sabqi;
  final List<HifzRange> manzil;

  List<HifzRange> get all => [?sabaq, ...sabqi, ...manzil];

  int get totalAyahs => all.fold(0, (sum, r) => sum + r.ayahCount);
  int get doneCount => all.where((r) => r.done).length;
  bool get isComplete => all.isNotEmpty && all.every((r) => r.done);
}

/// خطة الحفظ كاملة: إعدادات + نطاقات محفوظة + سجل إنجاز.
/// غير قابلة للتعديل؛ كل عملية ترجع خطة جديدة ليحفظها المنسّق.
class HifzPlan {
  HifzPlan._({
    required this.index,
    required this.settings,
    required this.startDate,
    required List<HifzChunk> chunks,
    required List<HifzEvent> events,
    this.adaptive = const HifzAdaptiveState(),
    List<HifzAiSignal> aiSignals = const [],
  }) : chunks = List.unmodifiable(chunks),
       events = List.unmodifiable(events),
       aiSignals = List.unmodifiable(aiSignals);

  /// إنشاء خطة جديدة، مع بذر المحفوظ المحلي الحالي إن وُجد:
  /// الآيات المعلّمة محفوظة في [memorized] تصبح نطاقات قديمة تدخل المنزل
  /// مباشرة (لا السبقي)، باستحقاق بعد دورة كاملة حتى تصلها حصص المنزل أولًا. السبق يبدأ من أول فجوة، فلا فجوات ولا تكرار.
  factory HifzPlan.create({
    required WirdMushafIndex index,
    required HifzSettings settings,
    required DateTime startDate,
    Set<AyahPosition> memorized = const {},
  }) {
    _checkStart(index, settings);
    final start = _dateOnly(startDate);
    final plan = HifzPlan._(
      index: index,
      settings: settings,
      startDate: start,
      chunks: const [],
      events: const [],
    );
    return plan.absorbMemorized(memorized, on: start);
  }

  /// فهرس المصحف للتحويل بين المواضع؛ لا يُحفظ في JSON.
  final WirdMushafIndex index;
  final HifzSettings settings;
  final DateTime startDate;
  final List<HifzChunk> chunks;
  final List<HifzEvent> events;

  /// حالة التكييف الرحيم وأيام الراحة؛ تُحفظ مع الخطة في JSON نفسه،
  /// فتشملها النسخة الاحتياطية والحذف الشامل القائمان لمفتاح الخطة.
  final HifzAdaptiveState adaptive;

  /// إشارات تسميع AI المؤكدة الأخيرة (تغذي تكييف الحمل وحده،
  /// لا التقييم ولا المراجعة). تُحفظ مع الخطة في JSON نفسه،
  /// فتشملها النسخة الاحتياطية والحذف الشامل القائمان.
  final List<HifzAiSignal> aiSignals;

  static const _maxIntervalDays = 180;
  static const _minEase = 1.3;
  static const _maxEase = 2.8;
  static const _initialEase = 2.5;

  // ----- إحصاءات -----

  int get memorizedAyahs => chunks.fold(0, (sum, c) => sum + c.ayahCount);
  int get remainingAyahs => index.totalAyahs - memorizedAyahs;
  double get progressFraction =>
      index.totalAyahs == 0 ? 0 : memorizedAyahs / index.totalAyahs;
  bool get isComplete => remainingAyahs <= 0;

  /// المستوى الفعلي: صفر عند إيقاف التكييف يدويًا.
  int get effectiveAdaptiveLevel => adaptive.enabled ? adaptive.level : 0;

  /// معامل حمل السبق: ‎١ ± ٠٫٢‎ لكل خطوة، بسقف ‎+٤٠٪‎ وأرضية ‎٤٠٪‎.
  double get sabaqLoadFactor => 1 + 0.2 * effectiveAdaptiveLevel;

  /// أيام السبقي الفعلية: تتسع عند التخفيف فيزيد وزن المراجعة،
  /// ولا تنقص أبدًا عن اختيار المستخدم. صفر المستخدم (بلا سبقي) يُحترم.
  int get effectiveSabqiDays {
    final level = effectiveAdaptiveLevel;
    if (level >= 0 || settings.sabqiDays == 0) return settings.sabqiDays;
    return math.min(30, settings.sabqiDays + (-level) * 2);
  }

  /// دورة المنزل الفعلية: تقصر عند التخفيف فتتكرر مراجعة القديم أكثر،
  /// ولا تطول أبدًا عن اختيار المستخدم.
  int get effectiveManzilCycleDays {
    final level = effectiveAdaptiveLevel;
    if (level >= 0) return settings.manzilCycleDays;
    return math.max(1, settings.manzilCycleDays + level);
  }

  bool isRestDay(DateTime date) => adaptive.restDays.contains(_dateOnly(date));

  /// تقدير أيام إنهاء السبق بالمقدار الحالي (تقريبي في وضع الصفحات).
  int get estimatedSabaqDays {
    if (isComplete) return 0;
    final perDay = switch (settings.mode) {
      HifzAmountMode.ayahs => settings.amountPerDay,
      // متوسط آيات الصفحة في المصحف كله.
      HifzAmountMode.pages =>
        settings.amountPerDay * index.totalAyahs / index.totalPages,
    };
    return (remainingAyahs / (perDay * sabaqLoadFactor)).ceil();
  }

  /// سلسلة أيام الإنجاز المتتالية المنتهية اليوم أو أمس.
  /// أيام الراحة تجسر السلسلة ولا تكسرها ولا تُحسب فيها؛ الراحة
  /// ليست انقطاعًا ولا تُقابل بلوم.
  int streakDays(DateTime today) {
    final days = {for (final e in events) _dateOnly(e.date)};
    final rest = adaptive.restDays.toSet();
    var cursor = _dateOnly(today);
    var streak = 0;
    var first = true;
    while (!cursor.isBefore(startDate)) {
      if (days.contains(cursor)) {
        streak++;
      } else if (rest.contains(cursor)) {
        // راحة: تجسر ولا تُحسب.
      } else if (first) {
        // اليوم لم يُنجز بعد؛ السلسلة تُقاس حتى أمس.
      } else {
        break;
      }
      first = false;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  // ----- توليد مهام اليوم -----

  HifzDayTasks tasksFor(DateTime date) {
    final today = _dateOnly(date);
    // قبل يوم بدء الخطة لا مهام أصلًا (ساعة رجعت/استعادة): كان
    // يُعرض سبق ومراجعات بأزرار تقييم لا أثر لها، لأن الإنجاز
    // والتقييم قبل البدء مرفوضان في completeSabaq/gradeChunk،
    // فيبدو التطبيق معطّلًا. الفراغ هنا هو الصدق نفسه.
    if (today.isBefore(startDate)) {
      return HifzDayTasks(
        date: today,
        sabaq: null,
        sabqi: const [],
        manzil: const [],
      );
    }
    if (isRestDay(today)) {
      return HifzDayTasks(
        date: today,
        sabaq: null,
        sabqi: const [],
        manzil: const [],
        isRestDay: true,
      );
    }
    final doneToday = [
      for (final e in events)
        if (_dateOnly(e.date) == today) e.chunkStartGlobal,
    ];
    final manzilDoneToday = [
      for (final e in events)
        if (_dateOnly(e.date) == today && e.kind == HifzTaskKind.manzil)
          e.chunkStartGlobal,
    ];
    // حدث اليوم قد يبدأ داخل نطاق لا عند بدايته: دمج مزامنة
    // متداخل يبقي حدث بداية النطاق الأصغر داخل نطاق الاتحاد
    // (انظر _parseParts)، ومطابقة البداية وحدها كانت تعرض
    // النطاق غير منجز بأزرار تقيّمه ثانية في اليوم نفسه.
    bool doneIn(HifzChunk chunk, List<int> starts) =>
        starts.any((g) => g >= chunk.startGlobal && g <= chunk.endGlobal);

    HifzRange rangeOf(
      HifzChunk chunk,
      HifzTaskKind kind, {
      bool overdue = false,
      bool? done,
    }) => HifzRange(
      kind: kind,
      startGlobal: chunk.startGlobal,
      endGlobal: chunk.endGlobal,
      start: index.positionAt(chunk.startGlobal),
      end: index.positionAt(chunk.endGlobal),
      startPage: index.pageAt(chunk.startGlobal),
      endPage: index.pageAt(chunk.endGlobal),
      done: done ?? doneIn(chunk, doneToday),
      chunk: chunk,
      overdue: overdue,
    );

    // السبق: درس اليوم المنجز إن وجد، وإلا أول فجوة غير محفوظة.
    HifzRange? sabaq;
    final learnedToday = chunks.where((c) => _dateOnly(c.learnedOn) == today);
    // درس مؤرخ بعد اليوم (ساعة رجعت بعد إنجازه) يمنع سبقًا
    // ثانيًا في completeSabaq؛ عرض فجوة جديدة بأزرار إنجاز
    // لا أثر لها كان يبدو تعطّلًا، فيُعرض الدرس نفسه منجزًا.
    final learnedLater = chunks.where(
      (c) => _dateOnly(c.learnedOn).isAfter(today),
    );
    if (learnedToday.isNotEmpty || learnedLater.isNotEmpty) {
      // درس اليوم هو آخر ما حُفظ اليوم في اتجاه الخطة؛ وبلا
      // درس اليوم فأقرب درس لاحق هو الذي يحجز سبق اليوم.
      final pool = learnedToday.isNotEmpty
          ? learnedToday.toList()
          : (learnedLater.toList()..sort(
              (a, b) =>
                  _dateOnly(a.learnedOn).compareTo(_dateOnly(b.learnedOn)),
            ));
      final chunk = learnedToday.isNotEmpty ? _ordered(pool).last : pool.first;
      // محفوظ اليوم منجز بتعريفه ولو غاب حدثه (دمج/استعادة):
      // completeSabaq يرفض سبقًا ثانيًا، فلا أزرار ميتة عليه.
      sabaq = rangeOf(chunk, HifzTaskKind.sabaq, done: true);
    } else {
      final next = _nextSabaqRange();
      if (next != null) {
        sabaq = HifzRange(
          kind: HifzTaskKind.sabaq,
          startGlobal: next.$1,
          endGlobal: next.$2,
          start: index.positionAt(next.$1),
          end: index.positionAt(next.$2),
          startPage: index.pageAt(next.$1),
          endPage: index.pageAt(next.$2),
          done: false,
        );
      }
    }

    final sabqi = <HifzRange>[];
    final old = <HifzChunk>[];
    for (final chunk in chunks) {
      final age = today.difference(_dateOnly(chunk.learnedOn)).inDays;
      if (age >= 1 && age <= effectiveSabqiDays) {
        sabqi.add(rangeOf(chunk, HifzTaskKind.sabqi));
      } else if (age > effectiveSabqiDays) {
        old.add(chunk);
      }
      // age == 0 هو سبق اليوم؛ age < 0 (تاريخ مستقبلي) يُتجاهل.
    }
    sabqi.sort((a, b) => _compareGlobal(a.startGlobal, b.startGlobal));

    // المنزل: مراجعة إضافية ذات أولوية أولًا، ثم حصة الدورة بترتيب
    // المصحف، بلا تكرار. الإضافي هو ما فات استحقاقه المتباعد أو
    // طال بلا مراجعة أكثر من دورة ويومين (انحراف حدود التقسيم مع
    // نمو المحفوظ قد يتخطى حصة نطاق دورة كاملة، فلا يُترك للنسيان).
    // عرضه مسقوف يوميًا (بين ٥ و١٥، بقدر حصة اليوم تقريبًا) حتى
    // لا يتحول التراكم بعد غياب إلى جدار مهام؛ الباقي ينتظر دوره
    // بالأولوية نفسها (الأطول بلا مراجعة أولًا) ولا يسقط أبدًا،
    // وعدده في deferredOverdueCount لشرح رحيم في الواجهة.
    // معايرة اصطناعية موسومة: docs/hifz-srs-calibration-synthetic.md
    final manzil = <HifzRange>[];
    var deferredOverdueCount = 0;
    if (old.isNotEmpty) {
      final ordered = _ordered(old);
      final groups = _partition(ordered, effectiveManzilCycleDays);
      final dayOffset = today.difference(startDate).inDays;
      final slice = groups[dayOffset % groups.length];
      final inSlice = {for (final c in slice) c.startGlobal};
      // مرساة آخر مراجعة: الفعلية إن عُرفت، وإلا الاستحقاق ناقص
      // الفاصل (للمضموم بلا تاريخ مراجعة: يوم ضمه، فلا يظهر
      // كمنسي منذ زمن ولا يُختلق له تاريخ مراجعة محفوظ).
      int daysSinceReview(HifzChunk chunk) => today
          .difference(
            _dateOnly(
              chunk.lastReviewedOn ??
                  chunk.dueOn.subtract(Duration(days: chunk.intervalDays)),
            ),
          )
          .inDays;
      final extras =
          [
            for (final chunk in ordered)
              if (!inSlice.contains(chunk.startGlobal) &&
                  (_dateOnly(chunk.dueOn).isBefore(today) ||
                      daysSinceReview(chunk) > effectiveManzilCycleDays + 2))
                chunk,
          ]..sort((a, b) {
            final byStaleness = daysSinceReview(b)
                .compareTo(daysSinceReview(a));
            if (byStaleness != 0) return byStaleness;
            final byEase = a.easeFactor.compareTo(b.easeFactor);
            if (byEase != 0) return byEase;
            return _compareGlobal(a.startGlobal, b.startGlobal);
          });
      final extrasCap = slice.length.clamp(5, 15);
      // ما قُيّم اليوم من الإضافي يحسب من سقف اليوم ويظهر منجزًا:
      // تقييمه كان يخرجه من المرشحين فيحل محله مؤجل آخر في اليوم
      // نفسه، فيُعاد ملء السقف بلا نهاية ويتحول التراكم جدارًا
      // مهما أنجز المستخدم، ولا يكتمل يومه أبدًا. نطاق منزل قُيّم
      // اليوم وليس في حصة اليوم هو إضافي اليوم (الواجهة لا تعرض
      // غيره)؛ إن تغيرت الحصة بعده بضمّ أو تكييف بقي منجزًا ظاهرًا
      // بدل أن يختفي إنجازه.
      final gradedExtras = [
        for (final chunk in ordered)
          if (!inSlice.contains(chunk.startGlobal) &&
              doneIn(chunk, manzilDoneToday))
            chunk,
      ];
      final pendingCap = math.max(0, extrasCap - gradedExtras.length);
      deferredOverdueCount = math.max(0, extras.length - pendingCap);
      for (final chunk in gradedExtras) {
        manzil.add(rangeOf(chunk, HifzTaskKind.manzil, overdue: true));
      }
      for (final chunk in extras.take(pendingCap)) {
        manzil.add(rangeOf(chunk, HifzTaskKind.manzil, overdue: true));
      }
      for (final chunk in slice) {
        manzil.add(rangeOf(chunk, HifzTaskKind.manzil));
      }
    }

    return HifzDayTasks(
      date: today,
      sabaq: sabaq,
      sabqi: List.unmodifiable(sabqi),
      manzil: List.unmodifiable(manzil),
      deferredOverdueCount: deferredOverdueCount,
    );
  }

  // ----- عمليات الإنجاز والتقييم -----

  /// إنجاز سبق اليوم بنتيجته؛ يصبح نطاقًا محفوظًا يدخل السبقي غدًا.
  /// لا أثر إن أُنجز سبق اليوم بالفعل أو اكتمل المصحف.
  HifzPlan completeSabaq(DateTime date, ReviewOutcome outcome) {
    final today = _dateOnly(date);
    // يوم الراحة يبقى راحة؛ إلغاؤه أولًا إن أراد المستخدم الحفظ فيه.
    if (isRestDay(today)) return this;
    // انزياح ساعة للخلف (أو عبور خط تاريخ غربًا) بعد إنجاز سبق:
    // بلا هذا كان اليوم المكرر يولّد سبقًا ثانيًا مؤرخًا قبل سبق
    // موجود أصلًا، فيتضاعف درس اليوم وينكسر ترتيب السبقي.
    // وقبل يوم بدء الخطة لا سبق أصلًا (استعادة/ساعة شاذة).
    if (today.isBefore(startDate)) return this;
    if (chunks.any((c) => !_dateOnly(c.learnedOn).isBefore(today))) {
      return this;
    }
    final next = _nextSabaqRange();
    if (next == null) return this;
    final interval = outcome == ReviewOutcome.mastered ? 2 : 1;
    final chunk = HifzChunk(
      startGlobal: next.$1,
      endGlobal: next.$2,
      learnedOn: today,
      intervalDays: interval,
      easeFactor: outcome == ReviewOutcome.struggled
          ? _initialEase - 0.2
          : _initialEase,
      repetitions: 0,
      lapses: outcome == ReviewOutcome.struggled ? 1 : 0,
      dueOn: today.add(Duration(days: interval)),
      lastReviewedOn: today,
    );
    return _copy(
      chunks: [...chunks, chunk],
      events: [
        ...events,
        HifzEvent(
          date: today,
          chunkStartGlobal: chunk.startGlobal,
          kind: HifzTaskKind.sabaq,
          outcome: outcome,
        ),
      ],
    )._adaptAfter(today);
  }

  /// تقييم نطاق محفوظ (سبقي أو منزل) وتحديث فاصله المتباعد:
  /// النجاح/الإتقان يطيلان الفاصل من الفجوة الفعلية، والتعثر يقصّره لمراجعة قريبة.
  /// التقييم الثاني للنطاق نفسه في اليوم نفسه بلا أثر، حتى لا يتضخم
  /// الفاصل بضغطات متكررة. يوم الراحة يبقى راحة بلا أثر (كما في
  /// [completeSabaq] و[recordAiSignal])، ولا يُقيَّم نطاق قبل يوم
  /// حفظه (انزياح ساعة/استعادة) فيُختلق له حدث سبق وتكييف.
  HifzPlan gradeChunk(
    int chunkStartGlobal,
    ReviewOutcome outcome,
    DateTime date,
  ) {
    final today = _dateOnly(date);
    if (isRestDay(today)) return this;
    final i = chunks.indexWhere((c) => c.startGlobal == chunkStartGlobal);
    if (i < 0) return this;
    if (today.isBefore(_dateOnly(chunks[i].learnedOn))) return this;
    // تقييم مؤرخ قبل آخر مراجعة فعلية (ساعة رجعت للخلف) كان
    // يعيد حساب الفاصل من فجوة سالبة مثبّتة على يوم واحد فيقصّره
    // ويرجع بالاستحقاق للخلف؛ وقبل بدء الخطة لا تقييم أصلًا.
    final lastReviewed = chunks[i].lastReviewedOn;
    if (today.isBefore(startDate) ||
        (lastReviewed != null && today.isBefore(_dateOnly(lastReviewed)))) {
      return this;
    }
    // حدث اليوم داخل النطاق يمنع تقييمه ثانية ولو لم يبدأ عند
    // بدايته: حدث نطاق أصغر اندمج متداخلًا في المزامنة يبقى
    // داخل نطاق الاتحاد، ومطابقة البداية وحدها كانت تضخّم
    // الفاصل بتقييمين في اليوم نفسه.
    if (events.any(
      (e) =>
          _dateOnly(e.date) == today &&
          e.chunkStartGlobal >= chunks[i].startGlobal &&
          e.chunkStartGlobal <= chunks[i].endGlobal,
    )) {
      return this;
    }
    final chunk = chunks[i];
    final graded = _applyOutcome(chunk, outcome, today);
    final age = today.difference(_dateOnly(chunk.learnedOn)).inDays;
    final kind = age <= 0
        ? HifzTaskKind.sabaq
        : age <= effectiveSabqiDays
        ? HifzTaskKind.sabqi
        : HifzTaskKind.manzil;
    return _copy(
      chunks: [...chunks]..[i] = graded,
      events: [
        ...events,
        HifzEvent(
          date: today,
          chunkStartGlobal: chunkStartGlobal,
          kind: kind,
          outcome: outcome,
        ),
      ],
    )._adaptAfter(today);
  }

  /// تسجيل إشارة تسميع AI مؤكدة (اشتقاقها واستبعاد غير المؤكد
  /// والتجريبي في hifz_ai_signal.dart) لتغذية تكييف الحمل وحده:
  /// لا تقيّم نطاقًا، ولا تنقص مراجعة، ولا تعلّم مهمة منجزة،
  /// ولا تمسّ تقدمًا. ضمانات رحيمة:
  /// - التكييف متوقف باختيار المستخدم: لا تُسجَّل أصلًا، فلا قفزة
  ///   مفاجئة عند إعادة تفعيله لاحقًا.
  /// - يوم راحة: لا تُسجَّل؛ الراحة تبقى راحة بلا أثر وبلا لوم.
  /// - النتيجة نفسها ([HifzAiSignal.jobId]) مرة واحدة مهما تكرر
  ///   وصولها (استئناف/إعادة تشغيل)، وإشارة AI واحدة في اليوم
  ///   كحد أقصى حتى لا تُضخَّم النتيجة بتكرار التحليل.
  /// - تُنسى الإشارات الأقدم من ٩٠ يومًا (نوافذ التكييف ١٤ يومًا).
  /// ترجع الخطة نفسها إن لم تُسجَّل الإشارة لأي سبب أعلاه.
  HifzPlan recordAiSignal(HifzAiSignal signal) {
    final today = _dateOnly(signal.date);
    if (!adaptive.enabled || isRestDay(today)) return this;
    // نتيجة اكتملت قبل إنشاء الخطة لا تصوّت على حملها: استئناف
    // متابعة مهمة قديمة بعد إنشاء خطة جديدة كان يحسبها دليلًا
    // على أداء داخل خطة لم تكن موجودة وقتها.
    if (today.isBefore(startDate)) return this;
    if (signal.jobId.isEmpty || signal.jobId.length > 128) return this;
    if (aiSignals.any((s) => s.jobId == signal.jobId)) return this;
    if (aiSignals.any((s) => _dateOnly(s.date) == today)) return this;
    var kept = [
      for (final s in aiSignals)
        if (!s.date.isBefore(today.subtract(const Duration(days: 90)))) s,
      HifzAiSignal(date: today, outcome: signal.outcome, jobId: signal.jobId),
    ];
    // سقف قراءة JSON نفسه (٣٦٦): إشارات مستقبلية متراكمة بانزياح
    // ساعة متكرر لا تجعل الخطة المحفوظة غير قابلة للقراءة.
    if (kept.length > 366) kept = kept.sublist(kept.length - 366);
    return _copy(aiSignals: kept)._adaptAfter(today);
  }

  /// تقييم التكييف بعد كل تسميع/مراجعة، بقواعد رحيمة محافظة:
  /// - تعثر متكرر (‎٣‎ مرات فأكثر عبر يومين فأكثر خلال ‎٧‎ أيام،
  ///   وأكثر من نصف النتائج تعثر — التعادل دليل ملتبس لا يحرّك
  ///   الحمل، فلا تتغلب إشارة AI منحازة على تقييم يدوي ناجح
  ///   مساوٍ لها في العدد): يخف الحمل خطوة وتزيد المراجعة.
  ///   يوم واحد صعب لا يغيّر شيئًا.
  /// - إتقان مستقر (‎٥‎ مرات فأكثر عبر ‎٥‎ أيام فأكثر خلال ‎١٤‎ يومًا،
  ///   بلا تعثر في آخر ‎٧‎ أيام): يزيد الحمل خطوة واحدة بسقف ‎+٤٠٪‎.
  ///   أيام الإتقان الخمسة تمنع زيادة مبكرة على عيّنة أول أيام الخطة.
  ///
  /// العتبات معايرة بمحاكاة اصطناعية موسومة فقط (متعلمون
  /// افتراضيون، لا بشر ولا نموذج حقيقي؛ انظر
  /// docs/hifz-adaptive-calibration-synthetic.md)، والأثر صفر
  /// حتى باك إند حقيقي وبيانات حقيقية بموافقة ومراجعة معلم.
  /// - فترة تهدئة بين التعديلات (‎٣‎ أيام للتخفيف، ‎٧‎ للزيادة) حتى
  ///   لا يتذبذب الحمل ولا يفاجئ المستخدم. لا مقارنة بأحد، ولا عقاب:
  ///   التخفيف لا يحذف تقدمًا والزيادة لا تُفرض فوق السقف.
  ///
  /// النتائج المحسوبة: التقييمات اليدوية وإشارات AI المؤكدة معًا
  /// بالعتبات نفسها، ويُحفظ مصدر النتائج القائدة للتعديل
  /// (يدوي/AI/مختلط) لشرح يميّز المصدر بلا لوم. سقف ‎+٤٠٪‎
  /// وأرضية ‎٤٠٪‎ من اختيار المستخدم يبقيان مهما كان المصدر،
  /// والمراجعة لا تنقص أبدًا: عند التخفيف تتسع، وعند الزيادة
  /// تبقى كما اختارها المستخدم.
  HifzPlan _adaptAfter(DateTime today) {
    if (!adaptive.enabled) return this;
    bool cooledDown(int days) {
      final last = adaptive.lastAdjustmentOn;
      return last == null || today.difference(_dateOnly(last)).inDays >= days;
    }

    // صوت واحد لكل نتيجة داخل نافذتي ٧/١٤ يومًا فقط، بمرور واحد
    // بلا تخصيص لكل حدث في سجل العمر كله: التقييم الواحد لا يجب أن
    // تكلفته تنمو مع سنوات الاستخدام. الدلالة كما هي تمامًا.
    final weekStart = today.subtract(const Duration(days: 6));
    final fortnightStart = today.subtract(const Duration(days: 13));
    var weekCount = 0;
    var struggledCount = 0;
    var struggledFromAi = 0;
    final struggledDays = <DateTime>{};
    var fortnightCount = 0;
    var masteredCount = 0;
    var masteredFromAi = 0;
    final masteredDays = <DateTime>{};
    void tally(DateTime date, ReviewOutcome outcome, bool fromAi) {
      final day = _dateOnly(date);
      if (day.isAfter(today) || day.isBefore(fortnightStart)) return;
      fortnightCount++;
      if (outcome == ReviewOutcome.mastered) {
        masteredCount++;
        masteredDays.add(day);
        if (fromAi) masteredFromAi++;
      }
      if (day.isBefore(weekStart)) return;
      weekCount++;
      if (outcome == ReviewOutcome.struggled) {
        struggledCount++;
        struggledDays.add(day);
        if (fromAi) struggledFromAi++;
      }
    }

    for (final e in events) {
      tally(e.date, e.outcome, false);
    }
    for (final s in aiSignals) {
      tally(s.date, s.outcome, true);
    }
    HifzAdjustmentSource sourceOf(int driving, int fromAi) => fromAi == 0
        ? HifzAdjustmentSource.manual
        : fromAi == driving
        ? HifzAdjustmentSource.ai
        : HifzAdjustmentSource.mixed;

    if (adaptive.level > HifzAdaptiveState.minLevel &&
        cooledDown(3) &&
        struggledCount >= 3 &&
        struggledDays.length >= 2 &&
        struggledCount * 2 > weekCount) {
      return _copy(
        adaptive: adaptive.copyWith(
          level: adaptive.level - 1,
          lastAdjustmentKind: HifzAdjustmentKind.lightened,
          lastAdjustmentOn: today,
          lastAdjustmentSource: sourceOf(struggledCount, struggledFromAi),
        ),
      );
    }

    if (adaptive.level < HifzAdaptiveState.maxLevel &&
        cooledDown(7) &&
        masteredCount >= 5 &&
        masteredDays.length >= 5 &&
        struggledCount == 0 &&
        masteredCount * 5 >= fortnightCount * 4) {
      return _copy(
        adaptive: adaptive.copyWith(
          level: adaptive.level + 1,
          lastAdjustmentKind: HifzAdjustmentKind.increased,
          lastAdjustmentOn: today,
          lastAdjustmentSource: sourceOf(masteredCount, masteredFromAi),
        ),
      );
    }
    return this;
  }

  /// إيقاف التكييف أو إعادة تفعيله يدويًا. الإيقاف يعيد الحمل فورًا
  /// إلى مقدار المستخدم ومراجعته كما اختارهما، بلا فقدان أي تقدم.
  HifzPlan withAdaptiveEnabled(bool enabled) => adaptive.enabled == enabled
      ? this
      : _copy(adaptive: adaptive.copyWith(enabled: enabled));

  /// جعل [date] يوم راحة أو إلغاء راحته. الراحة لا تحذف شيئًا:
  /// المهام تُخفى ذلك اليوم فقط ويستأنف السبق من موضعه نفسه بعده.
  HifzPlan withRestDay(DateTime date, {required bool rest}) {
    final day = _dateOnly(date);
    final has = adaptive.restDays.contains(day);
    if (has == rest) return this;
    final days = [...adaptive.restDays];
    if (rest) {
      days.add(day);
      days.sort();
      // سقف قراءة JSON نفسه (٣٦٦٠): راحة يومية لعشر سنوات كانت
      // تجعل الخطة المحفوظة غير قابلة للقراءة. يسقط الأقدم وحده؛
      // راحة ماضية بعيدة لا أثر لها في مهام اليوم ولا سلسلته القريبة.
      if (days.length > 3660) {
        days.removeRange(0, days.length - 3660);
      }
    } else {
      days.remove(day);
    }
    return _copy(
      adaptive: adaptive.copyWith(restDays: List.unmodifiable(days)),
    );
  }

  HifzChunk _applyOutcome(
    HifzChunk chunk,
    ReviewOutcome outcome,
    DateTime today,
  ) {
    // الفاصل يُثبَّت على الفجوة الفعلية منذ آخر مراجعة، لا على
    // الفاصل المعلن وحده: السبقي اليومي وحصة المنزل الأسبوعية
    // يراجعان النطاق قبل استحقاقه المتباعد بكثير، فالنمو الكامل
    // عند كل مراجعة مبكرة كان ينفخ الفاصل إلى سقفه (١٨٠ يومًا)
    // بينما الفجوة الفعلية يوم أو أسبوع، فيختفي الاستحقاق ولا
    // يظهر التراكم بعد غياب. النجاح بعد فجوة قصيرة يثبت تذكّرًا
    // لتلك الفجوة، فيُبنى الفاصل التالي عليها؛ والنجاح في موعده
    // أو بعده ينمو من الفاصل المعلن كالمعتاد بلا مكافأة إضافية
    // على التأخر. معايرة اصطناعية موسومة فقط:
    // docs/hifz-srs-calibration-synthetic.md
    final elapsed = math.max(
      1,
      today
          .difference(_dateOnly(chunk.lastReviewedOn ?? chunk.learnedOn))
          .inDays,
    );
    final base = math.min(chunk.intervalDays, elapsed);
    // العدّادات تتشبع عند سقف قراءة JSON (١٠٠٠٠٠) فلا تجعل
    // تقييمًا واحدًا الخطة المحفوظة غير قابلة للقراءة.
    final (interval, ease, reps, lapses) = switch (outcome) {
      ReviewOutcome.mastered => (
        _growInterval(chunk, base: base, mastered: true),
        // إتقان مبكر جدًا دليل أضعف: سهولة ترتفع ببطء حتى لا
        // تبلغ سقفها من مراجعات سبقي يومية وحدها.
        math.min(
          _maxEase,
          chunk.easeFactor + (elapsed >= chunk.intervalDays ? 0.15 : 0.05),
        ),
        math.min(100000, chunk.repetitions + 1),
        chunk.lapses,
      ),
      ReviewOutcome.passed => (
        _growInterval(chunk, base: base, mastered: false),
        chunk.easeFactor,
        math.min(100000, chunk.repetitions + 1),
        chunk.lapses,
      ),
      ReviewOutcome.struggled => (
        // تعثر يعيد النطاق لمراجعة قريبة بسقف أسبوع: تنصيف فاصل
        // طويل وحده كان يترك المتعثر ٩٠ يومًا بلا استحقاق.
        (base ~/ 2).clamp(1, 7),
        math.max(_minEase, chunk.easeFactor - 0.2),
        math.max(0, chunk.repetitions - 1),
        math.min(100000, chunk.lapses + 1),
      ),
    };
    return chunk.copyWith(
      intervalDays: interval,
      easeFactor: ease,
      repetitions: reps,
      lapses: lapses,
      dueOn: today.add(Duration(days: interval)),
      lastReviewedOn: today,
    );
  }

  int _growInterval(
    HifzChunk chunk, {
    required int base,
    required bool mastered,
  }) {
    final grown = math.max(
      base + (mastered ? 2 : 1),
      (base * chunk.easeFactor * (mastered ? 1.25 : 1)).round(),
    );
    return math.min(_maxIntervalDays, grown);
  }

  /// ضمّ آيات معلّمة محفوظة محليًا لم تدخل الخطة بعد (مزامنة):
  /// تُقسّم مقاطعها المتصلة إلى نطاقات بمقدار السبق وتدخل المنزل مباشرة
  /// باستحقاق بعد دورة كاملة. لا تحذف شيئًا إن أُلغي تعليم آية؛
  /// سجل الخطة يبقى كما هو.
  HifzPlan absorbMemorized(
    Set<AyahPosition> memorized, {
    required DateTime on,
  }) {
    // ساعة رجعت لما قبل إنشاء الخطة: الضمّ يُؤرَّخ بيوم البدء لا
    // بيوم لم توجد فيه الخطة، وإلا وُلدت نطاقات باستحقاق فائت
    // أصلًا فظهرت «متأخرة» فور ضمّها. (الإنشاء نفسه يمرّ هنا
    // بيوم البدء فلا يتغير.)
    final onDay = _dateOnly(on);
    final today = onDay.isBefore(startDate) ? startDate : onDay;
    final covered = _coveredGlobals();
    final fresh = <int>{};
    for (final position in memorized) {
      // موضع مستحيل (سورة خارج ١..١١٤ أو آية صفر/سالبة/فوق طول
      // السورة) يُتجاهل: آية صفر كانت تبني نطاقًا يبدأ قبل المصحف
      // فترفضه قراءة JSON لاحقًا وتضيع الخطة كلها، وسورة مستحيلة
      // كانت ترمي بدل التجاهل المعلن.
      if (!position.isValidPosition) continue;
      final global = index.globalOf(position);
      if (!covered.contains(global)) fresh.add(global);
    }
    if (fresh.isEmpty) return this;

    // مقاطع متصلة من الآيات الجديدة.
    final sorted = fresh.toList()..sort();
    final runs = <(int, int)>[];
    var runStart = sorted.first, prev = sorted.first;
    for (final global in sorted.skip(1)) {
      if (global == prev + 1) {
        prev = global;
      } else {
        runs.add((runStart, prev));
        runStart = prev = global;
      }
    }
    runs.add((runStart, prev));

    final learnedOn = today.subtract(Duration(days: effectiveSabqiDays + 1));
    final added = <HifzChunk>[];
    for (final run in runs) {
      for (final part in _splitRun(run.$1, run.$2)) {
        added.add(
          HifzChunk(
            startGlobal: part.$1,
            endGlobal: part.$2,
            learnedOn: learnedOn,
            intervalDays: settings.manzilCycleDays,
            easeFactor: _initialEase,
            // محفوظ سابق للخطة: نفترض مراجعة سابقة واحدة على الأقل،
            // فيطول فاصله عند أول نجاح بدل أن يقصر.
            repetitions: 1,
            lapses: 0,
            // الاستحقاق بعد دورة كاملة: حصة الدورة تصل كل نطاق قبل
            // استحقاقه، فلا يُسحب مبكرًا كمستحق ثم يتكرر في حصته.
            dueOn: today.add(Duration(days: settings.manzilCycleDays)),
          ),
        );
      }
    }
    return _copy(chunks: [...chunks, ...added]);
  }

  /// تغيير الإعدادات (المقدار/السبقي/الدورة)؛ النطاقات والسجل كما هي.
  /// نقطة بداية مستحيلة تُرفض كما عند الإنشاء، فلا يبني السبق
  /// التالي نطاقًا خارج المصحف.
  HifzPlan withSettings(HifzSettings newSettings) {
    _checkStart(index, newSettings);
    return _copy(settings: newSettings);
  }

  HifzPlan _copy({
    HifzSettings? settings,
    List<HifzChunk>? chunks,
    List<HifzEvent>? events,
    HifzAdaptiveState? adaptive,
    List<HifzAiSignal>? aiSignals,
  }) {
    // سقف الأحداث نفسه الذي تقبله قراءة JSON (٥٠٠٠٠): تقييم عشرات
    // النطاقات يوميًا كان يبلغه في نحو سنتين، فتُحفظ خطة ترفضها
    // القراءة التالية وتضيع كلها. يبقى الأحدث (نوافذ التكييف
    // والسلسلة القريبة) ويسقط الأقدم وحده، كما في دمج المزامنة.
    final keptEvents = events ?? this.events;
    return HifzPlan._(
      index: index,
      settings: settings ?? this.settings,
      startDate: startDate,
      chunks: chunks ?? this.chunks,
      events: keptEvents.length > 50000
          ? keptEvents.sublist(keptEvents.length - 50000)
          : keptEvents,
      adaptive: adaptive ?? this.adaptive,
      aiSignals: aiSignals ?? this.aiSignals,
    );
  }

  // ----- حسابات داخلية -----

  int _compareGlobal(int a, int b) =>
      settings.direction == HifzDirection.forward
      ? a.compareTo(b)
      : b.compareTo(a);

  List<HifzChunk> _ordered(List<HifzChunk> list) =>
      [...list]..sort((a, b) => _compareGlobal(a.startGlobal, b.startGlobal));

  Set<int> _coveredGlobals() => {
    for (final chunk in chunks)
      for (var g = chunk.startGlobal; g <= chunk.endGlobal; g++) g,
  };

  /// نطاق السبق التالي: يبدأ من أول آية غير محفوظة عند المسح من نقطة
  /// البداية في اتجاه الخطة (مع الالتفاف لملء الفجوات المتبقية)،
  /// ويمتد بالمقدار المختار دون تجاوز نطاق محفوظ أو حدود المصحف.
  (int, int)? _nextSabaqRange() {
    final covered = _coveredGlobals();
    if (covered.length >= index.totalAyahs) return null;
    final startGlobal = index.globalOf(settings.start);
    final forward = settings.direction == HifzDirection.forward;

    int? cursor;
    if (forward) {
      for (var g = startGlobal; g < index.totalAyahs && cursor == null; g++) {
        if (!covered.contains(g)) cursor = g;
      }
      for (var g = 0; g < startGlobal && cursor == null; g++) {
        if (!covered.contains(g)) cursor = g;
      }
    } else {
      for (var g = startGlobal; g >= 0 && cursor == null; g--) {
        if (!covered.contains(g)) cursor = g;
      }
      for (
        var g = index.totalAyahs - 1;
        g > startGlobal && cursor == null;
        g--
      ) {
        if (!covered.contains(g)) cursor = g;
      }
    }
    if (cursor == null) return null;

    // الحمل التكيفي يطيل/يقصّر طول السبق بمعامله (في وضع الصفحات
    // يطال آيات الصفحة نفسها، فيخف حتى لو اختار المستخدم صفحة واحدة)،
    // ولا يتجاوز أبدًا حدود الفجوة غير المحفوظة.
    if (forward) {
      var gapEnd = index.totalAyahs - 1;
      for (var g = cursor + 1; g <= gapEnd; g++) {
        if (covered.contains(g)) {
          gapEnd = g - 1;
          break;
        }
      }
      final nominalEnd = math.min(gapEnd, switch (settings.mode) {
        HifzAmountMode.ayahs => cursor + settings.amountPerDay - 1,
        HifzAmountMode.pages => _pageEndGlobal(
          math.min(
            index.totalPages,
            index.pageAt(cursor) + settings.amountPerDay - 1,
          ),
        ),
      });
      // في وضع الصفحات مع حمل تكيفي يُحسب المقدار الاسمي من طول
      // الصفحات كاملة من بداية صفحة المؤشر، لا من بقية الصفحة:
      // البقية كانت تتقلص كل يوم (٨٠٪ من ٨٠٪...) فيهبط الحمل
      // دون أرضية ٤٠٪ المعلنة حتى آية واحدة، أو يذوب أثر الزيادة.
      // بلا تكييف يبقى السبق مكملًا لصفحات كاملة كما هو.
      final nominalLength =
          settings.mode == HifzAmountMode.pages && sabaqLoadFactor != 1
          ? nominalEnd - index.pageStartGlobal(index.pageAt(cursor)) + 1
          : nominalEnd - cursor + 1;
      final target = math.max(1, (nominalLength * sabaqLoadFactor).round());
      return (cursor, math.min(gapEnd, cursor + target - 1));
    } else {
      var gapStart = 0;
      for (var g = cursor - 1; g >= gapStart; g--) {
        if (covered.contains(g)) {
          gapStart = g + 1;
          break;
        }
      }
      final nominalStart = math.max(gapStart, switch (settings.mode) {
        HifzAmountMode.ayahs => cursor - settings.amountPerDay + 1,
        HifzAmountMode.pages => index.pageStartGlobal(
          math.max(1, index.pageAt(cursor) - settings.amountPerDay + 1),
        ),
      });
      // كما في الاتجاه الأمامي: طول الصفحات كاملة أساس الحمل
      // التكيفي، لا بقية صفحة المؤشر المتقلصة يومًا بعد يوم.
      final nominalLength =
          settings.mode == HifzAmountMode.pages && sabaqLoadFactor != 1
          ? _pageEndGlobal(index.pageAt(cursor)) - nominalStart + 1
          : cursor - nominalStart + 1;
      final target = math.max(1, (nominalLength * sabaqLoadFactor).round());
      return (math.max(gapStart, cursor - target + 1), cursor);
    }
  }

  int _pageEndGlobal(int page) => page < index.totalPages
      ? index.pageStartGlobal(page + 1) - 1
      : index.totalAyahs - 1;

  /// تقسيم مقطع متصل إلى نطاقات بمقدار السبق، من جهة اتجاه الخطة.
  List<(int, int)> _splitRun(int runStart, int runEnd) {
    final parts = <(int, int)>[];
    if (settings.direction == HifzDirection.forward) {
      var start = runStart;
      while (start <= runEnd) {
        var end = switch (settings.mode) {
          HifzAmountMode.ayahs => start + settings.amountPerDay - 1,
          HifzAmountMode.pages => _pageEndGlobal(
            math.min(
              index.totalPages,
              index.pageAt(start) + settings.amountPerDay - 1,
            ),
          ),
        };
        end = math.min(end, runEnd);
        parts.add((start, end));
        start = end + 1;
      }
    } else {
      var end = runEnd;
      while (end >= runStart) {
        var start = switch (settings.mode) {
          HifzAmountMode.ayahs => end - settings.amountPerDay + 1,
          HifzAmountMode.pages => index.pageStartGlobal(
            math.max(1, index.pageAt(end) - settings.amountPerDay + 1),
          ),
        };
        start = math.max(start, runStart);
        parts.add((start, end));
        end = start - 1;
      }
      return parts.reversed.toList();
    }
    return parts;
  }

  /// تقسيم النطاقات القديمة إلى مجموعات دورة متصلة ومتوازنة بالآيات،
  /// بلا مجموعة فارغة ما دامت النطاقات تكفي. إن قلّت النطاقات عن أيام
  /// الدورة قصرت الدورة عليها، فيوجد منزل كل يوم.
  List<List<HifzChunk>> _partition(List<HifzChunk> ordered, int cycleDays) {
    final groups = math.min(cycleDays, ordered.length);
    if (groups <= 1) return [ordered];
    final prefix = <int>[0];
    for (final chunk in ordered) {
      prefix.add(prefix.last + chunk.ayahCount);
    }
    final total = prefix.last;
    final result = <List<HifzChunk>>[];
    var from = 0;
    for (var k = 1; k < groups; k++) {
      final ideal = total * k / groups;
      // أقرب حدّ نطاق إلى الحصة المثالية، مع ترك نطاق لكل مجموعة باقية.
      var boundary = from + 1;
      final maxBoundary = ordered.length - (groups - k);
      while (boundary < maxBoundary &&
          (prefix[boundary + 1] - ideal).abs() <=
              (prefix[boundary] - ideal).abs()) {
        boundary++;
      }
      result.add(ordered.sublist(from, boundary));
      from = boundary;
    }
    result.add(ordered.sublist(from));
    return result;
  }

  // ----- حفظ JSON -----

  Map<String, dynamic> toJson() => {
    'v': 1,
    'settings': settings.toJson(),
    'startDate': _formatDate(startDate),
    'chunks': [for (final c in chunks) c.toJson()],
    'events': [for (final e in events) e.toJson()],
    'adaptive': adaptive.toJson(),
    if (aiSignals.isNotEmpty)
      'aiSignals': [for (final signal in aiSignals) signal.toJson()],
  };

  static HifzPlan? fromJson(WirdMushafIndex index, Object? json) {
    final parts = _parseParts(json, index: index);
    if (parts == null) return null;
    return HifzPlan._(
      index: index,
      settings: parts.settings,
      startDate: parts.startDate,
      chunks: parts.chunks,
      events: parts.events,
      adaptive: parts.adaptive,
      aiSignals: parts.aiSignals,
    );
  }

  /// تحقق دلالي بلا فهرس مصحف (لاستيراد النسخة الاحتياطية قبل أي
  /// كتابة): نفس قواعد [fromJson] بحدّ آيات المصحف الكلي 6236،
  /// وموضع البدء مُتحقق أصلًا بجدول عدد آيات كل سورة في
  /// [AyahPosition.fromJson]. خطة ترفضها القراءة لا تدخل النسخة.
  static bool isValidJson(Object? json) => _parseParts(json) != null;

  static ({
    HifzSettings settings,
    DateTime startDate,
    List<HifzChunk> chunks,
    List<HifzEvent> events,
    HifzAdaptiveState adaptive,
    List<HifzAiSignal> aiSignals,
  })?
  _parseParts(Object? json, {WirdMushafIndex? index}) {
    final totalAyahs = index?.totalAyahs ?? LocalState.totalAyahs;
    if (json is! Map<String, dynamic>) return null;
    // إصدار حاضر غير الحالي لا يُفسَّر بتخمين (شكل مستقبلي قد
    // يحمل حقولًا لا نعرفها، وقراءته ثم إعادة حفظه يمحوها).
    // غيابه وحده يُتسامح معه لنسخ قديمة، كما في إعدادات الإخفاء.
    if (json['v'] != null && json['v'] != 1) return null;
    final settings = HifzSettings.fromJson(json['settings']);
    final startDate = _parseDate(json['startDate']);
    final rawChunks = json['chunks'];
    final rawEvents = json['events'];
    if (settings == null ||
        (index != null && !_isValidStart(index, settings)) ||
        startDate == null ||
        rawChunks is! List<dynamic> ||
        rawChunks.length > totalAyahs ||
        rawEvents is! List<dynamic> ||
        rawEvents.length > 50000) {
      return null;
    }
    final chunks = <HifzChunk>[];
    for (final entry in rawChunks) {
      final chunk = HifzChunk.fromJson(entry);
      if (chunk == null || chunk.endGlobal >= totalAyahs) return null;
      chunks.add(chunk);
    }
    // نطاقات متداخلة تعني بيانات تالفة؛ لا نبني خطة عليها.
    final sorted = [...chunks]
      ..sort((a, b) => a.startGlobal.compareTo(b.startGlobal));
    for (var i = 1; i < sorted.length; i++) {
      if (sorted[i].startGlobal <= sorted[i - 1].endGlobal) return null;
    }
    // حدث يبدأ خارج كل نطاق محفوظ لا تنتجه عملية شرعية: كان
    // يصوّت في تكييف الحمل ويبني سلسلة أيام لعمل لم يحدث.
    // يُسقط وحده وتبقى الخطة وتقدمها، كما في المكرر أدناه.
    // حدث بداية نطاق اندمج متداخلًا في المزامنة يبقى: بدايته
    // داخل نطاق الاتحاد وإن لم تعد بداية نطاق قائم.
    final covered = List<bool>.filled(totalAyahs, false);
    // يوم حفظ النطاق المغطي لكل موضع: حدث مؤرخ قبل حفظ نطاقه
    // مستحيل في كل عملية شرعية (إنجاز السبق يوم الحفظ نفسه،
    // والتقييم لا يسبقه، ودمج المتداخل يأخذ أبكر يوم حفظ)،
    // وقبوله كان يصوّت في التكييف ويبني سلسلة لعمل لم يحدث بعد.
    final learnedByGlobal = List<DateTime?>.filled(totalAyahs, null);
    for (final chunk in chunks) {
      for (var g = chunk.startGlobal; g <= chunk.endGlobal; g++) {
        covered[g] = true;
        learnedByGlobal[g] = _dateOnly(chunk.learnedOn);
      }
    }
    final events = <HifzEvent>[];
    // حدث واحد لكل (يوم، نطاق) ثابت في كل عمليات الخطة؛ نسخة
    // مستعادة مكررة الحدث (دمج/تلف) لا تُضاعف صوت التكييف ولا
    // الإحصاء، ويبقى الأشد نتيجة كما في دمج المزامنة، بلا رفض
    // الخطة كلها وفقدان تقدمها.
    final eventIndexByKey = <(String, int), int>{};
    int outcomeRank(ReviewOutcome outcome) => switch (outcome) {
      ReviewOutcome.struggled => 3,
      ReviewOutcome.passed => 2,
      ReviewOutcome.mastered => 1,
    };
    for (final entry in rawEvents) {
      final event = HifzEvent.fromJson(entry);
      if (event == null) return null;
      if (event.chunkStartGlobal >= totalAyahs ||
          !covered[event.chunkStartGlobal] ||
          _dateOnly(event.date)
              .isBefore(learnedByGlobal[event.chunkStartGlobal]!)) {
        continue;
      }
      final key = (_formatDate(event.date), event.chunkStartGlobal);
      final existingIndex = eventIndexByKey[key];
      if (existingIndex == null) {
        eventIndexByKey[key] = events.length;
        events.add(event);
      } else if (outcomeRank(event.outcome) >
          outcomeRank(events[existingIndex].outcome)) {
        events[existingIndex] = event;
      }
    }
    // نسخ قديمة بلا حالة تكييف تُقرأ بالافتراضي؛ حالة موجودة تالفة
    // تُرفض كسائر البيانات حتى لا تُبنى خطة على حمل مجهول.
    var adaptive = const HifzAdaptiveState();
    if (json['adaptive'] != null) {
      final parsed = HifzAdaptiveState.fromJson(json['adaptive']);
      if (parsed == null) return null;
      adaptive = parsed;
    }
    // نسخ قديمة بلا إشارات AI تُقرأ فارغة؛ قائمة موجودة تالفة أو
    // متضخمة تُرفض كسائر البيانات حتى لا تُبنى خطة على إشارات مجهولة.
    final aiSignals = <HifzAiSignal>[];
    if (json['aiSignals'] != null) {
      final rawSignals = json['aiSignals'];
      if (rawSignals is! List<dynamic> || rawSignals.length > 366) {
        return null;
      }
      // إشارة واحدة لكل نتيجة ولكل يوم ثابتة في recordAiSignal؛
      // المكرر في نسخة مستعادة يُسقط وحده حتى لا يتضاعف صوت AI
      // فوق سقفه اليومي، وتبقى الخطة وتقدمها.
      final seenJobs = <String>{};
      final seenDays = <String>{};
      for (final entry in rawSignals) {
        final signal = HifzAiSignal.fromJson(entry);
        if (signal == null) return null;
        if (seenJobs.add(signal.jobId) &&
            seenDays.add(_formatDate(signal.date))) {
          aiSignals.add(signal);
        }
      }
    }
    return (
      settings: settings,
      startDate: startDate,
      chunks: chunks,
      events: events,
      adaptive: adaptive,
      aiSignals: aiSignals,
    );
  }

  /// ترميز نصي جاهز للحفظ المحلي كما في LocalState.encode.
  String encode() => jsonEncode(toJson());

  static HifzPlan? decode(WirdMushafIndex index, String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return fromJson(index, jsonDecode(raw));
    } catch (_) {
      // بيانات محلية تالفة لا يجب أن تمنع فتح التطبيق.
      return null;
    }
  }
}

bool _isValidStart(WirdMushafIndex index, HifzSettings settings) =>
    settings.start.isValidPosition &&
    settings.start.ayah <= index.data.surah(settings.start.surah).ayahCount;

void _checkStart(WirdMushafIndex index, HifzSettings settings) {
  if (!_isValidStart(index, settings)) {
    throw ArgumentError.value(
      settings.start.key,
      'settings.start',
      'ayah beyond surah length',
    );
  }
}

DateTime _dateOnly(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

String _formatDate(DateTime date) {
  final d = _dateOnly(date);
  final month = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  // سنة بأربع خانات دائمًا كما في wird/stats: بلا حشو كانت سنة
  // قبل ١٠٠٠ تُكتب بصيغة يرفضها فكّ مزامنة الخطة الصارم
  // (طول ١٠) فلا تُزامَن خطة سليمة أصلًا.
  return '${d.year.toString().padLeft(4, '0')}-$month-$day';
}

DateTime? _parseDate(Object? raw) {
  if (raw is! String) return null;
  final parts = raw.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  // حدود السنة نفسها في wird/stats: سنة شاذة (١٠٠٠٠+) من نسخة
  // تالفة كانت تُقبل هنا وتُرفض في الإحصاء والمزامنة، ونطاق
  // باستحقاق بعد آلاف السنين لا يظهر مستحقًا أبدًا.
  if (year == null || month == null || day == null || year < 1 || year > 9999) {
    return null;
  }
  final date = DateTime.utc(year, month, day);
  // DateTime يفيض بصمت (شهر ١٣ يصبح يناير التالي)؛ نرفض غير الصحيح.
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}
