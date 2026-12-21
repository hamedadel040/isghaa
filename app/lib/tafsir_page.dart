import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'quran_data.dart' show SurahIndex, SurahMeta;
import 'tafsir.dart';
import 'i18n.dart';
import 'design_system.dart';

/// عرض تفسير آية واحدة: نص الآية (إن مُرِّر) ثم تفسيرها حرفيًا من
/// «التفسير الميسر»، وسطر الإسناد أسفله دائمًا (شرط إعادة نشر
/// QuranEnc.com — انظر assets/tafsir/SOURCE.md).
///
/// للدمج في القارئ: ضع هذا الويدجت في أي حاوية، أو استخدم
/// [showTafsirSheet] لفتحه كلوحة سفلية، أو [TafsirPage] كصفحة كاملة
/// بتنقل بين آيات السورة. مرّر [data] جاهزة للاختبار أو لإعادة
/// استخدام نسخة محمّلة، أو اتركها لتحمّل من الـasset (مع تخزين مؤقت).
class TafsirAyahView extends StatefulWidget {
  const TafsirAyahView({
    super.key,
    required this.surah,
    required this.ayah,
    this.surahName,
    this.ayahText,
    this.data,
    this.showHeading = true,
  });

  /// رقم السورة 1..114.
  final int surah;

  /// رقم الآية داخل السورة، 1-based.
  final int ayah;

  /// اسم السورة للعنوان، مثل «الإخلاص». اختياري.
  final String? surahName;

  /// نص الآية لعرضه فوق التفسير (من بيانات المصحف)، اختياري.
  final String? ayahText;

  final TafsirData? data;

  /// العنوان «تفسير سورة… الآية…» لازم في اللوحة السفلية،
  /// ومكرر في الصفحة الكاملة حيث المنتقي والعدّاد يعرّفان
  /// الموضع؛ هناك يُخفى ليبدأ النص فورًا.
  final bool showHeading;

  @override
  State<TafsirAyahView> createState() => _TafsirAyahViewState();
}

class _TafsirAyahViewState extends State<TafsirAyahView> {
  // يُثبَّت الـFuture حتى لا يعاد التحميل (ووميض مؤشر الانتظار)
  // مع كل إعادة بناء، كالتنقل بين الآيات.
  late Future<TafsirData> _future = _resolve();

  Future<TafsirData> _resolve() =>
      widget.data != null ? Future.value(widget.data) : TafsirData.load();

