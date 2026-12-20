// اختبارات تصدير تقرير التقدم PDF المحلي: تشكيل عربي من جداول
// GSUB في الخط المضمّن، محتوى مطابق للبيانات المحلية، حالة بلا
// بيانات صادقة، وخصوصية العائلة (مستبعدة افتراضيًا).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/progress_pdf.dart';
import 'package:muaalem_app/progress_report_export.dart';
import 'package:muaalem_app/stats.dart';
import 'package:muaalem_app/stats_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

final today = DateTime.utc(2026, 12, 19);
final fontBytes = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();

StatsEvent ev(int ago, StatsKind kind, {int ayahs = 0, int count = 1}) =>
    StatsEvent(
      date: today.subtract(Duration(days: ago)),
      kind: kind,
      ayahs: ayahs,
      count: count,
    );

StatsData sampleData() => StatsData(
  snapshot: const StatsSnapshot(
    memorizedAyahs: 1234,
    bookmarks: 17,
    wirdCompletedDays: 45,
    wirdTotalDays: 180,
  ),
  events: [
    ev(0, StatsKind.memorized, ayahs: 10, count: 0),
    ev(0, StatsKind.wird, ayahs: 40),
    ev(0, StatsKind.review, ayahs: 30),
    ev(1, StatsKind.memorized, ayahs: 8, count: 0),
    ev(1, StatsKind.session, count: 2),
    ev(3, StatsKind.review, ayahs: 25),
    ev(9, StatsKind.memorized, ayahs: 20, count: 0),
  ],
);

