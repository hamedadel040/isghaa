import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/audio_library.dart';
import 'package:muaalem_app/reciters.dart';

/// منفذ تنزيل وهمي: لا شبكة ولا ملفات، يبث التقدم على دفعات،
/// ويمكن حقن فشل أو بوابة إيقاف لاختبار الاستئناف.
class FakeDownloadPort implements DownloadPort {
  FakeDownloadPort({
    this.chunkBytes = 1 << 30,
    this.failuresBeforeSuccess = 0,
    this.failAtFraction = 0.5,
    this.gate,
  });

  final int chunkBytes;
  int failuresBeforeSuccess;
  final double failAtFraction;

  /// إن وُجدت، يتوقف البث بعد أول دفعة حتى تُكمل.
  Completer<void>? gate;

  final List<String> requestedPaths = [];
  final List<int> resumePoints = [];
  final List<String> deletedPaths = [];

  @override
  Stream<DownloadProgress> download({
    required String remotePath,
    required int resumeFromBytes,
    required int totalBytes,
  }) async* {
    requestedPaths.add(remotePath);
    resumePoints.add(resumeFromBytes);
    var done = resumeFromBytes;
    var first = true;
    while (done < totalBytes) {
      if (failuresBeforeSuccess > 0 && done >= totalBytes * failAtFraction) {
        failuresBeforeSuccess--;
        throw Exception('انقطع الاتصال (فشل وهمي للاختبار)');
      }
      done = math.min(totalBytes, done + chunkBytes);
      yield DownloadProgress(downloadedBytes: done, totalBytes: totalBytes);
      if (first && gate != null) {
        first = false;
        await gate!.future;
      }
    }
  }

  @override
  Future<void> delete(String remotePath) async {
    deletedPaths.add(remotePath);
  }
}

/// قارئ اختبار مرخّص ومدته صغيرة: ثانية لكل آية، فحجم السورة =
/// عدد آياتها × 3000 بايت عند 24kbps، لحسابات سقف كاش دقيقة.
const testReciter = ReciterProfile(
  id: 'test-murattal',
  name: 'قارئ اختبار',
  style: 'مرتل',
  riwaya: 'حفص عن عاصم',
  licenseStatus: LicenseStatus.verified,
  estimatedMushafDuration: Duration(seconds: totalAyahCount),
);

ReciterDownloadManager managerWith(
  FakeDownloadPort port, {
  int cacheBudgetBytes = AudioBudget.defaultCacheBytes,
  DateTime Function()? clock,
}) => ReciterDownloadManager(
  port: port,
  profiles: const [testReciter],
  cacheBudgetBytes: cacheBudgetBytes,
  clock: clock,
);