  @override
  void didUpdateWidget(TafsirAyahView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data, widget.data)) _future = _resolve();
  }

  String get _title => widget.surahName == null
      ? 'تفسير الآية {0} من السورة {1}'.trf(context.language, [
          widget.ayah,
          widget.surah,
        ])
      : 'تفسير سورة {0} — الآية {1}'.trf(context.language, [
          widget.surahName,
          widget.ayah,
        ]);

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: FutureBuilder<TafsirData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _TafsirMessage('تعذّر تحميل التفسير'.tr(context.language));
          }
          final loaded = snapshot.data;
          if (loaded == null) {
            return Center(
              child: Semantics(
                label: 'جارٍ تحميل التفسير'.tr(context.language),
                child: const CircularProgressIndicator(),
              ),
            );
          }
          return _buildContent(context, loaded);
        },
      ),
    );
  }

  Widget _buildContent(BuildContext context, TafsirData loaded) {
    final theme = Theme.of(context);
    final text = loaded.tafsirFor(widget.surah, widget.ayah);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(DsSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showHeading)
            AccessibleHeading(_title, style: theme.textTheme.titleMedium),
          if (widget.ayahText != null) ...[
            const SizedBox(height: DsSpacing.md),
            Text(
              widget.ayahText!,
              textDirection: TextDirection.rtl,
              style: theme.textTheme.titleLarge?.copyWith(height: 1.9),
            ),
          ],
          const SizedBox(height: DsSpacing.md),
          if (text == null)
            _TafsirMessage('لا يوجد تفسير متاح لهذه الآية'.tr(context.language))
          else
            SelectableText(
              text,
              textDirection: TextDirection.rtl,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.9),
            ),
          const SizedBox(height: DsSpacing.lg),
          const Divider(),
          Text(
            loaded.source.attribution,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _TafsirMessage extends StatelessWidget {
  const _TafsirMessage(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.menu_book_outlined, size: 40),
            const SizedBox(height: DsSpacing.md),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

/// صفحة تفسير كاملة لآية، مع تنقل للآية السابقة/التالية داخل السورة
/// نفسها (حدودها من بيانات التفسير). للدمج: ادفعها بـNavigator من
/// القارئ عند الضغط على آية واختيار «التفسير».
class TafsirPage extends StatefulWidget {
  const TafsirPage({
    super.key,
    required this.surah,
    required this.ayah,
    this.surahName,
    this.ayahTextOf,
    this.data,
    this.surahIndex,
  });

  final int surah;
  final int ayah;
  final String? surahName;

  /// نص آية برقمها داخل السورة لعرضه فوق التفسير عند التنقل،
  /// من بيانات المصحف عند الدمج. اختياري. يخص [surah] الابتدائية
  /// فقط؛ عند اختيار سورة أخرى من المنتقي لا يُستدعى حتى لا
  /// يُعرض نص آية من سورة فوق تفسير سورة أخرى.
  final String? Function(int ayah)? ayahTextOf;

  final TafsirData? data;

  /// فهرس أسماء السور لمنتقي السورة؛ الافتراضي يُحمَّل كسولًا
  /// من الأصل الخفيف (12KB) لا من المصحف كاملًا. قابل للحقن
  /// في الاختبارات. فشل تحميله لا يحجب التفسير: يظهر المنتقي
  /// بأرقام السور.
  final Future<SurahIndex> Function()? surahIndex;

  @override
  State<TafsirPage> createState() => _TafsirPageState();
}

class _TafsirPageState extends State<TafsirPage> {
  // سورة ابتدائية خارج 1..114 (رابط قديم/مرجع شاذ) تُحصر من
  // البداية: بلا حصر يعرض المنتقي أقرب سورة بينما المحتوى
  // لسورة غير موجودة فلا تفسير ولا تنقّل.
  late int _surah = widget.surah.clamp(1, 114);
  late int _ayah = widget.ayah;
  late final Future<TafsirData> _future = widget.data != null
      ? Future.value(widget.data)
      : TafsirData.load();
  late final Future<SurahIndex?> _indexFuture =
      (widget.surahIndex ?? SurahIndex.load)().then<SurahIndex?>(
        (index) => index,
        onError: (_) => null,
      );

  String _surahLabel(BuildContext context, SurahMeta? meta, int number) =>
      meta == null
      ? 'السورة {0}'.trf(context.language, [number])
      : '{0} — {1}'.trf(context.language, [
          number,
          context.language.surahName(number, meta.name, meta.englishName),
        ]);

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('التفسير الميسر'.tr(context.language))),
        body: ResponsiveContent(
          child: FutureBuilder<TafsirData>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: _TafsirMessage(
                    'تعذّر تحميل التفسير'.tr(context.language),
                  ),
                );
              }
              final data = snapshot.data;
              if (data == null) {
                return Center(
                  child: Semantics(
                    label: 'جارٍ تحميل التفسير'.tr(context.language),
                    child: const CircularProgressIndicator(),
                  ),
                );
              }
              final count = data.ayahCount(_surah);
              // آية ابتدائية خارج السورة (رابط قديم/مرجع شاذ) تُحصر
              // في أقرب حد بدل عرض «999 / 4» وتنقّل يزحف آية آية
              // نحو النطاق؛ العرض والتنقل من القيمة المحصورة نفسها.
              final ayah = count == 0 ? _ayah : _ayah.clamp(1, count);
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: FutureBuilder<SurahIndex?>(
                      future: _indexFuture,
                      builder: (context, indexSnapshot) {
                        final index = indexSnapshot.data;
                        return DropdownButtonFormField<int>(
                          key: const ValueKey('tafsirSurahPicker'),
                          initialValue: _surah.clamp(1, data.surahCount),
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: 'اختر السورة'.tr(context.language),
                            border: const OutlineInputBorder(),
                          ),
                          items: [
                            for (var n = 1; n <= data.surahCount; n++)
                              DropdownMenuItem(
                                value: n,
                                child: Text(
                                  _surahLabel(context, index?.surahs[n - 1], n),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) {
                            if (value == null || value == _surah) return;
                            setState(() {
                              _surah = value;
                              _ayah = 1;
                            });
                          },
                        );
                      },
                    ),
                  ),
                  Expanded(
                    child: TafsirAyahView(
                      surah: _surah,
                      ayah: ayah,
                      surahName: _surah == widget.surah
                          ? widget.surahName
                          : null,
                      ayahText: _surah == widget.surah
                          ? widget.ayahTextOf?.call(ayah)
                          : null,
                      data: data,
                      showHeading: false,
                    ),
                  ),
                  if (count > 0)
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: DsSpacing.lg,
                          vertical: DsSpacing.sm,
                        ),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            // ضيق/خط كبير: نص الزر يلتف عشرات
                            // الأسطر فينفجر ارتفاع الصف ويفيض
                            // العمود؛ أيقونات بتسمية دلالية
                            // (tooltip) وهدف لمس كامل بدلًا منه.
                            final compact =
                                constraints.maxWidth < 400 ||
                                MediaQuery.textScalerOf(context).scale(1) > 1.3;
                            final counter = Semantics(
                              container: true,
                              liveRegion: true,
                              label: 'الآية {0} من {1}'.trf(context.language, [
                                ayah,
                                count,
                              ]),
                              child: ExcludeSemantics(
                                child: Text(
                                  '${context.digits(ayah)} / '
                                  '${context.digits(count)}',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            );
                            if (compact) {
                              return Row(
                                children: [
                                  IconButton(
                                    tooltip: 'الآية السابقة'.tr(
                                      context.language,
                                    ),
                                    constraints: const BoxConstraints(
                                      minWidth: A11y.minTouchTarget,
                                      minHeight: A11y.minTouchTarget,
                                    ),
                                    onPressed: ayah > 1
                                        ? () => setState(() => _ayah = ayah - 1)
                                        : null,
                                    icon: Icon(context.language.backArrow),
                                  ),
                                  Expanded(child: counter),
                                  IconButton(
                                    tooltip: 'الآية التالية'.tr(
                                      context.language,
                                    ),
                                    constraints: const BoxConstraints(
                                      minWidth: A11y.minTouchTarget,
                                      minHeight: A11y.minTouchTarget,
                                    ),
                                    onPressed: ayah < count
                                        ? () => setState(() => _ayah = ayah + 1)
                                        : null,
                                    icon: Icon(context.language.forwardArrow),
                                  ),
                                ],
                              );
                            }
                            return Row(
                              children: [
                                Flexible(
                                  child: TextButton.icon(
                                    onPressed: ayah > 1
                                        ? () => setState(() => _ayah = ayah - 1)
                                        : null,
                                    icon: Icon(context.language.backArrow),
                                    label: Text(
                                      'الآية السابقة'.tr(context.language),
                                    ),
                                  ),
                                ),
                                counter,
                                Flexible(
                                  child: TextButton.icon(
                                    onPressed: ayah < count
                                        ? () => setState(() => _ayah = ayah + 1)
                                        : null,
                                    icon: Icon(context.language.forwardArrow),
                                    label: Text(
                                      'الآية التالية'.tr(context.language),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// يفتح تفسير آية في لوحة سفلية — أنسب ربط من قارئ المصحف
/// (ضغطة مطولة على الآية ثم «التفسير»).
Future<void> showTafsirSheet(
  BuildContext context, {
  required int surah,
  required int ayah,
  String? surahName,
  String? ayahText,
  TafsirData? data,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => Directionality(
      textDirection: context.language.textDirection,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.8,
        ),
        child: TafsirAyahView(
          surah: surah,
          ayah: ayah,
          surahName: surahName,
          ayahText: ayahText,
          data: data,
        ),
      ),
    ),
  );
}
