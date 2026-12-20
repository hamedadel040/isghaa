// طبقة قراءة المحتوى من الحزم المنزلة: الترجمة والرواية تُقرآن
// من حزمتهما المثبتة إن وُجدت سليمة، ويرجع التطبيق للمحتوى
// المضمّن تلقائيًا عند غياب الحزمة أو تلفها أو تعذّر أي خطوة.
//
// قواعد الأمان (محتوى ديني، فلا نص مشكوك فيه يُعرض أبدًا):
// * لا تُقرأ حزمة إلا مثبتة بإصدار الكتالوج الحالي حرفيًا، وبعد
//   إعادة التحقق من حجم وبصمة SHA-256 لكل ملفاتها عند كل فتح
//   ([ContentPackManager.verifyInstalled]، في isolate للكبير).
//   حزمة أقدم من الكتالوج لا تُقرأ ما دام المضمّن أحدث منها
//   (شرط «أحدث إصدار» عند QuranEnc)، وأحدث من الكتالوج لا تُقرأ
//   لأن بصماتها غير معروفة لهذا الإصدار من التطبيق؛ في الحالتين
//   المضمّن هو المعروض والتحديث/التطبيق الأحدث هو الطريق.
// * حزمة تالفة البصمة تُحذف وتُعلَّم فاشلة (سلوك verifyInstalled)
//   ثم يُعرض المضمّن؛ لا يُعرض التالف ولا ينهار الفتح.
// * خط الحزمة (روايات/أردية) يُحمَّل ديناميكيًا بـFontLoader قبل
//   عرض نصه؛ فشل تحميل الخط يعني رجوعًا كاملًا للمضمّن (نصًا
//   وخطًا) لا عرض نص رواية بخط غير خطها.
// * أي استثناء في الطريق كله (تخزين/مانيفست/فك ترميز) رجوع
//   للمضمّن، لا خطأ يراه المستخدم؛ والمضمّن نفسه إن فشل تحليله
//   يبقى خطأه ظاهرًا كما كان (لا بديل ثالث يُخمَّن).
//
// حدود صادقة: أُزيلت من pubspec ترجمات غير لغتي الواجهة
// (en/id تبقيان مضمّنتين) والروايات الثلاث وخطوطها، فغياب
// حزمتها حالة «نزّلها أولًا» مهيكلة ([PackRequiredException])
// لا خطأ تحميل عام، ولا يُعرض بديل من لغة/رواية أخرى. أما
// en/id فغياب/تلف حزمتهما رجوع للمضمّن كما كان. الروايات
// قراءة يدوية فقط:
// قراءتها من حزمة لا تفعّل تصحيحًا ذكيًا لها (حفص فقط).
//
// المدير المشترك الإنتاجي يعيش هنا لا في صفحة الحزم: القراءة
// والصفحة على مدير واحد ومخزن واحد فلا يتنافس مديران على نفس
// الأجزاء والمانيفست، وحالة التنزيل الجاري صحيحة في المكانين.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:flutter/services.dart' show ByteData, FontLoader;
import 'package:path_provider/path_provider.dart';

import 'content_packs.dart';
import 'kids.dart' show sha256Hex;

/// من أين قُرئ محتوى معروض فعلًا: مضمّنًا أم من حزمة منزلة.
/// يُحمل مع البيانات المحللة حتى تكون الإجابة قابلة للاختبار
/// ولا يدّعي أحد مصدرًا غير ما عُرض.
enum ContentOrigin { bundled, downloadedPack }

/// المحتوى المطلوب غير مضمّن في التطبيق وحزمته غير مثبتة
/// سليمة بإصدار الكتالوج (غائبة/تالفة/أقدم/أحدث/فشل خطها):
/// حالة «نزّلها أولًا» مهيكلة تحمل [packId] لتعرض الواجهة
/// اسم الحزمة وحجمها وزر تنزيلها/استئنافها، بدل خطأ عام أو
/// عرض بديل من لغة/رواية أخرى. لا شبكة عند رميها؛ التنزيل
/// يبقى بضغطة المستخدم وحده.
class PackRequiredException implements Exception {
  const PackRequiredException(this.packId);

  /// معرّف الحزمة في الكتالوج (`translation-<lang>` / `riwaya-<name>`).
  final String packId;

  @override
  String toString() => 'PackRequiredException($packId)';
}

/// تحميل خط من بايتات حزمة تحت عائلة معلنة. التنفيذ الإنتاجي
/// [FontLoader]؛ الاختبارات تحقن مسجلًا وهميًا.
typedef PackFontLoader = Future<void> Function(String family, List<int> bytes);

/// مزوّد مدير الحزم للقراءة؛ null أو استثناء يعني «لا حزم» فيرجع
/// القارئ للمضمّن. الإنتاجي هو المدير المشترك أدناه.
typedef PackManagerProvider = Future<ContentPackManager?> Function();

