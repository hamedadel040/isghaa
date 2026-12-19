// طبقة حزم المحتوى الاختيارية عند الطلب (ترجمات معاني وروايات):
// تصميم ومنطق تنزيل لتقليل حجم التطبيق، بلا خادم فعلي بعد.
//
// لماذا: الأصول الحالية ~31.5MB، منها الترجمات العشر ~19.9MB
// والروايات الثلاث (نص+خط) ~5.3MB وخط الأردية ~0.6MB — أي نحو
// 25.8MB (~82% من الأصول) لا يحتاجها كل مستخدم: من يقرأ بالعربية
// وحفص فقط لا يحتاج أيًّا منها. نقلها لحزم تُنزَّل عند الطلب يجعل
// التثبيت الأساسي خفيفًا (مهم لمن اتصالهم ضعيف/مساحتهم ضيقة، وهو
// جمهور التطبيق المجاني أصلًا)، ومن يحتاج لغة أو رواية ينزّلها مرة
// واحدة وتبقى تعمل دون اتصال.
//
// ما يبقى مضمّنًا دائمًا (قرار [decidePlacement] أدناه): مصحف حفص
// (1.39MB، قلب التطبيق والتصحيح الذكي)، فهرس السور، الأذكار
// (~34KB)، التجويد (~69KB)، الحديث (~111KB)، خط أميري (~137KB)،
// والتفسير الميسر (2.53MB) والمعرفة (2.35MB) لأنهما محتوى عربي
// أساسي يفتحه المستخدم يوميًا دون اتصال — وهما المرشحان التاليان
// للحزم إن لزم تقليل إضافي لاحقًا، لا الآن.
//
// حدود صادقة:
// * لا خادم حزم موجودًا بعد: [ContentPackManager.production] معطّل
//   التنزيل صراحة (نفس أسلوب مكتبة القراء)، ولا روابط وهمية تعمل.
//   التفعيل يحتاج استضافة ثابتة (object storage + CDN) تنشر نفس
//   الملفات بمسار `<packId>/<version>/<fileName>` وبصمات الكتالوج.
// * تراخيص المحتوى لا تتغير بالتنزيل: شروط QuranEnc (نقل حرفي +
//   إسناد + أحدث إصدار) وشروط مجمع الملك فهد (مجاني، بلا بيع أو
//   تعديل، مع الإسناد) تسري على الحزم كما على المضمّن؛ انظر
//   assets/translation/SOURCE.md وassets/riwayat/SOURCE.md. شرط
//   «أحدث إصدار» عند QuranEnc يجعل آلية التحديث هنا التزامًا لا
//   ميزة اختيارية.
// * الخطوط داخل الحزم (روايات/أردية) تحتاج تحميلًا ديناميكيًا بـ
//   FontLoader عند الربط، وإزالتها من pubspec عند نقلها فعليًا.
// * الروايات قراءة يدوية فقط؛ تنزيل حزمتها لا يفعّل تصحيحًا ذكيًا
//   لها (حفص فقط)، ولا تُمرَّر نصوصها لنموذج التصحيح أبدًا.
// * لا حزمة اتصال (connectivity) في التبعيات: نوع الشبكة يُحقن
//   عبر [NetworkProbe]، والافتراضي «غير معروف» فيُعامَل بحذر
//   (تنبيه قبل تنزيل كبير) بدل افتراض Wi-Fi.
//
// بديل بحثي عند النشر: Play Asset Delivery (أندرويد) وOn-Demand
// Resources (iOS) يسلّمان الحزم عبر المتجر بلا خادم، لكنهما
// يربطان المحتوى بالمتجر ويختلفان APIًّا؛ الحزم الذاتية هنا تعمل
// على المنصتين بكود واحد وتناسب الاستضافة الذاتية وAGPL، وتبقى
// خيار المتجر متاحًا لاحقًا دون تغيير الكتالوج أو البصمات.
// التحقق من البصمة يجري في isolate (compute): بصمة أكبر ملف
// (5.9MB) قِيست ~1s على آلة التطوير، فلا تُجمَّد الواجهة بها.
//
// الربط (يتركه المنسق): أنشئ مديرًا واحدًا يعيش مع التطبيق، مرّر
// FilePackStore على مجلد مستندات التطبيق، واعرض ContentPacksPage،
// واجعل طبقتا الترجمة/الروايات تقرآن من الحزمة المنزلة عند توفرها.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ChangeNotifier, compute;
import 'package:http/http.dart' as http;

import 'kids.dart' show sha256Hex;

/// نوع الحزمة الاختيارية.
enum PackKind { translation, riwaya }

/// ملف واحد داخل حزمة، بحجمه وبصمته المقاسين من الأصل الفعلي.
class PackFile {
  const PackFile({
    required this.name,
    required this.sizeBytes,
    required this.sha256,
    this.isFont = false,
  });

  /// اسم الملف كما يُنشر على خادم الحزم وكما يُحفظ محليًا.
  final String name;
  final int sizeBytes;

  /// بصمة SHA-256 hex للمحتوى الكامل؛ لا يُثبَّت ملف لا يطابقها.
  final String sha256;

  /// خط يحتاج FontLoader بعد التنزيل قبل عرض نصه.
  final bool isFont;
}

/// حزمة محتوى اختيارية: ترجمة معانٍ أو رواية (نص + خطها).
class ContentPack {
  const ContentPack({
    required this.id,
    required this.kind,
    required this.titleAr,
    required this.titleNative,
    this.titleEn,
    this.titleId,
    this.sourceNoteEn,
    this.sourceNoteId,
    required this.version,
    required this.files,
    required this.sourceNote,
    this.fontFamily,
  });

  /// معرّف ثابت لا يتغير بتغير الإصدار (مجلد التخزين والرابط).
  final String id;
  final PackKind kind;

  /// الاسم بالعربية للواجهة العربية.
  final String titleAr;

  /// الاسم بلغة المحتوى نفسها (كما في مبدّل اللغة الحالي).
  final String titleNative;

  /// الاسم بالإنجليزية للواجهة الإنجليزية؛ غيابه يعني [titleNative]
  /// (أسماء اللغات تُعرض بلغتها). الروايات لها اسم إنجليزي صريح حتى
  /// لا تظهر عناوين عربية في الواجهة الإنجليزية.
  final String? titleEn;

  /// الاسم بالإندونيسية للواجهة الإندونيسية؛ غيابه يعني [titleNative].
  final String? titleId;

  /// إسناد المصدر بالإنجليزية؛ غيابه يعني [sourceNote].
  final String? sourceNoteEn;

  /// إسناد المصدر بالإندونيسية؛ غيابه يعني [sourceNoteEn] أو [sourceNote].
  final String? sourceNoteId;

  /// إصدار المصدر كما يعلنه (QuranEnc / المجمع)، لا إصدار التطبيق.
  final String version;
  final List<PackFile> files;

