/// واجهة البحث الموحّد المحلي عربيًا RTL: حقل واحد يبحث في المصحف
/// والتفسير والحديث والأذكار والمعرفة والتجويد، نتائج مرتبة بالصلة
/// ومصنفة بشارة مصدرها وموضعها الدقيق، وفلترة بالمصدر بعدّ النتائج.
///
/// الربط (يتركه المنسق): مدخل يفتح `const UnifiedSearchPage()`،
/// واختياريًا [UnifiedSearchPage.onOpenHit] للتنقل من نتيجة إلى
/// موضعها في صفحتها الأصلية اعتمادًا على `hit.ref` (صيغه موثقة في
/// unified_search.dart). بلا callback تعرض الصفحة النص الكامل في
/// ورقة سفلية، فهي تعمل مستقلة.
library;

import 'dart:async';

import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import 'unified_search.dart';
import 'i18n.dart';

class UnifiedSearchPage extends StatefulWidget {
  const UnifiedSearchPage({
    super.key,
    this.index,
    this.indexLoader,
    this.onOpenHit,
  });

  /// فهرس جاهز (اختبارات/مشاركة فهرس بناه التطبيق مرة واحدة).
  final UnifiedSearchIndex? index;

  /// محمّل بديل للاختبارات؛ الافتراضي يقرأ الـassets المدمجة.
  final Future<UnifiedSearchIndex> Function()? indexLoader;

  /// تنقّل اختياري لموضع النتيجة في صفحتها الأصلية.
  final void Function(SearchHit hit)? onOpenHit;

  @override
  State<UnifiedSearchPage> createState() => _UnifiedSearchPageState();
}

class _UnifiedSearchPageState extends State<UnifiedSearchPage> {
  static const _pageSize = 50;

  final _controller = TextEditingController();
  Timer? _debounce;
  UnifiedSearchIndex? _index;
  bool _loading = false;
  bool _loadFailed = false;
  String _query = '';
  SearchSource? _filter;
  int _limit = _pageSize;
  SearchOutcome _outcome = SearchOutcome.empty;

