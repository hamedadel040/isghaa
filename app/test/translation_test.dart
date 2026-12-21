import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show ByteData, FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/content_packs.dart';
import 'package:muaalem_app/content_packs_page.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/translation.dart';
import 'package:muaalem_app/translation_page.dart';

// تُقرأ البيانات هنا من الملفات مباشرة وتُحلَّل بنفس
// TranslationData.parse التي يستخدمها التحميل من الـasset.
TranslationData loadFromFile([
  TranslationEdition edition = TranslationEdition.english,
]) => TranslationData.parse(
  File(edition.assetPath).readAsStringSync(),
  edition: edition,
);

void main() {
  test('all editions complete: 114 surahs, 6236 entries, aligned', () {
    final quran = QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    for (final edition in TranslationEdition.values) {
      final translation = loadFromFile(edition);
      expect(translation.edition, edition);
      expect(translation.surahCount, 114, reason: edition.key);
      expect(translation.totalEntries, 6236, reason: edition.key);
      expect(translation.totalEntries, quran.totalAyahs);
      for (var surah = 1; surah <= 114; surah++) {
        expect(
          translation.ayahCount(surah),
          quran.surah(surah).ayahCount,
          reason: '${edition.key} surah $surah',
        );
      }
    }
  });

  test('source attribution carries publisher, source and version', () {
    final english = loadFromFile().source;
    expect(english.key, 'english_rwwad');
    expect(english.source, 'QuranEnc.com');
    expect(english.version, '1.0.22');
    expect(english.attribution, contains('Rowwad'));
    expect(english.attribution, contains('QuranEnc.com'));
    expect(english.attribution, contains('1.0.22'));

    final indonesian = loadFromFile(TranslationEdition.indonesian).source;
    expect(indonesian.key, 'indonesian_affairs');
    expect(indonesian.source, 'QuranEnc.com');
    expect(indonesian.version, '1.0.1');
    expect(indonesian.languageCode, 'id');
    expect(indonesian.direction, 'ltr');
    expect(indonesian.publisher, contains('Ministry of Religious Affairs'));
    expect(indonesian.attribution, contains('Ministry of Religious Affairs'));
    expect(indonesian.attribution, contains('QuranEnc.com'));
    expect(indonesian.attribution, contains('1.0.1'));

    final turkish = loadFromFile(TranslationEdition.turkish).source;
    expect(turkish.key, 'turkish_rwwad');
    expect(turkish.source, 'QuranEnc.com');
    expect(turkish.version, '1.0.4');
    expect(turkish.languageCode, 'tr');
    expect(turkish.direction, 'ltr');
    expect(turkish.publisher, contains('Rowwad Translation Center'));
    expect(turkish.attribution, contains('Rowwad'));
    expect(turkish.attribution, contains('QuranEnc.com'));
    expect(turkish.attribution, contains('1.0.4'));

    final urdu = loadFromFile(TranslationEdition.urdu).source;
    expect(urdu.key, 'urdu_junagarhi');
    expect(urdu.source, 'QuranEnc.com');
    expect(urdu.version, '1.1.3');
    expect(urdu.languageCode, 'ur');
    expect(urdu.direction, 'rtl');
    expect(TranslationEdition.urdu.isRtl, isTrue);
    expect(urdu.publisher, contains('Muhammad Ibrahim Junagarhi'));
    expect(urdu.publisher, contains('Rowwad Translation Center'));
    expect(urdu.attribution, contains('Junagarhi'));
    expect(urdu.attribution, contains('QuranEnc.com'));
    expect(urdu.attribution, contains('1.1.3'));

    final bengali = loadFromFile(TranslationEdition.bengali).source;
    expect(bengali.key, 'bengali_rwwad');
    expect(bengali.source, 'QuranEnc.com');
    expect(bengali.version, '1.1.4');
    expect(bengali.languageCode, 'bn');
    expect(bengali.direction, 'ltr');
    expect(TranslationEdition.bengali.isRtl, isFalse);
    expect(bengali.publisher, contains('Rowwad Translation Center'));
    expect(bengali.publisher, contains('IslamHouse.com'));
    expect(bengali.attribution, contains('Bengali Translation'));
    expect(bengali.attribution, contains('Rowwad'));
    expect(bengali.attribution, contains('QuranEnc.com'));
    expect(bengali.attribution, contains('1.1.4'));

    final french = loadFromFile(TranslationEdition.french).source;
    expect(french.key, 'french_rashid');
    expect(french.source, 'QuranEnc.com');
    expect(french.version, '1.0.3');
    expect(french.languageCode, 'fr');
    expect(french.direction, 'ltr');
    expect(TranslationEdition.french.isRtl, isFalse);
    expect(french.publisher, contains('Rashid Ma’ash'));
    expect(french.attribution, contains('French Translation'));
    expect(french.attribution, contains('Rachid Maach'));
    expect(french.attribution, contains('QuranEnc.com'));
    expect(french.attribution, contains('1.0.3'));

    final spanish = loadFromFile(TranslationEdition.spanish).source;
    expect(spanish.key, 'spanish_garcia');
    expect(spanish.source, 'QuranEnc.com');
    expect(spanish.version, '1.0.2');
    expect(spanish.languageCode, 'es');
    expect(spanish.direction, 'ltr');
    expect(TranslationEdition.spanish.isRtl, isFalse);
    expect(spanish.publisher, contains('Muhammad Isa Garcia'));
    expect(spanish.attribution, contains('Spanish Translation'));
    expect(spanish.attribution, contains('Isa Garcia'));
    expect(spanish.attribution, contains('QuranEnc.com'));
    expect(spanish.attribution, contains('1.0.2'));

    final chinese = loadFromFile(TranslationEdition.chinese).source;
    expect(chinese.key, 'chinese_suliman');
    expect(chinese.source, 'QuranEnc.com');
    expect(chinese.version, '1.0.8');
    expect(chinese.languageCode, 'zh');
    expect(chinese.direction, 'ltr');
    expect(TranslationEdition.chinese.isRtl, isFalse);
    expect(chinese.publisher, contains('Muhammad Makeen'));
    expect(chinese.publisher, contains('Muhammad Sulaiman'));
    expect(chinese.attribution, contains('Chinese Translation'));
    expect(chinese.attribution, contains('Muhammad Suleiman'));
    expect(chinese.attribution, contains('QuranEnc.com'));
    expect(chinese.attribution, contains('1.0.8'));

    final japanese = loadFromFile(TranslationEdition.japanese).source;
    expect(japanese.key, 'japanese_saeedsato');
    expect(japanese.source, 'QuranEnc.com');
    expect(japanese.version, '1.0.13');
    expect(japanese.languageCode, 'ja');
    expect(japanese.direction, 'ltr');
    expect(TranslationEdition.japanese.isRtl, isFalse);
    expect(japanese.publisher, contains('Saeed Sato'));
    expect(japanese.publisher, contains('Rowwad Translation Center'));
    expect(japanese.attribution, contains('Japanese Translation'));
    expect(japanese.attribution, contains('Saeed Sato'));
    expect(japanese.attribution, contains('QuranEnc.com'));
    expect(japanese.attribution, contains('1.0.13'));

    final russian = loadFromFile(TranslationEdition.russian).source;
    expect(russian.key, 'russian_rwwad');
    expect(russian.source, 'QuranEnc.com');
    expect(russian.version, '1.0.1');
    expect(russian.languageCode, 'ru');
    expect(russian.direction, 'ltr');
    expect(TranslationEdition.russian.isRtl, isFalse);
    expect(russian.publisher, contains('Rowwad Translation Center'));
    expect(russian.publisher, contains('IslamHouse.com'));
    expect(russian.attribution, contains('Russian Translation'));
    expect(russian.attribution, contains('Rowwad'));
    expect(russian.attribution, contains('QuranEnc.com'));
    expect(russian.attribution, contains('1.0.1'));

    final portuguese = loadFromFile(TranslationEdition.portuguese).source;
    expect(portuguese.key, 'portuguese_nasr');
    expect(portuguese.source, 'QuranEnc.com');
    expect(portuguese.version, '1.4.1');
    expect(portuguese.languageCode, 'pt');
    expect(portuguese.direction, 'ltr');
    expect(TranslationEdition.portuguese.isRtl, isFalse);
    expect(portuguese.publisher, contains('Dr. Helmi Nasr'));
    expect(portuguese.publisher, contains('Rowwad Translation Center'));
    expect(portuguese.attribution, contains('Portuguese Translation'));
    expect(portuguese.attribution, contains('Helmi Nasr'));
    expect(portuguese.attribution, contains('QuranEnc.com'));
    expect(portuguese.attribution, contains('1.4.1'));
  });

  test('corrupt source/attribution/structure is refused, not cast', () {
    // إسناد ناقص الإصدار أو ناشر فارغ أو اتجاه شاذ أو بنية
    // بأنواع خاطئة: كلها FormatException حتى يرجع تحميل الحزمة
    // للمضمّن، لا ترجمة معروضة بلا إسناد مكتمل ولا TypeError.
    Map<String, dynamic> fresh() =>
        jsonDecode(File(translationAssetPath).readAsStringSync())
            as Map<String, dynamic>;

    final noVersion = fresh();
    (noVersion['source'] as Map<String, dynamic>)['attribution'] =
        'English Translation - Rowwad Translation Center — '
        'Source: QuranEnc.com';
    expect(
      () => TranslationData.parse(jsonEncode(noVersion)),
      throwsFormatException,
    );

    final emptyPublisher = fresh();
    (emptyPublisher['source'] as Map<String, dynamic>)['publisher'] = '  ';
    expect(
      () => TranslationData.parse(jsonEncode(emptyPublisher)),
      throwsFormatException,
    );

    final badDirection = fresh();
    (badDirection['source'] as Map<String, dynamic>)['direction'] = 'sideways';
    expect(
      () => TranslationData.parse(jsonEncode(badDirection)),
      throwsFormatException,
    );

    final badVerses = fresh();
    ((badVerses['surahs'] as List).first as Map<String, dynamic>)['verses'] =
        'نص';
    expect(
      () => TranslationData.parse(jsonEncode(badVerses)),
      throwsFormatException,
    );

    expect(() => TranslationData.parse('[1,2]'), throwsFormatException);
    expect(
      () => TranslationData.parse('{"source": 42, "surahs": []}'),
      throwsFormatException,
    );
  });

  test('parsing one edition as another is refused', () {
    final englishRaw = File(translationAssetPath).readAsStringSync();
    expect(
      () => TranslationData.parse(
        englishRaw,
        edition: TranslationEdition.indonesian,
      ),
      throwsFormatException,
    );
  });

  test('sample ayahs resolve to distinct non-empty English', () {
    final translation = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 1),
      (2, 255),
      (2, 286),
      (36, 1),
      (67, 1),
      (112, 1),
      (112, 4),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = translation.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      // نص إنجليزي فعلًا: يحوي حروفًا لاتينية.
      expect(RegExp(r'[A-Za-z]').hasMatch(entry.text), isTrue);
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // حواشي المصدر منقولة لا محذوفة: الفاتحة 2 لها حواشٍ في المصدر.
    expect(translation.translationFor(1, 2)!.hasFootnotes, isTrue);
    expect(
      translation.translationFor(114, 6)!.text.length,
      lessThan(translation.translationFor(2, 255)!.text.length),
    );
  });

  test('indonesian samples resolve, differ from english, keep footnotes', () {
    final indonesian = loadFromFile(TranslationEdition.indonesian);
    final english = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 255),
      (36, 1),
      (112, 1),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = indonesian.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      expect(RegExp(r'[A-Za-z]').hasMatch(entry.text), isTrue);
      // ليست نسخة من الإنجليزية: نص مختلف للآية نفسها.
      expect(entry.text, isNot(english.translationFor(surah, ayah)!.text));
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // حواشي المصدر منقولة لا محذوفة: الفاتحة 4 لها حواشٍ في المصدر.
    expect(indonesian.translationFor(1, 4)!.hasFootnotes, isTrue);
    expect(indonesian.translationFor(0, 1), isNull);
    expect(indonesian.translationFor(1, 8), isNull);
  });

  test('turkish samples resolve, differ from english, keep footnotes', () {
    final turkish = loadFromFile(TranslationEdition.turkish);
    final english = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 255),
      (36, 1),
      (112, 1),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = turkish.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      expect(RegExp(r'[A-Za-z]').hasMatch(entry.text), isTrue);
      // ليست نسخة من الإنجليزية: نص مختلف للآية نفسها.
      expect(entry.text, isNot(english.translationFor(surah, ayah)!.text));
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // حواشي المصدر منقولة لا محذوفة: البقرة 1 لها حاشية في المصدر.
    expect(turkish.translationFor(2, 1)!.hasFootnotes, isTrue);
    expect(turkish.translationFor(0, 1), isNull);
    expect(turkish.translationFor(1, 8), isNull);
  });

  test('urdu samples resolve, are Urdu script, keep footnotes', () {
    final urdu = loadFromFile(TranslationEdition.urdu);
    final english = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 255),
      (36, 1),
      (112, 1),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = urdu.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      // نص أردي فعلًا: حروف عربية/أردية لا لاتينية.
      expect(RegExp(r'[\u0600-\u06FF]').hasMatch(entry.text), isTrue);
      expect(entry.text, isNot(english.translationFor(surah, ayah)!.text));
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // حروف أردية خاصة (ے) حاضرة في الفاتحة 1، والحواشي منقولة.
    expect(urdu.translationFor(1, 1)!.text, contains('ے'));
    expect(urdu.translationFor(1, 1)!.hasFootnotes, isTrue);
    expect(urdu.translationFor(114, 6)!.hasFootnotes, isTrue);
    expect(urdu.translationFor(0, 1), isNull);
    expect(urdu.translationFor(1, 8), isNull);
  });

  test('bengali samples resolve, are Bengali script, keep footnotes', () {
    final bengali = loadFromFile(TranslationEdition.bengali);
    final english = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 255),
      (36, 1),
      (112, 1),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = bengali.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      // نص بنغالي فعلًا: حروف كتلة البنغالية U+0980–U+09FF.
      expect(RegExp(r'[\u0980-\u09FF]').hasMatch(entry.text), isTrue);
      expect(entry.text, isNot(english.translationFor(surah, ayah)!.text));
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // حواشي المصدر منقولة لا محذوفة: الفاتحة 7 والبقرة 1 لهما
    // حواشٍ في المصدر، والفاتحة 1 بلا حاشية كما في المصدر.
    expect(bengali.translationFor(1, 7)!.hasFootnotes, isTrue);
    expect(bengali.translationFor(2, 1)!.hasFootnotes, isTrue);
    expect(bengali.translationFor(1, 1)!.hasFootnotes, isFalse);
    // بحث بمرجع سورة/آية خارج النطاق لا يرجع بديلًا.
    expect(bengali.translationFor(0, 1), isNull);
    expect(bengali.translationFor(1, 8), isNull);
    expect(bengali.surahTranslation(112).length, 4);
  });

  test('french samples resolve, are French, keep footnotes', () {
    final french = loadFromFile(TranslationEdition.french);
    final english = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 255),
      (36, 1),
      (67, 1),
      (112, 1),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = french.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      expect(entry.text, isNot(english.translationFor(surah, ayah)!.text));
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // نص فرنسي فعلًا: علامات فرنسية في العينات، لا إنجليزية
    // متنكرة ولا عربية.
    expect(french.translationFor(1, 1)!.text, contains('Miséricordieux'));
    expect(french.translationFor(112, 1)!.text, contains('divinité'));
    expect(
      RegExp(r'[éèêàçùôî]').hasMatch(french.translationFor(2, 255)!.text),
      isTrue,
    );
    // حواشي المصدر منقولة لا محذوفة: الفاتحة 1 والبقرة 1 لهما
    // حواشٍ في المصدر، والملك 1 والإخلاص 1 بلا حاشية كما فيه.
    expect(french.translationFor(1, 1)!.hasFootnotes, isTrue);
    expect(french.translationFor(2, 1)!.hasFootnotes, isTrue);
    expect(french.translationFor(67, 1)!.hasFootnotes, isFalse);
    expect(french.translationFor(112, 1)!.hasFootnotes, isFalse);
    // بحث بمرجع سورة/آية خارج النطاق لا يرجع بديلًا.
    expect(french.translationFor(0, 1), isNull);
    expect(french.translationFor(1, 8), isNull);
    expect(french.surahTranslation(112).length, 4);
  });

  test('spanish samples resolve, are Spanish, keep footnotes', () {
    final spanish = loadFromFile(TranslationEdition.spanish);
    final english = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 1),
      (2, 255),
      (36, 1),
      (67, 1),
      (112, 1),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = spanish.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      expect(entry.text, isNot(english.translationFor(surah, ayah)!.text));
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // نص إسباني فعلًا: علامات إسبانية في العينات، لا إنجليزية
    // متنكرة ولا عربية.
    expect(spanish.translationFor(1, 1)!.text, contains('Compasivo'));
    expect(spanish.translationFor(1, 1)!.text, contains('Misericordioso'));
    expect(spanish.translationFor(112, 1)!.text, contains('Al-lah'));
    expect(
      RegExp(r'[áéíóúñ¡]').hasMatch(spanish.translationFor(2, 255)!.text),
      isTrue,
    );
    // حواشي المصدر منقولة لا محذوفة: الفاتحة 1 والبقرة 1 لهما
    // حواشٍ في المصدر، والملك 1 والفاتحة 7 بلا حاشية كما فيه.
    expect(spanish.translationFor(1, 1)!.hasFootnotes, isTrue);
    expect(spanish.translationFor(2, 1)!.hasFootnotes, isTrue);
    expect(spanish.translationFor(67, 1)!.hasFootnotes, isFalse);
    expect(spanish.translationFor(1, 7)!.hasFootnotes, isFalse);
    // بحث بمرجع سورة/آية خارج النطاق لا يرجع بديلًا.
    expect(spanish.translationFor(0, 1), isNull);
    expect(spanish.translationFor(1, 8), isNull);
    expect(spanish.surahTranslation(112).length, 4);
  });

  test('chinese samples resolve, are Chinese, no source footnotes', () {
    final chinese = loadFromFile(TranslationEdition.chinese);
    final english = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 1),
      (2, 255),
      (36, 1),
      (67, 1),
      (112, 1),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = chinese.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      expect(entry.text, isNot(english.translationFor(surah, ayah)!.text));
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // نص صيني فعلًا: حروف CJK في العينات، وعلامة مبسطة لا
    // تقليدية (这 لا 這) كما في المصدر.
    final cjk = RegExp(r'[\u4e00-\u9fff]');
    for (final (surah, ayah) in samples) {
      expect(
        cjk.hasMatch(chinese.translationFor(surah, ayah)!.text),
        isTrue,
        reason: '$surah:$ayah',
      );
    }
    expect(chinese.translationFor(112, 1)!.text, contains('安拉'));
    expect(chinese.translationFor(112, 1)!.text, contains('说'));
    expect(chinese.translationFor(112, 1)!.text, isNot(contains('說')));
    expect(chinese.translationFor(2, 255)!.text, contains('绝无'));
    // المصدر بلا حواشٍ في هذه الطبعة إطلاقًا (0 من 6236):
    // تُنقل كما هي فارغة، لا تُخترع حواشٍ.
    for (var surah = 1; surah <= 114; surah++) {
      for (final entry in chinese.surahTranslation(surah)) {
        expect(entry.hasFootnotes, isFalse, reason: 'surah $surah');
      }
    }
    // بحث بمرجع سورة/آية خارج النطاق لا يرجع بديلًا.
    expect(chinese.translationFor(0, 1), isNull);
    expect(chinese.translationFor(1, 8), isNull);
    expect(chinese.surahTranslation(112).length, 4);
  });

  test('japanese samples resolve, are Japanese, keep footnotes', () {
    final japanese = loadFromFile(TranslationEdition.japanese);
    final english = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 1),
      (2, 255),
      (36, 1),
      (67, 1),
      (112, 1),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = japanese.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      expect(entry.text, isNot(english.translationFor(surah, ayah)!.text));
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // نص ياباني فعلًا: هيراغانا/كاتاكانا (لا صيني متنكر ولا
    // كوري) في العينات، وكانجي معها.
    final kana = RegExp(r'[\u3040-\u30ff]');
    for (final (surah, ayah) in samples) {
      expect(
        kana.hasMatch(japanese.translationFor(surah, ayah)!.text),
        isTrue,
        reason: '$surah:$ayah',
      );
    }
    expect(
      RegExp(r'[\u4e00-\u9fff]')
          .hasMatch(japanese.translationFor(2, 255)!.text),
      isTrue,
    );
    expect(
      RegExp(r'[\uac00-\ud7af]')
          .hasMatch(japanese.translationFor(2, 255)!.text),
      isFalse,
    );
    // حواشي المصدر منقولة لا محذوفة: الفاتحة 7 والبقرة 1 لهما
    // حواشٍ في المصدر، والفاتحة 1 والإخلاص 1 بلا حاشية كما فيه.
    expect(japanese.translationFor(1, 7)!.hasFootnotes, isTrue);
    expect(japanese.translationFor(2, 1)!.hasFootnotes, isTrue);
    expect(japanese.translationFor(1, 1)!.hasFootnotes, isFalse);
    expect(japanese.translationFor(112, 1)!.hasFootnotes, isFalse);
    // بحث بمرجع سورة/آية خارج النطاق لا يرجع بديلًا.
    expect(japanese.translationFor(0, 1), isNull);
    expect(japanese.translationFor(1, 8), isNull);
    expect(japanese.surahTranslation(112).length, 4);
  });

  test('russian samples resolve, are Russian, keep footnotes', () {
    final russian = loadFromFile(TranslationEdition.russian);
    final english = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 1),
      (2, 255),
      (36, 1),
      (67, 1),
      (112, 1),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = russian.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      expect(entry.text, isNot(english.translationFor(surah, ayah)!.text));
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // نص روسي فعلًا: سيريلية في العينات، وحروف روسية مميزة
    // (ы/э/ю/я/ё/щ) في آية الكرسي، ولا حروف عربية في النص.
    final cyrillic = RegExp(r'[\u0400-\u04ff]');
    for (final (surah, ayah) in samples) {
      expect(
        cyrillic.hasMatch(russian.translationFor(surah, ayah)!.text),
        isTrue,
        reason: '$surah:$ayah',
      );
      expect(
        RegExp(r'[\u0600-\u06ff]')
            .hasMatch(russian.translationFor(surah, ayah)!.text),
        isFalse,
        reason: '$surah:$ayah',
      );
    }
    expect(russian.translationFor(112, 1)!.text, contains('Аллах'));
    expect(russian.translationFor(2, 255)!.text, contains('Живой'));
    // حواشي المصدر منقولة لا محذوفة: الفاتحة 1 والبقرة 255
    // لهما حواشٍ في المصدر، والفاتحة 7 والإخلاص 1 بلا حاشية
    // كما فيه.
    expect(russian.translationFor(1, 1)!.hasFootnotes, isTrue);
    expect(russian.translationFor(2, 255)!.hasFootnotes, isTrue);
    expect(russian.translationFor(1, 7)!.hasFootnotes, isFalse);
    expect(russian.translationFor(112, 1)!.hasFootnotes, isFalse);
    // بحث بمرجع سورة/آية خارج النطاق لا يرجع بديلًا.
    expect(russian.translationFor(0, 1), isNull);
    expect(russian.translationFor(1, 8), isNull);
    expect(russian.surahTranslation(112).length, 4);
  });

  test('portuguese samples resolve, are Portuguese, keep footnotes', () {
    final portuguese = loadFromFile(TranslationEdition.portuguese);
    final english = loadFromFile();
    final samples = <(int, int)>[
      (1, 1),
      (1, 7),
      (2, 1),
      (2, 255),
      (36, 1),
      (67, 1),
      (112, 1),
      (114, 6),
    ];
    final texts = <String>{};
    for (final (surah, ayah) in samples) {
      final entry = portuguese.translationFor(surah, ayah);
      expect(entry, isNotNull, reason: '$surah:$ayah');
      expect(entry!.text.trim(), isNotEmpty, reason: '$surah:$ayah');
      expect(entry.text, isNot(english.translationFor(surah, ayah)!.text));
      // لا حروف عربية في نص الترجمة البرتغالية.
      expect(
        RegExp(r'[\u0600-\u06ff]').hasMatch(entry.text),
        isFalse,
        reason: '$surah:$ayah',
      );
      texts.add(entry.text);
    }
    expect(texts.length, samples.length);
    // نص برتغالي فعلًا: علامات برتغالية في العينات، لا إسبانية
    // متنكرة (لا ñ/¡/¿ في الفاتحة 1) ولا إنجليزية.
    expect(portuguese.translationFor(1, 1)!.text, contains('Misericordioso'));
    expect(portuguese.translationFor(112, 1)!.text, contains('Único'));
    expect(
      RegExp(r'[ãõçáéíóú]').hasMatch(portuguese.translationFor(2, 255)!.text),
      isTrue,
    );
    // حواشي المصدر منقولة لا محذوفة: الفاتحة 1 والبقرة 255
    // لهما حواشٍ في المصدر، والفاتحة 7 والإخلاص 1 بلا حاشية
    // كما فيه.
    expect(portuguese.translationFor(1, 1)!.hasFootnotes, isTrue);
    expect(portuguese.translationFor(2, 255)!.hasFootnotes, isTrue);
    expect(portuguese.translationFor(1, 7)!.hasFootnotes, isFalse);
    expect(portuguese.translationFor(112, 1)!.hasFootnotes, isFalse);
    // بحث بمرجع سورة/آية خارج النطاق لا يرجع بديلًا.
    expect(portuguese.translationFor(0, 1), isNull);
    expect(portuguese.translationFor(1, 8), isNull);
    expect(portuguese.surahTranslation(112).length, 4);
  });

  test('out-of-range references return null, never a substitute', () {
    final translation = loadFromFile();
    expect(translation.translationFor(0, 1), isNull);
    expect(translation.translationFor(115, 1), isNull);
    expect(translation.translationFor(1, 0), isNull);
    expect(translation.translationFor(1, 8), isNull);
    expect(translation.surahTranslation(0), isEmpty);
  });

  testWidgets('ayah view shows translation, footnotes and attribution', (
    tester,
  ) async {
    final data = loadFromFile();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AyahTranslationView(surah: 1, ayah: 2, data: data),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(data.translationFor(1, 2)!.text), findsOneWidget);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);
    expect(find.textContaining('1.0.22'), findsOneWidget);
  });

  testWidgets('ayah view never shows a mismatched edition as requested', (
    tester,
  ) async {
    final english = loadFromFile();
    final bengali = loadFromFile(TranslationEdition.bengali);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AyahTranslationView(
              surah: 112,
              ayah: 1,
              edition: TranslationEdition.bengali,
              data: english, // wrong edition on purpose
              // مدير بلا تنزيل: بوابة «نزّلها أولًا» للبنغالية
              // غير المضمّنة، بلا تخزين منصة ولا شبكة.
              packManager: ContentPackManager(store: InMemoryPackStore()),
            ),
          ),
        ),
      ),
    );
    // الطبعة الخاطئة لا تُعرض مكان المطلوبة أبدًا، والمطلوبة
    // غير مضمّنة وبلا حزمة فتظهر بوابة تنزيلها بحجمها بدل
    // نصها أو نص الإنجليزية — IO حقيقي تحت fake-async فيلزم
    // تناوب runAsync/pump حتى تظهر البوابة.
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pump();
      if (find.byType(PackRequiredView).evaluate().isNotEmpty) break;
    }
    expect(find.byType(PackRequiredView), findsOneWidget);
    expect(find.text(bengali.translationFor(112, 1)!.text), findsNothing);
    expect(find.text(english.translationFor(112, 1)!.text), findsNothing);
    expect(find.textContaining('1.1.4'), findsOneWidget);
  });

  testWidgets('translation page lists surah verses with attribution', (
    tester,
  ) async {
    final data = loadFromFile();
    final index = SurahIndex.parse(
      File('assets/quran/surah_index.json').readAsStringSync(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TranslationPage(
          initialSurah: 112,
          data: data,
          surahIndex: () async => index,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // منتقي السورة يعرض اسمها لا رقمها وحده.
    expect(find.textContaining('الإخلاص'), findsOneWidget);
    expect(
      find.textContaining(data.translationFor(112, 1)!.text),
      findsOneWidget,
    );
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);
  });

  testWidgets('language switcher swaps edition, text and attribution', (
    tester,
  ) async {
    final byEdition = {
      for (final edition in TranslationEdition.values)
        edition: loadFromFile(edition),
    };
    await tester.pumpWidget(
      MaterialApp(
        home: TranslationPage(
          initialSurah: 112,
          dataLoader: (edition) async => byEdition[edition]!,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // الرقائق صف أفقي واحد قابل للتمرير: البعيدة خارج
    // الشاشة حتى يُمرَّر إليها، فوجودها يُفحص بلا offstage.
    expect(find.text('English'), findsWidgets);
    for (final label in [
      'Bahasa Indonesia',
      'Türkçe',
      'اردو',
      'বাংলা',
      'Français',
      'Español',
      '中文',
      '日本語',
      'Русский',
      'Português',
    ]) {
      expect(find.text(label, skipOffstage: false), findsOneWidget);
    }
    expect(
      find.textContaining(
        byEdition[TranslationEdition.english]!.translationFor(112, 1)!.text,
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.text('Bahasa Indonesia', skipOffstage: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bahasa Indonesia'));
    await tester.pumpAndSettle();
    final indonesian = byEdition[TranslationEdition.indonesian]!;
    expect(
      find.textContaining(indonesian.translationFor(112, 1)!.text),
      findsOneWidget,
    );
    expect(find.textContaining('1.0.1'), findsWidgets);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);

    await tester.ensureVisible(find.text('Türkçe', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Türkçe'));
    await tester.pumpAndSettle();
    final turkish = byEdition[TranslationEdition.turkish]!;
    expect(
      find.textContaining(turkish.translationFor(112, 1)!.text),
      findsOneWidget,
    );
    expect(find.textContaining('1.0.4'), findsWidgets);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);

    await tester.ensureVisible(find.text('اردو', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('اردو'));
    await tester.pumpAndSettle();
    final urdu = byEdition[TranslationEdition.urdu]!;
    final urduText = urdu.translationFor(112, 1)!.text;
    expect(find.textContaining(urduText), findsOneWidget);
    expect(find.textContaining('1.1.3'), findsWidgets);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);
    // نص الترجمة الأردية يُعرض باتجاه RTL كما يعلنه المصدر.
    final verseWidget = tester.widget<Text>(find.textContaining(urduText));
    expect(verseWidget.textDirection, TextDirection.rtl);
    // وبخط النستعليق المدمج وحده، بارتفاع سطر واسع لتراكبه العمودي.
    expect(verseWidget.style!.fontFamily, urduFontFamily);
    expect(verseWidget.style!.height, greaterThanOrEqualTo(2));
    // سطر الإسناد اللاتيني لا يأخذ خط النستعليق، ويُعرض LTR
    // رغم أن الطبعة RTL حتى لا ينعكس ترتيب الإصدار والترقيم.
    final attributionWidget = tester.widget<Text>(
      find.text(urdu.source.attribution),
    );
    expect(attributionWidget.style!.fontFamily, isNot(urduFontFamily));
    expect(attributionWidget.textDirection, TextDirection.ltr);
    expect(
      (attributionWidget.textSpan! as TextSpan).locale,
      const Locale('en'),
    );
    // نص الآية موسوم بلغته لقارئ الشاشة.
    expect((verseWidget.textSpan! as TextSpan).locale, const Locale('ur'));
    // اسم اللغة في العنوان والرقاقة بخط النستعليق واتجاه RTL،
    // لا بخط الواجهة.
    final titleWidget = tester.widget<Text>(
      find.textContaining('ترجمة المعاني'),
    );
    final titleSpans = (titleWidget.textSpan! as TextSpan).children!
        .cast<TextSpan>();
    final titleLabel = titleSpans.firstWhere((s) => s.text == 'اردو');
    expect(titleLabel.style!.fontFamily, urduFontFamily);
    expect(titleLabel.locale, const Locale('ur'));
    final chipLabel = tester.widget<Text>(find.text('اردو'));
    expect(chipLabel.textDirection, TextDirection.rtl);
    expect(chipLabel.style!.fontFamily, urduFontFamily);

    await tester.ensureVisible(find.text('বাংলা', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('বাংলা'));
    await tester.pumpAndSettle();
    final bengali = byEdition[TranslationEdition.bengali]!;
    final bengaliText = bengali.translationFor(112, 1)!.text;
    expect(find.textContaining(bengaliText), findsOneWidget);
    expect(find.textContaining('1.1.4'), findsWidgets);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);
    // نص الترجمة البنغالية يُعرض باتجاه LTR كما يعلنه المصدر،
    // موسومًا بلغته، وبالخط البنغالي المدمج وحده بارتفاع سطر
    // مقاييسه (لا ارتفاع النستعليق)، مع سقوط لرموز خارج الخط.
    final bengaliWidget = tester.widget<Text>(find.textContaining(bengaliText));
    expect(bengaliWidget.textDirection, TextDirection.ltr);
    expect((bengaliWidget.textSpan! as TextSpan).locale, const Locale('bn'));
    expect(bengaliWidget.style!.fontFamily, bengaliFontFamily);
    expect(bengaliWidget.style!.height, 1.6);
    expect(
      bengaliWidget.style!.fontFamilyFallback,
      containsAll(['Noto Sans Bengali', 'Noto Naskh Arabic']),
    );
    // سطر الإسناد اللاتيني لا يأخذ الخط البنغالي.
    final bengaliAttribution = tester.widget<Text>(
      find.text(bengali.source.attribution),
    );
    expect(bengaliAttribution.style!.fontFamily, isNot(bengaliFontFamily));
    final bengaliChip = tester.widget<Text>(find.text('বাংলা'));
    expect(bengaliChip.textDirection, TextDirection.ltr);
    expect((bengaliChip.textSpan! as TextSpan).locale, const Locale('bn'));
    expect(bengaliChip.style!.fontFamily, bengaliFontFamily);

    await tester.ensureVisible(find.text('Français', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Français'));
    await tester.pumpAndSettle();
    final french = byEdition[TranslationEdition.french]!;
    final frenchText = french.translationFor(112, 1)!.text;
    expect(find.textContaining(frenchText), findsOneWidget);
    expect(find.textContaining('1.0.3'), findsWidgets);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);
    // نص الفرنسية LTR كما يعلنه المصدر، موسومًا بلغته لقارئ
    // الشاشة، وبخط الثيم (لاتيني بعلاماته، لا خط مدمج).
    final frenchWidget = tester.widget<Text>(find.textContaining(frenchText));
    expect(frenchWidget.textDirection, TextDirection.ltr);
    expect((frenchWidget.textSpan! as TextSpan).locale, const Locale('fr'));
    expect(TranslationEdition.french.fontFamily, isNull);
    final frenchChip = tester.widget<Text>(find.text('Français'));
    expect(frenchChip.textDirection, TextDirection.ltr);
    expect((frenchChip.textSpan! as TextSpan).locale, const Locale('fr'));

    await tester.ensureVisible(find.text('Español', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Español'));
    await tester.pumpAndSettle();
    final spanish = byEdition[TranslationEdition.spanish]!;
    final spanishText = spanish.translationFor(112, 1)!.text;
    expect(find.textContaining(spanishText), findsOneWidget);
    expect(find.textContaining('1.0.2'), findsWidgets);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);
    // نص الإسبانية LTR كما يعلنه المصدر، موسومًا بلغته لقارئ
    // الشاشة، وبخط الثيم (لاتيني بعلاماته، لا خط مدمج).
    final spanishWidget = tester.widget<Text>(find.textContaining(spanishText));
    expect(spanishWidget.textDirection, TextDirection.ltr);
    expect((spanishWidget.textSpan! as TextSpan).locale, const Locale('es'));
    expect(TranslationEdition.spanish.fontFamily, isNull);
    final spanishChip = tester.widget<Text>(find.text('Español'));
    expect(spanishChip.textDirection, TextDirection.ltr);
    expect((spanishChip.textSpan! as TextSpan).locale, const Locale('es'));

    await tester.ensureVisible(find.text('中文', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('中文'));
    await tester.pumpAndSettle();
    final chinese = byEdition[TranslationEdition.chinese]!;
    final chineseText = chinese.translationFor(112, 1)!.text;
    expect(find.textContaining(chineseText), findsOneWidget);
    expect(find.textContaining('1.0.8'), findsWidgets);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);
    // نص الصينية LTR كما يعلنه المصدر، موسومًا بلغته لقارئ
    // الشاشة، بلا خط مدمج لكن بسقوط لخطوط نظام صينية مبسطة.
    final chineseWidget = tester.widget<Text>(find.textContaining(chineseText));
    expect(chineseWidget.textDirection, TextDirection.ltr);
    expect((chineseWidget.textSpan! as TextSpan).locale, const Locale('zh'));
    expect(TranslationEdition.chinese.fontFamily, isNull);
    expect(
      chineseWidget.style!.fontFamilyFallback,
      containsAll(['Noto Sans CJK SC', 'PingFang SC']),
    );
    final chineseChip = tester.widget<Text>(find.text('中文'));
    expect(chineseChip.textDirection, TextDirection.ltr);
    expect((chineseChip.textSpan! as TextSpan).locale, const Locale('zh'));

    await tester.ensureVisible(find.text('日本語', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日本語'));
    await tester.pumpAndSettle();
    final japanese = byEdition[TranslationEdition.japanese]!;
    final japaneseText = japanese.translationFor(112, 1)!.text;
    expect(find.textContaining(japaneseText), findsOneWidget);
    expect(find.textContaining('1.0.13'), findsWidgets);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);
    // نص اليابانية LTR كما يعلنه المصدر، موسومًا بلغته لقارئ
    // الشاشة، بلا خط مدمج لكن بسقوط لخطوط نظام يابانية.
    final japaneseWidget = tester.widget<Text>(
      find.textContaining(japaneseText),
    );
    expect(japaneseWidget.textDirection, TextDirection.ltr);
    expect((japaneseWidget.textSpan! as TextSpan).locale, const Locale('ja'));
    expect(TranslationEdition.japanese.fontFamily, isNull);
    expect(
      japaneseWidget.style!.fontFamilyFallback,
      containsAll(['Noto Sans CJK JP', 'Hiragino Sans']),
    );
    final japaneseChip = tester.widget<Text>(find.text('日本語'));
    expect(japaneseChip.textDirection, TextDirection.ltr);
    expect((japaneseChip.textSpan! as TextSpan).locale, const Locale('ja'));

    await tester.ensureVisible(find.text('Русский', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Русский'));
    await tester.pumpAndSettle();
    final russian = byEdition[TranslationEdition.russian]!;
    final russianText = russian.translationFor(112, 1)!.text;
    expect(find.textContaining(russianText), findsOneWidget);
    expect(find.textContaining('1.0.1'), findsWidgets);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);
    // نص الروسية LTR، موسومًا بلغته لقارئ الشاشة، بلا خط
    // مدمج (خط الثيم/النظام للسيريلية) مع سقوط لنسخ عربي
    // لمقتطفات الحواشي العربية.
    final russianWidget = tester.widget<Text>(find.textContaining(russianText));
    expect(russianWidget.textDirection, TextDirection.ltr);
    expect((russianWidget.textSpan! as TextSpan).locale, const Locale('ru'));
    expect(TranslationEdition.russian.fontFamily, isNull);
    expect(
      russianWidget.style!.fontFamilyFallback,
      contains('Noto Naskh Arabic'),
    );
    final russianChip = tester.widget<Text>(find.text('Русский'));
    expect(russianChip.textDirection, TextDirection.ltr);
    expect((russianChip.textSpan! as TextSpan).locale, const Locale('ru'));

    await tester.ensureVisible(find.text('Português', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Português'));
    await tester.pumpAndSettle();
    final portuguese = byEdition[TranslationEdition.portuguese]!;
    final portugueseText = portuguese.translationFor(112, 1)!.text;
    expect(find.textContaining(portugueseText), findsOneWidget);
    expect(find.textContaining('1.4.1'), findsWidgets);
    expect(find.textContaining('QuranEnc.com'), findsOneWidget);
    // نص البرتغالية LTR كما يعلنه المصدر، موسومًا بلغته لقارئ
    // الشاشة، بلا خط مدمج (خط الثيم للاتينية بعلاماتها) مع
    // سقوط لنسخ عربي لمقتطفات الحواشي العربية.
    final portugueseWidget = tester.widget<Text>(
      find.textContaining(portugueseText),
    );
    expect(portugueseWidget.textDirection, TextDirection.ltr);
    expect((portugueseWidget.textSpan! as TextSpan).locale, const Locale('pt'));
    expect(TranslationEdition.portuguese.fontFamily, isNull);
    expect(
      portugueseWidget.style!.fontFamilyFallback,
      contains('Noto Naskh Arabic'),
    );
    final portugueseChip = tester.widget<Text>(find.text('Português'));
    expect(portugueseChip.textDirection, TextDirection.ltr);
    expect((portugueseChip.textSpan! as TextSpan).locale, const Locale('pt'));
  });

  testWidgets(
    'urdu/bengali/french/spanish/chinese/japanese/russian/portuguese fit 320dp',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final edition in [
        TranslationEdition.urdu,
        TranslationEdition.bengali,
        TranslationEdition.french,
        TranslationEdition.spanish,
        TranslationEdition.chinese,
        TranslationEdition.japanese,
        TranslationEdition.russian,
        TranslationEdition.portuguese,
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: TranslationPage(
                initialSurah: 2,
                data: loadFromFile(edition),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: edition.key);
        // رقائق اللغات الإحدى عشرة كلها قابلة للوصول (Wrap لا صف فيّاض).
        for (final e in TranslationEdition.values) {
          expect(find.text(e.label), findsOneWidget, reason: e.key);
        }
      }
    },
  );

  testWidgets('ayah view: urdu attribution stays LTR, text tagged ur', (
    tester,
  ) async {
    final data = loadFromFile(TranslationEdition.urdu);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AyahTranslationView(
              surah: 1,
              ayah: 2,
              edition: TranslationEdition.urdu,
              data: data,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final verse = tester.widget<Text>(
      find.text(data.translationFor(1, 2)!.text),
    );
    expect(verse.textDirection, TextDirection.rtl);
    expect(verse.style!.fontFamily, urduFontFamily);
    expect((verse.textSpan! as TextSpan).locale, const Locale('ur'));
    final attribution = tester.widget<Text>(find.text(data.source.attribution));
    expect(attribution.textDirection, TextDirection.ltr);
  });

  test('custom fonts are declared for Urdu and Bengali only', () {
    expect(TranslationEdition.urdu.fontFamily, urduFontFamily);
    expect(TranslationEdition.bengali.fontFamily, bengaliFontFamily);
    for (final edition in TranslationEdition.values) {
      if (edition != TranslationEdition.urdu &&
          edition != TranslationEdition.bengali) {
        expect(edition.fontFamily, isNull, reason: edition.key);
      }
    }
    // نمط بقية الطبعات يمر كما هو بلا خط مخصص.
    const base = TextStyle(fontSize: 16);
    expect(editionTextStyle(TranslationEdition.english, base), same(base));
    // لكل خط مقاييسه: النستعليق مكبَّر وواسع الارتفاع،
    // والبنغالية بحجم الثيم وارتفاع أضيق يناسب صعودها/هبوطها.
    final urduStyle = editionTextStyle(TranslationEdition.urdu, base)!;
    expect(urduStyle.fontFamily, urduFontFamily);
    expect(urduStyle.fontSize, 18);
    expect(urduStyle.height, greaterThanOrEqualTo(2));
    final bengaliStyle = editionTextStyle(TranslationEdition.bengali, base)!;
    expect(bengaliStyle.fontFamily, bengaliFontFamily);
    expect(bengaliStyle.fontSize, 16);
    expect(bengaliStyle.height, 1.6);
    // تضييق الحواشي/الرقائق نسبي من ارتفاع كل طبعة.
    expect(
      editionTextStyle(
        TranslationEdition.bengali,
        base,
        heightDelta: -0.3,
      )!.height,
      closeTo(1.3, 1e-9),
    );
  });

  test('pack Nastaliq font file loads in the engine', () async {
    // الخط غير مضمّن: يسافر في حزمة الأردية ويُحمَّل ديناميكيًا؛
    // هنا بايتات ملف مصدر الحزمة كما تصل من التنزيل المتحقق.
    TestWidgetsFlutterBinding.ensureInitialized();
    final bytes = File('assets/fonts/NotoNastaliqUrdu-Regular.ttf')
        .readAsBytesSync();
    final loader = FontLoader(urduFontFamily)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  });

  test('Bengali font is registered in pubspec with its license', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('family: $bengaliFontFamily'));
    expect(
      pubspec,
      contains('asset: assets/fonts/NotoSansBengali-Regular.ttf'),
    );
    expect(pubspec, contains('- assets/fonts/OFL-NotoSansBengali.txt'));
  });

  testWidgets('bundled Bengali font loads and renders Bengali letters', (
    tester,
  ) async {
    // حروف بنغالية فقط (مفردة ومركّبة) بلا أي محتوى ديني.
    const sample = 'অ আ ক খ গ ঙ চ ছ জ ঝ ট ঠ ড ঢ ণ ত থ দ ধ ন ক্ষ ত্র';
    await tester.runAsync(() async {
      final loader = FontLoader(bengaliFontFamily)
        ..addFont(rootBundle.load('assets/fonts/NotoSansBengali-Regular.ttf'));
      await loader.load();
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Text(
            sample,
            textDirection: TextDirection.ltr,
            style: TextStyle(
              fontFamily: bengaliFontFamily,
              fontSize: 20,
              height: 1.6,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final rendered = tester.getSize(find.text(sample));
    expect(rendered.width, greaterThan(0));
    // ارتفاع السطر الواحد = حجم الخط × ارتفاعه المضبوط.
    expect(rendered.height, closeTo(20 * 1.6, 0.01));
  });
}
