/// واجهة الأحاديث عربيًا RTL: قائمة تصنيفات (المجموعات)، بحث نصي
/// بدون تشكيل، وصفحة قراءة الحديث كاملًا بمصدره ورقمه ودرجته إن وردت.
///
/// الربط (يتركه المنسق): مدخل في درج «المجمع» يفتح `const HadithPage()`
/// وتسجيل `assets/hadith/hadith.json` في pubspec.
library;

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'hadith.dart';
import 'i18n.dart';

/// ألوان بسيطة للويدجت، تُبنى من Palette التطبيق عند الربط،
/// وإن لم تُمرَّر أُخذت من ثيم Material الحالي (نفس أسلوب بقية الصفحات).
class HadithPalette {
  const HadithPalette({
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

  factory HadithPalette.fromTheme(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return HadithPalette(
      surface: scheme.surface,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }
}

/// صفحة الأحاديث: تصنيفات وبحث وقائمة، والضغط يفتح القراءة الكاملة.
class HadithPage extends StatefulWidget {
  const HadithPage({super.key, this.palette, this.dataLoader});

  final HadithPalette? palette;

  /// محمّل بيانات بديل للاختبارات؛ الافتراضي يقرأ الـasset المدمج.
  final Future<HadithData> Function()? dataLoader;

  @override
  State<HadithPage> createState() => _HadithPageState();
}

class _HadithPageState extends State<HadithPage> {
  late Future<HadithData> _future;
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// null يعني كل المجموعات.
  String? _categoryId;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<HadithData> _load() => (widget.dataLoader ?? HadithData.load)();

  void _retry() => setState(() {
    _future = _load();
  });

  @override
  Widget build(BuildContext context) {
    final p = widget.palette ?? HadithPalette.fromTheme(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('الأحاديث'.tr(context.language))),
        body: ResponsiveContent(
          child: FutureBuilder<HadithData>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return Center(
                  child: Semantics(
                    label: 'جارٍ تحميل الأحاديث'.tr(context.language),
                    child: const CircularProgressIndicator(),
                  ),
                );
              }
              if (snapshot.hasError || !snapshot.hasData) {
                return _Message(
                  palette: p,
                  icon: Icons.error_outline,
                  text: 'تعذّر تحميل بيانات الأحاديث المحلية.'.tr(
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

  Widget _content(HadithPalette p, HadithData data) {
    if (data.totalCount == 0) {
      return _Message(
        palette: p,
        icon: Icons.auto_stories_outlined,
        text: 'لا توجد أحاديث محمّلة بعد.'.tr(context.language),
      );
    }
    final results = data.search(_query, categoryId: _categoryId);
    // قائمة كسولة: 82 بطاقة كانت تُبنى كلها دفعة واحدة عند كل
    // ضغطة بحث؛ الآن تُبنى الظاهرة فقط. العنصر 0 رأس (بحث +
    // تصنيفات + عدّاد)، والأخير إسناد المصدر.
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      itemCount: results.isEmpty ? 3 : results.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) return _header(p, data, results.length);
        if (index == (results.isEmpty ? 2 : results.length + 1)) {
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _Attribution(palette: p, text: data.attribution),
          );
        }
        if (results.isEmpty) {
          return _Message(
            palette: p,
            icon: Icons.search_off_outlined,
            text: 'لا نتائج مطابقة لبحثك.'.tr(context.language),
          );
        }
        final hadith = results[index - 1];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Card(
            color: p.surface,
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: p.primary.withValues(alpha: 0.12),
                foregroundColor: p.primary,
                child: Text(context.digits(hadith.number)),
              ),
              title: Text(
                '{0} — الحديث {1}'.trf(context.language, [
                  hadith.categoryTitle.tr(context.language),
                  hadith.number,
                ]),
                style: TextStyle(color: p.text, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                hadith.preview,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.muted, height: 1.6),
              ),
              trailing: Icon(context.language.forwardChevron, color: p.muted),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => HadithDetailPage(
                    hadith: hadith,
                    palette: widget.palette,
                    attribution: data.attribution,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _header(HadithPalette p, HadithData data, int resultCount) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => _query = value),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: 'بحث'.tr(context.language),
            hintText: 'ابحث في نص الحديث…'.tr(context.language),
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _searchController.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'مسح البحث'.tr(context.language),
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                  ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            filled: true,
            fillColor: p.surface,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: Text(
                'الكل ({0})'.trf(context.language, [data.totalCount]),
              ),
              selected: _categoryId == null,
              onSelected: (_) => setState(() => _categoryId = null),
            ),
            for (final category in data.categories)
              ChoiceChip(
                label: Text(
                  '${category.title.tr(context.language)} '
                  '(${context.digits(category.items.length)})',
                ),
                selected: _categoryId == category.id,
                onSelected: (_) => setState(() => _categoryId = category.id),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (_query.trim().isNotEmpty || _categoryId != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: LiveRegionText(
              'نتائج البحث: {0}'.trf(context.language, [resultCount]),
              style: TextStyle(color: p.muted, fontSize: 13),
            ),
          ),
      ],
    );
  }
}

/// صفحة قراءة حديث واحد كاملًا مع مصدره ورقمه ودرجته إن وردت في المصدر.
class HadithDetailPage extends StatelessWidget {
  const HadithDetailPage({
    super.key,
    required this.hadith,
    this.palette,
    required this.attribution,
  });

  final Hadith hadith;
  final HadithPalette? palette;
  final String attribution;

  @override
  Widget build(BuildContext context) {
    final p = palette ?? HadithPalette.fromTheme(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            '{0} — الحديث {1}'.trf(context.language, [
              hadith.categoryTitle.tr(context.language),
              hadith.number,
            ]),
          ),
        ),
        body: ResponsiveContent(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
            children: [
              Text(
                // فواصل `<br>` في نص المصدر أسطرٌ لا حروف تُطبع.
                hadith.displayText,
                textDirection: TextDirection.rtl,
                style: TextStyle(color: p.text, fontSize: 20, height: 2),
              ),
              const SizedBox(height: 24),
              const Divider(),
              _MetaRow(
                palette: p,
                label: 'المجموعة'.tr(context.language),
                value: hadith.categoryTitle.tr(context.language),
              ),
              _MetaRow(
                palette: p,
                label: 'رقم الحديث'.tr(context.language),
                value: context.digits(hadith.number),
              ),
              if (hadith.referenceBook != null &&
                  hadith.referenceHadith != null)
                _MetaRow(
                  palette: p,
                  label: 'مرجع المصدر'.tr(context.language),
                  value: 'كتاب {0}، حديث {1}'.trf(context.language, [
                    hadith.referenceBook,
                    hadith.referenceHadith,
                  ]),
                ),
              if (hadith.grades.isNotEmpty)
                for (final grade in hadith.grades)
                  _MetaRow(
                    palette: p,
                    label: 'الدرجة ({0})'.trf(context.language, [grade.name]),
                    value: grade.grade,
                  )
              else
                _MetaRow(
                  palette: p,
                  label: 'الدرجة'.tr(context.language),
                  value: 'لم ينشر المصدر درجة منفصلة لهذا الحديث.'.tr(
                    context.language,
                  ),
                ),
              const SizedBox(height: 16),
              _Attribution(palette: p, text: attribution),
            ],
          ),
        ),
      ),
    );
  }
}

/// سطر إسناد المصدر: الإسناد إنجليزي كما نشره المصدر، فيُعرض
/// LTR ومحاذى لبداية القراءة حتى لا تنعكس الروابط وعلامات
/// الترقيم داخل صفحة عربية.
class _Attribution extends StatelessWidget {
  const _Attribution({required this.palette, required this.text});

  final HadithPalette palette;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.centerLeft,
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

  final HadithPalette palette;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final labelStyle = TextStyle(
      color: palette.muted,
      fontWeight: FontWeight.w600,
    );
    final valueStyle = TextStyle(color: palette.text);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      // عند خط كبير يضيق عمود التسمية الثابت فيلتف كل حرف تقريبًا؛
      // تتكدس التسمية فوق القيمة بدل ذلك.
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
                SizedBox(width: 110, child: Text(label, style: labelStyle)),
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

  final HadithPalette palette;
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
            const SizedBox(height: 12),
            LiveRegionText(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.muted, height: 1.6),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 12),
              FilledButton(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, A11y.minTouchTarget),
                ),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
