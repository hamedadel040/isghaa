import 'package:material_ui/material_ui.dart';

import 'tafsir.dart';
import 'i18n.dart';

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
            return const Center(child: CircularProgressIndicator());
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
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_title, style: theme.textTheme.titleMedium),
          if (widget.ayahText != null) ...[
            const SizedBox(height: 12),
            Text(
              widget.ayahText!,
              textDirection: TextDirection.rtl,
              style: theme.textTheme.titleLarge?.copyWith(height: 1.9),
            ),
          ],
          const SizedBox(height: 12),
          if (text == null)
            _TafsirMessage('لا يوجد تفسير متاح لهذه الآية'.tr(context.language))
          else
            SelectableText(
              text,
              textDirection: TextDirection.rtl,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.9),
            ),
          const SizedBox(height: 16),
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.menu_book_outlined, size: 40),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
        ],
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
  });

  final int surah;
  final int ayah;
  final String? surahName;

  /// نص آية برقمها داخل السورة لعرضه فوق التفسير عند التنقل،
  /// من بيانات المصحف عند الدمج. اختياري.
  final String? Function(int ayah)? ayahTextOf;

  final TafsirData? data;

  @override
  State<TafsirPage> createState() => _TafsirPageState();
}

class _TafsirPageState extends State<TafsirPage> {
  late int _ayah = widget.ayah;
  late final Future<TafsirData> _future = widget.data != null
      ? Future.value(widget.data)
      : TafsirData.load();

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('التفسير الميسر'.tr(context.language))),
        body: FutureBuilder<TafsirData>(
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
              return const Center(child: CircularProgressIndicator());
            }
            final count = data.ayahCount(widget.surah);
            // آية ابتدائية خارج السورة (رابط قديم/مرجع شاذ) تُحصر
            // في أقرب حد بدل عرض «999 / 4» وتنقّل يزحف آية آية
            // نحو النطاق؛ العرض والتنقل من القيمة المحصورة نفسها.
            final ayah = count == 0 ? _ayah : _ayah.clamp(1, count);
            return Column(
              children: [
                Expanded(
                  child: TafsirAyahView(
                    surah: widget.surah,
                    ayah: ayah,
                    surahName: widget.surahName,
                    ayahText: widget.ayahTextOf?.call(ayah),
                    data: data,
                  ),
                ),
                if (count > 0)
                  SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          TextButton.icon(
                            onPressed: ayah > 1
                                ? () => setState(() => _ayah = ayah - 1)
                                : null,
                            icon: const Icon(Icons.arrow_forward),
                            label: Text('الآية السابقة'.tr(context.language)),
                          ),
                          Text('$ayah / $count'),
                          TextButton.icon(
                            onPressed: ayah < count
                                ? () => setState(() => _ayah = ayah + 1)
                                : null,
                            icon: const Icon(Icons.arrow_back),
                            label: Text('الآية التالية'.tr(context.language)),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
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