  /// إسناد المصدر الواجب عرضه (شرط ترخيص، لا زخرفة).
  final String sourceNote;

  /// عائلة الخط التي يُعرض بها النص إن احتاج خطًا خاصًا.
  final String? fontFamily;

  int get totalBytes => files.fold(0, (sum, f) => sum + f.sizeBytes);

  /// مسار النشر النسبي على خادم الحزم.
  String remotePath(PackFile file) => '$id/$version/${file.name}';

  /// العنوان بلغة الواجهة (كود لغة نصي حتى يبقى هذا الملف بلا i18n).
  String titleForCode(String code) => switch (code) {
    'en' => titleEn ?? titleNative,
    'id' => titleId ?? titleNative,
    _ => titleAr,
  };

  /// إسناد المصدر بلغة الواجهة؛ الإسناد شرط ترخيص فيظهر دائمًا
  /// ولو بلغة بديلة عند غياب ترجمته.
  String sourceNoteForCode(String code) => switch (code) {
    'en' => sourceNoteEn ?? sourceNote,
    'id' => sourceNoteId ?? sourceNoteEn ?? sourceNote,
    _ => sourceNote,
  };
}

/// كتالوج الحزم: الأحجام والبصمات مقاسة من ملفات assets الفعلية
/// في المستودع بتاريخ كتابة هذه الطبقة (2026-12-19). عند تحديث أي
/// أصل يجب إعادة قياس حجمه وبصمته ورفع [ContentPack.version] هنا
/// معًا، وإلا رفض التنزيل ملفًا صحيحًا أو قبِل قديمًا.
const List<ContentPack> kContentPackCatalog = [
  ContentPack(
    id: 'translation-en',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — الإنجليزية',
    titleNative: 'English',
    titleEn: 'Meaning translation — English',
    titleId: 'Terjemahan makna — Inggris',
    version: '1.0.22',
    sourceNote: 'مركز روّاد عبر QuranEnc.com',
    sourceNoteEn: 'Rowwad Translation Center via QuranEnc.com',
    sourceNoteId: 'Pusat Terjemahan Rowwad melalui QuranEnc.com',
    files: [
      PackFile(
        name: 'english_rwwad.json',
        sizeBytes: 1192546,
        sha256:
            '4be85cc38291f5d20dbdf3abd48ea397725f0f37c01456d97f23057aa81e0bba',
      ),
    ],
  ),
  ContentPack(
    id: 'translation-id',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — الإندونيسية',
    titleNative: 'Bahasa Indonesia',
    titleEn: 'Meaning translation — Indonesian',
    titleId: 'Terjemahan makna — Indonesia',
    version: '1.0.1',
    sourceNote: 'وزارة الشؤون الدينية الإندونيسية عبر QuranEnc.com',
    sourceNoteEn: 'Indonesian Ministry of Religious Affairs via QuranEnc.com',
    sourceNoteId: 'Kementerian Agama Indonesia melalui QuranEnc.com',
    files: [
      PackFile(
        name: 'indonesian_affairs.json',
        sizeBytes: 1332939,
        sha256:
            'bb8e4c929c191fc639c4174c459cf5885ea0057d2a73eedf3ad8b94f9d585a58',
      ),
    ],
  ),
  ContentPack(
    id: 'translation-tr',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — التركية',
    titleNative: 'Türkçe',
    titleEn: 'Meaning translation — Turkish',
    titleId: 'Terjemahan makna — Turki',
    version: '1.0.4',
    sourceNote: 'مركز روّاد عبر QuranEnc.com',
    sourceNoteEn: 'Rowwad Translation Center via QuranEnc.com',
    sourceNoteId: 'Pusat Terjemahan Rowwad melalui QuranEnc.com',
    files: [
      PackFile(
        name: 'turkish_rwwad.json',
        sizeBytes: 979426,
        sha256:
            '8f0e5cbebb170e53d1060a58f56b25c7be57c181fa011f44dbbe705768cc773e',
      ),
    ],
  ),
  ContentPack(
    id: 'translation-ur',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — الأردية',
    titleNative: 'اردو',
    titleEn: 'Meaning translation — Urdu',
    titleId: 'Terjemahan makna — Urdu',
    version: '1.1.3',
    sourceNote: 'محمد إبراهيم جوناگڑھی بإشراف مركز روّاد عبر QuranEnc.com',
    sourceNoteEn:
        'Muhammad Ibrahim Junagarhi, supervised by Rowwad, via QuranEnc.com',
    sourceNoteId:
        'Muhammad Ibrahim Junagarhi, diawasi Rowwad, melalui QuranEnc.com',
    fontFamily: 'NotoNastaliqUrdu',
    files: [
      PackFile(
        name: 'urdu_junagarhi.json',
        sizeBytes: 5897221,
        sha256:
            '03f0a52b6a55918e5fa782307e80c87bc3a3cc1f33e2f7b316e100b8776a197e',
      ),
      // خط النستعليق يسافر مع حزمته: لا معنى لتضمينه لمن لا يقرأ
      // الأردية، ولا عرض صحيح للأردية بدونه.
      PackFile(
        name: 'NotoNastaliqUrdu-Regular.ttf',
        sizeBytes: 628356,
        sha256:
            'f03bb573bb876913dcfdcaf2e2e7ddac0e5baf47c32521d5fd5d450080343754',
        isFont: true,
      ),
    ],
  ),
  ContentPack(
    id: 'translation-bn',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — البنغالية',
    titleNative: 'বাংলা',
    titleEn: 'Meaning translation — Bengali',
    titleId: 'Terjemahan makna — Bengali',
    version: '1.1.4',
    sourceNote: 'مركز روّاد عبر QuranEnc.com',
    sourceNoteEn: 'Rowwad Translation Center via QuranEnc.com',
    sourceNoteId: 'Pusat Terjemahan Rowwad melalui QuranEnc.com',
    files: [
      PackFile(
        name: 'bengali_rwwad.json',
        sizeBytes: 2906794,
        sha256:
            'a2987c77c0324c373153ad1a41e800d6e116951dcd5e4ae2dda4ed3032e75da4',
      ),
    ],
  ),
  ContentPack(
    id: 'translation-fr',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — الفرنسية',
    titleNative: 'Français',
    titleEn: 'Meaning translation — French',
    titleId: 'Terjemahan makna — Prancis',
    version: '1.0.3',
    sourceNote: 'Rashid Ma’ash عبر QuranEnc.com',
    sourceNoteEn: 'Rashid Ma’ash via QuranEnc.com',
    sourceNoteId: 'Rashid Ma’ash melalui QuranEnc.com',
    files: [
      PackFile(
        name: 'french_rashid.json',
        sizeBytes: 1283020,
        sha256:
            'bd10f6b32fd67dfa50e39d7cfac8270d439f77c48ac5bdff6a40f315913ef3b3',
      ),
    ],
  ),
  ContentPack(
    id: 'translation-es',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — الإسبانية',
    titleNative: 'Español',
    titleEn: 'Meaning translation — Spanish',
    titleId: 'Terjemahan makna — Spanyol',
    version: '1.0.2',
    sourceNote: 'Muhammad Isa Garcia عبر QuranEnc.com',
    sourceNoteEn: 'Muhammad Isa Garcia via QuranEnc.com',
    sourceNoteId: 'Muhammad Isa Garcia melalui QuranEnc.com',
    files: [
      PackFile(
        name: 'spanish_garcia.json',
        sizeBytes: 1246794,
        sha256:
            '3f342b8c0d4c7b95538cf9e96ff22c0b738af6fa08985bce9f80f11da2cc6973',
      ),
    ],
  ),
  ContentPack(
    id: 'translation-zh',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — الصينية',
    titleNative: '中文',
    titleEn: 'Meaning translation — Chinese',
    titleId: 'Terjemahan makna — Mandarin',
    version: '1.0.8',
    sourceNote: 'Muhammad Makeen بمراجعة Muhammad Sulaiman عبر QuranEnc.com',
    sourceNoteEn:
        'Muhammad Makeen, reviewed by Muhammad Sulaiman, via QuranEnc.com',
    sourceNoteId:
        'Muhammad Makeen, ditinjau Muhammad Sulaiman, melalui QuranEnc.com',
    files: [
      PackFile(
        name: 'chinese_suliman.json',
        sizeBytes: 846029,
        sha256:
            'f79e1e83bee6651bb1473af4def3587b3e75895b9873b465ab744a1096c374b7',
      ),
    ],
  ),
  ContentPack(
    id: 'translation-ja',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — اليابانية',
    titleNative: '日本語',
    titleEn: 'Meaning translation — Japanese',
    titleId: 'Terjemahan makna — Jepang',
    version: '1.0.13',
    sourceNote: 'Saeed Sato بإشراف مركز روّاد عبر QuranEnc.com',
    sourceNoteEn:
        'Saeed Sato, supervised by Rowwad Translation Center, via QuranEnc.com',
    sourceNoteId:
        'Saeed Sato, diawasi Pusat Terjemahan Rowwad, melalui QuranEnc.com',
    files: [
      PackFile(
        name: 'japanese_saeedsato.json',
        sizeBytes: 2682641,
        sha256:
            '5a1caf930f6a601844581303a0ec90f545f1bde2778ed13044f68f9ad963af13',
      ),
    ],
  ),
  ContentPack(
    id: 'translation-ru',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — الروسية',
    titleNative: 'Русский',
    titleEn: 'Meaning translation — Russian',
    titleId: 'Terjemahan makna — Rusia',
    version: '1.0.1',
    sourceNote: 'مركز روّاد للترجمة عبر QuranEnc.com',
    sourceNoteEn: 'Rowwad Translation Center via QuranEnc.com',
    sourceNoteId: 'Pusat Terjemahan Rowwad melalui QuranEnc.com',
    files: [
      PackFile(
        name: 'russian_rwwad.json',
        sizeBytes: 1546560,
        sha256:
            'b9f894be1fa782b552f59b7b2d0d0860c784421216d7110354eaa370ab52623c',
      ),
    ],
  ),
  ContentPack(
    id: 'translation-pt',
    kind: PackKind.translation,
    titleAr: 'ترجمة المعاني — البرتغالية',
    titleNative: 'Português',
    titleEn: 'Meaning translation — Portuguese',
    titleId: 'Terjemahan makna — Portugis',
    version: '1.4.1',
    sourceNote: 'Dr. Helmi Nasr بإشراف مركز روّاد عبر QuranEnc.com',
    sourceNoteEn: 'Dr. Helmi Nasr, supervised by Rowwad Translation Center, via QuranEnc.com',
    sourceNoteId: 'Dr. Helmi Nasr, di bawah pengawasan Rowwad Translation Center, melalui QuranEnc.com',
    files: [
      PackFile(
        name: 'portuguese_nasr.json',
        sizeBytes: 1233832,
        sha256:
            'fc93289cc60f4ce5a4ab00e80d725ba63eb02ab3399c953b0a89d8589497a8c0',
      ),
    ],
  ),
  ContentPack(
    id: 'riwaya-warsh',
    kind: PackKind.riwaya,
    titleAr: 'رواية ورش عن نافع',
    titleNative: 'ورش عن نافع',
    titleEn: 'Warsh riwaya — from Nafi',
    titleId: 'Riwayat Warsy — dari Nafi',
    version: '0.10',
    sourceNote: 'مجمع الملك فهد لطباعة المصحف الشريف (قراءة يدوية فقط)',
    sourceNoteEn:
        'King Fahd Glorious Quran Printing Complex (manual reading only)',
    sourceNoteId:
        'Kompleks Percetakan Al-Qur\u2019an Raja Fahd (hanya baca manual)',
    fontFamily: 'KFGQPCWarsh',
    files: [
      PackFile(
        name: 'warsh.json',
        sizeBytes: 1500346,
        sha256:
            '2df0310cda28929acb5cdf1cbc5692986175b079f691c089844486154d956dc8',
      ),
      PackFile(
        name: 'warsh.10.ttf',
        sizeBytes: 256048,
        sha256:
            'e6347a1b4cf0ca32e9cb187a7db8c9ecee0d5e384269ca6a943373a34ff747fb',
        isFont: true,
      ),
    ],
  ),
  ContentPack(
    id: 'riwaya-qaloon',
    kind: PackKind.riwaya,
    titleAr: 'رواية قالون عن نافع',
    titleNative: 'قالون عن نافع',
    titleEn: 'Qalun riwaya — from Nafi',
    titleId: 'Riwayat Qalun — dari Nafi',
    version: '0.10',
    sourceNote: 'مجمع الملك فهد لطباعة المصحف الشريف (قراءة يدوية فقط)',
    sourceNoteEn:
        'King Fahd Glorious Quran Printing Complex (manual reading only)',
    sourceNoteId:
        'Kompleks Percetakan Al-Qur\u2019an Raja Fahd (hanya baca manual)',
    fontFamily: 'KFGQPCQaloon',
    files: [
      PackFile(
        name: 'qaloon.json',
        sizeBytes: 1493799,
        sha256:
            '347acc055e3932dc33d898afe75d40dd06650aafda0196ebde80224e87c2ce94',
      ),
      PackFile(
        name: 'qaloon.10.ttf',
        sizeBytes: 260592,
        sha256:
            '95e7f9268fd4ab9f8b79d2ed3827e0c8a78f80195c02c6cbadb97c90d837b1e3',
        isFont: true,
      ),
    ],
  ),
  ContentPack(
    id: 'riwaya-doori',
    kind: PackKind.riwaya,
    titleAr: 'رواية الدوري عن أبي عمرو',
    titleNative: 'الدوري عن أبي عمرو',
    titleEn: 'al-Duri riwaya — from Abu Amr',
    titleId: 'Riwayat ad-Duri — dari Abu Amr',
    version: '0.09',
    sourceNote: 'مجمع الملك فهد لطباعة المصحف الشريف (قراءة يدوية فقط)',
    sourceNoteEn:
        'King Fahd Glorious Quran Printing Complex (manual reading only)',
    sourceNoteId:
        'Kompleks Percetakan Al-Qur\u2019an Raja Fahd (hanya baca manual)',
    fontFamily: 'KFGQPCDoori',
    files: [
      PackFile(
        name: 'doori.json',
        sizeBytes: 1496478,
        sha256:
            'f0c721d1c36c48cb8f8bcf213d047603186ef88763b9f527d1a7291f9d96bba7',
      ),
      PackFile(
        name: 'doori.9.ttf',
        sizeBytes: 264804,
        sha256:
            '8a3c14c522ba4ef99d2ece6711ea45c5d7994568d98cf862c448e025592bf746',
        isFont: true,
      ),
    ],
  ),
];

