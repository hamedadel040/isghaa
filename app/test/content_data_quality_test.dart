import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/kids.dart' show sha256Hex;
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/tajweed.dart';

/// حارس جودة بيانات الحديث والتفسير والتجويد (طبقة 2026-12-19):
/// اكتمال إسناد المصادر والتراخيص داخل ملفات البيانات نفسها،
/// مطابقة هاش كل ملف لما في SOURCE.md بمجلده، لا فراغات ولا
/// تكرار معرفات ولا عناصر نائبة، والمحللات ترفض أي نقص بدل
/// عرض محتوى ديني بلا مصدر أو بدرجة فارغة. لا محتوى ديني هنا:
/// الحالات التالفة اصطناعية بنيويًا فقط.
void main() {
  const assets = <String, String>{
    'assets/hadith/hadith.json': 'assets/hadith/SOURCE.md',
    'assets/tafsir/tafsir_muyassar.json': 'assets/tafsir/SOURCE.md',
    'assets/tajweed/tajweed.json': 'assets/tajweed/SOURCE.md',
  };

  test('documented SHA-256 in each SOURCE.md matches the bundled file', () {
    for (final MapEntry(key: asset, value: sourceDoc) in assets.entries) {
      final digest = sha256Hex(File(asset).readAsBytesSync());
      final doc = File(sourceDoc).readAsStringSync();
      expect(
        doc,
        contains(digest),
        reason:
            '$asset changed without updating $sourceDoc '
            '(digest $digest) — re-verify provenance first',
      );
    }
  });

  test('no placeholders, replacement or control chars in the three files', () {
    final bad = RegExp(r'\{\{|\[\[|�|TODO|FIXME|[\x00-\x08\x0B\x0C\x0E-\x1F]');
    for (final asset in assets.keys) {
      final raw = File(asset).readAsStringSync();
      expect(bad.hasMatch(raw), isFalse, reason: asset);
      // كل رابط داخل البيانات https سليم الصيغة (فحص حي دوري
      // يدوي موثق في SOURCE.md؛ الاختبار لا يتصل بالشبكة).
      for (final match in RegExp(r'https?://[^\s"\\]+').allMatches(raw)) {
        final url = match.group(0)!;
        expect(url, startsWith('https://'), reason: '$asset: $url');
        expect(Uri.tryParse(url)?.host, isNotEmpty, reason: url);
      }
    }
  });

  test('hadith source block is complete and grades stay source-only', () {
    final data = HadithData.parse(File(hadithAssetPath).readAsStringSync());
    expect(data.sourceName, contains('fawazahmed0/hadith-api'));
    expect(data.sourceUrl, 'https://github.com/fawazahmed0/hadith-api');
    expect(data.sourceLicense, contains('Unlicense'));
    expect(data.attribution, contains(data.sourceUrl));
    expect(data.attribution, contains('Unlicense'));
    // حالة المصدر الموثقة: لا درجات منفصلة منشورة. إن أضافها
    // المصدر يومًا يفشل هنا حتى يُحدَّث SOURCE.md والعرض معًا،
    // ولا تُخترع درجة أبدًا لسد الفراغ.
    for (final hadith in data.all) {
      expect(hadith.grades, isEmpty, reason: hadith.id);
      expect(hadith.referenceBook, isNotNull, reason: hadith.id);
      expect(hadith.referenceHadith, hadith.number, reason: hadith.id);
    }
    final texts = data.all.map((h) => h.text.trim()).toSet();
    expect(texts.length, data.totalCount, reason: 'no duplicated hadith text');
  });

  test('tafsir attribution carries title, source, version and key url', () {
    final data = TafsirData.parse(File(tafsirAssetPath).readAsStringSync());
    final source = data.source;
    expect(source.publisher, contains('مجمع الملك فهد'));
    expect(source.attribution, contains(source.title));
    expect(source.attribution, contains(source.source));
    expect(source.attribution, contains(source.version));
    expect(source.url, contains(source.key));
  });

  test('tajweed attribution names both poems and structure is complete', () {
    final data = TajweedData.parse(File(tajweedAssetPath).readAsStringSync());
    expect(data.version, 1);
    expect(data.attribution, contains('تحفة الأطفال'));
    expect(data.attribution, contains('الجزرية'));
    expect(data.attribution, contains('ملك عام'));
    final exerciseIds = <String>{};
    for (final lesson in data.lessons) {
      expect(lesson.sections, isNotEmpty, reason: lesson.id);
      expect(lesson.exercises, isNotEmpty, reason: lesson.id);
      for (final exercise in lesson.exercises) {
        expect(exerciseIds.add(exercise.id), isTrue, reason: exercise.id);
        expect(
          exercise.choices.toSet().length,
          exercise.choices.length,
          reason: '${exercise.id}: duplicated choice makes answer ambiguous',
        );
      }
    }
  });

  group('parsers reject incomplete attribution/structure', () {
    Map<String, dynamic> hadithJson() =>
        jsonDecode(File(hadithAssetPath).readAsStringSync())
            as Map<String, dynamic>;

    test('hadith: missing license, dup id, empty grade, blank text', () {
      final noLicense = hadithJson();
      (noLicense['source'] as Map).remove('license');
      expect(
        () => HadithData.parse(jsonEncode(noLicense)),
        throwsFormatException,
      );

      final dup = hadithJson();
      final items = ((dup['categories'] as List).first as Map)['items'] as List;
      (items[1] as Map)['id'] = (items[0] as Map)['id'];
      expect(() => HadithData.parse(jsonEncode(dup)), throwsFormatException);

      final emptyGrade = hadithJson();
      final first =
          (((emptyGrade['categories'] as List).first as Map)['items'] as List)
                  .first
              as Map;
      first['grades'] = [
        {'name': '', 'grade': 'x'},
      ];
      expect(
        () => HadithData.parse(jsonEncode(emptyGrade)),
        throwsFormatException,
      );

      final blank = hadithJson();
      ((((blank['categories'] as List).first as Map)['items'] as List).first
              as Map)['text'] =
          '  ';
      expect(() => HadithData.parse(jsonEncode(blank)), throwsFormatException);
    });

    test('tafsir: attribution without version, url without key', () {
      Map<String, dynamic> tafsirJson() =>
          jsonDecode(File(tafsirAssetPath).readAsStringSync())
              as Map<String, dynamic>;

      final noVersion = tafsirJson();
      final source = noVersion['source'] as Map;
      source['attribution'] = (source['attribution'] as String).replaceAll(
        '1.0.1',
        '',
      );
      expect(
        () => TafsirData.parse(jsonEncode(noVersion)),
        throwsFormatException,
      );

      final badUrl = tafsirJson();
      (badUrl['source'] as Map)['url'] = 'https://quranenc.com/';
      expect(() => TafsirData.parse(jsonEncode(badUrl)), throwsFormatException);
    });

    test('tajweed: missing attribution, dup lesson, dup choice, no quiz', () {
      Map<String, dynamic> tajweedJson() =>
          jsonDecode(File(tajweedAssetPath).readAsStringSync())
              as Map<String, dynamic>;

      final noAttribution = tajweedJson()..remove('attribution');
      expect(
        () => TajweedData.parse(jsonEncode(noAttribution)),
        throwsFormatException,
      );

      final dupLesson = tajweedJson();
      final lessons = dupLesson['lessons'] as List;
      (lessons[1] as Map)['id'] = (lessons[0] as Map)['id'];
      expect(
        () => TajweedData.parse(jsonEncode(dupLesson)),
        throwsFormatException,
      );

      final dupChoice = tajweedJson();
      final exercise =
          (((dupChoice['lessons'] as List).first as Map)['exercises'] as List)
                  .first
              as Map;
      (exercise['choices'] as List)[1] = (exercise['choices'] as List)[0];
      expect(
        () => TajweedData.parse(jsonEncode(dupChoice)),
        throwsFormatException,
      );

      final noQuiz = tajweedJson();
      ((noQuiz['lessons'] as List).first as Map)['exercises'] = <Object?>[];
      expect(
        () => TajweedData.parse(jsonEncode(noQuiz)),
        throwsFormatException,
      );

      final badRef = tajweedJson();
      final example =
          ((((badRef['lessons'] as List).first as Map)['sections'] as List)
                      .firstWhere(
                        (s) => ((s as Map)['examples'] as List).isNotEmpty,
                      )
                  as Map)['examples']
              as List;
      (example.first as Map)['surah'] = 115;
      expect(
        () => TajweedData.parse(jsonEncode(badRef)),
        throwsFormatException,
      );
    });
  });
}
