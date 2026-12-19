// اختبارات مشاركة تقرير التقدم PDF بورقة مشاركة النظام: منصة
// وهمية بالكامل (لا ورقة حقيقية ولا إرسال)، زر صريح بعد تنبيه
// الخصوصية، لا مشاركة تلقائية، قسم عائلة مغلق افتراضيًا،
// ومعالجة الإلغاء وعدم التأكد والفشل بالعربية والإنجليزية.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/progress_pdf.dart';
import 'package:muaalem_app/progress_report_export.dart';
import 'package:muaalem_app/progress_report_share.dart';
import 'package:muaalem_app/stats.dart';
import 'package:share_plus/share_plus.dart';

final today = DateTime.utc(2026, 12, 19);
final fixedNow = DateTime(2026, 12, 19, 10, 30);
final fontBytes = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();

StatsData sampleData() => StatsData(
  snapshot: const StatsSnapshot(
    memorizedAyahs: 1234,
    bookmarks: 17,
    wirdCompletedDays: 45,
    wirdTotalDays: 180,
  ),
  events: [
    StatsEvent(date: today, kind: StatsKind.memorized, ayahs: 10, count: 0),
    StatsEvent(date: today, kind: StatsKind.wird, ayahs: 40),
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

Uint8List expectedPdf({required bool includeFamily}) => buildProgressReportPdf(
  fontBytes: fontBytes,
  data: sampleData(),
  period: StatsPeriod.week,
  today: today,
  generatedAt: fixedNow,
  family: sampleFamily(),
  includeFamily: includeFamily,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('system share sheet (fake platform)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('isghaa-share-test-');
    });
    tearDown(() => tempDir.delete(recursive: true));

    Future<ProgressShareOutcome> shareWith(
      Future<ShareResult> Function(ShareParams) platform, {
      String fileName = 'isghaa-progress-20261219.pdf',
    }) => shareProgressPdfWithSystemSheet(
      fileName: fileName,
      bytes: Uint8List.fromList([37, 80, 68, 70]), // %PDF
      subject: 'تقرير تقدم الحفظ والمراجعة — إصغاء',
      sharePositionOrigin: const Rect.fromLTWH(10, 20, 30, 40),
      platformShare: platform,
      tempDirectory: () async => tempDir,
    );

    test('shared: one PDF file in the dedicated temp dir, generic '
        'subject, origin passed, old report copies cleaned', () async {
      final shareDir = Directory('${tempDir.path}/$kProgressShareTempDirName');
      await shareDir.create(recursive: true);
      await File('${shareDir.path}/isghaa-progress-20261201.pdf')
          .writeAsString('old');
      await File('${shareDir.path}/keep.txt').writeAsString('ليس تقريرًا');

      ShareParams? captured;
      final outcome = await shareWith((params) async {
        captured = params;
        return const ShareResult('com.example.app', ShareResultStatus.success);
      });

      expect(outcome, ProgressShareOutcome.shared);
      final params = captured!;
      expect(params.files, hasLength(1));
      final file = params.files!.single;
      expect(file.name, 'isghaa-progress-20261219.pdf');
      expect(file.mimeType, 'application/pdf');
      expect(file.path, '${shareDir.path}/isghaa-progress-20261219.pdf');
      expect(params.subject, 'تقرير تقدم الحفظ والمراجعة — إصغاء');
      expect(params.title, params.subject);
      expect(params.text, isNull);
      expect(params.sharePositionOrigin, const Rect.fromLTWH(10, 20, 30, 40));
      // النسخة المؤقتة هي بايتات التقرير نفسها وتبقى بعد اختيار
      // وجهة حتى يقرأها التطبيق المستلم.
      expect(await File(file.path).readAsBytes(), [37, 80, 68, 70]);
      expect(
        await File('${shareDir.path}/isghaa-progress-20261201.pdf').exists(),
        isFalse,
      );
      expect(await File('${shareDir.path}/keep.txt').exists(), isTrue);
    });

    test('dismissed: outcome reported and the temp copy is deleted', () async {
      final outcome = await shareWith(
        (_) async => const ShareResult('', ShareResultStatus.dismissed),
      );
      expect(outcome, ProgressShareOutcome.dismissed);
      expect(
        await File(
          '${tempDir.path}/$kProgressShareTempDirName/'
          'isghaa-progress-20261219.pdf',
        ).exists(),
        isFalse,
      );
    });

    test(
      'unavailable: sheet opened but choice unconfirmed, copy kept',
      () async {
        final outcome = await shareWith((_) async => ShareResult.unavailable);
        expect(outcome, ProgressShareOutcome.unavailable);
        expect(
          await File(
            '${tempDir.path}/$kProgressShareTempDirName/'
            'isghaa-progress-20261219.pdf',
          ).exists(),
          isTrue,
        );
      },
    );

    test('platform failure propagates to the caller', () async {
      await expectLater(
        shareWith((_) async => throw StateError('no sheet')),
        throwsStateError,
      );
    });

    test('path-like or non-PDF names are refused before any sharing', () async {
      var platformCalls = 0;
      Future<ShareResult> platform(ShareParams _) async {
        platformCalls++;
        return ShareResult.unavailable;
      }

      await expectLater(
        shareWith(platform, fileName: '../secret.pdf'),
        throwsArgumentError,
      );
      await expectLater(
        shareWith(platform, fileName: 'report.txt'),
        throwsArgumentError,
      );
      expect(platformCalls, 0);
    });
  });

  group('export dialog share action (fake sharer)', () {
    Future<void> pumpDialog(
      WidgetTester tester, {
      required ProgressPdfSharer sharer,
      ProgressPdfSaver? saver,
      Future<Uint8List> Function()? fontLoader,
      AppLanguage language = AppLanguage.ar,
    }) async {
      await tester.pumpWidget(
        AppLanguageScope(
          language: language,
          child: MaterialApp(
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
                      fontLoader: fontLoader ?? () async => fontBytes,
                      saver: saver,
                      sharer: sharer,
                      clock: () => fixedNow,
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
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('nothing is shared or saved before an explicit tap; '
        'privacy notice and off-by-default family toggle come first', (
      tester,
    ) async {
      var shareCalls = 0;
      var saveCalls = 0;
      await pumpDialog(
        tester,
        sharer:
            ({
              required fileName,
              required bytes,
              required subject,
              sharePositionOrigin,
            }) async {
              shareCalls++;
              return ProgressShareOutcome.shared;
            },
        saver: (name, bytes) async {
          saveCalls++;
          return '/tmp/$name';
        },
      );
      expect(find.textContaining('تنبيه خصوصية'), findsOneWidget);
      expect(find.text('إنشاء ومشاركة PDF'), findsOneWidget);
      expect(find.text('إنشاء وحفظ PDF'), findsOneWidget);
      final toggle = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(toggle.value, isFalse);
      expect(shareCalls, 0);
      expect(saveCalls, 0);
    });

    testWidgets('share tap shares the exact family-free PDF once and '
        'reports the chosen destination honestly', (tester) async {
      var shareCalls = 0;
      String? sharedName;
      Uint8List? sharedBytes;
      String? sharedSubject;
      Rect? sharedOrigin;
      await pumpDialog(
        tester,
        sharer:
            ({
              required fileName,
              required bytes,
              required subject,
              sharePositionOrigin,
            }) async {
              shareCalls++;
              sharedName = fileName;
              sharedBytes = bytes;
              sharedSubject = subject;
              sharedOrigin = sharePositionOrigin;
              return ProgressShareOutcome.shared;
            },
      );
      await tester.tap(find.text('إنشاء ومشاركة PDF'));
      await tester.pumpAndSettle();

      expect(shareCalls, 1);
      expect(sharedName, 'isghaa-progress-20261219.pdf');
      expect(sharedName, isNot(contains('محمد')));
      // قسم العائلة مغلق افتراضيًا: البايتات المشاركة هي تقرير
      // بلا عائلة حرفيًا، لا مجرد اسم ملف نظيف.
      expect(sharedBytes, expectedPdf(includeFamily: false));
      expect(sharedSubject, 'تقرير تقدم الحفظ والمراجعة — إصغاء');
      expect(sharedOrigin, isNotNull);
      expect(find.text('إنشاء ومشاركة PDF'), findsNothing);
      expect(find.textContaining('اخترت وجهة مشاركة'), findsOneWidget);
      expect(find.textContaining('تأكد من إتمام الإرسال'), findsOneWidget);
    });

    testWidgets('family section enters the shared PDF only after the '
        'explicit toggle', (tester) async {
      Uint8List? sharedBytes;
      await pumpDialog(
        tester,
        sharer:
            ({
              required fileName,
              required bytes,
              required subject,
              sharePositionOrigin,
            }) async {
              sharedBytes = bytes;
              return ProgressShareOutcome.shared;
            },
      );
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إنشاء ومشاركة PDF'));
      await tester.pumpAndSettle();
      expect(sharedBytes, expectedPdf(includeFamily: true));
    });

    testWidgets('dismissed share keeps the dialog open with an Arabic '
        'message, and saving still works as the fallback', (tester) async {
      String? savedName;
      await pumpDialog(
        tester,
        sharer: ({
          required fileName,
          required bytes,
          required subject,
          sharePositionOrigin,
        }) async => ProgressShareOutcome.dismissed,
        saver: (name, bytes) async {
          savedName = name;
          return '/tmp/$name';
        },
      );
      await tester.tap(find.text('إنشاء ومشاركة PDF'));
      await tester.pumpAndSettle();
      expect(find.textContaining('أُلغيت المشاركة'), findsOneWidget);
      expect(find.textContaining('لم يُرسل التقرير'), findsOneWidget);
      expect(find.text('إنشاء ومشاركة PDF'), findsOneWidget);

      await tester.tap(find.text('إنشاء وحفظ PDF'));
      await tester.pumpAndSettle();
      expect(savedName, 'isghaa-progress-20261219.pdf');
      expect(find.textContaining('حُفظ تقرير PDF'), findsOneWidget);
    });

    testWidgets('unconfirmed result is reported as unconfirmed, '
        'not as success or failure', (tester) async {
      await pumpDialog(
        tester,
        sharer: ({
          required fileName,
          required bytes,
          required subject,
          sharePositionOrigin,
        }) async => ProgressShareOutcome.unavailable,
      );
      await tester.tap(find.text('إنشاء ومشاركة PDF'));
      await tester.pumpAndSettle();
      expect(find.textContaining('لم يؤكد ما اخترته'), findsOneWidget);
    });

    testWidgets('share failure shows an Arabic error in the dialog '
        'and leaves both actions usable', (tester) async {
      await pumpDialog(
        tester,
        sharer: ({
          required fileName,
          required bytes,
          required subject,
          sharePositionOrigin,
        }) async => throw StateError('sheet failed'),
      );
      await tester.tap(find.text('إنشاء ومشاركة PDF'));
      await tester.pumpAndSettle();
      expect(find.textContaining('تعذّرت مشاركة ملف PDF'), findsOneWidget);
      expect(find.text('إنشاء ومشاركة PDF'), findsOneWidget);
      expect(find.text('إنشاء وحفظ PDF'), findsOneWidget);
    });

    testWidgets('PDF generation failure never opens the share sheet', (
      tester,
    ) async {
      var shareCalls = 0;
      await pumpDialog(
        tester,
        fontLoader: () async => throw StateError('font missing'),
        sharer:
            ({
              required fileName,
              required bytes,
              required subject,
              sharePositionOrigin,
            }) async {
              shareCalls++;
              return ProgressShareOutcome.shared;
            },
      );
      await tester.tap(find.text('إنشاء ومشاركة PDF'));
      await tester.pumpAndSettle();
      expect(shareCalls, 0);
      expect(find.textContaining('تعذّر إنشاء ملف PDF'), findsOneWidget);
      expect(find.textContaining('لم يُرسل شيء'), findsOneWidget);
    });

    testWidgets('double tap while the sheet is pending shares once', (
      tester,
    ) async {
      var shareCalls = 0;
      final pending = Completer<ProgressShareOutcome>();
      await pumpDialog(
        tester,
        sharer:
            ({
              required fileName,
              required bytes,
              required subject,
              sharePositionOrigin,
            }) {
              shareCalls++;
              return pending.future;
            },
      );
      await tester.tap(find.text('إنشاء ومشاركة PDF'));
      await tester.pump();
      await tester.tap(find.text('إنشاء ومشاركة PDF'), warnIfMissed: false);
      await tester.pump();
      expect(shareCalls, 1);
      pending.complete(ProgressShareOutcome.dismissed);
      await tester.pumpAndSettle();
      expect(find.textContaining('أُلغيت المشاركة'), findsOneWidget);
    });

    testWidgets('dialog cannot be dismissed while a share is pending', (
      tester,
    ) async {
      final pending = Completer<ProgressShareOutcome>();
      await pumpDialog(
        tester,
        sharer: ({
          required fileName,
          required bytes,
          required subject,
          sharePositionOrigin,
        }) => pending.future,
      );
      await tester.tap(find.text('إنشاء ومشاركة PDF'));
      await tester.pump();
      // لمس خارج الحوار أثناء فتح ورقة المشاركة لا يغلقه.
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      expect(find.text('إنشاء ومشاركة PDF'), findsOneWidget);
      pending.complete(ProgressShareOutcome.dismissed);
      await tester.pumpAndSettle();
      expect(find.textContaining('أُلغيت المشاركة'), findsOneWidget);
    });

    testWidgets('English UI: share button, subject, and dismissed '
        'message are English', (tester) async {
      String? sharedSubject;
      await pumpDialog(
        tester,
        language: AppLanguage.en,
        sharer:
            ({
              required fileName,
              required bytes,
              required subject,
              sharePositionOrigin,
            }) async {
              sharedSubject = subject;
              return ProgressShareOutcome.dismissed;
            },
      );
      expect(find.text('Create and share PDF'), findsOneWidget);
      expect(find.textContaining('Privacy notice'), findsOneWidget);
      await tester.tap(find.text('Create and share PDF'));
      await tester.pumpAndSettle();
      expect(sharedSubject, 'Memorization and review progress report — Isghaa');
      expect(find.textContaining('Sharing was canceled'), findsOneWidget);
      expect(find.textContaining('was not sent anywhere'), findsOneWidget);
    });
  });
}
