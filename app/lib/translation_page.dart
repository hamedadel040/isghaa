import 'package:material_ui/material_ui.dart';

import 'content_packs.dart';
import 'content_packs_page.dart';
import 'pack_content.dart';
import 'quran_data.dart';
import 'translation.dart';
import 'i18n.dart';
import 'design_system.dart';

/// نمط نص طبعة بعينها: إن كان لها خط مدمج مخصص (الأردية:
/// Nastaliq، البنغالية: Noto Sans Bengali) طُبِّق على نصها فقط
/// بتكبير الحجم وارتفاع السطر المضبوطين لمقاييس خطها في
/// [TranslationEdition.textSizeBump] و
/// [TranslationEdition.textLineHeight] — النستعليق متراكب
/// عموديًا فيحتاج ارتفاعًا واسعًا، والبنغالية أقل منه بكثير،
/// فلا يصح رقم واحد للاثنين. [heightDelta] يضيّق الارتفاع
/// نسبيًا للحواشي والعناوين والرقائق، و[sizeBump] يتجاوز
/// تكبير الطبعة (صفر للعناوين والرقائق). بقية الطبعات ترجع
/// بنمط الثيم كما هو بلا تغيير.
TextStyle? editionTextStyle(
  TranslationEdition edition,
  TextStyle? base, {
  double? sizeBump,
  double heightDelta = 0,
}) {
  final family = edition.fontFamily;
  final fallback = edition.fontFamilyFallback;
  if (family == null && fallback == null) return base;
  if (family == null) {
    // طبعة بلا خط مدمج: خط الثيم كما هو، مع تفضيل خطوط نظام
    // لغتها للتشكيل الصحيح.
    return (base ?? const TextStyle()).copyWith(fontFamilyFallback: fallback);
  }
  final lineHeight = edition.textLineHeight;
  return (base ?? const TextStyle()).copyWith(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontSize: (base?.fontSize ?? 16) + (sizeBump ?? edition.textSizeBump),
    height: lineHeight == null ? base?.height : lineHeight + heightDelta,
  );
}

/// نص طبعة موسوم بلغتها لقارئ الشاشة (ينطق الأردية/البنغالية
/// بصوت لغتها لا بصوت واجهة عربية/إنجليزية)، باتجاه الطبعة.
Text editionText(String text, TranslationEdition edition, {TextStyle? style}) {
  return Text.rich(
    TextSpan(text: text, locale: Locale(edition.languageCode)),
    textDirection: edition.isRtl ? TextDirection.rtl : TextDirection.ltr,
    style: style,
  );
}

/// سطر الإسناد لاتيني دائمًا (عنوان الطبعة + QuranEnc.com +
/// الإصدار) فيُعرض LTR حتى مع طبعة RTL كالأردية؛ باتجاه RTL
/// ينعكس ترتيب علامات الترقيم ورقم الإصدار ويُحاذى لليمين.
Text attributionText(String attribution, {TextStyle? style}) {
  return Text.rich(
    TextSpan(text: attribution, locale: const Locale('en')),
    textDirection: TextDirection.ltr,
    style: style,
  );
}

/// عرض ترجمة معاني آية واحدة بالطبعة المختارة (إنجليزية افتراضيًا):
/// نص الآية (إن مُرِّر) ثم الترجمة وحواشيها حرفيًا باتجاه نص
/// الطبعة، وسطر الإسناد أسفله دائمًا (شرط إعادة نشر QuranEnc.com
/// — انظر assets/translation/SOURCE.md).
/// مرّر [data] جاهزة للاختبار، أو اتركها لتحمّل من الـasset.
class AyahTranslationView extends StatefulWidget {
  const AyahTranslationView({
    super.key,
    required this.surah,
    required this.ayah,
    this.surahName,
    this.ayahText,
    this.edition = TranslationEdition.english,
    this.data,
    this.packManager,
  });

  /// رقم السورة 1..114 (ترقيم حفص).
  final int surah;

  /// رقم الآية داخل السورة، 1-based.
  final int ayah;

  final String? surahName;
  final String? ayahText;
  final TranslationEdition edition;
  final TranslationData? data;

  /// مدير حزم لبوابة «نزّلها أولًا» (اختبارات)؛ الافتراضي
  /// المدير الإنتاجي المشترك.
  final ContentPackManager? packManager;

  @override
  State<AyahTranslationView> createState() => _AyahTranslationViewState();
}

class _AyahTranslationViewState extends State<AyahTranslationView> {
  late Future<TranslationData> _future = _resolve();

  Future<TranslationData> _resolve() =>
      // بيانات جاهزة من طبعة أخرى لا تُعرض بصمت مكان المطلوبة؛
      // تُحمَّل الطبعة المطلوبة نفسها (نفس قاعدة TranslationPage).
      (widget.data != null && widget.data!.edition == widget.edition)
      ? Future.value(widget.data)
      : TranslationData.load(widget.edition);