FamilyState sampleFamily() {
  final family = FamilyState();
  final child = family.addMember(
    name: 'محمد أحمد',
    role: FamilyRole.child,
    age: 9,
  );
  family.updateProgress(
    child.id,
    MemberProgress(
      memorizedAyahs: 321,
      wirdTargetAyahs: 20,
      wirdDoneAyahs: 15,
      points: 140,
      updatedAt: today,
    ),
  );
  return family;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Arabic shaping from bundled font GSUB', () {
    final font = PdfArabicFont.parse(fontBytes);

    test('font parses: cmap, forms, advances', () {
      expect(font.unitsPerEm, 1000);
      expect(font.glyphForCodePoint(0x0628), isNotNull); // ب
      expect(font.initialForm(font.glyphForCodePoint(0x0628)!), isNotNull);
      expect(font.medialForm(font.glyphForCodePoint(0x0633)!), isNotNull);
      expect(font.finalForm(font.glyphForCodePoint(0x0645)!), isNotNull);
    });

    test('بسم shapes init/medi/fina and reverses to visual order', () {
      final glyphs = layoutPdfRtlLine(font, 'بسم');
      expect(glyphs.map((g) => g.codePoint), [0x0645, 0x0633, 0x0628]);
      // م منتهية، س وسطية، ب مبتدئة — لا الغليفات المعزولة.
      expect(
        glyphs[0].glyphId,
        font.finalForm(font.glyphForCodePoint(0x0645)!)!.first,
      );
      expect(
        glyphs[1].glyphId,
        font.medialForm(font.glyphForCodePoint(0x0633)!)!.first,
      );
      expect(
        glyphs[2].glyphId,
        font.initialForm(font.glyphForCodePoint(0x0628)!)!.first,
      );
    });

    test('right-joining letters break the connection after them', () {
      // دار: د لا تمدّ لما بعدها، فالألف والراء معزولتان الشكل.
      final glyphs = layoutPdfRtlLine(font, 'دار');
      expect(glyphs.map((g) => g.codePoint), [0x0631, 0x0627, 0x062F]);
      expect(glyphs[0].glyphId, font.glyphForCodePoint(0x0631));
      expect(glyphs[1].glyphId, font.glyphForCodePoint(0x0627));
      // لام-ألف: لام مبتدئة + ألف منتهية متصلتان.
      final la = layoutPdfRtlLine(font, 'لا');
      expect(
        la[0].glyphId,
        font.finalForm(font.glyphForCodePoint(0x0627)!)!.first,
      );
      expect(
        la[1].glyphId,
        font.initialForm(font.glyphForCodePoint(0x0644)!)!.first,
      );
    });

    test('digits stay LTR inside an RTL line', () {
      final glyphs = layoutPdfRtlLine(font, 'حفظ ١٢٣ آية');
      final codePoints = glyphs.map((g) => g.codePoint).toList();
      final digitStart = codePoints.indexOf(0x0661);
      expect(codePoints.sublist(digitStart, digitStart + 3), [
        0x0661,
        0x0662,
        0x0663,
      ]);
      // التاريخ وحدة واحدة بترتيبها.
      final date = layoutPdfRtlLine(font, 'بتاريخ ١٩/١٢/٢٠٢٦');
      final dateCodePoints = date.map((g) => g.codePoint).toList();
      final start = dateCodePoints.indexOf(0x0661);
      expect(
        String.fromCharCodes(dateCodePoints.sublist(start, start + 10)),
        '١٩/١٢/٢٠٢٦',
      );
    });

    test('parentheses mirror in Arabic context, marks attach to base', () {
      final glyphs = layoutPdfRtlLine(font, '(نور)');
      // أقصى اليمين بصريًا هو القوس الافتتاحي بصورته المعكوسة.
      expect(glyphs.last.codePoint, 0x28);
      expect(glyphs.last.glyphId, font.glyphForCodePoint(0x29));
      expect(glyphs.first.codePoint, 0x29);
      expect(glyphs.first.glyphId, font.glyphForCodePoint(0x28));

      final marked = layoutPdfRtlLine(font, 'مُحمد');
      final mark = marked.firstWhere((g) => g.isMark);
      expect(mark.codePoint, 0x064F);
      expect(mark.advanceUnits, 0);
      expect(mark.clusterAdvanceUnits, greaterThan(0));
    });

    test('letter outside font coverage shows ؟ but keeps its code point', () {
      final glyphs = layoutPdfRtlLine(font, 'پ');
      expect(glyphs.single.codePoint, 0x067E);
      expect(glyphs.single.glyphId, font.glyphForCodePoint(0x061F));
    });
  });

  group('report content from local data', () {
    test('lines carry the real numbers and the period', () {
      final lines = progressReportLines(
        data: sampleData(),
        period: StatsPeriod.week,
        today: today,
      );
      final text = lines.join('\n');
      expect(text, contains('آخر ٧ أيام'));
      expect(text, contains('١٣/١٢/٢٠٢٦'));
      expect(text, contains('١٩/١٢/٢٠٢٦'));
      expect(text, contains('المحفوظ إجمالًا: ١٢٣٤ من ٦٢٣٦ آية'));
      expect(text, contains('حفظ جديد في الفترة: ١٨ آية'));
      expect(text, contains('أُنجز ٤٥ من ١٨٠ يومًا'));
      expect(text, contains('ورد مؤرخ في الفترة: ٤٠ آية'));
      expect(text, contains('مراجعات الفترة (سبقي ومنزل): ٢ مرة'));
      expect(text, contains('مجموعها ٥٥ آية'));
      expect(text, contains('٢ جلسة'));
      // أخطاء متكررة: السجل المحلي موجود (error_stats) لكنه غير
      // مضمّن في التقرير؛ لا ادعاء غيابه ولا رقم مخترع عنه.
      expect(text, contains('محفوظة محليًا في «إحصاءات ملحوظات التسميع»'));
      expect(text, contains('غير مضمّنة في هذا التقرير'));
      expect(text, isNot(contains('لا يوجد سجل محفوظ')));
      expect(text, isNot(contains('لا تُحفظ في سجل دائم')));
      expect(text, contains('رواية حفص فقط'));
    });

    test('family is excluded by default and included only on request', () {
      final excluded = progressReportLines(
        data: sampleData(),
        period: StatsPeriod.week,
        today: today,
        family: sampleFamily(),
      ).join('\n');
      expect(excluded, isNot(contains('محمد أحمد')));
      expect(excluded, isNot(contains('تقدم أفراد العائلة')));

      final included = progressReportLines(
        data: sampleData(),
        period: StatsPeriod.week,
        today: today,
        family: sampleFamily(),
        includeFamily: true,
      ).join('\n');
      expect(included, contains('محمد أحمد: محفوظ ٣٢١ آية'));
      expect(included, contains('ورد اليوم ١٥ من ٢٠ آية'));
      expect(included, contains('نقاط تشجيع ١٤٠'));
      // العمر لا يدخل التقرير أصلًا.
      expect(included, isNot(contains('العمر')));
      expect(included, isNot(contains('٩ سنوات')));
    });

    test('empty data says so honestly instead of inventing numbers', () {
      final lines = progressReportLines(
        data: const StatsData(),
        period: StatsPeriod.month,
        today: today,
      );
      final text = lines.join('\n');
      expect(text, contains('لا توجد بيانات تقدم محلية بعد'));
      expect(text, contains('لا آيات معلَّمة محفوظة'));
      expect(text, contains('لا نشاط مؤرخًا بعد'));
      expect(text, contains('لا توجد خطة ورد'));
      expect(text, contains('لا مراجعات مؤرخة في هذه الفترة'));
      expect(text, isNot(contains('المحفوظ إجمالًا: ٠')));
    });

    test('tiny percent and tiny delta are not rounded to zero', () {
      final lines = progressReportLines(
        data: StatsData(
          snapshot: const StatsSnapshot(memorizedAyahs: 3),
          events: [
            // Current week 251 vs previous 250: +0.4%.
            ev(0, StatsKind.wird, ayahs: 251),
            ev(8, StatsKind.wird, ayahs: 250),
          ],
        ),
        period: StatsPeriod.week,
        today: today,
      );
      final text = lines.join('\n');
      expect(text, contains('أقل من ١ بالمئة من المصحف'));
      expect(text, contains('قريب جدًا من الفترة السابقة'));
      expect(text, isNot(contains('بـ٠ بالمئة')));
    });

    test('zero-only event reads as no dated activity', () {
      final lines = progressReportLines(
        data: StatsData(
          events: [
            ev(0, StatsKind.memorized, ayahs: 0, count: 0),
            ev(0, StatsKind.wird, ayahs: 10),
          ],
        ),
        period: StatsPeriod.week,
        today: today,
      );
      final text = lines.join('\n');
      expect(text, contains('لا حفظ جديد مؤرخًا في هذه الفترة'));
      expect(text, isNot(contains('حفظ جديد في الفترة: ٠')));
    });
  });

  group('PDF generation', () {
    test('produces a non-empty valid-looking PDF with embedded font', () {
      final pdf = buildProgressReportPdf(
        fontBytes: fontBytes,
        data: sampleData(),
        period: StatsPeriod.week,
        today: today,
        generatedAt: DateTime(2026, 12, 19, 10, 30),
        family: sampleFamily(),
        includeFamily: true,
      );
      expect(pdf.length, greaterThan(50000)); // الخط مضمّن
      final head = String.fromCharCodes(pdf.sublist(0, 8));
      expect(head, startsWith('%PDF-1.7'));
      final tail = String.fromCharCodes(pdf.sublist(pdf.length - 32));
      expect(tail, contains('%%EOF'));
      final body = String.fromCharCodes(pdf);
      expect(body, contains('/FontFile2'));
      expect(body, contains('/ToUnicode'));
      expect(body, contains('/Type /Page'));
      expect(body, contains('/Lang (ar)'));
      expect(body, contains('startxref'));
    });

    test('empty data still generates a PDF', () {
      final pdf = buildProgressReportPdf(
        fontBytes: fontBytes,
        data: const StatsData(),
        period: StatsPeriod.month,
        today: today,
        generatedAt: DateTime(2026, 12, 19),
      );
      expect(pdf.length, greaterThan(50000));
      expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
    });

    test('same input produces identical bytes', () {
      Uint8List build() => buildProgressReportPdf(
        fontBytes: fontBytes,
        data: sampleData(),
        period: StatsPeriod.week,
        today: today,
        generatedAt: DateTime(2026, 12, 19, 10, 30),
      );
      expect(build(), build());
    });
  });

  test('bundled font loads through rootBundle as on device', () async {
    final data = await rootBundle.load('assets/fonts/AmiriQuran.ttf');
    expect(data.lengthInBytes, fontBytes.length);
  });

  group('export dialog', () {
    Future<void> pumpDialog(
      WidgetTester tester, {
      required ProgressPdfSaver saver,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  final message = await showProgressReportExportDialog(
                    context,
                    data: sampleData(),
                    period: StatsPeriod.week,
                    today: today,
                    familyLoader: () async => sampleFamily(),
                    fontLoader: () async => fontBytes,
                    saver: saver,
                  );
                  if (context.mounted && message != null) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(message)));
                  }
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('privacy warning shown, family toggle off by default, '
        'confirm saves a PDF without the child name in the file name', (
      tester,
    ) async {
      String? savedName;
      Uint8List? savedBytes;
      await pumpDialog(
        tester,
        saver: (name, bytes) async {
          savedName = name;
          savedBytes = bytes;
          return '/tmp/$name';
        },
      );
      expect(find.textContaining('تنبيه خصوصية'), findsOneWidget);
      expect(find.textContaining('بيانات طفل'), findsOneWidget);
      final toggle = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(toggle.value, isFalse);

      await tester.tap(find.text('إنشاء وحفظ PDF'));
      await tester.pumpAndSettle();
      expect(savedName, startsWith('isghaa-progress-'));
      expect(savedName, endsWith('.pdf'));
      expect(savedName, isNot(contains('محمد')));
      expect(String.fromCharCodes(savedBytes!.sublist(0, 5)), '%PDF-');
      expect(find.textContaining('حُفظ تقرير PDF'), findsOneWidget);
    });

    testWidgets('cancelled save reports that nothing was saved', (
      tester,
    ) async {
      await pumpDialog(tester, saver: (name, bytes) async => null);
      await tester.tap(find.text('إنشاء وحفظ PDF'));
      await tester.pumpAndSettle();
      expect(find.textContaining('أُلغي الحفظ'), findsOneWidget);
    });

    testWidgets('stats page button opens the export dialog', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          home: StatsPage(loader: () async => sampleData(), today: today),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('تصدير تقرير PDF للعائلة أو المعلم'));
      await tester.pumpAndSettle();
      expect(find.text('تصدير تقرير تقدم PDF'), findsOneWidget);
      expect(find.textContaining('تنبيه خصوصية'), findsOneWidget);
    });
  });
}
