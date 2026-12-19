/// واجهة حزم المحتوى الاختيارية: ترجمات وروايات تُنزَّل عند الطلب
/// من المصدر المنشور لتقليل حجم التطبيق لاحقًا، مع حالاتها
/// وأحجامها وإدارتها (تنزيل/استئناف/تحديث/حذف) وتنبيه بيانات
/// الهاتف قبل التنزيل الكبير.
///
/// الربط: درج «المجمع» يفتح [ContentPacksRoutePage] التي تستخدم
/// مديرًا إنتاجيًا واحدًا مشتركًا يعيش مع التطبيق على مجلد
/// مستندات التطبيق ومفعّلًا على `https://isghaa.vercel.app/packs/`
/// ببصمات SHA-256، فلا يتنافس مديران على نفس الأجزاء عند التنقل
/// من الصفحة وإليها أثناء تنزيل. الأصول ما تزال مضمّنة في
/// التطبيق وتُقرأ منها، فالتنزيل اختياري الآن ولا يقلّل حجم
/// التثبيت الحالي — تقولها الصفحة صراحة. إن تعذّر الوصول لمجلد
/// التخزين تُعرض الصفحة بتنزيل معطّل ورسالة صريحة بدل تنزيل
/// يتبخر عند إعادة التشغيل. نصوص الصفحة ثلاثية محليًا
/// (عربي/إنجليزي/إندونيسي)؛ عنوان الدرج نفسه في AppStrings.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'content_packs.dart';
import 'i18n.dart';

/// رسالة المصدر الصريحة ما دام التنزيل مفعّلًا: من أين، وبأي
/// تحقق، وماذا يرى المضيف، وأن المحتوى مضمّن حاليًا أيضًا.
const String kContentPacksSourceMessageAr =
    'تُنزَّل الحزم عند طلبك فقط من isghaa.vercel.app/packs عبر HTTPS، وتُتحقق بصمة SHA-256 لكل ملف قبل تثبيته. الترجمات والروايات مضمّنة في التطبيق حاليًا أيضًا، فالتنزيل اختياري ولا يقلّل حجم التثبيت الحالي. عند التنزيل يرى مضيف الملفات عنوان IP والحزمة المطلوبة.';
const String kContentPacksSourceMessageEn =
    'Packs download only when you ask, from isghaa.vercel.app/packs over HTTPS, and every file is verified by its SHA-256 fingerprint before installing. Translations and riwayat are currently bundled in the app too, so downloading is optional and does not reduce the current install size. When you download, the file host sees your IP address and the requested pack.';
const String kContentPacksSourceMessageId =
    'Paket hanya diunduh saat Anda memintanya, dari isghaa.vercel.app/packs melalui HTTPS, dan setiap berkas diverifikasi dengan sidik jari SHA-256 sebelum dipasang. Terjemahan dan riwayat saat ini juga terpasang di aplikasi, jadi mengunduh bersifat pilihan dan tidak mengurangi ukuran pemasangan saat ini. Saat mengunduh, host berkas melihat alamat IP Anda dan paket yang diminta.';

/// رسالة صريحة عند تعذّر تخزين الحزم على الجهاز فتعطيل التنزيل.
const String kContentPacksUnavailableMessageAr =
    'تعذّر الوصول إلى مجلد تخزين الحزم على هذا الجهاز، فتنزيل الحزم غير متاح الآن. الترجمات والروايات مضمّنة في التطبيق وتعمل دون تنزيل.';
const String kContentPacksUnavailableMessageEn =
    'The pack storage folder on this device could not be reached, so pack downloads are unavailable right now. Translations and riwayat are bundled in the app and work without downloading.';
const String kContentPacksUnavailableMessageId =
    'Folder penyimpanan paket di perangkat ini tidak dapat dijangkau, jadi unduhan paket tidak tersedia saat ini. Terjemahan dan riwayat terpasang di aplikasi dan bekerja tanpa mengunduh.';

/// Page-local trilingual text (Arabic source, English, Indonesian).
String _t(BuildContext context, String ar, String en, String id) =>
    switch (context.language) {
      AppLanguage.ar => ar,
      AppLanguage.en => en,
      AppLanguage.id => id,
    };

