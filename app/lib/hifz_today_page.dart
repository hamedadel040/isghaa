import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'hifz_plan.dart';
import 'i18n.dart';
import 'local_store.dart';
import 'quran_data.dart';
import 'session_tip.dart';
import 'wird.dart';

// شاشة «اليوم» لخطة الحفظ: السبق والسبقي والمنزل (جسم فقط، بلا Scaffold؛
// يضعها المنسّق داخل هيكله كما في WirdPage).
//
// - [plan] الخطة المحفوظة إن وجدت؛ بدونها تظهر شاشة إنشاء الخطة.
// - [memorized] الآيات المعلّمة محفوظة محليًا، تُبذر منها الخطة عند
//   الإنشاء وتُستخدم في زر المزامنة.
// - [onPlanChanged] يُستدعى مع كل خطة جديدة (إنشاء/إنجاز/تقييم/مزامنة)
//   ليحفظها المنسّق محليًا، مثلًا عبر `plan.encode()`.
// - [onOpenRange] اختياري: فتح النطاق في المصحف أو التسميع عند ضغطه.
// - [today] لتثبيت تاريخ اليوم في الاختبارات.

class HifzTodayPage extends StatefulWidget {
  const HifzTodayPage({
    super.key,
    required this.data,
    this.plan,
    this.memorized = const {},
    this.onPlanChanged,
    this.onOpenRange,
    this.today,
  });

  final QuranData data;
  final HifzPlan? plan;
  final Set<AyahPosition> memorized;
  final ValueChanged<HifzPlan>? onPlanChanged;
  final ValueChanged<HifzRange>? onOpenRange;
  final DateTime? today;

  @override
  State<HifzTodayPage> createState() => _HifzTodayPageState();
}

/// نقطة بداية جاهزة في شاشة الإنشاء.
enum _StartPreset {
  fatiha('من الفاتحة', AyahPosition(surah: 1, ayah: 1), HifzDirection.forward),
  juzAmma(
    'من جزء عمّ',
    AyahPosition(surah: 78, ayah: 1),
    HifzDirection.forward,
  ),
  nasBackward(
    'من الناس رجوعًا',
    AyahPosition(surah: 114, ayah: 6),
    HifzDirection.backward,
  );

  const _StartPreset(this.label, this.start, this.direction);
  final String label;
  final AyahPosition start;
  final HifzDirection direction;
}

class _HifzTodayPageState extends State<HifzTodayPage> {
  HifzPlan? _plan;
  WirdMushafIndex? _index;

  /// هل توجد آيات معلّمة محفوظة لم تدخل الخطة بعد؟ تُحسب عند تغيّر
  /// الخطة أو المحفوظ، لا في كل بناء.
  bool _hasUnabsorbed = false;

  HifzAmountMode _mode = HifzAmountMode.ayahs;
  int _amount = 10;
  int _sabqiDays = 7;
  int _manzilCycleDays = 7;
  _StartPreset _preset = _StartPreset.fatiha;

  static const _presets = <HifzAmountMode, List<int>>{
    HifzAmountMode.ayahs: [5, 10, 15, 20, 30],
    HifzAmountMode.pages: [1, 2, 3, 5],
  };

  WirdMushafIndex get index => _index ??= WirdMushafIndex.fromData(widget.data);

