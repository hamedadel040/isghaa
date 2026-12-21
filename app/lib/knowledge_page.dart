/// واجهة «المعرفة» عربيًا RTL: أقسام السيرة وقصص الأنبياء وأسماء الله
/// الحسنى والأدعية، بحث نصي بدون تشكيل داخل القسم أو عبر الأقسام،
/// وصفحة قراءة كاملة بمصدرها. القسم الذي تعذّر له مصدر موثق يظهر
/// «قيد المراجعة» مع سبب التعذّر، بلا محتوى مخترع.
///
/// الربط (يتركه المنسق): مدخل في درج «المجمع» يفتح `const KnowledgePage()`
/// وتسجيل `assets/knowledge/knowledge.json` في pubspec.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'knowledge.dart';
import 'session_tip.dart';
import 'i18n.dart';
import 'design_system.dart';

/// ألوان بسيطة للويدجت، تُبنى من Palette التطبيق عند الربط،
/// وإن لم تُمرَّر أُخذت من ثيم Material الحالي (نفس أسلوب بقية الصفحات).
class KnowledgePalette {
  const KnowledgePalette({
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
  });

  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;

  factory KnowledgePalette.fromTheme(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return KnowledgePalette(
      surface: scheme.surface,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }
}

/// صياغة عدد المدخلات بصيغة عربية سليمة: مدخل واحد/مدخلان/مداخل/مدخلًا.
String _entriesLabel(int count, AppLanguage language) => switch (count) {
  0 => 'لا مدخلات بعد'.tr(language),
  1 => 'مدخل واحد'.tr(language),
  2 => 'مدخلان'.tr(language),
  >= 3 && <= 10 => '{0} مداخل'.trf(language, [count]),
  _ => '{0} مدخلًا'.trf(language, [count]),
};

/// حقل بحث موحّد: عنوان مقروء لقارئ الشاشة (لا تلميح فقط) وزر مسح
/// بهدف لمس كامل يظهر عند وجود نص.
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.palette,
    required this.controller,
    required this.hint,
    required this.onChanged,
  });

  final KnowledgePalette palette;
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        labelText: 'بحث'.tr(context.language),
        hintText: hint,
        prefixIcon: const Icon(Icons.search),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'مسح البحث'.tr(context.language),
                icon: const Icon(Icons.clear),
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
              ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        filled: true,
        fillColor: palette.surface,
      ),
    );
  }
}

/// سطر عدّاد نتائج يُعلن لقارئ الشاشة عند تغيّره.
class _ResultsCount extends StatelessWidget {
  const _ResultsCount({required this.palette, required this.count});

  final KnowledgePalette palette;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Semantics(
        liveRegion: true,
        child: Text(
          'نتائج البحث: {0}'.trf(context.language, [
            _entriesLabel(count, context.language),
          ]),
          style: TextStyle(color: palette.muted, fontSize: 13),
        ),
      ),
    );
  }
}

/// صفحة المعرفة: قائمة الأقسام، وبحث عبر كل الأقسام المتاحة.
class KnowledgePage extends StatefulWidget {
  const KnowledgePage({super.key, this.palette, this.dataLoader});

  final KnowledgePalette? palette;

  /// محمّل بيانات بديل للاختبارات؛ الافتراضي يقرأ الـasset المدمج.
  final Future<KnowledgeData> Function()? dataLoader;

  @override
  State<KnowledgePage> createState() => _KnowledgePageState();
}

class _KnowledgePageState extends State<KnowledgePage> {
  late Future<KnowledgeData> _future;
  final _searchController = TextEditingController();
  String _query = '';
  Timer? _debounce;

  /// آخر بحث منفَّذ ونتائجه: إعادة البناء الفورية عند كل ضغطة
  /// (لزر المسح) كانت تعيد مسح النصوص كلها بالاستعلام القديم
  /// قبل انقضاء التأجيل، فيضيع مقصد التأجيل أصلًا. النتائج
  /// صالحة ما دام الاستعلام والبيانات لم يتغيرا.
  KnowledgeData? _searchedData;
  String? _searchedQuery;
  List<KnowledgeItem> _searchResults = const [];