/// نقطة دخول الدرج: مدير إنتاجي واحد مشترك يعيش مع التطبيق على
/// `<مستندات التطبيق>/content_packs` مفعّلًا على المصدر المنشور،
/// يُبنى ويُحمَّل مرة واحدة فتبقى الحالات والتنزيل الجاري صحيحة
/// بين الزيارات ولا يتنافس مديران على نفس الأجزاء. فشل الوصول
/// للمجلد لا يعطّل الصفحة: تُعرض بتنزيل معطّل صراحة (لا تنزيل
/// لذاكرة تتبخر) وتُعاد محاولة التهيئة في الزيارة التالية.
/// [documentsDirectory]/[fetcher]/[networkProbe] seams للاختبارات
/// فقط: عند تمرير أيٍّ منها يُبنى مدير مستقل يُلغى ويُتخلص منه
/// عند مغادرة الصفحة، ولا شبكة حقيقية في الاختبارات.
class ContentPacksRoutePage extends StatefulWidget {
  const ContentPacksRoutePage({
    super.key,
    this.documentsDirectory,
    this.fetcher,
    this.networkProbe,
  });

  final Future<Directory> Function()? documentsDirectory;
  final PackFetcher? fetcher;
  final NetworkProbe? networkProbe;

  static Future<ContentPackManager>? _sharedManager;

  static Future<ContentPackManager> _createManager({
    Future<Directory> Function()? documentsDirectory,
    PackFetcher? fetcher,
    NetworkProbe? networkProbe,
  }) async {
    try {
      Directory docs;
      if (documentsDirectory != null) {
        docs = await documentsDirectory();
      } else {
        // بعض المنصات/البيئات بلا مجلد مستندات: الدعم ثم المؤقت
        // قبل تعطيل التنزيل صراحة.
        try {
          docs = await getApplicationDocumentsDirectory();
        } catch (_) {
          try {
            docs = await getApplicationSupportDirectory();
          } catch (_) {
            docs = await getTemporaryDirectory();
          }
        }
      }
      final manager = ContentPackManager.production(
        store: FilePackStore(Directory('${docs.path}/content_packs')),
        fetcher: fetcher,
        networkProbe: networkProbe,
      );
      await manager.load();
      return manager;
    } catch (e) {
      debugPrint('تعذّرت تهيئة تخزين حزم المحتوى: $e');
      // تخزين غير متاح: كتالوج للعرض فقط بتنزيل معطّل صراحة.
      return ContentPackManager(store: InMemoryPackStore());
    }
  }

  /// للاختبارات فقط: التخلص من المدير المشترك حتى لا تتسرب حالة
  /// بين اختبارات تفتح الصفحة من مسار التطبيق الحقيقي.
  static Future<void> resetSharedManagerForTesting() async {
    final shared = _sharedManager;
    _sharedManager = null;
    if (shared != null) {
      try {
        (await shared.timeout(const Duration(seconds: 5))).dispose();
      } catch (_) {
        // تهيئة معلقة في اختبار: لا تحبس الإنهاء.
      }
    }
  }

  @override
  State<ContentPacksRoutePage> createState() => _ContentPacksRoutePageState();
}

class _ContentPacksRoutePageState extends State<ContentPacksRoutePage> {
  ContentPackManager? _manager;
  bool _ownsManager = false;

