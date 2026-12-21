/// صفحة «حلقات الحفظ» في «إصغاء» — حلقات جماعية محلية بلا خادم.
///
/// - كل البيانات على هذا الجهاز فقط (JSON محلي، انظر circles.dart):
///   لا حسابات ولا دعوات ولا مزامنة بين الأجهزة بعد؛ المشرف يُدخل
///   الأعضاء ويسجّل إنجاز كل عضو يدويًا. الواجهة تقول ذلك صراحة.
/// - إنشاء حلقة (مشرف أول + جدول ورد جماعي)، أعضاء بأدوار
///   مشرف/عضو، تسجيل إنجاز اليوم لكل عضو، وتقدم جماعي اليوم
///   وآخر ٧ أيام مع ترتيب الأعضاء.
///
/// الربط من درج «المجمع»: `const CirclesPage()`، أو مرّر [palette]
/// مبنية من Palette التطبيق كما في صفحات «العائلة» و«الزكاة».
library;

import 'package:material_ui/material_ui.dart';

import 'circles.dart';
import 'i18n.dart';
import 'session_tip.dart';
import 'design_system.dart';

/// ألوان بسيطة تُبنى من Palette التطبيق عند الربط، وإلا من ثيم
/// Material الحالي (نفس أسلوب صفحتَي «العائلة» و«الزكاة»).
class CirclesPalette {
  const CirclesPalette({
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

class CirclesPage extends StatefulWidget {
  const CirclesPage({super.key, this.palette, this.store, this.today});

  final CirclesPalette? palette;

  /// Injectable for tests; defaults to local SharedPreferences JSON.
  final CirclesStore? store;

  /// Injectable "today" for tests; defaults to the device date.
  final DateTime? today;

  @override
  State<CirclesPage> createState() => _CirclesPageState();
}

class _CirclesPageState extends State<CirclesPage> {
  late final CirclesStore _store = widget.store ?? SharedPrefsCirclesStore();

  CirclesState? _state;
  bool _loadFailed = false;
  String? _selectedCircleId;
  String? _noticeTemplate;
  List<Object?> _noticeArgs = const [];

  /// حارس إجراءات: نقرة مزدوجة على زر الإنشاء/الإضافة كانت
  /// تفتح حوارين متراكبين بنفس المتحكمات أو تكرر الحلقة/العضو.
  bool _busy = false;

  Future<void> _guarded(Future<void> Function() action) async {
    if (_busy) return;
    _busy = true;
    try {
      await action();
    } finally {
      _busy = false;
    }
  }

  // Dialog controllers live in State (disposed with the page), as in
  // family_page.dart, so dialog exit animations never touch a
  // disposed controller.
  final _circleNameController = TextEditingController();
  final _supervisorNameController = TextEditingController();
  final _memberNameController = TextEditingController();
  final _ayahsPerDayController = TextEditingController(text: '10');
  final _checkInController = TextEditingController();

  DateTime get _today => circleDateOnly(widget.today ?? DateTime.now());

  /// أرقام عربية (٠-٩) ومشرقية (۰-۹) مقبولة كالأرقام اللاتينية:
  /// لوحة مفاتيح عربية لا يجب أن تُرفض صامتة في حقل الآيات.
  // رفض لا حذف: لصق «2.5» في حقل آيات صحيح كان يصير «25».
  static final _digitsFormatter = RejectDisallowedInputFormatter(
    RegExp(r'[0-9\u0660-\u0669\u06F0-\u06F9]'),
  );

  static int? _parseCount(String text) {
    final normalized = text.replaceAllMapped(
      RegExp(r'[\u0660-\u0669\u06F0-\u06F9]'),
      (match) {
        final code = match.group(0)!.codeUnitAt(0);
        return '${code >= 0x6F0 ? code - 0x6F0 : code - 0x660}';
      },
    );
    return int.tryParse(normalized);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _circleNameController,
      _supervisorNameController,
      _memberNameController,
      _ayahsPerDayController,
      _checkInController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final state = await _store.load();
      if (mounted) {
        setState(() {
          _state = state;
          _loadFailed = false;
        });
      }
    } catch (_) {
      // فشل القراءة حالة خطأ صريحة مع إعادة محاولة، لا حالة فارغة:
      // إنشاء حلقة فوق حالة فارغة وهمية كان سيحفظ فوق بيانات
      // القرص التي لم تُقرأ فيطمسها. لا إنشاء قبل نجاح التحميل.
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  /// يحفظ ويعرض تنبيه النجاح؛ عند فشل الحفظ يعرض تنبيه الفشل
  /// بدل إعلان نجاح لم يصل إلى القرص (التعديل باقٍ في الذاكرة
  /// وسيُحفظ مع أول حفظ ناجح تالٍ).
  Future<bool> _persist([
    String? notice,
    List<Object?> noticeArgs = const [],
  ]) async {
    try {
      await _store.save(_state!);
    } catch (_) {
      if (mounted) {
        setState(() {
          _noticeTemplate = 'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.';
          _noticeArgs = const [];
        });
      }
      return false;
    }
    if (mounted) {
      setState(() {
        _noticeTemplate = notice;
        _noticeArgs = noticeArgs;
      });
    }
    return true;
  }

  CirclesPalette _palette(BuildContext context) {
    if (widget.palette != null) return widget.palette!;
    final scheme = Theme.of(context).colorScheme;
    return CirclesPalette(
      background: scheme.surface,
      surface: scheme.surfaceContainerHighest,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }

  Circle? get _selected {
    final id = _selectedCircleId;
    if (id == null || _state == null) return null;
    return _state!.byId(id);
  }

  // ---------- حوارات ----------

  /// اختيار أيام الورد + مقدار الآيات؛ يرجع الجدول أو null عند الإلغاء.
  Future<CircleWirdSchedule?> _scheduleDialog({
    required String title,
    CircleWirdSchedule? initial,
  }) async {
    final selectedDays = <int>{
      ...(initial?.weekdays ?? const {1, 2, 3, 4, 5, 6, 7}),
    };
    _ayahsPerDayController.text = '${initial?.ayahsPerDay ?? 10}';
    String? error;
    return showDialog<CircleWirdSchedule>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _ayahsPerDayController,
                  maxLength: 4,
                  keyboardType: TextInputType.number,
                  inputFormatters: [_digitsFormatter],
                  decoration: InputDecoration(
                    counterText: '',
                    labelText: 'آيات الورد لكل عضو في اليوم'.tr(
                      context.language,
                    ),
                  ),
                ),
                const SizedBox(height: DsSpacing.md),
                Text('أيام الورد:'.tr(context.language)),
                const SizedBox(height: DsSpacing.sm),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var day = 1; day <= 7; day++)
                      FilterChip(
                        label: Text(
                          circleWeekdayLabels[day]!.tr(context.language),
                        ),
                        selected: selectedDays.contains(day),
                        onSelected: (selected) => setDialogState(() {
                          if (selected) {
                            selectedDays.add(day);
                          } else {
                            selectedDays.remove(day);
                          }
                        }),
                      ),
                  ],
                ),
                if (error != null) ...[
                  const SizedBox(height: DsSpacing.sm),
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('إلغاء'.tr(context.language)),
            ),
            FilledButton(
              onPressed: () {
                final ayahs = _parseCount(_ayahsPerDayController.text);
                if (ayahs == null ||
                    ayahs < 1 ||
                    ayahs > 6236 ||
                    selectedDays.isEmpty) {
                  setDialogState(
                    () => error = 'أدخل مقدار آيات صحيحًا (١–٦٢٣٦) واختر يومًا واحدًا على الأقل.'
                        .tr(context.language),
                  );
                  return;
                }
                try {
                  Navigator.pop(
                    dialogContext,
                    CircleWirdSchedule(
                      ayahsPerDay: ayahs,
                      weekdays: selectedDays,
                      startDate: initial?.startDate ?? _today,
                    ),
                  );
                } on ArgumentError {
                  // تاريخ جهاز خارج نطاق الاستعادة (١٩٠٠..٢١٠٠):
                  // خطأ داخل الحوار لا استثناء غير ملتقط.
                  setDialogState(
                    () => error = 'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(
                      context.language,
                    ),
                  );
                }
              },
              child: Text('حفظ'.tr(context.language)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _createCircle() async {
    _circleNameController.clear();
    _supervisorNameController.clear();
    String? error;
    final names = await showDialog<({String circle, String supervisor})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('حلقة حفظ جديدة'.tr(context.language)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _circleNameController,
                maxLength: 60,
                decoration: InputDecoration(
                  counterText: '',
                  labelText: 'اسم الحلقة'.tr(context.language),
                ),
              ),
              TextField(
                controller: _supervisorNameController,
                maxLength: 40,
                decoration: InputDecoration(
                  counterText: '',
                  labelText: 'اسم المشرف'.tr(context.language),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: DsSpacing.sm),
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('إلغاء'.tr(context.language)),
            ),
            FilledButton(
              onPressed: () {
                final circle = _circleNameController.text.trim();
                final supervisor = _supervisorNameController.text.trim();
                if (circle.isEmpty ||
                    supervisor.isEmpty ||
                    circle.length > 60 ||
                    supervisor.length > 40) {
                  setDialogState(
                    () => error = 'أدخل اسم الحلقة (حتى ٦٠ حرفًا) واسم المشرف (حتى ٤٠ حرفًا).'
                        .tr(context.language),
                  );
                  return;
                }
                Navigator.pop(dialogContext, (
                  circle: circle,
                  supervisor: supervisor,
                ));
              },
              child: Text('التالي: جدول الورد'.tr(context.language)),
            ),
          ],
        ),
      ),
    );
    if (names == null || !mounted) return;
    final schedule = await _scheduleDialog(
      title: 'جدول الورد الجماعي'.tr(context.language),
    );
    if (schedule == null || !mounted) return;
    try {
      final circle = _state!.createCircle(
        name: names.circle,
        supervisorName: names.supervisor,
        schedule: schedule,
      );
      _selectedCircleId = circle.id;
      await _persist('أُنشئت حلقة «{0}» على هذا الجهاز.', [circle.name]);
    } on StateError {
      // بلوغ سقف الحلقات كان استثناءً غير ملتقط ينهار به الإجراء.
      if (mounted) {
        setState(() {
          _noticeTemplate = 'بلغت الحد الأقصى للحلقات على هذا الجهاز؛ احذف حلقة لا تحتاجها ثم أعد المحاولة.';
          _noticeArgs = const [];
        });
      }
    } on ArgumentError {
      if (mounted) {
        setState(() {
          _noticeTemplate = 'تعذّر إنشاء الحلقة: راجع الأسماء والمقدار.';
          _noticeArgs = const [];
        });
      }
    }
  }

  Future<void> _addMember(Circle circle) async {
    _memberNameController.clear();
    var role = CircleRole.member;
    String? error;
    final result = await showDialog<({String name, CircleRole role})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('إضافة عضو'.tr(context.language)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _memberNameController,
                maxLength: 40,
                decoration: InputDecoration(
                  counterText: '',
                  labelText: 'اسم العضو'.tr(context.language),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: DsSpacing.sm),
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: DsSpacing.sm),
              SegmentedButton<CircleRole>(
                segments: [
                  ButtonSegment(
                    value: CircleRole.member,
                    label: Text('عضو'.tr(context.language)),
                  ),
                  ButtonSegment(
                    value: CircleRole.supervisor,
                    label: Text('مشرف'.tr(context.language)),
                  ),
                ],
                selected: {role},
                onSelectionChanged: (selection) =>
                    setDialogState(() => role = selection.first),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('إلغاء'.tr(context.language)),
            ),
            FilledButton(
              onPressed: () {
                final name = _memberNameController.text.trim();
                if (name.isEmpty || name.length > 40) {
                  setDialogState(
                    () => error = 'أدخل اسم عضو صحيحًا (حتى ٤٠ حرفًا).'.tr(
                      context.language,
                    ),
                  );
                  return;
                }
                Navigator.pop(dialogContext, (name: name, role: role));
              },
              child: Text('إضافة'.tr(context.language)),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    try {
      circle.addMember(name: result.name, role: result.role);
      await _persist('أُضيف «{0}» إلى الحلقة.', [result.name]);
    } on ArgumentError {
      if (mounted) {
        setState(() {
          _noticeTemplate = 'اسم العضو غير صالح.';
          _noticeArgs = const [];
        });
      }
    } on StateError {
      if (mounted) {
        setState(() {
          _noticeTemplate = 'الحلقة ممتلئة.';
          _noticeArgs = const [];
        });
      }
    }
  }

  Future<void> _editCheckIn(Circle circle, CircleMember member) async {
    final existing = circle.checkInFor(member.id, _today);
    _checkInController.text = '${existing?.ayahsDone ?? 0}';
    String? error;
    final done = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('إنجاز {0} اليوم'.trf(context.language, [member.name])),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _checkInController,
                maxLength: 4,
                keyboardType: TextInputType.number,
                inputFormatters: [_digitsFormatter],
                decoration: InputDecoration(
                  counterText: '',
                  labelText: 'آيات أنجزها من ورد اليوم ({0})'.trf(
                    context.language,
                    [circle.schedule.ayahsPerDay],
                  ),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: DsSpacing.sm),
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('إلغاء'.tr(context.language)),
            ),
            FilledButton(
              onPressed: () {
                final value = _parseCount(_checkInController.text);
                if (value == null || value < 0 || value > 6236) {
                  setDialogState(
                    () => error = 'أدخل عدد آيات صحيحًا (٠–٦٢٣٦).'.tr(
                      context.language,
                    ),
                  );
                  return;
                }
                Navigator.pop(dialogContext, value);
              },
              child: Text('حفظ'.tr(context.language)),
            ),
          ],
        ),
      ),
    );
    if (done == null || !mounted) return;
    if (!circle.recordCheckIn(
      memberId: member.id,
      date: _today,
      ayahsDone: done,
    )) {
      setState(() {
        _noticeTemplate = 'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.';
        _noticeArgs = const [];
      });
      return;
    }
    await _persist('سُجّل إنجاز {0}: {1} آية اليوم.', [member.name, done]);
  }

  Future<bool> _confirm(String title, String body) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('إلغاء'.tr(context.language)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('تأكيد'.tr(context.language)),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  // ---------- العرض ----------

  @override
  Widget build(BuildContext context) {
    final palette = _palette(context);
    final state = _state;
    final selected = _selected;
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        backgroundColor: palette.background,
        appBar: AppBar(
          title: Text(selected?.name ?? 'حلقات الحفظ'.tr(context.language)),
          backgroundColor: palette.background,
          foregroundColor: palette.text,
          leading: selected == null
              ? null
              : IconButton(
                  tooltip: 'كل الحلقات'.tr(context.language),
                  // سهم الرجوع باتجاه لغة الواجهة: في العربية
                  // يشير يمينًا كبقية الصفحات، لا يسارًا ثابتًا.
                  icon: Icon(context.language.backArrow),
                  onPressed: () => setState(() => _selectedCircleId = null),
                ),
        ),
        // حالة فارغة: فعل رئيسي واحد داخلها، لا زر عائم مكرر.
        floatingActionButton:
            state == null || (selected == null && state.circles.isEmpty)
            ? null
            : FloatingActionButton.extended(
                onPressed: () => _guarded(
                  selected == null ? _createCircle : () => _addMember(selected),
                ),
                icon: const Icon(Icons.add),
                label: Text(
                  selected == null
                      ? 'حلقة جديدة'.tr(context.language)
                      : 'عضو جديد'.tr(context.language),
                ),
              ),
        body: _loadFailed
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'تعذّرت قراءة حالة البيانات المحلية على هذا الجهاز.'.tr(
                          context.language,
                        ),
                        key: const Key('circles-load-error'),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: DsSpacing.lg),
                      FilledButton(
                        key: const Key('circles-retry'),
                        onPressed: _load,
                        child: Text('إعادة المحاولة'.tr(context.language)),
                      ),
                    ],
                  ),
                ),
              )
            : state == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                children: [
                  if (_noticeTemplate != null) ...[
                    Card(
                      color: palette.surface,
                      child: Padding(
                        padding: const EdgeInsets.all(DsSpacing.md),
                        child: Text(
                          _noticeTemplate!.trf(context.language, _noticeArgs),
                          style: TextStyle(color: palette.text),
                        ),
                      ),
                    ),
                    const SizedBox(height: DsSpacing.md),
                  ],
                  // الضروري مرة في الجلسة بدل جدار شرح ثابت قبل
                  // قائمة الحلقات (الفعل الرئيسي).
                  SessionTipCard(
                    id: 'circles-local',
                    icon: Icons.groups_outlined,
                    text: 'الحلقات محلية على هذا الجهاز فقط حاليًا: بلا حسابات ولا دعوات ولا مزامنة بين الأجهزة، والمشرف يسجّل إنجاز كل عضو يدويًا هنا.'
                        .tr(context.language),
                  ),
                  if (selected == null)
                    ..._circleList(palette, state)
                  else
                    ..._circleDetail(palette, selected),
                ],
              ),
      ),
    );
  }

  List<Widget> _circleList(CirclesPalette palette, CirclesState state) {
    if (state.circles.isEmpty) {
      return [
        const SizedBox(height: 48),
        Icon(Icons.groups_outlined, size: 56, color: palette.muted),
        const SizedBox(height: DsSpacing.lg),
        Text(
          'لا حلقات بعد. أنشئ أول حلقة بزر «حلقة جديدة».'.tr(context.language),
          textAlign: TextAlign.center,
          style: TextStyle(color: palette.muted, height: 1.6),
        ),
        const SizedBox(height: DsSpacing.xl),
        Center(
          child: FilledButton.icon(
            onPressed: () => _guarded(_createCircle),
            icon: const Icon(Icons.add),
            label: Text('حلقة جديدة'.tr(context.language)),
          ),
        ),
      ];
    }
    return [
      for (final circle in state.circles) ...[
        Card(
          color: palette.surface,
          child: ListTile(
            title: Text(circle.name),
            subtitle: Text(
              '{0} عضو — ورد جماعي: {1}\nتقدم اليوم: {2} من {3} آية'.trf(
                context.language,
                [
                  circle.members.length,
                  circle.schedule.summaryFor(context.language),
                  circle.progressOn(_today).doneAyahs,
                  circle.progressOn(_today).targetAyahs,
                ],
              ),
            ),
            isThreeLine: true,
            trailing: Icon(context.language.forwardChevron),
            onTap: () => setState(() => _selectedCircleId = circle.id),
          ),
        ),
        const SizedBox(height: DsSpacing.sm),
      ],
    ];
  }

  List<Widget> _circleDetail(CirclesPalette palette, Circle circle) {
    final todayProgress = circle.progressOn(_today);
    final weekStart = _today.subtract(const Duration(days: 6));
    final weekProgress = circle.groupProgress(weekStart, _today);
    final memberProgress = circle.memberProgress(weekStart, _today);
    final scheduledToday = circle.schedule.isScheduledOn(_today);

    Widget progressCard(String title, CircleGroupProgress progress) {
      final percent = (progress.fraction * 100).round();
      return Card(
        color: palette.surface,
        child: Padding(
          padding: const EdgeInsets.all(DsSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: DsSpacing.sm),
              LinearProgressIndicator(
                value: progress.fraction,
                color: palette.primary,
              ),
              const SizedBox(height: DsSpacing.sm),
              Text(
                '{0} من {1} آية ({2}٪) — أتمّ الورد {3} من {4} تسجيلًا متوقعًا'
                    .trf(context.language, [
                      progress.doneAyahs,
                      progress.targetAyahs,
                      percent,
                      progress.completedCheckIns,
                      progress.expectedCheckIns,
                    ]),
              ),
            ],
          ),
        ),
      );
    }

    return [
      Text(
        'جدول الورد الجماعي: {0}'.trf(context.language, [
          circle.schedule.summaryFor(context.language),
        ]),
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      if (!scheduledToday)
        Text(
          'اليوم ليس من أيام الورد المجدولة لهذه الحلقة.'.tr(context.language),
        ),
      const SizedBox(height: DsSpacing.md),
      progressCard('تقدم الحلقة اليوم'.tr(context.language), todayProgress),
      const SizedBox(height: DsSpacing.sm),
      progressCard('تقدم الحلقة آخر ٧ أيام'.tr(context.language), weekProgress),
      const SizedBox(height: DsSpacing.lg),
      Row(
        children: [
          Expanded(
            child: Text(
              'الأعضاء وإنجاز اليوم'.tr(context.language),
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          TextButton.icon(
            onPressed: () => _guarded(() async {
              final schedule = await _scheduleDialog(
                title: 'تعديل جدول الورد'.tr(context.language),
                initial: circle.schedule,
              );
              if (schedule == null || !mounted) return;
              circle.updateSchedule(schedule);
              await _persist('حُدّث جدول الورد الجماعي.');
            }),
            icon: const Icon(Icons.schedule),
            label: Text('الجدول'.tr(context.language)),
          ),
        ],
      ),
      for (final member in circle.members)
        Card(
          color: palette.surface,
          child: ListTile(
            title: Text(member.name),
            subtitle: Text(
              '{0} — اليوم: {1} من {2} آية'.trf(context.language, [
                member.role.labelFor(context.language),
                circle.checkInFor(member.id, _today)?.ayahsDone ?? 0,
                circle.schedule.ayahsPerDay,
              ]),
            ),
            trailing: Wrap(
              spacing: DsSpacing.xs,
              children: [
                IconButton(
                  tooltip: 'أنجز الورد كاملًا'.tr(context.language),
                  icon: const Icon(Icons.check_circle_outline),
                  onPressed: () => _guarded(() async {
                    if (!circle.completeWird(member.id, _today)) {
                      if (mounted) {
                        setState(() {
                          _noticeTemplate =
                              'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.';
                          _noticeArgs = const [];
                        });
                      }
                      return;
                    }
                    await _persist('أتمّ {0} ورد اليوم.', [member.name]);
                  }),
                ),
                IconButton(
                  tooltip: 'تسجيل إنجاز جزئي'.tr(context.language),
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _guarded(() => _editCheckIn(circle, member)),
                ),
                PopupMenuButton<String>(
                  tooltip: 'خيارات العضو'.tr(context.language),
                  onSelected: (action) => _guarded(() async {
                    if (action == 'role') {
                      final next = member.role == CircleRole.supervisor
                          ? CircleRole.member
                          : CircleRole.supervisor;
                      if (circle.setRole(member.id, next)) {
                        await _persist('أصبح {0} {1}ًا في الحلقة.', [
                          member.name,
                          (AppLanguage l) => next.labelFor(l),
                        ]);
                      } else if (mounted) {
                        setState(() {
                          _noticeTemplate = 'لا يمكن ترك الحلقة بلا مشرف.';
                          _noticeArgs = const [];
                        });
                      }
                    } else if (action == 'remove') {
                      final confirmed = await _confirm(
                        'حذف العضو؟'.tr(context.language),
                        'سيُحذف {0} وتسجيلات إنجازه من الحلقة.'.trf(
                          context.language,
                          [member.name],
                        ),
                      );
                      if (!confirmed || !mounted) return;
                      if (circle.removeMember(member.id)) {
                        await _persist('حُذف {0} من الحلقة.', [member.name]);
                      } else if (mounted) {
                        setState(() {
                          _noticeTemplate = 'المشرف الوحيد لا يُحذف؛ احذف الحلقة كلها بدلًا من ذلك.';
                          _noticeArgs = const [];
                        });
                      }
                    }
                  }),
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'role',
                      child: Text(
                        member.role == CircleRole.supervisor
                            ? 'جعله عضوًا'.tr(context.language)
                            : 'جعله مشرفًا'.tr(context.language),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'remove',
                      child: Text('حذف العضو'.tr(context.language)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      const SizedBox(height: DsSpacing.lg),
      Text(
        'تقدم الأعضاء آخر ٧ أيام'.tr(context.language),
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
      ),
      const SizedBox(height: DsSpacing.sm),
      // تقدم كل عضو بترتيب الأسماء، بلا أرقام مراكز ولا صدارة:
      // الورد الجماعي تشجيع متبادل لا ترتيب محرج.
      for (final progress in memberProgress)
        ListTile(
          dense: true,
          leading: const CircleAvatar(child: Icon(Icons.person_outline)),
          title: Text(progress.member.name),
          subtitle: Text(
            '{0} من {1} آية — أتمّ الورد {2} يومًا'.trf(context.language, [
              progress.doneAyahs,
              progress.targetAyahs,
              progress.daysCompleted,
            ]),
          ),
        ),
      const SizedBox(height: DsSpacing.lg),
      OutlinedButton.icon(
        onPressed: () => _guarded(() async {
          final confirmed = await _confirm(
            'حذف الحلقة؟'.tr(context.language),
            'ستُحذف «{0}» وأعضاؤها وتسجيلاتها من هذا الجهاز.'.trf(
              context.language,
              [circle.name],
            ),
          );
          if (!confirmed || !mounted) return;
          if (!_state!.removeCircle(circle.id)) return;
          _selectedCircleId = null;
          await _persist('حُذفت الحلقة.');
        }),
        icon: const Icon(Icons.delete_outline),
        label: Text('حذف الحلقة'.tr(context.language)),
      ),
    ];
  }
}