  DateTime get _today => widget.today ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _plan = widget.plan;
    _refreshUnabsorbed();
  }

  void _refreshUnabsorbed() {
    final plan = _plan;
    _hasUnabsorbed =
        plan != null &&
        widget.memorized.isNotEmpty &&
        !identical(plan.absorbMemorized(widget.memorized, on: _today), plan);
  }

  @override
  void didUpdateWidget(HifzTodayPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.plan != oldWidget.plan) _plan = widget.plan;
    if (!identical(widget.data, oldWidget.data)) _index = null;
    if (widget.plan != oldWidget.plan ||
        !identical(widget.memorized, oldWidget.memorized) ||
        widget.today != oldWidget.today ||
        !identical(widget.data, oldWidget.data)) {
      // تغيّر اليوم (عبور منتصف الليل) يغيّر ما يعدّه الضمّ
      // جديدًا ولو بقيت الخطة والمحفوظ كما هما.
      _refreshUnabsorbed();
    }
  }

  void _apply(HifzPlan plan) {
    if (identical(plan, _plan)) return;
    setState(() {
      _plan = plan;
      _refreshUnabsorbed();
    });
    widget.onPlanChanged?.call(plan);
  }

  void _createPlan() {
    _apply(
      HifzPlan.create(
        index: index,
        settings: HifzSettings(
          mode: _mode,
          amountPerDay: _amount,
          sabqiDays: _sabqiDays,
          manzilCycleDays: _manzilCycleDays,
          start: _preset.start,
          direction: _preset.direction,
        ),
        startDate: _today,
        memorized: widget.memorized,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: _plan == null
          ? _buildSetup(context)
          : _buildToday(context, _plan!),
    );
  }

  // ----- إنشاء الخطة -----

  Widget _buildSetup(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.strings;
    final unitLabel = _mode == HifzAmountMode.ayahs
        ? s.hifzUnitAyahs
        : s.hifzUnitPages;
    // Embedded in the main screen's own scroll view: shrink-wrap and
    // never scroll independently, or the viewport gets unbounded height.
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        Text(s.hifzNewPlan, style: theme.textTheme.titleLarge),
        const SizedBox(height: 12),
        SessionTipCard(id: 'hifz-setup', text: s.hifzSetupIntro),
        if (widget.memorized.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            s.fmt(s.hifzAbsorbNoteTemplate, {
              'count': _digits(widget.memorized.length),
            }),
            style: theme.textTheme.bodyMedium,
          ),
        ],
        const SizedBox(height: 16),
        Text(s.hifzDailyAmount, style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        // شرائح تلفّ بدل SegmentedButton: مقطعاه بعرض أدنى ثابت
        // يفيضان عن البطاقة على عرض ضيق/خط كبير (مصفوفة الإجهاد).
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in HifzAmountMode.values)
              ChoiceChip(
                label: Text(
                  mode == HifzAmountMode.ayahs ? s.hifzByAyahs : s.hifzByPages,
                ),
                selected: _mode == mode,
                // ضغط الوضع المختار أصلًا ليس تبديلًا: كان يعيد
                // المقدار المضبوط (٣٠ آية مثلًا) لافتراضي الوضع
                // صامتًا فتُنشأ خطة بمقدار لم يختره المستخدم.
                onSelected: (_) {
                  if (_mode == mode) return;
                  setState(() {
                    _mode = mode;
                    _amount = _presets[_mode]![1];
                  });
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final preset in _presets[_mode]!)
              ChoiceChip(
                label: Text(_digits(preset)),
                selected: _amount == preset,
                onSelected: (_) => setState(() => _amount = preset),
              ),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // تسمية دلالية صريحة لا tooltip وحده، والقيمة منطقة
            // حية تُعلن عند تغيّرها، كما في مقدار الورد وخطوتي
            // السبقي/المنزل أدناه.
            AccessibleIconButton(
              icon: Icons.remove_circle_outline,
              label: s.hifzDecreaseAmount,
              onPressed: _amount > 1 ? () => setState(() => _amount--) : null,
            ),
            // النص يلفّ بين الزرين بدل دفع أحدهما خارج البطاقة
            // عند عرض ضيق/خط كبير.
            Flexible(
              child: LiveRegionText(
                '${_digits(_amount)} $unitLabel',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            AccessibleIconButton(
              icon: Icons.add_circle_outline,
              label: s.hifzIncreaseAmount,
              onPressed: _amount >= (_mode == HifzAmountMode.ayahs ? 6236 : 604)
                  ? null
                  : () => setState(() => _amount++),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(s.hifzStartPoint, style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final preset in _StartPreset.values)
              ChoiceChip(
                label: Text(switch (preset) {
                  _StartPreset.fatiha => s.hifzPresetFatiha,
                  _StartPreset.juzAmma => s.hifzPresetJuzAmma,
                  _StartPreset.nasBackward => s.hifzPresetNasBackward,
                }),
                selected: _preset == preset,
                onSelected: (_) => setState(() => _preset = preset),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(s.hifzWrapNote, style: theme.textTheme.bodySmall),
        const SizedBox(height: 16),
        FilledButton(onPressed: _createPlan, child: Text(s.hifzStartPlan)),
        const SizedBox(height: 8),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('خيارات متقدمة'.tr(context.language)),
          children: [
            _stepperRow(
              context,
              label: s.hifzSabqiDaysLabel,
              value: _sabqiDays,
              min: 0,
              max: 30,
              onChanged: (v) => setState(() => _sabqiDays = v),
            ),
            _stepperRow(
              context,
              label: s.hifzManzilCycleLabel,
              value: _manzilCycleDays,
              min: 1,
              max: 30,
              onChanged: (v) => setState(() => _manzilCycleDays = v),
            ),
          ],
        ),
      ],
    );
  }

  Widget _stepperRow(
    BuildContext context, {
    required String label,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
  }) {
    // تسمية كل زر تحمل اسم الحقل: «إنقاص» وحدها تتكرر لخطوتي
    // السبقي والمنزل فلا يميّز قارئ الشاشة أيهما يضبط، والقيمة
    // منطقة حية تُعلن عند تغيّرها كما في مقدار الورد.
    return Row(
      children: [
        Expanded(child: Text(label)),
        AccessibleIconButton(
          icon: Icons.remove_circle_outline,
          label: '$label — ${context.strings.commonDecrease}',
          onPressed: value > min ? () => onChanged(value - 1) : null,
        ),
        LiveRegionText(_digits(value)),
        AccessibleIconButton(
          icon: Icons.add_circle_outline,
          label: '$label — ${context.strings.commonIncrease}',
          onPressed: value < max ? () => onChanged(value + 1) : null,
        ),
      ],
    );
  }

  // ----- مهام اليوم -----

  Widget _buildToday(BuildContext context, HifzPlan plan) {
    final theme = Theme.of(context);
    final s = context.strings;
    final tasks = plan.tasksFor(_today);
    final percent = (plan.progressFraction * 100).round();

    // Embedded in the main screen's own scroll view: shrink-wrap and
    // never scroll independently, or the viewport gets unbounded height.
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.fmt(s.hifzMemorizedTemplate, {
                    'count': _digits(plan.memorizedAyahs),
                    'percent': _digits(percent),
                  }),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: plan.progressFraction),
                const SizedBox(height: 8),
                Text(
                  plan.isComplete
                      ? s.hifzCompleteNote
                      : s.fmt(s.hifzRemainingTemplate, {
                          'count': _digits(plan.remainingAyahs),
                          'days': _digits(plan.estimatedSabaqDays),
                          // بلا عرض سلسلة أيام: لا ضغط ولا لوم عند الانقطاع.
                          'streak': '',
                        }),
                ),
                if (tasks.all.isNotEmpty)
                  Text(
                    s.fmt(s.hifzTasksTodayTemplate, {
                      'done': _digits(tasks.doneCount),
                      'total': _digits(tasks.all.length),
                      'ayahs': _digits(tasks.totalAyahs),
                    }),
                  ),
              ],
            ),
          ),
        ),
        if (_hasUnabsorbed) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.sync),
            label: Text(s.hifzAbsorbButton),
            onPressed: () =>
                _apply(plan.absorbMemorized(widget.memorized, on: _today)),
          ),
        ],
        const SizedBox(height: 12),
        _adaptiveCard(context, plan),
        const SizedBox(height: 12),
        if (tasks.isRestDay)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.hifzRestDayTitle, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(s.hifzRestDayBody),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: () =>
                        _apply(plan.withRestDay(_today, rest: false)),
                    child: Text(s.hifzRestCancelButton),
                  ),
                ],
              ),
            ),
          )
        else ...[
          _section(
            context,
            plan: plan,
            title: s.hifzSabaqTitle,
            subtitle: s.hifzSabaqSubtitle,
            ranges: [?tasks.sabaq],
            emptyText: s.hifzSabaqEmpty,
          ),
          _section(
            context,
            plan: plan,
            title: s.hifzSabqiTitle,
            subtitle: s.fmt(s.hifzSabqiSubtitleTemplate, {
              'days': _digits(plan.effectiveSabqiDays),
            }),
            ranges: tasks.sabqi,
            emptyText: s.hifzSabqiEmpty,
          ),
          _section(
            context,
            plan: plan,
            title: s.hifzManzilTitle,
            subtitle: s.fmt(s.hifzManzilSubtitleTemplate, {
              'days': _digits(plan.effectiveManzilCycleDays),
            }),
            ranges: tasks.manzil,
            emptyText: s.hifzManzilEmpty,
            // تراكم مؤجل بسقف عرض يومي: شرح رحيم بلا جدار مهام
            // وبلا لوم، والباقي يظهر تدريجيًا بالأولوية.
            footerText: tasks.deferredOverdueCount > 0
                ? s.fmt(s.hifzDeferredTemplate, {
                    'count': _digits(tasks.deferredOverdueCount),
                  })
                : null,
          ),
        ],
      ],
    );
  }

  /// بطاقة التكييف الرحيم: شرح سبب أي تعديل بلغة رحيمة، الحمل الحالي
  /// نسبة لاختيار المستخدم، ومفتاح إيقاف يدوي يعيد الحمل كما اختاره.
  Widget _adaptiveCard(BuildContext context, HifzPlan plan) {
    final theme = Theme.of(context);
    final s = context.strings;
    final adaptive = plan.adaptive;
    final lastOn = adaptive.lastAdjustmentOn;
    // فرق أيام تقويمي لا مدة: عبر انتقال التوقيت الصيفي قد
    // يكون بين منتصفي الليل المحليين 14 يومًا و23 ساعة لعمر
    // تقويمي 15 يومًا، فيبقى شرح «الأيام الأخيرة» يومًا زائدًا.
    final adjustmentAgeDays = lastOn == null
        ? null
        : DateTime.utc(_today.year, _today.month, _today.day)
              .difference(DateTime.utc(lastOn.year, lastOn.month, lastOn.day))
              .inDays;
    // تعديل مؤرخ في المستقبل (ساعة رجعت/استعادة) ليس «حديثًا»:
    // فرق سالب كان يجتاز <= 14 فيُعرض شرحه كأنه حدث توًا.
    final recentAdjustment =
        adaptive.enabled &&
        adjustmentAgeDays != null &&
        adjustmentAgeDays >= 0 &&
        adjustmentAgeDays <= 14;
    // الشرح يميّز مصدر النتائج القائدة: يدوي، أو AI مؤكد، أو
    // الاثنان؛ نسخة قديمة بلا مصدر تأخذ الشرح اليدوي العام.
    final lightened =
        adaptive.lastAdjustmentKind == HifzAdjustmentKind.lightened;
    final explanation = !adaptive.enabled
        ? s.hifzAdaptiveOffNote
        : recentAdjustment
        ? switch (adaptive.lastAdjustmentSource) {
            HifzAdjustmentSource.ai =>
              lightened ? s.hifzAdaptiveLightenedAi : s.hifzAdaptiveIncreasedAi,
            HifzAdjustmentSource.mixed =>
              lightened
                  ? s.hifzAdaptiveLightenedMixed
                  : s.hifzAdaptiveIncreasedMixed,
            HifzAdjustmentSource.manual || null =>
              lightened ? s.hifzAdaptiveLightened : s.hifzAdaptiveIncreased,
          }
        : s.hifzAdaptiveIntro;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.hifzAdaptiveTitle,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                Semantics(
                  label: s.hifzAdaptiveTitle,
                  child: Switch(
                    value: adaptive.enabled,
                    onChanged: (v) => _apply(plan.withAdaptiveEnabled(v)),
                  ),
                ),
              ],
            ),
            Text(explanation, style: theme.textTheme.bodySmall),
            if (!plan.isRestDay(_today)) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.self_improvement_outlined),
                label: Text(s.hifzRestDayButton),
                onPressed: () => _apply(plan.withRestDay(_today, rest: true)),
              ),
            ],
            if (plan.effectiveAdaptiveLevel != 0) ...[
              const SizedBox(height: 4),
              Text(
                s.fmt(s.hifzAdaptiveLoadTemplate, {
                  'percent': _digits((plan.sabaqLoadFactor * 100).round()),
                }),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _section(
    BuildContext context, {
    required HifzPlan plan,
    required String title,
    required String subtitle,
    required List<HifzRange> ranges,
    required String emptyText,
    String? footerText,
  }) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            Text(subtitle, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            if (ranges.isEmpty)
              Text(emptyText)
            else
              for (final range in ranges) _rangeTile(context, plan, range),
            if (footerText != null) ...[
              const SizedBox(height: 8),
              Text(footerText, style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }

  Widget _rangeTile(BuildContext context, HifzPlan plan, HifzRange range) {
    final theme = Theme.of(context);
    final chunk = range.chunk;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                range.done ? Icons.check_circle : Icons.radio_button_unchecked,
                color: range.done ? theme.colorScheme.primary : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                // هدف لمس ≥48dp ودلالة زر، لا نص مضغوط بارتفاع سطر واحد.
                child: Semantics(
                  button: widget.onOpenRange != null,
                  // حالة الإنجاز في التسمية نفسها: الأيقونة وحدها
                  // لا تصل قارئ الشاشة.
                  label: range.done
                      ? '${_rangeLabel(range)} — ${context.strings.commonDone}'
                      : _rangeLabel(range),
                  hint: widget.onOpenRange == null
                      ? null
                      : context.strings.hifzRangeTapHint,
                  onTap: widget.onOpenRange == null
                      ? null
                      : () => widget.onOpenRange!(range),
                  child: ExcludeSemantics(
                    child: InkWell(
                      onTap: widget.onOpenRange == null
                          ? null
                          : () => widget.onOpenRange!(range),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: A11y.minTouchTarget,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            _rangeLabel(range),
                            style: theme.textTheme.bodyLarge,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 32),
            child: Text(
              context.strings.fmt(context.strings.hifzRangeMetaTemplate, {
                'ayahs': _digits(range.ayahCount),
                'pages': range.pageCount == 1
                    ? context.strings.fmt(
                        context.strings.hifzRangePageTemplate,
                        {'page': _digits(range.startPage)},
                      )
                    : context.strings.fmt(
                        context.strings.hifzRangePagesTemplate,
                        {
                          'start': _digits(range.startPage),
                          'end': _digits(range.endPage),
                        },
                      ),
                'overdue': range.overdue
                    ? context.strings.hifzOverdueSuffix
                    : '',
                'interval': chunk != null && !range.done
                    ? context.strings.fmt(
                        context.strings.hifzIntervalSuffixTemplate,
                        {'days': _digits(chunk.intervalDays)},
                      )
                    : '',
              }),
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (!range.done)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 32, top: 4),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final (outcome, label) in [
                    (
                      ReviewOutcome.mastered,
                      context.strings.hifzOutcomeMastered,
                    ),
                    (ReviewOutcome.passed, context.strings.hifzOutcomePassed),
                    (
                      ReviewOutcome.struggled,
                      context.strings.hifzOutcomeStruggled,
                    ),
                  ])
                    // تسمية دلالية تحمل النطاق: «إتقان/نجاح/تعثر»
                    // وحدها تتكرر لكل مهمة، فلا يميّز قارئ الشاشة
                    // أي نطاق يقيّمه الزر.
                    Semantics(
                      button: true,
                      onTap: () => _apply(
                        range.kind == HifzTaskKind.sabaq
                            ? plan.completeSabaq(_today, outcome)
                            : plan.gradeChunk(
                                range.startGlobal,
                                outcome,
                                _today,
                              ),
                      ),
                      label:
                          '${_rangeLabel(range)} — '
                          '${range.kind == HifzTaskKind.sabaq ? context.strings.fmt(context.strings.hifzSabaqDoneTemplate, {'label': label}) : label}',
                      child: ExcludeSemantics(
                        child: OutlinedButton(
                          onPressed: () => _apply(
                            range.kind == HifzTaskKind.sabaq
                                ? plan.completeSabaq(_today, outcome)
                                : plan.gradeChunk(
                                    range.startGlobal,
                                    outcome,
                                    _today,
                                  ),
                          ),
                          child: Text(
                            range.kind == HifzTaskKind.sabaq
                                ? context.strings.fmt(
                                    context.strings.hifzSabaqDoneTemplate,
                                    {'label': label},
                                  )
                                : label,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _digits(Object value) => context.digits(value);

  String _rangeLabel(HifzRange range) {
    final startName = context.language.surahName(
      range.start.surah,
      widget.data.surah(range.start.surah).name,
      widget.data.surah(range.start.surah).englishName,
    );
    if (range.start.surah == range.end.surah) {
      return range.start.ayah == range.end.ayah
          ? '$startName ${_digits(range.start.ayah)}'
          : '$startName ${_digits(range.start.ayah)}–${_digits(range.end.ayah)}';
    }
    final endName = context.language.surahName(
      range.end.surah,
      widget.data.surah(range.end.surah).name,
      widget.data.surah(range.end.surah).englishName,
    );
    return '$startName ${_digits(range.start.ayah)} – '
        '$endName ${_digits(range.end.ayah)}';
  }
}