  bool get _hasSeams =>
      widget.documentsDirectory != null ||
      widget.fetcher != null ||
      widget.networkProbe != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ContentPackManager manager;
    if (_hasSeams) {
      _ownsManager = true;
      manager = await ContentPacksRoutePage._createManager(
        documentsDirectory: widget.documentsDirectory,
        fetcher: widget.fetcher,
        networkProbe: widget.networkProbe,
      );
    } else {
      manager = await (ContentPacksRoutePage._sharedManager ??=
          ContentPacksRoutePage._createManager());
      if (!manager.downloadsEnabled) {
        // تهيئة فاشلة (تخزين): لا تُحبس للأبد، الزيارة التالية
        // تعيد المحاولة؛ هذه الصفحة تبقى على المعطّل الصريح.
        ContentPacksRoutePage._sharedManager = null;
      }
    }
    if (!mounted) {
      if (_ownsManager) manager.dispose();
      return;
    }
    setState(() => _manager = manager);
  }

  @override
  void dispose() {
    if (_ownsManager) _manager?.dispose();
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
              Card(
                color: scheme.surfaceContainerHighest,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        manager.downloadsEnabled
                            ? Icons.cloud_download_outlined
                            : Icons.info_outline,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          manager.downloadsEnabled
                              ? _t(
                                  context,
                                  kContentPacksSourceMessageAr,
                                  kContentPacksSourceMessageEn,
                                  kContentPacksSourceMessageId,
                                )
                              : _t(
                                  context,
                                  kContentPacksUnavailableMessageAr,
                                  kContentPacksUnavailableMessageEn,
                                  kContentPacksUnavailableMessageId,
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
        PackErrorCode.offline => _t(
          context,
          'لا اتصال بالشبكة',
          'no network connection',
          'tidak ada koneksi jaringan',
        ),
        PackErrorCode.checksumMismatch => _t(
          context,
          'ملف تالف لا يطابق بصمته، أعد التنزيل',
          'corrupt file failing its fingerprint, retry',
          'berkas rusak tidak cocok dengan sidik jarinya, coba lagi',
        ),
        PackErrorCode.sizeMismatch => _t(
          context,
          'حجم ملف غير متوقع، أعد التنزيل',
          'unexpected file size, retry',
          'ukuran berkas tidak terduga, coba lagi',
        ),
        PackErrorCode.storageCapExceeded => _t(
          context,
          'تجاوز سقف مساحة الحزم، احذف حزمة أولًا',
          'pack storage cap exceeded, delete a pack first',
          'melebihi batas penyimpanan paket, hapus paket dulu',
        ),
        PackErrorCode.storageError => _t(
          context,
          'تعذّرت الكتابة على الجهاز، تحقق من المساحة المتاحة',
          'could not write on this device, check free space',
          'tidak dapat menulis di perangkat ini, periksa ruang kosong',
        ),
        PackErrorCode.alreadyDownloading => _t(
          context,
          'تنزيل آخر جارٍ الآن، انتظر انتهاءه',
          'another download is in progress, wait for it',
          'unduhan lain sedang berjalan, tunggu selesai',
        ),
        PackErrorCode.downloadsDisabled => _t(
          context,
          'تنزيل الحزم غير متاح الآن',
          'pack downloads are unavailable right now',
          'unduhan paket tidak tersedia saat ini',
        ),
        PackErrorCode.pinned => _t(
          context,
          'الحزمة قيد الاستخدام',
          'pack is in use',
          'paket sedang digunakan',
        ),
        PackErrorCode.httpError => _t(
          context,
          'رفض خادم الحزم الطلب، حاول لاحقًا',
          'the pack server refused the request, try later',
          'server paket menolak permintaan, coba lagi nanti',
        ),
        _ => _t(
          context,
          'خطأ شبكة، الجزء المنزل محفوظ للاستئناف',
          'network error, downloaded part kept for resume',
          'kesalahan jaringan, bagian terunduh disimpan untuk dilanjutkan',
        ),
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
          } catch (_) {
            if (context.mounted) _showError(context, null);
          }
        }
        return;
      }
      _showError(context, e.code);
    } catch (_) {
      if (context.mounted) _showError(context, null);
    }
  }

  void _showError(BuildContext context, PackErrorCode? code) {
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
                  'هذه الحزمة قيد الاستخدام حاليًا. حذفها يحرّر ${formatPackBytes(manager.storedBytesFor(pack.id))} ويمكن إعادة تنزيلها لاحقًا.',
                  'This pack is currently in use. Deleting frees ${formatPackBytes(manager.storedBytesFor(pack.id))}; it can be downloaded again later.',
                  'Paket ini sedang digunakan. Menghapusnya membebaskan ${formatPackBytes(manager.storedBytesFor(pack.id))} dan dapat diunduh lagi nanti.',
                )
              : _t(
                  dialogContext,
                  'سيحرّر الحذف ${formatPackBytes(manager.storedBytesFor(pack.id))} ويمكن إعادة التنزيل لاحقًا.',
                  'Deleting frees ${formatPackBytes(manager.storedBytesFor(pack.id))}; it can be downloaded again later.',
                  'Penghapusan membebaskan ${formatPackBytes(manager.storedBytesFor(pack.id))} dan dapat diunduh lagi nanti.',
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
      try {
        await manager.delete(pack.id, force: state.pinned);
      } on PackException catch (e) {
        if (context.mounted) _showError(context, e.code);
      } catch (_) {
        if (context.mounted) _showError(context, PackErrorCode.storageError);
      }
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
                semanticsLabel: _statusText(context, state),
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
                      state.downloadedBytes > 0
                          ? _t(context, 'استئناف', 'Resume', 'Lanjutkan')
                          : _t(context, 'تنزيل', 'Download', 'Unduh'),
                    ),
                  ),
                if (!busy && (state.isInstalled || state.downloadedBytes > 0))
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
