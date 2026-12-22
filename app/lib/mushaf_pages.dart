/// تصفح المصحف بالصفحات (١..٦٠٤) لتطبيق «إصغاء».
///
/// الحدود من بيانات تنزيل المحلية نفسها (`QuranData.pageAyahs`):
/// الصفحة تضم الآيات التي تبدأ فيها حتى بداية الصفحة التالية،
/// والآية لا تُقسَّم أبدًا — إن امتدت آية طويلة في المصحف المطبوع
/// إلى الصفحة التالية تُعرض كاملة في صفحة بدايتها، ويُنبَّه لذلك.
///
/// خط الآيات: Amiri Quran بترخيص OFL-1.1، مصدره وتوثيقه في
/// `assets/fonts/SOURCE.md`.
library;

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'design_system.dart';
import 'focus_mode.dart';
import 'i18n.dart';
import 'local_store.dart';
import 'notifications.dart' show SharedPrefsNotificationSettingsStore;
import 'quran_data.dart';
import 'settings.dart' show MushafTextSettings, SharedPrefsSettingsStore;
import 'tafsir_page.dart' show showTafsirSheet;

/// Font family registered in pubspec.yaml for ayah text only.
const quranFontFamily = 'AmiriQuran';

/// Simple colors for these widgets, built from the app palette at the
/// wiring point; falls back to the Material theme (same style as the
/// about/prayer pages).
class MushafPagesPalette {
  const MushafPagesPalette({
    required this.background,
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
  });

  final Color background;
  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;

  static MushafPagesPalette of(BuildContext context, MushafPagesPalette? p) {
    if (p != null) return p;
    final scheme = Theme.of(context).colorScheme;
    return MushafPagesPalette(
      background: scheme.surface,
      surface: scheme.surfaceContainerLow,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }
}

/// Called with (surah, ayah) whenever the reader's position changes,
/// so the host can persist «last reading position» without this file
/// owning storage.
typedef MushafPositionCallback = void Function(int surah, int ayah);

/// آية واحدة داخل نص الصفحة المتصل.
typedef ContinuousAyah = ({int surah, int ayah, String text, String surahName});

/// نص آيات متدفق في فقرة واحدة كصفحة المصحف الورقي: علامة
/// الآية داخل النص، بلا بطاقات ولا أيقونات ولا فواصل بين
/// الآيات. الضغط على أي آية ينادي [onTapAyah].
class ContinuousAyahText extends StatefulWidget {
  const ContinuousAyahText({
    super.key,
    required this.ayahs,
    required this.style,
    required this.markerColor,
    this.highlight,
    this.highlightColor,
    this.onTapAyah,
  });

  final List<ContinuousAyah> ayahs;
  final TextStyle style;
  final Color markerColor;

  /// (سورة، آية) تُميَّز بخلفية خفيفة داخل التدفق.
  final (int, int)? highlight;
  final Color? highlightColor;
  final void Function(ContinuousAyah ayah)? onTapAyah;

  @override
  State<ContinuousAyahText> createState() => _ContinuousAyahTextState();
}

class _ContinuousAyahTextState extends State<ContinuousAyahText> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    final spans = <InlineSpan>[];
    for (final ayah in widget.ayahs) {
      TapGestureRecognizer? recognizer;
      if (widget.onTapAyah != null) {
        recognizer = TapGestureRecognizer()
          ..onTap = () => widget.onTapAyah!(ayah);
        _recognizers.add(recognizer);
      }
      final highlighted =
          widget.highlight == (ayah.surah, ayah.ayah) &&
          widget.highlightColor != null;
      spans.add(
        TextSpan(
          text: '${ayah.text} ',
          recognizer: recognizer,
          style: highlighted
              ? widget.style.copyWith(backgroundColor: widget.highlightColor)
              : widget.style,
        ),
      );
      spans.add(
        TextSpan(
          text: '۝${context.digits(ayah.ayah)} ',
          recognizer: recognizer,
          style: widget.style.copyWith(
            color: widget.markerColor,
            fontSize: (widget.style.fontSize ?? 26) * 0.72,
            backgroundColor: highlighted ? widget.highlightColor : null,
          ),
        ),
      );
    }
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Text.rich(
        TextSpan(children: spans),
        textAlign: TextAlign.justify,
        style: widget.style,
      ),
    );
  }
}

