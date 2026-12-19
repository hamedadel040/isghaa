import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/content_packs.dart';

/// فحص جودة محتوى آلي: كل أصل في `assets/` له مصدر وترخيص موثقان
/// في `SOURCE.md` بمجلده (يذكر اسم الملف نفسه)، وكل أصل إما مدمج
/// في `pubspec.yaml` أو ملف حزمة محتوى في الكتالوج (مصدر بناء
/// الحزمة، غير مضمّن)، وصفحة «حول» (`lib/about_page.dart`) تذكر
/// إسناد كل مصدر. إضافة أصل جديد بلا توثيق وإسناد تُفشل هذا
/// الاختبار حتى يُستكملا — لا محتوى بلا مصدر.
void main() {
  /// مجلد الأصول ← (علامات يجب أن ترد في SOURCE.md، علامات يجب أن
  /// ترد في صفحة حول). العلامات من ملفات SOURCE القائمة نفسها.
  const registry = <String, ({List<String> source, List<String> about})>{
    'quran': (
      source: ['Tanzil', 'CC BY 3.0'],
      about: ['Tanzil', 'CC BY 3.0', 'https://tanzil.net'],
    ),
    'adhkar': (
      source: ['OpenDua', 'حصن المسلم', 'CC BY 4.0'],
      about: ['OpenDua', 'حصن المسلم', 'CC BY 4.0'],
    ),
    'hadith': (
      source: ['fawazahmed0/hadith-api', 'The Unlicense', 'SHA-256'],
      about: [
        'hadith-api',
        'The Unlicense',
        'https://github.com/fawazahmed0/hadith-api',
        'ara-nawawi',
        'ara-qudsi',
      ],
    ),
    'tafsir': (
      source: ['التفسير الميسر', 'QuranEnc', '1.0.1', 'SHA-256'],
      about: [
        'التفسير الميسر',
        'QuranEnc.com',
        '1.0.1',
        'https://quranenc.com/ar/browse/arabic_moyassar',
        'arabic_moyassar',
      ],
    ),
    'tajweed': (
      source: ['المقدمة الجزرية', 'تحفة الأطفال', 'AGPL', 'SHA-256'],
      about: ['المقدمة الجزرية', 'تحفة الأطفال', 'AGPL', 'Tanzil', 'CC BY 3.0'],
    ),
    'knowledge': (
      source: [
        'ابن حبان',
        'ابن كثير',
        'ويكي مصدر',
        'CC BY-SA 4.0',
        'esmaulhusna_muslimbg',
        'MIT',
        'OpenDua',
        'CC BY 4.0',
      ],
      about: [
        'ابن حبان',
        'ابن كثير',
        'ويكي مصدر',
        'CC BY-SA 4.0',
        'esmaulhusna_muslimbg',
        'MIT',
        'OpenDua',
      ],
    ),
    'fonts': (
      source: [
        'Amiri Quran',
        'SIL Open Font License 1.1',
        'OFL.txt',
        'Noto Nastaliq Urdu',
        'OFL-NotoNastaliqUrdu.txt',
        'Noto Sans Bengali',
        'OFL-NotoSansBengali.txt',
      ],
      about: [
        'Amiri Quran',
        'OFL-1.1',
        'Noto Nastaliq Urdu',
        '3.009',
        'Noto Sans Bengali',
        '3.011',
      ],
    ),
    'riwayat': (
      source: ['مجمع الملك فهد', 'KFGQPC', 'EULA'],
      about: ['مجمع الملك فهد', 'ورش', 'قالون', 'الدوري'],
    ),
    'translation': (
      source: [
        'QuranEnc',
        '1.0.22',
        '1.0.1',
        '1.0.4',
        '1.1.3',
        '1.1.4',
        'french_rashid',
        '1.0.3',
        'spanish_garcia',
        '1.0.2',
        'chinese_suliman',
        '1.0.8',
        'japanese_saeedsato',
        '1.0.13',
        'russian_rwwad',
        'portuguese_nasr',
        '1.4.1',
      ],
      about: [
        'Rowwad',
        'QuranEnc.com',
        '1.0.22',
        '1.0.1',
        '1.0.4',
        '1.1.3',
        'Bengali Translation - Rowwad Translation Center',
        '1.1.4',
        'French Translation - Rachid Maach',
        '1.0.3',
        'Spanish Translation - Isa Garcia',
        '1.0.2',
        'Chinese Translation - Muhammad Suleiman',
        '1.0.8',
        'Japanese Translation - Saeed Sato',
        '1.0.13',
        'Russian Translation - Rowwad Translation Center',
        'Portuguese Translation - Helmi Nasr',
        '1.4.1',
      ],
    ),
  };

  /// ملفات جذر `assets/` الوحيدة المسموحة بلا SOURCE: شعار مؤقت
  /// مولّد وبيانات توليده، غير مدمجة في الحزمة ولا تُستخدم في
  /// الواجهة، وصفحة حول تنبّه أنه مؤقت. أي ملف جذر جديد يفشل هنا
  /// حتى يُوثَّق مصدره أو يُنقل لمجلد موثق.
  const rootExceptions = {
    'logo-temp.webp',
    'media-generation-isghaa-logo-0-3b42b8ae-4fb0-4adb-8585-5e67cc40efe3.webp',
    'media-generation-isghaa-logo-1797615851.json',
    'media-generation-isghaa-logo-v2-1797615875.json',
  };

  final about = File('lib/about_page.dart').readAsStringSync();
  final pubspec = File('pubspec.yaml').readAsStringSync();
  final bundled = RegExp(r'(?:-\s+|asset:\s+)(assets/[^\s#]+)')
      .allMatches(pubspec)
      .map((m) => m.group(1)!)
      .toSet();

  /// أسماء ملفات حزم المحتوى: أصل موثّق غير مضمّن مقبول فقط
  /// إن كان ملف حزمة منشورة ببصمة (ترجمات/روايات عند الطلب)،
  /// لا ملفًا منسيًا خارج التطبيق والحزم معًا.
  final packFileNames = {
    for (final pack in kContentPackCatalog)
      for (final file in pack.files) file.name,
  };

  test('every asset file is documented in its SOURCE.md', () {
    final problems = <String>[];
    final seenRoot = <String>{};
    for (final entity in Directory('assets').listSync(recursive: true)) {
      if (entity is! File) continue;
      final parts = entity.path.split('/');
      final name = parts.last;
      if (name == 'SOURCE.md') continue; // التوثيق نفسه
      if (parts.length == 2) {
        seenRoot.add(name);
        if (!rootExceptions.contains(name)) {
          problems.add('${entity.path}: root asset without SOURCE.md');
        }
        if (bundled.contains(entity.path)) {
          problems.add('${entity.path}: undocumented asset is bundled');
        }
        continue;
      }
      final dir = parts[1];
      final entry = registry[dir];
      if (entry == null) {
        problems.add('${entity.path}: assets/$dir not in registry');
        continue;
      }
      final sourceFile = File('assets/$dir/SOURCE.md');
      if (!sourceFile.existsSync()) {
        problems.add('assets/$dir/SOURCE.md missing');
        continue;
      }
      final source = sourceFile.readAsStringSync();
      if (!source.contains(name)) {
        problems.add('${entity.path}: not mentioned in assets/$dir/SOURCE.md');
      }
      if (!bundled.contains(entity.path) && !packFileNames.contains(name)) {
        problems.add(
          '${entity.path}: documented but neither bundled in pubspec '
          'nor a content-pack file',
        );
      }
    }
    // استثناء بلا ملف = سجل قديم يجب تنظيفه، لا يبقى صامتًا.
    for (final stale in rootExceptions.difference(seenRoot)) {
      problems.add('assets/$stale: stale root exception, file gone');
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
    expect(about, contains('الشعار الحالي مؤقت'));
  });

  test('every bundled asset exists and is covered by the registry', () {
    final problems = <String>[];
    for (final path in bundled) {
      if (!File(path).existsSync()) problems.add('$path: bundled, missing');
      final dir = path.split('/')[1];
      if (!registry.containsKey(dir)) {
        problems.add('$path: bundled from unregistered assets/$dir');
      }
    }
    expect(bundled, isNotEmpty);
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('SOURCE.md and About page carry each source attribution', () {
    final problems = <String>[];
    for (final MapEntry(key: dir, value: entry) in registry.entries) {
      final source = File('assets/$dir/SOURCE.md').readAsStringSync();
      for (final marker in entry.source) {
        if (!source.contains(marker)) {
          problems.add('assets/$dir/SOURCE.md: missing "$marker"');
        }
      }
      for (final marker in entry.about) {
        if (!about.contains(marker)) {
          problems.add(
            'lib/about_page.dart: missing attribution "$marker" '
            'for assets/$dir',
          );
        }
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
