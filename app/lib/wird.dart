import 'dart:async' show FutureOr;
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'i18n.dart';

import 'local_store.dart';
import 'quran_data.dart';
import 'design_system.dart';

// الورد اليومي / خطة الختمة: وحدة محلية مستقلة بالكامل.
// الحسابات نقية وقابلة للحفظ JSON؛ الربط بالحفظ المحلي والتنقّل
// مسؤولية المنسّق (main.dart) عبر الـcallbacks في [WirdPage].

/// طريقة تحديد مقدار الورد اليومي.
enum WirdMode {
  /// ختمة خلال عدد أيام محدد، موزّعة على الصفحات بالتساوي.
  durationDays,

  /// عدد صفحات ثابت كل يوم.
  pagesPerDay,

  /// عدد آيات ثابت كل يوم.
  ayahsPerDay,
}

/// استراتيجية إعادة الجدولة عند التأخر عن الخطة.
enum WirdRescheduleStrategy {
  /// توزيع المتبقي بالتساوي على الأيام المتبقية حتى تاريخ النهاية الأصلي.
  /// إن كان تاريخ النهاية قد فات، يُوزّع المتبقي على نفس عدد الأيام
  /// المتبقية بدءًا من اليوم (أي تمديد فعلي بنفس الإيقاع تقريبًا).
  redistribute,

  /// إبقاء مقادير الأيام المتبقية كما هي وترحيل مواعيدها لتبدأ من اليوم،
  /// فيتأخر تاريخ النهاية بمقدار أيام التأخر.
  extend,
}

/// فهرس مشتق من [QuranData]: تحويل بين الموضع العام للآية
/// (0..6235) و(سورة:آية) والصفحة، دون تعديل quran_data.dart.
class WirdMushafIndex {
  WirdMushafIndex._(
    this.data,
    this._offsets,
    this._pageStarts,
    this.totalAyahs,
    this.totalPages,
  );

  factory WirdMushafIndex.fromData(QuranData data) {
    final offsets = <int>[];
    final pageStarts = <int>[];
    var global = 0;
    var currentPage = 0;
    for (final surah in data.surahs) {
      offsets.add(global);
      for (var ayah = 1; ayah <= surah.ayahCount; ayah++) {
        final page = data.pageOf(surah.number, ayah);
        if (page != currentPage) {
          currentPage = page;
          pageStarts.add(global);
        }
        global++;
      }
    }
    return WirdMushafIndex._(data, offsets, pageStarts, global, currentPage);
  }

  final QuranData data;
  final List<int> _offsets;

  /// الموضع العام لأول آية في كل صفحة (الصفحة 1 عند الفهرس 0).
  final List<int> _pageStarts;

  final int totalAyahs;
  final int totalPages;

  /// الموضع العام (0-based) لآية معينة.
  int globalOf(AyahPosition position) =>
      _offsets[position.surah - 1] + position.ayah - 1;

  /// (سورة:آية) عند موضع عام معين.
  AyahPosition positionAt(int global) {
    var lo = 0, hi = _offsets.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (_offsets[mid] <= global) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return AyahPosition(surah: lo + 1, ayah: global - _offsets[lo] + 1);
  }

  /// صفحة المصحف (1..604) التي تقع فيها آية عند موضع عام معين.
  int pageAt(int global) {
    var lo = 0, hi = _pageStarts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (_pageStarts[mid] <= global) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo + 1;
  }

  /// الموضع العام لأول آية في صفحة [page] (1-based).
  int pageStartGlobal(int page) => _pageStarts[page - 1];

  bool isPageStart(int global) => _pageStarts.contains(global);
}

/// ورد يوم واحد: نطاق متصل من الآيات ببداية ونهاية وصفحة لكل منهما.
class WirdDay {
  const WirdDay({
    required this.dayIndex,
    required this.start,
    required this.end,
    required this.startPage,
    required this.endPage,
    required this.startGlobal,
    required this.endGlobal,
  });

  /// رقم اليوم داخل الخطة (1-based).
  final int dayIndex;
  final AyahPosition start;
  final AyahPosition end;
  final int startPage;
  final int endPage;

  /// المواضع العامة الشاملة للبداية والنهاية (0-based).
  final int startGlobal;
  final int endGlobal;

  int get ayahCount => endGlobal - startGlobal + 1;
  int get pageCount => endPage - startPage + 1;

  /// وصف عربي للنطاق، مثل: «من الفاتحة ١ إلى البقرة ١٤١»
  /// (أرقام مشرقية كسياسة الواجهة العربية؛ يُستخدم في نص
  /// إشعار الورد حرفيًا فلا يُوطَّن تلقائيًا).
  String rangeLabel(String Function(int surahNumber) surahName) =>
      'من ${surahName(start.surah)} ${AppLanguage.ar.digits(start.ayah)} '
      'إلى ${surahName(end.surah)} ${AppLanguage.ar.digits(end.ayah)}';

  Map<String, dynamic> toJson() => {
    'day': dayIndex,
    'start': start.toJson(),
    'end': end.toJson(),
    'startPage': startPage,
    'endPage': endPage,
    'startGlobal': startGlobal,
    'endGlobal': endGlobal,
  };