  @override
  void didUpdateWidget(AyahTranslationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data, widget.data) ||
        oldWidget.edition != widget.edition) {
      _future = _resolve();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<TranslationData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          final error = snapshot.error;
          if (error is PackRequiredException) {
            // طبعة غير مضمّنة بلا حزمة سليمة: بوابة تنزيل
            // بحجمها، لا خطأ عام ولا ترجمة لغة أخرى بديلًا.
            return PackRequiredView(
              packId: error.packId,
              compact: true,
              manager: widget.packManager,
              onRetry: () => setState(() => _future = _resolve()),
            );
          }
          return Text('تعذّر تحميل الترجمة من الجهاز.'.tr(context.language));
        }
        final data = snapshot.data;
        // FutureBuilder يحتفظ بنتيجة الطبعة السابقة أثناء تحميل
        // الجديدة: عرضها كان يقدّم ترجمة لغة سابقة مكان المطلوبة
        // حتى يصل التحميل. لا يُعرض إلا نص الطبعة المطلوبة نفسها.
        if (data == null || data.edition != widget.edition) {
          return const Center(child: CircularProgressIndicator());
        }
        final translation = data.translationFor(widget.surah, widget.ayah);
        if (translation == null) {
          return Text('لا ترجمة لهذا المرجع.'.tr(context.language));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.ayahText != null) ...[
              Text(
                widget.ayahText!,
                textDirection: TextDirection.rtl,
                style: const TextStyle(
                  fontFamily: 'AmiriQuran',
                  fontSize: 24,
                  height: 1.9,
                ),
              ),
              const SizedBox(height: DsSpacing.md),
            ],
            editionText(
              translation.text,
              data.edition,
              style: editionTextStyle(
                data.edition,
                Theme.of(context).textTheme.bodyLarge,
              ),
            ),
            if (translation.hasFootnotes) ...[
              const SizedBox(height: DsSpacing.sm),
              editionText(
                translation.footnotes,
                data.edition,
                style: editionTextStyle(
                  data.edition,
                  Theme.of(context).textTheme.bodySmall,
                  heightDelta: -0.1,
                ),
              ),
            ],
            const SizedBox(height: DsSpacing.md),
            attributionText(
              data.source.attribution,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
      },
    );
  }
}

/// صفحة ترجمة سورة كاملة آيةً آية، مع مبدّل لغة (كل طبعات
/// [TranslationEdition]) وتنقل بين السور وسطر الإسناد دائمًا.
/// مرّر [data] أو [dataLoader] للاختبار.
class TranslationPage extends StatefulWidget {
  const TranslationPage({
    super.key,
    this.initialSurah = 1,
    this.initialEdition,
    this.data,
    this.dataLoader,
    this.packManager,
    this.surahIndex,
  });

  final int initialSurah;
  final TranslationEdition? initialEdition;
  final TranslationData? data;
  final Future<TranslationData> Function(TranslationEdition edition)?
  dataLoader;

  /// مدير حزم لبوابة «نزّلها أولًا» (اختبارات)؛ الافتراضي
  /// المدير الإنتاجي المشترك.
  final ContentPackManager? packManager;

  /// فهرس أسماء السور لمنتقي السورة؛ الافتراضي يُحمَّل كسولًا
  /// من الأصل الخفيف. فشل تحميله لا يحجب الترجمة: يظهر
  /// المنتقي برقم السورة وعدد آياتها كما قبل.
  final Future<SurahIndex> Function()? surahIndex;

  @override
  State<TranslationPage> createState() => _TranslationPageState();
}

class _TranslationPageState extends State<TranslationPage> {
  late int _surah = widget.initialSurah.clamp(1, 114);
  // Default edition follows the UI language when it has a meaning
  // translation (English/Indonesian); Arabic UI keeps English as
  // before. An explicit initial edition always wins.
  late TranslationEdition _edition =
      widget.initialEdition ??
      widget.data?.edition ??
      switch (LanguageController.instance.language) {
        AppLanguage.id => TranslationEdition.indonesian,
        _ => TranslationEdition.english,
      };
  late Future<TranslationData> _future = _load();
  SurahIndex? _index;

  @override
  void initState() {
    super.initState();
    (widget.surahIndex ?? SurahIndex.load)().then((index) {
      if (mounted) setState(() => _index = index);
    }, onError: (_) {});
  }

  Future<TranslationData> _load() =>
      widget.dataLoader?.call(_edition) ??
      (widget.data != null && widget.data!.edition == _edition
          ? Future.value(widget.data)
          : TranslationData.load(_edition));

