/// صفحة «المشغل المحلي» في «إصغاء».
///
/// تشغّل فقط صوتًا على جهاز المستخدم: تسجيلاته داخل التطبيق،
/// ودروسًا مسجلة محليًا، وملفات يختارها بنفسه من جهازه (تُنسخ
/// إلى مجلد التطبيق). لا قرّاء ولا تسجيلات خارجية حتى تكتمل
/// تراخيصها ومراجعتها — والواجهة تقول ذلك صراحة.
///
/// الربط من درج «المجمع»: `const LocalPlayerPage()`، أو مرّر
/// [palette] مبنية من Palette التطبيق كما في صفحات أخرى.
library;

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart' show LiveRegionText, ensureContrastOnAll;
import 'audio_library.dart' show formatBytes;
import 'local_player.dart';
import 'i18n.dart';

/// ألوان بسيطة تُبنى من Palette التطبيق عند الربط، وإلا من ثيم
/// Material الحالي (نفس أسلوب صفحتَي «الحلقات» و«العائلة»).
class LocalPlayerPalette {
  const LocalPlayerPalette({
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

class LocalPlayerPage extends StatefulWidget {
  const LocalPlayerPage({
    super.key,
    this.palette,
    this.controller,
    this.picker,
    this.scanner,
  });

  final LocalPlayerPalette? palette;

  /// Injectable for tests; defaults to an audioplayers-backed player.
  /// When injected, ownership stays with the caller (not disposed here).
  final LocalPlayerController? controller;

  /// Injectable for tests; defaults to the system file picker.
  final LocalAudioPicker? picker;

  /// Injectable for tests; defaults to scanning the app folders
  /// (recordings / lessons / audio under app documents).
  final Future<List<LocalAudioItem>> Function()? scanner;

  @override
  State<LocalPlayerPage> createState() => _LocalPlayerPageState();
}

class _LocalPlayerPageState extends State<LocalPlayerPage> {
  late final LocalPlayerController _controller =
      widget.controller ??
      LocalPlayerController(player: AudioplayersLocalPlayer());
  late final LocalAudioPicker _picker =
      widget.picker ?? DeviceLocalAudioPicker();

  bool _scanning = true;
  bool _picking = false;
  String? _notice;

  /// قيمة شريط التقديم أثناء السحب، قبل تنفيذ التقديم فعليًا.
  double? _dragProgress;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  @override
  void dispose() {
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    setState(() => _scanning = true);
    try {
      final items =
          await (widget.scanner ??
              () async => scanLocalAudio(await defaultLocalAudioDirs()))();
      await _controller.setItems(items);
      if (mounted) setState(() => _notice = null);
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => _notice = 'تعذّر قراءة مجلدات الصوت المحلية. ({0})'.trf(
            context.language,
            [e],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _pick() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final result = await _picker.pickAndImport();
      if (!mounted) return;
      if (result.items.isEmpty && result.skipped == 0) {
        setState(() => _notice = null); // ألغى المستخدم الاختيار.
        return;
      }
      final added = _controller.addItems(result.items);
      setState(() {
        _notice = [
          if (added > 0)
            'أُضيف {0} {1} من جهازك ونُسخ إلى مجلد التطبيق.'.trf(
              context.language,
              [
                added,
                added == 1
                    ? 'ملف'.tr(context.language)
                    : 'ملفات'.tr(context.language),
              ],
            ),
          if (added == 0 && result.items.isNotEmpty)
            'الملفات المختارة موجودة في القائمة أصلًا.'.tr(context.language),
          if (result.skipped > 0)
            'تعذّر نسخ {0} {1} فتُرك.'.trf(context.language, [
              result.skipped,
              result.skipped == 1
                  ? 'ملف'.tr(context.language)
                  : 'ملفات'.tr(context.language),
            ]),
        ].join(' ');
      });
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => _notice = 'تعذّر فتح منتقي الملفات. ({0})'.trf(
            context.language,
            [e],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  LocalPlayerPalette _palette(BuildContext context) {
    if (widget.palette != null) return widget.palette!;
    final scheme = Theme.of(context).colorScheme;
    return LocalPlayerPalette(
      background: scheme.surface,
      surface: scheme.surfaceContainerHighest,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _palette(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        backgroundColor: p.background,
        appBar: AppBar(
          backgroundColor: p.background,
          foregroundColor: p.text,
          elevation: 0,
          title: Text('المشغل المحلي'.tr(context.language)),
        ),
        body: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) {
            final c = _controller;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                _noteCard(p),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _picking ? null : _pick,
                        icon: _picking
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.folder_open_outlined),
                        label: Text(
                          'اختر ملفات صوت من جهازك'.tr(context.language),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: _scanning ? null : _scan,
                      icon: const Icon(Icons.refresh),
                      label: Text('تحديث'.tr(context.language)),
                    ),
                  ],
                ),
                if (_notice != null) ...[
                  const SizedBox(height: 10),
                  Text(_notice!, style: TextStyle(color: p.muted)),
                ],
                if (c.current != null) ...[
                  const SizedBox(height: 16),
                  _nowPlayingCard(p, c),
                ],
                const SizedBox(height: 20),
                Text(
                  'ملفاتك المحلية ({0})'.trf(context.language, [
                    c.items.length,
                  ]),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: 10),
                if (_scanning)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (c.items.isEmpty)
                  _emptyCard(p)
                else
                  for (final item in c.items) ...[
                    _itemCard(p, c, item),
                    const SizedBox(height: 10),
                  ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _noteCard(LocalPlayerPalette p) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        'هذا المشغل لصوتك أنت: تسجيلاتك داخل التطبيق، ودروس مسجلة موجودة على جهازك، وملفات تختارها بنفسك فتُنسخ إلى مجلد التطبيق. لا توجد هنا تسجيلات قرّاء أو محتوى خارجي؛ ذلك ينتظر تراخيصه ومراجعته قبل أي إضافة.'
            .tr(context.language),
        style: TextStyle(color: p.muted, height: 1.7),
      ),
    );
  }

  Widget _emptyCard(LocalPlayerPalette p) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        'لا ملفات صوت محلية بعد. سجّل تلاوتك من قسم التسميع فتظهر هنا، أو اختر ملفات صوت من جهازك بالزر أعلاه.'
            .tr(context.language),
        style: TextStyle(color: p.muted, height: 1.7),
      ),
    );
  }

  Widget _nowPlayingCard(LocalPlayerPalette p, LocalPlayerController c) {
    final item = c.current!;
    final duration = c.duration;
    final progress = _dragProgress ?? c.progress;
    final shownPosition = _dragProgress == null
        ? c.position
        : Duration(
            milliseconds: (duration.inMilliseconds * _dragProgress!).round(),
          );
    final isError = c.phase == LocalPlayerPhase.error;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.accent.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.name,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: p.text,
            ),
          ),
          const SizedBox(height: 4),
          // حالة التشغيل/الخطأ تُعلن لقارئ الشاشة فور تغيّرها،
          // ولون الخطأ من الثيم (أحمر خام كان 3.1–3.7:1 في
          // الثيمات الفاتحة، تحت حد النص 4.5:1).
          LiveRegionText(
            '${item.source.labelFor(context.language)} • ${c.phase.labelFor(context.language)}',
            style: TextStyle(
              color: isError ? Theme.of(context).colorScheme.error : p.muted,
            ),
          ),
          if (c.messageFor(context.language) != null) ...[
            const SizedBox(height: 6),
            LiveRegionText(
              c.messageFor(context.language)!,
              style: TextStyle(
                color: isError ? Theme.of(context).colorScheme.error : p.muted,
                height: 1.6,
              ),
            ),
          ],
          const SizedBox(height: 8),
          // سلايدر بلا اسم: قارئ الشاشة كان يعلن نسبة مجردة.
          Semantics(
            label: 'موضع التشغيل'.tr(context.language),
            child: Slider(
              value: progress.clamp(0.0, 1.0),
              label: '${(progress.clamp(0.0, 1.0) * 100).round()}٪',
              onChanged: duration > Duration.zero
                  ? (v) => setState(() => _dragProgress = v)
                  : null,
              onChangeEnd: duration > Duration.zero
                  ? (v) {
                      setState(() => _dragProgress = null);
                      c.seekTo(
                        Duration(
                          milliseconds: (duration.inMilliseconds * v).round(),
                        ),
                      );
                    }
                  : null,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatPlaybackDuration(shownPosition),
                style: TextStyle(color: p.muted),
              ),
              Text(
                duration > Duration.zero
                    ? formatPlaybackDuration(duration)
                    : '--:--',
                style: TextStyle(color: p.muted),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'السابق'.tr(context.language),
                onPressed: c.hasPrevious ? c.playPrevious : null,
                icon: const Icon(Icons.skip_previous),
                color: p.text,
              ),
              IconButton(
                tooltip: 'تأخير ١٠ ثوانٍ'.tr(context.language),
                onPressed: _canSeek(c)
                    ? () => c.seekBy(const Duration(seconds: -10))
                    : null,
                icon: const Icon(Icons.replay_10),
                color: p.text,
              ),
              IconButton.filled(
                tooltip: c.isPlaying
                    ? 'إيقاف مؤقت'.tr(context.language)
                    : 'تشغيل'.tr(context.language),
                onPressed: c.phase == LocalPlayerPhase.loading
                    ? null
                    : c.togglePlayPause,
                iconSize: 34,
                icon: Icon(c.isPlaying ? Icons.pause : Icons.play_arrow),
              ),
              IconButton(
                tooltip: 'تقديم ١٠ ثوانٍ'.tr(context.language),
                onPressed: _canSeek(c)
                    ? () => c.seekBy(const Duration(seconds: 10))
                    : null,
                icon: const Icon(Icons.forward_10),
                color: p.text,
              ),
              IconButton(
                tooltip: 'التالي'.tr(context.language),
                onPressed: c.hasNext ? c.playNext : null,
                icon: const Icon(Icons.skip_next),
                color: p.text,
              ),
              IconButton(
                tooltip: 'إيقاف'.tr(context.language),
                onPressed: c.stop,
                icon: const Icon(Icons.stop),
                color: p.text,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                'السرعة'.tr(context.language),
                style: TextStyle(color: p.muted),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final rate in localPlayerRates)
                      ChoiceChip(
                        label: Text(_rateLabel(rate)),
                        selected: c.rate == rate,
                        onSelected: (_) => c.setRate(rate),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  bool _canSeek(LocalPlayerController c) =>
      c.phase == LocalPlayerPhase.playing ||
      c.phase == LocalPlayerPhase.paused ||
      c.phase == LocalPlayerPhase.completed;

  String _rateLabel(double rate) {
    final text = rate == rate.roundToDouble()
        ? rate.toStringAsFixed(0)
        : rate.toString();
    return '$text×';
  }

  Widget _itemCard(
    LocalPlayerPalette p,
    LocalPlayerController c,
    LocalAudioItem item,
  ) {
    final isCurrent = c.current == item;
    final subtitle = [
      item.source.labelFor(context.language),
      if (item.bytes != null) formatBytes(item.bytes!),
      if (item.modified != null) _dateLabel(item.modified!),
    ].join(' • ');
    return Material(
      color: p.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          if (isCurrent && c.isPlaying) {
            c.pause();
          } else if (isCurrent && c.phase == LocalPlayerPhase.paused) {
            c.resume();
          } else {
            c.playItem(item);
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                isCurrent && c.isPlaying
                    ? Icons.equalizer
                    : switch (item.source) {
                        LocalAudioSource.recording => Icons.mic_outlined,
                        LocalAudioSource.lesson => Icons.play_lesson_outlined,
                        LocalAudioSource.picked => Icons.audio_file_outlined,
                      },
                color: isCurrent ? p.accent : p.muted,
                size: 28,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: isCurrent
                            ? FontWeight.w800
                            : FontWeight.w600,
                        color: p.text,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(subtitle, style: TextStyle(color: p.muted)),
                    if (isCurrent)
                      Text(
                        c.phase.labelFor(context.language),
                        style: TextStyle(
                          // accent الخام كنص يسقط في dawn/paper.
                          color: ensureContrastOnAll(p.accent, [
                            p.background,
                            p.surface,
                          ]),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'إزالة من القائمة (لا يحذف الملف)'.tr(
                  context.language,
                ),
                onPressed: () => c.removeItem(item),
                icon: const Icon(Icons.playlist_remove),
                color: p.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _dateLabel(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
