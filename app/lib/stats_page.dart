/// صفحة «الإحصاءات والتقارير» في «إصغاء» — تجميع محلي فقط.
///
/// - الإجماليات من LocalState (آيات محفوظة/إشارات) وخطة الورد
///   (أيام منجزة)، والسلسلة الزمنية من أحداث خطة الحفظ المؤرخة
///   وسجل النشاط المحلي (انظر stats.dart لرأس الملف وحدود البيانات).
/// - رسم أعمدة مرسوم بـCustomPaint بلا أي حزمة رسوم.
/// - مقارنة الفترة الحالية بالسابقة المماثلة (٧/٧ أو ٣٠/٣٠ يومًا).
///
/// الربط من درج «المجمع»: `const StatsPage()`، أو مرّر [palette]
/// مبنية من Palette التطبيق كما في صفحات «العائلة» و«الزكاة».
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'error_stats_page.dart';
import 'progress_report_export.dart';
import 'stats.dart';
import 'i18n.dart';
import 'design_system.dart';

/// ألوان بسيطة تُبنى من Palette التطبيق عند الربط، وإلا من ثيم
/// Material الحالي (نفس أسلوب صفحتَي «العائلة» و«الزكاة»).
class StatsPalette {
  const StatsPalette({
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
}

class StatsPage extends StatefulWidget {
  const StatsPage({super.key, this.palette, this.loader, this.today});

  final StatsPalette? palette;

  /// Injectable for tests; defaults to [loadLocalStatsData].
  final Future<StatsData> Function()? loader;

  /// Injectable "today" for tests; defaults to the device date.
  final DateTime? today;

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  StatsData? _data;
  bool _loadFailed = false;
  StatsPeriod _period = StatsPeriod.week;

  DateTime get _today => statsDateOnly(widget.today ?? DateTime.now());

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loadFailed) setState(() => _loadFailed = false);
    try {
      final data = await (widget.loader ?? loadLocalStatsData)();
      if (mounted) setState(() => _data = data);
    } catch (_) {
      // فشل التحميل لا يترك مؤشرًا يدور للأبد: رسالة وزر إعادة
      // محاولة كما في صفحة إحصاءات الملحوظات.
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  StatsPalette _palette(BuildContext context) {
    if (widget.palette != null) return widget.palette!;
    final scheme = Theme.of(context).colorScheme;
    return StatsPalette(
      background: scheme.surface,
      surface: scheme.surfaceContainerHighest,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }

  String _deltaLabel(double? delta) {
    if (delta == null) {
      return 'لا بيانات في الفترة السابقة للمقارنة'.tr(context.language);
    }
    final percent = (delta * 100).round();
    if (delta == 0) return 'مثل الفترة السابقة تمامًا'.tr(context.language);
    // تغير حقيقي أصغر من نصف بالمئة ليس «مثلها تمامًا».
    if (percent == 0) {
      return 'قريب جدًا من الفترة السابقة (تغير أقل من ١٪)'.tr(
        context.language,
      );
    }
    return percent > 0
        ? 'أعلى من الفترة السابقة بـ{0}٪'.trf(context.language, [percent])
        : 'أقل من الفترة السابقة بـ{0}٪'.trf(context.language, [-percent]);
  }

  @override
  Widget build(BuildContext context) {
    final palette = _palette(context);
    final data = _data;
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        backgroundColor: palette.background,
        appBar: AppBar(
          title: Text('الإحصاءات والتقارير'.tr(context.language)),
          backgroundColor: palette.background,
          foregroundColor: palette.text,
          actions: [
            if (data != null)
              IconButton(
                tooltip: 'تصدير تقرير PDF للعائلة أو المعلم'.tr(
                  context.language,
                ),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final message = await showProgressReportExportDialog(
                    context,
                    data: data,
                    period: _period,
                    today: _today,
                  );
                  if (message != null) {
                    messenger.showSnackBar(SnackBar(content: Text(message)));
                  }
                },
              ),
          ],
        ),
        body: _loadFailed
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('تعذّر تحميل البيانات المحلية.'.tr(context.language)),
                    const SizedBox(height: DsSpacing.md),
                    FilledButton.tonal(
                      key: const ValueKey('statsRetryLoad'),
                      onPressed: _load,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      child: Text('حاول مجددًا'.tr(context.language)),
                    ),
                  ],
                ),
              )
            : data == null
            ? const Center(child: CircularProgressIndicator())
            : _body(palette, data),
      ),
    );
  }

  Widget _body(StatsPalette palette, StatsData data) {
    final report = buildStatsReport(
      data.events,
      period: _period,
      today: _today,
    );
    final snapshot = data.snapshot;
    final streak = statsStreakDays(data.events, _today);

    Widget summaryCard(String title, String value, String detail) => Card(
      color: palette.surface,
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(color: palette.muted)),
            const SizedBox(height: DsSpacing.xs),
            Text(
              value,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: DsSpacing.xs),
            Text(detail),
          ],
        ),
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(DsSpacing.lg),
      children: [
        summaryCard(
          'المحفوظ إجمالًا'.tr(context.language),
          '{0} من {1} آية'.trf(context.language, [
            snapshot.memorizedAyahs,
            snapshot.totalAyahs,
          ]),
          '{0}٪ من المصحف — {1} إشارة مرجعية'.trf(context.language, [
            // وسيط نصي لا يمر بتحويل أرقام trf، فنحوّله صراحة؛
            // ونسبة موجبة دون ٠٫١٪ تظهر برقمين عشريين لا «٠٫٠».
            context.digits(
              (snapshot.memorizedFraction * 100).toStringAsFixed(
                snapshot.memorizedFraction > 0 &&
                        snapshot.memorizedFraction * 100 < 0.1
                    ? 2
                    : 1,
              ),
            ),
            snapshot.bookmarks,
          ]),
        ),
        if (snapshot.wirdTotalDays > 0) ...[
          const SizedBox(height: DsSpacing.sm),
          summaryCard(
            'خطة الورد (الختمة)'.tr(context.language),
            '{0} من {1} يومًا'.trf(context.language, [
              snapshot.wirdCompletedDays,
              snapshot.wirdTotalDays,
            ]),
            '{0}٪ من أيام الخطة منجزة'.trf(context.language, [
              (snapshot.wirdFraction * 100).round(),
            ]),
          ),
        ],
        const SizedBox(height: DsSpacing.lg),
        SegmentedButton<StatsPeriod>(
          segments: [
            ButtonSegment(
              value: StatsPeriod.week,
              label: Text('أسبوعي'.tr(context.language)),
            ),
            ButtonSegment(
              value: StatsPeriod.month,
              label: Text('شهري'.tr(context.language)),
            ),
          ],
          selected: {_period},
          onSelectionChanged: (selection) =>
              setState(() => _period = selection.first),
        ),
        const SizedBox(height: DsSpacing.lg),
        Text(
          'تقرير {0}'.trf(context.language, [
            _period.labelFor(context.language),
          ]),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: DsSpacing.sm),
        if (!data.hasDatedHistory)
          Text(
            'لا نشاط مؤرخًا بعد: ابدأ خطة حفظ أو سجّل جلسات، وستظهر هنا تقارير أسبوعية وشهرية من بياناتك المحلية.'
                .tr(context.language),
          )
        else ...[
          Card(
            color: palette.surface,
            child: Padding(
              padding: const EdgeInsets.all(DsSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StatsBarChart(
                    buckets: report.buckets,
                    primaryColor: palette.primary,
                    accentColor: palette.accent,
                    textColor: palette.muted,
                  ),
                  const SizedBox(height: DsSpacing.sm),
                  Wrap(
                    spacing: DsSpacing.lg,
                    children: [
                      _LegendDot(
                        color: palette.primary,
                        label: 'حفظ جديد + مراجعة (آيات)'.tr(context.language),
                      ),
                      _LegendDot(
                        color: palette.accent,
                        label: 'ورد (آيات)'.tr(context.language),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: DsSpacing.sm),
          summaryCard(
            'آيات الفترة (حفظ + ورد + مراجعة)'.tr(context.language),
            '{0} آية'.trf(context.language, [report.totals.totalAyahs]),
            _deltaLabel(report.totalAyahsDelta),
          ),
          const SizedBox(height: DsSpacing.sm),
          summaryCard(
            'حفظ جديد في الفترة'.tr(context.language),
            '{0} آية'.trf(context.language, [report.totals.memorizedAyahs]),
            _deltaLabel(report.memorizedDelta),
          ),
          const SizedBox(height: DsSpacing.sm),
          summaryCard(
            'أيام النشاط'.tr(context.language),
            '{0} من {1} يومًا'.trf(context.language, [
              report.totals.activeDays,
              _period.days,
            ]),
            '${_deltaLabel(report.activeDaysDelta)}'
            '${streak > 0 ? ' — ${'سلسلة حالية: {0} يومًا متتاليًا'.trf(context.language, [streak])}' : ''}',
          ),
          const SizedBox(height: DsSpacing.sm),
          summaryCard(
            'جلسات ومراجعات الفترة'.tr(context.language),
            '{0} جلسة — {1} مراجعة'.trf(context.language, [
              report.totals.sessions,
              report.totals.reviews,
            ]),
            _deltaLabel(report.sessionsDelta),
          ),
          const SizedBox(height: DsSpacing.sm),
          summaryCard(
            'اختبارات الفترة'.tr(context.language),
            '{0} اختبارًا — {1} من {2} سؤالًا صحيحًا'.trf(context.language, [
              report.totals.quizzes,
              report.totals.quizCorrect,
              report.totals.quizQuestions,
            ]),
            _deltaLabel(report.quizzesDelta),
          ),
          const SizedBox(height: DsSpacing.sm),
          summaryCard(
            'أذكار الفترة'.tr(context.language),
            '{0} تكرارًا — {1} فئة مكتملة'.trf(context.language, [
              report.totals.adhkarRepetitions,
              report.totals.adhkarCategories,
            ]),
            _deltaLabel(report.adhkarDelta),
          ),
          const SizedBox(height: DsSpacing.sm),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              'تفصيل الفترات الجزئية'.tr(context.language),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            children: [
              for (final bucket in report.buckets)
                ListTile(
                  dense: true,
                  title: Text(
                    bucket.start == bucket.end
                        ? _dateLabel(bucket.start)
                        : '${_dateLabel(bucket.start)} – ${_dateLabel(bucket.end)}',
                  ),
                  subtitle: Text(
                    'حفظ {0} — ورد {1} — مراجعة {2} آية ({3} مرة) — {4} جلسة — {5} اختبارًا — {6} تكرار ذكر'
                        .trf(context.language, [
                          bucket.totals.memorizedAyahs,
                          bucket.totals.wirdAyahs,
                          bucket.totals.reviewAyahs,
                          bucket.totals.reviews,
                          bucket.totals.sessions,
                          bucket.totals.quizzes,
                          bucket.totals.adhkarRepetitions,
                        ]),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: DsSpacing.lg),
        Card(
          color: palette.surface,
          child: ListTile(
            key: const ValueKey('statsOpenErrorStats'),
            leading: Icon(Icons.insights_outlined, color: palette.primary),
            title: Text('إحصاءات ملحوظات التسميع'.tr(context.language)),
            subtitle: Text(
              'إحصاءات ملحوظات تسميعك ودرس كل نوع'.tr(context.language),
            ),
            trailing: const Icon(Icons.arrow_forward_ios, size: 16),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ErrorStatsPage()),
            ),
          ),
        ),
        const SizedBox(height: DsSpacing.lg),
        Text(
          'حدود البيانات: الآيات المحفوظة إجمالًا بلا تواريخ في الحفظ المحلي، فالسلسلة الزمنية تأتي من خطة الحفظ وسجل النشاط وسجل نتائج الاختبارات. المحفوظ السابق لإنشاء خطة الحفظ يظهر كله في يوم إنشائها، وجلسات التسميع والأذكار تُحسب من أول تسجيل لها على هذا الجهاز. كل شيء يُحسب على جهازك فقط.'
              .tr(context.language),
          style: TextStyle(color: palette.muted),
        ),
      ],
    );
  }

  String _dateLabel(DateTime date) =>
      '${context.digits(date.day)}/${context.digits(date.month)}';
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 6),
      Text(label),
    ],
  );
}

