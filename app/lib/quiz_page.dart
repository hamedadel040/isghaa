import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'adhkar.dart';
import 'hadith.dart';
import 'tafsir.dart';
import 'quran_data.dart';
import 'quiz.dart';
import 'session_tip.dart';
import 'i18n.dart';
import 'design_system.dart';

// شاشة المسابقات والاختبارات في «إصغاء»: عربية RTL كاملة.
//
// الأسئلة مولّدة من المصحف والأذكار والأحاديث والتفسير المحلية فقط (انظر quiz.dart)،
// والإجابة فورية مع شرح مصدره البيانات، والنتائج محلية على الجهاز
// (أفضل نتائج المستخدم وتاريخ جلساته) بلا مقارنة مع أي شخص آخر.
//
// الربط: ادفعها كصفحة مستقلة:
//   Navigator.of(context).push(
//     MaterialPageRoute<void>(builder: (_) => const QuizPage()),
//   );

enum _QuizScope {
  all('الكل', null),
  quran('آيات', QuizQuestionType.quranTypes),
  surahs('سور', QuizQuestionType.surahTypes),
  adhkar('أذكار', QuizQuestionType.adhkarTypes),
  hadith('أحاديث', QuizQuestionType.hadithTypes),
  meanings('معاني الآيات', QuizQuestionType.meaningTypes);

  const _QuizScope(this.label, this.types);

  /// Arabic source label; display via [labelFor].
  final String label;
  final Set<QuizQuestionType>? types;

  String labelFor(AppLanguage language) => label.tr(language);
}

enum _Phase { loading, error, setup, question, result }

class QuizPage extends StatefulWidget {
  const QuizPage({
    super.key,
    this.store,
    this.quranLoader,
    this.adhkarLoader,
    this.hadithLoader,
    this.tafsirLoader,
    this.seedFactory,
  });

  /// مخزن النتائج؛ الافتراضي SharedPreferences محلي.
  final QuizScoreStore? store;

  /// قابلان للحقن في الاختبارات؛ الافتراضي التحميل من الـassets.
  final Future<QuranData> Function()? quranLoader;
  final Future<AdhkarData> Function()? adhkarLoader;
  final Future<HadithData> Function()? hadithLoader;
  final Future<TafsirData> Function()? tafsirLoader;

  /// بذرة توليد الأسئلة؛ الافتراضي من الوقت الحالي.
  final int Function()? seedFactory;

  @override
  State<QuizPage> createState() => _QuizPageState();
}

class _QuizPageState extends State<QuizPage> with WidgetsBindingObserver {
  late final QuizScoreStore _store =
      widget.store ?? SharedPrefsQuizScoreStore();

  _Phase _phase = _Phase.loading;
  QuranData? _quran;
  AdhkarData? _adhkar;
  HadithData? _hadith;
  TafsirData? _tafsir;
  QuizHistory _history = QuizHistory();

  // إعدادات الجلسة.
  QuizDifficulty _difficulty = QuizDifficulty.medium;
  int _count = 10;
  _QuizScope _scope = _QuizScope.all;
  bool _timerEnabled = false;

  // حالة الجلسة الجارية.
  QuizSession? _session;
  QuizAnswerOutcome? _outcome;
  Timer? _timer;
  int _secondsLeft = 0;
  final Stopwatch _sessionWatch = Stopwatch();
  bool _savedResult = false;
  bool _isNewBest = false;

  /// الصفحة حية في درج المجمع (IndexedStack): الانتقال لقسم آخر
  /// يخفيها ولا يدمّرها، وTimer.periodic لا يقف وحده عند الإخفاء،
  /// فكان سؤال المؤقت ينتهي والمستخدم في قسم آخر. نتتبع الظهور
  /// عبر TickerMode ونوقف المؤقت وساعة الجلسة حتى العودة.
  bool _visible = true;

  /// خلفية النظام (مكالمة/تطبيق آخر) كالإخفاء داخل التطبيق:
  /// المؤقّت لا ينقضي والمستخدم خارج التطبيق أصلًا.
  bool _resumed = true;

