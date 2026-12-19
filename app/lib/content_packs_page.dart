/// واجهة حزم المحتوى الاختيارية: ترجمات وروايات تُنزَّل عند الطلب
/// لتقليل حجم التطبيق، مع حالاتها وأحجامها وإدارتها (تنزيل/استئناف/
/// تحديث/حذف) وتنبيه بيانات الهاتف قبل التنزيل الكبير.
///
/// الربط: درج «المجمع» يفتح [ContentPacksRoutePage] التي تنشئ
/// مديرًا إنتاجيًا واحدًا لكل زيارة على مجلد مستندات التطبيق
/// وتحمّل حالته من المانيفست، فتبقى الحالات صحيحة بين الزيارات.
/// الإعداد الإنتاجي الحالي `ContentPackManager.production(...)`
/// يعطّل التنزيل ويعرض رسالة صريحة بأن المصدر غير مفعّل بعد، فلا
/// أزرار وهمية تعمل؛ والمحتوى يبقى مضمّنًا في التطبيق حتى يُفعَّل
/// خادم الحزم وتُزال الأصول من pubspec. نصوص هذه الصفحة ثنائية
/// محليًا (عربي/إنجليزي)؛ عنوان الدرج نفسه في AppStrings.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'content_packs.dart';
import 'i18n.dart';

/// رسالة صريحة تظهر ما دام مصدر الحزم غير مفعّل.
const String kContentPacksPendingMessageAr =
    'الترجمات والروايات مضمّنة في التطبيق حاليًا، وتنزيلها كحزم اختيارية غير مفعّل بعد: يُفعَّل بعد تجهيز مصدر الحزم والتحقق من نشره بنفس شروط تراخيص المصادر. الأحجام المعروضة مقاسة من الملفات الفعلية.';
const String kContentPacksPendingMessageEn =
    'Translations and riwayat are currently bundled in the app. Downloading them as optional packs is not enabled yet; it will be enabled once the pack source is ready and verified under the sources\' license terms. Shown sizes are measured from the actual files.';

const String kContentPacksPendingMessageId =
    'Terjemahan dan riwayat saat ini terpasang di aplikasi. Mengunduhnya sebagai paket pilihan belum diaktifkan; akan diaktifkan setelah sumber paket siap dan terverifikasi sesuai syarat lisensi sumbernya. Ukuran yang ditampilkan diukur dari berkas sebenarnya.';

/// Page-local trilingual text (Arabic source, English, Indonesian).
String _t(BuildContext context, String ar, String en, String id) =>
    switch (context.language) {
      AppLanguage.ar => ar,
      AppLanguage.en => en,
      AppLanguage.id => id,
    };

/// نقطة دخول الدرج: تبني المدير الإنتاجي على
/// `<مستندات التطبيق>/content_packs` وتحمّله قبل العرض. فشل الوصول
/// للمجلد لا يعطّل الصفحة: تُعرض بمخزن ذاكرة مع رسالة «غير مفعّل»
/// نفسها، لأن التنزيل معطّل أصلًا حتى يُفعَّل مصدر الحزم.
/// [documentsDirectory] seam للاختبارات فقط.
class ContentPacksRoutePage extends StatefulWidget {
  const ContentPacksRoutePage({super.key, this.documentsDirectory});

  final Future<Directory> Function()? documentsDirectory;

  @override
  State<ContentPacksRoutePage> createState() => _ContentPacksRoutePageState();
}

class _ContentPacksRoutePageState extends State<ContentPacksRoutePage> {
  ContentPackManager? _manager;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    ContentPackManager manager;
    try {
      final docs =
          await (widget.documentsDirectory ??
              getApplicationDocumentsDirectory)();
      manager = ContentPackManager.production(
        store: FilePackStore(Directory('${docs.path}/content_packs')),
      );
      await manager.load();
    } catch (_) {
      manager = ContentPackManager.production(store: InMemoryPackStore());
    }
    if (!mounted) {
      manager.dispose();
      return;
    }
    setState(() => _manager = manager);
  }

  @override
  void dispose() {
    _manager?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final manager = _manager;
    if (manager == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            _t(context, 'حزم المحتوى', 'Content packs', 'Paket konten'),
          ),
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return ContentPacksPage(manager: manager);
  }
}

class ContentPacksPage extends StatelessWidget {
  const ContentPacksPage({super.key, required this.manager});

