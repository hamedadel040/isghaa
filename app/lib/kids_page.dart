/// وضع الأطفال في «إصغاء» — آمن وبسيط ومحلي بالكامل.
///
/// - لا حساب طفل، لا محادثات، لا إعلانات، لا ترتيب ولا مقارنة ولا عقاب.
/// - خط كبير وأهداف لمس كبيرة، وآيات قصار السور من المصحف المحلي الحقيقي.
/// - نجوم تشجيع على الإنجاز فقط، ولا تنقص أبدًا.
/// - الخروج من الوضع وتعديل الإعدادات برقم سري لولي الأمر (مجزّأ محليًا).
///
/// الربط من درج «المجمع»: `const KidsPage()`، أو مرّر [palette].
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accessibility.dart';
import 'adhkar.dart';
import 'backup_restore.dart' show scrubKeyFromLocalCopies;
import 'kids.dart';
import 'kids_activities.dart';
import 'quran_data.dart';
import 'i18n.dart';
import 'design_system.dart';

/// ألوان بسيطة تُبنى من Palette التطبيق عند الربط، وإلا من ثيم Material
/// الحالي (نفس أسلوب صفحة «حول»).
class KidsPalette {
  const KidsPalette({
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

class KidsPage extends StatefulWidget {
  const KidsPage({
    super.key,
    this.palette,
    this.store,
    this.dataLoader,
    this.adhkarLoader,
  });

  final KidsPalette? palette;

  /// Injectable for tests; defaults to local SharedPreferences JSON.
  final KidsStore? store;

  /// Injectable for tests; defaults to the bundled Tanzil mushaf.
  final Future<QuranData> Function()? dataLoader;

  /// Injectable for tests; defaults to the bundled local adhkar.
  /// If it fails, only the dhikr activity is hidden — kids mode and
  /// the parent PIN keep working.
  final Future<AdhkarData> Function()? adhkarLoader;

  @override
  State<KidsPage> createState() => _KidsPageState();
}

class _KidsPageState extends State<KidsPage> {
  late final KidsStore _store = widget.store ?? SharedPrefsKidsStore();

  KidsState? _state;
  QuranData? _data;
  AdhkarData? _adhkar;
  Surah? _openSurah;
  KidsActivityKind? _openActivity;
  bool _loadError = false;

  // هل حُسمت حالة القفل؟ قبل قراءة الحالة المحفوظة لا يُعرف إن
  // كان الوضع مُعدًّا أصلًا، فالخروج ممنوع مؤقتًا (زر الرجوع
  // أثناء التحميل كان يخرج بلا PIN). يُحسم عند نجاح قراءة
  // الحالة — ولو فشل تحميل بيانات المصحف بعدها يبقى القفل
  // قائمًا — أو عند فشل قراءة الحالة نفسها، إذ لا PIN معروفًا
  // للتحقق منه عندها فلا يُحبس ولي الأمر في صفحة خطأ.
  bool _lockSettled = false;

  // Generated-activity session state (never persisted except stars).
  int _activitySeed = 1;
  String? _activityFeedback;
  bool _activityDone = false;
  final _orderSelected = <int>[];
  bool _memoryHidden = false;
  KidsDhikrActivity? _openDhikr;
  int _dhikrCount = 0;

  // Setup-form controllers live in State so a rebuild (e.g. the keyboard
  // opening) can never wipe what the parent typed.
  final _setupNickname = TextEditingController();
  final _setupAge = TextEditingController();
  final _setupPin = TextEditingController();
  final _setupPinAgain = TextEditingController();

  // Failed parent-PIN attempts, for escalating delay. Persisted
  // in KidsState (pinGuard): leaving the page or restarting the
  // app must not reset the delay and hand out fresh guesses.
  int _pinFailures = 0;

  // Escalating-delay lockout in State (a Timer): cancelling and
  // reopening the dialog must not reset it. On load it is re-armed
  // from the persisted guard, capped at the maximum delay.
  bool _pinLocked = false;
  Timer? _pinLockTimer;

  // One PIN dialog at a time: the exit/settings buttons and the
  // system back gesture share one controller, so stacked dialogs
  // would fight over it and could pop the wrong route.
  bool _pinDialogOpen = false;

  // Guardian consent on the setup form; lives in State so a rebuild
  // (keyboard opening) can never silently reset it either way.
  bool _setupConsent = false;

  // Dialog controllers also live in State (disposed with the page):
  // disposing them when showDialog returns would crash the exit
  // animation, which still builds the text fields.
  final _pinController = TextEditingController();
  final _settingsNickname = TextEditingController();
  final _settingsAge = TextEditingController();
  final _settingsNewPin = TextEditingController();

  // Per-ayah exercise UI state, keyed "surah:ayah".
  final _masked = <String>{};
  final _revealed = <String>{};
  final _exercising = <String>{};
  final _feedback = <String, String>{};

  @override
  void dispose() {
    _pinLockTimer?.cancel();
    _setupNickname.dispose();
    _setupAge.dispose();
    _setupPin.dispose();
    _setupPinAgain.dispose();
    _pinController.dispose();
    _settingsNickname.dispose();
    _settingsAge.dispose();
    _settingsNewPin.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // الحالة أولًا وحدها: قفل الوضع يُعرف منها، فلا يلغيه فشل
    // تحميل بيانات المصحف بعدها ولا يفتح الخروج بلا PIN.
    final KidsState state;
    try {
      state = await _store.load();
    } catch (_) {
      // قراءة الحالة نفسها فشلت: لا PIN معروف للتحقق منه،
      // فتُعرض إعادة المحاولة ولا يُحبس أحد في صفحة الخطأ.
      if (mounted) {
        setState(() {
          _lockSettled = true;
          _loadError = true;
        });
      }
      return;
    }
    if (!mounted) return;
    // حارس PIN محفوظ من جلسة سابقة: عدد المحاولات والانتظار
    // الباقي (مقصوص عند سقف التأخير) يعودان كما كانا، فإعادة
    // فتح التطبيق لا تمنح تخمينات جديدة بلا انتظار.
    _pinFailures = state.pinFailures;
    final remaining = state.pinLockRemaining(DateTime.now());
    if (remaining > Duration.zero) {
      _pinLocked = true;
      _pinLockTimer?.cancel();
      _pinLockTimer = Timer(remaining, () {
        _pinLocked = false;
        _pinLockTimer = null;
      });
    }
    setState(() {
      _state = state;
      _lockSettled = true;
    });
    try {
      final data = await (widget.dataLoader ?? QuranData.load)();
      AdhkarData? adhkar;
      try {
        adhkar = await (widget.adhkarLoader ?? AdhkarData.load)();
      } catch (_) {
        adhkar = null; // Optional activity; never blocks kids mode.
      }
      if (!mounted) return;
      setState(() {
        _data = data;
        _adhkar = adhkar;
        _loadError = false;
      });
    } catch (_) {
      // فشل بيانات المصحف: إعادة محاولة مع بقاء القفل كما هو
      // (الحالة معروفة وأزرار PIN في الشريط قائمة).
      if (mounted) setState(() => _loadError = true);
    }
  }

  /// حفظ يعلن فشله بدل رميه: أفعال ولي الأمر (إعداد/إعدادات/
  /// حذف) تتراجع عن تعديلها في الذاكرة عند false فلا تُعرض
  /// نتيجة لم تصل القرص ولا يبقى قفل في الذاكرة بلا حفظ.
  Future<bool> _save() async {
    final state = _state;
    if (state == null) return false;
    try {
      await _store.save(state);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// حفظ حارس محاولات PIN في الحالة نفسها: فشل الحفظ لا يلغي
  /// تأخير هذه الجلسة (المؤقت قائم)، لكنه لا يُدّعى محفوظًا.
  Future<void> _persistPinGuard({int? lockedUntilMs}) async {
    final state = _state;
    if (state == null) return;
    state.pinFailures = _pinFailures;
    state.pinLockedUntilMs = _pinFailures >= 3 ? lockedUntilMs : null;
    await _save();
  }

  KidsPalette _palette(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return widget.palette ??
        KidsPalette(
          background: scheme.surface,
          surface: scheme.surfaceContainerHighest,
          primary: scheme.primary,
          accent: scheme.secondary,
          text: scheme.onSurface,
          muted: scheme.onSurfaceVariant,
        );
  }

  bool get _locked => _state?.isSetUp ?? false;

  @override
  Widget build(BuildContext context) {
    final p = _palette(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: PopScope(
        // Once set up, leaving kids mode always needs the parent PIN —
        // including the system back button/gesture. Before the saved
        // state is read the lock is unknown, so popping is blocked
        // until it settles instead of defaulting to unlocked.
        canPop: _lockSettled && !_locked,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _askPinToExit(p);
        },
        child: Scaffold(
          backgroundColor: p.background,
          appBar: AppBar(
            backgroundColor: p.background,
            foregroundColor: p.text,
            elevation: 0,
            automaticallyImplyLeading: false,
            title: Text(
              'وضع الأطفال'.tr(context.language),
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
            actions: [
              if (_locked) ...[
                IconButton(
                  iconSize: 32,
                  tooltip: 'إعدادات ولي الأمر'.tr(context.language),
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: () => _askPinForSettings(p),
                ),
                IconButton(
                  iconSize: 32,
                  tooltip: 'الخروج برقم ولي الأمر'.tr(context.language),
                  icon: const Icon(Icons.lock_outline),
                  onPressed: () => _askPinToExit(p),
                ),
              ],
            ],
          ),
          body: _body(p),
        ),
      ),
    );
  }

  Widget _body(KidsPalette p) {
    final state = _state;
    final data = _data;
    if (state == null || data == null) {
      if (_loadError) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'تعذّر تحميل البيانات المحلية.'.tr(context.language),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, color: p.text),
                ),
                const SizedBox(height: DsSpacing.lg),
                _bigButton(
                  p,
                  label: 'حاول مجددًا'.tr(context.language),
                  onPressed: () {
                    setState(() => _loadError = false);
                    _load();
                  },
                ),
              ],
            ),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    if (!state.isSetUp) return _setupForm(p, state);
    final activity = _openActivity;
    if (activity != null) return _activityView(p, state, data, activity);
    final surah = _openSurah;
    if (surah != null) return _surahView(p, state, data, surah);
    return _home(p, state, data);
  }

  // --- Parent setup (first entry) ---

  Widget _setupForm(KidsPalette p, KidsState state) {
    final nickname = _setupNickname;
    final age = _setupAge;
    final pin = _setupPin;
    final pinAgain = _setupPinAgain;
    String? error;
    return StatefulBuilder(
      builder: (context, setLocal) => ListView(
        padding: const EdgeInsets.all(DsSpacing.xl),
        children: [
          Text(
            'إعداد ولي الأمر'.tr(context.language),
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: p.text,
            ),
          ),
          const SizedBox(height: DsSpacing.sm),
          Text(
            'ملف شخصي محلي على هذا الجهاز فقط: بلا حساب وبلا محادثات وبلا إعلانات. الاسم المستعار والعمر التقريبي اختياريان.'
                .tr(context.language),
            style: TextStyle(fontSize: 17, height: 1.6, color: p.muted),
          ),
          const SizedBox(height: DsSpacing.xl),
          TextField(
            controller: nickname,
            style: const TextStyle(fontSize: 20),
            decoration: InputDecoration(
              labelText: 'اسم مستعار (اختياري)'.tr(context.language),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: age,
            keyboardType: TextInputType.number,
            style: const TextStyle(fontSize: 20),
            decoration: InputDecoration(
              labelText: 'العمر التقريبي (اختياري)'.tr(context.language),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: pin,
            keyboardType: TextInputType.number,
            obscureText: true,
            style: const TextStyle(fontSize: 20),
            decoration: InputDecoration(
              labelText: 'رقم سري لولي الأمر (٤–٨ أرقام)'.tr(context.language),
              helperText: 'به تخرج من وضع الأطفال وتعدّل الإعدادات.'.tr(
                context.language,
              ),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: pinAgain,
            keyboardType: TextInputType.number,
            obscureText: true,
            style: const TextStyle(fontSize: 20),
            decoration: InputDecoration(
              labelText: 'أعد الرقم السري'.tr(context.language),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 18),
          // Guardian consent gate: setup is the parent's act, and it
          // cannot complete without this explicit confirmation.
          CheckboxListTile(
            key: const ValueKey('kids-setup-consent'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _setupConsent,
            onChanged: (v) => setLocal(() => _setupConsent = v ?? false),
            title: Text(
              'أنا ولي أمر الطفل، وأوافق على إنشاء هذا الملف المحلي على هذا الجهاز.'
                  .tr(context.language),
              style: TextStyle(fontSize: 17, height: 1.5, color: p.text),
            ),
          ),
          const SizedBox(height: 6),
          // Forgotten-PIN recovery is explained here, to the parent
          // at setup time — never inside kids mode, where printing
          // the bypass would defeat the gate for the child holding
          // the device.
          Text(
            'احتفظ بالرقم السري: إن نسيته، أغلق التطبيق وافتحه من جديد ثم احذف بيانات «وضع الأطفال» وحدها من الإعدادات ← الخصوصية، وأعد الإعداد. بقية بياناتك لا تُمس.'
                .tr(context.language),
            style: TextStyle(fontSize: 15, height: 1.6, color: p.muted),
          ),
          if (error != null) ...[
            const SizedBox(height: DsSpacing.md),
            Text(
              error!,
              style: TextStyle(
                fontSize: 17,
                color: ensureContrast(p.accent, p.background),
              ),
            ),
          ],
          const SizedBox(height: 22),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(64),
              textStyle: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            onPressed: () async {
              if (!_setupConsent) {
                setLocal(
                  () => error = 'يلزم تأكيد موافقة ولي الأمر للمتابعة.'.tr(
                    context.language,
                  ),
                );
                return;
              }
              if (!ParentLock.isValidPin(pin.text)) {
                setLocal(
                  () => error = 'الرقم السري من ٤ إلى ٨ أرقام.'.tr(
                    context.language,
                  ),
                );
                return;
              }
              if (ParentLock.isWeakPin(pin.text)) {
                setLocal(
                  () => error = 'اختر رقمًا أقل توقّعًا: لا أرقام متطابقة ولا متسلسلة مثل ١٢٣٤.'
                      .tr(context.language),
                );
                return;
              }
              if (ParentLock.normalizePin(pin.text) !=
                  ParentLock.normalizePin(pinAgain.text)) {
                setLocal(
                  () => error = 'الرقمان غير متطابقين.'.tr(context.language),
                );
                return;
              }
              // A non-numeric age is an error to fix, not a silent
              // "no age" — the parent typed something on purpose.
              final ageValue = parseLocalizedInt(age.text);
              if (age.text.trim().isNotEmpty && ageValue == null) {
                setLocal(
                  () => error = 'راجع الاسم أو العمر (العمر من ٣ إلى ١٧).'.tr(
                    context.language,
                  ),
                );
                return;
              }
              // قفل قائم بلا ملف (إنقاذ جزئي بعد تلف الملف أو
              // استعادة نسخة جزئية): الإعداد هنا يستبدل رقم
              // ولي الأمر، فلا يتم إلا بعد التحقق من الرقم
              // الحالي — وإلا فتح أي ممسك بالجهاز الإعداد وعيّن
              // رقمه هو متجاوزًا قفل الوالدين كليًا.
              if (state.lock.hasPin &&
                  !await _askPin(
                    p,
                    'الرقم السري لولي الأمر'.tr(context.language),
                  )) {
                return;
              }
              if (!mounted) return;
              // ملف قائم بلا قفل (إنقاذ جزئي بعد تلف): الإعداد
              // يضيف القفل ويحدّث الاسم/العمر فقط، ولا يستبدل
              // الملف فيمسح نجوم الطفل وتقدمه.
              final previousProfile = state.profile;
              final previousNickname = previousProfile?.nickname;
              final previousAge = previousProfile?.approxAge;
              final previousSalt = state.lock.saltHex;
              final previousHash = state.lock.hashHex;
              final previousIterations = state.lock.iterations;
              try {
                if (previousProfile == null) {
                  state.profile = createKidsProfile(
                    nickname: nickname.text,
                    approxAge: age.text.trim().isEmpty ? null : ageValue,
                  );
                } else {
                  if (nickname.text.trim().runes.length > 30 ||
                      (ageValue != null && (ageValue < 3 || ageValue > 17))) {
                    throw ArgumentError('nickname/age out of range');
                  }
                  if (nickname.text.trim().isNotEmpty) {
                    previousProfile.nickname = nickname.text;
                  }
                  if (age.text.trim().isNotEmpty) {
                    previousProfile.approxAge = ageValue;
                  }
                }
              } on ArgumentError {
                setLocal(
                  () => error = 'راجع الاسم أو العمر (العمر من ٣ إلى ١٧).'.tr(
                    context.language,
                  ),
                );
                return;
              }
              state.lock.setPin(pin.text);
              if (!await _save()) {
                // تراجع كامل: لا قفل في الذاكرة بلا حفظ يحبس
                // الخروج، ولا ملف جديد لم يصل القرص. حقول الرقم
                // تبقى لإعادة المحاولة.
                state.profile = previousProfile;
                if (previousProfile != null) {
                  previousProfile.nickname = previousNickname!;
                  previousProfile.approxAge = previousAge;
                }
                state.lock
                  ..saltHex = previousSalt
                  ..hashHex = previousHash
                  ..iterations = previousIterations;
                setLocal(
                  () => error = 'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'.tr(
                    context.language,
                  ),
                );
                return;
              }
              pin.clear();
              pinAgain.clear();
              // رقم جديد عيّنه ولي الأمر للتو: محاولات سابقة على
              // قفل قديم لا تؤخره.
              _pinFailures = 0;
              _pinLocked = false;
              _pinLockTimer?.cancel();
              _pinLockTimer = null;
              await _persistPinGuard();
              if (mounted) setState(() {});
            },
            child: Text('ابدأ وضع الأطفال'.tr(context.language)),
          ),
        ],
      ),
    );
  }

  // --- Kids home: greeting, stars, big surah cards ---

  Widget _home(KidsPalette p, KidsState state, QuranData data) {
    final profile = state.profile!;
    final greeting = profile.nickname.isEmpty
        ? 'أهلًا بك'.tr(context.language)
        : 'أهلًا {0}'.trf(context.language, [profile.nickname]);
    return ListView(
      padding: const EdgeInsets.all(DsSpacing.xl),
      children: [
        Text(
          greeting,
          style: TextStyle(
            fontSize: 34,
            fontWeight: FontWeight.w900,
            color: p.text,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Icon(Icons.star, size: 40, color: p.accent),
            const SizedBox(width: DsSpacing.sm),
            Text(
              context.digits(profile.stars),
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w900,
                color: p.text,
              ),
            ),
            const SizedBox(width: DsSpacing.sm),
            Text(
              'نجمة تشجيع'.tr(context.language),
              style: TextStyle(fontSize: 20, color: p.muted),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Text(
          'أنشطة ممتعة'.tr(context.language),
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: p.text,
          ),
        ),
        const SizedBox(height: 14),
        for (final (kind, icon, title) in _activityCards) ...[
          if (kind != KidsActivityKind.dhikrCount || _adhkar != null) ...[
            _bigCard(
              p,
              onTap: () => setState(() {
                _openActivity = kind;
                _activityFeedback = null;
                _activityDone = false;
                _orderSelected.clear();
                _memoryHidden = false;
                _openDhikr = null;
                _dhikrCount = 0;
              }),
              child: Row(
                children: [
                  Icon(icon, size: 40, color: p.primary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      title.tr(context.language),
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        color: p.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
        ],
        const SizedBox(height: 24),
        Text(
          'اختر سورة قصيرة'.tr(context.language),
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: p.text,
          ),
        ),
        const SizedBox(height: 14),
        for (final surah in kidsSurahs(data)) ...[
          _bigCard(
            p,
            onTap: () => setState(() => _openSurah = surah),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'سورة {0}'.trf(context.language, [surah.name]),
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: p.text,
                    ),
                  ),
                ),
                if (profile.completedSurahs.contains(surah.number))
                  Icon(Icons.star, size: 34, color: p.accent),
                const SizedBox(width: DsSpacing.sm),
                Text(
                  '{0} آيات'.trf(context.language, [surah.ayahCount]),
                  style: TextStyle(fontSize: 19, color: p.muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
      ],
    );
  }

  // --- One surah: big ayahs + simple exercises ---

  Widget _surahView(
    KidsPalette p,
    KidsState state,
    QuranData data,
    Surah surah,
  ) {
    final profile = state.profile!;
    return ListView(
      padding: const EdgeInsets.all(DsSpacing.xl),
      children: [
        Row(
          children: [
            IconButton(
              iconSize: 36,
              tooltip: 'رجوع للسور'.tr(context.language),
              icon: const Icon(Icons.arrow_back),
              onPressed: () => setState(() => _openSurah = null),
            ),
            Expanded(
              child: Text(
                'سورة {0}'.trf(context.language, [surah.name]),
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w900,
                  color: p.text,
                ),
              ),
            ),
            Icon(Icons.star, size: 32, color: p.accent),
            const SizedBox(width: 6),
            Text(
              context.digits(profile.stars),
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w900,
                color: p.text,
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpacing.lg),
        for (var ayah = 1; ayah <= surah.ayahCount; ayah++) ...[
          _ayahCard(p, state, data, surah, ayah),
          const SizedBox(height: DsSpacing.lg),
        ],
      ],
    );
  }

  Widget _ayahCard(
    KidsPalette p,
    KidsState state,
    QuranData data,
    Surah surah,
    int ayah,
  ) {
    final profile = state.profile!;
    final key = KidsProfile.ayahKey(surah.number, ayah);
    final text = kidsAyahText(data, surah, ayah);
    final isMasked = _masked.contains(key) && !_revealed.contains(key);
    final exercise = _exercising.contains(key)
        ? completionExercise(data, surah, ayah)
        : null;
    final feedback = _feedback[key];

    return _bigCard(
      p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'الآية {0}'.trf(context.language, [ayah]),
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: p.muted,
                ),
              ),
              const Spacer(),
              if (profile.isAyahCompleted(surah.number, ayah))
                Icon(Icons.star, size: 30, color: p.accent),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            isMasked ? maskedAyah(text) : text,
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'AmiriQuran',
              fontSize: 36,
              height: 1.9,
              color: p.text,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: DsSpacing.md,
            runSpacing: DsSpacing.md,
            children: [
              _bigButton(
                p,
                label: isMasked
                    ? 'أظهر الكلمات'.tr(context.language)
                    : 'أخفِ بعض الكلمات'.tr(context.language),
                onPressed: () => setState(() {
                  if (isMasked) {
                    _revealed.add(key);
                  } else {
                    _masked.add(key);
                    _revealed.remove(key);
                  }
                }),
              ),
              if (exercise == null)
                _bigButton(
                  p,
                  label: 'أكمل الآية'.tr(context.language),
                  onPressed: () => setState(() {
                    _exercising.add(key);
                    _feedback.remove(key);
                  }),
                ),
            ],
          ),
          if (exercise != null) ...[
            const SizedBox(height: 18),
            Text(
              exercise.prompt,
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'AmiriQuran',
                fontSize: 34,
                height: 1.9,
                color: p.text,
              ),
            ),
            const SizedBox(height: 14),
            for (var i = 0; i < exercise.options.length; i++) ...[
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(72),
                  backgroundColor: p.surface,
                  foregroundColor: p.text,
                  textStyle: const TextStyle(
                    fontFamily: 'AmiriQuran',
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onPressed: () => _answer(p, state, surah, ayah, exercise, i),
                child: Text(
                  exercise.options[i],
                  textDirection: TextDirection.rtl,
                ),
              ),
              const SizedBox(height: DsSpacing.md),
            ],
          ],
          if (feedback != null) ...[
            const SizedBox(height: 6),
            Text(
              feedback.tr(context.language),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: p.primary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _answer(
    KidsPalette p,
    KidsState state,
    Surah surah,
    int ayah,
    CompletionExercise exercise,
    int index,
  ) async {
    final key = KidsProfile.ayahKey(surah.number, ayah);
    if (!exercise.isCorrect(index)) {
      // Gentle retry only: no star loss, no penalty, no pressure.
      setState(() => _feedback[key] = 'قريب! حاول مرة أخرى');
      return;
    }
    final earned = state.profile!.completeAyah(surah, ayah);
    // Feedback first, save after: waiting on storage would leave
    // the options live for a second tap (or a wrong tap overwriting
    // the praise), and a storage failure must not swallow the
    // child's completion or surface as an unhandled error.
    setState(() {
      _exercising.remove(key);
      _feedback[key] = earned > 0
          ? 'أحسنت! نجمة جديدة لك'
          : 'أحسنت! قراءة جميلة';
    });
    await _saveQuietly();
  }

  /// Save after a child completion. The star is already earned and
  /// shown; a local-storage failure keeps it in memory for this
  /// session instead of punishing the child with an error.
  Future<void> _saveQuietly() async {
    try {
      await _save();
    } catch (_) {
      // In-memory state stands; the next successful save persists it.
    }
  }

  // --- Generated activities (kids_activities.dart) ---
  // All content is verbatim from the local mushaf/adhkar data; wrong
  // answers only invite a gentle retry — no star loss, no timer, no
  // comparison with anyone.

  static const _activityCards = <(KidsActivityKind, IconData, String)>[
    (KidsActivityKind.letterStart, Icons.abc, 'حرف وكلمة'),
    (KidsActivityKind.wordFind, Icons.search, 'ابحث عن الكلمة'),
    (KidsActivityKind.wordCount, Icons.pin_outlined, 'عدّ كلمات الآية'),
    (KidsActivityKind.ayahOrder, Icons.swap_horiz, 'رتّب كلمات الآية'),
    (KidsActivityKind.dhikrCount, Icons.fingerprint, 'عدّاد ذكر قصير'),
    (KidsActivityKind.missingWord, Icons.spellcheck, 'الكلمة الناقصة'),
    (KidsActivityKind.ayahEnding, Icons.menu_book_outlined, 'نهاية الآية'),
    (KidsActivityKind.wordMemory, Icons.psychology_outlined, 'ذاكرة الكلمات'),
    (KidsActivityKind.repeatedWord, Icons.repeat, 'عدّ الكلمة المتكررة'),
    (
      KidsActivityKind.surahOrder,
      Icons.format_list_numbered,
      'رتّب آيات السورة',
    ),
  ];

  String _activityTitle(KidsActivityKind kind) => switch (kind) {
    KidsActivityKind.letterStart => 'حرف وكلمة',
    KidsActivityKind.wordFind => 'ابحث عن الكلمة',
    KidsActivityKind.wordCount => 'عدّ كلمات الآية',
    KidsActivityKind.ayahOrder => 'رتّب كلمات الآية',
    KidsActivityKind.dhikrCount => 'عدّاد ذكر قصير',
    KidsActivityKind.missingWord => 'الكلمة الناقصة',
    KidsActivityKind.ayahEnding => 'نهاية الآية',
    KidsActivityKind.wordMemory => 'ذاكرة الكلمات',
    KidsActivityKind.repeatedWord => 'عدّ الكلمة المتكررة',
    KidsActivityKind.surahOrder => 'رتّب آيات السورة',
  };

  void _nextActivity() {
    setState(() {
      _activitySeed++;
      _activityFeedback = null;
      _activityDone = false;
      _orderSelected.clear();
      _memoryHidden = false;
    });
  }

  Future<void> _completeActivity(KidsState state, String activityId) async {
    final earned = state.profile!.completeActivity(activityId);
    // Done synchronously, before saving: otherwise rapid taps keep
    // answering (the dhikr counter ran past its repeat), a wrong
    // tap could overwrite the praise, and «ابدأ من جديد» tapped
    // during the save was undone when the save landed.
    setState(() {
      _activityDone = true;
      _activityFeedback = earned > 0
          ? 'أحسنت! نجمة جديدة لك'
          : 'أحسنت! قراءة جميلة';
    });
    await _saveQuietly();
  }

  Widget _activityView(
    KidsPalette p,
    KidsState state,
    QuranData data,
    KidsActivityKind kind,
  ) {
    final profile = state.profile!;
    return ListView(
      padding: const EdgeInsets.all(DsSpacing.xl),
      children: [
        Row(
          children: [
            IconButton(
              iconSize: 36,
              tooltip: 'رجوع للأنشطة'.tr(context.language),
              icon: const Icon(Icons.arrow_back),
              onPressed: () => setState(() {
                _openActivity = null;
                _openDhikr = null;
                _activityFeedback = null;
                _activityDone = false;
                _orderSelected.clear();
                _memoryHidden = false;
              }),
            ),
            Expanded(
              child: Text(
                _activityTitle(kind).tr(context.language),
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                  color: p.text,
                ),
              ),
            ),
            Icon(Icons.star, size: 32, color: p.accent),
            const SizedBox(width: 6),
            Text(
              context.digits(profile.stars),
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w900,
                color: p.text,
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpacing.lg),
        switch (kind) {
          KidsActivityKind.letterStart ||
          KidsActivityKind.wordFind ||
          KidsActivityKind.wordCount ||
          KidsActivityKind.missingWord ||
          KidsActivityKind.ayahEnding ||
          KidsActivityKind.wordMemory ||
          KidsActivityKind.repeatedWord => _choiceActivityView(
            p,
            state,
            data,
            kind,
          ),
          KidsActivityKind.ayahOrder => _orderActivityView(p, state, data),
          KidsActivityKind.surahOrder => _surahOrderActivityView(
            p,
            state,
            data,
          ),
          KidsActivityKind.dhikrCount => _dhikrActivityView(p, state),
        },
        if (_activityFeedback != null) ...[
          const SizedBox(height: 18),
          Text(
            _activityFeedback!.tr(context.language),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: p.primary,
            ),
          ),
        ],
        if (_activityDone && kind != KidsActivityKind.dhikrCount) ...[
          const SizedBox(height: DsSpacing.lg),
          _bigButton(
            p,
            label: 'نشاط آخر'.tr(context.language),
            onPressed: _nextActivity,
          ),
        ],
      ],
    );
  }

  Widget _sourceLine(KidsPalette p, String surahName, int ayah) => Text(
    ayah == 0
        ? 'من سورة {0}'.trf(context.language, [surahName])
        : 'من سورة {0}، الآية {1}'.trf(context.language, [surahName, ayah]),
    textAlign: TextAlign.center,
    style: TextStyle(fontSize: 16, color: p.muted),
  );

  Widget _choiceActivityView(
    KidsPalette p,
    KidsState state,
    QuranData data,
    KidsActivityKind kind,
  ) {
    final activity = switch (kind) {
      KidsActivityKind.letterStart => letterStartActivity(
        data,
        seed: _activitySeed,
      ),
      KidsActivityKind.wordFind => wordFindActivity(data, seed: _activitySeed),
      KidsActivityKind.missingWord => missingWordActivity(
        data,
        seed: _activitySeed,
      ),
      KidsActivityKind.ayahEnding => ayahEndingActivity(
        data,
        seed: _activitySeed,
      ),
      KidsActivityKind.wordMemory => wordMemoryActivity(
        data,
        seed: _activitySeed,
      ),
      KidsActivityKind.repeatedWord => repeatedWordActivity(
        data,
        seed: _activitySeed,
      ),
      _ => wordCountActivity(data, seed: _activitySeed),
    };
    if (activity == null) {
      return Text(
        'لا نشاط متاحًا الآن.'.tr(context.language),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 22, color: p.text),
      );
    }
    // ذاكرة الكلمات: الآية ظاهرة حتى يطلب الطفل إخفاءها بنفسه
    // (لا مؤقت)، وتعود للظهور عند الطلب أو بعد الإتمام.
    final memoryWaiting =
        kind == KidsActivityKind.wordMemory && !_memoryHidden && !_activityDone;
    final question = switch (kind) {
      KidsActivityKind.letterStart => 'أي كلمة تبدأ بحرف {0}؟'.trf(
        context.language,
        [activity.prompt],
      ),
      KidsActivityKind.wordFind => 'ابحث عن نفس الكلمة'.tr(context.language),
      KidsActivityKind.missingWord => 'ما الكلمة الناقصة؟'.tr(context.language),
      KidsActivityKind.ayahEnding => 'ما نهاية الآية؟'.tr(context.language),
      KidsActivityKind.wordMemory =>
        memoryWaiting
            ? 'اقرأ الآية جيدًا، ثم أخفِها عندما تكون جاهزًا'.tr(
                context.language,
              )
            : 'أي كلمة كانت في الآية؟'.tr(context.language),
      KidsActivityKind.repeatedWord => 'كم مرة تظهر كلمة {0} في السورة؟'.trf(
        context.language,
        [activity.promptWord ?? ''],
      ),
      _ => 'كم كلمة في هذه الآية؟'.tr(context.language),
    };
    final showPrompt =
        kind != KidsActivityKind.letterStart &&
        !(kind == KidsActivityKind.wordMemory &&
            _memoryHidden &&
            !_activityDone);
    return _bigCard(
      p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            question,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: p.text,
            ),
          ),
          if (showPrompt) ...[
            const SizedBox(height: 14),
            Text(
              activity.prompt,
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'AmiriQuran',
                fontSize: kind == KidsActivityKind.repeatedWord ? 30 : 38,
                height: 1.9,
                color: p.text,
              ),
            ),
          ],
          const SizedBox(height: DsSpacing.sm),
          _sourceLine(p, activity.surahName, activity.ayah),
          const SizedBox(height: 18),
          if (memoryWaiting)
            _bigButton(
              p,
              label: 'أنا جاهز، أخفِ الآية'.tr(context.language),
              onPressed: () => setState(() => _memoryHidden = true),
            )
          else ...[
            for (var i = 0; i < activity.options.length; i++) ...[
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(76),
                  backgroundColor: p.surface,
                  foregroundColor: p.text,
                  textStyle: TextStyle(
                    fontFamily: 'AmiriQuran',
                    fontSize: kind == KidsActivityKind.ayahEnding ? 26 : 32,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onPressed: _activityDone
                    ? null
                    : () {
                        if (!activity.isCorrect(i)) {
                          setState(
                            () => _activityFeedback = 'قريب! حاول مرة أخرى',
                          );
                          return;
                        }
                        _completeActivity(state, activity.id);
                      },
                child: Text(
                  activity.options[i],
                  textDirection: TextDirection.rtl,
                ),
              ),
              const SizedBox(height: DsSpacing.md),
            ],
            if (kind == KidsActivityKind.wordMemory && !_activityDone)
              _bigButton(
                p,
                label: 'أظهر الآية من جديد'.tr(context.language),
                onPressed: () => setState(() {
                  _memoryHidden = false;
                  _activityFeedback = null;
                }),
              ),
          ],
        ],
      ),
    );
  }

  Widget _orderActivityView(KidsPalette p, KidsState state, QuranData data) {
    final activity = ayahOrderActivity(data, seed: _activitySeed);
    if (activity == null) {
      return Text(
        'لا نشاط متاحًا الآن.'.tr(context.language),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 22, color: p.text),
      );
    }
    final selectedText = _orderSelected.isEmpty
        ? 'اختر الكلمات بالترتيب'.tr(context.language)
        : [for (final i in _orderSelected) activity.words[i]].join(' ');
    return _bigCard(
      p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'رتّب كلمات الآية'.tr(context.language),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: p.text,
            ),
          ),
          const SizedBox(height: 14),
          Semantics(
            liveRegion: true,
            child: Text(
              selectedText,
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'AmiriQuran',
                fontSize: 34,
                height: 1.9,
                color: _orderSelected.isEmpty ? p.muted : p.text,
              ),
            ),
          ),
          const SizedBox(height: DsSpacing.sm),
          _sourceLine(p, activity.surahName, activity.ayah),
          const SizedBox(height: 18),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: DsSpacing.md,
            runSpacing: DsSpacing.md,
            children: [
              for (final index in activity.shuffledIndices)
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(120, 72),
                    backgroundColor: p.surface,
                    foregroundColor: p.text,
                    textStyle: const TextStyle(
                      fontFamily: 'AmiriQuran',
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  onPressed: _activityDone || _orderSelected.contains(index)
                      ? null
                      : () {
                          setState(() {
                            _orderSelected.add(index);
                            _activityFeedback = null;
                          });
                          if (_orderSelected.length == activity.words.length) {
                            if (activity.isCorrectOrder(_orderSelected)) {
                              _completeActivity(state, activity.id);
                            } else {
                              setState(() {
                                _activityFeedback = 'قريب! حاول مرة أخرى';
                                _orderSelected.clear();
                              });
                            }
                          }
                        },
                  child: Text(
                    activity.words[index],
                    textDirection: TextDirection.rtl,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: DsSpacing.md,
            runSpacing: DsSpacing.md,
            children: [
              _bigButton(
                p,
                label: 'امسح آخر كلمة'.tr(context.language),
                onPressed: _orderSelected.isEmpty || _activityDone
                    ? null
                    : () => setState(() => _orderSelected.removeLast()),
              ),
              _bigButton(
                p,
                label: 'ابدأ من جديد'.tr(context.language),
                onPressed: () => setState(() {
                  _orderSelected.clear();
                  _activityFeedback = null;
                  _activityDone = false;
                }),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _surahOrderActivityView(
    KidsPalette p,
    KidsState state,
    QuranData data,
  ) {
    final activity = surahOrderActivity(data, seed: _activitySeed);
    if (activity == null) {
      return Text(
        'لا نشاط متاحًا الآن.'.tr(context.language),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 22, color: p.text),
      );
    }
    return _bigCard(
      p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'رتّب آيات السورة'.tr(context.language),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: p.text,
            ),
          ),
          const SizedBox(height: DsSpacing.sm),
          _sourceLine(p, activity.surahName, 0),
          const SizedBox(height: 10),
          Semantics(
            liveRegion: true,
            child: Text(
              'اخترت {0} من {1}'.trf(context.language, [
                _orderSelected.length,
                activity.ayahs.length,
              ]),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 20, color: p.muted),
            ),
          ),
          const SizedBox(height: 18),
          for (final index in activity.shuffledIndices) ...[
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(84),
                backgroundColor: p.surface,
                foregroundColor: p.text,
                textStyle: const TextStyle(
                  fontFamily: 'AmiriQuran',
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
              onPressed: _activityDone || _orderSelected.contains(index)
                  ? null
                  : () {
                      setState(() {
                        _orderSelected.add(index);
                        _activityFeedback = null;
                      });
                      if (_orderSelected.length == activity.ayahs.length) {
                        if (activity.isCorrectOrder(_orderSelected)) {
                          _completeActivity(state, activity.id);
                        } else {
                          setState(() {
                            _activityFeedback = 'قريب! حاول مرة أخرى';
                            _orderSelected.clear();
                          });
                        }
                      }
                    },
              child: Row(
                children: [
                  // رقم الاختيار خارج نص الآية نفسه.
                  SizedBox(
                    width: 36,
                    child: Text(
                      _orderSelected.contains(index)
                          ? '${_orderSelected.indexOf(index) + 1}'
                          : '',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 24, color: p.primary),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      activity.ayahs[index],
                      textDirection: TextDirection.rtl,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(width: 36),
                ],
              ),
            ),
            const SizedBox(height: DsSpacing.md),
          ],
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: DsSpacing.md,
            runSpacing: DsSpacing.md,
            children: [
              _bigButton(
                p,
                label: 'امسح آخر آية'.tr(context.language),
                onPressed: _orderSelected.isEmpty || _activityDone
                    ? null
                    : () => setState(() => _orderSelected.removeLast()),
              ),
              _bigButton(
                p,
                label: 'ابدأ من جديد'.tr(context.language),
                onPressed: () => setState(() {
                  _orderSelected.clear();
                  _activityFeedback = null;
                  _activityDone = false;
                }),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dhikrActivityView(KidsPalette p, KidsState state) {
    final adhkar = _adhkar;
    if (adhkar == null) {
      return Text(
        'لا نشاط متاحًا الآن.'.tr(context.language),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 22, color: p.text),
      );
    }
    final open = _openDhikr;
    if (open == null) {
      final items = kidsShortAdhkar(adhkar);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'اختر ذكرًا قصيرًا وعدّه بهدوء'.tr(context.language),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: p.text,
            ),
          ),
          const SizedBox(height: DsSpacing.lg),
          for (final item in items) ...[
            _bigCard(
              p,
              onTap: () => setState(() {
                _openDhikr = item;
                _dhikrCount = 0;
                _activityFeedback = null;
                _activityDone = false;
              }),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    item.dhikr.text,
                    textDirection: TextDirection.rtl,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'AmiriQuran',
                      fontSize: 30,
                      height: 1.9,
                      color: p.text,
                    ),
                  ),
                  const SizedBox(height: DsSpacing.sm),
                  Text(
                    '{0} • {1} • ×{2}'.trf(context.language, [
                      item.categoryTitle.tr(context.language),
                      item.dhikr.reference ?? '',
                      item.dhikr.repeat,
                    ]),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, color: p.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
        ],
      );
    }
    final repeat = open.dhikr.repeat;
    return _bigCard(
      p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            open.dhikr.text,
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'AmiriQuran',
              fontSize: 36,
              height: 1.9,
              color: p.text,
            ),
          ),
          const SizedBox(height: DsSpacing.sm),
          Text(
            '{0} • {1}'.trf(context.language, [
              open.categoryTitle.tr(context.language),
              open.dhikr.reference ?? '',
            ]),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, color: p.muted),
          ),
          const SizedBox(height: 18),
          Semantics(
            liveRegion: true,
            label: '{0} من {1}'.trf(context.language, [_dhikrCount, repeat]),
            child: Text(
              '$_dhikrCount / $repeat',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 44,
                fontWeight: FontWeight.w900,
                color: p.text,
              ),
            ),
          ),
          const SizedBox(height: DsSpacing.lg),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(96),
              textStyle: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
              ),
            ),
            onPressed: _activityDone || _dhikrCount >= repeat
                ? null
                : () {
                    // Capped at the source repeat: the counter must
                    // never show more than the dhikr asks for.
                    setState(() => _dhikrCount++);
                    if (_dhikrCount >= repeat) {
                      _completeActivity(state, open.id);
                    }
                  },
            child: Text('اضغط للعدّ'.tr(context.language)),
          ),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: DsSpacing.md,
            runSpacing: DsSpacing.md,
            children: [
              _bigButton(
                p,
                label: 'عدّ من جديد'.tr(context.language),
                onPressed: () => setState(() {
                  _dhikrCount = 0;
                  _activityFeedback = null;
                  _activityDone = false;
                }),
              ),
              _bigButton(
                p,
                label: 'ذكر آخر'.tr(context.language),
                onPressed: () => setState(() {
                  _openDhikr = null;
                  _dhikrCount = 0;
                  _activityFeedback = null;
                  _activityDone = false;
                }),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // --- Parent PIN gates ---

  Future<bool> _askPin(KidsPalette p, String title) async {
    // قبل حسم القفل (تحميل جارٍ) لا حوار PIN: لا حالة للتحقق
    // منها بعد، والرجوع نفسه محجوب حتى يستقر التحميل. الشرط
    // وجود قفل فعلي لا اكتمال الإعداد: قفل بلا ملف (إنقاذ
    // جزئي) ما زال رقم ولي أمر يجب التحقق منه قبل استبداله.
    if (_pinDialogOpen || _state?.lock.hasPin != true) return false;
    _pinDialogOpen = true;
    try {
      return await _askPinDialog(p, title);
    } finally {
      _pinDialogOpen = false;
    }
  }

  Future<bool> _askPinDialog(KidsPalette p, String title) async {
    final controller = _pinController..clear();
    String? error;
    var busy = false;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => Directionality(
          textDirection: context.language.textDirection,
          child: AlertDialog(
            title: Text(title, style: const TextStyle(fontSize: 22)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  autofocus: true,
                  style: const TextStyle(fontSize: 24),
                  decoration: InputDecoration(
                    labelText: 'الرقم السري لولي الأمر'.tr(context.language),
                    border: OutlineInputBorder(),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    error!,
                    style: TextStyle(
                      fontSize: 16,
                      color: ensureContrast(p.accent, p.surface),
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                // إلغاء أثناء تحقق/حفظ جارٍ كان يغلق الحوار ثم
                // يصل نجاح التحقق فيغلق الصفحة تحتها بpop ثانٍ.
                onPressed: busy
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: Text(
                  'إلغاء'.tr(context.language),
                  style: TextStyle(fontSize: 18),
                ),
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        // نقرة مزدوجة أثناء حفظ الحارس: تحقق ثانٍ
                        // كان يضاعف عدّ الفشل أو يغلق بpop ثانٍ
                        // الصفحة تحت الحوار بعد نجاح الأول.
                        if (busy) return;
                        setLocal(() => busy = true);
                        // Escalating delay survives cancel/reopen:
                        // an attempt inside the wait is not verified
                        // and does not extend the wait (spamming must
                        // not lock the parent out indefinitely).
                        if (_pinLocked) {
                          setLocal(() {
                            busy = false;
                            error = 'الرقم غير صحيح، حاول مجددًا.'.tr(
                              context.language,
                            );
                          });
                          return;
                        }
                        if (_state!.lock.verify(controller.text.trim())) {
                          _pinFailures = 0;
                          _pinLocked = false;
                          _pinLockTimer?.cancel();
                          _pinLockTimer = null;
                          await _persistPinGuard();
                          busy = false;
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                          return;
                        }
                        _pinFailures++;
                        setLocal(
                          () => error = 'الرقم غير صحيح، حاول مجددًا.'.tr(
                            context.language,
                          ),
                        );
                        // Brute-force friction: from the 3rd failure,
                        // wait 2s, 4s, 8s... capped at 30s. The
                        // count and wait end are persisted before
                        // the wait, so restarting the app inside
                        // it does not reset either.
                        if (_pinFailures >= 3) {
                          final seconds = _pinFailures >= 7
                              ? 30
                              : 1 << (_pinFailures - 2);
                          _pinLocked = true;
                          _pinLockTimer?.cancel();
                          _pinLockTimer = Timer(Duration(seconds: seconds), () {
                            _pinLocked = false;
                            _pinLockTimer = null;
                          });
                          await _persistPinGuard(
                            lockedUntilMs: DateTime.now()
                                .add(Duration(seconds: seconds))
                                .millisecondsSinceEpoch,
                          );
                          // الانتظار نفسه قابل للإلغاء وإعادة
                          // الفتح (الحارس محفوظ ويبقى ساريًا)؛
                          // المحظور هو الإلغاء أثناء التحقق/الحفظ.
                          if (dialogContext.mounted) {
                            setLocal(() => busy = false);
                          }
                          await Future<void>.delayed(
                            Duration(seconds: seconds),
                          );
                        } else {
                          // حتى قبل بدء التأخير: العدد محفوظ،
                          // فإعادة الفتح لا تمنح محاولتين
                          // مجانيتين جديدتين كل مرة.
                          await _persistPinGuard();
                        }
                        if (dialogContext.mounted) {
                          setLocal(() => busy = false);
                        }
                      },
                child: Text(
                  'تأكيد'.tr(context.language),
                  style: TextStyle(fontSize: 18),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    controller.clear();
    return ok ?? false;
  }

  Future<void> _askPinToExit(KidsPalette p) async {
    if (await _askPin(p, 'الخروج من وضع الأطفال'.tr(context.language)) &&
        mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _askPinForSettings(KidsPalette p) async {
    if (!await _askPin(p, 'إعدادات ولي الأمر'.tr(context.language)) ||
        !mounted) {
      return;
    }
    final state = _state!;
    final profile = state.profile!;
    final nickname = _settingsNickname..text = profile.nickname;
    final age = _settingsAge..text = profile.approxAge?.toString() ?? '';
    final newPin = _settingsNewPin..clear();
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => Directionality(
          textDirection: context.language.textDirection,
          child: AlertDialog(
            title: Text(
              'إعدادات ولي الأمر'.tr(context.language),
              style: TextStyle(fontSize: 22),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nickname,
                    style: const TextStyle(fontSize: 20),
                    decoration: InputDecoration(
                      labelText: 'اسم مستعار (اختياري)'.tr(context.language),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    controller: age,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(fontSize: 20),
                    decoration: InputDecoration(
                      labelText: 'العمر التقريبي (اختياري)'.tr(
                        context.language,
                      ),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: DsSpacing.md),
                  TextField(
                    controller: newPin,
                    keyboardType: TextInputType.number,
                    obscureText: true,
                    style: const TextStyle(fontSize: 20),
                    decoration: InputDecoration(
                      labelText: 'رقم سري جديد (اتركه فارغًا للإبقاء)'.tr(
                        context.language,
                      ),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      error!,
                      style: TextStyle(
                        fontSize: 16,
                        color: ensureContrast(p.accent, p.surface),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  // Parent-only full deletion of the local profile +
                  // PIN — behind an explicit confirmation, since it
                  // irreversibly erases stars and progress and sits
                  // one tap away from «إلغاء».
                  final confirmed = await showDialog<bool>(
                    context: dialogContext,
                    builder: (confirmContext) => Directionality(
                      textDirection: context.language.textDirection,
                      child: AlertDialog(
                        title: Text(
                          'حذف ملف الطفل؟'.tr(context.language),
                          style: const TextStyle(fontSize: 22),
                        ),
                        content: Text(
                          'سيُحذف ملف الطفل ونجومه وتقدمه ورقم ولي الأمر من هذا الجهاز نهائيًا، ولا يمكن التراجع.'
                              .tr(context.language),
                          style: const TextStyle(fontSize: 17, height: 1.6),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () =>
                                Navigator.of(confirmContext).pop(false),
                            child: Text(
                              'إلغاء'.tr(context.language),
                              style: const TextStyle(fontSize: 18),
                            ),
                          ),
                          FilledButton(
                            key: const ValueKey('kids-delete-profile-confirm'),
                            onPressed: () =>
                                Navigator.of(confirmContext).pop(true),
                            child: Text(
                              'حذف'.tr(context.language),
                              style: const TextStyle(fontSize: 18),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                  if (confirmed != true) return;
                  final deletedProfile = state.profile;
                  final deletedSalt = state.lock.saltHex;
                  final deletedHash = state.lock.hashHex;
                  final deletedIterations = state.lock.iterations;
                  final deletedFailures = state.pinFailures;
                  final deletedLockedUntil = state.pinLockedUntilMs;
                  state.profile = null;
                  state.lock
                    ..saltHex = null
                    ..hashHex = null;
                  state.pinFailures = 0;
                  state.pinLockedUntilMs = null;
                  if (!await _save()) {
                    // حذف لم يصل القرص ليس حذفًا: يعود الملف
                    // والقفل كما كانا ويبقى الحوار مع الخطأ،
                    // فلا يظن الولي أن بيانات الطفل مُسحت.
                    state.profile = deletedProfile;
                    state.lock
                      ..saltHex = deletedSalt
                      ..hashHex = deletedHash
                      ..iterations = deletedIterations;
                    state.pinFailures = deletedFailures;
                    state.pinLockedUntilMs = deletedLockedUntil;
                    setLocal(
                      () => error = 'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'
                          .tr(context.language),
                    );
                    return;
                  }
                  // الحذف النهائي يشمل نسخة بيانات الأطفال داخل
                  // نسختي الأمان/الترقية على الجهاز (المخزن
                  // الافتراضي فقط؛ مخزن محقون للاختبار لا نسخ
                  // له في التفضيلات). فشل التنقية يُعلن ولا
                  // يُغلق الحوار بادعاء حذف مكتمل.
                  if (widget.store == null) {
                    var scrubbed = false;
                    try {
                      scrubbed = await scrubKeyFromLocalCopies(
                        await SharedPreferences.getInstance(),
                        'isghaa.kids.v1',
                      );
                    } catch (_) {
                      scrubbed = false;
                    }
                    if (!scrubbed) {
                      setLocal(
                        () => error = 'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'
                            .tr(context.language),
                      );
                      return;
                    }
                  }
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop();
                  }
                  if (mounted) {
                    setState(() {
                      _openSurah = null;
                      _openActivity = null;
                      _openDhikr = null;
                      _orderSelected.clear();
                      _setupConsent = false;
                      _pinFailures = 0;
                      _pinLocked = false;
                      _pinLockTimer?.cancel();
                      _pinLockTimer = null;
                    });
                  }
                },
                child: Text(
                  'حذف الملف الشخصي'.tr(context.language),
                  style: TextStyle(fontSize: 18),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(
                  'إلغاء'.tr(context.language),
                  style: TextStyle(fontSize: 18),
                ),
              ),
              FilledButton(
                onPressed: () async {
                  // Same bounds as first setup: the settings path
                  // must not store what setup would refuse.
                  if (nickname.text.trim().runes.length > 30) {
                    setLocal(
                      () => error = 'الاسم المستعار حتى ٣٠ حرفًا.'.tr(
                        context.language,
                      ),
                    );
                    return;
                  }
                  final ageValue = parseLocalizedInt(age.text);
                  if (age.text.trim().isNotEmpty &&
                      (ageValue == null || ageValue < 3 || ageValue > 17)) {
                    setLocal(
                      () => error = 'العمر من ٣ إلى ١٧ أو فارغ.'.tr(
                        context.language,
                      ),
                    );
                    return;
                  }
                  if (newPin.text.trim().isNotEmpty &&
                      !ParentLock.isValidPin(newPin.text)) {
                    setLocal(
                      () => error = 'الرقم السري من ٤ إلى ٨ أرقام.'.tr(
                        context.language,
                      ),
                    );
                    return;
                  }
                  if (newPin.text.trim().isNotEmpty &&
                      ParentLock.isWeakPin(newPin.text)) {
                    setLocal(
                      () => error = 'اختر رقمًا أقل توقّعًا: لا أرقام متطابقة ولا متسلسلة مثل ١٢٣٤.'
                          .tr(context.language),
                    );
                    return;
                  }
                  final previousNickname = profile.nickname;
                  final previousAge = profile.approxAge;
                  final previousSalt = state.lock.saltHex;
                  final previousHash = state.lock.hashHex;
                  final previousIterations = state.lock.iterations;
                  profile.nickname = nickname.text.trim();
                  profile.approxAge = age.text.trim().isEmpty ? null : ageValue;
                  if (newPin.text.trim().isNotEmpty) {
                    state.lock.setPin(newPin.text);
                  }
                  if (!await _save()) {
                    profile.nickname = previousNickname;
                    profile.approxAge = previousAge;
                    state.lock
                      ..saltHex = previousSalt
                      ..hashHex = previousHash
                      ..iterations = previousIterations;
                    setLocal(
                      () => error = 'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'
                          .tr(context.language),
                    );
                    return;
                  }
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop();
                  }
                  if (mounted) setState(() {});
                },
                child: Text(
                  'حفظ'.tr(context.language),
                  style: TextStyle(fontSize: 18),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    newPin.clear();
  }

  // --- Big, kid-friendly building blocks ---

  Widget _bigCard(KidsPalette p, {required Widget child, VoidCallback? onTap}) {
    final card = Container(
      constraints: const BoxConstraints(minHeight: 88),
      padding: const EdgeInsets.all(DsSpacing.xl),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(DsRadius.xl),
      ),
      child: child,
    );
    if (onTap == null) return card;
    // البطاقة الكبيرة زر واحد لقارئ الشاشة بمحتواها مدمجًا.
    return Semantics(
      button: true,
      child: MergeSemantics(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(DsRadius.xl),
          child: card,
        ),
      ),
    );
  }

  Widget _bigButton(
    KidsPalette p, {
    required String label,
    required VoidCallback? onPressed,
  }) {
    return FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size(180, 64),
        backgroundColor: p.primary,
        textStyle: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}
