/// صفحة «المتطوعون والجلسات المحلية» في «إصغاء» — جدولة وحجز وإشراف محليًا.
///
/// حدود معلنة في الواجهة نفسها:
/// - لا بث فعلي بعد: لا صوت ولا فيديو، وزر الدخول معطّل حتى يصل
///   خادم بث WebRTC. ما يعمل هنا هو الجدولة والحجز وغرفة الانتظار
///   (حالاتها من الوقت) والإشراف المحلي والبلاغات المحلية.
/// - البلاغات والحظر محليان على هذا الجهاز ولا يُرسلان لأي جهة بعد.
/// - اعتماد الشيخ لا يُمنح ذاتيًا من هذه الصفحة: إضافة ملف شيخ تبدأ
///   «غير موثق بعد» ولا يستطيع الجدولة حتى تسجل لجنة الاعتماد
///   فحوصاته (تصل من الخادم لاحقًا). الشارة تعرض ما ثبت فقط.
/// - القاصر لا يُحجز إلا بولي أمر حاضر وموافق وشيخ موثق بالكامل
///   وجلسة غير خاصة؛ التسجيل بموافقة الجميع فقط (ولي القاصر عنه).
///
/// الربط لاحقًا من VolunteerHubPage في main.dart: `const VolunteersPage()`،
/// أو مرّر [palette] مبنية من Palette التطبيق كما في صفحات العائلة/الأطفال.
library;

import 'package:material_ui/material_ui.dart';

import 'volunteers.dart';
import 'i18n.dart';

