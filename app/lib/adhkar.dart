import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'i18n.dart';

// الأذكار المحلية: صباح ومساء وبعد الصلاة من حصن المسلم،
// عبر OpenDua dataset v0.0.5 (CC BY 4.0) — انظر assets/adhkar/SOURCE.md.
// كل شيء يعمل من الـasset المدمج، بلا شبكة.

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

  factory Dhikr.fromJson(Map<String, dynamic> json) => Dhikr(
    id: json['id'] as String,
    text: json['text'] as String,
    repeat: (json['repeat'] as num?)?.toInt() ?? 1,
    reference: json['reference'] as String?,
    note: json['note'] as String?,
  );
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

  factory AdhkarCategory.fromJson(Map<String, dynamic> json) => AdhkarCategory(
    id: json['id'] as String,
    title: json['title'] as String,
    items: [
      for (final item in json['items'] as List)
        Dhikr.fromJson(item as Map<String, dynamic>),
    ],
  );
}

class AdhkarData {
  const AdhkarData({required this.categories, this.attribution});

  final List<AdhkarCategory> categories;

  /// نص إسناد المصدر (شرط ترخيص CC BY 4.0) لعرضه في شاشة «حول».
  final String? attribution;

  AdhkarCategory category(String id) =>
      categories.firstWhere((c) => c.id == id);

  static AdhkarData parse(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final source = json['source'] as Map<String, dynamic>?;
    return AdhkarData(
      categories: [
        for (final category in json['categories'] as List)
          AdhkarCategory.fromJson(category as Map<String, dynamic>),
      ],
      attribution: source?['attribution'] as String?,
    );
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
  DhikrCounter(this.items)
    : assert(items.isNotEmpty),
      remaining = items.first.repeat;

  final List<Dhikr> items;

  /// مؤشر الذكر الحالي.
  int index = 0;

  /// المتبقي من تكرار الذكر الحالي.
  int remaining;

  bool finished = false;

  Dhikr get current => items[index];

  /// عدد الأذكار المكتملة.
  int get completed => finished ? items.length : index;

  double get progress => items.isEmpty ? 0 : completed / items.length;

  void tap() {
    if (finished) return;
    remaining--;
    if (remaining > 0) return;
    if (index + 1 < items.length) {
      index++;
      remaining = current.repeat;
    } else {
      remaining = 0;
      finished = true;
    }
  }

  /// الانتقال لذكر بعينه (من القائمة) بعدّاد كامل.
  void jumpTo(int i) {
    index = i.clamp(0, items.length - 1);
    remaining = current.repeat;
    finished = false;
  }

  void reset() => jumpTo(0);
}

/// شاشة الأذكار: فئات (صباح/مساء/بعد الصلاة) وعدّاد تفاعلي لكل ذكر.
/// مرّر [data] جاهزة للاختبار، أو اتركها لتحمّل من الـasset.
class AdhkarView extends StatefulWidget {
  const AdhkarView({super.key, this.data});

  final AdhkarData? data;

  @override
  State<AdhkarView> createState() => _AdhkarViewState();
}

class _AdhkarViewState extends State<AdhkarView> {
  late final Future<AdhkarData> _future = widget.data != null
      ? Future.value(widget.data)
      : AdhkarData.load();

  String? _selectedId;
  final Map<String, DhikrCounter> _counters = {};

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
          final category = _selectedId == null
              ? data.categories.first
              : data.category(_selectedId!);
          final counter = _counters.putIfAbsent(
            category.id,
            () => DhikrCounter(category.items),
          );
          return _buildCategory(context, data, category, counter);
        },
      ),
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
        Wrap(
          spacing: 8,
          children: [
            for (final c in data.categories)
              ChoiceChip(
                label: Text(c.title.tr(context.language)),
                selected: c.id == category.id,
                onSelected: (_) => setState(() => _selectedId = c.id),
              ),
          ],
        ),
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
                'repeat': counter.current.repeat,
              }),
              hint: s.adhkarTapHint,
              onTap: () => setState(counter.tap),
              child: ExcludeSemantics(
                child: InkWell(
                  onTap: () => setState(counter.tap),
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
                            'repeat': counter.current.repeat,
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
              onPressed: () => setState(counter.reset),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < category.items.length; i++)
          ListTile(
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
            trailing: Text('×${category.items[i].repeat}'),
            onTap: () => setState(() => counter.jumpTo(i)),
          ),
      ],
    );
  }
}
