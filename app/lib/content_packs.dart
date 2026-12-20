// طبقة حزم المحتوى الاختيارية عند الطلب (ترجمات معاني وروايات):
// تنزيل فعلي مفعّل من مصدر ثابت منشور، لتقليل حجم التطبيق.
//
// لماذا: كان المضمّن 33,830,664 بايت (32.26MiB، gzip9 نحو
// 8.30MiB)، منه الترجمات الإحدى عشرة 21,147,802 بايت والروايات
// الثلاث (نص+خط) 5,272,067 وخط الأردية 628,356 — أي كتالوج
// 27,048,225 بايت (25.80MiB) لا يحتاجها كل مستخدم (قياس
// 2026-12-19، docs/install-size.md). نُفّذ النقل الآمن: أُزيلت
// من pubspec الترجمات التسع غير لغتي الواجهة والروايات الثلاث
// وخطوطها (24,522,740 بايت خامًا، gzip9 نحو 6,384,667) فصار
// المضمّن 9,307,924 بايت؛ الإنجليزية والإندونيسية بقيتا
// مضمّنتين (لغتا الواجهة، دون اتصال من أول تثبيت) وإزالتهما
// قرار منتج مؤجل موثّق في docs/install-size.md. من يحتاج لغة
// أو رواية أخرى ينزّلها مرة واحدة وتبقى تعمل دون اتصال،
// وغيابها بوابة «نزّلها أولًا» لا بديل من غيرها.
//
// ما يبقى مضمّنًا دائمًا (قرار [decidePlacement] أدناه): مصحف حفص
// (1.39MB، قلب التطبيق والتصحيح الذكي)، فهرس السور، الأذكار
// (~34KB)، التجويد (~69KB)، الحديث (~111KB)، خط أميري (~137KB)،
// والتفسير الميسر (2.53MB) والمعرفة (2.35MB) لأنهما محتوى عربي
// أساسي يفتحه المستخدم يوميًا دون اتصال — وهما المرشحان التاليان
// للحزم إن لزم تقليل إضافي لاحقًا، لا الآن.
//
// حدود صادقة:
// * المصدر المنشور هو [kContentPackBaseUri] (ملفات ثابتة على موقع
//   المشروع) بمسار `<packId>/<version>/<fileName>` وبصمات الكتالوج،
//   و[ContentPackManager.production] مفعّل عليه فعليًا. التنزيل لا
//   يبدأ إلا بضغطة المستخدم، وعندها يرى المضيف عنوان IP والحزمة
//   المطلوبة (موثّق في الخصوصية).
// * القراءة مربوطة بالحزم (pack_content.dart): الترجمة/الرواية
//   المثبتة سليمة بإصدار الكتالوج تُقرأ من حزمتها بعد إعادة
//   التحقق من بصماتها وتحميل خطها ديناميكيًا. en/id المضمّنتان
//   يرجع إليهما عند غياب/تلف/قدم الحزمة؛ وغير المضمّنة غيابها
//   حالة «نزّلها أولًا» مهيكلة (PackRequiredException) تعرض
//   حجم الحزمة وزر تنزيلها، بلا بديل من لغة/رواية أخرى.
// * تراخيص المحتوى لا تتغير بالتنزيل: شروط QuranEnc (نقل حرفي +
//   إسناد + أحدث إصدار) وشروط مجمع الملك فهد (مجاني، بلا بيع أو
//   تعديل، مع الإسناد) تسري على الحزم كما على المضمّن؛ انظر
//   assets/translation/SOURCE.md وassets/riwayat/SOURCE.md. شرط
//   «أحدث إصدار» عند QuranEnc يجعل آلية التحديث هنا التزامًا لا
//   ميزة اختيارية.
// * الخطوط داخل الحزم (روايات/أردية) تُحمَّل ديناميكيًا بـ
//   FontLoader عند القراءة من الحزمة، وهي غير مضمّنة في
//   pubspec؛ فشل خطها يعني بوابة تنزيل لا عرضًا بخط غيره.
//   خط البنغالية وحده بقي مضمّنًا لأن حزمتها نص فقط.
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
// الربط: مدير إنتاجي واحد مشترك بين صفحة الحزم وقراءة المحتوى
// (pack_content.dart) يعيش مع التطبيق على FilePackStore بمجلد
// مستندات التطبيق، حتى لا يتنافس مديران على نفس الأجزاء.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ChangeNotifier, compute;
import 'package:http/http.dart' as http;

import 'kids.dart' show sha256Hex;

/// جذر نشر حزم المحتوى الإنتاجي المنشور. الشرطة الأخيرة جزء من
/// العقد (بدونها يستبدل [Uri.resolve] آخر مقطع)، والمدير يطبّع
/// غيابها دفاعيًا أيضًا حتى لا يكسر عنوان بلا شرطة التنزيل كله.
const String kContentPackBaseUri = 'https://isghaa.vercel.app/packs/';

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
  storageError,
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