  List<KnowledgeItem> _search(KnowledgeData data) {
    if (!identical(_searchedData, data) || _searchedQuery != _query) {
      _searchedData = data;
      _searchedQuery = _query;
      _searchResults = data.search(_query);
    }
    return _searchResults;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() => _query = '');
  }

  /// بحث المعرفة يمسح نصوصًا فوق مليون حرف متزامنًا؛ عند كل
  /// ضغطة كان يجمّد الكتابة. إعادة بناء فورية لزر المسح،
  /// والبحث نفسه بعد توقف قصير (نفس نمط البحث الموحد).
  void _onSearchChanged(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      setState(() => _query = '');
      return;
    }
    setState(() {});
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _query = value);
    });
  }

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<KnowledgeData> _load() => (widget.dataLoader ?? KnowledgeData.load)();

  void _retry() => setState(() {
    _future = _load();
  });

  @override
  Widget build(BuildContext context) {
    final p = widget.palette ?? KnowledgePalette.fromTheme(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('المعرفة'.tr(context.language))),
        body: ResponsiveContent(
          child: FutureBuilder<KnowledgeData>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return Center(
                  child: Semantics(
                    label: 'جارٍ تحميل بيانات المعرفة'.tr(context.language),
                    child: CircularProgressIndicator(),
                  ),
                );
              }
              if (snapshot.hasError || !snapshot.hasData) {
                return _Message(
                  palette: p,
                  icon: Icons.error_outline,
                  text: 'تعذّر تحميل بيانات المعرفة المحلية.'.tr(
                    context.language,
                  ),
                  actionLabel: 'إعادة المحاولة'.tr(context.language),
                  onAction: _retry,
                );
              }
              return _content(p, snapshot.data!);
            },
          ),
        ),
      ),
    );
  }

  Widget _content(KnowledgePalette p, KnowledgeData data) {
    final searching = _query.trim().isNotEmpty;
    final results = searching ? _search(data) : const <KnowledgeItem>[];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: _SearchField(
            palette: p,
            controller: _searchController,
            hint: 'ابحث في السيرة والقصص والأسماء والأدعية…'.tr(
              context.language,
            ),
            onChanged: _onSearchChanged,
          ),
        ),
        Expanded(
          child: searching
              ? _resultsList(p, data, results)
              : _sectionsList(p, data),
        ),
      ],
    );
  }

  Widget _sectionsList(KnowledgePalette p, KnowledgeData data) {
    if (data.sections.isEmpty) {
      return _Message(
        palette: p,
        icon: Icons.library_books_outlined,
        text:
            'لا أقسام معرفة متاحة بعد. ستظهر هنا عند توفر مصادر موثقة الترخيص.'
                .tr(context.language),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      itemCount: data.sections.length,
      separatorBuilder: (_, _) => const SizedBox(height: DsSpacing.sm),
      itemBuilder: (context, index) {
        final section = data.sections[index];
        return Card(
          color: p.surface,
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: p.primary.withValues(alpha: 0.12),
              foregroundColor: p.primary,
              child: Icon(_sectionIcon(section.id)),
            ),
            title: Text(
              section.title,
              style: TextStyle(color: p.text, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              section.isAvailable
                  ? [
                      if (section.subtitle != null &&
                          section.subtitle!.isNotEmpty)
                        section.subtitle!,
                      _entriesLabel(section.items.length, context.language),
                    ].join('\n')
                  : 'قيد المراجعة — لم يتوفر مصدر مرخّص موثق بعد'.tr(
                      context.language,
                    ),
              style: TextStyle(color: p.muted, height: 1.6),
            ),
            trailing: Icon(context.language.forwardChevron, color: p.muted),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => KnowledgeSectionPage(
                  section: section,
                  palette: widget.palette,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _resultsList(
    KnowledgePalette p,
    KnowledgeData data,
    List<KnowledgeItem> results,
  ) {
    if (results.isEmpty) {
      return _Message(
        palette: p,
        icon: Icons.search_off_outlined,
        text: 'لا نتائج مطابقة لبحثك. جرّب كلمات أقل أو صياغة أخرى؛ البحث يتجاهل التشكيل.'
            .tr(context.language),
        actionLabel: 'مسح البحث'.tr(context.language),
        onAction: _clearSearch,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ResultsCount(palette: p, count: results.length),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
            itemCount: results.length,
            separatorBuilder: (_, _) => const SizedBox(height: DsSpacing.sm),
            itemBuilder: (context, index) =>
                _itemCard(p, data, results[index], number: null),
          ),
        ),
      ],
    );
  }

  Widget _itemCard(
    KnowledgePalette p,
    KnowledgeData data,
    KnowledgeItem item, {
    required int? number,
  }) {
    return Card(
      color: p.surface,
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: p.primary.withValues(alpha: 0.12),
          foregroundColor: p.primary,
          child: number != null
              ? Text(context.digits(number))
              : Icon(_sectionIcon(item.sectionId), size: 20),
        ),
        title: Text(
          item.title,
          style: TextStyle(color: p.text, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${item.sectionTitle}${item.subtitle != null ? ' — ${item.subtitle}' : ''}\n${item.preview}',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: p.muted, height: 1.6),
        ),
        trailing: Icon(context.language.forwardChevron, color: p.muted),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => KnowledgeDetailPage(
              item: item,
              palette: widget.palette,
              attribution: data.section(item.sectionId).attribution,
            ),
          ),
        ),
      ),
    );
  }
}

