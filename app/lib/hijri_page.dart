/// واجهة التقويم الهجري عربيًا RTL: بطاقة مختصرة لقسم «العبادة»
/// ([HijriCard]) وصفحة كاملة ([HijriPage]) فيها تاريخ اليوم الهجري
/// الحسابي، المناسبة القادمة وعدّها، العدّ التنازلي لرمضان، قائمة
/// المناسبات القادمة، واقتراح ورد ختمة رمضاني.
///
/// الحساب كله في `hijri.dart` (حسابي مدني محلي بلا إنترنت)؛ وهنا
/// التنبيه ظاهر دائمًا: قد يفرق يومًا عن أم القرى وعن رؤية بلدك،
/// وبدايات رمضان والعيدين تثبت بالإعلان الرسمي لا بهذه الصفحة.
/// تصحيح الرؤية ±يوم يُحفظ محليًا على الجهاز (SharedPreferences)
/// حتى لا يعيد المستخدم ضبطه كل زيارة؛ لا يغادر الجهاز أبدًا.
///
/// الربط المقترح (يتركه المنسق، لا تعديل هنا على main.dart):
/// - في «العبادة»: `HijriCard(onTap: () => Navigator...push(HijriPage))`
///   فوق بطاقة مواقيت الصلاة أو تحتها.
/// - في درج «المجمع»: مدخل «التقويم الهجري» بأيقونة
///   `Icons.nightlight_round` يفتح `const HijriPage()`.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'hijri.dart';
import 'i18n.dart';
import 'session_tip.dart';
import 'design_system.dart';

/// ألوان بسيطة للويدجت، تُبنى من Palette التطبيق عند الربط،
/// وإن لم تُمرَّر أُخذت من ثيم Material الحالي (نفس أسلوب بقية الصفحات).
class HijriPalette {
  const HijriPalette({
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
  });

  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;

  factory HijriPalette.fromTheme(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return HijriPalette(
      surface: scheme.surface,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }
}

/// «يوم واحد»/«يومان»/«5 أيام»/«20 يومًا» بصياغة عربية سليمة.
String _daysCountLabel(int days, AppLanguage language) => switch (days) {
  1 => 'يوم واحد'.tr(language),
  2 => 'يومان'.tr(language),
  >= 3 && <= 10 => '{0} أيام'.trf(language, [days]),
  _ => '{0} يومًا'.trf(language, [days]),
};

String _ramadanLine(RamadanCountdown countdown, AppLanguage language) {
  if (countdown.isRamadan) {
    return 'أنت في رمضان {0} هـ: اليوم {1}، والمتبقي {2} حسابيًا'.trf(
      language,
      [
        countdown.hijriYear,
        countdown.dayOfRamadan,
        _daysCountLabel(countdown.daysRemainingIncludingToday!, language),
      ],
    );
  }
  return 'رمضان {0} هـ {1} ({2} حسابيًا)'.trf(language, [
    countdown.hijriYear,
    countdownLabelForCode(countdown.daysUntilStart, language.code),
    formatGregorianForCode(
      countdown.startGregorian,
      language.code,
      withWeekday: false,
    ),
  ]);
}

/// مفتاح حفظ تصحيح الرؤية المحلية على الجهاز. عام لأن مواقيت
/// الصلاة تقرأ التصحيح نفسه لتحديد رمضان في عشاء أم القرى.
const String kHijriOffsetPrefsKey = 'isghaa.hijri.offset_days.v1';

/// يقرأ تصحيح الرؤية المحفوظ (-1/0/+1)، وصفر عند غيابه أو فشل القراءة.
/// يستخدمه المنسّق أيضًا حتى يصل التصحيح لحساب المواقيت والإشعارات.
Future<int> loadSavedHijriOffsetDays() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final saved = safePrefsInt(prefs, kHijriOffsetPrefsKey);
    return (saved != null && saved >= -1 && saved <= 1) ? saved : 0;
  } catch (_) {
    return 0;
  }
}

/// مؤقّت عبور منتصف الليل المحلي لبطاقة/صفحة تبقى حية عبره
/// (IndexedStack أو صفحة مفتوحة): بلا تجديد يبقى تاريخ الأمس
/// الهجري وعدّاته معروضة حتى إعادة بناء من سبب آخر. يُسلَّح فقط
/// حين لا تاريخ مثبّتًا للاختبار.
mixin _MidnightRefresh<T extends StatefulWidget> on State<T> {
  Timer? _midnightTimer;

  void armMidnightRefresh({required bool enabled}) {
    _midnightTimer?.cancel();
    if (!enabled) return;
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    _midnightTimer = Timer(
      next.difference(now) + const Duration(seconds: 2),
      () {
        if (!mounted) return;
        setState(() {});
        armMidnightRefresh(enabled: true);
      },
    );
  }

  void cancelMidnightRefresh() => _midnightTimer?.cancel();
}