// كل البصمات أعلاه مقاسة من الملفات الفعلية، و[ContentPackManager]
// يرفض أصلًا تنزيل أي حزمة فيها ملف بلا بصمة صالحة الشكل.

/// مجموع ما يوفّره نقل الكتالوج كله خارج التطبيق (بايت).
int get kCatalogTotalBytes =>
    kContentPackCatalog.fold(0, (sum, p) => sum + p.totalBytes);

/// أين يعيش محتوى ما: مضمّنًا في التطبيق أم حزمة عند الطلب.
enum PackPlacement { bundled, onDemand }

/// قاعدة قرار التضمين، قابلة للاختبار وإعادة الضبط عند الربط:
/// الأساسي اليومي دون اتصال يبقى مضمّنًا مهما كبر (حفص)، والصغير
/// يبقى مضمّنًا لأن كلفة تنزيله وإدارته أكبر من توفيره، وما عداه
/// (لغة/رواية لا يحتاجها كل مستخدم) يُنزَّل عند الطلب.
PackPlacement decidePlacement({
  required bool essentialOffline,
  required int sizeBytes,
  int bundledThresholdBytes = 512 * 1024,
}) {
  if (essentialOffline) return PackPlacement.bundled;
  if (sizeBytes <= bundledThresholdBytes) return PackPlacement.bundled;
  return PackPlacement.onDemand;
}

