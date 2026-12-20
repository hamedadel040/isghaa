// مراجعة متخصص لطبقة المصحف والروايات والقارئ (2026-12-20):
// انزياح مدخل بين سورتين مع سلامة المجموع، وعرض طبعة ترجمة
// سابقة أثناء تحميل المختارة، وفهرس كلمة شاذ في تقرير الأخطاء.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/error_report.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/translation.dart';
import 'package:muaalem_app/translation_page.dart';

/// ينقل مدخلًا من السورة الثانية إلى الأولى: المجموع الكلي
/// يبقى سليمًا، لكن كل مدخل بعدها ينزاح عن آيته.
String shiftedEntries(String path) {
  final json =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  final surahs = json['surahs'] as List<dynamic>;
  final first = (surahs[0] as Map<String, dynamic>)['verses'] as List<dynamic>;
  final second = (surahs[1] as Map<String, dynamic>)['verses'] as List<dynamic>;
  first.add(second.removeAt(0));
  return jsonEncode(json);
}

void main() {
  test('hafsAyahCounts is the single definition matching the mushaf', () {
    final quran = QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    expect(hafsAyahCounts.length, 114);
    expect(hafsAyahCounts.fold(0, (a, b) => a + b), 6236);
    for (var surah = 1; surah <= 114; surah++) {
      expect(hafsAyahCounts[surah - 1], quran.surah(surah).ayahCount);
    }
    expect(identical(AyahPosition.ayahCounts, hafsAyahCounts), isTrue);
  });

  test('tafsir parse rejects entries shifted between surahs', () {
    expect(
      () => TafsirData.parse(shiftedEntries(tafsirAssetPath)),
      throwsFormatException,
    );
  });

  test('translation parse rejects entries shifted between surahs', () {
    expect(
      () => TranslationData.parse(
        shiftedEntries(TranslationEdition.english.assetPath),
      ),
      throwsFormatException,
    );
  });

  test('riwaya counts match project data and parse rejects shifting', () {
    for (final riwaya in Riwaya.values) {
      final data = RiwayaData.parse(
        riwaya,
        File(riwaya.assetPath).readAsStringSync(),
      );
      expect(riwaya.ayahCounts.length, 114, reason: riwaya.name);
      expect(
        riwaya.ayahCounts.fold(0, (a, b) => a + b),
        riwaya.expectedAyahs,
        reason: riwaya.name,
      );
      for (var surah = 1; surah <= 114; surah++) {
        expect(
          riwaya.ayahCounts[surah - 1],
          data.surah(surah)!.ayahCount,
          reason: '${riwaya.name} surah $surah',
        );
      }
      expect(
        () => RiwayaData.parse(riwaya, shiftedEntries(riwaya.assetPath)),
        throwsFormatException,
        reason: riwaya.name,
      );
    }
  });

  testWidgets('translation page never shows the previous edition while the '
      'selected one loads', (tester) async {
    final english = TranslationData.parse(
      File(TranslationEdition.english.assetPath).readAsStringSync(),
    );
    final turkish = TranslationData.parse(
      File(TranslationEdition.turkish.assetPath).readAsStringSync(),
      edition: TranslationEdition.turkish,
    );
    final pending = Completer<TranslationData>();
    final englishSnippet = english.translationFor(1, 1)!.text.substring(0, 24);

    await tester.pumpWidget(
      MaterialApp(
        home: TranslationPage(
          dataLoader: (edition) => edition == TranslationEdition.turkish
              ? pending.future
              : Future.value(english),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining(englishSnippet), findsWidgets);

    await tester.tap(find.text('Türkçe'));
    await tester.pump();
    // العنوان والرقائق على التركية، فلا يبقى نص الإنجليزية
    // معروضًا تحتها أثناء التحميل.
    expect(find.textContaining(englishSnippet), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    pending.complete(turkish);
    await tester.pump();
    final turkishSnippet = turkish.translationFor(1, 1)!.text.substring(0, 24);
    expect(find.textContaining(turkishSnippet), findsWidgets);
  });

  testWidgets('error report survives an out-of-range word index', (
    tester,
  ) async {
    const report = TasmeeErrorReport(
      surah: 1,
      isExperimental: false,
      ayahs: [
        AyahErrorReport(
          surah: 1,
          ayah: 1,
          text: 'أولى ثانية',
          words: [AyahReportWord(index: 0, text: 'أولى', errors: [])],
          errors: [],
          displayTokens: [
            AyahDisplayToken(text: 'أولى', wordIndex: 0),
            AyahDisplayToken(text: 'ثانية', wordIndex: 99),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: ErrorReportView(report: report)),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('ثانية'), findsWidgets);
  });
}
