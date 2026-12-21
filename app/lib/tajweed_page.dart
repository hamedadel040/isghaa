import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'error_stats_page.dart';
import 'mushaf_pages.dart' show quranFontFamily;
import 'quran_data.dart';
import 'session_tip.dart';
import 'tajweed.dart';
import 'i18n.dart';
import 'design_system.dart';

// واجهة دروس التجويد: قائمة دروس بمستويات، وشرح بأمثلة من المصحف
// المحلي، وتمارين تفاعلية بإجابة فورية، وتقدم محلي.
// الشرح والمصادر في assets/tajweed/SOURCE.md.

/// شاشة دروس التجويد الكاملة (RTL).
///
/// مرّر [data] و[quran] و[store] جاهزة للاختبار، أو اتركها لتحمّل من
/// الـassets المحلية والتخزين المحلي. و[initialLessonId] يفتح درسًا
/// بعينه مباشرة — نقطة الربط من خطأ تسميع إلى درسه، مثلًا:
/// `TajweedPage(initialLessonId: data.lessonForErrorCode(code)?.id)`.
class TajweedPage extends StatefulWidget {
  const TajweedPage({
    super.key,
    this.data,
    this.quran,
    this.store,
    this.initialLessonId,
  });

  final TajweedData? data;
  final QuranData? quran;
  final TajweedProgressStore? store;
  final String? initialLessonId;

  @override
  State<TajweedPage> createState() => _TajweedPageState();
}

class _TajweedPageState extends State<TajweedPage> {
  late final TajweedProgressStore _store =
      widget.store ?? SharedPrefsTajweedProgressStore();
  late Future<(TajweedData, QuranData, TajweedProgress)> _future = _load();

  TajweedLevel _level = TajweedLevel.beginner;
  String? _openLessonId;
  bool _initialApplied = false;

  Future<(TajweedData, QuranData, TajweedProgress)> _load() async {
    final data = widget.data ?? await TajweedData.load();
    final quran = widget.quran ?? await QuranData.load();
    final progress = await _store.load();
    return (data, quran, progress);
  }