/// ألوان بسيطة تُبنى من Palette التطبيق عند الربط، وإلا من ثيم Material.
class VolunteersPalette {
  const VolunteersPalette({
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

class VolunteersPage extends StatefulWidget {
  const VolunteersPage({super.key, this.palette, this.store, this.now});

  final VolunteersPalette? palette;

  /// قابل للحقن في الاختبارات؛ الافتراضي JSON محلي.
  final VolunteersStore? store;

  /// ساعة قابلة للحقن في الاختبارات.
  final DateTime Function()? now;

  @override
  State<VolunteersPage> createState() => _VolunteersPageState();
}

/// أرقام عربية (٠-٩) ومشرقية (۰-۹) مقبولة كاللاتينية في الحقول
/// الرقمية، كما في صفحة الحلقات؛ لوحة مفاتيح عربية لا تُرفض صامتة.
// رفض لا حذف: لصق «2.5» في حقل سعة/عمر صحيح كان يصير «25».
final _localizedDigitsFormatter = RejectDisallowedInputFormatter(
  RegExp(r'[0-9\u0660-\u0669\u06F0-\u06F9]'),
);

class _VolunteersPageState extends State<VolunteersPage> {
  late final VolunteersStore _store =
      widget.store ?? SharedPrefsVolunteersStore();
  VolunteersState? _state;
  bool _loadFailed = false;
  String? _noticeTemplate;
  List<Object?> _noticeArgs = const [];

  /// حارس إجراءات: نقرة مزدوجة على زر يفتح حوارًا/منتقيًا أو
  /// ينفّذ تعديلًا كانت تفتح حوارين متراكبين أو تكرر الإجراء
  /// وخطأه فوق نجاح الأول، كما أُصلح في صفحة الحلقات.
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

  final _sheikhNameController = TextEditingController();
  final _titleController = TextEditingController();
  final _capacityController = TextEditingController(text: '10');
  final _durationController = TextEditingController(text: '45');
  String? _selectedSheikhId;
  SessionAudience _audience = SessionAudience.adults;
  bool _recordingRequested = false;
  DateTime? _startsAt;

  DateTime _now() => widget.now?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _startsAt = _now().add(const Duration(days: 1));
    _load();
  }

  @override
  void dispose() {
    _sheikhNameController.dispose();
    _titleController.dispose();
    _capacityController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final state = await _store.load();
      if (!mounted) return;
      setState(() {
        _state = state;
        _loadFailed = false;
      });
    } catch (_) {
      // فشل التحميل حالة خطأ صريحة مع إعادة محاولة، لا دوران لا نهائي
      // ولا حالة فارغة توهم بأن البيانات حُذفت.
      if (!mounted) return;
      setState(() => _loadFailed = true);
    }
  }

  /// يعيد false عند فشل الحفظ حتى لا تعرض الصفحات نجاحًا لم يُحفظ.
  Future<bool> _persist([
    String? notice,
    List<Object?> noticeArgs = const [],
  ]) async {
    final state = _state;
    if (state == null) return false;
    try {
      await _store.save(state);
    } catch (_) {
      if (!mounted) return false;
      const template =
          'تعذّر الحفظ على هذا الجهاز؛ التغيير ظاهر الآن لكنه قد لا يبقى بعد إغلاق التطبيق.';
      setState(() {
        _noticeTemplate = template;
        _noticeArgs = const [];
      });
      _snack(template.tr(context.language));
      return false;
    }
    if (!mounted) return true;
    setState(() {
      _noticeTemplate = notice;
      _noticeArgs = noticeArgs;
    });
    if (notice != null) _snack(notice.trf(context.language, noticeArgs));
    return true;
  }

  void _showError(Object error) {
    final template = error is VolunteersException
        ? error.arabicMessage
        : 'حدث خطأ غير متوقع.';
    setState(() {
      _noticeTemplate = template;
      _noticeArgs = const [];
    });
    _snack(template.tr(context.language));
  }

  /// الإشعار أعلى القائمة قد لا يُرى ممن يعمل أسفلها؛ SnackBar يصل إليه.
  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  VolunteersPalette _palette(BuildContext context) {
    if (widget.palette != null) return widget.palette!;
    final scheme = Theme.of(context).colorScheme;
    return VolunteersPalette(
      background: scheme.surface,
      surface: scheme.surfaceContainerHighest,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }

  String _formatTime(DateTime time) {
    final local = time.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    // أرقام لغة الواجهة (مشرقية عربيًا) كبقية الشاشات؛ النص
    // الجاهز يمرّ حرفيًا فلا يُوطَّن تلقائيًا.
    return context.language.digits(
      '${local.year}/${two(local.month)}/${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}',
    );
  }

  Future<void> _pickStart() => _guarded(_pickStartInner);

  Future<void> _pickStartInner() async {
    final now = _now();
    final firstDate = DateTime(now.year, now.month, now.day);
    final lastDate = DateTime(now.year, now.month, now.day + 365);
    var current = _startsAt ?? now.add(const Duration(days: 1));
    // الصفحة حية في الدرج: يوم البدء المختار قد يصير ماضيًا
    // (أو يتجاوز الأفق) قبل فتح المنتقي، وinitialDate خارجه
    // ينهار بتأكيد المنتقي. يُحصَر داخل النطاق بوقته كما هو.
    final currentDay = DateTime(current.year, current.month, current.day);
    if (currentDay.isBefore(firstDate)) {
      current = DateTime(
        firstDate.year,
        firstDate.month,
        firstDate.day,
        current.hour,
        current.minute,
      );
    } else if (currentDay.isAfter(lastDate)) {
      current = DateTime(
        lastDate.year,
        lastDate.month,
        lastDate.day,
        current.hour,
        current.minute,
      );
    }
    final date = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (time == null || !mounted) return;
    setState(
      () => _startsAt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  Future<void> _addSheikh() => _guarded(_addSheikhInner);

  Future<void> _addSheikhInner() async {
    final state = _state;
    if (state == null) return;
    try {
      state.addSheikh(displayName: _sheikhNameController.text);
      _sheikhNameController.clear();
      await _persist(
        'أُضيف الملف الشخصي للشيخ «غير موثق بعد». الاعتماد تسجله اللجنة، ولا يستطيع الجدولة قبل توثيق الهوية على الأقل.',
      );
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _schedule() => _guarded(_scheduleInner);

  Future<void> _scheduleInner() async {
    final state = _state;
    if (state == null) return;
    final eligible = state.sheikhs.where((s) => s.canSchedule).toList();
    final sheikhId =
        _selectedSheikhId ?? (eligible.isEmpty ? null : eligible.first.id);
    if (sheikhId == null) {
      setState(() {
        _noticeTemplate =
            'لا شيخ مؤهل للجدولة بعد: يلزم توثيق هوية على الأقل من اللجنة.';
        _noticeArgs = const [];
      });
      return;
    }
    try {
      final session = state.scheduleSession(
        sheikhId: sheikhId,
        title: _titleController.text,
        startsAt: _startsAt ?? _now().add(const Duration(days: 1)),
        durationMinutes: parseLocalizedInt(_durationController.text) ?? 0,
        capacity: parseLocalizedInt(_capacityController.text) ?? 0,
        audience: _audience,
        recordingRequested: _recordingRequested,
        now: _now(),
      );
      _titleController.clear();
      await _persist('جُدولت «{0}» محليًا. لا بث فعلي حتى يصل خادم WebRTC.', [
        session.title,
      ]);
    } catch (e) {
      _showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _palette(context);
    final state = _state;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        title: Text('المتطوعون والجلسات المحلية'.tr(context.language)),
      ),
      body: _loadFailed
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'تعذّر تحميل بيانات المتطوعين المحلية. لم تُحذف بياناتك؛ أعد المحاولة.'
                          .tr(context.language),
                      key: const Key('volunteers-load-error'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: p.text, height: 1.7),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      key: const Key('volunteers-retry'),
                      onPressed: _load,
                      child: Text('إعادة المحاولة'.tr(context.language)),
                    ),
                  ],
                ),
              ),
            )
          : state == null
          ? const Center(child: CircularProgressIndicator())
          : Directionality(
              textDirection: context.language.textDirection,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _card(
                    p,
                    child: Text(
                      'جدولة وحجز وإشراف على هذا الجهاز فقط. لا بث صوت أو فيديو بعد — الدخول الفعلي ينتظر خادم بث WebRTC، والبلاغات والحظر محليان ولا يُرسلان لأي جهة بعد.'
                          .tr(context.language),
                      style: TextStyle(color: p.muted, height: 1.7),
                    ),
                  ),
                  if (_noticeTemplate != null) ...[
                    const SizedBox(height: 12),
                    _card(
                      p,
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _noticeTemplate!.trf(context.language, _noticeArgs),
                          key: const Key('volunteers-notice'),
                          style: TextStyle(color: p.text, height: 1.6),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  _sectionTitle(
                    p,
                    'الشيوخ وشارات الاعتماد'.tr(context.language),
                  ),
                  if (state.sheikhs.isEmpty)
                    _emptyText(
                      p,
                      'لا ملفات شخصية للشيوخ بعد.'.tr(context.language),
                    ),
                  for (final sheikh in state.sheikhs) ...[
                    _card(
                      p,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                sheikh.isFullyVerified
                                    ? Icons.verified
                                    : Icons.person_outline,
                                color: sheikh.revoked
                                    ? Theme.of(context).colorScheme.error
                                    : p.accent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  sheikh.displayName,
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: p.text,
                                  ),
                                ),
                              ),
                              Chip(
                                label: Text(
                                  sheikh.badgeLabelFor(context.language),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            sheikh.badgeDetailFor(context.language),
                            style: TextStyle(color: p.muted, height: 1.6),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _sheikhNameController,
                          decoration: InputDecoration(
                            labelText: 'اسم شيخ متطوع جديد'.tr(
                              context.language,
                            ),
                            helperText: 'يبدأ غير موثق؛ الاعتماد من اللجنة'.tr(
                              context.language,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton(
                        onPressed: _addSheikh,
                        child: Text('إضافة ملف شخصي'.tr(context.language)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  _sectionTitle(p, 'جدولة جلسة'.tr(context.language)),
                  Builder(
                    builder: (context) {
                      final eligible = state.sheikhs
                          .where((s) => s.canSchedule)
                          .toList();
                      if (eligible.isEmpty) {
                        return _emptyText(
                          p,
                          'لا شيخ مؤهل للجدولة بعد: يلزم توثيق هوية على الأقل، وجلسات القاصرين والنساء للموثقين بالكامل فقط.'
                              .tr(context.language),
                        );
                      }
                      final selected =
                          eligible.any((s) => s.id == _selectedSheikhId)
                          ? _selectedSheikhId
                          : eligible.first.id;
                      return DropdownButtonFormField<String>(
                        key: const Key('schedule-sheikh'),
                        initialValue: selected,
                        decoration: InputDecoration(
                          labelText: 'الشيخ'.tr(context.language),
                        ),
                        items: [
                          for (final s in eligible)
                            DropdownMenuItem(
                              value: s.id,
                              child: Text(
                                '${s.displayName} — ${s.badgeLabelFor(context.language)}',
                              ),
                            ),
                        ],
                        onChanged: (v) => setState(() => _selectedSheikhId = v),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _titleController,
                    decoration: InputDecoration(
                      labelText: 'عنوان الجلسة'.tr(context.language),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'البدء: {0}'.trf(context.language, [
                            _formatTime(_startsAt ?? _now()),
                          ]),
                          style: TextStyle(color: p.text),
                        ),
                      ),
                      OutlinedButton(
                        onPressed: _pickStart,
                        child: Text('اختيار الوقت'.tr(context.language)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _durationController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [_localizedDigitsFormatter],
                          decoration: InputDecoration(
                            labelText: 'المدة بالدقائق (١٠–١٨٠)'.tr(
                              context.language,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _capacityController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [_localizedDigitsFormatter],
                          decoration: InputDecoration(
                            labelText: 'السعة القصوى للمقاعد'.tr(
                              context.language,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<SessionAudience>(
                    key: const Key('schedule-audience'),
                    initialValue: _audience,
                    decoration: InputDecoration(
                      labelText: 'الجمهور'.tr(context.language),
                    ),
                    items: [
                      for (final a in SessionAudience.values)
                        DropdownMenuItem(
                          value: a,
                          child: Text(a.labelFor(context.language)),
                        ),
                    ],
                    onChanged: (v) =>
                        setState(() => _audience = v ?? _audience),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('طلب تسجيل الجلسة'.tr(context.language)),
                    subtitle: Text(
                      'لا يبدأ أي تسجيل إلا بموافقة كل مشارك مؤكد (ولي القاصر عنه)، ولا تسجيل فعلي في هذه الطبقة.'
                          .tr(context.language),
                    ),
                    value: _recordingRequested,
                    onChanged: (v) => setState(() => _recordingRequested = v),
                  ),
                  FilledButton.icon(
                    key: const Key('schedule-submit'),
                    onPressed: _schedule,
                    icon: const Icon(Icons.event_available_outlined),
                    label: Text('جدولة محليًا'.tr(context.language)),
                  ),
                  const SizedBox(height: 24),
                  _sectionTitle(
                    p,
                    'الجلسات وغرف الانتظار'.tr(context.language),
                  ),
                  if (state.sessions.isEmpty)
                    _emptyText(p, 'لا جلسات مجدولة بعد.'.tr(context.language)),
                  for (final session in state.sortedSessions) ...[
                    _sessionCard(p, state, session),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 14),
                  _sectionTitle(
                    p,
                    'بلاغات الإساءة المحلية'.tr(context.language),
                  ),
                  _emptyText(
                    p,
                    'البلاغات محفوظة على هذا الجهاز فقط ولا تصل أي جهة بعد؛ حالات المراجعة هنا لتنظيمها حتى يصل الخادم.'
                        .tr(context.language),
                  ),
                  if (state.reports.isEmpty)
                    _emptyText(p, 'لا بلاغات بعد.'.tr(context.language)),
                  for (final report in state.reports.reversed) ...[
                    _reportCard(p, state, report),
                    const SizedBox(height: 10),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _sectionTitle(VolunteersPalette p, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w800,
        color: p.text,
      ),
    ),
  );

  Widget _emptyText(VolunteersPalette p, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(text, style: TextStyle(color: p.muted, height: 1.6)),
  );

  Widget _card(VolunteersPalette p, {required Widget child}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: p.surface,
      borderRadius: BorderRadius.circular(20),
    ),
    child: child,
  );

  Widget _sessionCard(
    VolunteersPalette p,
    VolunteersState state,
    LiveSession session,
  ) {
    final sheikh = state.sheikhById(session.sheikhId);
    final phase = session.phaseAt(_now());
    final confirmed = state.confirmedCount(session.id);
    final waiting = state.waitlistCount(session.id);
    return _card(
      p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  session.title,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: p.text,
                  ),
                ),
              ),
              Chip(
                key: Key('phase-${session.id}'),
                label: Text(phase.labelFor(context.language)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '{0} — {1}\n{2} · {3}\nالمقاعد المؤكدة {4}/{5}{6}{7}'.trf(
              context.language,
              [
                sheikh?.displayName ?? 'شيخ غير معروف'.tr(context.language),
                sheikh?.badgeLabelFor(context.language) ?? '',
                _formatTime(session.startsAt),
                session.audience.labelFor(context.language),
                confirmed,
                session.capacity,
                waiting > 0
                    ? ' · قائمة الانتظار {0}'.trf(context.language, [waiting])
                    : '',
                session.recordingRequested
                    ? '\nالتسجيل مطلوب — بموافقة الجميع فقط'.tr(
                        context.language,
                      )
                    : '',
              ],
            ),
            style: TextStyle(color: p.muted, height: 1.7),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                key: Key('open-session-${session.id}'),
                onPressed: () => _guarded(() async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => VolunteersSessionPage(
                        palette: p,
                        state: state,
                        sessionId: session.id,
                        now: widget.now,
                        onChanged: _persist,
                      ),
                    ),
                  );
                  if (mounted) setState(() {});
                }),
                child: Text('غرفة الانتظار والحجز'.tr(context.language)),
              ),
              if (!session.isCancelled && phase != RoomPhase.ended)
                OutlinedButton(
                  key: Key('cancel-session-${session.id}'),
                  onPressed: () => _guarded(() async {
                    try {
                      final affected = state.cancelSession(
                        session.id,
                        actorRole: ActorRole.hostSheikh,
                        actorId: session.sheikhId,
                        now: _now(),
                      );
                      await _persist(
                        'أُلغيت الجلسة محليًا وأُلغي {0} حجز نشط.',
                        [affected],
                      );
                    } catch (e) {
                      _showError(e);
                    }
                  }),
                  child: Text('إلغاء الجلسة'.tr(context.language)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _reportCard(
    VolunteersPalette p,
    VolunteersState state,
    AbuseReport report,
  ) {
    return _card(
      p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  report.category.labelFor(context.language),
                  style: TextStyle(fontWeight: FontWeight.w800, color: p.text),
                ),
              ),
              Chip(label: Text(report.status.labelFor(context.language))),
            ],
          ),
          const SizedBox(height: 6),
          Text(report.details, style: TextStyle(color: p.muted, height: 1.6)),
          if (report.reviewerNote != null)
            Text(
              'ملاحظة المراجعة: {0}'.trf(context.language, [
                report.reviewerNote,
              ]),
              style: TextStyle(color: p.muted, height: 1.6),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              if (report.status == ReportStatus.newReport)
                OutlinedButton(
                  key: Key('report-review-${report.id}'),
                  onPressed: () => _guarded(() async {
                    try {
                      state.reviewReport(
                        report.id,
                        to: ReportStatus.underReview,
                        now: _now(),
                      );
                      await _persist('البلاغ الآن قيد المراجعة محليًا.');
                    } catch (e) {
                      _showError(e);
                    }
                  }),
                  child: Text('بدء المراجعة'.tr(context.language)),
                ),
              if (report.status == ReportStatus.underReview) ...[
                OutlinedButton(
                  key: Key('report-action-${report.id}'),
                  onPressed: () => _closeReport(state, report, true),
                  child: Text('اتخاذ إجراء'.tr(context.language)),
                ),
                OutlinedButton(
                  key: Key('report-dismiss-${report.id}'),
                  onPressed: () => _closeReport(state, report, false),
                  child: Text('رفض بعد المراجعة'.tr(context.language)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _closeReport(
    VolunteersState state,
    AbuseReport report,
    bool actionTaken,
  ) => _guarded(() => _closeReportInner(state, report, actionTaken));

  Future<void> _closeReportInner(
    VolunteersState state,
    AbuseReport report,
    bool actionTaken,
  ) async {
    final controller = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: context.language.textDirection,
        child: AlertDialog(
          title: Text('ملاحظة المراجعة'.tr(context.language)),
          content: TextField(
            controller: controller,
            decoration: InputDecoration(
              labelText: 'ما الذي حدث؟ (إلزامي للإغلاق)'.tr(context.language),
            ),
            maxLines: 3,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('تراجع'.tr(context.language)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text),
              child: Text('إغلاق البلاغ'.tr(context.language)),
            ),
          ],
        ),
      ),
    );
    if (note == null) return;
    try {
      state.reviewReport(
        report.id,
        to: actionTaken ? ReportStatus.actionTaken : ReportStatus.dismissed,
        note: note,
        now: _now(),
      );
      await _persist('أُغلق البلاغ محليًا بملاحظة مراجعة.');
    } catch (e) {
      _showError(e);
    }
  }
}

/// غرفة انتظار جلسة واحدة: حجز، مشاركون، إشراف محلي، موافقة تسجيل.
/// زر الدخول للبث معطّل صراحة حتى يصل خادم WebRTC.
class VolunteersSessionPage extends StatefulWidget {
  const VolunteersSessionPage({
    super.key,
    required this.palette,
    required this.state,
    required this.sessionId,
    required this.onChanged,
    this.now,
  });

  final VolunteersPalette palette;
  final VolunteersState state;
  final String sessionId;
  final Future<bool> Function([String? notice]) onChanged;
  final DateTime Function()? now;

  @override
  State<VolunteersSessionPage> createState() => _VolunteersSessionPageState();
}

class _VolunteersSessionPageState extends State<VolunteersSessionPage> {
  String? _noticeTemplate;
  List<Object?> _noticeArgs = const [];

  /// حارس إجراءات كنظيره في الصفحة الأم: نقرة مزدوجة لا تكرر
  /// حجزًا ولا تفتح حوارَي إشراف/بلاغ متراكبين.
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

  final _nameController = TextEditingController();
  final _ageController = TextEditingController();
  final _guardianController = TextEditingController();
  final _guardianAgeController = TextEditingController();
  bool _isMinor = false;
  bool _guardianPresent = false;
  bool _recordingConsent = false;

  DateTime _now() => widget.now?.call() ?? DateTime.now();

  /// قاصر فعليًا بالتصريح أو بالعمر المدخل، كما في منطق الحجز تمامًا:
  /// حقول الولي تظهر في الحالتين حتى لا يُرفض الحجز بلا طريق للإصلاح.
  bool get _effectiveMinor {
    final age = parseLocalizedInt(_ageController.text);
    return _isMinor || (age != null && age < 18);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _ageController.dispose();
    _guardianController.dispose();
    _guardianAgeController.dispose();
    super.dispose();
  }

  Future<void> _changed(
    String notice, [
    List<Object?> noticeArgs = const [],
  ]) async {
    final saved = await widget.onChanged();
    if (!mounted) return;
    if (!saved) {
      const template =
          'تعذّر الحفظ على هذا الجهاز؛ التغيير ظاهر الآن لكنه قد لا يبقى بعد إغلاق التطبيق.';
      setState(() {
        _noticeTemplate = template;
        _noticeArgs = const [];
      });
      _snack(template.tr(context.language));
      return;
    }
    setState(() {
      _noticeTemplate = notice;
      _noticeArgs = noticeArgs;
    });
    _snack(notice.trf(context.language, noticeArgs));
  }

  void _showError(Object error) {
    final template = error is VolunteersException
        ? error.arabicMessage
        : 'حدث خطأ غير متوقع.';
    setState(() {
      _noticeTemplate = template;
      _noticeArgs = const [];
    });
    _snack(template.tr(context.language));
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _book(LiveSession session) =>
      _guarded(() => _bookInner(session));

  Future<void> _bookInner(LiveSession session) async {
    final name = _nameController.text.trim();
    try {
      final booking = widget.state.bookSeat(
        sessionId: session.id,
        // معرّف محلي مؤقت من الاسم المُطبَّع (مسافات موحدة) حتى لا
        // يُتجاوز الحظر/الإخراج/منع التكرار بمسافة زائدة، وبنطاق
        // participant حتى لا يصطدم باسم مثل «me» بمعرّف المُبلِّغ.
        // الحسابات الحقيقية مع الخادم.
        // الاسم المنظّف نفسه الذي سيُخزَّن: حرف اتجاه/خفاء في
        // الاسم لا يصنع معرّفًا ثانيًا يتجاوز الحظر والإخراج.
        participantId:
            'local:participant:${cleanVolunteersText(name).toLowerCase()}',
        displayName: name,
        declaredMinor: _isMinor,
        ageYears: parseLocalizedInt(_ageController.text),
        guardianName: _guardianController.text,
        guardianAgeYears: parseLocalizedInt(_guardianAgeController.text),
        guardianPresent: _guardianPresent,
        guardianConsentsToAttend: _guardianPresent,
        recordingConsent: _recordingConsent,
        recordingConsentByGuardian: _effectiveMinor && _guardianPresent,
        now: _now(),
      );
      final position = widget.state.waitlistPosition(booking.id);
      await _changed(
        booking.status == BookingStatus.confirmed
            ? 'حُجز مقعد مؤكد لـ{0} محليًا.'
            : 'المقاعد ممتلئة: {0} في قائمة الانتظار رقم {1}.',
        booking.status == BookingStatus.confirmed
            ? [booking.displayName]
            : [booking.displayName, position],
      );
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _moderate(
    LiveSession session,
    Booking booking,
    ModerationAction action,
  ) => _guarded(() => _moderateInner(session, booking, action));

  Future<void> _moderateInner(
    LiveSession session,
    Booking booking,
    ModerationAction action,
  ) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: context.language.textDirection,
        child: AlertDialog(
          title: Text(
            '${action.labelFor(context.language)}: ${booking.displayName}',
          ),
          content: TextField(
            controller: controller,
            decoration: InputDecoration(
              labelText: 'سبب الإجراء (يُسجل محليًا)'.tr(context.language),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('تراجع'.tr(context.language)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text),
              child: Text('تنفيذ'.tr(context.language)),
            ),
          ],
        ),
      ),
    );
    if (reason == null) return;
    try {
      final promoted = widget.state.moderate(
        sessionId: session.id,
        participantId: booking.participantId,
        action: action,
        actorRole: ActorRole.hostSheikh,
        actorId: session.sheikhId,
        reason: reason,
        now: _now(),
      );
      await _changed('نُفذ «{0}» محليًا{1}.', [
        (AppLanguage l) => action.labelFor(l),
        promoted == null
            ? ''
            : (AppLanguage l) =>
                  ' ورُقّي {0} من الانتظار'.trf(l, [promoted.displayName]),
      ]);
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _report(LiveSession session, Booking booking) =>
      _guarded(() => _reportInner(session, booking));

  Future<void> _reportInner(LiveSession session, Booking booking) async {
    final controller = TextEditingController();
    var category = ReportCategory.harassment;
    final result = await showDialog<(ReportCategory, String)>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: context.language.textDirection,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(
              'بلاغ عن {0}'.trf(context.language, [booking.displayName]),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'البلاغ يُحفظ على هذا الجهاز فقط ولا يصل أي جهة بعد.'.tr(
                    context.language,
                  ),
                ),
                DropdownButtonFormField<ReportCategory>(
                  initialValue: category,
                  decoration: InputDecoration(
                    labelText: 'النوع'.tr(context.language),
                  ),
                  items: [
                    for (final c in ReportCategory.values)
                      DropdownMenuItem(
                        value: c,
                        child: Text(c.labelFor(context.language)),
                      ),
                  ],
                  onChanged: (v) =>
                      setDialogState(() => category = v ?? category),
                ),
                TextField(
                  controller: controller,
                  decoration: InputDecoration(
                    labelText: 'تفاصيل البلاغ (١٠ أحرف على الأقل)'.tr(
                      context.language,
                    ),
                  ),
                  maxLines: 3,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text('تراجع'.tr(context.language)),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.of(dialogContext)
                        .pop((category, controller.text)),
                child: Text('حفظ البلاغ محليًا'.tr(context.language)),
              ),
            ],
          ),
        ),
      ),
    );
    if (result == null) return;
    try {
      widget.state.fileReport(
        sessionId: session.id,
        reporterId: 'local:reporter',
        reportedId: booking.participantId,
        category: result.$1,
        details: result.$2,
        now: _now(),
      );
      await _changed('حُفظ البلاغ محليًا بحالة «جديد».');
    } catch (e) {
      _showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final state = widget.state;
    final session = state.sessionById(widget.sessionId);
    if (session == null) {
      return Scaffold(
        appBar: AppBar(title: Text('غرفة الانتظار'.tr(context.language))),
        body: Center(child: Text('الجلسة غير موجودة.'.tr(context.language))),
      );
    }
    final sheikh = state.sheikhById(session.sheikhId);
    final phase = session.phaseAt(_now());
    final confirmed = state.bookingsFor(
      session.id,
      status: BookingStatus.confirmed,
    );
    final waitlisted = state.bookingsFor(
      session.id,
      status: BookingStatus.waitlisted,
    );
    final missingConsents = state.missingRecordingConsents(session.id);
    // الحجز مغلق صراحة عند الإلغاء/الانتهاء/سحب الاعتماد: لا نموذج
    // يوحي بإمكان الحجز ثم يرفض عند الإرسال فقط.
    final bookingClosedReason = phase == RoomPhase.cancelled
        ? 'هذه الجلسة ملغاة.'
        : phase == RoomPhase.ended
        ? 'انتهت هذه الجلسة.'
        : (sheikh == null || sheikh.revoked)
        ? 'اعتماد هذا الشيخ مسحوب.'
        : null;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        title: Text('غرفة الانتظار'.tr(context.language)),
      ),
      body: Directionality(
        textDirection: context.language.textDirection,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              session.title,
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                color: p.text,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${sheikh?.displayName ?? ''} — ${sheikh?.badgeLabelFor(context.language) ?? ''}\n'
              '${sheikh?.badgeDetailFor(context.language) ?? ''}',
              style: TextStyle(color: p.muted, height: 1.7),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                Chip(label: Text(phase.labelFor(context.language))),
                Chip(
                  label: Text(
                    'المقاعد {0}/{1}'.trf(context.language, [
                      confirmed.length,
                      session.capacity,
                    ]),
                  ),
                ),
                if (waitlisted.isNotEmpty)
                  Chip(
                    label: Text(
                      'الانتظار {0}'.trf(context.language, [waitlisted.length]),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('join-live-disabled'),
              onPressed: null,
              icon: const Icon(Icons.live_tv_outlined),
              label: Text(
                'الدخول للبث — ينتظر خادم WebRTC'.tr(context.language),
              ),
            ),
            if (_noticeTemplate != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  _noticeTemplate!.trf(context.language, _noticeArgs),
                  key: const Key('session-notice'),
                  style: TextStyle(color: p.text, height: 1.6),
                ),
              ),
            ],
            const SizedBox(height: 20),
            if (bookingClosedReason != null)
              Text(
                bookingClosedReason.tr(context.language),
                key: const Key('booking-unavailable'),
                style: TextStyle(color: p.muted, height: 1.7),
              )
            else ...[
              Text(
                'حجز مقعد'.tr(context.language),
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: p.text,
                ),
              ),
              TextField(
                key: const Key('book-name'),
                controller: _nameController,
                decoration: InputDecoration(
                  labelText: 'اسم المشارك'.tr(context.language),
                ),
              ),
              TextField(
                key: const Key('book-age'),
                controller: _ageController,
                onChanged: (_) => setState(() {}),
                keyboardType: TextInputType.number,
                inputFormatters: [_localizedDigitsFormatter],
                decoration: InputDecoration(
                  labelText: 'العمر (إلزامي — أقل من ١٨ يعني قاصرًا)'.tr(
                    context.language,
                  ),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('المشارك قاصر'.tr(context.language)),
                subtitle: Text(
                  'يحتاج ولي أمر حاضرًا وشيخًا موثقًا بالكامل وجلسة غير خاصة.'
                      .tr(context.language),
                ),
                value: _isMinor,
                onChanged: (v) => setState(() => _isMinor = v),
              ),
              if (_effectiveMinor) ...[
                TextField(
                  key: const Key('book-guardian'),
                  controller: _guardianController,
                  decoration: InputDecoration(
                    labelText: 'اسم ولي الأمر الحاضر'.tr(context.language),
                  ),
                ),
                TextField(
                  key: const Key('book-guardian-age'),
                  controller: _guardianAgeController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [_localizedDigitsFormatter],
                  decoration: InputDecoration(
                    labelText: 'عمر ولي الأمر (إلزامي — يجب أن يكون بالغًا)'.tr(
                      context.language,
                    ),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'ولي الأمر حاضر وموافق على الحضور'.tr(context.language),
                  ),
                  value: _guardianPresent,
                  onChanged: (v) => setState(() => _guardianPresent = v),
                ),
              ],
              if (session.recordingRequested)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _effectiveMinor
                        ? 'ولي الأمر يوافق على التسجيل'.tr(context.language)
                        : 'أوافق على تسجيل الجلسة'.tr(context.language),
                  ),
                  subtitle: Text(
                    'الافتراضي الرفض، ورفض واحد يمنع التسجيل كله.'.tr(
                      context.language,
                    ),
                  ),
                  value: _recordingConsent,
                  onChanged: (v) => setState(() => _recordingConsent = v),
                ),
              FilledButton(
                key: const Key('book-submit'),
                onPressed: () => _book(session),
                child: Text('احجز محليًا'.tr(context.language)),
              ),
            ],
            const SizedBox(height: 20),
            Text(
              'المشاركون المؤكدون'.tr(context.language),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: p.text,
              ),
            ),
            if (confirmed.isEmpty)
              Text(
                'لا مشاركين بعد.'.tr(context.language),
                style: TextStyle(color: p.muted),
              ),
            for (final booking in confirmed) _bookingTile(p, session, booking),
            if (waitlisted.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                'قائمة الانتظار'.tr(context.language),
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: p.text,
                ),
              ),
              for (final booking in waitlisted)
                _bookingTile(p, session, booking),
            ],
            const SizedBox(height: 16),
            Text(
              session.recordingRequested
                  ? (state.canRecord(session.id, now: _now())
                        ? 'موافقة التسجيل مكتملة ووقت الجلسة الآن (لا تسجيل فعلي ولا بث في هذه الطبقة).'
                              .tr(context.language)
                        : 'التسجيل غير مؤهل: {0} مشارك مؤكد لم يوافق بعد{1}.'
                              .trf(context.language, [
                                missingConsents.length,
                                phase != RoomPhase.live
                                    ? ' ووقت الجلسة لم يبدأ أو انتهى'.tr(
                                        context.language,
                                      )
                                    : '',
                              ]))
                  : 'التسجيل غير مطلوب لهذه الجلسة.'.tr(context.language),
              style: TextStyle(color: p.muted, height: 1.7),
            ),
            const SizedBox(height: 8),
            Text(
              'أدوات الكتم والإخراج والحظر هنا إشراف محلي للتجربة؛ الخادم لاحقًا هو من يفرض الصلاحيات فعليًا. لا مراسلة خاصة بين الشيخ والمشاركين.'
                  .tr(context.language),
              style: TextStyle(color: p.muted, height: 1.7),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bookingTile(
    VolunteersPalette p,
    LiveSession session,
    Booking booking,
  ) {
    final state = widget.state;
    final position = state.waitlistPosition(booking.id);
    return Card(
      color: p.surface,
      child: ListTile(
        title: Text(
          '${booking.displayName}'
          '${booking.isMinor ? ' (قاصر — وليه {0})'.trf(context.language, [booking.guardianName]) : ''}'
          '${booking.muted ? ' — مكتوم'.tr(context.language) : ''}',
          style: TextStyle(color: p.text),
        ),
        subtitle: Text(
          position == null
              ? booking.status.labelFor(context.language)
              : 'قائمة الانتظار رقم {0}'.trf(context.language, [position]),
          style: TextStyle(color: p.muted),
        ),
        trailing: PopupMenuButton<String>(
          key: Key('booking-menu-${booking.id}'),
          tooltip: 'إجراءات المشارك'.tr(context.language),
          onSelected: (value) async {
            switch (value) {
              case 'cancel':
                try {
                  final promoted = state.cancelBooking(booking.id, now: _now());
                  await _changed('أُلغي حجز {0}{1}.', [
                    booking.displayName,
                    promoted == null
                        ? ''
                        : (AppLanguage l) =>
                              ' ورُقّي {0}'.trf(l, [promoted.displayName]),
                  ]);
                } catch (e) {
                  _showError(e);
                }
              case 'mute':
                await _moderate(
                  session,
                  booking,
                  booking.muted
                      ? ModerationAction.unmute
                      : ModerationAction.mute,
                );
              case 'kick':
                await _moderate(session, booking, ModerationAction.kick);
              case 'ban':
                await _moderate(session, booking, ModerationAction.ban);
              case 'report':
                await _report(session, booking);
              case 'withdraw-consent':
                try {
                  state.setRecordingConsent(booking.id, consent: false);
                  await _changed('سُحبت موافقة تسجيل {0}.', [
                    booking.displayName,
                  ]);
                } catch (e) {
                  _showError(e);
                }
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'cancel',
              child: Text('إلغاء الحجز'.tr(context.language)),
            ),
            PopupMenuItem(
              value: 'mute',
              child: Text(
                booking.muted
                    ? 'إلغاء الكتم'.tr(context.language)
                    : 'كتم'.tr(context.language),
              ),
            ),
            PopupMenuItem(
              value: 'kick',
              child: Text('إخراج'.tr(context.language)),
            ),
            PopupMenuItem(
              value: 'ban',
              child: Text('حظر محلي'.tr(context.language)),
            ),
            PopupMenuItem(
              value: 'report',
              child: Text('بلاغ إساءة'.tr(context.language)),
            ),
            // سحب موافقة التسجيل متاح دائمًا من الواجهة، لا عند
            // الحجز فقط؛ رفضٌ واحد يوقف أهلية التسجيل فورًا.
            if (session.recordingRequested && booking.recordingConsent)
              PopupMenuItem(
                value: 'withdraw-consent',
                child: Text('سحب موافقة التسجيل'.tr(context.language)),
              ),
          ],
        ),
      ),
    );
  }
}
