// SPDX-License-Identifier: AGPL-3.0-or-later
// حوار تصدير تقرير التقدم PDF في «إصغاء»: تنبيه خصوصية قبل الإنشاء،
// وخيار صريح لتضمين أسماء الأبناء وتقدمهم (مغلق افتراضيًا)، ثم
// توليد محلي كامل واختيار صريح من المستخدم بين:
// - الحفظ عبر منتقي نظام التشغيل القائم (file_picker) أو مجلد
//   مستندات التطبيق عند تعذّر المنتقي،
// - أو فتح ورقة مشاركة نظام التشغيل (progress_report_share.dart)
//   لإرساله للعائلة أو المعلم.
// لا مشاركة ولا حفظ تلقائيًا أبدًا، ولا رفع لأي خادم؛ لا يغادر
// التقرير الجهاز إلا بوجهة يختارها المستخدم بنفسه في ورقة
// المشاركة أو ملف يحفظه ثم يرسله بنفسه.

import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'family.dart';
import 'i18n.dart';
import 'progress_pdf.dart';
import 'progress_report_share.dart';
import 'stats.dart';

/// يحفظ بايتات PDF ويرجع وصفًا لمكان الحفظ، أو null إن ألغى
/// المستخدم الحفظ. قابل للحقن في الاختبارات.
typedef ProgressPdfSaver = Future<String?> Function(
  String fileName,
  Uint8List bytes,
);

