import 'dart:async' show TimeoutException, unawaited;
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n.dart';
import 'safe_prefs.dart';
import 'stats.dart' show StatsKind, StatsLogStore, incrementDailyStatsEvent;

// الأذكار المحلية: صباح ومساء وبعد الصلاة من حصن المسلم،
// عبر OpenDua dataset v0.0.5 (CC BY 4.0) — انظر assets/adhkar/SOURCE.md.
// كل شيء يعمل من الـasset المدمج، بلا شبكة.
//
// حالة العدّادات تُحفظ محليًا ليومها فقط ([AdhkarProgress]): إغلاق
// التطبيق في منتصف أذكار الصباح ثم فتحه في اليوم نفسه يستأنف من
// الذكر والمتبقي نفسهما، ويوم جديد يبدأ عدًّا جديدًا تلقائيًا —
// أذكار الأمس المكتملة لا تبقى «مكتملة» اليوم. لا شيء يغادر الجهاز.

const adhkarAssetPath = 'assets/adhkar/adhkar.json';

class Dhikr {
  const Dhikr({
    required this.id,
    required this.text,
    required this.repeat,
    this.reference,
    this.note,
  });

  final String id;
  final String text;

  /// عدد مرات التكرار كما في المصدر.
  final int repeat;

  /// مرجع الذكر، مثل «حصن المسلم 75».
  final String? reference;

  /// فضل أو تعليمة استعمال كما نشرها المصدر، إن وجدت.
  final String? note;

  /// بنفس صرامة [AdhkarData.parse]: المصنع العام كان بابًا
  /// خلفيًا يقبل نصًا فارغًا ويقتطع تكرارًا كسريًا (2.9 ← 2)
  /// ويرمي TypeError على الأنواع الشاذة، فيتغير العدد المنشور
  /// صامتًا إن مرّت بيانات من هنا لا من المحلّل.
  factory Dhikr.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final text = json['text'];
    final repeat = json['repeat'];
    final reference = json['reference'];
    final note = json['note'];
    if (id is! String ||
        id.trim().isEmpty ||
        text is! String ||
        text.trim().isEmpty ||
        repeat is! int ||
        repeat < 1 ||
        repeat > 100000 ||
        (reference != null &&
            (reference is! String || reference.trim().isEmpty)) ||
        (note != null && (note is! String || note.trim().isEmpty))) {
      throw FormatException('adhkar item incomplete: $id');
    }
    return Dhikr(
      id: id,
      text: text,
      repeat: repeat,
      reference: reference as String?,
      note: note as String?,
    );
  }
}

class AdhkarCategory {
  const AdhkarCategory({
    required this.id,
    required this.title,
    required this.items,
  });

  final String id;
  final String title;
  final List<Dhikr> items;

  factory AdhkarCategory.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final title = json['title'];
    final rawItems = json['items'];
    if (id is! String ||
        id.trim().isEmpty ||
        title is! String ||
        title.trim().isEmpty ||
        rawItems is! List ||
        rawItems.isEmpty) {
      throw FormatException('adhkar category incomplete: $id');
    }
    final items = <Dhikr>[];
    final itemIds = <String>{};
    for (final rawItem in rawItems) {
      if (rawItem is! Map<String, dynamic>) {
        throw FormatException('adhkar item in $id is not an object');
      }
      final item = Dhikr.fromJson(rawItem);
      if (!itemIds.add(item.id)) {
        throw FormatException('duplicate adhkar item id in $id: ${item.id}');
      }
      items.add(item);
    }
    return AdhkarCategory(id: id, title: title, items: items);
  }
}

class AdhkarData {
  const AdhkarData({required this.categories, this.attribution});

  final List<AdhkarCategory> categories;

  /// نص إسناد المصدر (شرط ترخيص CC BY 4.0) لعرضه في شاشة «حول».
  final String? attribution;

  AdhkarCategory category(String id) =>
      categories.firstWhere((c) => c.id == id);

