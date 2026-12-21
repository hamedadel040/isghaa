// SPDX-License-Identifier: AGPL-3.0-or-later
// واجهة إحصاءات ملحوظات التسميع الشخصية (المنطق والتخزين في
// error_stats.dart): توزيع حسب النوع والسورة والزمن، الأكثر
// تكرارًا، اتجاه آخر ٣٠ يومًا، وزر درس التجويد لكل نوع معروف.
//
// رحيمة بلا لوم وبلا مقارنة بأحد، وعربي/إنجليزي بنمط .tr القائم.
// لا بيانات وهمية هنا أبدًا: الفراغ يُعرض فراغًا مع شرح كيف تصل
// الملحوظات (تحليل حقيقي لحفص أو علامة يدوية)، والبيانات
// الوهمية الموسومة في الاختبارات فقط.
import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'error_report.dart' show kAiNotSheikhDisclaimerAr;
import 'error_stats.dart';
import 'i18n.dart';
import 'quran_data.dart';
import 'tajweed.dart';
import 'tajweed_page.dart';
import 'design_system.dart';

/// صفحة «إحصاءات ملحوظات التسميع» المحلية.
///
/// [store]/[quran]/[tajweed]/[now] قابلة للحقن للاختبارات؛
/// [onOpenLesson] يستبدل التنقل الافتراضي إلى درس التجويد.
class ErrorStatsPage extends StatefulWidget {
  const ErrorStatsPage({
    super.key,
    this.store,
    this.quran,
    this.tajweed,
    this.now,
    this.onOpenLesson,
  });

  final ErrorStatsStore? store;
  final QuranData? quran;
  final TajweedData? tajweed;
  final DateTime Function()? now;
  final void Function(String lessonId)? onOpenLesson;

  @override
  State<ErrorStatsPage> createState() => _ErrorStatsPageState();
}

class _ErrorStatsPageState extends State<ErrorStatsPage> {
  late final ErrorStatsStore _store =
      widget.store ?? SharedPrefsErrorStatsStore();

  ErrorStatsLog? _log;
  QuranData? _quran;
  TajweedData? _tajweed;
  bool _loadFailed = false;

  /// فترة التوزيع: ٣٠/٩٠ يومًا أو null لكل الوقت.
  int? _periodDays = 30;

  /// متحكم حقل آية العلامة اليدوية: يعيش مع الصفحة لا مع
  /// الحوار، حتى لا يُحرَّر أثناء أنيميشن إغلاق الحوار وهو
  /// ما يزال مبنيًا.
  TextEditingController? _manualAyahController;