/// رسم أعمدة بسيط مرسوم يدويًا (CustomPaint) بلا حزم: عمودان لكل
/// فترة جزئية — (حفظ جديد + مراجعة) و(ورد) — مع قيمة فوق كل عمود
/// وتاريخ أسفله. الاتجاه زمني من اليمين (الأقدم) إلى اليسار في RTL.
class StatsBarChart extends StatelessWidget {
  const StatsBarChart({
    super.key,
    required this.buckets,
    required this.primaryColor,
    required this.accentColor,
    required this.textColor,
    this.height = 180,
  });

  final List<StatsBucket> buckets;
  final Color primaryColor;
  final Color accentColor;
  final Color textColor;
  final double height;

  @override
  Widget build(BuildContext context) {
    // عمود الشهر خمسة أيام: قارئ الشاشة يسمع المدى كاملًا لا
    // يوم البداية وحده.
    final summary = buckets
        .map(
          (b) => b.start == b.end
              ? '{0}/{1}: {2} حفظ ومراجعة، {3} ورد'.trf(context.language, [
                  b.start.day,
                  b.start.month,
                  b.totals.memorizedAyahs + b.totals.reviewAyahs,
                  b.totals.wirdAyahs,
                ])
              : '{0}/{1} إلى {2}/{3}: {4} حفظ ومراجعة، {5} ورد'.trf(
                  context.language,
                  [
                    b.start.day,
                    b.start.month,
                    b.end.day,
                    b.end.month,
                    b.totals.memorizedAyahs + b.totals.reviewAyahs,
                    b.totals.wirdAyahs,
                  ],
                ),
        )
        .join('؛ ');
    return Semantics(
      label: 'رسم أعمدة النشاط. {0}'.trf(context.language, [summary]),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _StatsBarChartPainter(
            buckets: buckets,
            primaryColor: primaryColor,
            accentColor: accentColor,
            textColor: textColor,
            textDirection: Directionality.of(context),
            digits: context.language.digits,
          ),
        ),
      ),
    );
  }
}