/// قائمة إجراءات آية سفلية: إشارة مرجعية، تفسير، تسميع
/// (و«حفظتها» إن مُرِّرت). الأيقونات هنا فقط، لا بجانب كل آية.
Future<void> showAyahActionsSheet(
  BuildContext context, {
  required ContinuousAyah ayah,
  required bool isBookmarked,
  required Future<void> Function() onToggleBookmark,
  bool? isMemorized,
  Future<void> Function()? onToggleMemorized,
  void Function()? onTasmee,
}) {
  final s = context.strings;
  final language = context.language;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => Directionality(
      textDirection: language.textDirection,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(s.surahAyah(ayah.surahName, ayah.ayah)),
              subtitle: Text(
                ayah.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.rtl,
              ),
            ),
            ListTile(
              key: const ValueKey('ayah-action-bookmark'),
              leading: Icon(
                isBookmarked ? Icons.bookmark : Icons.bookmark_border,
              ),
              title: Text(s.mushafBookmarkTooltip),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                await onToggleBookmark();
              },
            ),
            if (isMemorized != null && onToggleMemorized != null)
              ListTile(
                key: const ValueKey('ayah-action-memorized'),
                leading: Icon(
                  isMemorized ? Icons.check_circle : Icons.check_circle_outline,
                ),
                title: Text(s.mushafMemorizedTooltip),
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  await onToggleMemorized();
                },
              ),
            ListTile(
              key: const ValueKey('ayah-action-tafsir'),
              leading: const Icon(Icons.subject_outlined),
              title: Text('التفسير'.tr(language)),
              onTap: () {
                Navigator.of(sheetContext).pop();
                showTafsirSheet(
                  context,
                  surah: ayah.surah,
                  ayah: ayah.ayah,
                  surahName: ayah.surahName,
                  ayahText: ayah.text,
                );
              },
            ),
            if (onTasmee != null)
              ListTile(
                key: const ValueKey('ayah-action-tasmee'),
                leading: const Icon(Icons.mic_none_outlined),
                title: Text(s.tasmeeTitle),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  onTasmee();
                },
              ),
            const SizedBox(height: DsSpacing.sm),
          ],
        ),
      ),
    ),
  );
}

/// Parses a page number typed in Western or Arabic-Indic digits.
/// Returns null when the text is not a page in 1..[pageCount].
int? parsePageNumber(String raw, int pageCount) {
  final western = String.fromCharCodes(
    raw.trim().runes.map(
      (r) => (r >= 0x0660 && r <= 0x0669)
          ? 0x30 +
                (r - 0x0660) // ٠-٩
          : (r >= 0x06F0 && r <= 0x06F9)
          ? 0x30 +
                (r - 0x06F0) // ۰-۹
          : r,
    ),
  );
  // أرقام فقط: int.tryParse وحده يقبل «+5» و«0x10» فيقفز
  // القارئ لصفحة لم يكتبها.
  if (western.isEmpty ||
      western.length > 9 ||
      !western.codeUnits.every((u) => u >= 0x30 && u <= 0x39)) {
    return null;
  }
  final page = int.parse(western);
  if (page < 1 || page > pageCount) return null;
  return page;
}

class _PageJumpField extends StatefulWidget {
  const _PageJumpField({
    required this.pageCount,
    required this.palette,
    required this.onJump,
  });

  final int pageCount;
  final MushafPagesPalette palette;
  final ValueChanged<int> onJump;

  @override
  State<_PageJumpField> createState() => _PageJumpFieldState();
}