  static WirdDay? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final day = json['day'];
    final start = AyahPosition.fromJson(json['start']);
    final end = AyahPosition.fromJson(json['end']);
    final startPage = json['startPage'];
    final endPage = json['endPage'];
    final startGlobal = json['startGlobal'];
    final endGlobal = json['endGlobal'];
    if (day is! int ||
        start == null ||
        end == null ||
        startPage is! int ||
        endPage is! int ||
        startGlobal is! int ||
        endGlobal is! int) {
      return null;
    }
    if (day < 1 ||
        day > 6236 ||
        startGlobal < 0 ||
        endGlobal < startGlobal ||
        endGlobal > 6235 ||
        startPage < 1 ||
        startPage > 604 ||
        endPage < startPage ||
        endPage > 604) {
      return null;
    }
    return WirdDay(
      dayIndex: day,
      start: start,
      end: end,
      startPage: startPage,
      endPage: endPage,
      startGlobal: startGlobal,
      endGlobal: endGlobal,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WirdDay &&
      other.dayIndex == dayIndex &&
      other.start == start &&
      other.end == end &&
      other.startPage == startPage &&
      other.endPage == endPage &&
      other.startGlobal == startGlobal &&
      other.endGlobal == endGlobal;

  @override
  int get hashCode => Object.hash(
    dayIndex,
    start,
    end,
    startPage,
    endPage,
    startGlobal,
    endGlobal,
  );

  @override
  String toString() =>
      'WirdDay($dayIndex, ${start.key}..${end.key}, '
      'pages $startPage..$endPage)';
}

/// خطة ختمة كاملة: أيام متصلة تغطي المصحف كله دون فجوات أو تكرار،
/// مع تقدم متسلسل (عدد الأيام المنجزة). كائن غير قابل للتعديل؛
/// كل عملية ترجع خطة جديدة ليحفظها المنسّق.
class WirdPlan {
  const WirdPlan._({
    required this.mode,
    required this.value,
    required this.startDate,
    required this.days,
    required this.completedDays,
  });

  /// ختمة خلال [days] يومًا، موزّعة على الصفحات بالتساوي
  /// (حدود الأيام عند بدايات الصفحات). إن زادت الأيام عن عدد الصفحات
  /// يُوزّع بالآيات بالتساوي بدلًا من ترك أيام فارغة.
  factory WirdPlan.byDuration({
    required WirdMushafIndex index,
    required int days,
    DateTime? startDate,
  }) {
    if (days < 1 || days > index.totalAyahs) {
      throw ArgumentError.value(
        days,
        'days',
        'must be between 1 and ${index.totalAyahs}',
      );
    }
    final ranges = days <= index.totalPages
        ? _pageRanges(
            index,
            1,
            index.totalPages,
            _evenSizes(index.totalPages, days),
          )
        : _ayahRanges(
            index,
            0,
            index.totalAyahs - 1,
            _evenSizes(index.totalAyahs, days),
          );
    return WirdPlan._(
      mode: WirdMode.durationDays,
      value: days,
      startDate: _dateOnly(startDate ?? DateTime.now()),
      days: _numbered(index, ranges, 1),
      completedDays: 0,
    );
  }

  /// مقدار يومي ثابت بالصفحات؛ اليوم الأخير قد يكون أقل.
  factory WirdPlan.byPagesPerDay({
    required WirdMushafIndex index,
    required int pagesPerDay,
    DateTime? startDate,
  }) {
    if (pagesPerDay < 1 || pagesPerDay > index.totalPages) {
      throw ArgumentError.value(
        pagesPerDay,
        'pagesPerDay',
        'must be between 1 and ${index.totalPages}',
      );
    }
    final sizes = _fixedSizes(index.totalPages, pagesPerDay);
    return WirdPlan._(
      mode: WirdMode.pagesPerDay,
      value: pagesPerDay,
      startDate: _dateOnly(startDate ?? DateTime.now()),
      days: _numbered(index, _pageRanges(index, 1, index.totalPages, sizes), 1),
      completedDays: 0,
    );
  }

  /// مقدار يومي ثابت بالآيات؛ اليوم الأخير قد يكون أقل.
  factory WirdPlan.byAyahsPerDay({
    required WirdMushafIndex index,
    required int ayahsPerDay,
    DateTime? startDate,
  }) {
    if (ayahsPerDay < 1 || ayahsPerDay > index.totalAyahs) {
      throw ArgumentError.value(
        ayahsPerDay,
        'ayahsPerDay',
        'must be between 1 and ${index.totalAyahs}',
      );
    }
    final sizes = _fixedSizes(index.totalAyahs, ayahsPerDay);
    return WirdPlan._(
      mode: WirdMode.ayahsPerDay,
      value: ayahsPerDay,
      startDate: _dateOnly(startDate ?? DateTime.now()),
      days: _numbered(
        index,
        _ayahRanges(index, 0, index.totalAyahs - 1, sizes),
        1,
      ),
      completedDays: 0,
    );
  }

  final WirdMode mode;

  /// الإعداد الأصلي: عدد الأيام أو الصفحات/الآيات اليومية حسب [mode].
  /// بعد إعادة توزيع خطة مدة يصبح مساويًا لعدد أيام الخطة الجديد.
  final int value;

  /// تاريخ اليوم الأول (تاريخ فقط، دون وقت).
  final DateTime startDate;

  final List<WirdDay> days;

  /// عدد الأيام المنجزة من بداية الخطة بالتسلسل.
  final int completedDays;

  int get totalDays => days.length;
  int get remainingDays => totalDays - completedDays;
  bool get isComplete => completedDays >= totalDays;