  Future<void> _recordAttempt(
    TajweedProgress progress,
    String lessonId,
    int correct,
    int total,
  ) async {
    progress.recordAttempt(lessonId, correct, total);
    try {
      await _store.save(progress);
    } catch (_) {
      // فشل الحفظ لا يصعد خطأً غير ملتقط ولا يجمّد الواجهة على
      // تقدم قديم: النتيجة ظاهرة في الجلسة، ويُعلن أنها قد لا
      // تبقى بعد الإغلاق (نفس صياغة بقية الصفحات المترجمة).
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
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('دروس التجويد'.tr(context.language))),
        body: ResponsiveContent(
          child: FutureBuilder<(TajweedData, QuranData, TajweedProgress)>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, size: 44),
                      const SizedBox(height: DsSpacing.md),
                      LiveRegionText(
                        'تعذّر تحميل دروس التجويد'.tr(context.language),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: DsSpacing.md),
                      FilledButton(
                        onPressed: () => setState(() => _future = _load()),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, A11y.minTouchTarget),
                        ),
                        child: Text('إعادة المحاولة'.tr(context.language)),
                      ),
                    ],
                  ),
                );
              }
              final loaded = snapshot.data;
              if (loaded == null) {
                return Center(
                  child: Semantics(
                    label: 'جارٍ تحميل دروس التجويد'.tr(context.language),
                    child: const CircularProgressIndicator(),
                  ),
                );
              }
              final (data, quran, progress) = loaded;
              if (!_initialApplied) {
                _initialApplied = true;
                final initial = widget.initialLessonId == null
                    ? null
                    : data.lessonById(widget.initialLessonId!);
                if (initial != null) {
                  _openLessonId = initial.id;
                  _level = initial.level;
                }
              }
              final open = _openLessonId == null
                  ? null
                  : data.lessonById(_openLessonId!);
              if (open != null) {
                return TajweedLessonView(
                  // مفتاح بالدرس ليعاد بناء الجلسة عند تغيير الدرس.
                  key: ValueKey(open.id),
                  lesson: open,
                  quran: quran,
                  progress: progress.of(open.id),
                  onBack: () => setState(() => _openLessonId = null),
                  onQuizFinished: (correct, total) =>
                      _recordAttempt(progress, open.id, correct, total),
                );
              }
              return _buildList(context, data, quran, progress);
            },
          ),
        ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    TajweedData data,
    QuranData quran,
    TajweedProgress progress,
  ) {
    final theme = Theme.of(context);
    final lessons = data.lessonsOf(_level);
    return ListView(
      padding: const EdgeInsets.all(DsSpacing.lg),
      children: [
        // الضروري فقط في كارت جلسة يختفي، والدروس هي الفعل
        // الرئيسي فتتقدم على بطاقة الإحصاءات الثانوية.
        SessionTipCard(
          id: 'tajweed-intro',
          text: 'أحكام التجويد على رواية حفص، شرح مختصر بأمثلة من المصحف وتمارين فورية. لا يغني عن التلقي على معلم متقن.'
              .tr(context.language),
        ),
        Row(
          children: [
            Expanded(
              child: Semantics(
                // عقدة واحدة مسماة بقيمتها: بلا container يندمج
                // مؤشر التقدم بدلالاته الخاصة فيضيع الاسم/القيمة.
                container: true,
                label: 'تقدم دروس التجويد'.tr(context.language),
                value:
                    '${context.digits((progress.completedFraction(data) * 100).round())}٪',
                child: ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: progress.completedFraction(data),
                  ),
                ),
              ),
            ),
            const SizedBox(width: DsSpacing.md),
            Text(
              'أتممت {0} من {1} دروس'.trf(context.language, [
                context.digits(progress.completedCount(data)),
                context.digits(data.lessons.length),
              ]),
            ),
          ],
        ),
        const SizedBox(height: DsSpacing.lg),
        Wrap(
          spacing: DsSpacing.sm,
          children: [
            for (final level in TajweedLevel.values)
              ChoiceChip(
                label: Text(level.labelFor(context.language)),
                selected: level == _level,
                onSelected: (_) => setState(() => _level = level),
              ),
          ],
        ),
        const SizedBox(height: DsSpacing.md),
        for (final lesson in lessons)
          Card(
            child: ListTile(
              leading: Icon(
                progress.isCompleted(lesson.id)
                    ? Icons.check_circle
                    : Icons.menu_book_outlined,
              ),
              title: Text(lesson.title, textDirection: TextDirection.rtl),
              subtitle: Text(
                '{0}\n{1} دقائق تقريبًا • {2} تمارين{3}{4}'.trf(
                  context.language,
                  [
                    lesson.summary,
                    context.digits(lesson.minutes),
                    context.digits(lesson.exercises.length),
                    progress.of(lesson.id).bestTotal > 0
                        ? ' • أفضل نتيجة {0}/{1}'.trf(context.language, [
                            context.digits(progress.of(lesson.id).bestCorrect),
                            context.digits(progress.of(lesson.id).bestTotal),
                          ])
                        : '',
                    // الإكمال كان أيقونة ولونًا فقط؛ نص ظاهر يقرأه
                    // قارئ الشاشة ويراه من لا يميّز اللون.
                    progress.isCompleted(lesson.id)
                        ? ' • ${'مكتمل'.tr(context.language)}'
                        : '',
                  ],
                ),
              ),
              isThreeLine: true,
              trailing: Icon(context.language.forwardChevron, size: 16),
              onTap: () => setState(() => _openLessonId = lesson.id),
            ),
          ),
        const SizedBox(height: DsSpacing.sm),
        Card(
          child: ListTile(
            key: const ValueKey('tajweedOpenErrorStats'),
            leading: Icon(
              Icons.insights_outlined,
              color: theme.colorScheme.primary,
            ),
            title: Text('إحصاءات ملحوظات التسميع'.tr(context.language)),
            subtitle: Text(
              'إحصاءات ملحوظات تسميعك ودرس كل نوع'.tr(context.language),
            ),
            trailing: Icon(context.language.forwardChevron, size: 16),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ErrorStatsPage(quran: quran, tajweed: data),
              ),
            ),
          ),
        ),
        const SizedBox(height: DsSpacing.lg),
        const SizedBox(height: DsSpacing.lg),
        Text(data.attribution, style: theme.textTheme.bodySmall),
      ],
    );
  }
}

/// عرض درس واحد: الشرح والأمثلة ثم التمارين التفاعلية.
class TajweedLessonView extends StatefulWidget {
  const TajweedLessonView({
    super.key,
    required this.lesson,
    required this.quran,
    required this.progress,
    required this.onBack,
    required this.onQuizFinished,
  });

  final TajweedLesson lesson;
  final QuranData quran;
  final TajweedLessonProgress progress;
  final VoidCallback onBack;

  /// يُستدعى مرة واحدة عند إنهاء تمارين الدرس (صحيحة، الكل).
  final void Function(int correct, int total) onQuizFinished;

  @override
  State<TajweedLessonView> createState() => _TajweedLessonViewState();
}