Future<void> _loadFontWithFontLoader(String family, List<int> bytes) async {
  final loader = FontLoader(family)
    ..addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  await loader.load();
}

/// مصدر قراءة نصوص الحزم المثبتة المتحقق منها، مع رجوع صامت
/// عند أي غياب/تلف/فشل (يعيد null فيتولى المستدعي المضمّن إن
/// وُجد، أو حالة «نزّلها أولًا» إن لم يوجد). لا شبكة هنا
/// أبدًا: التنزيل قرار مستخدم، والقراءة محلية فقط.
class PackContentSource {
  PackContentSource(
    this._managerProvider, {
    PackFontLoader? fontLoader,
    DateTime Function()? clock,
  }) : _fontLoader = fontLoader ?? _loadFontWithFontLoader,
       _clock = clock ?? DateTime.now;

  /// مصدر على مدير بعينه (اختبارات، أو مدير صفحة الحزم).
  factory PackContentSource.forManager(
    ContentPackManager manager, {
    PackFontLoader? fontLoader,
    DateTime Function()? clock,
  }) => PackContentSource(
    () async => manager,
    fontLoader: fontLoader,
    clock: clock,
  );

  /// المصدر الإنتاجي المشترك على المدير المشترك؛ يعيش مع
  /// التطبيق فيبقى سجل الخطوط المحملة صالحًا بين الفتحات.
  static final PackContentSource shared = PackContentSource(
    sharedContentPackManager,
  );

  final PackManagerProvider _managerProvider;
  final PackFontLoader _fontLoader;
  final DateTime Function() _clock;

  /// خطوط حُمّلت فعلًا في هذه العملية، بمفتاح العائلة وبصمة
  /// الملف: إعادة فتح نفس الحزمة لا تعيد تحميل خطها، وحزمة
  /// محدثة بخط جديد (بصمة مختلفة) تُحمَّل فوق القديم.
  final Set<String> _loadedFonts = {};

  /// نص ملف [fileName] من حزمة [packId] المثبتة المتحقق منها،
  /// أو null لأي سبب يجعل الحزمة غير صالحة للعرض الآن (غير
  /// مثبتة، إصدار غير إصدار الكتالوج، بصمة تالفة، خط تعذّر
  /// تحميله، تخزين غير متاح). لا يرمي أبدًا.
  Future<String?> readPackText(String packId, String fileName) async {
    try {
      final manager = await _managerProvider();
      if (manager == null) return null;
      final pack = manager.packById(packId);
      final file = pack.files.where((f) => f.name == fileName).firstOrNull;
      if (file == null || file.isFont) return null;
      final state = manager.stateOf(packId);
      if (!state.isInstalled || state.installedVersion != pack.version) {
        // غائبة أو أقدم/أحدث من الكتالوج: المضمّن هو المعروض،
        // والحزمة ليست قيد الاستخدام فلا تبقى مثبّتة ضد الحذف.
        await _unpinQuietly(manager, packId);
        return null;
      }
      // إعادة تحقق كاملة عند كل فتح: تلف تخزين أو عبث بعد
      // التثبيت يُكشف قبل العرض لا بعده، والتالف يُحذف ويُعلَّم.
      if (!await manager.verifyInstalled(packId)) {
        await _unpinQuietly(manager, packId);
        return null;
      }
      // الخط قبل النص: نص رواية/أردية بلا خطه عرضٌ خاطئ، ففشل
      // الخط رجوع كامل للمضمّن لا عرض ناقص.
      for (final fontFile in pack.files.where((f) => f.isFont)) {
        final family = pack.fontFamily;
        if (family == null) return null;
        final key = '$family|${fontFile.sha256}';
        if (_loadedFonts.contains(key)) continue;
        final fontBytes = await manager.store.readInstalled(
          packId,
          fontFile.name,
        );
        // البايتات التي ستُحمَّل خطًا هي نفسها المتحقق منها:
        // تبديل الملف بين verifyInstalled والقراءة لا يمر.
        if (fontBytes == null ||
            fontBytes.length != fontFile.sizeBytes ||
            await _sha256(fontBytes) != fontFile.sha256) {
          return null;
        }
        await _fontLoader(family, fontBytes);
        _loadedFonts.add(key);
      }
      final bytes = await manager.store.readInstalled(packId, fileName);
      // إعادة بصمة على البايتات المقروءة فعلًا، لا على قراءة
      // التحقق السابقة: عبث/تلف بين القراءتين لا يُعرض.
      if (bytes == null ||
          bytes.length != file.sizeBytes ||
          await _sha256(bytes) != file.sha256) {
        return null;
      }
      // فك صارم: بايتات ليست UTF-8 سليمًا لا تُعرض مشوّهة.
      final text = utf8.decode(bytes);
      await _markInUseQuietly(manager, pack);
      return text;
    } catch (_) {
      // أي فشل في الطريق (مدير/تخزين/خط/ترميز) رجوع للمضمّن؛
      // القراءة لا تنهار بسبب حزمة اختيارية.
      return null;
    }
  }