/// حالة حزمة كما تراها الواجهة.
enum PackStatus {
  /// غير منزلة (وقد يوجد جزء قابل للاستئناف).
  notDownloaded,

  /// تنزيل جارٍ الآن.
  downloading,

  /// توقف (إلغاء/انقطاع) والجزء المنزل محفوظ للاستئناف.
  paused,

  /// اكتمل التنزيل ويجري التحقق من البصمات قبل التثبيت.
  verifying,

  /// مثبتة بإصدار الكتالوج الحالي.
  installed,

  /// مثبتة بإصدار أقدم من الكتالوج: تعمل، والتحديث متاح.
  updateAvailable,

  /// فشل آخر محاولة؛ الجزء الصالح محفوظ ما لم يكن تالفًا.
  failed,
}

/// لقطة حالة حزمة واحدة.
class PackState {
  const PackState({
    required this.status,
    this.downloadedBytes = 0,
    this.installedVersion,
    this.errorCode,
    this.pinned = false,
    this.lastUsedAt,
  });

  final PackStatus status;

  /// بايتات محفوظة محليًا من الإصدار الجاري تنزيله (للاستئناف
  /// والتقدم)، لا حجم المثبت.
  final int downloadedBytes;

  final String? installedVersion;
  final PackErrorCode? errorCode;

  /// قيد الاستخدام فعليًا (لغة/رواية مختارة): لا تُحذف ولا تُخلَى
  /// تلقائيًا أبدًا.
  final bool pinned;
  final DateTime? lastUsedAt;

  bool get isInstalled =>
      status == PackStatus.installed || status == PackStatus.updateAvailable;

  double progressFor(ContentPack pack) => pack.totalBytes == 0
      ? 0
      : (downloadedBytes / pack.totalBytes).clamp(0, 1).toDouble();

  PackState copyWith({
    PackStatus? status,
    int? downloadedBytes,
    String? installedVersion,
    bool clearInstalledVersion = false,
    PackErrorCode? errorCode,
    bool clearError = false,
    bool? pinned,
    DateTime? lastUsedAt,
  }) => PackState(
    status: status ?? this.status,
    downloadedBytes: downloadedBytes ?? this.downloadedBytes,
    installedVersion: clearInstalledVersion
        ? null
        : (installedVersion ?? this.installedVersion),
    errorCode: clearError ? null : (errorCode ?? this.errorCode),
    pinned: pinned ?? this.pinned,
    lastUsedAt: lastUsedAt ?? this.lastUsedAt,
  );
}

/// أسباب فشل/رفض مهيكلة، تترجمها الواجهة ولا تُعرض خامًا.
enum PackErrorCode {
  downloadsDisabled,
  offline,
  needsWifiConfirmation,
  storageCapExceeded,
  checksumMismatch,
  sizeMismatch,
  missingChecksum,
  httpError,
  networkError,
  pinned,
  unknownPack,
  alreadyDownloading,
  cancelled,
}

class PackException implements Exception {
  const PackException(this.code, [this.detail]);
  final PackErrorCode code;
  final String? detail;
  @override
  String toString() =>
      'PackException($code${detail == null ? '' : ': $detail'})';
}

/// نوع الشبكة الحالي كما يراه مسبار محقون.
enum NetworkKind { wifi, mobile, unknown, offline }

typedef NetworkProbe = Future<NetworkKind> Function();

/// سياسات الحجم والتنبيه. الافتراضيات محافظة: سقف كلي يمنع ابتلاع
/// مساحة الهاتف، وتنبيه بيانات قبل أي تنزيل يتجاوز 1MB على شبكة
/// غير Wi-Fi مؤكدة (أصغر حزمة ~0.98MB فالتنبيه عمليًا لكل الحزم
/// على بيانات الهاتف، وهو المقصود).
class PackPolicy {
  const PackPolicy({
    this.maxTotalBytes = 100 * 1024 * 1024,
    this.wifiWarnAboveBytes = 1024 * 1024,
  });

  /// سقف مجموع الحزم المثبتة والأجزاء المحفوظة.
  final int maxTotalBytes;

  /// فوق هذا الحجم على غير Wi-Fi يلزم تأكيد صريح من المستخدم.
  final int wifiWarnAboveBytes;