class _TajweedLessonViewState extends State<TajweedLessonView> {
  late final TajweedQuizSession _quiz = TajweedQuizSession(widget.lesson);
  bool _quizStarted = false;
  bool _resultRecorded = false;

  void _answer(int choiceIndex) {
    setState(() => _quiz.answer(choiceIndex));
    if (_quiz.finished && !_resultRecorded) {
      _resultRecorded = true;
      widget.onQuizFinished(_quiz.correctCount, _quiz.total);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lesson = widget.lesson;
    return ListView(
      padding: const EdgeInsets.all(DsSpacing.lg),
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'عودة للدروس'.tr(context.language),
              icon: Icon(context.language.backArrow),
              onPressed: widget.onBack,
            ),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  lesson.title,
                  textDirection: TextDirection.rtl,
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ),
          ],
        ),
        Text(
          '{0} • {1} دقائق تقريبًا{2}'.trf(context.language, [
            lesson.level.labelFor(context.language),
            context.digits(lesson.minutes),
            widget.progress.completed ? ' • مكتمل'.tr(context.language) : '',
          ]),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: DsSpacing.sm),
        Text(
          lesson.summary,
          textDirection: TextDirection.rtl,
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: DsSpacing.lg),
        for (final section in lesson.sections) ...[
          Semantics(
            header: true,
            child: Text(
              section.title,
              textDirection: TextDirection.rtl,
              style: theme.textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            section.body,
            textDirection: TextDirection.rtl,
            style: theme.textTheme.bodyLarge?.copyWith(height: 1.7),
          ),
          if (section.letters != null) ...[
            const SizedBox(height: DsSpacing.sm),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(DsSpacing.md),
                child: Text(
                  'الحروف: {0}'.trf(context.language, [section.letters]),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ),
          ],
          for (final example in section.examples)
            _ExampleCard(
              quran: widget.quran,
              surah: example.surah,
              ayah: example.ayah,
              focus: example.focus,
              note: example.note,
            ),
          const SizedBox(height: DsSpacing.xl),
        ],
        const Divider(),
        const SizedBox(height: DsSpacing.sm),
        AccessibleHeading(
          'تمارين الدرس'.tr(context.language),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: DsSpacing.md),
        if (!_quizStarted)
          FilledButton.icon(
            onPressed: () => setState(() => _quizStarted = true),
            icon: const Icon(Icons.quiz_outlined),
            label: Text(
              'ابدأ التمارين ({0})'.trf(context.language, [
                context.digits(lesson.exercises.length),
              ]),
            ),
          )
        else
          _buildQuiz(context),
      ],
    );
  }

  Widget _buildQuiz(BuildContext context) {
    final theme = Theme.of(context);
    final exercise = _quiz.current;
    final result = _quiz.currentResult;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                container: true,
                label: 'تقدم التمارين'.tr(context.language),
                value:
                    '${context.digits((_quiz.results.length / _quiz.total * 100).round())}٪',
                child: ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: _quiz.results.length / _quiz.total,
                  ),
                ),
              ),
            ),
            const SizedBox(width: DsSpacing.md),
            Text(
              'تمرين {0} من {1}'.trf(context.language, [
                context.digits(_quiz.index + 1),
                context.digits(_quiz.total),
              ]),
            ),
          ],
        ),
        const SizedBox(height: DsSpacing.md),
        Text(exercise.question, style: theme.textTheme.titleMedium),
        _ExampleCard(
          quran: widget.quran,
          surah: exercise.surah,
          ayah: exercise.ayah,
          focus: exercise.focus,
        ),
        const SizedBox(height: DsSpacing.sm),
        for (var i = 0; i < exercise.choices.length; i++)
          Card(
            color: result == null
                ? null
                : i == exercise.correctIndex
                ? theme.colorScheme.primaryContainer
                : i == result.choiceIndex
                ? theme.colorScheme.errorContainer
                : null,
            child: Semantics(
              // بعد الإجابة: الصواب واختيار المستخدم كانا أيقونة
              // ولونًا فقط؛ التسمية تقولهما صراحة لقارئ الشاشة.
              // container + استبعاد دلالات البلاطة تحتها حتى لا
              // تندمج التسمية مع نص الخيار فتتكرر/تضيع.
              container: result != null,
              label: result == null
                  ? null
                  : i == exercise.correctIndex && i == result.choiceIndex
                  ? '${exercise.choices[i]} — ${'إجابتك — الإجابة الصحيحة'.tr(context.language)}'
                  : i == exercise.correctIndex
                  ? '${exercise.choices[i]} — ${'الإجابة الصحيحة'.tr(context.language)}'
                  : i == result.choiceIndex
                  ? '${exercise.choices[i]} — ${'إجابتك'.tr(context.language)}'
                  : null,
              child: ExcludeSemantics(
                // الخيار المسمى أعلاه لا يكرر نصه من البلاطة؛
                // غير المسمى يبقى مقروءًا كما هو.
                excluding:
                    result != null &&
                    (i == exercise.correctIndex || i == result.choiceIndex),
                child: ListTile(
                  leading: Icon(
                    result == null
                        ? Icons.radio_button_unchecked
                        : i == exercise.correctIndex
                        ? Icons.check_circle
                        : i == result.choiceIndex
                        ? Icons.cancel
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text(exercise.choices[i]),
                  onTap: result == null ? () => _answer(i) : null,
                ),
              ),
            ),
          ),
        if (result != null) ...[
          const SizedBox(height: DsSpacing.sm),
          LiveRegionText(
            result.isCorrect
                ? 'إجابة صحيحة. '.tr(context.language)
                : 'إجابة غير صحيحة. '.tr(context.language),
            style: theme.textTheme.titleSmall?.copyWith(
              color: result.isCorrect
                  ? theme.colorScheme.primary
                  : theme.colorScheme.error,
            ),
          ),
          Text(exercise.explanation, style: theme.textTheme.bodyMedium),
          const SizedBox(height: DsSpacing.md),
          if (!_quiz.finished)
            FilledButton(
              onPressed: () => setState(() => _quiz.next()),
              child: Text('التمرين التالي'.tr(context.language)),
            )
          else
            _buildSummary(context),
        ],
      ],
    );
  }

  Widget _buildSummary(BuildContext context) {
    final theme = Theme.of(context);
    final missed = _quiz.missedErrorTypes;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LiveRegionText(
              'نتيجتك: {0} من {1}'.trf(context.language, [
                context.digits(_quiz.correctCount),
                context.digits(_quiz.total),
              ]),
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            if (missed.isNotEmpty) ...[
              const SizedBox(height: DsSpacing.sm),
              Text(
                'راجع خاصة: {0}'.trf(context.language, [
                  missed
                      .map((type) => type.labelFor(context.language))
                      .toSet()
                      .join(context.language.listSeparator),
                ]),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: DsSpacing.md),
            OutlinedButton.icon(
              onPressed: () => setState(() {
                _quiz.reset();
                _resultRecorded = false;
              }),
              icon: const Icon(Icons.restart_alt),
              label: Text('إعادة التمارين'.tr(context.language)),
            ),
            const SizedBox(height: DsSpacing.sm),
            FilledButton(
              onPressed: widget.onBack,
              child: Text('عودة لقائمة الدروس'.tr(context.language)),
            ),
          ],
        ),
      ),
    );
  }
}