/// بطاقة مختصرة: تاريخ اليوم الهجري، المناسبة القادمة وعدّها،
/// والعدّ التنازلي لرمضان. صالحة للعبادة أو الرئيسية؛ و[onTap]
/// يفتح الصفحة الكاملة عند الربط.
class HijriCard extends StatefulWidget {
  const HijriCard({super.key, this.palette, this.today, this.onTap});

  final HijriPalette? palette;

  /// لتثبيت تاريخ اليوم في الاختبارات؛ الافتراضي اليوم الفعلي.
  final DateTime? today;
  final VoidCallback? onTap;

  @override
  State<HijriCard> createState() => _HijriCardState();
}

class _HijriCardState extends State<HijriCard> with _MidnightRefresh {
  /// نفس تصحيح الرؤية المحفوظ الذي تطبّقه الصفحة الكاملة، حتى لا
  /// تعرض البطاقة تاريخًا والصفحة تاريخًا آخر.
  int _offsetDays = 0;
  bool _wasVisible = false;

  void _reloadOffset() {
    loadSavedHijriOffsetDays().then((value) {
      if (mounted && value != _offsetDays) {
        setState(() => _offsetDays = value);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _reloadOffset();
    armMidnightRefresh(enabled: widget.today == null);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // البطاقة حية في IndexedStack: تغيير التصحيح في الصفحة
    // الكاملة ثم الرجوع يجب أن ينعكس هنا، لا عند إعادة فتح
    // التطبيق فقط. إعادة القراءة عند عودة الظهور تحقق ذلك.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_wasVisible) _reloadOffset();
    _wasVisible = visible;
  }

  @override
  void dispose() {
    cancelMidnightRefresh();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final today = widget.today;
    final onTap = widget.onTap;
    final p = palette ?? HijriPalette.fromTheme(context);
    final now = today ?? DateTime.now();
    final hijri = hijriFromGregorian(now, offsetDays: _offsetDays);
    final next = nextOccasion(now, offsetDays: _offsetDays);
    final countdown = ramadanCountdown(now, offsetDays: _offsetDays);
    final todayOccasions = occasionsOn(hijri);

    final s = context.strings;
    return Directionality(
      textDirection: context.language.textDirection,
      child: Card(
        color: p.surface,
        child: Semantics(
          button: onTap != null,
          child: MergeSemantics(
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(DsRadius.sm),
              child: Padding(
                padding: const EdgeInsets.all(DsSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.nightlight_round, color: p.accent, size: 28),
                        const SizedBox(width: DsSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                hijri.formatForCode(context.language.code),
                                style: TextStyle(
                                  color: p.text,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                formatGregorianForCode(
                                  now,
                                  context.language.code,
                                ),
                                style: TextStyle(color: p.muted, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                        if (onTap != null)
                          Icon(context.language.forwardChevron, color: p.muted),
                      ],
                    ),
                    const SizedBox(height: DsSpacing.md),
                    if (todayOccasions.isNotEmpty)
                      Text(
                        s.fmt(s.hijriTodayTemplate, {
                          'names': todayOccasions
                              .map((o) => o.nameForCode(context.language.code))
                              .join(
                                context.language == AppLanguage.ar
                                    ? '، '
                                    : ', ',
                              ),
                        }),
                        style: TextStyle(
                          color: p.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    else
                      Text(
                        s.fmt(s.hijriNextOccasionTemplate, {
                          'name': next.occasion.nameForCode(
                            context.language.code,
                          ),
                          'date': next.hijriDate.formatForCode(
                            context.language.code,
                          ),
                          'countdown': countdownLabelForCode(
                            next.daysUntil,
                            context.language.code,
                          ),
                        }),
                        style: TextStyle(color: p.text),
                      ),
                    const SizedBox(height: DsSpacing.xs),
                    Text(
                      _ramadanLine(countdown, context.language),
                      style: TextStyle(color: p.text),
                    ),
                    const SizedBox(height: DsSpacing.sm),
                    Text(
                      s.hijriCardNote,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 12,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// صفحة التقويم الهجري الكاملة.
class HijriPage extends StatefulWidget {
  const HijriPage({super.key, this.palette, this.today});

  final HijriPalette? palette;

  /// لتثبيت تاريخ اليوم في الاختبارات؛ الافتراضي اليوم الفعلي.
  final DateTime? today;

  @override
  State<HijriPage> createState() => _HijriPageState();
}

class _HijriPageState extends State<HijriPage> with _MidnightRefresh {
  /// تصحيح الرؤية المحلية: -1 إن بدأ الشهر عندك بعد الحساب بيوم،
  /// و+1 إن بدأ قبله بيوم. يُحفظ على الجهاز فقط.
  int _offsetDays = 0;

  /// اختار المستخدم قيمة قبل اكتمال قراءة المحفوظ الابتدائية:
  /// القراءة المتأخرة كانت تدهس اختياره المعروض والمحفوظ
  /// بقيمة ما قبل اختياره حتى إعادة فتح الصفحة.
  bool _offsetTouched = false;

  @override
  void initState() {
    super.initState();
    loadSavedHijriOffsetDays().then((value) {
      if (mounted && !_offsetTouched && value != _offsetDays) {
        setState(() => _offsetDays = value);
      }
    });
    armMidnightRefresh(enabled: widget.today == null);
  }

  @override
  void dispose() {
    cancelMidnightRefresh();
    super.dispose();
  }

  Future<void> _setOffset(int value) async {
    final previous = _offsetDays;
    _offsetTouched = true;
    setState(() => _offsetDays = value);
    var saved = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      saved = await prefs.setInt(kHijriOffsetPrefsKey, value);
    } catch (_) {
      saved = false;
    }
    if (saved || !mounted || _offsetDays != value) return;
    // فشل الحفظ لا يبقي عرضًا مختلفًا عن المحفوظ: المواقيت
    // والإشعارات تقرأ التصحيح من القرص، فبقاء الصفحة على قيمة
    // لم تُحفظ يعني تاريخًا هنا ورمضانَ عشاءٍ آخر هناك حتى
    // إعادة الفتح. التراجع للسابق وإعلان الفشل.
    setState(() => _offsetDays = previous);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(context.language),
        ),
      ),
    );
  }

  int _khatmas = 1;
  int _monthDays = 30;

  DateTime get _today => widget.today ?? DateTime.now();

  @override
  Widget build(BuildContext context) {
    final p = widget.palette ?? HijriPalette.fromTheme(context);
    final today = _today;
    final hijri = hijriFromGregorian(today, offsetDays: _offsetDays);
    final next = nextOccasion(today, offsetDays: _offsetDays);
    final countdown = ramadanCountdown(today, offsetDays: _offsetDays);
    final upcoming = upcomingOccasions(
      today,
      count: 8,
      offsetDays: _offsetDays,
    );
    final wirdDays = countdown.isRamadan
        ? countdown.daysRemainingIncludingToday!
        : _monthDays;
    final wird = RamadanWirdPlan.suggest(days: wirdDays, khatmas: _khatmas);
    // نطاق صفحات الصلاة الواحدة عبر الخطة كلها: أول صلاة في أول
    // يوم هي الأكبر دائمًا (الباقي يُوزع على الأيام والصلوات
    // الأولى)، فعرضها وحدها «نحو كذا بعد كل صلاة» يضخّم المجموع
    // (٢٩ يومًا: ٥×٥=٢٥ بينما ورد اليوم ٢١ صفحة).
    final perPrayer = [for (final day in wird.entries) ...day.pagesPerPrayer];
    final minPerPrayer = perPrayer.reduce((a, b) => a < b ? a : b);
    final maxPerPrayer = perPrayer.reduce((a, b) => a > b ? a : b);

    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('التقويم الهجري'.tr(context.language))),
        body: ListView(
          padding: const EdgeInsets.all(DsSpacing.lg),
          children: [
            Card(
              color: p.surface,
              child: Padding(
                padding: const EdgeInsets.all(DsSpacing.xl),
                child: Column(
                  children: [
                    Icon(Icons.nightlight_round, color: p.accent, size: 40),
                    const SizedBox(height: DsSpacing.md),
                    Text(
                      hijri.formatForCode(context.language.code),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: DsSpacing.xs),
                    Text(
                      formatGregorianForCode(today, context.language.code),
                      style: TextStyle(color: p.muted, fontSize: 15),
                    ),
                    const SizedBox(height: DsSpacing.xs),
                    Text(
                      'اليوم {0} من {1} في {2}، والسنة {3} هـ {4} حسابيًا'.trf(
                        context.language,
                        [
                          hijri.day,
                          hijri.daysInMonth,
                          hijri.monthNameForCode(context.language.code),
                          hijri.year,
                          hijri.isLeapYear
                              ? 'كبيسة (٣٥٥ يومًا)'.tr(context.language)
                              : '(٣٥٤ يومًا)'.tr(context.language),
                        ],
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: p.muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: DsSpacing.md),
            Card(
              color: p.surface,
              child: Padding(
                padding: const EdgeInsets.all(DsSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'المناسبة القادمة: {0}'.trf(context.language, [
                        next.occasion.nameForCode(context.language.code),
                      ]),
                      style: TextStyle(
                        color: p.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '{0} — {1} حسابيًا — {2}'.trf(context.language, [
                        next.hijriDate.formatForCode(context.language.code),
                        formatGregorianForCode(
                          next.gregorianDate,
                          context.language.code,
                        ),
                        countdownLabelForCode(
                          next.daysUntil,
                          context.language.code,
                        ),
                      ]),
                      style: TextStyle(color: p.muted),
                    ),
                    if (next.occasion.noteForCode(context.language.code) !=
                        null) ...[
                      const SizedBox(height: DsSpacing.xs),
                      Text(
                        next.occasion.noteForCode(context.language.code)!,
                        style: TextStyle(color: p.muted, fontSize: 13),
                      ),
                    ],
                    const Divider(height: 24),
                    Text(
                      _ramadanLine(countdown, context.language),
                      style: TextStyle(
                        color: p.primary,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: DsSpacing.lg),
            _sectionTitle(p, 'مناسبات قادمة'.tr(context.language)),
            Card(
              color: p.surface,
              child: Column(
                children: [
                  // الأولى هي بطاقة «المناسبة القادمة» أعلاه؛ لا تكرار.
                  for (var i = 1; i < upcoming.length; i++) ...[
                    if (i > 1) const Divider(height: 1),
                    ListTile(
                      title: Text(
                        upcoming[i].occasion.nameForCode(context.language.code),
                        style: TextStyle(
                          color: p.text,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        '{0} — {1} حسابيًا{2}'.trf(context.language, [
                          upcoming[i].hijriDate.formatForCode(
                            context.language.code,
                          ),
                          formatGregorianForCode(
                            upcoming[i].gregorianDate,
                            context.language.code,
                            withWeekday: false,
                          ),
                          upcoming[i].occasion.noteForCode(
                                    context.language.code,
                                  ) ==
                                  null
                              ? ''
                              : '\n${upcoming[i].occasion.noteForCode(context.language.code)}',
                        ]),
                        style: TextStyle(color: p.muted, height: 1.5),
                      ),
                      trailing: Text(
                        countdownLabelForCode(
                          upcoming[i].daysUntil,
                          context.language.code,
                        ),
                        style: TextStyle(
                          color: p.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: DsSpacing.lg),
            _sectionTitle(
              p,
              'ورد رمضان: ختمة على أيام الشهر'.tr(context.language),
            ),
            SessionTipCard(
              id: 'hijri-wird',
              icon: Icons.menu_book_outlined,
              text: countdown.isRamadan
                  ? 'توزيع مقترح على ما تبقى من رمضان شاملًا اليوم ({0} حسابيًا) من صفحات المصحف المدني (٦٠٤ صفحات).'
                        .trf(context.language, [
                          _daysCountLabel(wirdDays, context.language),
                        ])
                  : 'توزيع مقترح على أيام رمضان من صفحات المصحف المدني (٦٠٤ صفحات)؛ اختر ٢٩ احتياطًا إن ثبت الشهر تسعة وعشرين بالرؤية.'
                        .tr(context.language),
            ),
            if (!countdown.isRamadan) ...[
              Wrap(
                spacing: DsSpacing.sm,
                children: [
                  for (final days in const [29, 30])
                    ChoiceChip(
                      label: Text('{0} يومًا'.trf(context.language, [days])),
                      selected: _monthDays == days,
                      onSelected: (_) => setState(() => _monthDays = days),
                    ),
                ],
              ),
              const SizedBox(height: DsSpacing.sm),
            ],
            Wrap(
              spacing: DsSpacing.sm,
              children: [
                for (final khatmas in const [1, 2, 3])
                  ChoiceChip(
                    label: Text(
                      khatmas == 1
                          ? 'ختمة واحدة'.tr(context.language)
                          : khatmas == 2
                          ? 'ختمتان'.tr(context.language)
                          : '٣ ختمات'.tr(context.language),
                    ),
                    selected: _khatmas == khatmas,
                    onSelected: (_) => setState(() => _khatmas = khatmas),
                  ),
              ],
            ),
            const SizedBox(height: DsSpacing.md),
            Card(
              color: p.surface,
              child: Padding(
                padding: const EdgeInsets.all(DsSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'وردك اليومي: {0} صفحة (نحو {1} جزء)، أي نحو {2} صفحات بعد كل صلاة من الصلوات الخمس.'
                          .trf(context.language, [
                            context.language.digits(
                              wird.minPagesPerDay == wird.maxPagesPerDay
                                  ? '${wird.maxPagesPerDay}'
                                  : '${wird.minPagesPerDay}–${wird.maxPagesPerDay}',
                            ),
                            context.language.digits(
                              wird.averageJuzPerDay.toStringAsFixed(1),
                            ),
                            context.language.digits(
                              minPerPrayer == maxPerPrayer
                                  ? '$maxPerPrayer'
                                  : '$minPerPrayer–$maxPerPrayer',
                            ),
                          ]),
                      style: TextStyle(color: p.text, height: 1.6),
                    ),
                    const SizedBox(height: DsSpacing.sm),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(
                        'جدول الأيام ({0})'.trf(context.language, [
                          _daysCountLabel(wird.days, context.language),
                        ]),
                        style: TextStyle(
                          color: p.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      children: [
                        for (final day in wird.entries)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              'اليوم {0}: من صفحة {1} إلى {2}{3}'.trf(
                                context.language,
                                [
                                  day.dayIndex,
                                  day.startPage,
                                  day.endPage,
                                  wird.khatmas > 1
                                      ? ' (الختمة {0}{1})'.trf(
                                          context.language,
                                          [
                                            day.startKhatma,
                                            day.endKhatma != day.startKhatma
                                                ? ' إلى {0}'.trf(
                                                    context.language,
                                                    [day.endKhatma],
                                                  )
                                                : '',
                                          ],
                                        )
                                      : '',
                                ],
                              ),
                              style: TextStyle(color: p.text),
                            ),
                            trailing: Text(
                              '{0} صفحة'.trf(context.language, [day.pages]),
                              style: TextStyle(color: p.muted),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: DsSpacing.lg),
            const SizedBox(height: DsSpacing.md),
            _sectionTitle(p, 'تصحيح الرؤية المحلية'.tr(context.language)),
            SessionTipCard(
              id: 'hijri-offset',
              text: 'إن بدأ الشهر في بلدك بعد هذا الحساب بيوم اختر «-١»، وإن بدأ قبله بيوم اختر «+١»، فينضبط العرض والعدّ معًا.'
                  .tr(context.language),
            ),
            Wrap(
              spacing: DsSpacing.sm,
              children: [
                for (final value in const [-1, 0, 1])
                  ChoiceChip(
                    label: Text(
                      // الإشارة صريحة في الجهتين كما في النص الشارح
                      // («-١»/«+١») وبأرقام لغة الواجهة.
                      value == 0
                          ? 'بلا تصحيح'.tr(context.language)
                          : context.language.digits(
                              value > 0 ? '+$value' : '$value',
                            ),
                    ),
                    selected: _offsetDays == value,
                    onSelected: (_) => _setOffset(value),
                  ),
              ],
            ),
            const SizedBox(height: DsSpacing.lg),
            Card(
              color: p.primary.withValues(alpha: 0.08),
              child: Padding(
                padding: const EdgeInsets.all(DsSpacing.lg),
                child: Text(
                  'تنبيه: هذا تقويم حسابي مدني يعمل على الجهاز بلا إنترنت، للتنظيم والتخطيط. قد يفرق يومًا عن تقويم أم القرى وعن رؤية الهلال في بلدك، وبدايات رمضان وشوال وذي الحجة تثبت بالرؤية وإعلان الجهة المختصة، لا بهذا الحساب. واليوم الهجري شرعًا يبدأ بالمغرب، بينما يبدّل هذا العرض المدني التاريخ عند منتصف الليل.'
                      .tr(context.language),
                  style: TextStyle(color: p.text, height: 1.7, fontSize: 13),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(HijriPalette p, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: TextStyle(
          color: p.text,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
  );
}
