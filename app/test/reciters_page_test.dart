import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/audio_library.dart';
import 'package:muaalem_app/reciters.dart';
import 'package:muaalem_app/reciters_page.dart';

/// منفذ وهمي فوري لاختبارات الواجهة: لا شبكة ولا ملفات.
class InstantFakePort implements DownloadPort {
  final List<String> deletedPaths = [];

  @override
  Stream<DownloadProgress> download({
    required String remotePath,
    required int resumeFromBytes,
    required int totalBytes,
  }) async* {
    yield DownloadProgress(downloadedBytes: totalBytes, totalBytes: totalBytes);
  }

  @override
  Future<void> delete(String remotePath) async => deletedPaths.add(remotePath);
}

const verifiedReciter = ReciterProfile(
  id: 'alafasy-murattal',
  name: 'مشاري راشد العفاسي',
  style: 'مرتل',
  riwaya: 'حفص عن عاصم',
  licenseStatus: LicenseStatus.verified,
);

final fakeNames = List<String>.generate(114, (i) => 'سورة ${i + 1}');

Widget wrap(Widget child) => MaterialApp(home: child);

void main() {
  testWidgets('القائمة: القراء الثلاثة وحجم الحزمة ورسالة التحقق', (
    tester,
  ) async {
    final manager = ReciterDownloadManager.production();
    await tester.pumpWidget(wrap(RecitersPage(manager: manager)));

    expect(find.text('مكتبة القراء'), findsOneWidget);
    expect(find.text('مشاري راشد العفاسي'), findsOneWidget);
    expect(find.text('محمود خليل الحصري'), findsOneWidget);
    expect(
      find.textContaining(
        '~${formatBytes(kReciters.first.estimatedPackageBytes)}',
      ),
      findsWidgets,
    );
    // رسالة التعطيل + زر السور المعطّل في كل بطاقة: الصدق متكرر لا مخفي.
    expect(find.textContaining('غير مفعّلة بعد'), findsWidgets);
    expect(find.textContaining('تنزيل اختياري'), findsNothing);
    expect(
      find.textContaining('التحقق من مصادر تسجيلات القراء'),
      findsOneWidget,
    );
    // المنشاوي قد يكون أسفل الشاشة في القائمة القابلة للتمرير.
    await tester.scrollUntilVisible(find.text('محمد صديق المنشاوي'), 200);
    expect(find.text('محمد صديق المنشاوي'), findsOneWidget);
    manager.dispose();
  });

  testWidgets('قبل التحقق: أزرار التنزيل معطلة ولا روابط وهمية', (
    tester,
  ) async {
    final manager = ReciterDownloadManager.production();
    await tester.pumpWidget(
      wrap(
        ReciterDetailPage(
          manager: manager,
          profile: kReciters.first,
          surahNames: fakeNames,
        ),
      ),
    );

    expect(find.textContaining('غير مفعّلة بعد'), findsOneWidget);
    final downloadAll = tester.widget<FilledButton>(
      find.ancestor(
        of: find.textContaining('تنزيل المصحف كاملًا'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(downloadAll.onPressed, isNull);
    final surahDownload = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('تنزيل السورة').first,
        matching: find.byType(IconButton),
      ),
    );
    expect(surahDownload.onPressed, isNull);
    expect(find.text('استماع بالبث — بعد التحقق'), findsOneWidget);
    manager.dispose();
  });

  testWidgets('تنزيل المصحف كاملًا يطلب تأكيد Wi-Fi أولًا', (tester) async {
    final manager = ReciterDownloadManager(
      port: InstantFakePort(),
      profiles: const [verifiedReciter],
    );
    await tester.pumpWidget(
      wrap(
        ReciterDetailPage(
          manager: manager,
          profile: verifiedReciter,
          surahNames: fakeNames,
        ),
      ),
    );

    await tester.tap(
      find.ancestor(
        of: find.textContaining('تنزيل المصحف كاملًا (~'),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('تنزيل كبير — يُفضّل Wi-Fi'), findsOneWidget);
    expect(find.textContaining('Wi-Fi'), findsWidgets);

    // الإلغاء لا ينزّل شيئًا.
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(manager.downloadedSurahCount(verifiedReciter.id), 0);

    // التأكيد ينزّل الكل عبر المنفذ الوهمي ويثبّته.
    await tester.tap(
      find.ancestor(
        of: find.textContaining('تنزيل المصحف كاملًا (~'),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('تنزيل الآن'));
    await tester.pumpAndSettle();
    expect(manager.downloadedSurahCount(verifiedReciter.id), 114);
    expect(find.textContaining('منزّلة ١١٤ من ١١٤ سورة'), findsOneWidget);
    expect(find.text('المصحف منزّل كاملًا'), findsOneWidget);
    manager.dispose();
  });

  testWidgets('تنزيل سورة منفردة ثم تثبيتها ثم حذفها من الواجهة', (
    tester,
  ) async {
    final port = InstantFakePort();
    final manager = ReciterDownloadManager(
      port: port,
      profiles: const [verifiedReciter],
    );
    await tester.pumpWidget(
      wrap(
        ReciterDetailPage(
          manager: manager,
          profile: verifiedReciter,
          surahNames: fakeNames,
        ),
      ),
    );

    await tester.tap(find.byTooltip('تنزيل السورة').first);
    await tester.pumpAndSettle();
    expect(
      manager.surahState(verifiedReciter.id, 1).state,
      SurahDownloadState.downloaded,
    );
    expect(find.textContaining('منزّلة •'), findsWidgets);

    await tester.tap(find.byTooltip('تثبيت ضد الحذف التلقائي').first);
    await tester.pumpAndSettle();
    expect(manager.surahState(verifiedReciter.id, 1).pinned, isTrue);
    expect(find.textContaining('منزّلة ومثبّتة'), findsWidgets);

    await tester.tap(find.byTooltip('حذف من الجهاز').first);
    await tester.pumpAndSettle();
    expect(
      manager.surahState(verifiedReciter.id, 1).state,
      SurahDownloadState.notDownloaded,
    );
    expect(port.deletedPaths, ['audio/alafasy-murattal/24k/surah-001.opus']);
    manager.dispose();
  });
}