IconData _sectionIcon(String sectionId) => switch (sectionId) {
  'seera' => Icons.auto_stories_outlined,
  'prophets' => Icons.menu_book_outlined,
  'asma' => Icons.star_outline,
  'duas' => Icons.volunteer_activism_outlined,
  _ => Icons.library_books_outlined,
};

/// صفحة قسم واحد: تنبيه المصدر، بحث داخلي، قائمة المدخلات، وإسناد المصدر.
/// قسم «قيد المراجعة» يعرض سبب التعذّر فقط.
class KnowledgeSectionPage extends StatefulWidget {
  const KnowledgeSectionPage({super.key, required this.section, this.palette});

  final KnowledgeSection section;
  final KnowledgePalette? palette;

  @override
  State<KnowledgeSectionPage> createState() => _KnowledgeSectionPageState();
}

class _KnowledgeSectionPageState extends State<KnowledgeSectionPage> {
  final _searchController = TextEditingController();
  String _query = '';
  Timer? _debounce;

  /// آخر بحث منفَّذ ونتائجه، كصفحة المعرفة: إعادة البناء عند كل
  /// ضغطة لا تعيد مسح أبواب القسم الطويلة بالاستعلام القديم.
  KnowledgeSection? _searchedSection;
  String? _searchedQuery;
  List<KnowledgeItem> _searchResults = const [];