/// بطاقة مثال: نص الآية من المصحف المحلي مع إبراز موضع التركيز ومرجعه.
class _ExampleCard extends StatelessWidget {
  const _ExampleCard({
    required this.quran,
    required this.surah,
    required this.ayah,
    required this.focus,
    this.note,
  });

  final QuranData quran;
  final int surah;
  final int ayah;
  final String focus;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surahData = quran.surah(surah);
    final text = surahData.verses[ayah - 1];
    final focusStart = text.indexOf(focus);
    final ayahStyle = theme.textTheme.titleLarge?.copyWith(
      fontFamily: quranFontFamily,
      height: 1.9,
    );
    return Card(
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (focusStart < 0)
              Text(text, textAlign: TextAlign.center, style: ayahStyle)
            else
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: text.substring(0, focusStart)),
                    TextSpan(
                      text: focus,
                      style: TextStyle(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.bold,
                        backgroundColor: theme.colorScheme.primaryContainer,
                      ),
                    ),
                    TextSpan(text: text.substring(focusStart + focus.length)),
                  ],
                ),
                textAlign: TextAlign.center,
                style: ayahStyle,
              ),
            const SizedBox(height: DsSpacing.sm),
            Text(
              '${surahData.name} ${context.digits(ayah)}'
              '${note == null || note!.isEmpty ? '' : ' — $note'}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            // موضع الحكم كان إبرازًا لونيًا فقط؛ يُسمّى نصيًا
            // حتى يعرفه قارئ الشاشة ومن لا يميّز اللون.
            if (focus.isNotEmpty)
              Text(
                'موضع الحكم: {0}'.trf(context.language, [focus]),
                textDirection: TextDirection.rtl,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }
}