  /// يحلّل ملف البيانات ويتحقق من سلامته كأخواته (حديث/معرفة/
  /// تفسير/تجويد): إسناد مصدر إلزامي (شرط ترخيص CC BY، فأذكار
  /// بلا إسناد ظاهر لا تُعرض)، ومعرفات فئات فريدة وذكر فريد داخل
  /// فئته (العدّاد والاستئناف مفتاحاهما المعرفان، فتكرارهما يخلط
  /// فئتين/ذكرين صامتًا؛ تكرار الذكر نفسه بين الصباح والمساء
  /// مشروع في البيانات)، ونصوص غير فارغة، وتكرار عدد صحيح موجب
  /// كما نُشر — 2.9 كان يُقتطع إلى 2 فيتغير العدد المنشور صامتًا.
  /// أي خلل يرمي [FormatException] فتظهر حالة خطأ التحميل.
  static AdhkarData parse(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('adhkar data is not an object');
    }
    final source = decoded['source'];
    final attribution = source is Map<String, dynamic>
        ? source['attribution']
        : null;
    if (attribution is! String || attribution.trim().isEmpty) {
      throw const FormatException(
        'adhkar data missing source attribution (CC BY term)',
      );
    }
    final rawCategories = decoded['categories'];
    if (rawCategories is! List || rawCategories.isEmpty) {
      throw const FormatException('adhkar data has no categories');
    }
    String reqText(Map<String, dynamic> json, String key, String where) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('adhkar $where missing "$key"');
      }
      return value;
    }

    String? optText(Map<String, dynamic> json, String key, String where) {
      final value = json[key];
      if (value == null) return null;
      if (value is! String) {
        throw FormatException('adhkar $where "$key" is not text');
      }
      return value.trim().isEmpty ? null : value;
    }

    final categories = <AdhkarCategory>[];
    final categoryIds = <String>{};
    for (final rawCategory in rawCategories) {
      if (rawCategory is! Map<String, dynamic>) {
        throw const FormatException('adhkar category is not an object');
      }
      final id = reqText(rawCategory, 'id', 'category');
      final title = reqText(rawCategory, 'title', 'category $id');
      if (!categoryIds.add(id)) {
        throw FormatException('duplicate adhkar category id: $id');
      }
      final rawItems = rawCategory['items'];
      if (rawItems is! List || rawItems.isEmpty) {
        throw FormatException('adhkar category $id has no items');
      }
      final items = <Dhikr>[];
      final itemIds = <String>{};
      for (final rawItem in rawItems) {
        if (rawItem is! Map<String, dynamic>) {
          throw FormatException('adhkar item in $id is not an object');
        }
        final itemId = reqText(rawItem, 'id', 'item in $id');
        if (!itemIds.add(itemId)) {
          throw FormatException('duplicate adhkar item id in $id: $itemId');
        }
        final repeat = rawItem['repeat'];
        if (repeat is! int || repeat < 1 || repeat > 100000) {
          throw FormatException(
            'adhkar item $itemId repeat is not a positive count: $repeat',
          );
        }
        items.add(
          Dhikr(
            id: itemId,
            text: reqText(rawItem, 'text', 'item $itemId'),
            repeat: repeat,
            reference: optText(rawItem, 'reference', 'item $itemId'),
            note: optText(rawItem, 'note', 'item $itemId'),
          ),
        );
      }
      categories.add(AdhkarCategory(id: id, title: title, items: items));
    }
    return AdhkarData(categories: categories, attribution: attribution);
  }

  static AdhkarData? _cached;

  /// تحميل جارٍ يُشارَك بين النداءات المتزامنة: بدونه كل نداء
  /// قبل اكتمال الأول يحلّل الـasset نسخةً إضافية بذاكرة عابرة
  /// مضاعفة. و[_generation] يرتفع عند الإخلاء حتى لا يعيد
  /// تحميلٌ بدأ قبله ملءَ الكاش بعد ضغط الذاكرة.
  static Future<AdhkarData>? _loading;
  static var _generation = 0;

  /// يُحلَّل مرة واحدة ويُخزَّن: إعادة فتح الشاشة أو بناء فهرس
  /// البحث لا تعيد قراءة الـasset وتحليله.
  static Future<AdhkarData> load() {
    if (_cached != null) return Future.value(_cached);
    final loading = _loading;
    if (loading != null) return loading;
    final future = _load(_generation);
    _loading = future;
    future.then((_) => _forget(future), onError: (_) => _forget(future));
    return future;
  }

  static void _forget(Future<AdhkarData> future) {
    if (identical(_loading, future)) _loading = null;
  }

  static Future<AdhkarData> _load(int generation) async {
    final raw = await rootBundle.loadString(adhkarAssetPath);
    try {
      final data = parse(raw);
      if (generation == _generation) _cached = data;
      return data;
    } finally {
      // إخلاء النص الخام من كاش rootBundle؛ المحلَّل في _cached يكفي.
      rootBundle.evict(adhkarAssetPath);
    }
  }

  /// إخلاء عند ضغط الذاكرة: البيانات قابلة لإعادة التحليل من
  /// الـasset، والصفحة المفتوحة تحتفظ بمرجعها فلا تتأثر.
  static void releaseCache() {
    _generation++;
    _cached = null;
  }
}

/// عدّاد تسبيح لفئة واحدة: ينقص بالضغط، ويتقدم تلقائيًا للذكر التالي
/// عند اكتمال التكرار، حتى ينتهي آخر ذكر.
class DhikrCounter {
  DhikrCounter(this.items) : remaining = _initialRemaining(items);

  /// فئة فارغة مبنية يدويًا كانت تنهار بـStateError على
  /// items.first في الإصدار (الـassert للتصحيح فقط)؛ الواجهة
  /// تعرض حالة الفئة الفارغة قبل بناء العدّاد، والرفض هنا
  /// صريح لأي مستدعٍ آخر.
  static int _initialRemaining(List<Dhikr> items) {
    if (items.isEmpty) {
      throw ArgumentError.value(items, 'items', 'فئة أذكار بلا أذكار');
    }
    return saneRepeatValue(items.first.repeat);
  }

  /// استئناف من حالة محفوظة: يُبحث عن الذكر بمعرّفه أولًا (ترتيب
  /// البيانات قد يتغير بين إصدارين) ثم بالمؤشر المثبَّت داخل
  /// المجال، والمتبقي يُثبَّت في 1..تكرار الذكر الحالي — حالة
  /// تالفة أو من بيانات أقدم لا تصنع موضعًا مستحيلًا ولا انهيارًا.
  factory DhikrCounter.restored(
    List<Dhikr> items,
    AdhkarCategoryProgress saved,
  ) {
    final counter = DhikrCounter(items);
    if (saved.finished) {
      counter.index = items.length - 1;
      counter.remaining = 0;
      counter.finished = true;
      return counter;
    }
    final byId = saved.dhikrId == null
        ? -1
        : items.indexWhere((d) => d.id == saved.dhikrId);
    counter.index = byId >= 0 ? byId : saved.index.clamp(0, items.length - 1);
    // متبقٍّ صفر عند آخر ذكر هو الإتمام نفسه ولو غاب علمه في
    // بيانات أقدم/تالفة؛ إحياؤه بنقرة واحدة كان يناقض المحفوظ.
    if (saved.remaining == 0 && counter.index == items.length - 1) {
      counter.remaining = 0;
      counter.finished = true;
      return counter;
    }
    counter.remaining = saved.remaining.clamp(1, counter.currentRepeat);
    return counter;
  }

