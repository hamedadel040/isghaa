// SPDX-License-Identifier: AGPL-3.0-or-later
// مشاركة تقرير تقدم PDF عبر ورقة مشاركة نظام التشغيل في «إصغاء».
//
// لماذا حزمة share_plus بدل قناة منصة أصلية مكتوبة هنا؟
// - المشاركة الصحيحة ليست زرًا فقط: أندرويد يحتاج FileProvider
//   ومنح أذونات URI مؤقتة للتطبيق المستلم وتتبع نتيجة الورقة
//   (اختيار وجهة/إلغاء)، وiOS يحتاج UIActivityViewController مع
//   مرساة popover على iPad ونتيجة إتمام/إلغاء. كتابة ذلك يدويًا
//   هنا تعني كود Kotlin/Swift لا يمكن تجميعه أو اختباره على جهاز
//   حقيقي في بيئة التطوير الحالية، فأي خطأ فيه يظهر عند المستخدم.
// - share_plus هي الحزمة القياسية المُصانة من مجتمع Flutter
//   (fluttercommunity/plus_plugins) لهذه المهمة تحديدًا، وتغطي
//   ACTION_SEND على أندرويد وUIActivityViewController على iOS
//   مع نتيجة ShareResult (نجاح/إلغاء/غير مؤكدة).
// - الترخيص: BSD-3-Clause (انظر LICENSE داخل الحزمة)، وهو ترخيص
//   متساهل متوافق مع AGPL-3.0-or-later لهذا التطبيق؛ يبقى إشعار
//   حقوق النشر مع الحزمة كما يشترط الترخيص. لا تكلفة ولا خدمة
//   خارجية: الورقة محلية بالكامل ولا تمر البيانات بأي خادم.
//
// حدود صادقة:
// - «نجاح» على أندرويد يعني أن المستخدم اختار وجهة في الورقة،
//   لا ضمانًا أن الإرسال اكتمل داخل التطبيق المستلم؛ لذلك صياغة
//   رسالة النجاح في الحوار تطلب التأكد من الإتمام هناك.
// - لكي يقرأ التطبيق المستلم الملف، تُكتب نسخة مؤقتة واحدة في
//   مجلد ذاكرة التطبيق المؤقتة (cache، خارج النسخ الاحتياطي
//   السحابي) داخل مجلد مخصص isghaa-share، وتنسخها الحزمة على
//   أندرويد إلى مجلدها cache/share_plus لمنح إذن القراءة (انظر
//   kProgressShareTempDirNames). عند إلغاء الورقة
//   تُحذف فورًا؛ وعند اختيار وجهة قد تبقى حتى المشاركة التالية
//   (تُستبدل/تُنظّف النسخ السابقة) أو «حذف كل البيانات» أو
//   مسح النظام للذاكرة المؤقتة، لأن التطبيق المستلم قد يقرأ
//   الملف بعد إغلاق الورقة. حذفها فورًا بعد الاختيار قد يكسر
//   الاستلام في تطبيقات تقرأ ببطء.
// - لا مشاركة تلقائية أبدًا: لا يُستدعى هذا الملف إلا من زر
//   مشاركة صريح بعد تنبيه الخصوصية في حوار التصدير.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// مجلد النسخة المؤقتة داخل ذاكرة التطبيق المؤقتة. يشمله
/// «حذف كل البيانات» في settings.dart بهذا الاسم نفسه.
const String kProgressShareTempDirName = 'isghaa-share';

/// كل مجلدات الذاكرة المؤقتة التي قد تحوي نسخة من التقرير:
/// مجلدنا أعلاه، ومجلد share_plus الذي تنسخ إليه الحزمة الملف
/// على أندرويد قبل منح التطبيق المستلم إذن قراءته (تُنظّفه
/// الحزمة عند المشاركة التالية، لا فورًا). «حذف كل البيانات»
/// يمسح الاثنين حتى لا تبقى نسخة غير مشفرة بعد الحذف الشامل.
const List<String> kProgressShareTempDirNames = [
  kProgressShareTempDirName,
  'share_plus',
];

