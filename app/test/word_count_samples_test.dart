// SPDX-License-Identifier: AGPL-3.0-or-later
// اختبارات عابرة لعدّ كلمات الآية: تقرأ نفس ملف العينات الذي يقرؤه
// pytest في الباك إند (backend/tests/fixtures/word_count_samples.json،
// نصوص منسوخة آليًا من بيانات Tanzil المحلية) وتثبّت قاعدة العدّ
// المشتركة في quran_data.dart، فأي انحراف في طرف يفشل اختباراته.
// يُشغَّل من مجلد app كسائر الاختبارات.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/error_report.dart';
import 'package:muaalem_app/quran_data.dart';

const _fixturePath = '../backend/tests/fixtures/word_count_samples.json';

List<Map<String, dynamic>> loadSamples() {
  final decoded =
      jsonDecode(File(_fixturePath).readAsStringSync()) as Map<String, dynamic>;
  return [
    for (final sample in decoded['samples'] as List<dynamic>)
      sample as Map<String, dynamic>,
  ];
}

/// مصحف اختبار بسورة واحدة آيتها الوحيدة نص عينة حقيقي من الملف
/// المشترك (لا نص مكتوب من الذاكرة في الاختبار).
QuranData quranWithSample(Map<String, dynamic> sample) => QuranData.parse(
  jsonEncode({
    'surahs': [
      {
        'n': 1,
        'name': 'سورة اختبار',
        'tname': 'Test',
        'ename': 'Test',
        'type': 'Meccan',
        'order': 1,
        'verses': [sample['text'] as String],
      },
    ],
    'juzStarts': [
      [1, 1],
    ],
    'pageStarts': [
      [1, 1],
    ],
  }),
);

TasmeeErrorReport reportFor(
  Map<String, dynamic> sample, {
  required int wordIndex,
}) => TasmeeErrorReport.fromAnalysis(
  report: AnalysisReport(
    modelName: 'test',
    isFake: true,
    errors: [
      RecitationErrorReport(
        ayah: 1,
        type: 'nun_ikhfa',
        severity: 'medium',
        messageAr: 'شرح تجريبي.',
        messageEn: '',
        wordIndex: wordIndex,
        isFake: true,
        surah: 1,
      ),
    ],
    warnings: const [],
  ),
  surah: 1,
  quran: quranWithSample(sample),
  ayahStart: 1,
  ayahEnd: 1,
);

