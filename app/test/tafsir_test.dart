import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/tafsir_page.dart';

// الـasset لم يُسجَّل في pubspec بعد (يسجّله المنسق عند الدمج)،
// فتُقرأ البيانات هنا من الملف مباشرة وتُحلَّل بنفس TafsirData.parse
// التي يستخدمها التحميل من الـasset.
TafsirData loadFromFile() =>
    TafsirData.parse(File(tafsirAssetPath).readAsStringSync());

void main() {
  test('complete tafsir: 114 surahs, 6236 entries, aligned with mushaf', () {
    final tafsir = loadFromFile();
    final quran = QuranData.parse(
      File('assets/quran/quran.json').readAsStringSync(),
    );
    expect(tafsir.surahCount, 114);
    expect(tafsir.totalEntries, 6236);
    expect(tafsir.totalEntries, quran.totalAyahs);
    // كل سورة: عدد مداخل التفسير يساوي عدد آياتها في المصحف،
    // حتى لا ينزاح تفسير عن آيته.
    for (var surah = 1; surah <= 114; surah++) {
      expect(
        tafsir.ayahCount(surah),
        quran.surah(surah).ayahCount,
        reason: 'surah $surah',
      );
    }
  });

  test('source attribution carries publisher, source and version', () {
    final source = loadFromFile().source;
    expect(source.title, 'التفسير الميسر');
    expect(source.publisher, contains('مجمع الملك فهد'));
    expect(source.source, 'QuranEnc.com');
    expect(source.version, '1.0.1');
    expect(source.attribution, contains('مجمع الملك فهد'));
    expect(source.attribution, contains('QuranEnc.com'));
    expect(source.attribution, contains('1.0.1'));
  });

  test('sample ayahs resolve to distinct non-empty tafsir', () {
    final tafsir = loadFromFile();
    // عينات من أول المصحف ووسطه وآخره؛ النصوص نفسها من المصدر،
    // والاختبار يتحقق من الربط لا يعيد كتابة أي تفسير.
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
      final text = tafsir.tafsirFor(surah, ayah);
      expect(text, isNotNull, reason: '$surah:$ayah');
      expect(text!.trim(), isNotEmpty, reason: '$surah:$ayah');
      texts.add(text);
    }
    // كل عينة تفسيرها مختلف عن غيرها: لا تكرار يدل على انزياح الربط.
    expect(texts.length, samples.length);
    // آخر آية في المصحف تفسيرها قصير كما في المصدر، وأقصر من آية الكرسي.
    expect(
      tafsir.tafsirFor(114, 6)!.length,
      lessThan(tafsir.tafsirFor(2, 255)!.length),
    );
  });

  test('out-of-range references return null, never a substitute', () {
    final tafsir = loadFromFile();
    expect(tafsir.tafsirFor(0, 1), isNull);
    expect(tafsir.tafsirFor(115, 1), isNull);
    expect(tafsir.tafsirFor(1, 0), isNull);
    expect(tafsir.tafsirFor(1, 8), isNull); // الفاتحة 7 آيات
    expect(tafsir.tafsirFor(2, 287), isNull); // البقرة 286 آية
    expect(tafsir.hasTafsir(112, 1), isTrue);
    expect(tafsir.hasTafsir(112, 5), isFalse);
    expect(tafsir.ayahCount(0), 0);
    expect(tafsir.surahTafsir(115), isEmpty);
    expect(tafsir.surahTafsir(112).length, 4);
  });

  testWidgets('ayah view shows tafsir text and attribution', (tester) async {
    final data = loadFromFile();
    final expected = data.tafsirFor(112, 1)!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TafsirAyahView(
            surah: 112,
            ayah: 1,
            surahName: 'الإخلاص',
            data: data,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('سورة الإخلاص'), findsOneWidget);
    expect(find.text(expected), findsOneWidget);
    expect(find.text(data.source.attribution), findsOneWidget);
  });

  testWidgets('ayah view shows explicit empty state out of range', (
    tester,
  ) async {
    final data = loadFromFile();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TafsirAyahView(surah: 112, ayah: 5, data: data)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('لا يوجد تفسير متاح لهذه الآية'), findsOneWidget);
    // الإسناد يظهر حتى في الحالة الفارغة.
    expect(find.text(data.source.attribution), findsOneWidget);
  });

  testWidgets('page navigates within surah bounds', (tester) async {
    final data = loadFromFile();
    await tester.pumpWidget(
      MaterialApp(
        home: TafsirPage(surah: 112, ayah: 1, surahName: 'الإخلاص', data: data),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(data.tafsirFor(112, 1)!), findsOneWidget);
    expect(find.text('١ / ٤'), findsOneWidget);

    await tester.tap(find.text('الآية التالية'));
    await tester.pumpAndSettle();
    expect(find.text(data.tafsirFor(112, 2)!), findsOneWidget);
    expect(find.text('٢ / ٤'), findsOneWidget);

    await tester.tap(find.text('الآية السابقة'));
    await tester.pumpAndSettle();
    expect(find.text(data.tafsirFor(112, 1)!), findsOneWidget);
  });

  testWidgets('page clamps an out-of-range initial surah', (tester) async {
    // مرجع شاذ (سورة 999): المنتقي والمحتوى والعدّاد على أقرب
    // سورة حقيقية، لا منتقي يعرض 114 ومحتوى «لا تفسير».
    final data = loadFromFile();
    await tester.pumpWidget(
      MaterialApp(home: TafsirPage(surah: 999, ayah: 1, data: data)),
    );
    await tester.pumpAndSettle();
    expect(find.text(data.tafsirFor(114, 1)!), findsOneWidget);
    expect(find.text('١ / ٦'), findsOneWidget);
    expect(find.text('لا يوجد تفسير متاح لهذه الآية'), findsNothing);
  });
}