/// نتيجة ورقة المشاركة كما تصل من نظام التشغيل.
enum ProgressShareOutcome {
  /// اختار المستخدم وجهة مشاركة في الورقة (لا ضمان اكتمال
  /// الإرسال داخل التطبيق المستلم، خصوصًا على أندرويد).
  shared,

  /// أغلق المستخدم ورقة المشاركة دون اختيار وجهة.
  dismissed,

  /// فُتحت الورقة لكن المنصة لا تؤكد ما اختاره المستخدم.
  unavailable,
}

/// يفتح ورقة مشاركة النظام لملف PDF. قابل للحقن في الاختبارات
/// بمنصة وهمية، فلا تُفتح ورقة حقيقية ولا يُرسل شيء.
typedef ProgressPdfSharer = Future<ProgressShareOutcome> Function({
  required String fileName,
  required Uint8List bytes,
  required String subject,
  Rect? sharePositionOrigin,
});

/// المشاركة الافتراضية عبر share_plus: نسخة مؤقتة واحدة في
/// ذاكرة التطبيق المؤقتة ثم ورقة مشاركة النظام. [platformShare]
/// و[tempDirectory] قابلان للحقن لاختبار هذا المسار نفسه بمنصة
/// وهمية ومجلد مؤقت حقيقي دون جهاز.
Future<ProgressShareOutcome> shareProgressPdfWithSystemSheet({
  required String fileName,
  required Uint8List bytes,
  required String subject,
  Rect? sharePositionOrigin,
  Future<ShareResult> Function(ShareParams params)? platformShare,
  Future<Directory> Function()? tempDirectory,
}) async {
  // اسم الملف يأتي من الحوار بلا أسماء أشخاص؛ نرفض أي مسار
  // احتياطًا حتى لا يُكتب الملف خارج مجلد المشاركة المخصص.
  if (fileName.isEmpty ||
      fileName.contains('/') ||
      fileName.contains(r'\') ||
      !fileName.toLowerCase().endsWith('.pdf')) {
    throw ArgumentError.value(fileName, 'fileName', 'expected a PDF name');
  }
  final temp = await (tempDirectory ?? getTemporaryDirectory)();
  final shareDir = Directory('${temp.path}/$kProgressShareTempDirName');
  await shareDir.create(recursive: true);
  // تنظيف نسخ تقارير سابقة في مجلدنا المخصص فقط، حتى لا تتراكم
  // نسخ غير مشفرة من تقارير قديمة في الذاكرة المؤقتة.
  await for (final entity in shareDir.list()) {
    if (entity is File &&
        entity.path.endsWith('.pdf') &&
        !entity.path.endsWith('/$fileName')) {
      try {
        await entity.delete();
      } catch (_) {
        // نسخة عنيدة لا تمنع المشاركة الحالية؛ سيحاول الحذف
        // الشامل ومسح النظام للذاكرة المؤقتة لاحقًا.
      }
    }
  }
  final file = File('${shareDir.path}/$fileName');
  await file.writeAsBytes(bytes, flush: true);

  final result = await (platformShare ?? SharePlus.instance.share)(
    ShareParams(
      files: [XFile(file.path, name: fileName, mimeType: 'application/pdf')],
      // عنوان عام بلا أي اسم شخصي؛ بلا نص مرافق حتى لا ترفض
      // بعض التطبيقات المستلمة ملفًا مصحوبًا بنص.
      subject: subject,
      title: subject,
      sharePositionOrigin: sharePositionOrigin,
    ),
  );
  final outcome = switch (result.status) {
    ShareResultStatus.success => ProgressShareOutcome.shared,
    ShareResultStatus.dismissed => ProgressShareOutcome.dismissed,
    ShareResultStatus.unavailable => ProgressShareOutcome.unavailable,
  };
  if (outcome == ProgressShareOutcome.dismissed) {
    // لا مستلم اختير، فلا سبب لبقاء نسخة غير مشفرة.
    try {
      await file.delete();
    } catch (_) {
      // بقاؤها في الذاكرة المؤقتة يُنظَّف في المشاركة التالية
      // أو الحذف الشامل؛ لا نحوّل إلغاءً ناجحًا إلى خطأ.
    }
  }
  return outcome;
}