class _StatsBarChartPainter extends CustomPainter {
  _StatsBarChartPainter({
    required this.buckets,
    required this.primaryColor,
    required this.accentColor,
    required this.textColor,
    required this.textDirection,
    required this.digits,
  });

  final List<StatsBucket> buckets;
  final Color primaryColor;
  final Color accentColor;
  final Color textColor;
  final TextDirection textDirection;

  /// أرقام لغة الواجهة (عربية مشرقية في العربية) لقيم الأعمدة
  /// وتواريخها، بدل أرقام غربية تتسرب إلى الرسم وحده.
  final String Function(Object) digits;

  static const _labelHeight = 22.0;
  static const _valueHeight = 18.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (buckets.isEmpty) return;
    final chartHeight = size.height - _labelHeight - _valueHeight;
    final baseline = _valueHeight + chartHeight;

    var maxValue = 0;
    for (final bucket in buckets) {
      maxValue = math.max(
        maxValue,
        math.max(
          bucket.totals.memorizedAyahs + bucket.totals.reviewAyahs,
          bucket.totals.wirdAyahs,
        ),
      );
    }

    // خط الأساس.
    final axisPaint = Paint()
      ..color = textColor.withValues(alpha: 0.4)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, baseline),
      Offset(size.width, baseline),
      axisPaint,
    );

    final slotWidth = size.width / buckets.length;
    final barWidth = math.min(18.0, slotWidth / 3);
    final rtl = textDirection == TextDirection.rtl;

    for (var i = 0; i < buckets.length; i++) {
      final bucket = buckets[i];
      // الأقدم عند جهة البداية: يمين في RTL، يسار في LTR.
      final slotIndex = rtl ? buckets.length - 1 - i : i;
      final slotStart = slotIndex * slotWidth;
      final center = slotStart + slotWidth / 2;

      void drawBar(double value, Color color, double centerX) {
        final barHeight = maxValue == 0
            ? 0.0
            : chartHeight * (value / maxValue);
        final rect = RRect.fromRectAndCorners(
          Rect.fromLTWH(
            centerX - barWidth / 2,
            baseline - barHeight,
            barWidth,
            barHeight,
          ),
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        );
        canvas.drawRRect(rect, Paint()..color = color);
        if (value > 0) {
          _drawText(
            canvas,
            digits(value.round()),
            Offset(centerX, baseline - barHeight - _valueHeight),
            slotWidth,
          );
        }
      }

      final hifzValue =
          (bucket.totals.memorizedAyahs + bucket.totals.reviewAyahs).toDouble();
      drawBar(hifzValue, primaryColor, center - barWidth / 2 - 2);
      drawBar(
        bucket.totals.wirdAyahs.toDouble(),
        accentColor,
        center + barWidth / 2 + 2,
      );

      _drawText(
        canvas,
        '${digits(bucket.start.day)}/${digits(bucket.start.month)}',
        Offset(center, baseline + 4),
        slotWidth,
      );
    }
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset topCenter,
    double maxWidth,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: textColor, fontSize: 11),
      ),
      textDirection: textDirection,
      maxLines: 1,
    )..layout(maxWidth: maxWidth);
    painter.paint(
      canvas,
      Offset(topCenter.dx - painter.width / 2, topCenter.dy),
    );
  }

  @override
  bool shouldRepaint(_StatsBarChartPainter oldDelegate) =>
      oldDelegate.buckets != buckets ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.textColor != textColor ||
      oldDelegate.textDirection != textDirection ||
      oldDelegate.digits != digits;
}