/// الحفظ الافتراضي: منتقي حفظ نظام التشغيل (يختار المستخدم المكان،
/// ومنه يستطيع المشاركة بأدوات نظامه)، وعند تعذّره على منصة ما يُحفظ
/// في مجلد مستندات التطبيق كما في تصدير العائلة القائم.
Future<String?> saveProgressPdfWithSystemPicker(
  String fileName,
  Uint8List bytes,
) async {
  try {
    final uri = await FilePicker.saveFile(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    return uri?.toString();
  } catch (_) {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}

Future<Uint8List> _loadBundledFont() async {
  final data = await rootBundle.load('assets/fonts/AmiriQuran.ttf');
  try {
    // إخلاء كاش الـbundle: بدونه تبقى بايتات الخط (136,920
    // بايت) محتجزة بعد أول تصدير طوال عمر العملية، والتصدير
    // حدث نادر. الـview المرجعة تُبقي البافر حيًا أثناء
    // التصدير فقط ثم يُجمع.
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    rootBundle.evict('assets/fonts/AmiriQuran.ttf');
  }
}

/// يعرض حوار التصدير ويرجع رسالة نتيجة لعرضها للمستخدم، أو null
/// إن أغلق الحوار دون حفظ أو مشاركة.
Future<String?> showProgressReportExportDialog(
  BuildContext context, {
  required StatsData data,
  required StatsPeriod period,
  required DateTime today,
  Future<FamilyState> Function()? familyLoader,
  Future<Uint8List> Function()? fontLoader,
  ProgressPdfSaver? saver,
  ProgressPdfSharer? sharer,
  DateTime Function()? clock,
}) => showDialog<String>(
  context: context,
  builder: (_) => ProgressReportExportDialog(
    data: data,
    period: period,
    today: today,
    familyLoader: familyLoader,
    fontLoader: fontLoader,
    saver: saver,
    sharer: sharer,
    clock: clock,
  ),
);

class ProgressReportExportDialog extends StatefulWidget {
  const ProgressReportExportDialog({
    super.key,
    required this.data,
    required this.period,
    required this.today,
    this.familyLoader,
    this.fontLoader,
    this.saver,
    this.sharer,
    this.clock,
  });

  final StatsData data;
  final StatsPeriod period;
  final DateTime today;
  final Future<FamilyState> Function()? familyLoader;
  final Future<Uint8List> Function()? fontLoader;
  final ProgressPdfSaver? saver;

  /// فاتح ورقة المشاركة؛ الافتراضي ورقة نظام التشغيل الحقيقية،
  /// ويُحقن بمنصة وهمية في الاختبارات.
  final ProgressPdfSharer? sharer;

  /// ساعة توليد التقرير واسم ملفه؛ تُحقن في الاختبارات حتى
  /// تُقارن بايتات المشاركة بالتقرير المتوقع حرفيًا.
  final DateTime Function()? clock;

  @override
  State<ProgressReportExportDialog> createState() =>
      _ProgressReportExportDialogState();
}

enum _ExportAction { save, share }

class _ProgressReportExportDialogState
    extends State<ProgressReportExportDialog> {
  FamilyState? _family;
  bool _includeFamily = false;
  _ExportAction? _busyAction;
  String? _error;
  String? _status;

  /// مرساة ورقة المشاركة على iPad حتى تنبثق من زر المشاركة نفسه.
  final _shareButtonKey = GlobalKey();

  bool get _busy => _busyAction != null;

  @override
  void initState() {
    super.initState();
    _loadFamily();
  }

  Future<void> _loadFamily() async {
    try {
      final family =
          await (widget.familyLoader ?? SharedPrefsFamilyStore().load)();
      if (mounted) setState(() => _family = family);
    } catch (_) {
      // تعذّر قراءة العائلة لا يمنع تقرير التقدم نفسه.
      if (mounted) setState(() => _family = FamilyState());
    }
  }

  /// توليد التقرير محليًا. اسم الملف بلا أي اسم شخصي، وقسم
  /// العائلة لا يدخل إلا بخيار المستخدم الصريح المغلق افتراضيًا.
  Future<(String, Uint8List)> _buildPdf() async {
    final fontBytes = await (widget.fontLoader ?? _loadBundledFont)();
    final now = (widget.clock ?? DateTime.now)();
    final pdf = buildProgressReportPdf(
      fontBytes: fontBytes,
      data: widget.data,
      period: widget.period,
      today: widget.today,
      generatedAt: now,
      family: _family,
      includeFamily: _includeFamily,
    );
    String two(int v) => v.toString().padLeft(2, '0');
    final fileName =
        'isghaa-progress-${now.year}${two(now.month)}${two(now.day)}.pdf';
    return (fileName, pdf);
  }

  void _begin(_ExportAction action) => setState(() {
    _busyAction = action;
    _error = null;
    _status = null;
  });

  Future<void> _export() async {
    if (_busy) return;
    _begin(_ExportAction.save);
    try {
      final (fileName, pdf) = await _buildPdf();
      final location = await (widget.saver ?? saveProgressPdfWithSystemPicker)(
        fileName,
        pdf,
      );
      if (!mounted) return;
      Navigator.pop(
        context,
        location == null
            ? 'أُلغي الحفظ، ولم يُحفظ أي ملف.'.tr(context.language)
            : 'حُفظ تقرير PDF في: {0}'.trf(context.language, [location]),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busyAction = null;
        _error = 'تعذّر إنشاء ملف PDF أو حفظه. لم يُرسل شيء إلى أي مكان.'.tr(
          context.language,
        );
      });
    }
  }

  Rect? _shareOrigin() {
    final box =
        _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _share() async {
    if (_busy) return;
    _begin(_ExportAction.share);
    final language = context.language;
    final (String, Uint8List) built;
    try {
      built = await _buildPdf();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busyAction = null;
        _error = 'تعذّر إنشاء ملف PDF. لم يُرسل شيء إلى أي مكان.'.tr(language);
      });
      return;
    }
    if (!mounted) return;
    try {
      final outcome = await (widget.sharer ?? shareProgressPdfWithSystemSheet)(
        fileName: built.$1,
        bytes: built.$2,
        subject: 'تقرير تقدم الحفظ والمراجعة — إصغاء'.tr(language),
        sharePositionOrigin: _shareOrigin(),
      );
      if (!mounted) return;
      switch (outcome) {
        case ProgressShareOutcome.shared:
          // اختيار وجهة لا يعني اكتمال الإرسال داخل تطبيقها،
          // خصوصًا على أندرويد؛ الرسالة تقول ذلك صراحة.
          Navigator.pop(
            context,
            'اخترت وجهة مشاركة لتقرير PDF. تأكد من إتمام الإرسال في التطبيق الذي اخترته.'
                .tr(language),
          );
        case ProgressShareOutcome.unavailable:
          Navigator.pop(
            context,
            'فُتحت ورقة المشاركة، لكن النظام لم يؤكد ما اخترته. إن اخترت وجهة فتأكد من إتمام الإرسال في تطبيقها.'
                .tr(language),
          );
        case ProgressShareOutcome.dismissed:
          // يبقى الحوار مفتوحًا: لم يُرسل شيء، ويستطيع المستخدم
          // المحاولة مجددًا أو الحفظ بدلًا من ذلك.
          setState(() {
            _busyAction = null;
            _status = 'أُلغيت المشاركة، ولم يُرسل التقرير إلى أي مكان. يمكنك المحاولة مجددًا أو حفظ PDF بدلًا من ذلك.'
                .tr(language);
          });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busyAction = null;
        _error = 'تعذّرت مشاركة ملف PDF من التطبيق. يمكنك حفظه بدلًا من ذلك وإرساله بنفسك.'
            .tr(language);
      });
    }
  }

  Widget _actionButton({
    required _ExportAction action,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    required bool filled,
    Key? key,
  }) {
    final busyHere = _busyAction == action;
    final child = busyHere
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(icon);
    return SizedBox(
      width: double.infinity,
      child: filled
          ? FilledButton.icon(
              key: key,
              onPressed: onPressed,
              icon: child,
              label: Text(label),
            )
          : OutlinedButton.icon(
              key: key,
              onPressed: onPressed,
              icon: child,
              label: Text(label),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final language = context.language;
    final childrenCount = _family?.children.length;
    final actionsEnabled = !_busy && childrenCount != null;
    return Directionality(
      textDirection: language.textDirection,
      // لا إغلاق باللمس خارج الحوار أو زر الرجوع أثناء توليد
      // التقرير أو فتح ورقة المشاركة/منتقي الحفظ، حتى لا يختفي
      // الحوار وتبقى الورقة معلقة بلا سياق.
      child: PopScope(
        canPop: !_busy,
        child: AlertDialog(
          title: Text('تصدير تقرير تقدم PDF'.tr(language)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'سيُنشأ ملف PDF عربي على جهازك فقط من بياناتك المحلية (المحفوظ والورد والمراجعة في {0})، ولن يُرفع إلى أي خادم. بعد قراءة تنبيه الخصوصية اختر بنفسك: حفظه عبر نظام التشغيل، أو فتح ورقة مشاركة النظام لإرساله للعائلة أو المعلم. لا يُرسل شيء قبل أن تختار وجهة في ورقة المشاركة.'
                      .trf(language, [widget.period.labelFor(language)]),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.privacy_tip_outlined,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'تنبيه خصوصية: ملف PDF غير مشفَّر، ومن يصله يستطيع قراءة كل ما فيه. راجع محتواه وتأكد من المستلم قبل إرساله، خصوصًا إن تضمن بيانات طفل.'
                            .tr(language),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (childrenCount == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: LinearProgressIndicator(),
                  )
                else if (childrenCount == 0)
                  Text(
                    'لا أبناء مسجلين في قسم العائلة، فلن يتضمن التقرير أسماء أو بيانات عائلة.'
                        .tr(language),
                  )
                else
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _includeFamily,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _includeFamily = value),
                    title: Text(
                      'تضمين أسماء الأبناء وتقدمهم من قسم العائلة'.tr(language),
                    ),
                    subtitle: Text(
                      'مغلق افتراضيًا. عند فتحه يظهر اسم كل ابن ومحفوظه وورده ونقاطه كما أُدخلت، بلا عمره.'
                          .tr(language),
                    ),
                  ),
                if (_status != null) ...[
                  const SizedBox(height: 8),
                  Text(_status!),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          // زرا الإجراء مثبتان أسفل الحوار (لا داخل المحتوى
          // القابل للتمرير) حتى يبقيا في متناول اليد مع الخط
          // الكبير أو الشاشات القصيرة، بعد تنبيه الخصوصية وخيار
          // العائلة في المحتوى أعلاهما. كلاهما صريح: لا شيء يحدث
          // قبل ضغط المستخدم أحدهما بنفسه.
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          actions: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _actionButton(
                  action: _ExportAction.share,
                  icon: Icons.share_outlined,
                  label: 'إنشاء ومشاركة PDF'.tr(language),
                  onPressed: actionsEnabled ? _share : null,
                  filled: true,
                  key: _shareButtonKey,
                ),
                const SizedBox(height: 8),
                _actionButton(
                  action: _ExportAction.save,
                  icon: Icons.picture_as_pdf_outlined,
                  label: 'إنشاء وحفظ PDF'.tr(language),
                  onPressed: actionsEnabled ? _export : null,
                  filled: false,
                ),
                TextButton(
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  child: Text('إلغاء'.tr(language)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