  final List<Dhikr> items;

  /// مؤشر الذكر الحالي.
  int index = 0;

  /// المتبقي من تكرار الذكر الحالي.
  int remaining;

  bool finished = false;

  Dhikr get current => items[index];

  /// تكرار الذكر الحالي بعد التثبيت (انظر [saneRepeatValue]).
  int get currentRepeat => saneRepeatValue(current.repeat);

  /// تكرار معقول دائمًا: 1 على الأقل (ذكر بلا تكرار يُقال مرة)
  /// وسقف يمنع قيمة متضخمة من بيانات تالفة.
  static int saneRepeatValue(int repeat) =>
      repeat < 1 ? 1 : (repeat > 100000 ? 100000 : repeat);

  /// عدد الأذكار المكتملة.
  int get completed => finished ? items.length : index;

  /// نسبة التقدم موزونة بالتكرار لا بعدد الأذكار وحده: ذكر واحد
  /// بتكرار ١٠٠ كان يبقي الشريط عند صفر حتى الضغطة الأخيرة ثم
  /// يقفز إلى الامتلاء، فلا يرى المستخدم تقدمه داخل الذكر الطويل.
  /// الأذكار قبل الحالي مكتملة (كما تعرضها القائمة)، وداخل الحالي
  /// ما قيل من تكراره.
  double get progress {
    if (items.isEmpty) return 0;
    if (finished) return 1;
    var total = 0;
    var done = 0;
    for (var i = 0; i < items.length; i++) {
      final repeat = saneRepeatValue(items[i].repeat);
      total += repeat;
      if (i < index) {
        done += repeat;
      } else if (i == index) {
        done += repeat - remaining.clamp(0, repeat);
      }
    }
    return total == 0 ? 0 : done / total;
  }

  void tap() {
    if (finished) return;
    remaining--;
    if (remaining > 0) return;
    if (index + 1 < items.length) {
      index++;
      remaining = currentRepeat;
    } else {
      remaining = 0;
      finished = true;
    }
  }

  /// الانتقال لذكر بعينه (من القائمة) بعدّاد كامل.
  void jumpTo(int i) {
    index = i.clamp(0, items.length - 1);
    remaining = currentRepeat;
    finished = false;
  }

  void reset() => jumpTo(0);

  /// لقطة قابلة للحفظ لموضع هذا العدّاد الآن.
  AdhkarCategoryProgress get snapshot => AdhkarCategoryProgress(
    index: index,
    dhikrId: current.id,
    remaining: remaining,
    finished: finished,
  );
}

/// موضع عدّاد فئة واحدة كما يُحفظ على الجهاز.
class AdhkarCategoryProgress {
  const AdhkarCategoryProgress({
    required this.index,
    required this.remaining,
    this.dhikrId,
    this.finished = false,
  });

  final int index;

  /// معرّف الذكر الحالي وقت الحفظ؛ يسبق [index] عند الاستئناف.
  final String? dhikrId;
  final int remaining;
  final bool finished;

  Map<String, dynamic> toJson() => {
    'index': index,
    'dhikrId': dhikrId,
    'remaining': remaining,
    'finished': finished,
  };

  /// إنقاذ جزئي: قيمة بنوع خاطئ تُسقط هذه الفئة وحدها لا كل
  /// الحالة، والقيم المتضخمة تُرفض بدل تثبيتها صامتة هنا
  /// (التثبيت الدقيق عند الاستئناف ضد البيانات الحالية).
  static AdhkarCategoryProgress? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final index = json['index'];
    final remaining = json['remaining'];
    final dhikrId = json['dhikrId'];
    final finished = json['finished'];
    if (index is! int || index < 0 || index > 100000) return null;
    if (remaining is! int || remaining < 0 || remaining > 100000) {
      return null;
    }
    if (dhikrId != null && (dhikrId is! String || dhikrId.length > 128)) {
      return null;
    }
    if (finished != null && finished is! bool) return null;
    return AdhkarCategoryProgress(
      index: index,
      dhikrId: dhikrId as String?,
      remaining: remaining,
      finished: finished as bool? ?? false,
    );
  }
}

/// حالة عدّادات الأذكار ليوم محلي واحد: الفئة المختارة وموضع كل
/// فئة بدأها المستخدم. يوم مختلف = حالة جديدة (انظر أعلى الملف).
class AdhkarProgress {
  const AdhkarProgress({
    required this.dateKey,
    this.selectedCategoryId,
    this.categories = const {},
  });

  /// اليوم المحلي بصيغة `yyyy-MM-dd`.
  final String dateKey;
  final String? selectedCategoryId;
  final Map<String, AdhkarCategoryProgress> categories;

  static String dateKeyFor(DateTime now) =>
      '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';

  bool isForDay(DateTime now) => dateKey == dateKeyFor(now);

  String encode() => jsonEncode({
    'v': 1,
    'date': dateKey,
    'selected': selectedCategoryId,
    'categories': {
      for (final entry in categories.entries) entry.key: entry.value.toJson(),
    },
  });

