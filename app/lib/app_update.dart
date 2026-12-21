// SPDX-License-Identifier: AGPL-3.0-or-later
/// تحديث «إصغاء» داخل التطبيق لنسخ التجربة (sideload).
///
/// القناة ثابتة: workflow الـrelease trial ينشر كل بناء ناجح في
/// GitHub Release بوسم `trial-latest` (أصول APK لكل ABI ثم
/// `update.json` أخيرًا حتى لا يقرأ التطبيق بيانًا يشير لأصول لم
/// تكتمل). التطبيق عند الفتح يفحص البيان فقط (طلب GET صغير)،
/// وإن وُجد بناء أحدث يعرض كارتًا قابلًا للإغلاق؛ التنزيل لا يبدأ
/// إلا بضغطة المستخدم، ويُتحقق من الحجم وبصمة SHA-256 قبل فتح
/// مثبت أندرويد، والتثبيت نفسه بيد المستخدم في شاشة النظام.
/// لا تنزيل صامت ولا تثبيت صامت أبدًا.
///
/// نسخة المتجر: تُبنى بـ`--dart-define=ISGHAA_STORE_BUILD=true`
/// فيُعطَّل المحدّث الذاتي كليًا (لا فحص ولا كارت ولا زر)، لأن
/// المتجر يدير التحديث وسياساته تمنع التحديث الذاتي.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_version.dart';
import 'i18n.dart';

/// هل هذه نسخة متجر؟ ثابت وقت ترجمة؛ غيابه يعني نسخة تجربة.
const bool kStoreBuild = bool.fromEnvironment('ISGHAA_STORE_BUILD');

/// المحدّث الذاتي مفعّل في نسخ التجربة فقط.
const bool kSelfUpdateEnabled = !kStoreBuild;

/// بيان أحدث بناء تجربة على القناة الثابتة.
const String kUpdateManifestUrl =
    'https://github.com/hamedadel040/isghaa/releases/download/'
    'trial-latest/update.json';

const _channel = MethodChannel('app.isghaa/updater');
const _dismissedKey = 'app_update_dismissed_version_code';

/// معلومات البناء الحالي من المنصة (versionCode الحقيقي الذي
/// يراه أندرويد، لا مرآة pubspec: بناء التجربة يمرر
/// --build-number=1000000+run_number ويضيف تقسيم ABI ألفًا لكل
/// معمارية، فالمقارنة الصحيحة ضد versionCode المنصة).
class BuildInfo {
  const BuildInfo({
    required this.versionCode,
    required this.versionName,
    required this.abis,
  });

  final int versionCode;
  final String versionName;
  final List<String> abis;
}

class UpdateAsset {
  const UpdateAsset({
    required this.abi,
    required this.file,
    required this.size,
    required this.sha256,
    required this.versionCode,
    required this.url,
  });

  final String abi;
  final String file;
  final int size;
  final String sha256;
  final int versionCode;
  final Uri url;

  factory UpdateAsset.fromJson(Map<String, dynamic> json) {
    final url = Uri.tryParse('${json['url'] ?? ''}');
    final sha = '${json['sha256'] ?? ''}'.toLowerCase();
    final size = json['size'];
    final versionCode = json['versionCode'];
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'github.com' ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha) ||
        size is! int ||
        size <= 0 ||
        versionCode is! int ||
        versionCode <= 0 ||
        '${json['abi'] ?? ''}'.isEmpty ||
        '${json['file'] ?? ''}'.isEmpty) {
      throw const FormatException('invalid update asset');
    }
    return UpdateAsset(
      abi: '${json['abi']}',
      file: '${json['file']}',
      size: size,
      sha256: sha,
      versionCode: versionCode,
      url: url,
    );
  }
}

class UpdateManifest {
  const UpdateManifest({
    required this.versionName,
    required this.buildNumber,
    required this.assets,
    this.publishedAt,
    this.commit,
  });

  final String versionName;

  /// رقم البناء الأساسي (قبل إزاحة ABI) كما في workflow.
  final int buildNumber;
  final List<UpdateAsset> assets;
  final String? publishedAt;
  final String? commit;