  void _selectEdition(TranslationEdition edition) {
    if (edition == _edition) return;
    setState(() {
      _edition = edition;
      _future = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    // اسم اللغة في العنوان بخط طبعته ولغتها (الأردية Nastaliq)
    // وحده، وبقية العنوان بخط الواجهة؛ نص واحد بخط النستعليق
    // كله كان سيشوّه العربية/الإنجليزية حوله.
    final titleTemplate = 'ترجمة المعاني — {0}'.tr(context.language);
    final titleParts = titleTemplate.split('{0}');
    return Scaffold(
      appBar: AppBar(
        title: titleParts.length == 2
            ? Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: titleParts[0]),
                    TextSpan(
                      text: _edition.label,
                      locale: Locale(_edition.languageCode),
                      style: editionTextStyle(
                        _edition,
                        Theme.of(context).textTheme.titleLarge,
                        sizeBump: 0,
                        heightDelta: -0.3,
                      ),
                    ),
                    TextSpan(text: titleParts[1]),
                  ],
                ),
              )
            : Text(
                'ترجمة المعاني — {0}'.trf(context.language, [_edition.label]),
              ),
      ),
      // رقائق اللغات ظاهرة دائمًا حتى عند بوابة «نزّلها أولًا»:
      // الرجوع لطبعة مضمّنة (en/id) يعمل دون اتصال فورًا.
      body: Column(
        children: [
          // صف أفقي واحد قابل للتمرير بدل التفاف الرقائق
          // عدة صفوف تزاحم النص (نمط منتقي اللغة في
          // Quran.com): المحتوى أولًا.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                for (final edition in TranslationEdition.values)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ChoiceChip(
                      label: editionText(
                        edition.label,
                        edition,
                        style: editionTextStyle(
                          edition,
                          Theme.of(context).textTheme.labelLarge,
                          sizeBump: 0,
                          heightDelta: -0.3,
                        ),
                      ),
                      selected: _edition == edition,
                      onSelected: (_) => _selectEdition(edition),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<TranslationData>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  final error = snapshot.error;
                  if (error is PackRequiredException) {
                    return PackRequiredView(
                      packId: error.packId,
                      manager: widget.packManager,
                      onRetry: () => setState(() => _future = _load()),
                    );
                  }
                  return Center(
                    child: Text(
                      'تعذّر تحميل الترجمة من الجهاز.'.tr(context.language),
                    ),
                  );
                }
                final data = snapshot.data;
                // كما في RiwayatPage: نتيجة الطبعة السابقة تبقى في
                // snapshot أثناء تحميل المختارة، وعرضها هنا كان
                // يقدّم نص لغة سابقة بعنوان المختارة ورقائقها
                // وإسنادها القديم. لا يُعرض إلا نص المختارة نفسها.
                if (data == null || data.edition != _edition) {
                  return const Center(child: CircularProgressIndicator());
                }
                final verses = data.surahTranslation(_surah);
                return Column(
                  children: [
                    // رأس قابل للتمرير عند تكبير الخط/ضيق الشاشة فلا
                    // يزاحم قائمة الآيات حتى الفيض.
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: DsSpacing.lg,
                              ),
                              child: Row(
                                children: [
                                  IconButton(
                                    icon: Icon(context.language.backChevron),
                                    tooltip: 'السورة السابقة'.tr(
                                      context.language,
                                    ),
                                    onPressed: _surah > 1
                                        ? () => setState(() => _surah--)
                                        : null,
                                  ),
                                  Expanded(
                                    child: DropdownButton<int>(
                                      value: _surah,
                                      isExpanded: true,
                                      underline: const SizedBox.shrink(),
                                      items: [
                                        for (var n = 1; n <= 114; n++)
                                          DropdownMenuItem(
                                            value: n,
                                            child: Text(
                                              _index == null
                                                  ? 'سورة {0} ({1} آية)'.trf(
                                                      context.language,
                                                      [
                                                        context.digits(n),
                                                        context.digits(
                                                          data.ayahCount(n),
                                                        ),
                                                      ],
                                                    )
                                                  : '${context.digits(n)} — '
                                                        '${context.language.surahName(n, _index!.surahs[n - 1].name, _index!.surahs[n - 1].englishName)}'
                                                        ' (${context.digits(data.ayahCount(n))})',
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                      ],
                                      onChanged: (value) {
                                        if (value != null) {
                                          setState(() => _surah = value);
                                        }
                                      },
                                    ),
                                  ),
                                  IconButton(
                                    icon: Icon(context.language.forwardChevron),
                                    tooltip: 'السورة التالية'.tr(
                                      context.language,
                                    ),
                                    onPressed: _surah < 114
                                        ? () => setState(() => _surah++)
                                        : null,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        // Reset scroll when surah/edition changes instead of
                        // landing mid-surah at the previous offset.
                        key: ValueKey('translation-${_edition.key}-$_surah'),
                        padding: const EdgeInsets.all(DsSpacing.lg),
                        itemCount: verses.length,
                        itemBuilder: (context, index) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              editionText(
                                '$_surah:${index + 1}  ${verses[index].text}',
                                _edition,
                                style: editionTextStyle(
                                  _edition,
                                  Theme.of(context).textTheme.bodyLarge,
                                ),
                              ),
                              // Source footnotes are part of the content; the
                              // republication terms forbid deleting them.
                              if (verses[index].hasFootnotes) ...[
                                const SizedBox(height: DsSpacing.xs),
                                editionText(
                                  verses[index].footnotes,
                                  _edition,
                                  style: editionTextStyle(
                                    _edition,
                                    Theme.of(context).textTheme.bodySmall,
                                    heightDelta: -0.1,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: attributionText(
                        data.source.attribution,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