/// جالب HTTP حقيقي بطلب Range للاستئناف من المصدر المنشور.
///
/// أمان الشبكة: إعادة التوجيه معطّلة صراحة فلا يحوّل ردٌّ الطلبَ
/// إلى مضيف آخر أو يخفّضه إلى http (البصمة تحمي المحتوى، لكنها لا
/// تحمي الخصوصية ولا تمنع إرسال الطلب لمكان لم يقصده المستخدم)،
/// ورد 206 لا يُقبل إلا بـContent-Range يبدأ من الموضع المطلوب
/// حرفيًا، ومهلة لرد الخادم ومهلة خمول للتيار حتى لا يعلّق تنزيل
/// للأبد على اتصال ميت.
class HttpPackFetcher implements PackFetcher {
  HttpPackFetcher({
    http.Client? client,
    this.responseTimeout = const Duration(seconds: 30),
    this.idleTimeout = const Duration(seconds: 60),
  }) : _client = client ?? http.Client();

  final http.Client _client;

  /// مهلة انتظار ترويسات الرد قبل اعتبار الاتصال ميتًا.
  final Duration responseTimeout;

  /// مهلة خمول التيار بين قطعتين متتاليتين.
  final Duration idleTimeout;

  static final RegExp _contentRange = RegExp(r'^bytes (\d+)-(\d+)/(\d+|\*)$');

  /// يغلق العميل الداخلي. المدير يستدعيها عند التخلص منه؛ المدير
  /// المشترك الإنتاجي يعيش مع التطبيق فلا يُغلق عمليًا.
  void close() => _client.close();