  /// آيات أُنجزت فعلًا (حتى نهاية آخر يوم منجز).
  int get completedAyahs =>
      completedDays == 0 ? 0 : days[completedDays - 1].endGlobal + 1;

  int get totalAyahs => days.last.endGlobal + 1;
  int get remainingAyahs => totalAyahs - completedAyahs;

  /// نسبة الإنجاز بالآيات (0..1).
  double get progressFraction =>
      totalAyahs == 0 ? 0 : completedAyahs / totalAyahs;

  int get progressPercent => (progressFraction * 100).round();

  /// ورد اليوم الحالي (أول يوم غير منجز)، أو null عند إتمام الختمة.
  WirdDay? get currentDay => isComplete ? null : days[completedDays];

  /// آخر يوم منجز، أو null إن لم يُنجز شيء بعد.
  WirdDay? get previousDay =>
      completedDays == 0 ? null : days[completedDays - 1];

  /// اليوم التالي لورد اليوم الحالي، أو null إن لم يوجد.
  WirdDay? get nextDay =>
      completedDays + 1 < totalDays ? days[completedDays + 1] : null;

  /// الأيام المنجزة بالترتيب.
  List<WirdDay> get pastDays => days.sublist(0, completedDays);

  /// الأيام القادمة بعد ورد اليوم الحالي.
  List<WirdDay> get upcomingDays => completedDays + 1 >= totalDays
      ? const []
      : days.sublist(completedDays + 1);

  /// الموضع الحالي: بداية ورد اليوم، أو نهاية المصحف عند الإتمام.
  AyahPosition get currentPosition => currentDay?.start ?? days.last.end;

  /// تاريخ نهاية الخطة المجدول.
  DateTime get endDate => _addCalendarDays(startDate, totalDays - 1);

  /// التاريخ المجدول ليوم برقمه (1-based).
  DateTime scheduledDateFor(int dayIndex) =>
      _addCalendarDays(startDate, dayIndex - 1);

  /// عدد الأيام المتأخرة حتى [today]: أيام مجدولة قبل اليوم ولم تُنجز.
  /// ورد اليوم نفسه لا يُعد تأخرًا.
  int daysBehindOn(DateTime today) {
    final elapsed = _calendarDaysBetween(startDate, _dateOnly(today));
    final dueBeforeToday = elapsed.clamp(0, totalDays);
    final behind = dueBeforeToday - completedDays;
    return behind > 0 ? behind : 0;
  }

  bool isBehindOn(DateTime today) => daysBehindOn(today) > 0;

  /// إنجاز ورد اليوم الحالي. عند الإتمام الكامل ترجع الخطة نفسها.
  WirdPlan completeCurrentDay() {
    if (isComplete) return this;
    return _copy(completedDays: completedDays + 1);
  }

  /// التراجع عن إنجاز آخر يوم منجز.
  WirdPlan undoLastCompletion() {
    if (completedDays == 0) return this;
    return _copy(completedDays: completedDays - 1);
  }

  /// إعادة جدولة عند التأخر (أو التقدم) بحيث يصبح ورد اليوم الحالي
  /// مجدولًا في [today]، مع الحفاظ على الأيام المنجزة كما هي.
  WirdPlan reschedule({
    required WirdMushafIndex index,
    required WirdRescheduleStrategy strategy,
    DateTime? today,
  }) {
    if (isComplete) return this;
    final todayDate = _dateOnly(today ?? DateTime.now());
    final newStart = _addCalendarDays(todayDate, -completedDays);

    if (strategy == WirdRescheduleStrategy.extend) {
      return _copy(startDate: newStart);
    }

    // redistribute: الإبقاء على تاريخ النهاية الأصلي إن أمكن.
    final current = currentDay!;
    // خطة صفحات فعلًا: كل أيامها تبدأ عند بداية صفحة. خطة مدة
    // أطول من عدد الصفحات موزعة بالآيات، وبداية يومها الحالي قد
    // تصادف بداية صفحة؛ تحويلها عندئذ إلى صفحات كان يقصّ أيامها
    // المتبقية إلى عدد الصفحات المتبقية فيقدّم النهاية شهورًا
    // ويضاعف المقدار اليومي بدل الحفاظ على تاريخ النهاية.
    final pageAligned =
        mode != WirdMode.ayahsPerDay &&
        days.every((d) => index.isPageStart(d.startGlobal));
    // صفحة اليوم الحالي تُشتق من موضعه العام بالفهرس، لا من
    // حقلها المحفوظ: صفحات محفوظة مزاحة (تلف/استعادة) تجتاز
    // فحوص الشكل في fromJson، والاعتماد عليها هنا كان يبدأ
    // النطاقات الجديدة من صفحة داخل يوم منجز فيتداخل المتبقي
    // مع المنجز أو يترك فجوة.
    final currentStartPage = index.pageAt(current.startGlobal);
    final remainingUnits = pageAligned
        ? index.totalPages - currentStartPage + 1
        : remainingAyahs;
    var count = _calendarDaysBetween(todayDate, endDate) + 1;
    if (count < 1) count = remainingDays;
    // التقدم على الجدول لا يمدّ الخطة: إعادة التوزيع لا تزيد عدد
    // الأيام المتبقية أبدًا (كانت تقسم آخر يوم متبقٍّ على عشرات
    // الأيام الصغيرة إن أُنجزت الخطة مبكرًا).
    if (count > remainingDays) count = remainingDays;
    if (count > remainingUnits) count = remainingUnits;

    final sizes = _evenSizes(remainingUnits, count);
    final ranges = pageAligned
        ? _pageRanges(index, currentStartPage, index.totalPages, sizes)
        : _ayahRanges(index, current.startGlobal, index.totalAyahs - 1, sizes);
    final newDays = [
      ...pastDays,
      ..._numbered(index, ranges, completedDays + 1),
    ];
    return WirdPlan._(
      mode: mode,
      value: mode == WirdMode.durationDays ? newDays.length : value,
      startDate: newStart,
      days: newDays,
      completedDays: completedDays,
    );
  }