class _PageJumpFieldState extends State<_PageJumpField> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final page = parsePageNumber(_controller.text, widget.pageCount);
    if (page == null) {
      setState(
        () => _error = context.strings.fmt(
          context.strings.mushafPageJumpErrorTemplate,
          {'count': widget.pageCount},
        ),
      );
      return;
    }
    setState(() => _error = null);
    widget.onJump(page);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩۰-۹]')),
                ],
                // تصحيح الرقم يزيل رسالة الرفض فورًا؛ بقاؤها فوق
                // رقم صالح جديد يوحي أن الرفض ما زال قائمًا.
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  hintText: context.strings.fmt(
                    context.strings.mushafPageJumpHintTemplate,
                    {'count': widget.pageCount},
                  ),
                  prefixIcon: const Icon(Icons.menu_book_outlined),
                  filled: true,
                  fillColor: p.surface,
                  border: OutlineInputBorder(
                    borderRadius: DsRadius.button,
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: DsSpacing.md),
            FilledButton(
              onPressed: _submit,
              style: FilledButton.styleFrom(
                backgroundColor: p.primary,
                foregroundColor: p.background,
                padding: const EdgeInsets.symmetric(
                  horizontal: DsSpacing.xl,
                  vertical: DsSpacing.md,
                ),
              ),
              child: Text(context.strings.commonOpenPage),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: DsSpacing.xs),
          // منطقة حية: رفض القفزة يُعلن لقارئ الشاشة فورًا،
          // لا يظهر بصريًا فقط فيظن أن الزر لم يعمل.
          LiveRegionText(
            _error!,
            // accent الذهبي وحده دون 4.5:1 كنص في dawn/paper.
            style: TextStyle(color: ensureContrast(p.accent, p.background)),
          ),
        ],
      ],
    );
  }
}

/// «الصفحات» tab content: continue-from-last-position plus a
/// grid of all pages (jump-to-page lives inside the reader),
/// each labelled with the surah it starts in. Tapping opens
/// [MushafPageReaderPage].
///
/// صندوق قائم بذاته (تمريره الخاص) لمن يستخدمه خارج قائمة
/// منزلقة؛ داخل شاشة المصحف تُستخدم [MushafPagesSliver] حتى
/// تكون الشبكة جزءًا من تمرير الشاشة نفسه.
class MushafPagesTab extends StatelessWidget {
  const MushafPagesTab({
    super.key,
    required this.data,
    this.palette,
    this.onPosition,
    this.onTasmeeAyah,
  });

  final QuranData data;
  final MushafPagesPalette? palette;
  final MushafPositionCallback? onPosition;
  final MushafPositionCallback? onTasmeeAyah;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              DsSpacing.xl,
              DsSpacing.sm,
              DsSpacing.xl,
              DsSpacing.xxl,
            ),
            sliver: MushafPagesSliver(
              data: data,
              palette: palette,
              onPosition: onPosition,
              onTasmeeAyah: onTasmeeAyah,
            ),
          ),
        ],
      ),
    );
  }
}

/// محتوى تبويب «الصفحات» كسلايفر كسول: شبكة الصفحات الـ604
/// تبني المرئي ومحيطه فقط. قبل ذلك كانت `GridView` بـ
/// `shrinkWrap` داخل قائمة الشاشة فبنت البلاطات كلها دفعة
/// واحدة (نحو 27 ألف عنصر و~3 ثوانٍ أول إطار في بيئة
/// الاختبار) كلما فُتح التبويب أو أُعيد بناء الشاشة.
class MushafPagesSliver extends StatefulWidget {
  const MushafPagesSliver({
    super.key,
    required this.data,
    this.palette,
    this.onPosition,
    this.onTasmeeAyah,
  });

  final QuranData data;
  final MushafPagesPalette? palette;
  final MushafPositionCallback? onPosition;
  final MushafPositionCallback? onTasmeeAyah;

  @override
  State<MushafPagesSliver> createState() => _MushafPagesSliverState();
}

class _MushafPagesSliverState extends State<MushafPagesSliver> {
  /// ضغطة مزدوجة على بلاطة/زر قفز لا تفتح قارئي صفحات متراكبين.
  bool _opening = false;

  /// صفحة آخر موضع محفوظ (null = لم يقرأ بعد، فيبدأ من ١).
  int? _lastPage;

  @override
  void initState() {
    super.initState();
    _refreshLastPage();
  }

  void _refreshLastPage() {
    LocalStateController.instance
        .load()
        .then((state) {
          if (!mounted) return;
          final pos = state.lastPosition;
          setState(() {
            _lastPage = pos == null
                ? null
                : widget.data.pageOf(pos.surah, pos.ayah);
          });
        })
        .catchError((Object _) {});
  }