  List<KnowledgeItem> _search(KnowledgeSection section) {
    if (!identical(_searchedSection, section) || _searchedQuery != _query) {
      _searchedSection = section;
      _searchedQuery = _query;
      _searchResults = KnowledgeData(sections: [section])
          .search(_query, sectionId: section.id);
    }
    return _searchResults;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() => _query = '');
  }

  // نفس تأجيل صفحة المعرفة: أبواب الكتب طويلة والبحث متزامن.
  void _onSearchChanged(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      setState(() => _query = '');
      return;
    }
    setState(() {});
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _query = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette ?? KnowledgePalette.fromTheme(context);
    final section = widget.section;
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text(section.title)),
        body: ResponsiveContent(
          child: section.isAvailable
              ? _availableBody(p, section)
              : _Message(
                  palette: p,
                  icon: Icons.hourglass_empty_outlined,
                  text: 'هذا القسم قيد المراجعة.\n{0}'.trf(context.language, [
                    section.unavailableReason ??
                        'لم يتوفر مصدر مرخّص موثق لهذا القسم بعد، ولن نعرض محتوى غير موثق المصدر.'
                            .tr(context.language),
                  ]),
                ),
        ),
      ),
    );
  }

  Widget _availableBody(KnowledgePalette p, KnowledgeSection section) {
    final results = _search(section);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // العنوان الفرعي ظاهر في قائمة الأقسام أصلًا،
              // وملاحظة المصدر/الصدق في كارت جلسة يختفي؛
              // البحث والقائمة أولًا بلا جدار شرح.
              if (section.note != null)
                SessionTipCard(
                  id: 'knowledge-note-${section.id}',
                  text: section.note!,
                ),
              _SearchField(
                palette: p,
                controller: _searchController,
                hint: 'ابحث في {0}…'.trf(context.language, [section.title]),
                onChanged: _onSearchChanged,
              ),
            ],
          ),
        ),
        if (_query.trim().isNotEmpty && results.isNotEmpty)
          _ResultsCount(palette: p, count: results.length),
        Expanded(
          child: section.items.isEmpty
              ? _Message(
                  palette: p,
                  icon: Icons.hourglass_empty_outlined,
                  text: 'لا مدخلات في هذا القسم بعد.'.tr(context.language),
                )
              : results.isEmpty
              ? _Message(
                  palette: p,
                  icon: Icons.search_off_outlined,
                  text: 'لا نتائج مطابقة لبحثك في {0}. جرّب كلمات أقل؛ البحث يتجاهل التشكيل.'
                      .trf(context.language, [section.title]),
                  actionLabel: 'مسح البحث'.tr(context.language),
                  onAction: _clearSearch,
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  // إسناد المصدر آخر القائمة (كنمط الأحاديث)
                  // لا مثبّتًا أسفل الشاشة يأكلها في كل زيارة؛
                  // ويبقى كاملًا في صفحة كل مدخل.
                  itemCount:
                      results.length + (section.attribution != null ? 1 : 0),
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: DsSpacing.sm),
                  itemBuilder: (context, index) {
                    if (index == results.length) {
                      return Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: _AttributionText(
                          text: section.attribution!,
                          palette: p,
                        ),
                      );
                    }
                    final item = results[index];
                    final number = section.items.indexOf(item) + 1;
                    return Card(
                      color: p.surface,
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: p.primary.withValues(alpha: 0.12),
                          foregroundColor: p.primary,
                          child: Text(context.digits(number)),
                        ),
                        title: Text(
                          item.title,
                          style: TextStyle(
                            color: p.text,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          item.preview,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.muted, height: 1.6),
                        ),
                        trailing: Icon(
                          context.language.forwardChevron,
                          color: p.muted,
                        ),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => KnowledgeDetailPage(
                              item: item,
                              palette: widget.palette,
                              attribution: section.attribution,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// صفحة قراءة مدخل واحد كاملًا مع ملاحظته ومرجعه وإسناد مصدره.
class KnowledgeDetailPage extends StatelessWidget {
  const KnowledgeDetailPage({
    super.key,
    required this.item,
    this.palette,
    this.attribution,
  });

  final KnowledgeItem item;
  final KnowledgePalette? palette;
  final String? attribution;

  @override
  Widget build(BuildContext context) {
    final p = palette ?? KnowledgePalette.fromTheme(context);
    // يُحسب مرة واحدة: أبواب الكتب بعشرات آلاف الحروف، ومسحها
    // مرتين (الاتجاه والمحاذاة) في كل بناء إهدار بلا مقابل.
    final textLatin = _isMostlyLatin(item.text);
    final noteLatin = item.note == null ? false : _isMostlyLatin(item.note!);
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text(item.sectionTitle)),
        body: ResponsiveContent(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
            children: [
              AccessibleHeading(
                item.title,
                style: TextStyle(
                  color: p.text,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  height: 1.6,
                ),
              ),
              if (item.subtitle != null) ...[
                const SizedBox(height: 6),
                Text(
                  item.subtitle!,
                  style: TextStyle(color: p.muted, height: 1.6),
                ),
              ],
              const SizedBox(height: DsSpacing.lg),
              // معاني الأسماء إنجليزية كما في المصدر: تُعرض LTR حتى لا
              // تنعكس علامات الترقيم وترتيب الجمل داخل صفحة RTL.
              Directionality(
                textDirection: textLatin
                    ? TextDirection.ltr
                    : TextDirection.rtl,
                child: Align(
                  alignment: textLatin
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: Text(
                    item.text.trim().isEmpty
                        ? 'لا نص لهذا المدخل في المصدر المتاح.'.tr(
                            context.language,
                          )
                        : item.text,
                    style: TextStyle(color: p.text, fontSize: 19, height: 1.9),
                  ),
                ),
              ),
              if (item.note != null) ...[
                const SizedBox(height: 24),
                const Divider(),
                AccessibleHeading(
                  'المعنى كما ورد في المصدر'.tr(context.language),
                  style: TextStyle(
                    color: p.text,
                    fontWeight: FontWeight.w600,
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: DsSpacing.sm),
                Directionality(
                  textDirection: noteLatin
                      ? TextDirection.ltr
                      : TextDirection.rtl,
                  child: Align(
                    alignment: noteLatin
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    child: Text(
                      item.note!,
                      style: TextStyle(color: p.muted, height: 1.7),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              const Divider(),
              if (item.reference != null)
                _MetaRow(
                  palette: p,
                  label: 'المرجع'.tr(context.language),
                  value: item.reference!,
                ),
              // اسم القسم في شريط العنوان أصلًا؛ لا تكرار.
              if (attribution != null) ...[
                const SizedBox(height: DsSpacing.lg),
                _AttributionText(text: attribution!, palette: p),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// هل النص لاتيني غالبًا؟ (معاني الأسماء وإسنادات MIT/CC بالإنجليزية)
bool _isMostlyLatin(String text) {
  var latin = 0;
  var arabic = 0;
  for (final rune in text.runes) {
    if ((rune >= 0x41 && rune <= 0x5A) || (rune >= 0x61 && rune <= 0x7A)) {
      latin++;
    } else if (rune >= 0x600 && rune <= 0x6FF) {
      arabic++;
    }
  }
  return latin > arabic;
}

/// نص إسناد المصدر باتجاه يناسب لغته، حتى تبقى الروابط والتراخيص
/// الإنجليزية مقروءة داخل الواجهة العربية.
class _AttributionText extends StatelessWidget {
  const _AttributionText({required this.text, required this.palette});

  final String text;
  final KnowledgePalette palette;

  @override
  Widget build(BuildContext context) {
    final ltr = _isMostlyLatin(text);
    return Directionality(
      textDirection: ltr ? TextDirection.ltr : TextDirection.rtl,
      child: Align(
        alignment: ltr ? Alignment.centerLeft : Alignment.centerRight,
        child: Text(
          text,
          style: TextStyle(color: palette.muted, fontSize: 12, height: 1.5),
        ),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.palette,
    required this.label,
    required this.value,
  });

  final KnowledgePalette palette;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final labelStyle = TextStyle(
      color: palette.muted,
      fontWeight: FontWeight.w600,
      height: 1.6,
    );
    final valueStyle = TextStyle(color: palette.text, height: 1.6);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.xs),
      child: isLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: labelStyle),
                Text(value, style: valueStyle),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 90, child: Text(label, style: labelStyle)),
                Expanded(child: Text(value, style: valueStyle)),
              ],
            ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.palette,
    required this.icon,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final KnowledgePalette palette;
  final IconData icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: palette.muted),
            const SizedBox(height: DsSpacing.md),
            LiveRegionText(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.muted, height: 1.7),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: DsSpacing.lg),
              FilledButton(
                onPressed: onAction,
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