  WirdPlan _copy({DateTime? startDate, int? completedDays}) => WirdPlan._(
    mode: mode,
    value: value,
    startDate: startDate ?? this.startDate,
    days: days,
    completedDays: completedDays ?? this.completedDays,
  );

  Map<String, dynamic> toJson() => {
    'v': 1,
    'mode': mode.name,
    'value': value,
    'startDate': _formatDate(startDate),
    'completedDays': completedDays,
    'days': [for (final d in days) d.toJson()],
  };

  /// يرجع null عند أي بيانات تالفة أو غير متصلة، فلا تعيق فتح المصحف.
  ///
  /// إن مُرّر [index] لمصحف كامل (٦٢٣٦ آية/٦٠٤ صفحات) أُصلحت
  /// صفحات كل يوم من مواضعه العامة بدل رفض الخطة أو عرض صفحات
  /// مزاحة: فحوص الشكل وحدها لا تميز صفحات مزاحة رتيبة من
  /// الصحيحة، والتقدم بالآيات سليم فلا يُفقد بإصلاح العرض.
  static WirdPlan? fromJson(Object? json, {WirdMushafIndex? index}) {
    if (json is! Map<String, dynamic>) return null;
    // إصدار مستقبلي معلن لا يُقرأ كأنه الحالي، كبقية المخازن
    // الصارمة؛ غياب الحقل وحده يُتسامح معه لبيانات أقدم.
    if (json.containsKey('v') && json['v'] != 1) return null;
    final rawDays = json['days'];
    // خطة ختمة: يوم على الأقل لكل آية كحد أقصى نظري.
    if (rawDays is! List<dynamic> || rawDays.isEmpty || rawDays.length > 6236) {
      return null;
    }
    var days = <WirdDay>[];
    for (final entry in rawDays) {
      final day = WirdDay.fromJson(entry);
      if (day == null) return null;
      days.add(day);
    }
    if (index != null && index.totalAyahs == 6236 && index.totalPages == 604) {
      days = [
        for (final day in days)
          WirdDay(
            dayIndex: day.dayIndex,
            start: day.start,
            end: day.end,
            startPage: index.pageAt(day.startGlobal),
            endPage: index.pageAt(day.endGlobal),
            startGlobal: day.startGlobal,
            endGlobal: day.endGlobal,
          ),
      ];
    }
    // تحقق من التغطية المتصلة الكاملة للمصحف دون فجوات أو تكرار:
    // خطة مقطوعة/مصنوعة لا تُبنى عليها حسابات تقدم مضللة.
    if (days.first.startGlobal != 0 || days.last.endGlobal != 6235) {
      return null;
    }
    if (days.first.startPage != 1 || days.last.endPage != 604) return null;
    for (var i = 0; i < days.length; i++) {
      if (days[i].dayIndex != i + 1) return null;
      // الموضع (سورة:آية) يجب أن يطابق الموضع العام، وإلا ظهر
      // للمستخدم نطاق غير الذي يُحسب تقدمه عليه.
      if (_globalOfPosition(days[i].start) != days[i].startGlobal ||
          _globalOfPosition(days[i].end) != days[i].endGlobal) {
        return null;
      }
      // كل صفحة يمتد عليها اليوم تحمل آية منه على الأقل.
      if (days[i].pageCount > days[i].ayahCount) return null;
      if (i > 0 &&
          (days[i].startGlobal != days[i - 1].endGlobal + 1 ||
              days[i].startPage < days[i - 1].startPage ||
              days[i].startPage > days[i - 1].endPage + 1)) {
        return null;
      }
    }
    final mode = WirdMode.values.where((m) => m.name == json['mode']);
    final value = json['value'];
    final completed = json['completedDays'];
    final startDate = _parseDate(json['startDate']);
    // مقدار خارج حدود وضعه أو إنجاز خارج أيام الخطة بيانات
    // تالفة لا تُقصّ بصمت: قصّ إنجاز متضخم كان يحوّل خطة
    // مستعادة تالفة إلى ختمة مكتملة ١٠٠٪ لم تُقرأ.
    final maxValue = mode.isEmpty
        ? 0
        : switch (mode.first) {
            WirdMode.pagesPerDay => 604,
            WirdMode.durationDays || WirdMode.ayahsPerDay => 6236,
          };
    if (mode.isEmpty ||
        value is! int ||
        value < 1 ||
        value > maxValue ||
        completed is! int ||
        completed < 0 ||
        completed > days.length ||
        startDate == null) {
      return null;
    }
    return WirdPlan._(
      mode: mode.first,
      value: value,
      startDate: startDate,
      days: days,
      completedDays: completed,
    );
  }

  /// ترميز نصي جاهز للحفظ المحلي كما في LocalState.encode.
  String encode() => jsonEncode(toJson());