  factory UpdateManifest.parse(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic> || decoded['schema'] != 1) {
      throw const FormatException('invalid update manifest');
    }
    final rawAssets = decoded['assets'];
    final buildNumber = decoded['buildNumber'];
    if (rawAssets is! List ||
        rawAssets.isEmpty ||
        buildNumber is! int ||
        buildNumber <= 0) {
      throw const FormatException('invalid update manifest');
    }
    return UpdateManifest(
      versionName: '${decoded['versionName'] ?? kAppVersionName}',
      buildNumber: buildNumber,
      publishedAt: decoded['publishedAt'] as String?,
      commit: decoded['commit'] as String?,
      assets: [
        for (final a in rawAssets)
          UpdateAsset.fromJson(Map<String, dynamic>.from(a as Map)),
      ],
    );
  }

  /// أصل معمارية الجهاز: أول ABI مدعومة عند الجهاز لها أصل منشور.
  UpdateAsset? assetFor(List<String> deviceAbis) {
    for (final abi in deviceAbis) {
      for (final asset in assets) {
        if (asset.abi == abi) return asset;
      }
    }
    return null;
  }
}

class UpdateCheck {
  const UpdateCheck({
    required this.current,
    required this.manifest,
    required this.asset,
  });

  final BuildInfo current;
  final UpdateManifest manifest;
  final UpdateAsset? asset;

  bool get available =>
      asset != null && asset!.versionCode > current.versionCode;
}

class AppUpdateException implements Exception {
  const AppUpdateException(this.code);
  final String code;
  @override
  String toString() => 'AppUpdateException($code)';
}

typedef BuildInfoLoader = Future<BuildInfo?> Function();
typedef InstallLauncher = Future<bool> Function(String path);

Future<BuildInfo?> _platformBuildInfo() async {
  if (kIsWeb || !Platform.isAndroid) return null;
  try {
    final raw = await _channel.invokeMapMethod<String, dynamic>('getBuildInfo');
    if (raw == null) return null;
    return BuildInfo(
      versionCode: (raw['versionCode'] as num).toInt(),
      versionName: '${raw['versionName'] ?? kAppVersionName}',
      abis: [for (final a in (raw['abis'] as List? ?? const [])) '$a'],
    );
  } on PlatformException {
    return null;
  }
}

Future<bool> _platformInstall(String path) async {
  if (kIsWeb || !Platform.isAndroid) return false;
  try {
    return await _channel.invokeMethod<bool>('installApk', {'path': path}) ??
        false;
  } on PlatformException {
    return false;
  }
}

class AppUpdateService {
  AppUpdateService({
    http.Client? client,
    BuildInfoLoader? buildInfoLoader,
    InstallLauncher? installLauncher,
    Future<Directory> Function()? cacheDirectory,
    this.manifestUrl = kUpdateManifestUrl,
  }) : _client = client ?? http.Client(),
       _buildInfoLoader = buildInfoLoader ?? _platformBuildInfo,
       _installLauncher = installLauncher ?? _platformInstall,
       _cacheDirectory = cacheDirectory ?? getTemporaryDirectory;

  final http.Client _client;
  final BuildInfoLoader _buildInfoLoader;
  final InstallLauncher _installLauncher;
  final Future<Directory> Function() _cacheDirectory;
  final String manifestUrl;

  Future<UpdateCheck> check() async {
    final current = await _buildInfoLoader();
    if (current == null) throw const AppUpdateException('unsupported');
    final response = await _client
        .get(Uri.parse(manifestUrl))
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw AppUpdateException('http_${response.statusCode}');
    }
    final manifest = UpdateManifest.parse(utf8.decode(response.bodyBytes));
    return UpdateCheck(
      current: current,
      manifest: manifest,
      asset: manifest.assetFor(current.abis),
    );
  }

  /// ينزّل الأصل مع تقدم 0..1، ويتحقق من الحجم والبصمة قبل
  /// إرجاع الملف. أي اختلاف يحذف الملف ويرمي خطأ صادقًا.
  Future<File> download(
    UpdateAsset asset, {
    void Function(double progress)? onProgress,
  }) async {
    final dir = Directory('${(await _cacheDirectory()).path}/updates');
    await dir.create(recursive: true);
    final file = File('${dir.path}/${asset.file}');
    final request = http.Request('GET', asset.url);
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw AppUpdateException('http_${response.statusCode}');
    }
    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.stream) {
        received += chunk.length;
        if (received > asset.size) {
          throw const AppUpdateException('size_mismatch');
        }
        sink.add(chunk);
        onProgress?.call(received / asset.size);
      }
    } catch (_) {
      await sink.close();
      if (await file.exists()) await file.delete();
      rethrow;
    }
    await sink.close();
    if (received != asset.size || await file.length() != asset.size) {
      await file.delete();
      throw const AppUpdateException('size_mismatch');
    }
    final hashSink = Sha256().newHashSink();
    await for (final chunk in file.openRead()) {
      hashSink.add(chunk);
    }
    hashSink.close();
    final digest = await hashSink.hash();
    final hex = digest.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    if (hex != asset.sha256) {
      await file.delete();
      throw const AppUpdateException('sha256_mismatch');
    }
    return file;
  }

  Future<bool> install(File file) => _installLauncher(file.path);
}