  /// فكّ متسامح: تالف/متضخم/من إصدار مستقبلي = لا حالة (يبدأ
  /// اليوم من الصفر) لا انهيار عند فتح الشاشة. فئة واحدة تالفة
  /// لا تُسقط بقية الفئات السليمة.
  static AdhkarProgress? decode(String? raw) {
    if (raw == null || raw.isEmpty || raw.length > 65536) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return null;
      if (json['v'] != 1) return null;
      final date = json['date'];
      final dateMatch = date is String
          ? RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(date)
          : null;
      if (dateMatch == null) return null;
      // تاريخ مستحيل (٣٠ فبراير) لا يطابق أي يوم فيبقى معلّقًا
      // ولا يُستأنف أبدًا؛ يُرفض كتالف بدل قبوله شكلًا.
      final year = int.parse(dateMatch.group(1)!);
      final month = int.parse(dateMatch.group(2)!);
      final day = int.parse(dateMatch.group(3)!);
      final probe = DateTime.utc(year, month, day);
      if (probe.year != year || probe.month != month || probe.day != day) {
        return null;
      }
      final selected = json['selected'];
      final categories = <String, AdhkarCategoryProgress>{};
      final rawCategories = json['categories'];
      if (rawCategories is Map<String, dynamic>) {
        for (final entry in rawCategories.entries) {
          if (categories.length >= 32) break;
          if (entry.key.isEmpty || entry.key.length > 64) continue;
          final progress = AdhkarCategoryProgress.fromJson(entry.value);
          if (progress != null) categories[entry.key] = progress;
        }
      }
      return AdhkarProgress(
        dateKey: date,
        selectedCategoryId:
            selected is String && selected.isNotEmpty && selected.length <= 64
            ? selected
            : null,
        categories: categories,
      );
    } catch (_) {
      return null;
    }
  }
}

/// مخزن حالة العدّادات؛ واجهة صغيرة للاختبار والاستبدال.
abstract interface class AdhkarProgressStore {
  Future<AdhkarProgress?> load();
  Future<void> save(AdhkarProgress progress);
}

/// الحفظ الفعلي على الجهاز. مسجل في `kLocalDataRegistry`
/// (lib/settings.dart) فيشمله جرد الخصوصية والنسخ والحذف الشامل.
class SharedPrefsAdhkarProgressStore implements AdhkarProgressStore {
  static const String key = 'isghaa.adhkar_progress.v1';

  /// كتابات متسلسلة: ضغطات سريعة متتالية لا تصل إلى القرص خارج
  /// ترتيبها فتدهس حالة أقدمُ أحدثَ منها عند إعادة الفتح.
  Future<void> _tail = Future<void>.value();

  @override
  Future<AdhkarProgress?> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AdhkarProgress.decode(safePrefsString(prefs, key));
  }

  @override
  Future<void> save(AdhkarProgress progress) {
    final encoded = progress.encode();
    final run = _tail.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      // false = لم تصل القرص؛ تُرمى فيُعلن الفشل بدل نجاح وهمي
      // (كنمط مخزن إعدادات الإشعارات).
      if (!await prefs.setString(key, encoded)) {
        throw StateError('adhkar progress save failed');
      }
    });
    // فشل كتابة لا يسمّم السلسلة: الضغطة التالية تحاول من جديد
    // بالحالة الأحدث كاملة.
    _tail = run.catchError((_) {});
    return run;
  }
}

/// مخزن ذاكرة للاختبارات: يمرّ بالترميز نفسه كالمخزن الفعلي.
class MemoryAdhkarProgressStore implements AdhkarProgressStore {
  MemoryAdhkarProgressStore([AdhkarProgress? initial])
    : _raw = initial?.encode();

  String? _raw;
  int saveCount = 0;

  /// محاكاة حذف خارجي (حذف شامل من الإعدادات).
  void clear() => _raw = null;

  @override
  Future<AdhkarProgress?> load() async => AdhkarProgress.decode(_raw);

  @override
  Future<void> save(AdhkarProgress progress) async {
    saveCount++;
    _raw = progress.encode();
  }
}

/// شاشة الأذكار: فئات (صباح/مساء/بعد الصلاة) وعدّاد تفاعلي لكل ذكر.
/// مرّر [data] جاهزة للاختبار، أو اتركها لتحمّل من الـasset.
/// العدّادات تُستأنف من [store] إن كانت محفوظة اليوم نفسه وتُحفظ
/// عند كل تفاعل، فإغلاق التطبيق لا يضيّع موضع التسبيح.
class AdhkarView extends StatefulWidget {
  const AdhkarView({
    super.key,
    this.data,
    this.store,
    this.clock,
    this.statsLogStore,
  });

  final AdhkarData? data;

  /// مخزن حالة العدّادات؛ الافتراضي على الجهاز.
  final AdhkarProgressStore? store;

  /// ساعة بديلة للاختبار (حدّ اليوم)؛ الافتراضي ساعة الجهاز.
  final DateTime Function()? clock;

  /// مخزن سجل إحصاءات الأذكار اليومي؛ قابل للحقن للاختبارات.
  /// محلي فقط ولا يُزامَن (انظر stats.dart).
  final StatsLogStore? statsLogStore;

  @override
  State<AdhkarView> createState() => _AdhkarViewState();
}

class _AdhkarViewState extends State<AdhkarView> with WidgetsBindingObserver {
  AdhkarProgressStore? _storeOverride;
  AdhkarProgressStore get _store =>
      _storeOverride ??= widget.store ?? SharedPrefsAdhkarProgressStore();
  late Future<AdhkarData> _future = _load();