  /// جيل التحميل الجاري: فهرس يصل من الأب أثناء تحميل لا
  /// يدهسه اكتمال التحميل الأقدم بعده.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _index = widget.index;
    if (_index == null) _load();
  }

  @override
  void didUpdateWidget(UnifiedSearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // فهرس مستبدل من الأب (مشاركة فهرس أعيد بناؤه) يُعتمد
    // ويُعاد بحث الاستعلام الحالي عليه؛ بلا هذا تبقى النتائج
    // من الفهرس القديم مهما تغير المدخل.
    if (widget.index != null && !identical(widget.index, oldWidget.index)) {
      _loadGeneration++;
      _index = widget.index;
      _loading = false;
      _loadFailed = false;
      _runSearch();
    } else if (widget.index == null &&
        oldWidget.index != null &&
        _index == null) {
      _load();
    }
  }

  /// البناء يجري في isolate خلفي ([UnifiedSearchIndex.load]) فلا
  /// تتجمد الشاشة: الحقل ظاهر وقابل للكتابة أثناء التجهيز، وما
  /// كُتب يُبحث فور وصول الفهرس دون إعادة كتابة.
  Future<void> _load() async {
    final generation = ++_loadGeneration;
    _loading = true;
    _loadFailed = false;
    try {
      final index = await (widget.indexLoader ?? UnifiedSearchIndex.load)();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _index = index;
        _loading = false;
        _runSearch();
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  void _retry() {
    // الأعلام أولًا في setState مستقلة: محمّل يرمي متزامنًا
    // يصل catch في _load فورًا، فلا setState داخل setState.
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    // إعادة بناء فورية لظهور زر المسح، والبحث نفسه مؤجل بالـdebounce.
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() {
        _query = value;
        _limit = _pageSize;
        _runSearch();
      });
    });
  }

  void _runSearch() {
    final index = _index;
    _outcome = index == null
        ? SearchOutcome.empty
        : index.search(
            _query,
            sources: _filter == null ? null : {_filter!},
            limit: _limit,
          );
  }

  void _clear() {
    _debounce?.cancel();
    _controller.clear();
    setState(() {
      _query = '';
      _limit = _pageSize;
      _outcome = SearchOutcome.empty;
    });
  }

  @override
  Widget build(BuildContext context) {
    final index = _index;
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('البحث الموحّد'.tr(context.language))),
        body: Column(
          children: [
            _buildSearchField(context),
            Expanded(
              child: _loadFailed
                  ? _Message(
                      icon: Icons.error_outline,
                      text: 'تعذّر تحميل مصادر البحث المحلية'.tr(
                        context.language,
                      ),
                      actionLabel: 'إعادة المحاولة'.tr(context.language),
                      onAction: _retry,
                    )
                  : _loading || index == null
                  ? _buildLoading(context)
                  : _buildSearch(context, index),
            ),
          ],
        ),
      ),
    );
  }

  /// حالة تجهيز صريحة أثناء بناء الفهرس في الخلفية: مؤشر ونص
  /// يعلنه قارئ الشاشة، مع بقاء الحقل أعلاه قابلًا للكتابة.
  Widget _buildLoading(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: Text(
                'جارٍ تجهيز فهرس البحث…'.tr(context.language),
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'يُبنى مرة واحدة على جهازك من المصادر المحلية، ويمكنك كتابة ما تبحث عنه الآن وستظهر النتائج فور جهوزيته.'
                  .tr(context.language),
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: TextField(
        controller: _controller,
        onChanged: _onQueryChanged,
        // لصق نص ضخم لا يدخل الحقل أصلًا؛ البحث يأخذ كلمات قليلة.
        inputFormatters: [LengthLimitingTextInputFormatter(200)],
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          labelText: 'ابحث في كل المصادر'.tr(context.language),
          hintText: 'كلمة أو عبارة، بلا تشكيل إن شئت'.tr(context.language),
          // إملاء لوحة مفاتيح النظام إن وُجد زر ميكروفون فيها؛
          // التطبيق نفسه لا يسجّل ولا يتعرّف على الصوت، ولا
          // يدّعي بحثًا صوتيًا (docs/voice-search.md).
          helperText: 'يمكنك الإملاء بزر الميكروفون في لوحة مفاتيح جهازك إن وُجد؛ التطبيق نفسه لا يسجّل صوتك ولا يتعرّف عليه، لكن إملاء لوحة المفاتيح خدمة جهازك وقد يعالج الصوت خارج الجهاز بحسب إعداداتها.'
              .tr(context.language),
          helperMaxLines: 4,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'مسح البحث'.tr(context.language),
                  icon: const Icon(Icons.clear),
                  onPressed: _clear,
                ),
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  Widget _buildSearch(BuildContext context, UnifiedSearchIndex index) {
    final theme = Theme.of(context);
    final hasQuery = normalizeSearchText(_query).length >= 2;
    return Column(
      children: [
        if (index.failedSources.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                Icon(
                  Icons.warning_amber_outlined,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'تعذّر تحميل: {0} — البحث يعمل ببقية المصادر'.trf(
                      context.language,
                      [
                        index.failedSources
                            .map((s) => s.labelFor(context.language))
                            .join('، '),
                      ],
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              ChoiceChip(
                label: Text(
                  hasQuery
                      ? 'الكل ({0})'.trf(context.language, [
                          _outcome.countsBySource.values.fold<int>(
                            0,
                            (a, b) => a + b,
                          ),
                        ])
                      : 'الكل'.tr(context.language),
                ),
                selected: _filter == null,
                onSelected: (_) => setState(() {
                  _filter = null;
                  _limit = _pageSize;
                  _runSearch();
                }),
              ),
              for (final source in SearchSource.values) ...[
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(
                    hasQuery
                        ? '${source.labelFor(context.language)} (${_outcome.countsBySource[source] ?? 0})'
                        : source.labelFor(context.language),
                  ),
                  selected: _filter == source,
                  onSelected: (_) => setState(() {
                    _filter = source;
                    _limit = _pageSize;
                    _runSearch();
                  }),
                ),
              ],
            ],
          ),
        ),
        Expanded(child: _buildResults(context, index, hasQuery)),
      ],
    );
  }

  Widget _buildResults(
    BuildContext context,
    UnifiedSearchIndex index,
    bool hasQuery,
  ) {
    final theme = Theme.of(context);
    if (!hasQuery) {
      final counts = index.entryCountsBySource;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'بحث واحد محلي في {0} مدخلًا، بلا شبكة. التشكيل وصور الألف والياء والتاء المربوطة لا تهم، ويفهم صيغ الكلمة (تعريف وجمع وضمائر)، وإن أخطأت حرفًا اقترح الأقرب موسومًا تقريبيًا.'
                .trf(context.language, [index.entryCount]),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          for (final source in SearchSource.values)
            ListTile(
              leading: Icon(_sourceIcon(source)),
              title: Text(source.labelFor(context.language)),
              trailing: Text(context.digits(counts[source] ?? 0)),
              onTap: () => setState(() => _filter = source),
            ),
        ],
      );
    }
    if (_outcome.hits.isEmpty) {
      return _Message(
        icon: Icons.search_off_outlined,
        text: 'لا نتائج مطابقة — جرّب كلمات أقل أو مصدرًا آخر'.tr(
          context.language,
        ),
      );
    }
    // الحرفي يتصدر دائمًا، فنتائج كلها بصيغة الكلمة تعني غياب
    // الحرفي أصلًا ويجب إعلام المستخدم كما في التقريبي.
    final stemOnly =
        !_outcome.isApproximate &&
        _outcome.hits.isNotEmpty &&
        _outcome.hits.every((hit) => hit.kind == MatchKind.stem);
    return Column(
      children: [
        if (_outcome.isApproximate)
          _Notice(
            text: 'لا مطابقة حرفية ولا بصيغة الكلمة؛ هذه نتائج تقريبية لما يشبه كتابة أو نطق ما كتبته أو أمليته، فتحقق من النص قبل الاعتماد عليه.'
                .tr(context.language),
          ),
        if (stemOnly)
          _Notice(
            text: 'لا مطابقة حرفية هنا؛ هذه نتائج بصيغة أخرى للكلمة نفسها (تعريف أو جمع أو ضمير).'
                .tr(context.language),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Semantics(
              liveRegion: true,
              child: Text(
                _outcome.hasMore
                    ? 'عرض {0} من {1} نتيجة، مرتبة بالصلة'.trf(
                        context.language,
                        [_outcome.hits.length, _outcome.totalMatches],
                      )
                    : '{0} نتيجة، مرتبة بالصلة'.trf(context.language, [
                        _outcome.totalMatches,
                      ]),
                style: theme.textTheme.bodySmall,
              ),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            itemCount: _outcome.hits.length + (_outcome.hasMore ? 1 : 0),
            itemBuilder: (context, i) {
              if (i == _outcome.hits.length) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: OutlinedButton(
                    onPressed: () => setState(() {
                      _limit += _pageSize;
                      _runSearch();
                    }),
                    child: Text('عرض المزيد'.tr(context.language)),
                  ),
                );
              }
              return _HitCard(
                hit: _outcome.hits[i],
                terms: _outcome.terms,
                onTap: () => _showHit(context, _outcome.hits[i]),
              );
            },
          ),
        ),
      ],
    );
  }

  bool _sheetOpen = false;

  Future<void> _showHit(BuildContext context, SearchHit hit) async {
    // ضغطة مزدوجة على بطاقة لا تكدّس ورقتي نتيجة.
    if (_sheetOpen) return;
    _sheetOpen = true;
    final theme = Theme.of(context);
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => Directionality(
          textDirection: context.language.textDirection,
          child: DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.6,
            maxChildSize: 0.92,
            builder: (context, scrollController) => ListView(
              controller: scrollController,
              padding: const EdgeInsets.all(20),
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    Chip(
                      avatar: Icon(_sourceIcon(hit.source), size: 18),
                      label: Text(hit.source.labelFor(context.language)),
                    ),
                    Chip(label: Text(hit.kind.labelFor(context.language))),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  hit.title,
                  textDirection: TextDirection.rtl,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                // الموضع نص عربي دائمًا (جزء/صفحة/مرجع): فقرة RTL
                // صريحة حتى لا يعيد بيدي واجهة LTR ترتيب أرقامه.
                Text(
                  hit.location,
                  textDirection: TextDirection.rtl,
                  style: theme.textTheme.bodySmall,
                ),
                // زر التنقل قبل النص: نص كامل طويل قد يدفعه خارج الشاشة.
                if (widget.onOpenHit != null) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      widget.onOpenHit!(hit);
                    },
                    icon: const Icon(Icons.open_in_new_outlined),
                    label: Text('فتح في موضعه'.tr(context.language)),
                  ),
                ],
                const SizedBox(height: 16),
                SelectableText(
                  hit.entry.fullText,
                  textDirection: TextDirection.rtl,
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.9),
                ),
                if (hit.entry.attribution != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    hit.entry.attribution!,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    } finally {
      _sheetOpen = false;
    }
  }
}