// ---------------------------------------------------------------------------
// نصوص المحدّث باللغات الثلاث (واجهة فقط).
// ---------------------------------------------------------------------------

class _UpdateStrings {
  const _UpdateStrings(this.language);
  final AppLanguage language;

  String _pick(String ar, String en, String id) => switch (language) {
    AppLanguage.ar => ar,
    AppLanguage.en => en,
    AppLanguage.id => id,
  };

  String get title =>
      _pick('تحديث التطبيق', 'App update', 'Pembaruan aplikasi');
  String get check =>
      _pick('تحقق من التحديث', 'Check for updates', 'Periksa pembaruan');
  String get checking => _pick('جارٍ التحقق…', 'Checking…', 'Memeriksa…');
  String get upToDate => _pick(
    'أنت على أحدث نسخة.',
    'You are on the latest version.',
    'Anda menggunakan versi terbaru.',
  );
  String get available => _pick(
    'يوجد تحديث جديد',
    'A new update is available',
    'Pembaruan baru tersedia',
  );
  String details(String version, int build, String sizeMb) => _pick(
    'إصدار $version (بناء $build) — $sizeMb ميجابايت. بياناتك تبقى كما هي.',
    'Version $version (build $build) — $sizeMb MB. Your data stays intact.',
    'Versi $version (build $build) — $sizeMb MB. Data Anda tetap aman.',
  );
  String get download =>
      _pick('نزّل التحديث', 'Download update', 'Unduh pembaruan');
  String downloading(int percent) => _pick(
    'جارٍ التنزيل… $percent٪',
    'Downloading… $percent%',
    'Mengunduh… $percent%',
  );
  String get install =>
      _pick('ثبّت التحديث', 'Install update', 'Pasang pembaruan');
  String get later => _pick('لاحقًا', 'Later', 'Nanti');
  String get failed => _pick(
    'تعذّر التحديث؛ تحقق من الاتصال وحاول مجددًا.',
    'Update failed; check your connection and try again.',
    'Pembaruan gagal; periksa koneksi dan coba lagi.',
  );
  String get verifyFailed => _pick(
    'الملف المنزّل غير سليم (الحجم أو البصمة) فحُذف؛ حاول مجددًا.',
    'The downloaded file was invalid (size or checksum) and was deleted; try again.',
    'Berkas unduhan tidak valid (ukuran atau checksum) dan telah dihapus; coba lagi.',
  );
  String get installHint => _pick(
    'سيفتح مثبت أندرويد؛ إن طلب إذن التثبيت من هذا التطبيق فاسمح به ثم عد واضغط «ثبّت التحديث».',
    'The Android installer will open; if it asks to allow installs from this app, allow it, come back, and tap “Install update”.',
    'Pemasang Android akan terbuka; jika meminta izin memasang dari aplikasi ini, izinkan, kembali, lalu ketuk “Pasang pembaruan”.',
  );
}

/// كارت التحديث. [autoCheck] في الرئيسية: فحص صامت عند الفتح ولا
/// يظهر شيء إلا إن وُجد تحديث لم يُغلق من قبل. في الإعدادات
/// ([autoCheck] false) يظهر زر الفحص دائمًا مع نتيجته.
class AppUpdateCard extends StatefulWidget {
  const AppUpdateCard({
    super.key,
    this.autoCheck = false,
    this.service,
    this.enabled = kSelfUpdateEnabled,
  });

  final bool autoCheck;
  final AppUpdateService? service;
  final bool enabled;

  @override
  State<AppUpdateCard> createState() => _AppUpdateCardState();
}

enum _Phase { idle, checking, upToDate, available, downloading, ready, error }

