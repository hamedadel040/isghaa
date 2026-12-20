/// Size policy for the reciters' audio library.
///
/// The rule this module enforces: **no reciter audio ships inside the app**.
/// A full murattal mushaf is roughly 20 hours per reciter, so bundling even
/// one reciter would add hundreds of megabytes. Instead audio is streamed
/// from object storage + CDN, cached under a hard budget, and downloaded
/// explicitly (per surah or juz) only when the user asks for offline use.
///
/// Everything here is pure logic (sizes, paths, eviction planning) so it can
/// be unit-tested without a network, a player, or a filesystem. The player
/// and download manager plug into these decisions later.
library;

/// Audio quality tiers, in kilobits per second.
///
/// Opus at 24 kbps is transparent enough for a single human voice and is
/// the streaming default; 32 kbps is the offline-download tier for users who
/// want a little more headroom. MP3 tiers exist only for sources that cannot
/// be re-encoded yet.
enum AudioTier {
  opusStream(24, 'opus'),
  opusDownload(32, 'opus'),
  mp3Legacy(64, 'mp3');

  const AudioTier(this.kbps, this.extension);

  final int kbps;
  final String extension;
}

/// Hard size budgets. These are defaults the user can change in settings;
/// they exist so the app can never silently eat a phone's storage.
abstract final class AudioBudget {
  /// Reciter audio bundled in the app package: zero, always.
  static const int bundledAudioBytes = 0;

  /// Default cap for streamed-audio cache (evictable, LRU).
  static const int defaultCacheBytes = 200 * 1024 * 1024;

  /// Downloads larger than this ask for Wi-Fi (or explicit confirmation).
  static const int wifiOnlyAboveBytes = 20 * 1024 * 1024;

  /// Approximate duration of one full murattal mushaf, for estimates only.
  static const Duration fullMushafDuration = Duration(hours: 20);
}

/// Estimated encoded size of [duration] of audio at [tier].
int estimateBytes(Duration duration, AudioTier tier) {
  if (duration.isNegative) {
    throw ArgumentError.value(duration, 'duration', 'must not be negative');
  }
  // Microseconds, not inSeconds: a sub-second clip estimated
  // as 0 bytes, so cache/download accounting saw it as free.
  final bits = duration.inMicroseconds * tier.kbps * 1000 / 1000000;
  return (bits / 8).ceil();
}

/// Estimated size of one reciter's complete mushaf at [tier].
int fullMushafBytes(AudioTier tier) =>
    estimateBytes(AudioBudget.fullMushafDuration, tier);

/// Human-readable size, e.g. `216 MB`, `7.2 MB`, `30 KB`.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  // Promote when rounding would print 1024 of the smaller unit
  // (1 MiB - 1 byte showed as "1024 KB", 1 GiB - 1 as "1024 MB").
  final kb = bytes / 1024;
  if (kb < 1023.5) return '${kb.toStringAsFixed(0)} KB';
  final mb = bytes / (1024 * 1024);
  if (mb < 1023.5) {
    return '${mb >= 100 ? mb.toStringAsFixed(0) : mb.toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// One reciter in the remote library manifest.
///
/// [licenseNote] is required, not optional: a reciter is only added when the
/// source recording's terms allow redistribution/streaming, and the note
/// records where that permission comes from.
class Reciter {
  const Reciter({
    required this.id,
    required this.name,
    required this.riwaya,
    required this.licenseNote,
  });

  /// Stable slug used in storage paths, e.g. `minshawi-murattal`.
  final String id;
  final String name;

  /// Riwaya of the recording, e.g. `حفص عن عاصم`.
  final String riwaya;
  final String licenseNote;

  /// CDN path for a whole-surah file. Surahs are the download unit;
  /// ayah clips (below) are the streaming unit for tasmee'.
  String surahPath(int surah, AudioTier tier) {
    _checkSurah(surah);
    return 'audio/$id/${tier.kbps}k/surah-${surah.toString().padLeft(3, '0')}'
        '.${tier.extension}';
  }

  /// CDN path for a single-ayah clip — a few tens of KB, cached freely.
  String ayahPath(int surah, int ayah, AudioTier tier) {
    _checkSurah(surah);
    if (ayah < 1) throw ArgumentError.value(ayah, 'ayah', 'must be >= 1');
    return 'audio/$id/${tier.kbps}k/ayah-'
        '${surah.toString().padLeft(3, '0')}-'
        '${ayah.toString().padLeft(3, '0')}.${tier.extension}';
  }

  static void _checkSurah(int surah) {
    if (surah < 1 || surah > 114) {
      throw ArgumentError.value(surah, 'surah', 'must be 1..114');
    }
  }
}

/// A file currently on the device, for cache accounting.
class CachedAudio {
  const CachedAudio({
    required this.path,
    required this.bytes,
    required this.lastUsed,
    required this.pinned,
  });

  final String path;
  final int bytes;
  final DateTime lastUsed;

  /// Pinned = explicitly downloaded by the user for offline use.
  /// Pinned files are never evicted automatically; only streamed cache is.
  final bool pinned;
}

/// Plans which cached files to evict so total cache fits [budgetBytes].
///
/// Evicts least-recently-used unpinned files first. Returns the paths to
/// delete; an empty list means everything already fits. If pinned downloads
/// alone exceed the budget, they are kept and the overage is the user's
/// explicit choice — the plan simply evicts all unpinned cache.
List<String> planEviction(
  List<CachedAudio> files, {
  int budgetBytes = AudioBudget.defaultCacheBytes,
}) {
  var total = files.fold<int>(0, (sum, f) => sum + f.bytes);
  if (total <= budgetBytes) return const [];

  final evictable = files.where((f) => !f.pinned).toList()
    ..sort((a, b) => a.lastUsed.compareTo(b.lastUsed));

  final evict = <String>[];
  for (final file in evictable) {
    if (total <= budgetBytes) break;
    evict.add(file.path);
    total -= file.bytes;
  }
  return evict;
}

/// Whether a download of [bytes] should wait for Wi-Fi / confirmation.
bool needsWifiConfirmation(int bytes) => bytes > AudioBudget.wifiOnlyAboveBytes;