  static WirdPlan? decode(String? raw, {WirdMushafIndex? index}) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return fromJson(jsonDecode(raw), index: index);
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) {
    if (other is! WirdPlan ||
        other.mode != mode ||
        other.value != value ||
        other.startDate != startDate ||
        other.completedDays != completedDays ||
        other.days.length != days.length) {
      return false;
    }
    for (var i = 0; i < days.length; i++) {
      if (other.days[i] != days[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(mode, value, startDate, completedDays, Object.hashAll(days));

  @override
  String toString() =>
      'WirdPlan($mode, $value, $completedDays/$totalDays days done)';
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// إضافة أيام تقويمية: `add(Duration(days: n))` على منتصف ليل محلي
/// ينزاح ساعة عند انتقال التوقيت الصيفي (23:00 من اليوم السابق أو
/// 01:00)، فيفسد تاريخ البداية المحفوظ وعدّ أيام التأخر بيوم.
DateTime _addCalendarDays(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

/// فرق الأيام التقويمية بين تاريخين (بلا أثر لطول اليوم الفعلي).
int _calendarDaysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// الموضع العام لموضع (سورة:آية) من أعداد آيات السور وحدها،
/// للتحقق من خطة محفوظة دون تحميل فهرس المصحف.
int _globalOfPosition(AyahPosition position) {
  var global = position.ayah - 1;
  for (var surah = 1; surah < position.surah; surah++) {
    global += AyahPosition.ayahCounts[surah - 1];
  }
  return global;
}

String _formatDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

DateTime? _parseDate(Object? raw) {
  if (raw is! String) return null;
  // صيغة الحفظ وحدها (yyyy-mm-dd): tryParse كان يقبل تواريخ مستحيلة
  // تفيض لشهر آخر (2026-02-31) وطوابع زمنية تنزاح بمنطقة الجهاز.
  final parts = raw.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null || year < 1 || year > 9999) {
    return null;
  }
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

/// أحجام أجزاء متساوية قدر الإمكان: تختلف بواحد على الأكثر، والأكبر أولًا.
List<int> _evenSizes(int total, int parts) {
  final base = total ~/ parts;
  final extra = total % parts;
  return [for (var i = 0; i < parts; i++) base + (i < extra ? 1 : 0)];
}

/// أحجام بمقدار ثابت، والجزء الأخير هو الباقي.
List<int> _fixedSizes(int total, int perPart) {
  final sizes = <int>[];
  var remaining = total;
  while (remaining > 0) {
    final size = remaining < perPart ? remaining : perPart;
    sizes.add(size);
    remaining -= size;
  }
  return sizes;
}

typedef _Range = ({int startGlobal, int endGlobal, int startPage, int endPage});

/// نطاقات أيام محددة بحدود الصفحات، من صفحة [firstPage] إلى [lastPage].
List<_Range> _pageRanges(
  WirdMushafIndex index,
  int firstPage,
  int lastPage,
  List<int> pageSizes,
) {
  final ranges = <_Range>[];
  var page = firstPage;
  for (final size in pageSizes) {
    final endPage = page + size - 1;
    final startGlobal = index.pageStartGlobal(page);
    final endGlobal = endPage < index.totalPages
        ? index.pageStartGlobal(endPage + 1) - 1
        : index.totalAyahs - 1;
    ranges.add((
      startGlobal: startGlobal,
      endGlobal: endGlobal,
      startPage: page,
      endPage: endPage,
    ));
    page = endPage + 1;
  }
  assert(page == lastPage + 1);
  return ranges;
}

/// نطاقات أيام محددة بعدد الآيات، من موضع عام إلى آخر.
List<_Range> _ayahRanges(
  WirdMushafIndex index,
  int firstGlobal,
  int lastGlobal,
  List<int> ayahSizes,
) {
  final ranges = <_Range>[];
  var global = firstGlobal;
  for (final size in ayahSizes) {
    final endGlobal = global + size - 1;
    ranges.add((
      startGlobal: global,
      endGlobal: endGlobal,
      startPage: index.pageAt(global),
      endPage: index.pageAt(endGlobal),
    ));
    global = endGlobal + 1;
  }
  assert(global == lastGlobal + 1);
  return ranges;
}

List<WirdDay> _numbered(
  WirdMushafIndex index,
  List<_Range> ranges,
  int firstDayIndex,
) {
  return [
    for (var i = 0; i < ranges.length; i++)
      WirdDay(
        dayIndex: firstDayIndex + i,
        start: index.positionAt(ranges[i].startGlobal),
        end: index.positionAt(ranges[i].endGlobal),
        startPage: ranges[i].startPage,
        endPage: ranges[i].endPage,
        startGlobal: ranges[i].startGlobal,
        endGlobal: ranges[i].endGlobal,
      ),
  ];
}

/// شاشة الورد/الختمة (جسم فقط، بلا Scaffold؛ يضعها المنسّق داخل هيكله).
///
/// - [plan] الخطة المحفوظة إن وجدت؛ بدونها تظهر شاشة اختيار مدة/مقدار.
/// - [onPlanChanged] يُستدعى مع كل خطة جديدة (إنشاء/إنجاز/إعادة جدولة)
///   ليحفظها المنسّق محليًا، مثلًا عبر `plan.encode()`.
/// - [onCompleteToday] يُستدعى أيضًا عند ضغط «أنجزت ورد اليوم»
///   بالخطة بعد الإنجاز، بعد اكتمال [onPlanChanged] إن كان غير
///   متزامن، فلا يُسجَّل نشاط يوم قبل حفظ تقدمه.
/// - [onUndoCompletion] يُستدعى عند التراجع عن آخر إنجاز بالخطة
///   بعد التراجع (يومه المتراجع عنه هو currentDay فيها).
/// - [today] لتثبيت تاريخ اليوم في الاختبارات.
class WirdPage extends StatefulWidget {
  const WirdPage({
    super.key,
    required this.data,
    this.plan,
    this.onPlanChanged,
    this.onCompleteToday,
    this.onUndoCompletion,
    this.onReadWird,
    this.today,
  });

  final QuranData data;
  final WirdPlan? plan;
  final FutureOr<void> Function(WirdPlan)? onPlanChanged;
  final FutureOr<void> Function(WirdPlan)? onCompleteToday;
  final FutureOr<void> Function(WirdPlan)? onUndoCompletion;

  /// فتح المصحف عند بداية ورد اليوم (زر «اقرأ الورد»)؛
  /// التنقّل مسؤولية المنسّق كما في بقية الـcallbacks.
  final void Function(WirdDay)? onReadWird;
  final DateTime? today;

  @override
  State<WirdPage> createState() => _WirdPageState();
}

class _WirdPageState extends State<WirdPage> {
  WirdPlan? _plan;
  WirdMushafIndex? _index;
  WirdMode _mode = WirdMode.durationDays;
  int _amount = 30;

  /// نموذج إنشاء الخطة في صفحة مستقلة لا على شاشة الورد
  /// (منطق ختمة): شاشة الورد للورد وحده، والإلغاء يرجع إليها
  /// كما هي دون فقدان الخطة الحالية.
  bool _setupOpen = false;

  /// إعادة بناء صفحة الإعداد المدفوعة: محتواها يُبنى مرة عند
  /// الدفع، فتبديل وضع/مقدار بـsetState الشاشة وحدها لا يظهر
  /// فيها (رقائق جامدة على الاختيار الأول).
  StateSetter? _setupSetState;

  void _updateSetup(void Function() change) {
    setState(change);
    _setupSetState?.call(() {});
  }

  /// حفظ جارٍ: يمنع نقرة مزدوجة تُنجز يومين أو تكرر التسجيل.
  bool _busy = false;

  static const _presets = <WirdMode, List<int>>{
    WirdMode.durationDays: [7, 15, 30, 60, 90],
    WirdMode.pagesPerDay: [1, 2, 5, 10, 20],
    WirdMode.ayahsPerDay: [10, 20, 50, 100, 200],
  };

  WirdMushafIndex get index => _index ??= WirdMushafIndex.fromData(widget.data);

  DateTime get _today => widget.today ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _plan = widget.plan;
  }

  @override
  void didUpdateWidget(WirdPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.plan != oldWidget.plan) _plan = widget.plan;
    if (!identical(widget.data, oldWidget.data)) _index = null;
  }

  /// فشل حفظ الخطة يُعلن ولا يصعد خطأً غير ملتقط: الخطة ظاهرة
  /// في الجلسة، لكنها قد لا تبقى بعد الإغلاق فيجب أن يعرف
  /// المستخدم بدل اكتشاف رجوع تقدمه عند الفتح التالي.
  void _announceSaveFailure() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'تعذّر الحفظ على هذا الجهاز؛ التغيير ظاهر الآن لكنه قد لا يبقى بعد إغلاق التطبيق.'
              .tr(context.language),
        ),
      ),
    );
  }

