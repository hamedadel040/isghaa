import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/audio_library.dart';

void main() {
  group('size estimates', () {
    test('a full mushaf is ~216MB streamed, ~576MB as legacy MP3', () {
      expect(fullMushafBytes(AudioTier.opusStream), 216000000);
      expect(fullMushafBytes(AudioTier.opusDownload), 288000000);
      expect(fullMushafBytes(AudioTier.mp3Legacy), 576000000);
    });

    test('one juz (~40 min) and one ayah clip stay small', () {
      final juz = estimateBytes(
        const Duration(minutes: 40),
        AudioTier.opusStream,
      );
      expect(juz, 7200000); // 7.2 MB
      final ayah = estimateBytes(
        const Duration(seconds: 10),
        AudioTier.opusStream,
      );
      expect(ayah, 30000); // 30 KB
    });

    test('no reciter audio is ever bundled in the app', () {
      expect(AudioBudget.bundledAudioBytes, 0);
    });
  });

  group('paths', () {
    const reciter = Reciter(
      id: 'example-murattal',
      name: 'قارئ مثال',
      riwaya: 'حفص عن عاصم',
      licenseNote: 'test fixture',
    );

    test('surah and ayah paths are stable and zero-padded', () {
      expect(
        reciter.surahPath(18, AudioTier.opusDownload),
        'audio/example-murattal/32k/surah-018.opus',
      );
      expect(
        reciter.ayahPath(2, 255, AudioTier.opusStream),
        'audio/example-murattal/24k/ayah-002-255.opus',
      );
    });

    test('invalid surah/ayah are rejected', () {
      expect(
        () => reciter.surahPath(0, AudioTier.opusStream),
        throwsArgumentError,
      );
      expect(
        () => reciter.surahPath(115, AudioTier.opusStream),
        throwsArgumentError,
      );
      expect(
        () => reciter.ayahPath(1, 0, AudioTier.opusStream),
        throwsArgumentError,
      );
    });
  });

  group('cache eviction', () {
    CachedAudio file(String path, int mb, int day, {bool pinned = false}) =>
        CachedAudio(
          path: path,
          bytes: mb * 1024 * 1024,
          lastUsed: DateTime(2026, 12, day),
          pinned: pinned,
        );

    test('nothing evicted when under budget', () {
      expect(planEviction([file('a', 50, 1), file('b', 50, 2)]), isEmpty);
    });

    test('evicts least-recently-used streamed cache first', () {
      final files = [
        file('new', 100, 10),
        file('old', 100, 1),
        file('mid', 100, 5),
      ];
      expect(planEviction(files), ['old']);
    });

    test('pinned offline downloads are never auto-evicted', () {
      final files = [
        file('pinned', 250, 1, pinned: true),
        file('streamed', 50, 2),
      ];
      expect(planEviction(files), ['streamed']);
    });
  });

  test('large downloads ask for Wi-Fi, a juz does not', () {
    expect(needsWifiConfirmation(25 * 1024 * 1024), isTrue);
    expect(
      needsWifiConfirmation(
        estimateBytes(const Duration(minutes: 40), AudioTier.opusDownload),
      ),
      isFalse,
    );
  });
}