  @override
  void dispose() {
    _manualAyahController?.dispose();
    super.dispose();
  }

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loadFailed) setState(() => _loadFailed = false);
    try {
      final log = await _store.load();
      // أسماء السور وعناوين الدروس تحسين عرض: فشل تحميلهما لا
      // يخفي الإحصاءات، نرجع لأرقام السور وأسماء الأحكام.
      QuranData? quran = widget.quran;
      TajweedData? tajweed = widget.tajweed;
      if (quran == null) {
        try {
          quran = await QuranData.load();
        } catch (_) {}
      }
      if (tajweed == null) {
        try {
          tajweed = await TajweedData.load();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _log = log;
        _quran = quran;
        _tajweed = tajweed;
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _saveAndRefresh(String messageAr) async {
    final log = _log;
    if (log == null) return;
    try {
      await _store.save(log);
    } catch (_) {
      // فشل الحفظ: التعديل في الذاكرة لم يصل القرص، فنرجع
      // للحالة المحفوظة فعلًا بدل عرض تغيير سيختفي عند إعادة
      // الفتح، ونقول ذلك صراحة.
      try {
        _log = await _store.load();
      } catch (_) {}
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(context.language),
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(messageAr.tr(context.language))));
  }

  void _openLesson(String lessonId) {
    if (widget.onOpenLesson != null) {
      widget.onOpenLesson!(lessonId);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TajweedPage(initialLessonId: lessonId),
      ),
    );
  }

  String _surahName(int surah) {
    final quran = _quran;
    if (quran != null && surah >= 1 && surah <= quran.surahs.length) {
      return context.language.surahName(
        surah,
        quran.surah(surah).name,
        quran.surah(surah).englishName,
      );
    }
    return 'السورة {0}'.trf(context.language, [context.digits(surah)]);
  }

  String _typeLabel(ErrorTypeStat stat) =>
      stat.type?.labelFor(context.language) ??
      'ملحوظة في التلاوة'.tr(context.language);

  String _recordTypeLabel(ErrorNoteRecord record) =>
      record.type?.labelFor(context.language) ??
      'ملحوظة في التلاوة'.tr(context.language);

  String _lessonButtonLabel(ErrorTypeStat stat) {
    final lessonId = stat.lessonId;
    final title = lessonId == null
        ? null
        : _tajweed?.lessonById(lessonId)?.title;
    return 'درس: {0}'.trf(context.language, [title ?? _typeLabel(stat)]);
  }

  String _dateLabel(DateTime date) =>
      '${context.digits(date.day)}/${context.digits(date.month)}/'
      '${context.digits(date.year)}';

  // معدل موجب صغير لا يُعرض «٠٫٠» بجانب ملحوظات موجودة فعلًا.
  String _rateLabel(double rate) => context.digits(
    rate.toStringAsFixed(rate >= 10 ? 0 : (rate > 0 && rate < 0.1 ? 2 : 1)),
  );

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(
          title: Text('إحصاءات ملحوظات التسميع'.tr(context.language)),
        ),
        body: _loadFailed
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('تعذّر تحميل البيانات المحلية.'.tr(context.language)),
                    const SizedBox(height: DsSpacing.md),
                    FilledButton.tonal(
                      key: const ValueKey('errorStatsRetryLoad'),
                      onPressed: _load,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      child: Text('حاول مجددًا'.tr(context.language)),
                    ),
                  ],
                ),
              )
            : _log == null
            ? const Center(child: CircularProgressIndicator())
            : _body(_log!),
      ),
    );
  }

  Widget _body(ErrorStatsLog log) {
    final theme = Theme.of(context);
    final summary = buildErrorStatsSummary(
      log,
      now: _now,
      periodDays: _periodDays,
    );
    return ListView(
      padding: const EdgeInsets.all(DsSpacing.lg),
      children: [
        Text(
          'ملحوظاتك على جهازك فقط، لتتابع تقدمك بهدوء وتراجع درس كل نوع. لا مقارنة بأحد، وكل ملحوظة خطوة نحو إتقان أجمل.'
              .tr(context.language),
          style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
        ),
        const SizedBox(height: DsSpacing.lg),
        if (log.isEmpty)
          _emptyCard(theme)
        else ...[
          Wrap(
            spacing: DsSpacing.sm,
            runSpacing: DsSpacing.sm,
            children: [
              for (final (days, labelAr) in [
                (30, 'آخر ٣٠ يومًا'),
                (90, 'آخر ٩٠ يومًا'),
                (null, 'كل الوقت'),
              ])
                ChoiceChip(
                  label: Text(labelAr.tr(context.language)),
                  selected: _periodDays == days,
                  onSelected: (_) => setState(() => _periodDays = days),
                ),
            ],
          ),
          const SizedBox(height: DsSpacing.md),
          Wrap(
            spacing: DsSpacing.sm,
            runSpacing: DsSpacing.sm,
            children: [
              Chip(
                avatar: const Icon(Icons.flag_outlined, size: 16),
                label: Text(
                  '{0} ملحوظة'.trf(context.language, [
                    context.digits(summary.totalNotes),
                  ]),
                ),
              ),
              Chip(
                avatar: const Icon(Icons.fact_check_outlined, size: 16),
                label: Text(
                  '{0} جلسة تحليل'.trf(context.language, [
                    context.digits(summary.sessions),
                  ]),
                ),
              ),
              Chip(
                avatar: const Icon(Icons.edit_outlined, size: 16),
                label: Text(
                  '{0} علامة يدوية'.trf(context.language, [
                    context.digits(summary.manualNotes),
                  ]),
                ),
              ),
              if (summary.uncertainNotes > 0)
                Chip(
                  avatar: const Icon(Icons.help_outline, size: 16),
                  label: Text(
                    '{0} غير مؤكدة الإسناد'.trf(context.language, [
                      context.digits(summary.uncertainNotes),
                    ]),
                  ),
                ),
            ],
          ),
          const SizedBox(height: DsSpacing.lg),
          _trendCard(theme, summary.trend),
          if (summary.totalNotes == 0) ...[
            const SizedBox(height: DsSpacing.lg),
            Text(
              'لا ملحوظات في هذه الفترة بعد.'.tr(context.language),
              style: theme.textTheme.bodyLarge,
            ),
          ] else ...[
            const SizedBox(height: DsSpacing.xl),
            _sectionTitle(theme, 'الأكثر تكرارًا'),
            const SizedBox(height: DsSpacing.sm),
            for (final stat in summary.mostFrequent) ...[
              _typeCard(theme, stat, summary.byType.first.total),
              const SizedBox(height: DsSpacing.sm),
            ],
            const SizedBox(height: DsSpacing.md),
            _sectionTitle(theme, 'التوزيع حسب النوع'),
            const SizedBox(height: DsSpacing.sm),
            for (final stat in summary.byType) _typeRow(theme, stat),
            const SizedBox(height: DsSpacing.xl),
            _sectionTitle(theme, 'التوزيع حسب السورة'),
            const SizedBox(height: DsSpacing.sm),
            for (final stat in summary.bySurah) _surahRow(theme, stat),
          ],
          const SizedBox(height: DsSpacing.xl),
          _sectionTitle(theme, 'آخر ٨ أسابيع'),
          const SizedBox(height: DsSpacing.sm),
          for (final week in summary.weeks) _weekRow(theme, week, summary),
          if (summary.recent.isNotEmpty) ...[
            const SizedBox(height: DsSpacing.xl),
            _sectionTitle(theme, 'أحدث الملحوظات'),
            const SizedBox(height: DsSpacing.sm),
            for (final record in summary.recent) _recordRow(theme, record),
          ],
        ],
        const SizedBox(height: DsSpacing.xl),
        FilledButton.tonalIcon(
          key: const ValueKey('errorStatsAddManual'),
          onPressed: _addManual,
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          icon: const Icon(Icons.edit_outlined),
          label: Text('إضافة علامة يدوية'.tr(context.language)),
        ),
        if (!log.isEmpty) ...[
          const SizedBox(height: DsSpacing.md),
          OutlinedButton.icon(
            key: const ValueKey('errorStatsClearAll'),
            onPressed: _confirmClear,
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
            icon: const Icon(Icons.delete_outline),
            label: Text('حذف كل الملحوظات'.tr(context.language)),
          ),
        ],
        const SizedBox(height: DsSpacing.xl),
        Text(
          'حدود هذه الإحصاءات: ملحوظات التحليل مساعدة قد تصيب وقد تخطئ وليست حكمًا نهائيًا ولا قياسًا لدقة النموذج، والعرض على شيخ متقن هو الأصل. تُحفظ على جهازك فقط وتدخل نسختك الاحتياطية المشفرة ويشملها «حذف كل البيانات» في الإعدادات، ولا تُرسل لأي خادم. النوع غير المعروف بعد يظهر بتسمية عامة بلا درس، ويُحتفظ بأحدث {0} ملحوظة و{1} جلسة فقط.'
              .trf(context.language, [
                context.digits(ErrorStatsLog.maxRecords),
                context.digits(ErrorStatsLog.maxSessions),
              ]),
          style: theme.textTheme.bodySmall?.copyWith(
            height: 1.6,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: DsSpacing.sm),
        Text(
          kAiNotSheikhDisclaimerAr.tr(context.language),
          style: theme.textTheme.bodySmall?.copyWith(
            height: 1.6,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _sectionTitle(ThemeData theme, String titleAr) => Semantics(
    header: true,
    child: Text(
      titleAr.tr(context.language),
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
    ),
  );

  Widget _emptyCard(ThemeData theme) => Card(
    child: Padding(
      padding: const EdgeInsets.all(DsSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.insights_outlined,
                color: theme.colorScheme.primary,
                size: 28,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'لا ملحوظات مسجلة بعد'.tr(context.language),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: DsSpacing.sm),
          Text(
            'ستظهر هنا ملحوظات تقارير تحليل حقيقية لرواية حفص بعد تسميعك، ويمكنك أيضًا إضافة علامة يدوية بنفسك. النتائج التجريبية لا تدخل هذه الإحصاءات.'
                .tr(context.language),
            style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
          ),
        ],
      ),
    ),
  );

  Widget _trendCard(ThemeData theme, ErrorTrend trend) {
    final (icon, textAr) = switch (trend.direction) {
      ErrorTrendDirection.notEnoughData => (
        Icons.hourglass_empty,
        'لا بيانات كافية بعد لعرض اتجاه عادل: نحتاج {0} جلسات تحليل و{1} آية مسمّعة على الأقل في كلٍّ من آخر ٣٠ يومًا والـ٣٠ قبلها. واصل التسميع وسيظهر الاتجاه هنا.',
      ),
      ErrorTrendDirection.fewerNotes => (
        Icons.trending_down,
        'ملحوظات أقل لكل ١٠٠ آية مسمّعة من الفترة السابقة، بارك الله فيك. واصل المراجعة بهدوء.',
      ),
      ErrorTrendDirection.steady => (
        Icons.trending_flat,
        'معدل الملحوظات قريب من الفترة السابقة. الثبات مع المراجعة تقدم أيضًا.',
      ),
      ErrorTrendDirection.moreNotes => (
        Icons.trending_up,
        'ملحوظات أكثر لكل ١٠٠ آية مسمّعة من الفترة السابقة. قد يعني ذلك مقاطع أصعب أو تدربًا أكثر، فلا لوم؛ راجع درس النوع الأكثر تكرارًا بهدوء.',
      ),
    };
    final text = trend.direction == ErrorTrendDirection.notEnoughData
        ? textAr.trf(context.language, [
            context.digits(kErrorTrendMinSessions),
            context.digits(kErrorTrendMinAyahs),
          ])
        : textAr.tr(context.language);
    return Card(
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: theme.colorScheme.onPrimaryContainer),
                const SizedBox(width: DsSpacing.sm),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      'اتجاه آخر ٣٠ يومًا'.tr(context.language),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: DsSpacing.sm),
            Semantics(
              liveRegion: true,
              child: Text(
                text,
                style: theme.textTheme.bodyLarge?.copyWith(
                  height: 1.6,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
            if (trend.currentRate != null && trend.previousRate != null) ...[
              const SizedBox(height: DsSpacing.sm),
              Text(
                'آخر ٣٠ يومًا: {0} ملحوظة لكل ١٠٠ آية ({1} جلسة) · قبلها: {2} ({3} جلسة)'
                    .trf(context.language, [
                      _rateLabel(trend.currentRate!),
                      context.digits(trend.currentSessions),
                      _rateLabel(trend.previousRate!),
                      context.digits(trend.previousSessions),
                    ]),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// بطاقة نوع من الأكثر تكرارًا: عدد وشريط نسبي (النص يحمل
  /// العدد، فلا يعتمد المعنى على الشريط وحده) وزر الدرس.
  Widget _typeCard(ThemeData theme, ErrorTypeStat stat, int maxTotal) {
    final lessonId = stat.lessonId;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _typeLabel(stat),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Chip(
                  label: Text(
                    '{0} مرة'.trf(context.language, [
                      context.digits(stat.total),
                    ]),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: DsSpacing.sm),
            LinearProgressIndicator(
              value: maxTotal == 0 ? 0 : stat.total / maxTotal,
              minHeight: 8,
            ),
            const SizedBox(height: DsSpacing.sm),
            Text(
              _typeDetail(stat),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (lessonId != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonalIcon(
                  onPressed: () => _openLesson(lessonId),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  icon: const Icon(Icons.menu_book_outlined),
                  label: Text(_lessonButtonLabel(stat)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _typeDetail(ErrorTypeStat stat) {
    final base = 'تحليل {0} · يدوي {1}'.trf(context.language, [
      context.digits(stat.analysis),
      context.digits(stat.manual),
    ]);
    if (stat.uncertain == 0) return base;
    return '$base · ${'منها {0} غير مؤكدة'.trf(context.language, [context.digits(stat.uncertain)])}';
  }

  Widget _typeRow(ThemeData theme, ErrorTypeStat stat) {
    final lessonId = stat.lessonId;
    return ListTile(
      leading: const Icon(Icons.category_outlined),
      title: Text(_typeLabel(stat)),
      subtitle: Text(_typeDetail(stat)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '{0} مرة'.trf(context.language, [context.digits(stat.total)]),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          if (lessonId != null)
            // tooltip وحده لا يصل قارئ الشاشة تسميةً؛ تسمية
            // صريحة باسم النوع كما في بقية أزرار الأيقونات.
            AccessibleIconButton(
              label: '${_lessonButtonLabel(stat)} — ${_typeLabel(stat)}',
              tooltip: _lessonButtonLabel(stat),
              icon: Icons.menu_book_outlined,
              onPressed: () => _openLesson(lessonId),
            ),
        ],
      ),
    );
  }

  Widget _surahRow(ThemeData theme, ErrorSurahStat stat) {
    final rate = stat.notesPer100Ayahs;
    final detail =
        '${'{0} ملحوظة · {1} جلسة تحليل'.trf(context.language, [context.digits(stat.notes), context.digits(stat.sessions)])}'
        '${rate == null ? '' : ' · ${'{0} لكل ١٠٠ آية'.trf(context.language, [_rateLabel(rate)])}'}';
    return ListTile(
      leading: CircleAvatar(child: Text(context.digits(stat.surah))),
      title: Text(_surahName(stat.surah)),
      subtitle: Text(detail),
    );
  }

  Widget _weekRow(ThemeData theme, ErrorWeekStat week, ErrorStatsSummary s) {
    final maxNotes = s.weeks.fold(
      0,
      (m, w) => w.totalNotes > m ? w.totalNotes : m,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_dateLabel(week.start)} – ${_dateLabel(week.end)}',
                ),
              ),
              const SizedBox(width: DsSpacing.sm),
              Flexible(
                child: Text(
                  '{0} ملحوظة · {1} جلسة'.trf(context.language, [
                    context.digits(week.totalNotes),
                    context.digits(week.sessions),
                  ]),
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
          const SizedBox(height: DsSpacing.xs),
          LinearProgressIndicator(
            value: maxNotes == 0 ? 0 : week.totalNotes / maxNotes,
            minHeight: 6,
          ),
        ],
      ),
    );
  }

  Widget _recordRow(ThemeData theme, ErrorNoteRecord record) {
    final lessonId = record.lessonId;
    return ListTile(
      leading: Icon(
        record.source == ErrorNoteSource.manual
            ? Icons.edit_outlined
            : Icons.flag_outlined,
      ),
      title: Text(_recordTypeLabel(record)),
      subtitle: Text(
        '${_surahName(record.surah)} · ${'السورة {0}، الآية {1}'.trf(context.language, [context.digits(record.surah), context.digits(record.ayah)])}'
        ' · ${_dateLabel(record.at)}'
        ' · ${(record.source == ErrorNoteSource.manual ? 'يدوي' : 'تحليل').tr(context.language)}'
        '${record.uncertain ? ' · ${'غير مؤكدة الإسناد'.tr(context.language)}' : ''}',
      ),
      isThreeLine: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (lessonId != null)
            AccessibleIconButton(
              // تسمية بسياق الملحوظة: أزرار الدرس/الحذف تتكرر
              // لكل ملحوظة، وtooltip وحده لا يصل قارئ الشاشة.
              label:
                  '${'درس: {0}'.trf(context.language, [_recordTypeLabel(record)])} — '
                  '${_surahName(record.surah)} · '
                  '${'السورة {0}، الآية {1}'.trf(context.language, [context.digits(record.surah), context.digits(record.ayah)])}',
              tooltip: 'درس: {0}'.trf(context.language, [
                _recordTypeLabel(record),
              ]),
              icon: Icons.menu_book_outlined,
              onPressed: () => _openLesson(lessonId),
            ),
          AccessibleIconButton(
            label:
                '${'حذف هذه الملحوظة'.tr(context.language)} — '
                '${_recordTypeLabel(record)} · ${_surahName(record.surah)} · '
                '${'السورة {0}، الآية {1}'.trf(context.language, [context.digits(record.surah), context.digits(record.ayah)])}',
            tooltip: 'حذف هذه الملحوظة'.tr(context.language),
            icon: Icons.delete_outline,
            onPressed: () async {
              if (_log?.removeRecord(record.id) ?? false) {
                await _saveAndRefresh('حُذفت الملحوظة.');
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: context.language.textDirection,
        child: AlertDialog(
          title: Text('حذف كل ملحوظات الإحصاءات؟'.tr(context.language)),
          content: Text(
            'سيُحذف سجلّ الملحوظات وجلسات التحليل من هذا الجهاز نهائيًا، ولا يمكن التراجع. تقدمك ودروسك لا يتأثران.'
                .tr(context.language),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('إلغاء'.tr(context.language)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('حذف الكل'.tr(context.language)),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      _log?.clear();
      await _saveAndRefresh('حُذف سجلّ الملحوظات من هذا الجهاز.');
    }
  }

  Future<void> _addManual() async {
    final log = _log;
    if (log == null) return;
    var type = TajweedErrorType.nunIkhfa;
    var surah = 1;
    _manualAyahController?.dispose();
    final ayahController = _manualAyahController = TextEditingController(
      text: '1',
    );
    String? errorAr;
    final added = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => Directionality(
          textDirection: context.language.textDirection,
          child: AlertDialog(
            title: Text('إضافة علامة يدوية'.tr(context.language)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'نوع الملحوظة'.tr(context.language),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  DropdownButton<TajweedErrorType>(
                    key: const ValueKey('errorStatsManualType'),
                    isExpanded: true,
                    value: type,
                    items: [
                      for (final t in TajweedErrorType.values)
                        DropdownMenuItem(
                          value: t,
                          child: Text(t.labelFor(context.language)),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => type = value);
                      }
                    },
                  ),
                  const SizedBox(height: DsSpacing.md),
                  Text(
                    'السورة'.tr(context.language),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  DropdownButton<int>(
                    key: const ValueKey('errorStatsManualSurah'),
                    isExpanded: true,
                    value: surah,
                    items: [
                      for (var i = 1; i <= 114; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text(
                            '${context.digits(i)} · ${_surahName(i)}',
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => surah = value);
                      }
                    },
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    key: const ValueKey('errorStatsManualAyah'),
                    controller: ayahController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'رقم الآية'.tr(context.language),
                      errorText: errorAr?.tr(context.language),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text('إلغاء'.tr(context.language)),
              ),
              FilledButton(
                key: const ValueKey('errorStatsManualSave'),
                onPressed: () {
                  // أرقام عربية مشرقية/فارسية كما يكتبها المستخدم
                  // بلوحة مفاتيح عربية، وأرقام فقط: int.tryParse
                  // وحده يرفض «٥» ويقبل «+5» و«0x5» فيُحفظ موضع
                  // لم يكتبه.
                  final western = String.fromCharCodes(
                    ayahController.text.trim().runes.map(
                      (r) => (r >= 0x0660 && r <= 0x0669)
                          ? 0x30 + (r - 0x0660)
                          : (r >= 0x06F0 && r <= 0x06F9)
                          ? 0x30 + (r - 0x06F0)
                          : r,
                    ),
                  );
                  final ayah =
                      western.isNotEmpty &&
                          western.length <= 9 &&
                          western.codeUnits.every((u) => u >= 0x30 && u <= 0x39)
                      ? int.parse(western)
                      : null;
                  // بلا بيانات مصحف لا نعرف عدد آيات السورة،
                  // فلا نخترع سقف ٢٨٦ يسمح بآية غير موجودة
                  // في سورة قصيرة: نرفض الحفظ ونقول السبب.
                  final maxAyah =
                      _quran != null && surah <= _quran!.surahs.length
                      ? _quran!.surah(surah).ayahCount
                      : null;
                  if (maxAyah == null) {
                    setDialogState(
                      () => errorAr = 'تعذّر تحميل البيانات المحلية.',
                    );
                    return;
                  }
                  if (ayah == null || ayah < 1 || ayah > maxAyah) {
                    setDialogState(
                      () => errorAr = 'اختر سورة وآية صحيحتين داخل المصحف.',
                    );
                    return;
                  }
                  log.addManual(
                    type: type,
                    surah: surah,
                    ayah: ayah,
                    now: _now,
                  );
                  Navigator.of(dialogContext).pop(true);
                },
                child: Text('حفظ'.tr(context.language)),
              ),
            ],
          ),
        ),
      ),
    );
    if (added == true) {
      await _saveAndRefresh('حُفظت العلامة اليدوية على جهازك.');
    }
  }
}