  bool get _active => _visible && _resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == _visible) return;
    _visible = visible;
    _applyActivity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed) return;
    _resumed = resumed;
    _applyActivity();
  }

  void _applyActivity() {
    if (!_active) {
      _timer?.cancel();
      _sessionWatch.stop();
    } else if (_phase == _Phase.question) {
      _sessionWatch.start();
      if (_outcome == null) _startQuestionTimer(reset: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _phase = _Phase.loading);
    try {
      final results = await Future.wait<Object>([
        (widget.quranLoader ?? QuranData.load)(),
        (widget.adhkarLoader ?? AdhkarData.load)(),
        (widget.hadithLoader ?? HadithData.load)(),
        (widget.tafsirLoader ?? TafsirData.load)(),
        _store.load(),
      ]);
      if (!mounted) return;
      setState(() {
        _quran = results[0] as QuranData;
        _adhkar = results[1] as AdhkarData;
        _hadith = results[2] as HadithData;
        _tafsir = results[3] as TafsirData;
        _history = results[4] as QuizHistory;
        _phase = _Phase.setup;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _phase = _Phase.error);
    }
  }

  void _start() {
    final generator = QuizGenerator(
      quran: _quran!,
      adhkar: _adhkar!,
      hadith: _hadith,
      tafsir: _tafsir,
      seed: widget.seedFactory?.call() ?? DateTime.now().millisecondsSinceEpoch,
    );
    final questions = generator.generate(
      count: _count,
      difficulty: _difficulty,
      types: _scope.types,
    );
    if (questions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تعذّر توليد أسئلة الآن، حاول مرة أخرى'.tr(context.language),
          ),
        ),
      );
      return;
    }
    setState(() {
      _session = QuizSession(
        questions,
        secondsPerQuestion: _timerEnabled ? _difficulty.timerSeconds : null,
      );
      _outcome = null;
      _savedResult = false;
      _isNewBest = false;
      _phase = _Phase.question;
    });
    _sessionWatch
      ..reset()
      ..start();
    _startQuestionTimer();
  }

  void _startQuestionTimer({bool reset = true}) {
    _timer?.cancel();
    final limit = _session?.secondsPerQuestion;
    if (limit == null) return;
    if (reset) _secondsLeft = limit;
    // مخفية/في الخلفية الآن: يُسلَّح عند العودة بما تبقى،
    // لا ينقضي غيابًا.
    if (!_active) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _secondsLeft--);
      if (_secondsLeft <= 0) {
        timer.cancel();
        _answer(null);
      }
    });
  }

  /// [optionIndex] null يعني انتهى الوقت دون إجابة.
  void _answer(int? optionIndex) {
    final session = _session;
    if (session == null || _outcome != null) return;
    _timer?.cancel();
    final outcome = optionIndex == null
        ? session.timeout()
        : session.answer(optionIndex);
    if (outcome == null) return;
    setState(() => _outcome = outcome);
  }

  void _next() {
    // بلا نتيجة معروضة لا «تالي»: نقرة مزدوجة على الزر كانت
    // تعيد ضبط مؤقّت السؤال الجديد إلى كامله.
    if (_outcome == null) return;
    final session = _session!;
    final hasMore = session.next();
    if (hasMore) {
      setState(() => _outcome = null);
      _startQuestionTimer();
    } else {
      _finish();
    }
  }

  Future<void> _finish() async {
    _timer?.cancel();
    _sessionWatch.stop();
    final session = _session!;
    if (!_savedResult) {
      _savedResult = true;
      final previousBest = _history.best();
      final record = session.toRecord(
        DateTime.now(),
        duration: _sessionWatch.elapsed,
      );
      _isNewBest = previousBest == null || record.score > previousBest.score;
      _history.add(record);
      try {
        await _store.save(_history);
      } catch (_) {
        // فشل الحفظ لا يحجب النتيجة، لكنه يُعلن: النتيجة ظاهرة
        // في سجل الجلسة وقد لا تبقى بعد إغلاق التطبيق.
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'تعذّر الحفظ على هذا الجهاز؛ التغيير ظاهر الآن لكنه قد لا يبقى بعد إغلاق التطبيق.'
                    .tr(context.language),
              ),
            ),
          );
        }
      }
    }
    if (!mounted) return;
    setState(() => _phase = _Phase.result);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(
          title: Text('المسابقات والاختبارات'.tr(context.language)),
        ),
        body: ResponsiveContent(
          child: switch (_phase) {
            _Phase.loading => Center(
              child: Semantics(
                label: 'جارٍ تحميل المسابقة'.tr(context.language),
                child: const CircularProgressIndicator(),
              ),
            ),
            _Phase.error => _buildError(),
            _Phase.setup => _buildSetup(context),
            _Phase.question => _buildQuestion(context),
            _Phase.result => _buildResult(context),
          },
        ),
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, size: 44),
          const SizedBox(height: DsSpacing.md),
          LiveRegionText(
            'تعذّر تحميل محتوى الاختبارات المحلي'.tr(context.language),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: DsSpacing.md),
          FilledButton(
            onPressed: _load,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, A11y.minTouchTarget),
            ),
            child: Text('حاول مرة أخرى'.tr(context.language)),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------
  // الإعداد
  // ------------------------------------------------------------------

  Widget _buildSetup(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(DsSpacing.lg),
      children: [
        SessionTipCard(
          id: 'quiz-intro',
          icon: Icons.quiz_outlined,
          text: 'اختبر حفظك بأسئلة مولّدة من المصحف والأذكار والأحاديث والتفسير المحلية فقط، مع شرح فوري ومصدر كل سؤال.'
              .tr(context.language),
        ),
        AccessibleHeading(
          'المستوى'.tr(context.language),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: DsSpacing.sm),
        Wrap(
          spacing: DsSpacing.sm,
          children: [
            for (final difficulty in QuizDifficulty.values)
              ChoiceChip(
                label: Text(
                  '{0} ({1} نقاط للسؤال)'.trf(context.language, [
                    difficulty.labelFor(context.language),
                    difficulty.points,
                  ]),
                ),
                selected: _difficulty == difficulty,
                onSelected: (_) => setState(() => _difficulty = difficulty),
              ),
          ],
        ),
        const SizedBox(height: DsSpacing.lg),
        AccessibleHeading(
          'عدد الأسئلة'.tr(context.language),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: DsSpacing.sm),
        Wrap(
          spacing: DsSpacing.sm,
          children: [
            for (final count in [5, 10, 15, 20])
              ChoiceChip(
                label: Text(context.digits(count)),
                selected: _count == count,
                onSelected: (_) => setState(() => _count = count),
              ),
          ],
        ),
        const SizedBox(height: DsSpacing.lg),
        AccessibleHeading(
          'نوع الأسئلة'.tr(context.language),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: DsSpacing.sm),
        Wrap(
          spacing: DsSpacing.sm,
          children: [
            for (final scope in _QuizScope.values)
              ChoiceChip(
                label: Text(scope.labelFor(context.language)),
                selected: _scope == scope,
                onSelected: (_) => setState(() => _scope = scope),
              ),
          ],
        ),
        const SizedBox(height: DsSpacing.sm),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('مؤقت لكل سؤال'.tr(context.language)),
          subtitle: Text(
            '{0} ثانية في المستوى {1}، والمؤقت لتنظيم وقتك فقط؛ النقاط على الصواب لا على السرعة'
                .trf(context.language, [
                  _difficulty.timerSeconds,
                  _difficulty.labelFor(context.language),
                ]),
          ),
          value: _timerEnabled,
          onChanged: (value) => setState(() => _timerEnabled = value),
        ),
        const SizedBox(height: DsSpacing.lg),
        DsPrimaryButton(
          key: const Key('quiz-start'),
          label: 'ابدأ المسابقة'.tr(context.language),
          icon: Icons.play_arrow,
          onPressed: _start,
        ),
        if (!_history.isEmpty) ...[
          const SizedBox(height: 24),
          _buildHistoryCard(context),
        ],
      ],
    );
  }

  /// أفضل نتائج المستخدم وتاريخ جلساته على هذا الجهاز فقط.
  Widget _buildHistoryCard(BuildContext context) {
    final theme = Theme.of(context);
    final best = _history.best();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AccessibleHeading(
              'نتائجك على هذا الجهاز'.tr(context.language),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: DsSpacing.sm),
            if (best != null)
              Text(
                'أفضل نتيجة: {0} نقطة ({1} من {2} — المستوى {3})'.trf(
                  context.language,
                  [
                    best.score,
                    best.correctCount,
                    best.questionCount,
                    best.difficulty.labelFor(context.language),
                  ],
                ),
              ),
            const SizedBox(height: DsSpacing.sm),
            for (final record in _history.recent(5))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history),
                title: Text(
                  '{0} نقطة — {1} من {2} ({3})'.trf(context.language, [
                    record.score,
                    record.correctCount,
                    record.questionCount,
                    record.difficulty.labelFor(context.language),
                  ]),
                ),
                subtitle: Text(_formatDate(record.finishedAt)),
              ),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return context.digits(
      '${local.day}/${local.month}/${local.year} — '
      '${two(local.hour)}:${two(local.minute)}',
    );
  }

  // ------------------------------------------------------------------
  // السؤال
  // ------------------------------------------------------------------

  Widget _buildQuestion(BuildContext context) {
    final theme = Theme.of(context);
    final session = _session!;
    final question = session.current;
    final outcome = _outcome;
    final letters = [
      'أ'.tr(context.language),
      'ب'.tr(context.language),
      'ج'.tr(context.language),
      'د'.tr(context.language),
    ];

    return ListView(
      padding: const EdgeInsets.all(DsSpacing.lg),
      children: [
        // Wrap لا Row: عند خط 200% على هاتف ضيق كانت الرقائق
        // تزحم عدّاد السؤال حتى الفيض.
        Wrap(
          spacing: DsSpacing.sm,
          runSpacing: DsSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'سؤال {0} من {1}'.trf(context.language, [
                session.index + 1,
                session.total,
              ]),
            ),
            if (session.secondsPerQuestion != null && outcome == null)
              Semantics(
                label: 'الوقت المتبقي: {0} ثانية'.trf(context.language, [
                  _secondsLeft,
                ]),
                child: Chip(
                  avatar: const Icon(Icons.timer_outlined, size: 18),
                  label: Text(
                    '{0} ثانية'.trf(context.language, [_secondsLeft]),
                  ),
                  backgroundColor: _secondsLeft <= 5
                      ? theme.colorScheme.errorContainer
                      : null,
                ),
              ),
            Chip(
              avatar: const Icon(Icons.stars_outlined, size: 18),
              label: Text('{0} نقطة'.trf(context.language, [session.score])),
            ),
          ],
        ),
        const SizedBox(height: DsSpacing.sm),
        Semantics(
          label: 'تقدم المسابقة'.tr(context.language),
          value:
              '${context.digits(((session.index + (outcome == null ? 0 : 1)) / session.total * 100).round())}'
              '${context.language == AppLanguage.ar ? '٪' : '%'}',
          child: LinearProgressIndicator(
            value: (session.index + (outcome == null ? 0 : 1)) / session.total,
          ),
        ),
        const SizedBox(height: DsSpacing.lg),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Chip(label: Text(question.type.labelFor(context.language))),
        ),
        const SizedBox(height: DsSpacing.md),
        Text(
          question.promptFor(context.language),
          textDirection: context.language.textDirection,
          style: theme.textTheme.titleLarge,
        ),
        if (question.quote != null) ...[
          const SizedBox(height: DsSpacing.md),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(DsSpacing.xl),
              child: Text(
                question.quote!,
                textDirection: TextDirection.rtl,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontFamily: 'AmiriQuran',
                  height: 1.9,
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: DsSpacing.lg),
        for (var i = 0; i < question.options.length; i++) ...[
          _buildOption(context, question, i, letters[i]),
          const SizedBox(height: DsSpacing.sm),
        ],
        if (outcome != null) ...[
          const SizedBox(height: DsSpacing.sm),
          Card(
            key: const Key('quiz-feedback'),
            color: outcome.correct
                ? theme.colorScheme.primaryContainer
                : theme.colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(DsSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        outcome.correct
                            ? Icons.check_circle_outline
                            : Icons.info_outline,
                      ),
                      const SizedBox(width: DsSpacing.sm),
                      Expanded(
                        child: LiveRegionText(
                          outcome.correct
                              ? 'إجابة صحيحة، أحسنت! +{0} نقطة'.trf(
                                  context.language,
                                  [outcome.earnedPoints],
                                )
                              : outcome.timedOut
                              ? 'انتهى الوقت. الصواب: {0}'.trf(
                                  context.language,
                                  [question.correctOptionFor(context.language)],
                                )
                              : 'ليست الإجابة الصحيحة. الصواب: {0}'.trf(
                                  context.language,
                                  [question.correctOptionFor(context.language)],
                                ),
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: DsSpacing.sm),
                  Text(
                    question.explanationFor(context.language),
                    textDirection: context.language.textDirection,
                  ),
                  const SizedBox(height: DsSpacing.xs),
                  Text(
                    'المصدر: {0}'.trf(context.language, [
                      question.sourceFor(context.language),
                    ]),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: DsSpacing.lg),
          DsPrimaryButton(
            key: const Key('quiz-next'),
            label: session.index + 1 < session.total
                ? 'السؤال التالي'.tr(context.language)
                : 'عرض النتيجة'.tr(context.language),
            onPressed: _next,
          ),
        ],
      ],
    );
  }

  Widget _buildOption(
    BuildContext context,
    QuizQuestion question,
    int index,
    String letter,
  ) {
    final theme = Theme.of(context);
    final outcome = _outcome;
    final isCorrect = index == question.correctIndex;
    final isChosen = outcome?.chosenIndex == index;

    Color? background;
    IconData? trailing;
    if (outcome != null && isCorrect) {
      background = theme.colorScheme.primaryContainer;
      trailing = Icons.check_circle;
    } else if (outcome != null && isChosen) {
      background = theme.colorScheme.errorContainer;
      trailing = Icons.cancel_outlined;
    }

    return Card(
      color: background,
      child: Semantics(
        // بعد الإجابة: الصواب واختيار المستخدم كانا أيقونة
        // ولونًا فقط؛ التسمية تقولهما صراحة لقارئ الشاشة.
        label: outcome == null
            ? null
            : isCorrect && isChosen
            ? '${question.optionsFor(context.language)[index]} — ${'إجابتك — الإجابة الصحيحة'.tr(context.language)}'
            : isCorrect
            ? '${question.optionsFor(context.language)[index]} — ${'الإجابة الصحيحة'.tr(context.language)}'
            : isChosen
            ? '${question.optionsFor(context.language)[index]} — ${'إجابتك'.tr(context.language)}'
            : null,
        child: ListTile(
          key: Key('quiz-option-$index'),
          leading: CircleAvatar(child: Text(letter)),
          title: Text(
            question.optionsFor(context.language)[index],
            // Ayah/dhikr completions are religious text: RTL in every
            // UI language. Other options follow the UI direction.
            textDirection:
                question.type == QuizQuestionType.ayahCompletion ||
                    question.type == QuizQuestionType.dhikrCompletion ||
                    question.type == QuizQuestionType.hadithCompletion ||
                    question.type == QuizQuestionType.ayahMeaning
                ? TextDirection.rtl
                : context.language.textDirection,
            style: theme.textTheme.bodyLarge?.copyWith(
              height: 1.7,
              // تكملات الآيات والأذكار بخط المصحف مثل النص المعروض.
              fontFamily:
                  question.type == QuizQuestionType.ayahCompletion ||
                      question.type == QuizQuestionType.dhikrCompletion
                  ? 'AmiriQuran'
                  : null,
            ),
          ),
          trailing: trailing == null ? null : Icon(trailing),
          onTap: outcome == null ? () => _answer(index) : null,
        ),
      ),
    );
  }

  // ------------------------------------------------------------------
  // النتيجة
  // ------------------------------------------------------------------

  Widget _buildResult(BuildContext context) {
    final theme = Theme.of(context);
    final session = _session!;
    final percent = (session.percent * 100).round();

    return ListView(
      key: const Key('quiz-result'),
      padding: const EdgeInsets.all(DsSpacing.lg),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Icon(Icons.emoji_events_outlined, size: 56),
                const SizedBox(height: DsSpacing.md),
                AccessibleHeading(
                  'النتيجة'.tr(context.language),
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: DsSpacing.sm),
                LiveRegionText(
                  '{0} نقطة'.trf(context.language, [session.score]),
                  style: theme.textTheme.displaySmall,
                ),
                Text(
                  '{0} إجابة صحيحة من {1} ({2}٪) — المستوى {3}'.trf(
                    context.language,
                    [
                      session.correctCount,
                      session.total,
                      percent,
                      _difficulty.labelFor(context.language),
                    ],
                  ),
                ),
                if (_isNewBest && _history.totalSessions > 1) ...[
                  const SizedBox(height: DsSpacing.sm),
                  Chip(
                    avatar: Icon(Icons.auto_awesome, size: 18),
                    label: Text(
                      'أفضل نتيجة جديدة لك على هذا الجهاز!'.tr(
                        context.language,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: DsSpacing.md),
                Text(
                  // الرسالة عربية المصدر ولها ترجمتان في القاموس؛
                  // بلا .tr ظهرت عربية في واجهتَي en/id.
                  QuizHistory.encouragementFor(session.percent)
                      .tr(context.language),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: DsSpacing.lg),
        FilledButton.icon(
          key: const Key('quiz-again'),
          onPressed: _start,
          icon: const Icon(Icons.replay),
          label: Text('جلسة جديدة بنفس الإعدادات'.tr(context.language)),
        ),
        const SizedBox(height: DsSpacing.sm),
        OutlinedButton(
          onPressed: () => setState(() => _phase = _Phase.setup),
          child: Text('تغيير الإعدادات'.tr(context.language)),
        ),
        const SizedBox(height: 24),
        _buildHistoryCard(context),
      ],
    );
  }
}
