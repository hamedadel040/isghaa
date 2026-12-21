/// واجهة مكتبة القراء عربيًا RTL: قائمة القراء الثلاثة وتفاصيل كل شيخ
/// بسوره وحالات تنزيلها.
///
/// الربط (يتركه المنسق): مرّر [ReciterDownloadManager] واحدًا يعيش مع
/// التطبيق، واختياريًا [surahNames] من بيانات المصحف المحلي؛ إن لم
/// تُمرَّر تُحمَّل من [QuranData] وتظهر «سورة N» حتى تصل.
/// الإعداد الإنتاجي الحالي `ReciterDownloadManager.production()` يعطّل
/// التنزيل ويعرض رسالة التحقق من التراخيص، فلا روابط وهمية تعمل.
library;

import 'package:material_ui/material_ui.dart';

import 'accessibility.dart';
import 'audio_library.dart';
import 'quran_data.dart';
import 'reciters.dart';
import 'i18n.dart';
import 'design_system.dart';

/// ألوان بسيطة للويدجت، تُبنى من Palette التطبيق عند الربط،
/// وإن لم تُمرَّر أُخذت من ثيم Material الحالي (نفس أسلوب صفحة حول).
class RecitersPalette {
  const RecitersPalette({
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

  factory RecitersPalette.fromTheme(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RecitersPalette(
      surface: scheme.surface,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }
}

/// رسالة صريحة تظهر ما دام مصدر التسجيلات غير مفعّل.
const String kRecitersPendingMessage =
    'روابط البث والتنزيل غير مفعّلة بعد: تُفعَّل فقط بعد التحقق من مصادر تسجيلات القراء وتراخيص البث والتنزيل. الأحجام المعروضة تقديرية لما بعد التفعيل (Opus ‏24kbps).';

/// صفحة مكتبة القراء: الثلاثة الأوائل بحجم الحزمة وحالة التنزيل.
class RecitersPage extends StatelessWidget {
  const RecitersPage({
    super.key,
    required this.manager,
    this.surahNames,
    this.palette,
  });

  final ReciterDownloadManager manager;

  /// أسماء السور الـ114 بالترتيب إن توفرت عند المنسق.
  final List<String>? surahNames;
  final RecitersPalette? palette;

  @override
  Widget build(BuildContext context) {
    final p = palette ?? RecitersPalette.fromTheme(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('مكتبة القراء'.tr(context.language))),
        body: ListenableBuilder(
          listenable: manager,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(DsSpacing.lg),
            children: [
              if (!manager.downloadsEnabled) _PendingBanner(palette: p),
              Text(
                'استمع بالبث دون أن يمتلئ هاتفك، أو نزّل مصحف شيخ كاملًا (~{0} تقديريًا) للاستخدام دون اتصال، سورةً سورة قابلة للاستئناف والحذف والتثبيت.'
                    .trf(context.language, [
                      formatBytes(kReciters.first.estimatedPackageBytes),
                    ]),
                style: TextStyle(color: p.muted, height: 1.6),
              ),
              const SizedBox(height: DsSpacing.md),
              for (final profile in manager.profiles) ...[
                _ReciterCard(
                  manager: manager,
                  profile: profile,
                  palette: p,
                  onOpen: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ReciterDetailPage(
                        manager: manager,
                        profile: profile,
                        surahNames: surahNames,
                        palette: palette,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: DsSpacing.md),
              ],
              Text(
                'المحفوظ على الجهاز الآن: {0} — سقف الكاش {1} يسري على غير المثبّت فقط، والمثبّت لا يُحذف تلقائيًا.'
                    .trf(context.language, [
                      formatBytes(manager.totalStoredBytes),
                      formatBytes(manager.cacheBudgetBytes),
                    ]),
                style: TextStyle(color: p.muted, height: 1.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// تفاصيل شيخ: سوره الـ114 وحالاتها وأزرار تنزيل/إيقاف/حذف/تثبيت.
class ReciterDetailPage extends StatelessWidget {
  const ReciterDetailPage({
    super.key,
    required this.manager,
    required this.profile,
    this.surahNames,
    this.palette,
  });

  final ReciterDownloadManager manager;
  final ReciterProfile profile;
  final List<String>? surahNames;
  final RecitersPalette? palette;

  @override
  Widget build(BuildContext context) {
    final p = palette ?? RecitersPalette.fromTheme(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text(profile.nameFor(context.language))),
        body: ListenableBuilder(
          listenable: manager,
          builder: (context, _) {
            final downloaded = manager.downloadedSurahCount(profile.id);
            final remaining = manager.remainingPackageBytes(profile.id);
            final downloading = manager.isDownloading(profile.id);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!manager.downloadsEnabled) _PendingBanner(palette: p),
                      Text(
                        '{0} • {1} • حزمة المصحف ~{2} تقديريًا (Opus ‏24kbps)'
                            .trf(context.language, [
                              profile.styleFor(context.language),
                              profile.riwayaFor(context.language),
                              formatBytes(profile.estimatedPackageBytes),
                            ]),
                        style: TextStyle(color: p.muted, height: 1.6),
                      ),
                      const SizedBox(height: DsSpacing.sm),
                      LinearProgressIndicator(
                        value: manager.reciterProgress(profile.id),
                        color: p.primary,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'منزّلة {0} من ١١٤ سورة • المحفوظ {1}'.trf(
                          context.language,
                          [
                            context.language.digits(downloaded),
                            formatBytes(manager.storedBytes(profile.id)),
                          ],
                        ),
                        style: TextStyle(color: p.text),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: DsSpacing.sm,
                        runSpacing: DsSpacing.sm,
                        children: [
                          FilledButton.icon(
                            onPressed:
                                !manager.downloadsEnabled ||
                                    remaining == 0 ||
                                    downloading
                                ? null
                                : () => _confirmAndDownloadAll(
                                    context,
                                    remaining,
                                  ),
                            icon: const Icon(Icons.download),
                            label: Text(
                              remaining == 0
                                  ? 'المصحف منزّل كاملًا'.tr(context.language)
                                  : 'تنزيل المصحف كاملًا (~{0})'.trf(
                                      context.language,
                                      [formatBytes(remaining)],
                                    ),
                            ),
                          ),
                          if (downloading)
                            OutlinedButton.icon(
                              onPressed: () => manager.pauseReciter(profile.id),
                              icon: const Icon(Icons.pause),
                              label: Text('إيقاف مؤقت'.tr(context.language)),
                            ),
                          OutlinedButton.icon(
                            onPressed:
                                downloaded == 0 &&
                                    manager.storedBytes(profile.id) == 0
                                ? null
                                : () => _confirmDeleteAll(context),
                            icon: const Icon(Icons.delete_outline),
                            label: Text('حذف الكل'.tr(context.language)),
                          ),
                          // البث والتنزيل غير مفعّلين قبل التحقق من التراخيص
                          // من التراخيص: زر معطّل صريح لا رابط وهمي.
                          OutlinedButton.icon(
                            onPressed: null,
                            icon: Icon(Icons.play_arrow),
                            label: Text(
                              'استماع بالبث — بعد التحقق'.tr(context.language),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'تنزيل المصحف كاملًا يثبّت سوره فلا يحذفها سقف الكاش تلقائيًا. التنزيل المنفرد غير مثبّت حتى تثبّته بنفسك.'
                            .tr(context.language),
                        style: TextStyle(color: p.muted, height: 1.6),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(child: _surahList(context, p)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _surahList(BuildContext context, RecitersPalette p) {
    final names = surahNames;
    if (names != null) return _list(context, p, names);
    return FutureBuilder<QuranData>(
      future: QuranData.load(),
      builder: (context, snapshot) {
        final loaded = snapshot.data?.surahs.map((s) => s.name).toList();
        return _list(context, p, loaded);
      },
    );
  }

  Widget _list(BuildContext context, RecitersPalette p, List<String>? names) {
    return ListView.builder(
      itemCount: 114,
      itemBuilder: (context, index) {
        final surah = index + 1;
        final state = manager.surahState(profile.id, surah);
        final name = (names != null && names.length >= surah)
            ? names[surah - 1]
            : 'سورة {0}'.trf(context.language, [surah]);
        return _SurahTile(
          manager: manager,
          profile: profile,
          surah: surah,
          name: name,
          state: state,
          palette: p,
        );
      },
    );
  }

  Future<void> _confirmAndDownloadAll(
    BuildContext context,
    int remainingBytes,
  ) async {
    if (manager.needsWifiWarning(remainingBytes)) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => Directionality(
          textDirection: context.language.textDirection,
          child: AlertDialog(
            title: Text('تنزيل كبير — يُفضّل Wi-Fi'.tr(context.language)),
            content: Text(
              'ستنزّل نحو {0} لتلاوة {1}. يُفضّل الاتصال بـWi-Fi حتى لا تُستهلك باقة البيانات. يمكنك الإيقاف والاستئناف في أي وقت، والسور المنزّلة تبقى محفوظة.'
                  .trf(context.language, [
                    formatBytes(remainingBytes),
                    profile.nameFor(context.language),
                  ]),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text('إلغاء'.tr(context.language)),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text('تنزيل الآن'.tr(context.language)),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
    }
    await manager.downloadFullMushaf(profile.id);
  }

  Future<void> _confirmDeleteAll(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: context.language.textDirection,
        child: AlertDialog(
          title: Text('حذف كل المنزّل؟'.tr(context.language)),
          content: Text(
            'سيُحذف ما نُزّل من تلاوة {0} من الجهاز ({1})، بما فيه المثبّت. يمكنك التنزيل مجددًا لاحقًا.'
                .trf(context.language, [
                  profile.nameFor(context.language),
                  formatBytes(manager.storedBytes(profile.id)),
                ]),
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
    if (ok == true) await manager.deleteReciter(profile.id);
  }
}

class _PendingBanner extends StatelessWidget {
  const _PendingBanner({required this.palette});

  final RecitersPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(DsSpacing.md),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.accent),
        borderRadius: BorderRadius.circular(DsRadius.sm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: palette.accent),
          const SizedBox(width: DsSpacing.sm),
          Expanded(
            child: Text(
              kRecitersPendingMessage.tr(context.language),
              style: TextStyle(color: palette.text, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReciterCard extends StatelessWidget {
  const _ReciterCard({
    required this.manager,
    required this.profile,
    required this.palette,
    required this.onOpen,
  });

  final ReciterDownloadManager manager;
  final ReciterProfile profile;
  final RecitersPalette palette;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final downloaded = manager.downloadedSurahCount(profile.id);
    final downloading = manager.isDownloading(profile.id);
    return Card(
      color: palette.surface,
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.record_voice_over, color: palette.primary),
                const SizedBox(width: DsSpacing.sm),
                Expanded(
                  child: Text(
                    profile.nameFor(context.language),
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Text(
                  '~${formatBytes(profile.estimatedPackageBytes)}',
                  // accent وحده دون 4.5:1 كنص في dawn/paper.
                  style: TextStyle(
                    color: ensureContrast(palette.accent, palette.surface),
                  ),
                ),
              ],
            ),
            const SizedBox(height: DsSpacing.xs),
            Text(
              '{0} • {1} • حجم حزمة مصحف كامل تقديري عند التفعيل'.trf(
                context.language,
                [
                  profile.styleFor(context.language),
                  profile.riwayaFor(context.language),
                ],
              ),
              style: TextStyle(color: palette.muted, height: 1.6),
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: manager.reciterProgress(profile.id),
              color: palette.primary,
            ),
            const SizedBox(height: 6),
            Text(
              downloading
                  ? 'جارٍ التنزيل… منزّلة {0} من ١١٤ سورة'.trf(
                      context.language,
                      [context.language.digits(downloaded)],
                    )
                  : downloaded == 0
                  ? 'غير متاحة بعد — لا بث ولا تنزيل قبل اكتمال التراخيص'.tr(
                      context.language,
                    )
                  : 'منزّلة {0} من ١١٤ سورة • {1} على الجهاز'.trf(
                      context.language,
                      [
                        context.language.digits(downloaded),
                        formatBytes(manager.storedBytes(profile.id)),
                      ],
                    ),
              style: TextStyle(color: palette.text),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.list_alt),
                label: Text('السور (غير مفعّلة بعد)'.tr(context.language)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SurahTile extends StatelessWidget {
  const _SurahTile({
    required this.manager,
    required this.profile,
    required this.surah,
    required this.name,
    required this.state,
    required this.palette,
  });

  final ReciterDownloadManager manager;
  final ReciterProfile profile;
  final int surah;
  final String name;
  final SurahDownload state;
  final RecitersPalette palette;

  @override
  Widget build(BuildContext context) {
    final enabled = manager.downloadsEnabled;
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: palette.surface,
        child: Text('$surah', style: TextStyle(color: palette.primary)),
      ),
      title: Text(name, style: TextStyle(color: palette.text)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '{0} • ~{1} تقديريًا{2}'.trf(context.language, [
              state.stateLabelFor(context.language),
              formatBytes(state.totalBytes),
              state.downloadedBytes > 0 && !state.isDownloaded
                  ? ' • محفوظ {0}'.trf(context.language, [
                      formatBytes(state.downloadedBytes),
                    ])
                  : '',
            ]),
            style: TextStyle(color: palette.muted),
          ),
          if (state.isActive ||
              state.state == SurahDownloadState.paused ||
              state.state == SurahDownloadState.failed) ...[
            const SizedBox(height: DsSpacing.xs),
            LinearProgressIndicator(
              value: state.progress,
              color: palette.primary,
            ),
          ],
          if (state.errorMessage != null)
            Text(
              state.errorMessage!,
              style: TextStyle(
                color: ensureContrast(palette.accent, palette.surface),
              ),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          switch (state.state) {
            SurahDownloadState.downloading => IconButton(
              tooltip: 'إيقاف مؤقت'.tr(context.language),
              icon: const Icon(Icons.pause),
              onPressed: () => manager.pauseSurah(profile.id, surah),
            ),
            SurahDownloadState.paused ||
            SurahDownloadState.failed => IconButton(
              tooltip: state.state == SurahDownloadState.failed
                  ? 'إعادة المحاولة'.tr(context.language)
                  : 'استئناف'.tr(context.language),
              icon: const Icon(Icons.play_arrow),
              onPressed: enabled
                  ? () => manager.resumeSurah(profile.id, surah)
                  : null,
            ),
            SurahDownloadState.notDownloaded => IconButton(
              tooltip: 'تنزيل السورة'.tr(context.language),
              icon: const Icon(Icons.download),
              onPressed: enabled
                  ? () => manager.downloadSurah(profile.id, surah)
                  : null,
            ),
            SurahDownloadState.downloaded => const SizedBox.shrink(),
          },
          if (state.isDownloaded || state.downloadedBytes > 0) ...[
            IconButton(
              tooltip: state.pinned
                  ? 'فك التثبيت'.tr(context.language)
                  : 'تثبيت ضد الحذف التلقائي'.tr(context.language),
              icon: Icon(
                state.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                color: state.pinned ? palette.accent : null,
              ),
              onPressed: () =>
                  manager.setPinned(profile.id, surah, !state.pinned),
            ),
            IconButton(
              tooltip: 'حذف من الجهاز'.tr(context.language),
              icon: const Icon(Icons.delete_outline),
              onPressed: () => manager.deleteSurah(profile.id, surah),
            ),
          ],
        ],
      ),
    );
  }
}