  @override
  Future<FetchResponse> fetch(Uri url, {required int rangeStart}) async {
    final request = http.Request('GET', url)
      ..followRedirects = false
      ..maxRedirects = 0;
    if (rangeStart > 0) {
      request.headers['Range'] = 'bytes=$rangeStart-';
    }
    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(responseTimeout);
    } on PackException {
      rethrow;
    } catch (e) {
      // ClientException/TimeoutException/أخطاء مقبس: كلها خطأ شبكة
      // مهيكل للواجهة، لا استثناء خام يعلّق حالة التنزيل.
      throw PackException(PackErrorCode.networkError, '$e');
    }
    if (response.statusCode == 200) {
      return FetchResponse(
        body: response.stream.timeout(idleTimeout),
        resumed: false,
      );
    }
    if (response.statusCode == 206) {
      final header = response.headers['content-range'];
      final match = header == null ? null : _contentRange.firstMatch(header);
      final start = match == null ? null : int.tryParse(match.group(1)!);
      final end = match == null ? null : int.tryParse(match.group(2)!);
      final totalRaw = match?.group(3);
      final total = totalRaw == null || totalRaw == '*'
          ? null
          : int.tryParse(totalRaw);
      final lengthHeader = int.tryParse(
        response.headers['content-length'] ?? '',
      );
      final valid =
          start != null &&
          start == rangeStart &&
          end != null &&
          end >= start &&
          (total == null || end < total) &&
          (lengthHeader == null || lengthHeader == end - start + 1);
      if (!valid) {
        // 206 من موضع غير المطلوب يعني بايتات لا تلتصق بالجزء
        // المحفوظ؛ رفضه هنا أرخص من بصمة فاشلة بعد تنزيل كامل.
        await _drain(response);
        throw PackException(
          PackErrorCode.httpError,
          'invalid Content-Range for $url',
        );
      }
      return FetchResponse(
        body: response.stream.timeout(idleTimeout),
        resumed: rangeStart > 0,
      );
    }
    // يشمل 3xx: لا نتبع إعادة توجيه لمصدر محتوى ثابت معروف.
    await _drain(response);
    throw PackException(
      PackErrorCode.httpError,
      'HTTP ${response.statusCode} for $url',
    );
  }

  Future<void> _drain(http.StreamedResponse response) async {
    // استنزف التيار حتى لا يبقى اتصال معلق، بمهلة حتى لا يعلّق
    // الاستنزاف نفسه على خادم لا يرسل ولا يغلق.
    try {
      await response.stream.drain<void>().timeout(responseTimeout);
    } catch (_) {
      // الرفض قائم أصلًا؛ فشل الاستنزاف لا يغيّر الحكم.
    }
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
  FilePackStore(
    this.root, {
    this.maxFileBytes = 64 * 1024 * 1024,
    this.maxManifestBytes = 256 * 1024,
  });

  final Directory root;

  /// سقف قراءة ملف واحد (مثبت/جزء): أكبر ملف كتالوج حالي نحو
  /// 5.9MB، فملف أضخم من السقف على القرص تالف/معبث به حتمًا
  /// ولا يُقرأ كاملًا في الذاكرة قبل فحص حجمه وبصمته.
  final int maxFileBytes;

  /// سقف قراءة المانيفست قبل تحليله (يطابق حد المدير).
  final int maxManifestBytes;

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
    if (!await file.exists() || await file.length() > maxFileBytes) {
      // جزء فوق السقف تالف: فارغ هنا يعني فشل حجم/بصمة عند
      // التحقق فيُرمى، بدل تحميله كاملًا في الذاكرة.
      return const [];
    }
    return file.readAsBytes();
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
    if (!await file.exists() || await file.length() > maxFileBytes) {
      // مثبت فوق السقف تالف/معبث به: null هنا يعني فشل تحقق
      // فيُحذف ويُعرض المضمّن، بدل قراءته كاملًا في الذاكرة.
      return null;
    }
    return file.readAsBytes();
  }

  @override
  Future<void> deletePack(String packId) async {
    final dir = _packDir(packId);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  File get _manifestFile => File('${root.path}/manifest.json');

  @override
  Future<String?> readManifest() async {
    final file = _manifestFile;
    if (!await file.exists() || await file.length() > maxManifestBytes) {
      // مانيفست متضخم لا يُقرأ كاملًا قبل حد الحجم؛ المدير
      // يعامل غيابه «لا شيء مثبت» بأمان.
      return null;
    }
    return file.readAsString();
  }

  static int _manifestTmpCounter = 0;

  @override
  Future<void> writeManifest(String json) async {
    await root.create(recursive: true);
    // كتابة مؤقتة ثم إعادة تسمية: انقطاع أثناء الكتابة لا يفسد
    // المانيفست السابق. اسم المؤقت فريد لكل كتابة حتى لا تتصادم
    // كتابتان متزامنتان على نفس الملف.
    final tmp = File(
      '${root.path}/manifest.json.tmp.$pid.${_manifestTmpCounter++}',
    );
    try {
      await tmp.writeAsString(json, flush: true);
      await tmp.rename(_manifestFile.path);
    } catch (_) {
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    }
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
/// تحديث يبقي القديم حتى تتحقق ملفات الجديد كلها ثم يستبدلها
/// ملفًا ملفًا (انقطاع أثناء الاستبدال نفسه قد يخلط إصدارين،
/// والمانيفست لا يدّعي الجديد قبل اكتماله)، حذف، سقف مساحة مع
/// إخلاء LRU لا يمس المثبّت قيد الاستخدام، وتنبيه Wi-Fi.
class ContentPackManager extends ChangeNotifier {
  ContentPackManager({
    required this.store,
    this.catalog = kContentPackCatalog,
    this.fetcher,
    this.baseUri,
    this.policy = const PackPolicy(),
    this.downloadIdleTimeout = const Duration(seconds: 60),
    NetworkProbe? networkProbe,
    DateTime Function()? clock,
  }) : _networkProbe = networkProbe ?? (() async => NetworkKind.unknown),
       _clock = clock ?? DateTime.now {
    for (final pack in catalog) {
      _states[pack.id] = const PackState(status: PackStatus.notDownloaded);
    }
  }

  /// الإعداد الإنتاجي: تنزيل مفعّل فعليًا من المصدر المنشور
  /// [kContentPackBaseUri] عبر HTTPS وببصمات الكتالوج. [fetcher]
  /// و[networkProbe] حقن للاختبارات فقط (عميل وهمي، بلا شبكة
  /// حقيقية)؛ الافتراضي جالب HTTP حقيقي ومسبار «غير معروف» حذر
  /// فيُطلب تأكيد قبل التنزيل الكبير حتى يتوفر مسبار اتصال فعلي.
  factory ContentPackManager.production({
    required PackStore store,
    PackFetcher? fetcher,
    NetworkProbe? networkProbe,
  }) => ContentPackManager(
    store: store,
    fetcher: fetcher ?? HttpPackFetcher(),
    baseUri: Uri.parse(kContentPackBaseUri),
    networkProbe: networkProbe,
  );

  final PackStore store;
  final List<ContentPack> catalog;
  final PackFetcher? fetcher;

  /// جذر نشر الحزم (https)، أو null عند تعطيل المصدر صراحة
  /// (تخزين غير متاح مثلًا) فتُعطَّل أزرار التنزيل بدل وهمها.
  final Uri? baseUri;
  final PackPolicy policy;

  /// أقصى خمول بلا بايتات أثناء تنزيل ملف قبل اعتباره منقطعًا
  /// (الجزء محفوظ للاستئناف). يكمّل مهلة [HttpPackFetcher] ويحمي
  /// حتى من جالب لا يفرض مهلة تيار بنفسه.
  final Duration downloadIdleTimeout;
  final NetworkProbe _networkProbe;
  final DateTime Function() _clock;

  final Map<String, PackState> _states = {};
  final Set<String> _cancelRequested = {};

  /// حزم لها تنزيل محجوز أو جارٍ الآن. الحجز متزامن قبل أول await
  /// حتى لا يمرّ ضغطتان متتاليتان، والتنزيلات متسلسلة عالميًا حتى
  /// لا يتجاوز تنزيلان معًا سقف المساحة الذي فحصه كلٌّ وحده.
  final Set<String> _activeDownloads = {};

  /// حزم يجري التحقق من بصمات مثبتها الآن (عند القراءة منها):
  /// حذفها أو إعادة تحميل الحالات أثناء التحقق يسبق حكم البصمة
  /// أو يبعث حالة محذوفة، فيُرفضان حتى ينتهي.
  final Set<String> _verifying = {};

  /// تحقق بصمة جارٍ لكل حزمة يُشارَك بين القراءات المتزامنة:
  /// فتحان لنفس الترجمة/الرواية معًا لا يرفض ثانيهما فيرجع
  /// للمضمّن أو «نزّلها أولًا» رغم سلامة الحزمة.
  final Map<String, Future<bool>> _verifyFutures = {};

  /// إصدار الكتالوج الذي تنتمي إليه أجزاء `.part` المحفوظة لكل
  /// حزمة، مسجل في المانيفست قبل أول بايت: جزء من إصدار أقدم لا
  /// يُستأنف عليه إصدار جديد أبدًا (يُرمى عند التحميل).
  final Map<String, String> _partialVersions = {};

  bool _disposed = false;

  /// التنزيل مفعّل فقط بجالب وعنوان صالح آمن معًا؛ عنوان http غير
  /// محلي أو ببيانات اعتماد/استعلام لا يفعّل الأزرار ثم يفشل.
  bool get downloadsEnabled => fetcher != null && _isUsableBaseUri(baseUri);

  static bool _isUsableBaseUri(Uri? uri) {
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      return false;
    }
    if (uri.hasQuery || uri.hasFragment) return false;
    if (uri.scheme == 'https') return true;
    // http لخادم تطوير محلي فقط؛ محتوى ديني لا يسافر مكشوفًا ولا
    // يقبل حقنًا في الطريق (البصمة خط دفاع ثانٍ لا أول).
    return uri.scheme == 'http' &&
        (uri.host == 'localhost' || uri.host == '127.0.0.1');
  }

  @override
  void dispose() {
    _disposed = true;
    cancelAll();
    final f = fetcher;
    if (f is HttpPackFetcher) f.close();
    super.dispose();
  }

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
    // تنزيل ينهي عمله بعد التخلص من المدير لا يرمي من الإشعار.
    if (!_disposed) notifyListeners();
  }

  /// بايتات محفوظة لحزمة واحدة: مثبتها + جزؤها القابل للاستئناف.
  int storedBytesFor(String packId) {
    final state = stateOf(packId);
    return (state.installedVersion != null
            ? (_installedBytes[packId] ?? 0)
            : 0) +
        state.downloadedBytes;
  }

  /// يقرأ المانيفست والأجزاء المحفوظة ويبني الحالات الابتدائية.
  /// مانيفست تالف أو غائب يعني «لا شيء مثبت» لا انهيارًا؛ وملفات
  /// مثبتة بلا قيد مانيفست (انقطاع قبل الحفظ) لا تُعد مثبتة.
  Future<void> load() async {
    if (_activeDownloads.isNotEmpty || _verifying.isNotEmpty) {
      // إعادة تحميل أثناء تنزيل تعيد بناء الحالات تحت قدميه.
      throw const PackException(PackErrorCode.alreadyDownloading);
    }
    final manifest = await _readManifest();
    var cleaned = false;
    for (final pack in catalog) {
      final entry = manifest[pack.id];
      var partialVersion = entry?.partialVersion;
      if (partialVersion != null && partialVersion != pack.version) {
        // أجزاء من إصدار كتالوج أقدم: استئنافها بالإصدار الجديد
        // يلصق بايتات إصدارين ويفسد البصمة حتمًا، فتُرمى الآن.
        for (final file in pack.files) {
          await store.discardPartial(pack.id, file.name);
        }
        partialVersion = null;
        cleaned = true;
      }
      if (partialVersion == null) {
        _partialVersions.remove(pack.id);
      } else {
        _partialVersions[pack.id] = partialVersion;
      }
      var partial = 0;
      for (final file in pack.files) {
        final length = await store.partialLength(pack.id, file.name);
        if (length > file.sizeBytes) {
          // جزء أطول من الملف نفسه تالف حتمًا: لا يُحسب ولا يُستأنف.
          await store.discardPartial(pack.id, file.name);
          cleaned = true;
        } else {
          partial += length;
        }
      }
      final installedVersion = entry?.installedVersion;
      if (entry == null || installedVersion == null) {
        _installedBytes.remove(pack.id);
        _states[pack.id] = PackState(
          status: partial > 0 ? PackStatus.paused : PackStatus.notDownloaded,
          downloadedBytes: partial,
          pinned: entry?.pinned ?? false,
          lastUsedAt: entry?.lastUsedAt,
        );
        continue;
      }
      _installedBytes[pack.id] = entry.bytes;
      final outdated = comparePackVersions(installedVersion, pack.version) < 0;
      _states[pack.id] = PackState(
        status: outdated ? PackStatus.updateAvailable : PackStatus.installed,
        downloadedBytes: partial,
        installedVersion: installedVersion,
        pinned: entry.pinned,
        lastUsedAt: entry.lastUsedAt,
      );
    }
    if (!_disposed) notifyListeners();
    if (cleaned) {
      // تثبيت التنظيف حتى لا يتكرر كل إقلاع؛ فشله لا يمنع العرض
      // لأن التنظيف نفسه يعاد بأمان في التحميل التالي.
      try {
        await _persistManifest();
      } catch (_) {}
    }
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

  Future<void>? _manifestPersistChain;

  /// حفظ المانيفست متسلسل: كتابتان متزامنتان (تثبيت/حذف/تثبيت
  /// قيد استخدام) لا تتصادمان، ولقطة كل كتابة تُبنى عند تنفيذها
  /// فلا تكتب حالة أقدم فوق أحدث. خطأ كتابة يصل مستدعيها ولا
  /// يسمّم السلسلة لمن بعدها.
  Future<void> _persistManifest() {
    final run = (_manifestPersistChain ?? Future<void>.value()).then((_) async {
      final manifest = <String, dynamic>{};
      for (final pack in catalog) {
        final state = _states[pack.id]!;
        final partialVersion = _partialVersions[pack.id];
        if (state.installedVersion == null && partialVersion == null) {
          continue;
        }
        manifest[pack.id] = _ManifestEntry(
          installedVersion: state.installedVersion,
          bytes: state.installedVersion == null
              ? 0
              : (_installedBytes[pack.id] ?? pack.totalBytes),
          pinned: state.pinned,
          lastUsedAt: state.lastUsedAt,
          partialVersion: partialVersion,
        ).toJson();
      }
      await store.writeManifest(jsonEncode(manifest));
    });
    _manifestPersistChain = run.catchError((_) {});
    return run;
  }

  Uri _urlFor(ContentPack pack, PackFile file) {
    final base = baseUri;
    if (!_isUsableBaseUri(base)) {
      throw const PackException(
        PackErrorCode.downloadsDisabled,
        'pack source must be https',
      );
    }
    // تطبيع الشرطة الأخيرة: بدونها يستبدل resolve آخر مقطع من
    // المسار (…/packs تصبح …/<packId>/…) فيضيع جذر النشر كله.
    final root = base!.path.endsWith('/')
        ? base
        : base.replace(path: '${base.path}/');
    return root.resolve(pack.remotePath(file));
  }

  /// ينزّل حزمة (أو يحدّثها) مع استئناف من الجزء المحفوظ.
  ///
  /// يرمي [PackException] بـneedsWifiConfirmation قبل أي بايت إن
  /// كانت الشبكة غير Wi-Fi مؤكدة والحجم المتبقي كبيرًا ولم يمرَّر
  /// [confirmedMobileData]؛ الواجهة تسأل المستخدم ثم تعيد المحاولة.
  /// الإلغاء عبر [cancel] يبقي الجزء للاستئناف ولا يرمي، ويعمل
  /// أثناء انتظار الشبكة وأثناء التحقق من البصمات أيضًا.
  /// التنزيلات متسلسلة: تنزيل ثانٍ أثناء آخر يُرفض صراحة حتى يبقى
  /// فحص سقف المساحة صادقًا ولا تتنافس كتابتان على المانيفست.
  Future<void> download(
    String packId, {
    bool confirmedMobileData = false,
  }) async {
    final pack = packById(packId);
    final before = _states[packId]!;
    if (_activeDownloads.isNotEmpty ||
        before.status == PackStatus.downloading ||
        before.status == PackStatus.verifying) {
      throw const PackException(PackErrorCode.alreadyDownloading);
    }
    if (before.status == PackStatus.installed) return; // مثبتة حديثًا.
    if (!downloadsEnabled) {
      throw const PackException(PackErrorCode.downloadsDisabled);
    }
    _validateCatalogEntry(pack);

    // الحجز متزامن قبل أول await: ضغطة ثانية في نفس الإطار ترى
    // الحجز فتُرفض، بدل تنزيلين يلصقان بايتاتهما في نفس الجزء.
    _activeDownloads.add(packId);
    _cancelRequested.remove(packId);
    var started = false;
    try {
      // المتبقي فعليًا بعد خصم ما هو محفوظ صالح للاستئناف؛ جزء
      // أطول من ملفه سيُرمى فلا يُخصم من المتبقي ولا من تنبيه
      // بيانات الهاتف.
      var saved = 0;
      for (final file in pack.files) {
        final length = await store.partialLength(pack.id, file.name);
        if (length <= file.sizeBytes) saved += length;
      }
      final remaining = pack.totalBytes - saved;

      NetworkKind network;
      try {
        network = await _networkProbe();
      } catch (_) {
        // مسبار فاشل يعني «غير معروف» بحذر، لا تنزيلًا صامتًا على
        // بيانات الهاتف ولا رفضًا كاذبًا.
        network = NetworkKind.unknown;
      }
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

      // سقف المساحة على ذروة الاستخدام: المثبت القديم يبقى حتى
      // يثبت الجديد، فالذروة = بقية الحزم + القديم + الجديد كاملًا
      // (لا تعتمد على حالة downloadedBytes قد لا تكون محمّلة).
      final othersBytes = usageBytes - storedBytesFor(packId);
      final oldInstalledBytes = before.installedVersion != null
          ? (_installedBytes[packId] ?? 0)
          : 0;
      if (othersBytes + oldInstalledBytes + pack.totalBytes >
          policy.maxTotalBytes) {
        throw const PackException(PackErrorCode.storageCapExceeded);
      }

      if (_cancelRequested.contains(packId)) return; // أُلغي قبل البدء.

      // تسجيل إصدار الأجزاء في المانيفست قبل أول بايت: انقطاع
      // التطبيق أثناء التنزيل لا يترك أجزاء مجهولة الإصدار.
      _partialVersions[packId] = pack.version;
      await _persistManifest();

      started = true;
      // الحالة الحالية لا لقطة ما قبل الانتظار: تثبيت قيد
      // الاستخدام أو تسجيل استخدام حدث أثناء فحص الشبكة/حفظ
      // المانيفست لا يُدهس هنا فيضيع من الذاكرة والمانيفست معًا
      // وتصبح حزمة قيد الاستخدام قابلة للحذف/الإخلاء.
      _setState(
        packId,
        _states[packId]!.copyWith(
          status: PackStatus.downloading,
          downloadedBytes: saved,
          clearError: true,
        ),
      );

      for (final file in pack.files) {
        final done = await _downloadFile(pack, file);
        if (!done) {
          _setState(packId, _restingState(pack));
          return;
        }
      }

      if (_cancelRequested.contains(packId)) {
        _setState(packId, _restingState(pack));
        return;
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
        if (_cancelRequested.contains(packId)) {
          // إلغاء أثناء التحقق: الأجزاء مكتملة ومحفوظة، والاستئناف
          // التالي يتحقق ويثبّت بلا شبكة.
          _setState(packId, _restingState(pack));
          return;
        }
      }
      for (final file in pack.files) {
        await store.commitPartial(pack.id, file.name);
      }
      _installedBytes[packId] = pack.totalBytes;
      _partialVersions.remove(packId);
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
      // رفض قبل البدء (Wi-Fi/سقف/غير متصل) لا يغيّر الحالة؛ فشل
      // بعد البدء يعيد الحالة لمستقرّها مع سبب مهيكل.
      if (started) await _failDownload(pack, e.code);
      rethrow;
    } catch (e) {
      // خطأ تخزين/نظام غير متوقع: يُهيكل ولا يترك الحالة معلّقة في
      // «جارٍ التنزيل» للأبد (أخطاء التيار تُهيكل في _downloadFile).
      final wrapped = PackException(PackErrorCode.storageError, '$e');
      if (started) await _failDownload(pack, wrapped.code);
      throw wrapped;
    } finally {
      _activeDownloads.remove(packId);
      _cancelRequested.remove(packId);
    }
  }

  /// كتالوج صالح للتنزيل: ملفات غير فارغة بأسماء آمنة فريدة
  /// وأحجام موجبة وبصمات مقاسة. أي خلل رفض صريح قبل أي شبكة.
  void _validateCatalogEntry(ContentPack pack) {
    bool safe(String v) => _safeSegment.hasMatch(v) && !v.contains('..');
    if (!safe(pack.id) || !safe(pack.version) || pack.files.isEmpty) {
      throw PackException(PackErrorCode.downloadsDisabled, pack.id);
    }
    final names = <String>{};
    for (final file in pack.files) {
      if (!safe(file.name) || !names.add(file.name) || file.sizeBytes <= 0) {
        throw PackException(PackErrorCode.downloadsDisabled, file.name);
      }
      if (!_isValidSha256(file.sha256)) {
        // بصمة غير مقاسة: رفض صريح بدل تنزيل بلا تحقق.
        throw PackException(PackErrorCode.missingChecksum, file.name);
      }
    }
  }

  /// حالة الحزمة عند التوقف دون تثبيت جديد: تحديث متاح إن وُجد
  /// مثبت أقدم، أو مثبتة، أو متوقفة قابلة للاستئناف.
  PackState _restingState(ContentPack pack) {
    final state = _states[pack.id]!;
    return state.copyWith(
      status: state.installedVersion != null
          ? (comparePackVersions(state.installedVersion!, pack.version) < 0
                ? PackStatus.updateAvailable
                : PackStatus.installed)
          : PackStatus.paused,
    );
  }

  Future<void> _failDownload(ContentPack pack, PackErrorCode code) async {
    final state = _states[pack.id]!;
    var partial = 0;
    try {
      for (final file in pack.files) {
        final length = await store.partialLength(pack.id, file.name);
        if (length <= file.sizeBytes) partial += length;
      }
    } catch (_) {
      partial = state.downloadedBytes;
    }
    final resting = _restingState(pack);
    _setState(
      pack.id,
      resting.copyWith(
        status: state.installedVersion != null
            ? resting.status
            : PackStatus.failed,
        downloadedBytes: partial,
        errorCode: code,
      ),
    );
  }

  /// ينزّل ملفًا واحدًا مستأنفًا. يعيد false عند الإلغاء.
  ///
  /// التيار يُستهلك باشتراك صريح مع إيقاف مؤقت أثناء الكتابة
  /// (backpressure) واستطلاع قصير للإلغاء والخمول: إلغاء أثناء
  /// صمت الخادم يعمل فورًا لا عند القطعة التالية، وخمول أطول من
  /// [downloadIdleTimeout] خطأ شبكة والجزء محفوظ للاستئناف.
  Future<bool> _downloadFile(ContentPack pack, PackFile file) async {
    var length = await store.partialLength(pack.id, file.name);
    if (length > file.sizeBytes) {
      // جزء أطول من الملف نفسه تالف حتمًا: ابدأ من الصفر.
      await store.discardPartial(pack.id, file.name);
      length = 0;
    }
    if (length == file.sizeBytes) return true; // مكتمل من محاولة سابقة.

    final FetchResponse response;
    try {
      response = await fetcher!.fetch(_urlFor(pack, file), rangeStart: length);
    } on PackException {
      rethrow;
    } catch (e) {
      throw PackException(PackErrorCode.networkError, '${file.name}: $e');
    }
    if (!response.resumed && length > 0) {
      // الخادم تجاهل Range وأرسل من الصفر: رمي القديم حتى لا
      // يلتصق ببداية جديدة ويفسد البصمة.
      await store.discardPartial(pack.id, file.name);
      _adjustDownloaded(pack.id, -length);
      length = 0;
    }

    final queue = <List<int>>[];
    Object? streamError;
    var streamDone = false;
    Completer<void>? waiter;
    void wake() {
      final w = waiter;
      waiter = null;
      w?.complete();
    }

    StreamSubscription<List<int>>? subscription;
    subscription = response.body.listen(
      (chunk) {
        queue.add(chunk);
        subscription?.pause();
        wake();
      },
      onError: (Object e) {
        streamError = e;
        streamDone = true;
        wake();
      },
      onDone: () {
        streamDone = true;
        wake();
      },
      cancelOnError: true,
    );

    final idleWatch = Stopwatch()..start();
    try {
      while (true) {
        if (_cancelRequested.contains(pack.id)) return false;
        if (queue.isEmpty) {
          if (streamError != null) {
            throw PackException(
              PackErrorCode.networkError,
              '${file.name}: $streamError',
            );
          }
          if (streamDone) break;
          if (idleWatch.elapsed > downloadIdleTimeout) {
            throw PackException(
              PackErrorCode.networkError,
              '${file.name}: idle timeout',
            );
          }
          waiter = Completer<void>();
          await waiter!.future.timeout(
            const Duration(milliseconds: 100),
            onTimeout: () {},
          );
          continue;
        }
        final chunk = queue.removeAt(0);
        idleWatch
          ..reset()
          ..start();
        if (length + chunk.length > file.sizeBytes) {
          // خادم يرسل أكثر من المعلن: لا نكتب الزائد ولا نثق به.
          await store.discardPartial(pack.id, file.name);
          _adjustDownloaded(pack.id, -length);
          throw PackException(PackErrorCode.sizeMismatch, file.name);
        }
        try {
          await store.appendPartial(pack.id, file.name, chunk);
        } catch (e) {
          throw PackException(PackErrorCode.storageError, '${file.name}: $e');
        }
        length += chunk.length;
        _adjustDownloaded(pack.id, chunk.length);
        if (!streamDone) subscription.resume();
      }
    } finally {
      await subscription.cancel().catchError((_) {});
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

  /// يطلب إيقاف أي تنزيل جارٍ (عند التخلص من مدير غير مشترك).
  void cancelAll() => _cancelRequested.addAll(_activeDownloads);

  /// يحذف حزمة مثبتة وأجزاءها. المثبّتة قيد الاستخدام تُرفض إلا
  /// بـ[force] صريح من الواجهة بعد تحذير المستخدم.
  Future<void> delete(String packId, {bool force = false}) async {
    final pack = packById(packId);
    final state = _states[packId]!;
    if (_activeDownloads.contains(packId) ||
        _verifying.contains(packId) ||
        state.status == PackStatus.downloading ||
        state.status == PackStatus.verifying) {
      throw const PackException(PackErrorCode.alreadyDownloading);
    }
    if (state.pinned && !force) {
      throw const PackException(PackErrorCode.pinned);
    }
    await store.deletePack(pack.id);
    _installedBytes.remove(packId);
    _partialVersions.remove(packId);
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
  Future<bool> verifyInstalled(String packId) {
    final pack = packById(packId);
    final state = _states[packId]!;
    if (_activeDownloads.contains(packId)) {
      throw const PackException(PackErrorCode.alreadyDownloading);
    }
    final inFlight = _verifyFutures[packId];
    if (inFlight != null) return inFlight;
    if (!state.isInstalled) return Future.value(false);
    if (comparePackVersions(state.installedVersion!, pack.version) != 0) {
      // إصدار أقدم من الكتالوج: بصماته ليست بصمات الكتالوج الحالي،
      // فلا حكم هنا؛ التحديث هو الطريق.
      return Future.value(true);
    }
    _verifying.add(packId);
    final future = _verifyInstalledFiles(pack, state);
    _verifyFutures[packId] = future;
    future.then(
      (_) => _forgetVerify(packId, future),
      onError: (_) => _forgetVerify(packId, future),
    );
    return future;
  }

  void _forgetVerify(String packId, Future<bool> future) {
    if (identical(_verifyFutures[packId], future)) {
      _verifyFutures.remove(packId);
      _verifying.remove(packId);
    }
  }

  Future<bool> _verifyInstalledFiles(ContentPack pack, PackState state) async {
    for (final file in pack.files) {
      final bytes = await store.readInstalled(pack.id, file.name);
      if (bytes == null ||
          bytes.length != file.sizeBytes ||
          await _sha256(bytes) != file.sha256) {
        await store.deletePack(pack.id);
        _installedBytes.remove(pack.id);
        _partialVersions.remove(pack.id);
        _setState(
          pack.id,
          PackState(
            status: PackStatus.failed,
            errorCode: PackErrorCode.checksumMismatch,
            pinned: state.pinned,
            lastUsedAt: state.lastUsedAt,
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
              !_activeDownloads.contains(pack.id) &&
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
      if (state == null ||
          state.pinned ||
          _activeDownloads.contains(packId) ||
          !state.isInstalled) {
        continue;
      }
      final bytes = storedBytesFor(packId);
      try {
        await delete(packId);
        freed += bytes;
      } catch (_) {
        // حزمة تعذّر حذفها لا توقف إخلاء البقية ولا تُحسب محرّرة.
        continue;
      }
    }
    return freed;
  }
}

class _ManifestEntry {
  const _ManifestEntry({
    required this.installedVersion,
    required this.bytes,
    required this.pinned,
    required this.lastUsedAt,
    required this.partialVersion,
  });

  /// إصدار المثبت، أو null لقيد أجزاء فقط لم يثبت بعد.
  final String? installedVersion;
  final int bytes;
  final bool pinned;
  final DateTime? lastUsedAt;

  /// إصدار الكتالوج الذي تنتمي إليه أجزاء `.part` المحفوظة.
  final String? partialVersion;

  Map<String, dynamic> toJson() => {
    // مفتاح version القديم يبقى لإصدار المثبت (توافق قراءة أقدم)،
    // وفارغ لقيد الأجزاء فقط فيتجاهله قارئ قديم بدل عدّه مثبتًا.
    'version': installedVersion ?? '',
    'bytes': bytes,
    'pinned': pinned,
    if (lastUsedAt != null) 'lastUsedAt': lastUsedAt!.toIso8601String(),
    if (partialVersion != null) 'partialVersion': partialVersion,
  };

  static String? _versionOrNull(Object? value) =>
      value is String && value.isNotEmpty && value.length <= 64 ? value : null;

  static _ManifestEntry? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final installedVersion = _versionOrNull(json['version']);
    final partialVersion = _versionOrNull(json['partialVersion']);
    if (installedVersion == null && partialVersion == null) return null;
    final bytes = json['bytes'];
    if (bytes is! int || bytes < 0 || bytes > 512 * 1024 * 1024) {
      return null;
    }
    final lastUsedRaw = json['lastUsedAt'];
    return _ManifestEntry(
      installedVersion: installedVersion,
      bytes: installedVersion == null ? 0 : bytes,
      pinned: json['pinned'] == true,
      lastUsedAt: lastUsedRaw is String ? DateTime.tryParse(lastUsedRaw) : null,
      partialVersion: partialVersion,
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