  Future<void> _apply(WirdPlan plan) async {
    // حفظ جارٍ (إنجاز/تراجع/إنشاء/إعادة جدولة): تطبيق ثانٍ أثناءه
    // كان يدهس الخطة الأحدث بخطة مبنية على ما قبل الحفظ، ويصل
    // الحفظان للقرص بترتيب غير مضمون فيعود تقدم مدهوس عند الفتح.
    if (_busy) return;
    setState(() {
      _plan = plan;
      _busy = true;
    });
    // إنشاء من صفحة الإعداد المستقلة: إغلاقها فور قبول الخطة
    // والعودة لشاشة الورد، لا البقاء في النموذج بعد إنشائها.
    if (_setupOpen && mounted) Navigator.of(context).pop();
    try {
      await widget.onPlanChanged?.call(plan);
    } catch (_) {
      _announceSaveFailure();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  int get _maxAmount => switch (_mode) {
    WirdMode.durationDays => index.totalAyahs,
    WirdMode.pagesPerDay => index.totalPages,
    WirdMode.ayahsPerDay => index.totalAyahs,
  };

  void _createPlan() {
    final plan = switch (_mode) {
      WirdMode.durationDays => WirdPlan.byDuration(
        index: index,
        days: _amount,
        startDate: _today,
      ),
      WirdMode.pagesPerDay => WirdPlan.byPagesPerDay(
        index: index,
        pagesPerDay: _amount,
        startDate: _today,
      ),
      WirdMode.ayahsPerDay => WirdPlan.byAyahsPerDay(
        index: index,
        ayahsPerDay: _amount,
        startDate: _today,
      ),
    };
    _apply(plan);
  }

  Future<void> _completeToday() async {
    final plan = _plan;
    if (plan == null || plan.isComplete || _busy) return;
    final updated = plan.completeCurrentDay();
    setState(() {
      _plan = updated;
      _busy = true;
    });
    try {
      // حفظ التقدم أولًا ثم تسجيل النشاط: انقطاع بينهما يفقد سطر
      // إحصاء واحدًا ولا يضاعفه عند إعادة الإنجاز بعد الرجوع.
      // فشل الحفظ نفسه يُعلن ولا يُسجَّل النشاط بعده، وإلا
      // تضاعف الإحصاء حين يعود المستخدم فينجز اليوم نفسه من
      // الخطة غير المحفوظة.
      await widget.onPlanChanged?.call(updated);
    } catch (_) {
      _announceSaveFailure();
      if (mounted) setState(() => _busy = false);
      return;
    }
    try {
      await widget.onCompleteToday?.call(updated);
    } catch (_) {
      // الإحصاء تابع للتقدم المحفوظ؛ فشله لا يلغي الإنجاز.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undoLast() async {
    final plan = _plan;
    if (plan == null || plan.completedDays == 0 || _busy) return;
    final updated = plan.undoLastCompletion();
    setState(() {
      _plan = updated;
      _busy = true;
    });
    try {
      await widget.onPlanChanged?.call(updated);
    } catch (_) {
      // كالإنجاز: فشل الحفظ يُعلن ولا يُحذف تسجيل الإحصاء،
      // وإلا اختلف السجل عن خطة لم تُحفظ أصلًا.
      _announceSaveFailure();
      if (mounted) setState(() => _busy = false);
      return;
    }
    try {
      await widget.onUndoCompletion?.call(updated);
    } catch (_) {
      // الإحصاء تابع للتراجع المحفوظ؛ فشله لا يلغيه.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _surahName(int number) => context.language.surahName(
    number,
    widget.data.surah(number).name,
    widget.data.surah(number).englishName,
  );

  String _rangeLabel(WirdDay day) =>
      context.strings.fmt(context.strings.wirdRangeTemplate, {
        'startName': _surahName(day.start.surah),
        'startAyah': day.start.ayah,
        'endName': _surahName(day.end.surah),
        'endAyah': day.end.ayah,
      });

  Future<void> _openSetup() async {
    if (_setupOpen || _busy) return;
    _setupOpen = true;
    // نطاق اللغة قد يكون داخل الشاشة لا فوق Navigator (كما في
    // الاختبارات المضمّنة): يُلتقط هنا ويُمرَّر للصفحة المدفوعة
    // وإلا ظهرت بلغة افتراضية غير لغة الواجهة.
    final language = context.language;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => AppLanguageScope(
          language: language,
          child: Directionality(
            textDirection: language.textDirection,
            child: Scaffold(
              appBar: AppBar(title: Text(language.strings.wirdNewPlan)),
              // Builder داخل النطاق: سياق routeContext فوقه فلا
              // يرى اللغة الممرَّرة ويعود للافتراضية.
              body: StatefulBuilder(
                builder: (innerContext, setRouteState) {
                  _setupSetState = setRouteState;
                  return SingleChildScrollView(
                    child: _buildSetup(innerContext),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    _setupOpen = false;
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: _plan == null
          ? _buildNoPlan(context)
          : _buildPlan(context, _plan!),
    );
  }

  /// بلا خطة: بطاقة ورد واحدة وزر يفتح إنشاء الخطة في صفحته
  /// المستقلة؛ نموذج الإنشاء نفسه لا يسكن شاشة الورد.
  Widget _buildNoPlan(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.strings;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(s.homeTodayWird, style: theme.textTheme.titleMedium),
            const SizedBox(height: DsSpacing.md),
            FilledButton(
              onPressed: _busy ? null : _openSetup,
              child: Text(s.wirdNewPlan),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSetup(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.strings;
    final unitLabel = switch (_mode) {
      WirdMode.durationDays => s.wirdUnitDuration,
      WirdMode.pagesPerDay => s.wirdUnitPages,
      WirdMode.ayahsPerDay => s.wirdUnitAyahs,
    };
    // Embedded in the main screen's own scroll view: shrink-wrap and
    // never scroll independently, or the viewport gets unbounded height.
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(DsSpacing.lg),
      children: [
        // شرائح تلفّ بدل SegmentedButton: مقاطعه الثلاثة بعرض أدنى
        // ثابت تفيض عن البطاقة على عرض ضيق/خط كبير (مصفوفة الإجهاد).
        Wrap(
          spacing: DsSpacing.sm,
          runSpacing: DsSpacing.sm,
          children: [
            for (final mode in WirdMode.values)
              ChoiceChip(
                label: Text(switch (mode) {
                  WirdMode.durationDays => s.wirdModeDuration,
                  WirdMode.pagesPerDay => s.wirdModePages,
                  WirdMode.ayahsPerDay => s.wirdModeAyahs,
                }),
                selected: _mode == mode,
                // ضغط الوضع المختار أصلًا ليس تبديلًا: كان يعيد
                // المقدار المضبوط بالخطوات لافتراضي الوضع صامتًا
                // فتُنشأ خطة بمقدار لم يختره المستخدم (كما أُصلح
                // في مقدار الحفظ).
                onSelected: (_) {
                  if (_mode == mode) return;
                  _updateSetup(() {
                    _mode = mode;
                    _amount = _presets[_mode]![2];
                  });
                },
              ),
          ],
        ),
        const SizedBox(height: DsSpacing.lg),
        Wrap(
          spacing: DsSpacing.sm,
          children: [
            for (final preset in _presets[_mode]!)
              ChoiceChip(
                label: Text(context.digits(preset)),
                selected: _amount == preset,
                onSelected: (_) => _updateSetup(() => _amount = preset),
              ),
          ],
        ),
        const SizedBox(height: DsSpacing.lg),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // زرا تعديل الكمية بتسمية صريحة، والقيمة تُعلن عند تغيّرها.
            AccessibleIconButton(
              icon: Icons.remove_circle_outline,
              label: s.wirdDecreaseAmount,
              onPressed: _amount > 1
                  ? () => _updateSetup(() => _amount--)
                  : null,
            ),
            // القيمة تلفّ بين الزرين بدل دفع أحدهما خارج البطاقة.
            Flexible(
              child: LiveRegionText(
                '${context.digits(_amount)} $unitLabel',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            AccessibleIconButton(
              icon: Icons.add_circle_outline,
              label: s.wirdIncreaseAmount,
              // سقف المصحف نفسه: فوقه كانت الخطة تُرفض أو تُفقد
              // عند إعادة الفتح.
              onPressed: _amount < _maxAmount
                  ? () => _updateSetup(() => _amount++)
                  : null,
            ),
          ],
        ),
        const SizedBox(height: DsSpacing.lg),
        FilledButton(
          onPressed: _busy ? null : _createPlan,
          child: Text(s.wirdStart),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.commonCancel),
        ),
      ],
    );
  }

  Widget _buildPlan(BuildContext context, WirdPlan plan) {
    final theme = Theme.of(context);
    final s = context.strings;
    final current = plan.currentDay;
    final behind = plan.daysBehindOn(_today);
    // منطق ختمة: بطاقة ورد واحدة أولًا (جزء/بداية/نطاق سورة
    // وآية وصفحة) بزرّي اقرأ الورد/أتممت القراءة، ثم التقدم
    // والسابق والقادم. إنشاء خطة ومنبهات ليست على هذه الشاشة.
    // Embedded in the main screen's own scroll view: shrink-wrap and
    // never scroll independently, or the viewport gets unbounded height.
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(DsSpacing.lg),
      children: [
        if (plan.isComplete)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const Icon(Icons.check_circle_outline, size: 48),
                  const SizedBox(height: DsSpacing.md),
                  Text(s.wirdComplete),
                ],
              ),
            ),
          )
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(DsSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    s.fmt(s.wirdTodayTemplate, {'day': current!.dayIndex}),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: DsSpacing.sm),
                  Text(
                    s.juzLabel(
                      widget.data.juzOf(
                        current.start.surah,
                        current.start.ayah,
                      ),
                    ),
                  ),
                  Text(_rangeLabel(current)),
                  Text(
                    s.fmt(s.wirdPagesTemplate, {
                      'start': current.startPage,
                      'end': current.endPage,
                      'pages': current.pageCount,
                      'ayahs': current.ayahCount,
                    }),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: widget.onReadWird == null
                              ? null
                              : () => widget.onReadWird!(current),
                          icon: const Icon(Icons.menu_book_outlined),
                          label: Text(s.wirdRead),
                        ),
                      ),
                      const SizedBox(width: DsSpacing.md),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy ? null : _completeToday,
                          child: Text(s.wirdDoneToday),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: DsSpacing.md),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(DsSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.fmt(s.wirdProgressTemplate, {
                    'percent': plan.progressPercent,
                  }),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: DsSpacing.sm),
                LinearProgressIndicator(value: plan.progressFraction),
                const SizedBox(height: DsSpacing.sm),
                Text(
                  s.fmt(s.wirdDaysDoneTemplate, {
                    'done': plan.completedDays,
                    'total': plan.totalDays,
                    'remaining': plan.remainingDays,
                  }),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: DsSpacing.md),
        if (plan.previousDay != null)
          _dayTile(context, s.wirdPrevious, plan.previousDay!),
        if (plan.nextDay != null) _dayTile(context, s.wirdNext, plan.nextDay!),
        if (!plan.isComplete && behind > 0) ...[
          const SizedBox(height: DsSpacing.md),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(DsSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.fmt(s.wirdBehindTemplate, {'days': behind})),
                  const SizedBox(height: DsSpacing.sm),
                  Wrap(
                    spacing: DsSpacing.sm,
                    children: [
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _apply(
                                plan.reschedule(
                                  index: index,
                                  strategy: WirdRescheduleStrategy.redistribute,
                                  today: _today,
                                ),
                              ),
                        child: Text(s.wirdRedistribute),
                      ),
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _apply(
                                plan.reschedule(
                                  index: index,
                                  strategy: WirdRescheduleStrategy.extend,
                                  today: _today,
                                ),
                              ),
                        child: Text(s.wirdExtend),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: DsSpacing.md),
        Wrap(
          spacing: DsSpacing.sm,
          children: [
            if (plan.completedDays > 0)
              TextButton(
                onPressed: _busy ? null : _undoLast,
                child: Text(s.wirdUndoLast),
              ),
            // رابط فقط: نموذج الإنشاء في صفحته المستقلة.
            TextButton(
              onPressed: _busy ? null : _openSetup,
              child: Text(s.wirdNewPlan),
            ),
          ],
        ),
      ],
    );
  }

  Widget _dayTile(BuildContext context, String title, WirdDay day) {
    final s = context.strings;
    return Card(
      child: ListTile(
        title: Text(
          s.fmt(s.wirdDayTitleTemplate, {'title': title, 'day': day.dayIndex}),
        ),
        subtitle: Text(
          '${_rangeLabel(day)}\n'
          '${s.fmt(s.wirdDayPagesTemplate, {'start': day.startPage, 'end': day.endPage})}',
        ),
      ),
    );
  }
}
