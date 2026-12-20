/// واجهة الأحاديث عربيًا RTL: قائمة تصنيفات (المجموعات)، بحث نصي
/// بدون تشكيل، وصفحة قراءة الحديث كاملًا بمصدره ورقمه ودرجته إن وردت.
///
/// الربط (يتركه المنسق): مدخل في درج «المجمع» يفتح `const HadithPage()`
/// وتسجيل `assets/hadith/hadith.json` في pubspec.
library;

import 'package:material_ui/material_ui.dart';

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
  String _query = '';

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
        body: FutureBuilder<HadithData>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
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
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        TextField(
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            hintText: 'ابحث في نص الحديث…'.tr(context.language),
            prefixIcon: const Icon(Icons.search),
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
        if (results.isEmpty)
          _Message(
            palette: p,
            icon: Icons.search_off_outlined,
            text: 'لا نتائج مطابقة لبحثك.'.tr(context.language),
          )
        else
          for (final hadith in results) ...[
            Card(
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
            const SizedBox(height: 8),
          ],
        const SizedBox(height: 8),
        Text(
          data.attribution,
          style: TextStyle(color: p.muted, fontSize: 12, height: 1.5),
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
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
          children: [
            Text(
              hadith.text,
              textDirection: TextDirection.rtl,
              style: TextStyle(color: p.text, fontSize: 20, height: 2),
            ),
            const SizedBox(height: 24),
            const Divider(),
            _MetaRow(
              palette: p,
              label: 'المجموعة'.tr(context.language),
              value: hadith.categoryTitle,
            ),
            _MetaRow(
              palette: p,
              label: 'رقم الحديث'.tr(context.language),
              value: '${hadith.number}',
            ),
            if (hadith.referenceBook != null && hadith.referenceHadith != null)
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
            Text(
              attribution,
              style: TextStyle(color: p.muted, fontSize: 12, height: 1.5),
            ),
          ],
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: TextStyle(
                color: palette.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(value, style: TextStyle(color: palette.text)),
          ),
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
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.muted, height: 1.6),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 12),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