  /// جيل التحميل: تغيير البيانات/المخزن من الوالد يعيد التحميل،
  /// وتحميل أقدم يكتمل بعده لا يطبّق حالته فوق الأحدث.
  int _loadGeneration = 0;

  String? _selectedId;
  final Map<String, DhikrCounter> _counters = {};

  /// مواضع محفوظة لم تُفتح فئاتها بعد في هذه الجلسة؛ تبقى في
  /// الحفظ كما هي حتى لا يمحو حفظُ فئةٍ موضعَ فئة أخرى.
  Map<String, AdhkarCategoryProgress> _savedCategories = {};
  String _progressDateKey = '';
  Set<String> _knownCategoryIds = const {};

  /// آخر حالة معروفة على القرص (محمّلة أو محفوظة من هنا) بصيغتها
  /// المرمّزة؛ بها نميّز تغييرًا خارجيًا (استرجاع نسخة/حذف شامل
  /// من الإعدادات بينما الصفحة حية في IndexedStack) عن حالتنا.
  String? _lastKnownEncoded;
  Future<void> _pendingSave = Future<void>.value();

  /// تسلسل الحفظات: نجاح حفظة أقدم يكتمل بعد أحدث منها لا
  /// يعيد [_lastKnownEncoded] لحالة لم تعد على القرص.
  int _persistSequence = 0;
  bool _loaded = false;

  /// قراءة أولى تجاوزت المهلة وما زالت جارية في الخلفية: المهلة
  /// ليست «لا حالة محفوظة» (كإعادة القراءة أدناه)، فلا يُكتب
  /// فوق القرص قبل وصولها وإلا دهست أولُ ضغطةٍ تقدمَ اليوم
  /// المحفوظ الذي لم يصل بعد. الحفظ يُعلَّق ثم يُدمج عند الوصول.
  bool _initialLoadPending = false;
  bool _persistQueued = false;
  bool _wasVisible = true;