class _AppUpdateCardState extends State<AppUpdateCard> {
  late final AppUpdateService _service = widget.service ?? AppUpdateService();
  _Phase _phase = _Phase.idle;
  UpdateCheck? _check;
  File? _downloaded;
  double _progress = 0;
  String? _error;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    if (widget.enabled && widget.autoCheck) {
      unawaited(_runCheck(silent: true));
    }
  }

  Future<void> _runCheck({bool silent = false}) async {
    setState(() {
      _phase = _Phase.checking;
      _error = null;
    });
    try {
      final check = await _service.check();
      if (!mounted) return;
      if (check.available && widget.autoCheck) {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getInt(_dismissedKey) == check.asset!.versionCode) {
          setState(() => _dismissed = true);
          return;
        }
      }
      setState(() {
        _check = check;
        _phase = check.available ? _Phase.available : _Phase.upToDate;
      });
    } catch (_) {
      if (!mounted) return;
      // الفحص الصامت عند الفتح لا يزعج بخطأ؛ الزر اليدوي يصدق.
      setState(() {
        _phase = silent ? _Phase.idle : _Phase.error;
        _error = silent ? null : 'failed';
      });
    }
  }

  Future<void> _download() async {
    final asset = _check?.asset;
    if (asset == null) return;
    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
      _error = null;
    });
    try {
      final file = await _service.download(
        asset,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _downloaded = file;
        _phase = _Phase.ready;
      });
    } on AppUpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = (e.code == 'size_mismatch' || e.code == 'sha256_mismatch')
            ? 'verify'
            : 'failed';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = 'failed';
      });
    }
  }

  Future<void> _install() async {
    final file = _downloaded;
    if (file == null) return;
    final ok = await _service.install(file);
    if (!mounted || ok) return;
    setState(() {
      _phase = _Phase.error;
      _error = 'failed';
    });
  }

  Future<void> _dismiss() async {
    final code = _check?.asset?.versionCode;
    if (code != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_dismissedKey, code);
    }
    if (mounted) setState(() => _dismissed = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _dismissed) return const SizedBox.shrink();
    // في الرئيسية لا يظهر شيء قبل وجود تحديث فعلي.
    if (widget.autoCheck &&
        _phase != _Phase.available &&
        _phase != _Phase.downloading &&
        _phase != _Phase.ready &&
        _phase != _Phase.error) {
      return const SizedBox.shrink();
    }
    final s = _UpdateStrings(context.language);
    final theme = Theme.of(context);
    final asset = _check?.asset;
    final sizeMb = asset == null
        ? ''
        : (asset.size / (1024 * 1024)).toStringAsFixed(1);
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.system_update_outlined),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _phase == _Phase.available ||
                            _phase == _Phase.downloading ||
                            _phase == _Phase.ready
                        ? s.available
                        : s.title,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (widget.autoCheck)
                  IconButton(
                    tooltip: s.later,
                    onPressed: _dismiss,
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            if (asset != null &&
                (_phase == _Phase.available ||
                    _phase == _Phase.downloading ||
                    _phase == _Phase.ready)) ...[
              const SizedBox(height: 6),
              Text(
                s.details(
                  _check!.manifest.versionName,
                  _check!.manifest.buildNumber,
                  sizeMb,
                ),
              ),
            ],
            if (_phase == _Phase.upToDate) ...[
              const SizedBox(height: 6),
              Text(s.upToDate),
            ],
            if (_phase == _Phase.downloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 6),
              Text(s.downloading((_progress * 100).round())),
            ],
            if (_phase == _Phase.error && _error != null) ...[
              const SizedBox(height: 6),
              Text(_error == 'verify' ? s.verifyFailed : s.failed),
            ],
            if (_phase == _Phase.ready) ...[
              const SizedBox(height: 6),
              Text(s.installHint),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              children: [
                if (_phase == _Phase.idle ||
                    _phase == _Phase.upToDate ||
                    _phase == _Phase.error)
                  FilledButton.icon(
                    onPressed: () => _runCheck(),
                    icon: const Icon(Icons.refresh),
                    label: Text(s.check),
                  ),
                if (_phase == _Phase.checking)
                  FilledButton.icon(
                    onPressed: null,
                    icon: const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    label: Text(s.checking),
                  ),
                if (_phase == _Phase.available)
                  FilledButton.icon(
                    onPressed: _download,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(s.download),
                  ),
                if (_phase == _Phase.ready)
                  FilledButton.icon(
                    onPressed: _install,
                    icon: const Icon(Icons.install_mobile_outlined),
                    label: Text(s.install),
                  ),
                if (!widget.autoCheck && _phase == _Phase.available)
                  TextButton(onPressed: _dismiss, child: Text(s.later)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