  /// يعلّم الحزمة قيد الاستخدام فعليًا: تثبيت ضد الحذف/الإخلاء
  /// لها، وفك تثبيت أخواتها من نفس النوع (لغة/رواية مختارة
  /// واحدة في كل نوع)، وتسجيل استخدام لترتيب الإخلاء بحد أقصى
  /// مرة في اليوم حتى لا تُكتب المانيفست عند كل فتح. أفضل جهد:
  /// فشل الحفظ لا يمنع عرض محتوى متحقق منه.
  Future<void> _markInUseQuietly(
    ContentPackManager manager,
    ContentPack pack,
  ) async {
    try {
      for (final other in manager.catalog) {
        if (other.kind != pack.kind || other.id == pack.id) continue;
        final otherState = manager.stateOf(other.id);
        // المثبتة فقط: حزمة حُذفت للتو من صفحة الحزم لا يُبعث
        // تثبيتها بسباق قراءة جارية.
        if (otherState.pinned && otherState.isInstalled) {
          await manager.setPinned(other.id, false);
        }
      }
      final state = manager.stateOf(pack.id);
      if (!state.isInstalled) return;
      if (!state.pinned) await manager.setPinned(pack.id, true);
      final lastUsed = manager.stateOf(pack.id).lastUsedAt;
      if (lastUsed == null ||
          _clock().difference(lastUsed) >= const Duration(days: 1)) {
        await manager.touch(pack.id);
      }
    } catch (_) {
      // تثبيت/استخدام تعذّر حفظه: العرض يمضي، والفتح التالي يعيد.
    }
  }

  /// بصمة في isolate للكبير حتى لا تتجمد الواجهة عند كل فتح،
  /// كتحقق المدير نفسه.
  static Future<String> _sha256(List<int> bytes) => bytes.length > 512 * 1024
      ? compute(sha256Hex, bytes)
      : Future.value(sha256Hex(bytes));

  Future<void> _unpinQuietly(ContentPackManager manager, String packId) async {
    try {
      if (manager.stateOf(packId).pinned) {
        await manager.setPinned(packId, false);
      }
    } catch (_) {
      // فك تثبيت تعذّر: لا يغيّر حكم الرجوع للمضمّن.
    }
  }
}

Future<ContentPackManager>? _sharedManager;

/// المدير الإنتاجي الواحد المشترك بين صفحة الحزم وقراءة
/// المحتوى: `<مستندات التطبيق>/content_packs` مفعّلًا على
/// المصدر المنشور ببصمات الكتالوج، يُبنى ويُحمَّل مرة واحدة
/// فيبقى التنزيل الجاري والحالات صحيحة بين الصفحة والقراءة.
/// فشل الوصول للتخزين يعيد مديرًا بتنزيل معطّل صراحة (كتالوج
/// للعرض، وقراءة ترجع للمضمّن) ولا يُحبس الفشل: المحاولة
/// التالية تعيد التهيئة.
Future<ContentPackManager> sharedContentPackManager() async {
  final future = _sharedManager ??= createContentPackManager();
  final manager = await future;
  if (!manager.downloadsEnabled && identical(_sharedManager, future)) {
    // تهيئة فاشلة (تخزين): لا تُحبس للأبد؛ هذه المحاولة تبقى
    // على المعطّل الصريح والمحاولة التالية تعيد الإنشاء. فحص
    // الهوية حتى لا يمسح مستدعٍ متأخر محاولة أحدث بدأت بعده
    // فيعيش مديران على نفس المخزن.
    _sharedManager = null;
  }
  return manager;
}

/// يبني مديرًا إنتاجيًا على مجلد مستندات التطبيق (الدعم ثم
/// المؤقت عند غيابه)، أو على seams محقونة للاختبارات فقط.
/// تعذّر التخزين كله يعني مدير عرض بتنزيل معطّل، لا انهيارًا
/// ولا تنزيلًا لذاكرة تتبخر عند إعادة التشغيل.
Future<ContentPackManager> createContentPackManager({
  Future<Directory> Function()? documentsDirectory,
  PackFetcher? fetcher,
  NetworkProbe? networkProbe,
}) async {
  try {
    Directory docs;
    if (documentsDirectory != null) {
      docs = await documentsDirectory();
    } else {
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
    return ContentPackManager(store: InMemoryPackStore());
  }
}

/// للاختبارات فقط: التخلص من المدير المشترك حتى لا تتسرب حالة
/// بين اختبارات تفتح الصفحة أو تقرأ محتوى من مسار التطبيق
/// الحقيقي.
Future<void> resetSharedContentPackManagerForTesting() async {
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