  bool needsWifiConfirmation({
    required NetworkKind network,
    required int remainingBytes,
  }) =>
      network != NetworkKind.wifi &&
      network != NetworkKind.offline &&
      remainingBytes > wifiWarnAboveBytes;
}

/// رد جلب ملف: تيار البايتات، وهل احترم الخادم الاستئناف فعلًا.
class FetchResponse {
  const FetchResponse({required this.body, required this.resumed});

  final Stream<List<int>> body;

  /// true إن رد الخادم بـ206 من الموضع المطلوب؛ false إن أرسل
  /// الملف من الصفر (200) فيجب رمي الجزء القديم قبل الكتابة.
  final bool resumed;
}

/// جالب ملفات الحزم. التنفيذ الإنتاجي [HttpPackFetcher]؛ الاختبارات
/// تحقن جالبًا وهميًا، فلا شبكة في الاختبارات أبدًا.
abstract interface class PackFetcher {
  Future<FetchResponse> fetch(Uri url, {required int rangeStart});
}

/// جالب HTTP حقيقي بطلب Range للاستئناف. لا يُستخدم إلا بعد تفعيل
/// خادم الحزم وتمرير عنوانه للمدير.
class HttpPackFetcher implements PackFetcher {
  HttpPackFetcher({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Future<FetchResponse> fetch(Uri url, {required int rangeStart}) async {
    final request = http.Request('GET', url);
    if (rangeStart > 0) {
      request.headers['Range'] = 'bytes=$rangeStart-';
    }
    final http.StreamedResponse response;
    try {
      response = await _client.send(request);
    } on http.ClientException catch (e) {
      throw PackException(PackErrorCode.networkError, e.message);
    }
    if (response.statusCode == 206) {
      return FetchResponse(body: response.stream, resumed: rangeStart > 0);
    }
    if (response.statusCode == 200) {
      return FetchResponse(body: response.stream, resumed: false);
    }
    // استنزف التيار حتى لا يبقى اتصال معلق، ثم ارفض.
    await response.stream.drain<void>().catchError((_) {});
    throw PackException(
      PackErrorCode.httpError,
      'HTTP ${response.statusCode} for $url',
    );
  }
}

/// تخزين الحزم المحلي: أجزاء `.part` للاستئناف، وملفات مثبتة،
/// ومانيفست JSON. واجهة حتى تُختبر الإدارة كلها في الذاكرة.
abstract interface class PackStore {
  Future<int> partialLength(String packId, String fileName);
  Future<void> appendPartial(String packId, String fileName, List<int> bytes);
  Future<List<int>> readPartial(String packId, String fileName);
  Future<void> discardPartial(String packId, String fileName);

  /// ينقل الجزء المكتمل المتحقق منه إلى مكانه المثبت (يستبدل أي
  /// نسخة أقدم من الملف نفسه ذرّيًا قدر إمكان المنصة).
  Future<void> commitPartial(String packId, String fileName);

  Future<List<int>?> readInstalled(String packId, String fileName);
  Future<void> deletePack(String packId);
  Future<String?> readManifest();
  Future<void> writeManifest(String json);
}

final RegExp _safeSegment = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

void _checkSegment(String value, String what) {
  // معرّفات وأسماء ملفات من الكتالوج فقط؛ أي مسار متسلل يُرفض حتى
  // لا يكتب تنزيل خارج مجلد الحزم أبدًا.
  if (!_safeSegment.hasMatch(value) || value.contains('..')) {
    throw ArgumentError.value(value, what, 'unsafe path segment');
  }
}

/// مخزن في الذاكرة للاختبارات والمعاينة.
class InMemoryPackStore implements PackStore {
  final Map<String, List<int>> _partials = {};
  final Map<String, List<int>> _installed = {};
  String? _manifest;

  String _key(String packId, String fileName) {
    _checkSegment(packId, 'packId');
    _checkSegment(fileName, 'fileName');
    return '$packId/$fileName';
  }

  @override
  Future<int> partialLength(String packId, String fileName) async =>
      _partials[_key(packId, fileName)]?.length ?? 0;

  @override
  Future<void> appendPartial(
    String packId,
    String fileName,
    List<int> bytes,
  ) async {
    (_partials[_key(packId, fileName)] ??= []).addAll(bytes);
  }

  @override
  Future<List<int>> readPartial(String packId, String fileName) async =>
      List.of(_partials[_key(packId, fileName)] ?? const []);

  @override
  Future<void> discardPartial(String packId, String fileName) async {
    _partials.remove(_key(packId, fileName));
  }

  @override
  Future<void> commitPartial(String packId, String fileName) async {
    final key = _key(packId, fileName);
    final bytes = _partials.remove(key);
    if (bytes == null) {
      throw StateError('no partial to commit for $key');
    }
    _installed[key] = bytes;
  }

  @override
  Future<List<int>?> readInstalled(String packId, String fileName) async {
    final bytes = _installed[_key(packId, fileName)];
    return bytes == null ? null : List.of(bytes);
  }

  @override
  Future<void> deletePack(String packId) async {
    _checkSegment(packId, 'packId');
    _partials.removeWhere((k, _) => k.startsWith('$packId/'));
    _installed.removeWhere((k, _) => k.startsWith('$packId/'));
  }

  @override
  Future<String?> readManifest() async => _manifest;

  @override
  Future<void> writeManifest(String json) async => _manifest = json;
}

/// مخزن ملفات حقيقي تحت مجلد يمرره المنسق (مستندات التطبيق عادة).
/// كل حزمة في مجلدها، والأجزاء بلاحقة `.part`، والمانيفست ملف
/// واحد بجانبها. التثبيت إعادة تسمية داخل المجلد نفسه.
class FilePackStore implements PackStore {
  FilePackStore(this.root);

  final Directory root;

  Directory _packDir(String packId) {
    _checkSegment(packId, 'packId');
    return Directory('${root.path}/$packId');
  }

  File _partialFile(String packId, String fileName) {
    _checkSegment(fileName, 'fileName');
    return File('${_packDir(packId).path}/$fileName.part');
  }

  File _installedFile(String packId, String fileName) {
    _checkSegment(fileName, 'fileName');
    return File('${_packDir(packId).path}/$fileName');
  }

  @override
  Future<int> partialLength(String packId, String fileName) async {
    final file = _partialFile(packId, fileName);
    return await file.exists() ? file.length() : 0;
  }

  @override
  Future<void> appendPartial(
    String packId,
    String fileName,
    List<int> bytes,
  ) async {
    final file = _partialFile(packId, fileName);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, mode: FileMode.append, flush: true);
  }

  @override
  Future<List<int>> readPartial(String packId, String fileName) async {
    final file = _partialFile(packId, fileName);
    return await file.exists() ? file.readAsBytes() : const [];
  }

  @override
  Future<void> discardPartial(String packId, String fileName) async {
    final file = _partialFile(packId, fileName);
    if (await file.exists()) await file.delete();
  }

  @override
  Future<void> commitPartial(String packId, String fileName) async {
    final partial = _partialFile(packId, fileName);
    final target = _installedFile(packId, fileName);
    // rename يستبدل الهدف ذرّيًا على POSIX/Android/iOS.
    await partial.rename(target.path);
  }

  @override
  Future<List<int>?> readInstalled(String packId, String fileName) async {
    final file = _installedFile(packId, fileName);
    return await file.exists() ? file.readAsBytes() : null;
  }

  @override
  Future<void> deletePack(String packId) async {
    final dir = _packDir(packId);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  File get _manifestFile => File('${root.path}/manifest.json');

  @override
  Future<String?> readManifest() async =>
      await _manifestFile.exists() ? _manifestFile.readAsString() : null;

  @override
  Future<void> writeManifest(String json) async {
    await root.create(recursive: true);
    // كتابة مؤقتة ثم إعادة تسمية: انقطاع أثناء الكتابة لا يفسد
    // المانيفست السابق.
    final tmp = File('${root.path}/manifest.json.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(_manifestFile.path);
  }
}

/// مقارنة إصدارات منقّطة رقميًا (1.0.22 > 1.0.4، و0.10 > 0.09).
/// أجزاء غير رقمية تُعامَل صفرًا؛ لا يُخمَّن ترتيب نصي.
int comparePackVersions(String a, String b) {
  final pa = a.split('.');
  final pb = b.split('.');
  final length = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < length; i++) {
    final va = i < pa.length ? (int.tryParse(pa[i]) ?? 0) : 0;
    final vb = i < pb.length ? (int.tryParse(pb[i]) ?? 0) : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

bool _isValidSha256(String value) => RegExp(r'^[0-9a-f]{64}$').hasMatch(value);

/// بصمة في isolate للملفات الكبيرة حتى لا تتجمد الواجهة، ومباشرة
/// للصغيرة حيث كلفة الـisolate أكبر من الحساب نفسه.
Future<String> _sha256(List<int> bytes) => bytes.length > 512 * 1024
    ? compute(sha256Hex, bytes)
    : Future.value(sha256Hex(bytes));

/// مدير الحزم: حالات، تنزيل قابل للاستئناف والإلغاء، تحقق بصمة،
/// تحديث ذرّي (القديم يعمل حتى يثبت الجديد)، حذف، سقف مساحة مع
/// إخلاء LRU لا يمس المثبّت قيد الاستخدام، وتنبيه Wi-Fi.
class ContentPackManager extends ChangeNotifier {
  ContentPackManager({
    required this.store,
    this.catalog = kContentPackCatalog,
    this.fetcher,
    this.baseUri,
    this.policy = const PackPolicy(),
    NetworkProbe? networkProbe,
    DateTime Function()? clock,
  }) : _networkProbe = networkProbe ?? (() async => NetworkKind.unknown),
       _clock = clock ?? DateTime.now {
    for (final pack in catalog) {
      _states[pack.id] = const PackState(status: PackStatus.notDownloaded);
    }
  }

  /// الإعداد الإنتاجي الحالي: لا خادم حزم بعد، فالتنزيل معطّل
  /// صراحة والحزم تبقى مضمّنة في التطبيق حتى يُفعَّل المصدر.
  factory ContentPackManager.production({required PackStore store}) =>
      ContentPackManager(store: store);

  final PackStore store;
  final List<ContentPack> catalog;
  final PackFetcher? fetcher;

  /// جذر نشر الحزم (https)، أو null ما دام المصدر غير مفعّل.
  final Uri? baseUri;
  final PackPolicy policy;
  final NetworkProbe _networkProbe;
  final DateTime Function() _clock;

  final Map<String, PackState> _states = {};
  final Set<String> _cancelRequested = {};

  bool get downloadsEnabled => fetcher != null && baseUri != null;

  ContentPack packById(String packId) {
    for (final pack in catalog) {
      if (pack.id == packId) return pack;
    }
    throw PackException(PackErrorCode.unknownPack, packId);
  }

  PackState stateOf(String packId) {
    packById(packId);
    return _states[packId]!;
  }

  /// بايتات محفوظة فعليًا: مثبتة (بحجم إصدارها المثبت كما في
  /// المانيفست) + أجزاء قابلة للاستئناف.
  int get usageBytes {
    var total = 0;
    for (final pack in catalog) {
      final state = _states[pack.id]!;
      if (state.installedVersion != null) {
        total += _installedBytes[pack.id] ?? 0;
      }
      total += state.downloadedBytes;
    }
    return total;
  }

  final Map<String, int> _installedBytes = {};

  int get remainingCapBytes => policy.maxTotalBytes - usageBytes;

  void _setState(String packId, PackState state) {
    _states[packId] = state;
    notifyListeners();
  }

  /// يقرأ المانيفست والأجزاء المحفوظة ويبني الحالات الابتدائية.
  /// مانيفست تالف أو غائب يعني «لا شيء مثبت» لا انهيارًا؛ وملفات
  /// مثبتة بلا قيد مانيفست (انقطاع قبل الحفظ) لا تُعد مثبتة.
  Future<void> load() async {
    final manifest = await _readManifest();
    for (final pack in catalog) {
      var partial = 0;
      for (final file in pack.files) {
        partial += await store.partialLength(pack.id, file.name);
      }
      final entry = manifest[pack.id];
      if (entry == null) {
        _installedBytes.remove(pack.id);
        _states[pack.id] = PackState(
          status: partial > 0 ? PackStatus.paused : PackStatus.notDownloaded,
          downloadedBytes: partial,
        );
        continue;
      }
      _installedBytes[pack.id] = entry.bytes;
      final outdated = comparePackVersions(entry.version, pack.version) < 0;
      _states[pack.id] = PackState(
        status: outdated ? PackStatus.updateAvailable : PackStatus.installed,
        downloadedBytes: partial,
        installedVersion: entry.version,
        pinned: entry.pinned,
        lastUsedAt: entry.lastUsedAt,
      );
    }
    notifyListeners();
  }

  Future<Map<String, _ManifestEntry>> _readManifest() async {
    // مانيفست تالف/متضخم/غير قابل للقراءة (UTF-8 فاسد مثلًا) يعني
    // «لا شيء مثبت» لا انهيار إقلاع؛ والحجم والعدد محصوران قبل
    // التحليل، ولا تُقبل إلا حزم الكتالوج المعروفة.
    final String? raw;
    try {
      raw = await store.readManifest();
    } catch (_) {
      return {};
    }
    if (raw == null || raw.isEmpty || raw.length > 256 * 1024) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return {};
      final knownIds = {for (final pack in catalog) pack.id};
      final result = <String, _ManifestEntry>{};
      for (final e in decoded.entries.take(catalog.length * 4)) {
        if (!knownIds.contains(e.key)) continue;
        final entry = _ManifestEntry.fromJson(e.value);
        if (entry != null) result[e.key] = entry;
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  Future<void> _persistManifest() async {
    final manifest = <String, dynamic>{};
    for (final pack in catalog) {
      final state = _states[pack.id]!;
      if (!state.isInstalled || state.installedVersion == null) continue;
      manifest[pack.id] = _ManifestEntry(
        version: state.installedVersion!,
        bytes: _installedBytes[pack.id] ?? pack.totalBytes,
        pinned: state.pinned,
        lastUsedAt: state.lastUsedAt,
      ).toJson();
    }
    await store.writeManifest(jsonEncode(manifest));
  }

  Uri _urlFor(ContentPack pack, PackFile file) {
    final base = baseUri!;
    // https إلزامي إلا لخادم تطوير محلي؛ محتوى ديني لا يسافر مكشوفًا
    // ولا يقبل حقنًا في الطريق (البصمة خط دفاع ثانٍ لا أول).
    final isLoopback = base.host == 'localhost' || base.host == '127.0.0.1';
    if (base.scheme != 'https' && !isLoopback) {
      throw PackException(
        PackErrorCode.downloadsDisabled,
        'pack source must be https',
      );
    }
    return base.resolve(pack.remotePath(file));
  }

  /// ينزّل حزمة (أو يحدّثها) مع استئناف من الجزء المحفوظ.
  ///
  /// يرمي [PackException] بـneedsWifiConfirmation قبل أي بايت إن
  /// كانت الشبكة غير Wi-Fi مؤكدة والحجم المتبقي كبيرًا ولم يمرَّر
  /// [confirmedMobileData]؛ الواجهة تسأل المستخدم ثم تعيد المحاولة.
  /// الإلغاء عبر [cancel] يبقي الجزء للاستئناف ولا يرمي.
  Future<void> download(
    String packId, {
    bool confirmedMobileData = false,
  }) async {
    final pack = packById(packId);
    final before = _states[packId]!;
    if (before.status == PackStatus.downloading ||
        before.status == PackStatus.verifying) {
      throw const PackException(PackErrorCode.alreadyDownloading);
    }
    if (before.status == PackStatus.installed) return; // مثبتة حديثًا.
    if (!downloadsEnabled) {
      throw const PackException(PackErrorCode.downloadsDisabled);
    }
    for (final file in pack.files) {
      if (!_isValidSha256(file.sha256)) {
        // بصمة غير مقاسة بعد (خط الأردية): رفض صريح بدل تنزيل
        // بلا تحقق.
        throw PackException(PackErrorCode.missingChecksum, file.name);
      }
    }

    // المتبقي فعليًا بعد خصم ما هو محفوظ للاستئناف.
    var saved = 0;
    for (final file in pack.files) {
      final length = await store.partialLength(pack.id, file.name);
      saved += length > file.sizeBytes ? file.sizeBytes : length;
    }
    final remaining = pack.totalBytes - saved;

    final network = await _networkProbe();
    if (network == NetworkKind.offline) {
      throw const PackException(PackErrorCode.offline);
    }
    if (!confirmedMobileData &&
        policy.needsWifiConfirmation(
          network: network,
          remainingBytes: remaining,
        )) {
      throw const PackException(PackErrorCode.needsWifiConfirmation);
    }

    // سقف المساحة على ذروة الاستخدام أثناء التنزيل: المثبت القديم
    // يبقى حتى يثبت الجديد، فالذروة = الحالي + المتبقي.
    if (usageBytes + remaining > policy.maxTotalBytes) {
      throw const PackException(PackErrorCode.storageCapExceeded);
    }

    _cancelRequested.remove(packId);
    _setState(
      packId,
      before.copyWith(
        status: PackStatus.downloading,
        downloadedBytes: saved,
        clearError: true,
      ),
    );

    try {
      for (final file in pack.files) {
        final done = await _downloadFile(pack, file);
        if (!done) {
          // أُلغي: الجزء محفوظ، والحالة متوقفة قابلة للاستئناف.
          final state = _states[packId]!;
          _setState(
            packId,
            state.copyWith(
              status: state.installedVersion != null
                  ? (comparePackVersions(
                              state.installedVersion!,
                              pack.version,
                            ) <
                            0
                        ? PackStatus.updateAvailable
                        : PackStatus.installed)
                  : PackStatus.paused,
            ),
          );
          return;
        }
      }

      _setState(
        packId,
        _states[packId]!.copyWith(status: PackStatus.verifying),
      );
      // تحقق كامل قبل أي تثبيت: لا يُستبدل قديم صالح بجديد تالف.
      for (final file in pack.files) {
        final bytes = await store.readPartial(pack.id, file.name);
        if (bytes.length != file.sizeBytes) {
          await store.discardPartial(pack.id, file.name);
          throw PackException(PackErrorCode.sizeMismatch, file.name);
        }
        if (await _sha256(bytes) != file.sha256) {
          await store.discardPartial(pack.id, file.name);
          throw PackException(PackErrorCode.checksumMismatch, file.name);
        }
      }
      for (final file in pack.files) {
        await store.commitPartial(pack.id, file.name);
      }
      _installedBytes[packId] = pack.totalBytes;
      _setState(
        packId,
        _states[packId]!.copyWith(
          status: PackStatus.installed,
          downloadedBytes: 0,
          installedVersion: pack.version,
          lastUsedAt: _clock(),
          clearError: true,
        ),
      );
      await _persistManifest();
    } on PackException catch (e) {
      final state = _states[packId]!;
      var partial = 0;
      for (final file in pack.files) {
        partial += await store.partialLength(pack.id, file.name);
      }
      _setState(
        packId,
        state.copyWith(
          status: state.installedVersion != null
              ? (comparePackVersions(state.installedVersion!, pack.version) < 0
                    ? PackStatus.updateAvailable
                    : PackStatus.installed)
              : PackStatus.failed,
          downloadedBytes: partial,
          errorCode: e.code,
        ),
      );
      rethrow;
    }
  }

  /// ينزّل ملفًا واحدًا مستأنفًا. يعيد false عند الإلغاء.
  Future<bool> _downloadFile(ContentPack pack, PackFile file) async {
    var length = await store.partialLength(pack.id, file.name);
    if (length > file.sizeBytes) {
      // جزء أطول من الملف نفسه تالف حتمًا: ابدأ من الصفر.
      await store.discardPartial(pack.id, file.name);
      length = 0;
    }
    if (length == file.sizeBytes) return true; // مكتمل من محاولة سابقة.

    final response = await fetcher!.fetch(
      _urlFor(pack, file),
      rangeStart: length,
    );
    if (!response.resumed && length > 0) {
      // الخادم تجاهل Range وأرسل من الصفر: رمي القديم حتى لا
      // يلتصق ببداية جديدة ويفسد البصمة.
      await store.discardPartial(pack.id, file.name);
      _adjustDownloaded(pack.id, -length);
      length = 0;
    }
    await for (final chunk in response.body) {
      if (_cancelRequested.contains(pack.id)) return false;
      if (length + chunk.length > file.sizeBytes) {
        // خادم يرسل أكثر من المعلن: لا نكتب الزائد ولا نثق به.
        await store.discardPartial(pack.id, file.name);
        throw PackException(PackErrorCode.sizeMismatch, file.name);
      }
      await store.appendPartial(pack.id, file.name, chunk);
      length += chunk.length;
      _adjustDownloaded(pack.id, chunk.length);
    }
    if (length != file.sizeBytes) {
      // انقطع التيار قبل الاكتمال: الجزء محفوظ للاستئناف.
      throw PackException(PackErrorCode.networkError, file.name);
    }
    return true;
  }

  void _adjustDownloaded(String packId, int delta) {
    final state = _states[packId]!;
    final pack = packById(packId);
    final next = (state.downloadedBytes + delta)
        .clamp(0, pack.totalBytes)
        .toInt();
    _setState(packId, state.copyWith(downloadedBytes: next));
  }

  /// يطلب إيقاف تنزيل جارٍ؛ الجزء المنزل يبقى للاستئناف.
  void cancel(String packId) {
    packById(packId);
    _cancelRequested.add(packId);
  }

  /// يحذف حزمة مثبتة وأجزاءها. المثبّتة قيد الاستخدام تُرفض إلا
  /// بـ[force] صريح من الواجهة بعد تحذير المستخدم.
  Future<void> delete(String packId, {bool force = false}) async {
    final pack = packById(packId);
    final state = _states[packId]!;
    if (state.status == PackStatus.downloading ||
        state.status == PackStatus.verifying) {
      throw const PackException(PackErrorCode.alreadyDownloading);
    }
    if (state.pinned && !force) {
      throw const PackException(PackErrorCode.pinned);
    }
    await store.deletePack(pack.id);
    _installedBytes.remove(packId);
    _setState(packId, const PackState(status: PackStatus.notDownloaded));
    await _persistManifest();
  }

  /// يعلّم حزمة بأنها قيد الاستخدام (اللغة/الرواية المختارة) أو
  /// يحررها. المثبّتة لا تُحذف ولا تُخلَى تلقائيًا.
  Future<void> setPinned(String packId, bool pinned) async {
    packById(packId);
    _setState(packId, _states[packId]!.copyWith(pinned: pinned));
    await _persistManifest();
  }

  /// يسجل استخدامًا فعليًا لترتيب الإخلاء الأقل استخدامًا.
  Future<void> touch(String packId) async {
    packById(packId);
    _setState(packId, _states[packId]!.copyWith(lastUsedAt: _clock()));
    await _persistManifest();
  }

  /// يعيد التحقق من بصمات المثبت (تلف تخزين/عبث). عند الفشل تعود
  /// الحزمة «غير منزلة» ويُحذف التالف حتى لا يُعرض نص مشكوك فيه.
  Future<bool> verifyInstalled(String packId) async {
    final pack = packById(packId);
    final state = _states[packId]!;
    if (!state.isInstalled) return false;
    if (comparePackVersions(state.installedVersion!, pack.version) != 0) {
      // إصدار أقدم من الكتالوج: بصماته ليست بصمات الكتالوج الحالي،
      // فلا حكم هنا؛ التحديث هو الطريق.
      return true;
    }
    for (final file in pack.files) {
      final bytes = await store.readInstalled(pack.id, file.name);
      if (bytes == null ||
          bytes.length != file.sizeBytes ||
          await _sha256(bytes) != file.sha256) {
        await store.deletePack(pack.id);
        _installedBytes.remove(packId);
        _setState(
          packId,
          const PackState(
            status: PackStatus.failed,
            errorCode: PackErrorCode.checksumMismatch,
          ),
        );
        await _persistManifest();
        return false;
      }
    }
    return true;
  }

  /// خطة إخلاء لتحرير [bytesNeeded]: الأقل استخدامًا أولًا، ولا
  /// تشمل أبدًا مثبّتة قيد الاستخدام أو جارية التنزيل. تعيد
  /// المعرّفات المقترحة فقط؛ التنفيذ قرار واجهة/مستخدم.
  List<String> evictionPlan(int bytesNeeded) {
    if (bytesNeeded <= 0) return const [];
    final candidates =
        catalog.where((pack) {
          final state = _states[pack.id]!;
          return state.isInstalled &&
              !state.pinned &&
              state.status != PackStatus.downloading;
        }).toList()..sort((a, b) {
          final ta = _states[a.id]!.lastUsedAt;
          final tb = _states[b.id]!.lastUsedAt;
          if (ta == null && tb == null) return 0;
          if (ta == null) return -1; // لم تُستخدم قط: تُخلَى أولًا.
          if (tb == null) return 1;
          return ta.compareTo(tb);
        });
    final plan = <String>[];
    var freed = 0;
    for (final pack in candidates) {
      if (freed >= bytesNeeded) break;
      plan.add(pack.id);
      freed += _installedBytes[pack.id] ?? pack.totalBytes;
    }
    return plan;
  }

  /// ينفذ خطة إخلاء (حذف فعلي) ويعيد ما حُرّر فعلًا بالبايت.
  Future<int> applyEviction(List<String> packIds) async {
    var freed = 0;
    for (final packId in packIds) {
      final state = _states[packId];
      if (state == null || state.pinned) continue;
      freed += _installedBytes[packId] ?? 0;
      await delete(packId);
    }
    return freed;
  }
}

class _ManifestEntry {
  const _ManifestEntry({
    required this.version,
    required this.bytes,
    required this.pinned,
    required this.lastUsedAt,
  });

  final String version;
  final int bytes;
  final bool pinned;
  final DateTime? lastUsedAt;

  Map<String, dynamic> toJson() => {
    'version': version,
    'bytes': bytes,
    'pinned': pinned,
    if (lastUsedAt != null) 'lastUsedAt': lastUsedAt!.toIso8601String(),
  };

  static _ManifestEntry? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final version = json['version'];
    final bytes = json['bytes'];
    if (version is! String ||
        version.isEmpty ||
        version.length > 64 ||
        bytes is! int ||
        bytes < 0 ||
        bytes > 512 * 1024 * 1024) {
      return null;
    }
    final lastUsedRaw = json['lastUsedAt'];
    return _ManifestEntry(
      version: version,
      bytes: bytes,
      pinned: json['pinned'] == true,
      lastUsedAt: lastUsedRaw is String ? DateTime.tryParse(lastUsedRaw) : null,
    );
  }
}

/// تنسيق حجم للعرض (MB/KB بأرقام لاتينية كما في بقية الواجهة).
String formatPackBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