  /// يرتفع عند كل تفاعل حتى لا تدهس إعادةُ قراءةٍ بطيئة ضغطةً
  /// حدثت أثناءها.
  int _generation = 0;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  /// البيانات والحالة المحفوظة معًا قبل أول عرض: لا ضغطة تسبق
  /// الاستئناف فتدهسها الحالة العائدة، ولا وميض عدّاد من الصفر.
  /// فشل قراءة الحالة (قرص/قناة) يعني بداية جديدة لا شاشة معطلة.
  Future<AdhkarData> _load() async {
    final generation = ++_loadGeneration;
    // أي تحميل (أولي أو استبدال بيانات/مخزن من الوالد والشاشة
    // حية تعرض الحالة القديمة): الحفظ يُعلَّق حتى وصول محفوظ
    // المخزن الجديد، وإلا دهست أول ضغطة أثناء القراءة محفوظَه
    // بحالة المخزن السابق ثم دهس المحفوظُ العائد الضغطةَ.
    final interactionGeneration = _generation;
    _initialLoadPending = true;
    final data = widget.data ?? await AdhkarData.load();
    if (generation != _loadGeneration) return data;
    _knownCategoryIds = {for (final c in data.categories) c.id};
    final loadFuture = _store.load();
    AdhkarProgress? saved;
    var timedOut = false;
    try {
      saved = await loadFuture.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          timedOut = true;
          return null;
        },
      );
    } catch (_) {
      saved = null;
    }
    if (generation != _loadGeneration) return data;
    if (timedOut) {
      // العرض يبدأ من الصفر مؤقتًا، لكن القراءة الأصلية ما
      // زالت جارية: عند وصولها تُطبَّق إن لم يتفاعل المستخدم،
      // أو تُدمج فئاتها غير الملموسة تحت تفاعله، والحفظ
      // المعلَّق يُطلق بعد الدمج لا قبله.
      unawaited(
        loadFuture.then(
          (late) =>
              _applyLateInitialLoad(generation, interactionGeneration, late),
          onError: (_) =>
              _applyLateInitialLoad(generation, interactionGeneration, null),
        ),
      );
    }
    _loaded = true;
    if (timedOut) {
      // القراءة الأصلية ما زالت جارية: _initialLoadPending يبقى
      // مرفوعًا فيُعلَّق أي حفظ حتى وصولها ودمجها في
      // _applyLateInitialLoad. تصفيره هنا كان يطلق أول ضغطة
      // لتكتب فوق المحفوظ قبل وصوله.
      return data;
    }
    if (_generation != interactionGeneration) {
      // تفاعل أثناء التحميل (شاشة حية أُعيد تحميلها): نفس دمج
      // القراءة المتأخرة — التفاعل يكسب في فئته، وبقية فئات
      // المحفوظ تبقى، والحفظ المعلَّق يُطلق بعد الدمج.
      _applyLateInitialLoad(generation, interactionGeneration, saved);
      return data;
    }
    _initialLoadPending = false;
    _lastKnownEncoded = saved?.encode();
    _applySaved(saved);
    return data;
  }

  void _applyLateInitialLoad(
    int loadGeneration,
    int interactionGeneration,
    AdhkarProgress? saved,
  ) {
    if (loadGeneration != _loadGeneration) return;
    _initialLoadPending = false;
    if (!mounted) return;
    _lastKnownEncoded = saved?.encode();
    if (_generation == interactionGeneration) {
      setState(() => _applySaved(saved));
    } else if (saved != null && _resumableDateKey(saved) != null) {
      // تاريخ المحفوظ القريب المستقبلي (ساعة رجعت) يبقى تاريخ
      // الحفظ: كتابته بتاريخ اليوم الراجع كانت تجعله «أمس» عند
      // عودة الساعة فيضيع تقدمه كله.
      if (saved.dateKey.compareTo(_progressDateKey) > 0) {
        _progressDateKey = saved.dateKey;
      }
      // عدّادات فئات لم تعد في البيانات الجديدة لا تُحفظ في
      // المخزن الجديد، واختيارها لا يبقى معلّقًا.
      _counters.removeWhere((id, _) => !_knownCategoryIds.contains(id));
      if (!_knownCategoryIds.contains(_selectedId)) {
        _selectedId = _knownCategoryIds.contains(saved.selectedCategoryId)
            ? saved.selectedCategoryId
            : null;
      }
      // تفاعل سبق الوصول يكسب في فئته، وفئات المحفوظ الأخرى
      // تبقى كما كانت على القرص بدل محوها بحفظ من الصفر.
      _savedCategories = {
        for (final entry in saved.categories.entries)
          if (_knownCategoryIds.contains(entry.key) &&
              !_counters.containsKey(entry.key))
            entry.key: entry.value,
        ..._savedCategories,
      };
    }
    if (_persistQueued) {
      _persistQueued = false;
      _persist();
    }
  }

  @override
  void didUpdateWidget(AdhkarView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // بيانات/مخزن جديدان من الوالد (تحديث محتوى أو استبدال
    // مخزن): بلا إعادة تحميل تبقى الشاشة على البيانات والمخزن
    // الأولين ما دامت حية في IndexedStack، وتحفظ في مخزن لم
    // يعد مخزنها.
    if (!identical(widget.data, oldWidget.data) ||
        !identical(widget.store, oldWidget.store)) {
      _storeOverride = null;
      _loaded = false;
      _initialLoadPending = false;
      _persistQueued = false;
      _generation++;
      _future = _load();
    }
  }

  /// تاريخ محفوظ قابل للاستئناف: اليوم نفسه، أو مستقبل قريب
  /// (يومان على الأكثر) يعني ساعة الجهاز رجعت أو عبرت خط التاريخ
  /// بعد حفظ تقدم اليوم — استئنافه بتاريخه يحفظه، وبداية صفرية
  /// كانت تدهسه بأول ضغطة ثم يضيع نهائيًا عند عودة الساعة.
  /// مستقبل أبعد من ذلك بيانات شاذة لا تُستأنف.
  String? _resumableDateKey(AdhkarProgress saved) {
    final now = _now();
    final todayKey = AdhkarProgress.dateKeyFor(now);
    final limitKey = AdhkarProgress.dateKeyFor(
      DateTime(now.year, now.month, now.day + 2),
    );
    return saved.dateKey.compareTo(todayKey) >= 0 &&
            saved.dateKey.compareTo(limitKey) <= 0
        ? saved.dateKey
        : null;
  }

  /// تطبيق حالة مقروءة من القرص على الذاكرة: نفس اليوم (أو
  /// مستقبل قريب بساعة راجعة) تُستأنف، غير ذلك (أمس/محذوفة)
  /// بداية جديدة لليوم.
  void _applySaved(AdhkarProgress? saved) {
    final now = _now();
    final resumableKey = saved == null ? null : _resumableDateKey(saved);
    _progressDateKey = resumableKey ?? AdhkarProgress.dateKeyFor(now);
    _counters.clear();
    if (saved != null && resumableKey != null) {
      _selectedId = _knownCategoryIds.contains(saved.selectedCategoryId)
          ? saved.selectedCategoryId
          : null;
      _savedCategories = {
        for (final entry in saved.categories.entries)
          if (_knownCategoryIds.contains(entry.key)) entry.key: entry.value,
      };
    } else {
      _selectedId = null;
      _savedCategories = {};
    }
  }

  /// إعادة قراءة عند عودة الصفحة للظهور أو عودة التطبيق من
  /// الخلفية: استرجاع/حذف من الإعدادات غيّر القرص بينما هذه
  /// الحالة حية، فبلا إعادة قراءة أولُ ضغطة تُبعث المحذوف أو
  /// تدهس المسترجَع. حالتنا نحن (نفس الترميز) لا تُعاد تطبيقها.
  Future<void> _reloadExternal() async {
    if (!_loaded) return;
    final generation = _generation;
    await _pendingSave;
    if (!mounted || generation != _generation) return;
    AdhkarProgress? saved;
    try {
      // المهلة ليست «لا حالة محفوظة»: إرجاع null عندها كان يصفّر
      // عدّادات الذاكرة كأن حذفًا خارجيًا حدث، وأول ضغطة بعدها
      // تدهس المحفوظ الفعلي. المهلة فشل قراءة كبقية الفشل.
      saved = await _store.load().timeout(
        const Duration(seconds: 2),
        onTimeout: () => throw TimeoutException('adhkar reload'),
      );
    } catch (_) {
      return; // قراءة فاشلة: نبقي حالة الذاكرة كما هي.
    }
    if (!mounted || generation != _generation) return;
    final encoded = saved?.encode();
    if (encoded == _lastKnownEncoded) {
      if (_rollDayIfNeeded()) setState(() {});
      return;
    }
    _lastKnownEncoded = encoded;
    setState(() => _applySaved(saved));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_wasVisible) unawaited(_reloadExternal());
    _wasVisible = visible;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// عودة من الخلفية: يوم جديد يصفّر، وتغيير خارجي يُقرأ من جديد.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_reloadExternal());
  }

  /// true إن تغيّر اليوم فصُفّرت الحالة. يُفحص عند العودة من
  /// الخلفية وعند كل تفاعل (تطبيق بقي مفتوحًا عبر منتصف الليل).
  bool _rollDayIfNeeded() {
    final todayKey = AdhkarProgress.dateKeyFor(_now());
    // التصفير لتقدم اليوم فقط: ساعة رجعت ليوم سابق ليست يومًا
    // جديدًا، وتصفيرها كان يمحو تقدم اليوم المحفوظ بأول ضغطة.
    if (_progressDateKey.isEmpty || todayKey.compareTo(_progressDateKey) <= 0) {
      return false;
    }
    _progressDateKey = todayKey;
    _selectedId = null;
    _counters.clear();
    _savedCategories = {};
    return true;
  }

  DhikrCounter _counterFor(AdhkarCategory category) =>
      _counters.putIfAbsent(category.id, () {
        final saved = _savedCategories[category.id];
        return saved == null
            ? DhikrCounter(category.items)
            : DhikrCounter.restored(category.items, saved);
      });

  void _persist() {
    if (_initialLoadPending) {
      _persistQueued = true;
      return;
    }
    final progress = AdhkarProgress(
      dateKey: _progressDateKey,
      selectedCategoryId: _selectedId,
      categories: {
        ..._savedCategories,
        for (final entry in _counters.entries) entry.key: entry.value.snapshot,
      },
    );
    // فشل حفظ لا يعطّل التسبيح؛ الحالة في الذاكرة تبقى، والضغطة
    // التالية تعيد كتابة اللقطة كاملة. و[_lastKnownEncoded] لا
    // يتحدث إلا عند نجاح الحفظ فعلًا: تحديثه قبلها كان يجعل
    // إعادة قراءة العودة من الخلفية ترى القرص القديم «تغييرًا
    // خارجيًا» فتمسح تقدم الذاكرة الذي لم يُحفظ أصلًا.
    final encoded = progress.encode();
    final sequence = ++_persistSequence;
    _pendingSave = _store
        .save(progress)
        .then((_) {
          if (sequence == _persistSequence) {
            _lastKnownEncoded = encoded;
          }
        })
        .catchError((_) {});
    unawaited(_pendingSave);
  }

  void _interact(
    AdhkarCategory category,
    void Function(DhikrCounter) act, {
    bool countTap = false,
  }) {
    _generation++;
    var repetitions = 0;
    var categoriesCompleted = 0;
    setState(() {
      _rollDayIfNeeded();
      // التفاعل نفسه اختيار للفئة: عبور منتصف الليل صفّر الاختيار
      // أعلاه، فبلا هذا يُحفظ موضع فئة المساء مثلًا بينما يعود
      // فتح الشاشة لفئة الصباح الأولى كأن المستخدم لم يكن هنا.
      _selectedId = category.id;
      final counter = _counterFor(category);
      final wasFinished = counter.finished;
      act(counter);
      // ضغطة عدّاد فعلية وحدها تُحسب تكرارًا في إحصاءات اليوم:
      // القفز لذكر والتصفير لا يُحسبان، وضغطة على فئة مكتملة
      // لا أثر لها فلا تُحسب، وإعادة ذكر بعد تصفير تُحسب من
      // جديد لأنها قيلت فعلًا. إتمام الفئة يُحسب عند اكتمالها.
      if (countTap && !wasFinished) {
        repetitions = 1;
        if (counter.finished) categoriesCompleted = 1;
      }
    });
    _persist();
    if (repetitions > 0) {
      // الإحصاء تابع للتسبيح لا شرط له: فشله لا يعطّل العدّاد.
      unawaited(
        incrementDailyStatsEvent(
          date: _now(),
          kind: StatsKind.adhkar,
          count: categoriesCompleted,
          items: repetitions,
          store: widget.statsLogStore,
        ).catchError((Object _) {}),
      );
    }
  }

  void _select(AdhkarCategory category) {
    _generation++;
    setState(() {
      _rollDayIfNeeded();
      _selectedId = category.id;
    });
    _persist();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: FutureBuilder<AdhkarData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text(context.strings.adhkarLoadError));
          }
          final data = snapshot.data;
          if (data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (data.categories.isEmpty) {
            return Center(child: Text(context.strings.adhkarLoadError));
          }
          // فئة مختارة لم تعد في البيانات (تحديث محتوى) تعود
          // للأولى بدل انهيار firstWhere.
          final category = data.categories.firstWhere(
            (c) => c.id == _selectedId,
            orElse: () => data.categories.first,
          );
          if (category.items.isEmpty) {
            return _buildEmptyCategory(context, data, category);
          }
          return _buildCategory(context, data, category, _counterFor(category));
        },
      ),
    );
  }

  /// فئة بلا أذكار في البيانات: تبقى الفئات قابلة للتبديل ورسالة
  /// صادقة مكان العدّاد، لا انهيار على items.first.
  Widget _buildEmptyCategory(
    BuildContext context,
    AdhkarData data,
    AdhkarCategory category,
  ) {
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _categoryChips(context, data, category),
        const SizedBox(height: 16),
        Center(child: Text(context.strings.adhkarLoadError)),
      ],
    );
  }

  Widget _categoryChips(
    BuildContext context,
    AdhkarData data,
    AdhkarCategory category,
  ) {
    // منطق ختمة: أذكار الصباح والمساء أولًا بعرض كامل (زرّان
    // متساويان يملآن الصف)، وبقية الفئات شرائح بعدهما.
    final primary = [
      for (final id in const ['morning', 'evening'])
        ...data.categories.where((c) => c.id == id),
    ];
    final rest = [
      for (final c in data.categories)
        if (c.id != 'morning' && c.id != 'evening') c,
    ];
    Widget primaryButton(AdhkarCategory c) {
      final selected = c.id == category.id;
      final label = Text(c.title.tr(context.language));
      return selected
          ? FilledButton(onPressed: () => _select(c), child: label)
          : OutlinedButton(onPressed: () => _select(c), child: label);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (primary.isNotEmpty)
          Row(
            children: [
              for (var i = 0; i < primary.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: primaryButton(primary[i])),
              ],
            ],
          ),
        if (rest.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final c in rest)
                ChoiceChip(
                  label: Text(c.title.tr(context.language)),
                  selected: c.id == category.id,
                  onSelected: (_) => _select(c),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildCategory(
    BuildContext context,
    AdhkarData data,
    AdhkarCategory category,
    DhikrCounter counter,
  ) {
    final theme = Theme.of(context);
    final s = context.strings;
    // Embedded in the main screen's own scroll view: shrink-wrap and
    // never scroll independently, or the viewport gets unbounded height.
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _categoryChips(context, data, category),
        const SizedBox(height: 16),
        if (counter.finished)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const Icon(Icons.check_circle_outline, size: 48),
                  const SizedBox(height: 12),
                  Text(
                    s.fmt(s.adhkarCompletedTemplate, {
                      'title': category.title.tr(context.language),
                    }),
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  // زر صريح لا أيقونة إعادة صغيرة وحدها: أذكار بعد
                  // الصلاة تُعاد بعد كل صلاة في اليوم نفسه، وحالة
                  // اليوم تبقيها «مكتملة» حتى الغد، فالبدء من جديد
                  // يجب أن يكون ظاهرًا لا مخفيًا في أيقونة بلا نص.
                  OutlinedButton.icon(
                    key: const ValueKey('adhkar-restart-finished'),
                    onPressed: () => _interact(category, (c) => c.reset()),
                    icon: const Icon(Icons.replay),
                    label: Text(s.adhkarResetTooltip),
                  ),
                ],
              ),
            ),
          )
        else
          Card(
            // بطاقة التسبيح زر واحد لقارئ الشاشة: الذكر والمتبقي معًا،
            // والمتبقي live region حتى يُعلن بعد كل ضغطة.
            child: Semantics(
              button: true,
              // live region: يُعلن المتبقي الجديد بعد كل ضغطة.
              liveRegion: true,
              label: s.fmt(s.adhkarRemainingSemanticsTemplate, {
                'text': counter.current.text,
                'remaining': counter.remaining,
                'repeat': counter.currentRepeat,
              }),
              hint: s.adhkarTapHint,
              onTap: () => _interact(category, (c) => c.tap(), countTap: true),
              child: ExcludeSemantics(
                child: InkWell(
                  onTap: () =>
                      _interact(category, (c) => c.tap(), countTap: true),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Directionality(
                          textDirection: TextDirection.rtl,
                          child: Text(
                            counter.current.text,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              height: 1.9,
                            ),
                          ),
                        ),
                        if (counter.current.note != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            counter.current.note!,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        const SizedBox(height: 16),
                        Text(
                          context.digits(counter.remaining),
                          style: theme.textTheme.displayMedium,
                        ),
                        Text(
                          s.fmt(s.adhkarTapRemainingTemplate, {
                            'repeat': counter.currentRepeat,
                          }),
                          style: theme.textTheme.bodySmall,
                        ),
                        if (counter.current.reference != null)
                          Text(
                            counter.current.reference!,
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: LinearProgressIndicator(value: counter.progress)),
            const SizedBox(width: 12),
            // نص العدد يلفّ عند خط كبير بدل دفع زر الإعادة خارج الصف.
            Flexible(
              child: Text(
                s.fmt(s.adhkarProgressTemplate, {
                  'done': counter.completed,
                  'total': category.items.length,
                }),
              ),
            ),
            IconButton(
              tooltip: s.adhkarResetTooltip,
              icon: const Icon(Icons.restart_alt),
              onPressed: () => _interact(category, (c) => c.reset()),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < category.items.length; i++)
          ListTile(
            // الذكر الحالي مختار دلاليًا لا بالأيقونة وحدها، فيعرفه
            // قارئ الشاشة؛ وما قبله مكتمل بترتيب القائمة وعدّاد
            // التقدم أعلىها.
            selected: !counter.finished && i == counter.index,
            leading: Icon(
              counter.finished || i < counter.index
                  ? Icons.check_circle
                  : i == counter.index
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
            ),
            // نص الذكر كاملًا بلا قصّ: عند خط كبير كان سطرا ellipsis
            // يخفيان أغلب الذكر، وبطاقة التسبيح الكاملة أعلى القائمة
            // قد تكون خارج الشاشة عند ضغط بلاطة بعيدة.
            title: Text(category.items[i].text),
            trailing: Text(
              // أرقام لغة الواجهة كبقية الشاشة؛ الغربية الخام
              // كانت تسرّب إلى العربية المشرقية هنا وحدها.
              '×${context.digits(DhikrCounter.saneRepeatValue(category.items[i].repeat))}',
            ),
            onTap: () => _interact(category, (c) => c.jumpTo(i)),
          ),
      ],
    );
  }
}