IconData _sourceIcon(SearchSource source) => switch (source) {
  SearchSource.quran => Icons.menu_book_outlined,
  SearchSource.tafsir => Icons.auto_stories_outlined,
  SearchSource.hadith => Icons.format_quote_outlined,
  SearchSource.adhkar => Icons.favorite_outline,
  SearchSource.knowledge => Icons.school_outlined,
  SearchSource.tajweed => Icons.record_voice_over_outlined,
};

class _HitCard extends StatelessWidget {
  const _HitCard({required this.hit, required this.terms, required this.onTap});

  final SearchHit hit;
  final List<String> terms;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: MergeSemantics(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(_sourceIcon(hit.source), size: 18),
                    const SizedBox(width: 6),
                    // خط كبير/عرض ضيق: الاسمان يلفّان بدل فيض الصف.
                    Expanded(
                      child: Text(
                        hit.source.labelFor(context.language),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        hit.kind.labelFor(context.language),
                        style: theme.textTheme.labelSmall,
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _HighlightedText(
                  text: hit.title,
                  terms: terms,
                  kind: hit.kind,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  hit.location,
                  textDirection: TextDirection.rtl,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                _HighlightedText(
                  text: hit.snippet,
                  terms: terms,
                  kind: hit.kind,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.8),
                  maxLines: 4,
                ),
                // إسناد التفسير شرط إعادة نشر يعرض مع كل تفسير،
                // والمقتطف على البطاقة عرض فعلي لا مجرد رابط.
                if (hit.source == SearchSource.tafsir &&
                    hit.entry.attribution != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    hit.entry.attribution!,
                    style: theme.textTheme.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// نص يظلّل الكلمات التي تطابق مصطلحات البحث بعد التطبيع، حتى يرى
/// المستخدم موضع المطابقة رغم اختلاف التشكيل وصور الحروف. في
/// طبقة صيغة الكلمة تُظلَّل الصيغة المطابقة بجذعها، وفي التقريبية
/// ما يقرب كتابة أو نطقًا، وإلا لم يظهر موضع المطابقة أصلًا.
class _HighlightedText extends StatelessWidget {
  const _HighlightedText({
    required this.text,
    required this.terms,
    required this.kind,
    this.style,
    this.maxLines,
  });

  final String text;
  final List<String> terms;
  final MatchKind kind;
  final TextStyle? style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final highlight = TextStyle(
      fontWeight: FontWeight.bold,
      color: Theme.of(context).colorScheme.primary,
      backgroundColor: Theme.of(context).colorScheme.primaryContainer
          .withValues(alpha: 0.55),
    );
    final words = text.split(' ');
    final termStems = [for (final term in terms) lightArabicStem(term)];
    bool matches(String word) {
      final normalized = normalizeSearchText(word);
      if (normalized.isEmpty) return false;
      return switch (kind) {
        MatchKind.exact ||
        MatchKind.prefix ||
        MatchKind.partial => terms.any(normalized.contains),
        MatchKind.stem =>
          terms.any(normalized.contains) ||
              termStems.contains(lightArabicStem(normalized)),
        MatchKind.approximate => terms.any(
          (term) => isApproximateWordMatch(normalized, term),
        ),
      };
    }

    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < words.length; i++) ...[
            if (i > 0) const TextSpan(text: ' '),
            TextSpan(
              text: words[i],
              style: matches(words[i]) ? highlight : null,
            ),
          ],
        ],
      ),
      style: style,
      textDirection: TextDirection.rtl,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
    );
  }
}

/// تنبيه صريح فوق النتائج حين لا تكون حرفية (صيغة كلمة/تقريبية).
class _Notice extends StatelessWidget {
  const _Notice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(text, style: theme.textTheme.bodySmall),
            ),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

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
            Icon(icon, size: 48),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