  final ContentPackManager manager;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _t(context, 'حزم المحتوى', 'Content packs', 'Paket konten'),
        ),
      ),
      body: ListenableBuilder(
        listenable: manager,
        builder: (context, _) {
          final translations = manager.catalog
              .where((p) => p.kind == PackKind.translation)
              .toList();
          final riwayat = manager.catalog
              .where((p) => p.kind == PackKind.riwaya)
              .toList();
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (!manager.downloadsEnabled)
                Card(
                  color: scheme.surfaceContainerHighest,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline, color: scheme.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _t(
                              context,
                              kContentPacksPendingMessageAr,
                              kContentPacksPendingMessageEn,
                              kContentPacksPendingMessageId,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              _UsageHeader(manager: manager),
              const SizedBox(height: 16),
              _SectionTitle(
                _t(
                  context,
                  'ترجمات المعاني',
                  'Translations of meanings',
                  'Terjemahan makna',
                ),
              ),
              for (final pack in translations)
                _PackTile(manager: manager, pack: pack),
              const SizedBox(height: 16),
              _SectionTitle(
                _t(
                  context,
                  'الروايات (قراءة يدوية فقط)',
                  'Riwayat (manual reading only)',
                  'Riwayat (hanya baca manual)',
                ),
              ),
              for (final pack in riwayat)
                _PackTile(manager: manager, pack: pack),
              const SizedBox(height: 12),
              Text(
                _t(
                  context,
                  'المصحف (حفص) والتفسير والأذكار والتجويد تبقى مضمّنة في التطبيق دائمًا وتعمل دون اتصال. التصحيح الذكي لحفص فقط؛ حزم الروايات للقراءة اليدوية.',
                  'The mushaf (Hafs), tafsir, adhkar and tajweed always stay bundled and work offline. AI correction is Hafs-only; riwaya packs are for manual reading.',
                  'Mushaf (Hafs), tafsir, zikir, dan tajwid selalu terpasang di aplikasi dan bekerja luring. Koreksi AI hanya untuk Hafs; paket riwayat untuk baca manual.',
                ),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

class _UsageHeader extends StatelessWidget {
  const _UsageHeader({required this.manager});
  final ContentPackManager manager;

  @override
  Widget build(BuildContext context) {
    final used = manager.usageBytes;
    final cap = manager.policy.maxTotalBytes;
    final fraction = cap == 0 ? 0.0 : (used / cap).clamp(0, 1).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t(
            context,
            'مساحة الحزم: ${formatPackBytes(used)} من ${formatPackBytes(cap)}',
            'Pack storage: ${formatPackBytes(used)} of ${formatPackBytes(cap)}',
            'Penyimpanan paket: ${formatPackBytes(used)} dari ${formatPackBytes(cap)}',
          ),
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(value: fraction),
      ],
    );
  }
}

class _PackTile extends StatelessWidget {
  const _PackTile({required this.manager, required this.pack});
  final ContentPackManager manager;
  final ContentPack pack;

  String _statusText(BuildContext context, PackState state) {
    final size = formatPackBytes(pack.totalBytes);
    return switch (state.status) {
      PackStatus.notDownloaded => _t(
        context,
        'غير منزّلة • $size • إصدار ${pack.version}',
        'Not downloaded • $size • version ${pack.version}',
        'Belum diunduh • $size • versi ${pack.version}',
      ),
      PackStatus.downloading => _t(
        context,
        'جارٍ التنزيل… ${formatPackBytes(state.downloadedBytes)} من $size',
        'Downloading… ${formatPackBytes(state.downloadedBytes)} of $size',
        'Mengunduh… ${formatPackBytes(state.downloadedBytes)} dari $size',
      ),
      PackStatus.paused => _t(
        context,
        'متوقفة عند ${formatPackBytes(state.downloadedBytes)} من $size — يمكن الاستئناف',
        'Paused at ${formatPackBytes(state.downloadedBytes)} of $size — can resume',
        'Jeda di ${formatPackBytes(state.downloadedBytes)} dari $size — dapat dilanjutkan',
      ),
      PackStatus.verifying => _t(
        context,
        'جارٍ التحقق من سلامة الملفات…',
        'Verifying file integrity…',
        'Memverifikasi keutuhan berkas…',
      ),
      PackStatus.installed => _t(
        context,
        'منزّلة • $size • إصدار ${state.installedVersion}',
        'Downloaded • $size • version ${state.installedVersion}',
        'Terunduh • $size • versi ${state.installedVersion}',
      ),
      PackStatus.updateAvailable => _t(
        context,
        'منزّلة بإصدار ${state.installedVersion} — يتوفر تحديث ${pack.version} ($size)',
        'Downloaded version ${state.installedVersion} — update ${pack.version} available ($size)',
        'Terunduh versi ${state.installedVersion} — pembaruan ${pack.version} tersedia ($size)',
      ),
      PackStatus.failed => _t(
        context,
        'فشل التنزيل (${_errorText(context, state.errorCode)}) • $size',
        'Download failed (${_errorText(context, state.errorCode)}) • $size',
        'Unduhan gagal (${_errorText(context, state.errorCode)}) • $size',
      ),
    };
  }

  String _errorText(BuildContext context, PackErrorCode? code) =>
      switch (code) {
        PackErrorCode.offline => _t(context, 'لا اتصال', 'offline', 'luring'),
        PackErrorCode.checksumMismatch => _t(
          context,
          'ملف تالف، أعد التنزيل',
          'corrupt file, retry',
          'berkas rusak, coba lagi',
        ),
        PackErrorCode.storageCapExceeded => _t(
          context,
          'تجاوز سقف المساحة',
          'storage cap exceeded',
          'melebihi batas penyimpanan',
        ),
        _ => _t(context, 'خطأ شبكة', 'network error', 'kesalahan jaringan'),
      };

  Future<void> _download(BuildContext context) async {
    try {
      await manager.download(pack.id);
    } on PackException catch (e) {
      if (!context.mounted) return;
      if (e.code == PackErrorCode.needsWifiConfirmation) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              _t(
                dialogContext,
                'تنزيل على بيانات الهاتف؟',
                'Download on mobile data?',
                'Unduh dengan data seluler?',
              ),
            ),
            content: Text(
              _t(
                dialogContext,
                'لست متصلًا بشبكة Wi-Fi مؤكدة، وحجم الحزمة ${formatPackBytes(pack.totalBytes)}. قد تُحسب من باقتك. المتابعة؟',
                'You are not on confirmed Wi-Fi, and this pack is ${formatPackBytes(pack.totalBytes)}. It may count against your data plan. Continue?',
                'Anda tidak terhubung ke Wi-Fi yang terkonfirmasi, dan ukuran paket ini ${formatPackBytes(pack.totalBytes)}. Mungkin terhitung dari kuota Anda. Lanjutkan?',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(_t(dialogContext, 'إلغاء', 'Cancel', 'Batal')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(_t(dialogContext, 'تنزيل', 'Download', 'Unduh')),
              ),
            ],
          ),
        );
        if (confirmed == true && context.mounted) {
          try {
            await manager.download(pack.id, confirmedMobileData: true);
          } on PackException catch (e2) {
            if (context.mounted) _showError(context, e2.code);
          }
        }
        return;
      }
      _showError(context, e.code);
    }
  }

  void _showError(BuildContext context, PackErrorCode code) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_errorText(context, code))));
  }

  Future<void> _delete(BuildContext context, PackState state) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          _t(dialogContext, 'حذف الحزمة؟', 'Delete pack?', 'Hapus paket?'),
        ),
        content: Text(
          state.pinned
              ? _t(
                  dialogContext,
                  'هذه الحزمة قيد الاستخدام حاليًا. حذفها يحرّر ${formatPackBytes(pack.totalBytes)} ويمكن إعادة تنزيلها لاحقًا.',
                  'This pack is currently in use. Deleting frees ${formatPackBytes(pack.totalBytes)}; it can be downloaded again later.',
                  'Paket ini sedang digunakan. Menghapusnya membebaskan ${formatPackBytes(pack.totalBytes)} dan dapat diunduh lagi nanti.',
                )
              : _t(
                  dialogContext,
                  'سيحرّر الحذف ${formatPackBytes(pack.totalBytes)} ويمكن إعادة التنزيل لاحقًا.',
                  'Deleting frees ${formatPackBytes(pack.totalBytes)}; it can be downloaded again later.',
                  'Penghapusan membebaskan ${formatPackBytes(pack.totalBytes)} dan dapat diunduh lagi nanti.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_t(dialogContext, 'إلغاء', 'Cancel', 'Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_t(dialogContext, 'حذف', 'Delete', 'Hapus')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await manager.delete(pack.id, force: state.pinned);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = manager.stateOf(pack.id);
    final scheme = Theme.of(context).colorScheme;
    final busy =
        state.status == PackStatus.downloading ||
        state.status == PackStatus.verifying;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  pack.kind == PackKind.translation
                      ? Icons.translate
                      : Icons.menu_book_outlined,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    pack.titleForCode(context.language.code),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (state.pinned)
                  Chip(
                    label: Text(
                      _t(
                        context,
                        'قيد الاستخدام',
                        'In use',
                        'Sedang digunakan',
                      ),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(_statusText(context, state)),
            Text(
              pack.sourceNoteForCode(context.language.code),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            if (busy) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: state.status == PackStatus.verifying
                    ? null
                    : state.progressFor(pack),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (busy)
                  OutlinedButton.icon(
                    onPressed: () => manager.cancel(pack.id),
                    icon: const Icon(Icons.pause),
                    label: Text(_t(context, 'إيقاف مؤقت', 'Pause', 'Jeda')),
                  )
                else if (state.status == PackStatus.updateAvailable)
                  FilledButton.icon(
                    onPressed: manager.downloadsEnabled
                        ? () => _download(context)
                        : null,
                    icon: const Icon(Icons.system_update_alt),
                    label: Text(_t(context, 'تحديث', 'Update', 'Perbarui')),
                  )
                else if (!state.isInstalled)
                  FilledButton.icon(
                    onPressed: manager.downloadsEnabled
                        ? () => _download(context)
                        : null,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(
                      state.status == PackStatus.paused
                          ? _t(context, 'استئناف', 'Resume', 'Lanjutkan')
                          : _t(context, 'تنزيل', 'Download', 'Unduh'),
                    ),
                  ),
                if (state.isInstalled && !busy)
                  OutlinedButton.icon(
                    onPressed: () => _delete(context, state),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(_t(context, 'حذف', 'Delete', 'Hapus')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