void main() {
  final samples = loadSamples();

  test('العينات تغطي وقفًا وسجدة وتطويلًا وألفًا خنجرية', () {
    final features = {
      for (final sample in samples)
        ...(sample['features'] as List<dynamic>).cast<String>(),
    };
    expect(features.any((f) => f.startsWith('pause_')), isTrue);
    expect(features.any((f) => f.startsWith('sajdah_')), isTrue);
    expect(features, containsAll(['tatweel', 'dagger_alef']));
    expect(samples.length, greaterThanOrEqualTo(10));
  });

  test('نص كل عينة مطابق حرفيًا لبيانات Tanzil المحلية المدمجة', () {
    final bundled = jsonDecode(
      File('assets/quran/quran.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final surahs = bundled['surahs'] as List<dynamic>;
    for (final sample in samples) {
      final surah = surahs[(sample['surah'] as int) - 1] as Map;
      final verse =
          (surah['verses'] as List<dynamic>)[(sample['ayah'] as int) - 1];
      expect(
        sample['text'],
        verse,
        reason: '${sample['surah']}:${sample['ayah']}',
      );
    }
  });

  for (final sample in samples) {
    test(
      'عدّ كلمات ${sample['surah']}:${sample['ayah']} يطابق المتوقع المشترك',
      () {
        final text = sample['text'] as String;
        final expectedWords = (sample['expected_words'] as List<dynamic>)
            .cast<String>();
        expect(ayahWordTokens(text), expectedWords);
        expect(ayahWordTokens(text).length, sample['expected_word_count']);
        expect(ayahDisplayTokens(text).length, sample['display_token_count']);
        expect(
          ayahDisplayTokens(text).where((t) => !isAyahWordToken(t)).toList(),
          (sample['non_word_tokens'] as List<dynamic>).cast<String>(),
        );
      },
    );
  }

  test('مجاميع المصحف كله بالقاعدة المشتركة (تطابق عدّ الباك إند)', () {
    // محسوبة بنفس القاعدة على بيانات Tanzil المدمجة كلها؛ أي تغيير
    // في البيانات أو القاعدة يظهر هنا ويُحدَّث بوعي لا بصمت.
    final bundled = jsonDecode(
      File('assets/quran/quran.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    var displayTokens = 0;
    var words = 0;
    var ayahsWithMarks = 0;
    for (final surah in bundled['surahs'] as List<dynamic>) {
      for (final verse in (surah as Map)['verses'] as List<dynamic>) {
        final text = verse as String;
        final display = ayahDisplayTokens(text).length;
        final wordCount = ayahWordTokens(text).length;
        displayTokens += display;
        words += wordCount;
        if (display != wordCount) ayahsWithMarks++;
      }
    }
    expect(displayTokens, 82260);
    expect(words, 77881);
    expect(displayTokens - words, 4379); // علامات وقف/سجدة منفصلة
    expect(ayahsWithMarks, 2652);
  });

  test('توكنات حدّية: علامة/رقم وحده ليس كلمة، والتطويل مثبّت كالباك إند', () {
    expect(isAyahWordToken('ۖ'), isFalse); // علامة وقف منفصلة
    expect(isAyahWordToken('۩'), isFalse); // رمز سجدة
    expect(isAyahWordToken('ٰ'), isFalse); // ألف خنجرية وحدها
    expect(isAyahWordToken('٢'), isFalse); // رقم آية وحده
    expect(isAyahWordToken('2'), isFalse);
    // التطويل حرف معدِّل (Lm) فيُعدّ في الطرفين؛ في بيانات Tanzil
    // لا يأتي إلا ملتصقًا بكلمة.
    expect(isAyahWordToken('ـ'), isTrue);
    expect(isAyahWordToken('alphaۖ'), isTrue); // علامة ملتصقة لا تقسم
    expect(ayahWordTokens(''), isEmpty);
    expect(ayahWordTokens('  \t\n '), isEmpty);
  });

  test('تظليل ما بعد علامة الوقف لا ينزاح والعلامة تبقى في العرض', () {
    // 2:2: تسعة توكنات عرض وسبع كلمات؛ الكلمة ذات الفهرس 4 تأتي
    // بعد علامتي وقف، فكانت تُظلَّل خطأ قبل توحيد العدّ.
    final sample = samples.singleWhere(
      (s) => s['surah'] == 2 && s['ayah'] == 2,
    );
    final expectedWords = (sample['expected_words'] as List<dynamic>)
        .cast<String>();
    final report = reportFor(sample, wordIndex: 4);
    final ayah = report.ayahs.single;

    expect(ayah.words.map((w) => w.text), expectedWords);
    expect(ayah.words[4].hasError, isTrue);
    expect(ayah.words.where((w) => w.hasError), hasLength(1));
    expect(report.errors.single.wordText, expectedWords[4]);
    expect(report.cleanWordCount, expectedWords.length - 1);
    // العلامتان في موضعيهما بلا فهرس، وبقية التوكنات بفهارسها.
    expect(ayah.displayTokens, hasLength(sample['display_token_count']));
    expect(
      ayah.displayTokens.where((t) => !t.isWord).map((t) => t.text),
      sample['non_word_tokens'],
    );
    expect(ayah.displayTokens.where((t) => t.isWord).map((t) => t.wordIndex), [
      0,
      1,
      2,
      3,
      4,
      5,
      6,
    ]);
  });

  test('رمز السجدة آخر الآية لا يأخذ فهرسًا ولا يختفي من العرض', () {
    final sample = samples.singleWhere(
      (s) => s['surah'] == 96 && s['ayah'] == 19,
    );
    final expectedWords = (sample['expected_words'] as List<dynamic>)
        .cast<String>();
    final report = reportFor(sample, wordIndex: expectedWords.length - 1);
    final ayah = report.ayahs.single;

    expect(ayah.words, hasLength(expectedWords.length));
    expect(ayah.words.last.hasError, isTrue);
    expect(report.errors.single.wordText, expectedWords.last);
    expect(ayah.displayTokens.last.text, '۩');
    expect(ayah.displayTokens.last.wordIndex, isNull);
    // فهرس بعد آخر كلمة (موضع السجدة لو عُدّت) خارج النطاق بأمان.
    final outOfRange = reportFor(sample, wordIndex: expectedWords.length);
    expect(outOfRange.errors.single.wordText, isNull);
    expect(outOfRange.ayahs.single.words.any((w) => w.hasError), isFalse);
  });

  testWidgets('الويدجت يعرض علامة الوقف بلا تظليل والكلمة بعدها مظللة', (
    tester,
  ) async {
    final sample = samples.singleWhere(
      (s) => s['surah'] == 2 && s['ayah'] == 2,
    );
    final expectedWords = (sample['expected_words'] as List<dynamic>)
        .cast<String>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ErrorReportView(report: reportFor(sample, wordIndex: 4)),
          ),
        ),
      ),
    );
    await tester.pump();

    final richTexts = tester.widgetList<Text>(
      find.byWidgetPredicate((w) => w is Text && w.textSpan != null),
    );
    final spans = [
      for (final text in richTexts)
        ...(text.textSpan! as TextSpan).children!.cast<TextSpan>(),
    ];
    final markSpans = spans.where((s) => s.text == 'ۛ').toList();
    expect(markSpans, hasLength(2));
    for (final mark in markSpans) {
      expect(mark.style?.decoration, isNull);
      expect(mark.semanticsLabel, isNull);
    }
    final errorSpan = spans.singleWhere((s) => s.text == expectedWords[4]);
    expect(errorSpan.style?.decoration, TextDecoration.underline);
    expect(errorSpan.style?.decorationStyle, TextDecorationStyle.wavy);
  });
}