  Future<void> _open(BuildContext context, int page) async {
    if (_opening) return;
    _opening = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MushafPageReaderPage(
            data: widget.data,
            initialPage: page,
            palette: widget.palette,
            onPosition: widget.onPosition,
            onTasmeeAyah: widget.onTasmeeAyah,
          ),
        ),
      );
    } finally {
      _opening = false;
      // العودة من القارئ: زر الإكمال يعكس آخر صفحة قُرئت.
      if (mounted) _refreshLastPage();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = MushafPagesPalette.of(context, widget.palette);
    final s = context.strings;
    final scaler = MediaQuery.textScalerOf(context).scale(1);
    // شاشة ضيقة (<360dp): بلاطات أعرض وأطول ونص يلفّ بدل
    // القصّ، لأن البلاطة المكثفة (~64dp) تقصّ اسم السورة
    // و«الآية N» حتى بخط 100%. الهاتف العادي (390) يبقى
    // على الشبكة المكثفة 5 أعمدة كما هو.
    final narrow = MediaQuery.sizeOf(context).width < 360;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Directionality(
            textDirection: context.language.textDirection,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // الفعل الرئيسي واحد: أكمل من آخر موضع (أو ابدأ
                // من صفحة ١)؛ الشبكة والقفز فهرس ثانوي تحته.
                DsPrimaryButton(
                  key: const ValueKey('mushafContinuePage'),
                  label: _lastPage == null
                      ? s.mushafStartFirstPage
                      : s.fmt(s.mushafContinuePageTemplate, {
                          'page': _lastPage!,
                        }),
                  icon: Icons.menu_book_outlined,
                  onPressed: () => _open(context, _lastPage ?? 1),
                ),
                const SizedBox(height: DsSpacing.lg),
              ],
            ),
          ),
        ),
        SliverGrid.builder(
          // حدّ أقصى لعرض البلاطة بدل أعمدة ثابتة، مكثّفًا:
          // هاتف 390 يعرض 5 أعمدة وصفوفًا أقصر (نحو 20+ صفحة
          // في الشاشة بدل 12 ببطاقات عملاقة)، والتابلت أعمدة
          // أكثر لا بلاطات ~300dp. الحدّ يكبر مع تكبير الخط
          // حتى لا يفيض اسم السورة داخل بلاطة صغيرة عند 200%.
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            // ضيقًا: الحدّ ينمو بمربع مقياس الخط حتى تنقص
            // الأعمدة مع تكبيره (عمودان عند 100%، وعمود
            // واحد عند 150%+) فلا يضيق نص البلاطة نسبيًا.
            maxCrossAxisExtent: narrow
                ? 140 * scaler * scaler
                : 72 * scaler.clamp(1.0, 1.6),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            // ارتفاع صريح ينمو مع الخط: نسبة عرض ثابتة كانت تفيض
            // بعمود البلاطة عند 200% (رقم+سورة+آية مكبّرة).
            // ضيقًا أطول ليتسع لاسم سورة ملفوف (أطول اسم
            // إنجليزي 26 حرفًا) و«الآية N» بلا قصّ.
            mainAxisExtent: narrow
                ? 116 * scaler.clamp(1.0, 2.0)
                : 90 * scaler.clamp(1.0, 2.0),
          ),
          itemCount: widget.data.pageCount,
          itemBuilder: (context, index) {
            final page = index + 1;
            final (surahNumber, ayah) = widget.data.pageStart(page);
            final surah = widget.data.surah(surahNumber);
            return Material(
              color: p.surface,
              borderRadius: BorderRadius.circular(DsRadius.md),
              // بلاطة الصفحة زر واحد بتسمية كاملة لقارئ الشاشة.
              child: Semantics(
                button: true,
                label: s.fmt(s.mushafPageTileLabelTemplate, {
                  'page': page,
                  'name': context.language.surahName(
                    surah.number,
                    surah.name,
                    surah.englishName,
                  ),
                  'ayah': ayah,
                }),
                hint: s.mushafPageTileHint,
                onTap: () => _open(context, page),
                child: ExcludeSemantics(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(DsRadius.md),
                    onTap: () => _open(context, page),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: DsSpacing.xs,
                        vertical: DsSpacing.xs,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(DsRadius.md),
                        border: Border.all(
                          color: p.accent.withValues(alpha: 0.22),
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // رقم الصفحة سطر واحد يُصغَّر عند الحاجة:
                          // التفافه (٦٠٤ عند خط مكبّر في بلاطة
                          // ضيقة) كان يفيض بعمود البلاطة.
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              context.digits(page),
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: p.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: DsSpacing.xs),
                          Text(
                            context.language.surahName(
                              surah.number,
                              surah.name,
                              surah.englishName,
                            ),
                            // ضيقًا يلفّ كاملًا داخل البلاطة
                            // الأعرض/الأطول؛ عاديًا سطر واحد
                            // في الشبكة المكثفة. التسمية الكاملة
                            // لقارئ الشاشة في Semantics أعلاه.
                            maxLines: narrow ? null : 1,
                            overflow: narrow ? null : TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 11, color: p.text),
                          ),
                          Text(
                            s.fmt(s.ayahLabelTemplate, {'ayah': ayah}),
                            maxLines: narrow ? null : 1,
                            overflow: narrow ? null : TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 10, color: p.muted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Reader for one mushaf page at a time: full ayahs of the page,
/// previous/next navigation and jump-to-page. Opening a page (or
/// tapping an ayah) reports the position via [onPosition] so the
/// host's «continue reading» stays in sync.
class MushafPageReaderPage extends StatefulWidget {
  const MushafPageReaderPage({
    super.key,
    required this.data,
    required this.initialPage,
    this.palette,
    this.onPosition,
    this.onTasmeeAyah,
    this.bookmarkController,
  });

  final QuranData data;
  final int initialPage;
  final MushafPagesPalette? palette;
  final MushafPositionCallback? onPosition;

  /// فتح التسميع عند آية مضغوطة (من قائمة إجراءاتها).
  final MushafPositionCallback? onTasmeeAyah;

  /// علامات مرجعية بترقيم حفص نفسه كقارئ السور (صفحة المصحف
  /// حفص)؛ قابل للحقن للاختبار، والافتراضي متحكم التطبيق.
  final LocalStateController? bookmarkController;

  @override
  State<MushafPageReaderPage> createState() => _MushafPageReaderPageState();
}

class _MushafPageReaderPageState extends State<MushafPageReaderPage> {
  late int _page = widget.initialPage.clamp(1, widget.data.pageCount);

  final _scrollController = ScrollController();

  /// كاش آيات الصفحة الحالية وجاريها فقط (٣ صفحات كحد أقصى):
  /// إعادة البناء (وصول الإعدادات مثلًا) لا تعيد اشتقاق قائمة
  /// الآيات، و«التالي/السابق» يجد جاره محمّلًا مسبقًا، وما بَعُد
  /// عن الصفحة الحالية يُخلى فورًا فلا يتراكم مع التنقل الطويل.
  final _ayahsCache = <int, List<AyahRef>>{};

  List<AyahRef> _ayahsFor(int page) =>
      _ayahsCache.putIfAbsent(page, () => widget.data.pageAyahs(page));

  void _prefetchNeighbors() {
    _ayahsCache.removeWhere((page, _) => (page - _page).abs() > 1);
    if (_page > 1) _ayahsFor(_page - 1);
    _ayahsFor(_page);
    if (_page < widget.data.pageCount) _ayahsFor(_page + 1);
  }

  /// خط المصحف وخط التركيز وعدم الإزعاج من الإعدادات المحفوظة؛
  /// الافتراضيات تعمل فورًا وتُستبدل عند وصول المحفوظ.
  MushafTextSettings _text = MushafTextSettings();
  FocusReadingSettings _focus = FocusReadingSettings();
  DoNotDisturbSettings _dnd = DoNotDisturbSettings();

  /// لمس المستخدم خط التركيز قبل وصول الإعداد المحفوظ؛ وصوله
  /// المتأخر لا يدهس اختياره الأحدث في الذاكرة، وحفظات التركيز
  /// متسلسلة فلا تنتهي بترتيب معكوس على القرص.
  bool _focusTouched = false;
  Future<void> _focusSaveChain = Future.value();

  LocalStateController get _bookmarks =>
      widget.bookmarkController ?? LocalStateController.instance;

  @override
  void initState() {
    super.initState();
    _prefetchNeighbors();
    _reportFirstAyah();
    _loadSettings();
    // حالة العلامات المحفوظة تصل فتُحدَّث الأيقونات؛ فشل قراءتها
    // لا يمنع القراءة ولا يدّعي علامات غير مؤكدة.
    _bookmarks
        .load()
        .then((_) {
          if (mounted) setState(() {});
        })
        .catchError((Object _) {});
  }

  @override
  void didUpdateWidget(MushafPageReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialPage != oldWidget.initialPage ||
        !identical(widget.data, oldWidget.data)) {
      _ayahsCache.clear();
      _page = widget.initialPage.clamp(1, widget.data.pageCount);
      _prefetchNeighbors();
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
      _reportFirstAyah();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _ayahsCache.clear();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    try {
      final settings = await const SharedPrefsSettingsStore().load();
      final notif = await SharedPrefsNotificationSettingsStore().load();
      if (!mounted) return;
      setState(() {
        _text = settings.mushafText;
        if (!_focusTouched) _focus = settings.focusReading;
        _dnd = notif.doNotDisturb;
      });
    } catch (_) {
      // تعذّر قراءة الإعدادات لا يمنع القراءة بالافتراضيات.
    }
  }

  FocusContent _focusContent(BuildContext context, int page) {
    final s = context.strings;
    final ayahs = _ayahsFor(page);
    return FocusContent(
      title: s.fmt(s.mushafPageOfTemplate, {
        'page': page,
        'count': widget.data.pageCount,
      }),
      hasPrevious: page > 1,
      hasNext: page < widget.data.pageCount,
      ayahs: [
        for (var i = 0; i < ayahs.length; i++)
          FocusAyah(
            text: ayahs[i].text,
            number: ayahs[i].ayah,
            heading:
                i == 0 || ayahs[i].surah.number != ayahs[i - 1].surah.number
                ? s.surahLabel(
                    context.language.surahName(
                      ayahs[i].surah.number,
                      ayahs[i].surah.name,
                      ayahs[i].surah.englishName,
                    ),
                  )
                : null,
          ),
      ],
    );
  }

  Future<void> _saveFocusSettings(FocusReadingSettings focus) {
    _focus = focus;
    _focusTouched = true;
    _focusSaveChain = _focusSaveChain.then((_) async {
      try {
        const store = SharedPrefsSettingsStore();
        final current = await store.load();
        await store.save(current.copyWith(focusReading: focus));
      } catch (_) {
        // فشل الحفظ لا يقطع جلسة القراءة؛ يبقى الاختيار لهذه الجلسة.
      }
    });
    return _focusSaveChain;
  }

  /// ضغطة مزدوجة على زر التركيز لا تكدّس صفحتي تركيز:
  /// إغلاق إحداهما كان ينهي جلسة الكتم والأخرى ما تزال مفتوحة.
  bool _openingFocus = false;

  Future<void> _openFocus(BuildContext context) async {
    if (_openingFocus) return;
    _openingFocus = true;
    final language = context.language;
    final p = MushafPagesPalette.of(context, widget.palette);
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (focusContext) => FocusReadingPage(
            content: _focusContent(focusContext, _page),
            palette: FocusPalette(
              background: p.background,
              surface: p.surface,
              primary: p.primary,
              accent: p.accent,
              text: p.text,
              muted: p.muted,
            ),
            settings: _focus,
            onSettingsChanged: _saveFocusSettings,
            mutedNote: _dnd.muteDuringFocus
                ? (_dnd.includePrayerNotifications
                          ? 'إشعارات إصغاء مكتومة أثناء التركيز، بما فيها إشعارات الصلاة.'
                          : 'إشعارات إصغاء مكتومة أثناء التركيز، عدا إشعارات الصلاة.')
                      .tr(language)
                : null,
            onPrevious: () {
              if (_page <= 1) return null;
              _goTo(_page - 1);
              return _focusContent(focusContext, _page);
            },
            onNext: () {
              if (_page >= widget.data.pageCount) return null;
              _goTo(_page + 1);
              return _focusContent(focusContext, _page);
            },
          ),
        ),
      );
    } finally {
      _openingFocus = false;
    }
  }

  void _reportFirstAyah() {
    final (surah, ayah) = widget.data.pageStart(_page);
    widget.onPosition?.call(surah, ayah);
  }

  void _goTo(int page) {
    final clamped = page.clamp(1, widget.data.pageCount);
    if (clamped == _page) return;
    setState(() => _page = clamped);
    _prefetchNeighbors();
    // الصفحة الجديدة تبدأ من أعلاها دائمًا: زر «التالي» أسفل
    // الصفحة، وبلا إعادة ضبط كان القارئ يهبط قرب أسفل الصفحة
    // الجديدة (قياس بيئة الاختبار: إزاحة 1493 بعد «التالي»)
    // فيضطر للتمرير صعودًا قبل أن يقرأ.
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _reportFirstAyah();
  }

  Future<void> _toggleBookmark(
    BuildContext context,
    ContinuousAyah ayah,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final language = context.language;
    try {
      await _bookmarks.toggleBookmark(
        AyahPosition(surah: ayah.surah, ayah: ayah.ayah),
      );
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(language),
          ),
        ),
      );
    }
    if (mounted) setState(() {});
  }

  void _onTapAyah(BuildContext context, ContinuousAyah ayah) {
    widget.onPosition?.call(ayah.surah, ayah.ayah);
    showAyahActionsSheet(
      context,
      ayah: ayah,
      isBookmarked: _bookmarks.isBookmarked(
        AyahPosition(surah: ayah.surah, ayah: ayah.ayah),
      ),
      onToggleBookmark: () => _toggleBookmark(context, ayah),
      onTasmee: widget.onTasmeeAyah == null
          ? null
          : () => widget.onTasmeeAyah!(ayah.surah, ayah.ayah),
    );
  }

  /// حجم خط المصحف قابل للضبط من القارئ نفسه ويُحفظ في
  /// الإعدادات نفسها التي يقرأها عند الفتح.
  Future<void> _adjustFontSize(double delta) async {
    final next = (_text.fontSize + delta).clamp(
      MushafTextSettings.minFontSize,
      MushafTextSettings.maxFontSize,
    );
    if (next == _text.fontSize) return;
    setState(() => _text = _text.copyWith(fontSize: next.toDouble()));
    try {
      const store = SharedPrefsSettingsStore();
      final current = await store.load();
      await store.save(current.copyWith(mushafText: _text));
    } catch (_) {
      // فشل الحفظ لا يقطع القراءة؛ يبقى الحجم لهذه الجلسة.
    }
  }

  void _openJump(BuildContext context, MushafPagesPalette p) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => Directionality(
        textDirection: context.language.textDirection,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              DsSpacing.xl,
              DsSpacing.xs,
              DsSpacing.xl,
              DsSpacing.xl,
            ),
            child: _PageJumpField(
              pageCount: widget.data.pageCount,
              palette: p,
              onJump: (page) {
                Navigator.of(sheetContext).pop();
                _goTo(page);
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = MushafPagesPalette.of(context, widget.palette);
    final data = widget.data;
    final ayahs = _ayahsFor(_page);
    final first = ayahs.first;
    final last = ayahs.last;
    final juzFirst = data.juzOf(first.surah.number, first.ayah);
    final juzLast = data.juzOf(last.surah.number, last.ayah);
    final s = context.strings;
    String nameOf(Surah surah) =>
        context.language.surahName(surah.number, surah.name, surah.englishName);
    final surahNames = <String>{for (final ref in ayahs) nameOf(ref.surah)}
        .join(context.language == AppLanguage.ar ? '، ' : ', ');

    // مجموعات متصلة بحسب السورة: عنوان سورة عند بدايتها فقط،
    // والنص فقرة واحدة متدفقة بلا بطاقات آيات ولا أيقونات.
    final groups = <(Surah, List<ContinuousAyah>)>[];
    for (final ref in ayahs) {
      final ayah = (
        surah: ref.surah.number,
        ayah: ref.ayah,
        text: ref.text,
        surahName: nameOf(ref.surah),
      );
      if (groups.isEmpty || groups.last.$1.number != ref.surah.number) {
        groups.add((ref.surah, [ayah]));
      } else {
        groups.last.$2.add(ayah);
      }
    }

    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        backgroundColor: p.background,
        appBar: AppBar(
          backgroundColor: p.background,
          foregroundColor: p.text,
          elevation: 0,
          centerTitle: true,
          // ترويسة خفيفة: اسم السورة، وتحته الصفحة والجزء.
          title: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                s.surahLabel(surahNames),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                '${s.fmt(s.mushafPageOfTemplate, {'page': _page, 'count': data.pageCount})} · '
                '${s.juzLabel(juzFirst)}'
                '${juzFirst == juzLast ? '' : '–${context.digits(juzLast)}'}',
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
            ],
          ),
          actions: [
            AccessibleIconButton(
              key: const ValueKey('mushaf-font-smaller'),
              label: 'تصغير خط المصحف'.tr(context.language),
              icon: Icons.text_decrease,
              color: ensureContrast(p.primary, p.background),
              onPressed: () => _adjustFontSize(-2),
            ),
            AccessibleIconButton(
              key: const ValueKey('mushaf-font-bigger'),
              label: 'تكبير خط المصحف'.tr(context.language),
              icon: Icons.text_increase,
              color: ensureContrast(p.primary, p.background),
              onPressed: () => _adjustFontSize(2),
            ),
            AccessibleIconButton(
              key: const ValueKey('mushaf-jump-page'),
              label: s.commonOpenPage,
              icon: Icons.menu_book_outlined,
              color: ensureContrast(p.primary, p.background),
              onPressed: () => _openJump(context, p),
            ),
            AccessibleIconButton(
              key: const ValueKey('mushaf-open-focus'),
              label: 'وضع تركيز القراءة'.tr(context.language),
              icon: Icons.fullscreen,
              color: ensureContrast(p.primary, p.background),
              onPressed: () => _openFocus(context),
            ),
          ],
        ),
        // تقليب صفحة بالسحب الأفقي كالمصحف الورقي: في العربية
        // السحب يمينًا للصفحة التالية ويسارًا للسابقة (والعكس في
        // LTR)؛ أزرار السابق/التالي باقية لمن لا يسحب.
        body: GestureDetector(
          key: const ValueKey('mushafPageSwipe'),
          onHorizontalDragEnd: (details) {
            final velocity = details.primaryVelocity ?? 0;
            if (velocity.abs() < 300) return;
            final rtl = context.language.isRtl;
            final forward = rtl ? velocity > 0 : velocity < 0;
            _goTo(_page + (forward ? 1 : -1));
          },
          child: ListView(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(
              DsSpacing.xl,
              DsSpacing.sm,
              DsSpacing.xl,
              DsSpacing.xxl,
            ),
            children: [
              Container(
                key: const ValueKey('mushafContinuousPage'),
                padding: DsSpacing.card,
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: DsRadius.card,
                  border: Border.all(color: p.accent.withValues(alpha: 0.2)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (surah, group) in groups) ...[
                      Padding(
                        padding: const EdgeInsets.only(
                          top: DsSpacing.sm,
                          bottom: DsSpacing.xs,
                        ),
                        child: Text(
                          s.surahLabel(nameOf(surah)),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: p.primary,
                          ),
                        ),
                      ),
                      ContinuousAyahText(
                        ayahs: group,
                        style: _text.ayahTextStyle(color: p.text),
                        markerColor: ensureContrast(p.primary, p.surface),
                        onTapAyah: (ayah) => _onTapAyah(context, ayah),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: DsSpacing.md),
              Text(
                s.mushafPageBoundaryNote,
                style: TextStyle(fontSize: 12, color: p.muted, height: 1.6),
              ),
              const SizedBox(height: DsSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _page > 1 ? () => _goTo(_page - 1) : null,
                      icon: Icon(context.language.backChevron),
                      label: Text(s.commonPrevious),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: p.primary,
                        padding: const EdgeInsets.symmetric(
                          vertical: DsSpacing.md,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: DsSpacing.md),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _page < data.pageCount
                          ? () => _goTo(_page + 1)
                          : null,
                      icon: Icon(context.language.forwardChevron),
                      label: Text(s.commonNext),
                      style: FilledButton.styleFrom(
                        backgroundColor: p.primary,
                        foregroundColor: p.background,
                        padding: const EdgeInsets.symmetric(
                          vertical: DsSpacing.md,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