void main() {
  group('القراء الثلاثة والأحجام التقديرية', () {
    test('العفاسي والحصري والمنشاوي، كلهم غير مُتحقق من تراخيصهم بعد', () {
      expect(kReciters.map((r) => r.id), [
        'alafasy-murattal',
        'husary-murattal',
        'minshawi-murattal',
      ]);
      expect(kReciters.map((r) => r.name), [
        'مشاري راشد العفاسي',
        'محمود خليل الحصري',
        'محمد صديق المنشاوي',
      ]);
      for (final r in kReciters) {
        expect(r.style, 'مرتل');
        expect(r.riwaya, 'حفص عن عاصم');
        expect(r.licenseStatus, LicenseStatus.unverified);
        expect(r.audioEnabled, isFalse);
        expect(r.toLibraryReciter().licenseNote, contains('غير مُتحقق'));
      }
    });

    test('حزمة المصحف ~216MB عند Opus 24kbps ومجموع السور يقاربها', () {
      for (final r in kReciters) {
        expect(r.estimatedPackageBytes, 216000000);
        expect(formatBytes(r.estimatedPackageBytes), contains('MB'));
        var sum = 0;
        for (var s = 1; s <= 114; s++) {
          sum += r.estimatedSurahBytes(s);
        }
        // فروق تقريب مدة كل سورة لثوانٍ كاملة فقط.
        expect(
          (sum - r.estimatedPackageBytes).abs(),
          lessThan(r.estimatedPackageBytes ~/ 100),
        );
        // البقرة أكبر سورة تقديريًا، والكوثر من الأصغر.
        expect(r.estimatedSurahBytes(2), greaterThan(r.estimatedSurahBytes(1)));
        expect(r.estimatedSurahBytes(108), lessThan(r.estimatedSurahBytes(1)));
      }
    });

    test('أعداد الآيات من المصحف المحلي: 114 سورة مجموعها 6236', () {
      expect(surahAyahCounts.length, 114);
      expect(surahAyahCounts.fold<int>(0, (a, b) => a + b), totalAyahCount);
    });

    test('الإنتاج الحالي: تنزيلات معطلة والمنفذ يرفض صراحة', () async {
      final manager = ReciterDownloadManager.production();
      expect(manager.downloadsEnabled, isFalse);
      expect(manager.profiles.length, 3);
      expect(
        () => manager.downloadSurah('alafasy-murattal', 1),
        throwsA(isA<ReciterAudioUnavailableException>()),
      );
      expect(
        const UnavailableDownloadPort().download(
          remotePath: 'x',
          resumeFromBytes: 0,
          totalBytes: 1,
        ),
        emitsError(isA<ReciterAudioUnavailableException>()),
      );
      manager.dispose();
    });

    test('قارئ غير مرخّص يُرفض حتى لو المدير مفعّلًا', () {
      final manager = ReciterDownloadManager(
        port: FakeDownloadPort(),
        profiles: kReciters,
      );
      expect(
        () => manager.downloadSurah('husary-murattal', 36),
        throwsA(isA<ReciterAudioUnavailableException>()),
      );
      manager.dispose();
    });
  });

  group('تنزيل سورة والتقدم', () {
    test('يكتمل، والحالة والتقدم والإجمالي تتحدث', () async {
      final port = FakeDownloadPort(chunkBytes: 100000);
      final manager = managerWith(port);
      expect(
        manager.surahState('test-murattal', 1).state,
        SurahDownloadState.notDownloaded,
      );

      await manager.downloadSurah('test-murattal', 1);

      final state = manager.surahState('test-murattal', 1);
      expect(state.state, SurahDownloadState.downloaded);
      expect(state.stateLabel, 'منزّلة');
      expect(state.progress, 1);
      expect(state.downloadedBytes, state.totalBytes);
      expect(port.requestedPaths, ['audio/test-murattal/24k/surah-001.opus']);
      expect(port.resumePoints, [0]);
      expect(manager.downloadedSurahCount('test-murattal'), 1);
      expect(manager.storedBytes('test-murattal'), state.totalBytes);
      expect(manager.reciterProgress('test-murattal'), greaterThan(0));
      expect(manager.overallProgress, manager.reciterProgress('test-murattal'));
      manager.dispose();
    });

    test('إيقاف مؤقت يُبقي البايتات والاستئناف يكمل منها', () async {
      final gate = Completer<void>();
      final port = FakeDownloadPort(chunkBytes: 5000, gate: gate);
      final manager = managerWith(port);
      final total = manager.surahState('test-murattal', 1).totalBytes;
      expect(total, 7 * 3000);

      final downloading = manager.downloadSurah('test-murattal', 1);
      await pumpEventQueue();
      var state = manager.surahState('test-murattal', 1);
      expect(state.state, SurahDownloadState.downloading);
      expect(state.downloadedBytes, 5000);
      expect(state.progress, closeTo(5000 / total, 0.001));

      final pausing = manager.pauseSurah('test-murattal', 1);
      gate.complete();
      await pausing;
      await downloading;
      state = manager.surahState('test-murattal', 1);
      expect(state.state, SurahDownloadState.paused);
      expect(state.downloadedBytes, 5000);

      port.gate = null;
      await manager.resumeSurah('test-murattal', 1);
      state = manager.surahState('test-murattal', 1);
      expect(state.state, SurahDownloadState.downloaded);
      expect(port.resumePoints, [0, 5000]);
      manager.dispose();
    });

    test('فشل يُسجَّل في الحالة وإعادة المحاولة تستأنف وتنجح', () async {
      final port = FakeDownloadPort(
        chunkBytes: 5000,
        failuresBeforeSuccess: 1,
        failAtFraction: 0.5,
      );
      final manager = managerWith(port);

      await manager.downloadSurah('test-murattal', 1);
      var state = manager.surahState('test-murattal', 1);
      expect(state.state, SurahDownloadState.failed);
      expect(state.errorMessage, contains('انقطع الاتصال'));
      expect(state.downloadedBytes, greaterThan(0));
      expect(state.attempts, 1);
      final partial = state.downloadedBytes;

      await manager.retrySurah('test-murattal', 1);
      state = manager.surahState('test-murattal', 1);
      expect(state.state, SurahDownloadState.downloaded);
      expect(state.attempts, 2);
      expect(state.errorMessage, isNull);
      expect(port.resumePoints, [0, partial]);
      manager.dispose();
    });
  });

  group('المصحف الكامل والحذف', () {
    test('تنزيل الكل: 114 سورة مثبّتة وتقدم كامل ولا متبقٍّ', () async {
      final port = FakeDownloadPort();
      final manager = managerWith(port);

      await manager.downloadFullMushaf('test-murattal');

      expect(manager.downloadedSurahCount('test-murattal'), 114);
      expect(manager.remainingPackageBytes('test-murattal'), 0);
      expect(manager.reciterProgress('test-murattal'), closeTo(1, 0.01));
      expect(
        manager.surahStates('test-murattal').every((e) => e.pinned),
        isTrue,
      );
      expect(port.requestedPaths.length, 114);
      manager.dispose();
    });

    test('حذف سورة ثم حذف الكل يصفّران الحالة ويحذفان عبر المنفذ', () async {
      final port = FakeDownloadPort();
      final manager = managerWith(port);
      await manager.downloadSurah('test-murattal', 1);
      await manager.downloadSurah('test-murattal', 112);
      manager.setPinned('test-murattal', 1, true);

      // الحذف اليدوي الصريح يمسح حتى المثبّتة.
      await manager.deleteSurah('test-murattal', 1);
      var state = manager.surahState('test-murattal', 1);
      expect(state.state, SurahDownloadState.notDownloaded);
      expect(state.downloadedBytes, 0);
      expect(state.pinned, isFalse);
      expect(port.deletedPaths, ['audio/test-murattal/24k/surah-001.opus']);

      await manager.deleteAll();
      expect(manager.totalStoredBytes, 0);
      expect(manager.downloadedSurahCount('test-murattal'), 0);
      expect(port.deletedPaths.length, 2);
      state = manager.surahState('test-murattal', 112);
      expect(state.state, SurahDownloadState.notDownloaded);
      manager.dispose();
    });
  });

  group('التثبيت وسقف الكاش', () {
    test('سقف الكاش يخلي غير المثبّت الأقدم ويحمي المثبّت', () async {
      var tick = 0;
      final port = FakeDownloadPort();
      // سورة 112: 12000، 113: 15000، 114: 18000 بايت. السقف 30000.
      final manager = managerWith(
        port,
        cacheBudgetBytes: 30000,
        clock: () => DateTime(2026).add(Duration(minutes: tick++)),
      );

      await manager.downloadSurah('test-murattal', 112);
      manager.setPinned('test-murattal', 112, true);
      await manager.downloadSurah('test-murattal', 113);
      expect(manager.totalStoredBytes, 27000);

      // 27000 + 18000 = 45000 فوق السقف: تُخلى 113 غير المثبّتة،
      // وتبقى 112 المثبّتة و114 الجديدة (30000 بالضبط).
      await manager.downloadSurah('test-murattal', 114);
      expect(
        manager.surahState('test-murattal', 112).state,
        SurahDownloadState.downloaded,
      );
      expect(manager.surahState('test-murattal', 112).pinned, isTrue);
      expect(
        manager.surahState('test-murattal', 112).stateLabel,
        'منزّلة ومثبّتة',
      );
      expect(
        manager.surahState('test-murattal', 113).state,
        SurahDownloadState.notDownloaded,
      );
      expect(
        manager.surahState('test-murattal', 114).state,
        SurahDownloadState.downloaded,
      );
      expect(manager.totalStoredBytes, 30000);
      expect(port.deletedPaths, ['audio/test-murattal/24k/surah-113.opus']);
      manager.dispose();
    });

    test('تنبيه Wi-Fi للحزم الكبيرة فقط بعتبة audio_library', () {
      final manager = ReciterDownloadManager.production();
      // حزمة كاملة ~216MB تحتاج تنبيهًا، وسورة صغيرة لا.
      expect(
        manager.needsWifiWarning(
          manager.remainingPackageBytes('alafasy-murattal'),
        ),
        isTrue,
      );
      expect(manager.needsWifiWarning(1024 * 1024), isFalse);
      manager.dispose();
    });
  });

  group('تسلسل الحالة', () {
    test('حفظ واستعادة: منزّلة مثبّتة وجزئية، والجاري يعود متوقفًا', () async {
      final port = FakeDownloadPort();
      final manager = managerWith(port);
      await manager.downloadSurah('test-murattal', 1);
      manager.setPinned('test-murattal', 1, true);

      final json = manager.toJson()
        ..add({
          'reciterId': 'test-murattal',
          'surah': 2,
          'state': 'downloading',
          'downloadedBytes': 12345,
          'totalBytes': 286 * 3000,
          'pinned': false,
          'attempts': 1,
          'lastUsed': null,
        });

      final restored = managerWith(FakeDownloadPort())..restore(json);
      final s1 = restored.surahState('test-murattal', 1);
      expect(s1.state, SurahDownloadState.downloaded);
      expect(s1.pinned, isTrue);
      final s2 = restored.surahState('test-murattal', 2);
      expect(s2.state, SurahDownloadState.paused);
      expect(s2.downloadedBytes, 12345);
      manager.dispose();
      restored.dispose();
    });
  });
}
