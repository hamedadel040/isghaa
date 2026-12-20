import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('state survives encode/decode round trip', () {
    final state = LocalState(
      lastPosition: const AyahPosition(surah: 18, ayah: 8),
      bookmarks: {
        const AyahPosition(surah: 2, ayah: 255),
        const AyahPosition(surah: 112, ayah: 1),
      },
      memorized: {const AyahPosition(surah: 1, ayah: 1)},
    );
    final restored = LocalState.decode(state.encode());
    expect(restored.lastPosition, const AyahPosition(surah: 18, ayah: 8));
    expect(restored.bookmarks, state.bookmarks);
    expect(restored.memorized, state.memorized);
    expect(restored.sortedBookmarks.first.surah, 2);
  });

  test('corrupt data decodes to empty state, never throws', () {
    expect(LocalState.decode('not json').lastPosition, isNull);
    expect(LocalState.decode(null).bookmarks, isEmpty);
    expect(LocalState.decode('{"bookmarks":["x","999:1"]}').bookmarks, isEmpty);
  });

  test(
    'controller saves and restores position, bookmarks, memorized',
    () async {
      final store = MemoryLocalStore();
      final controller = LocalStateController(store);
      await controller.setLastPosition(const AyahPosition(surah: 36, ayah: 58));
      expect(
        await controller.toggleBookmark(
          const AyahPosition(surah: 2, ayah: 255),
        ),
        isTrue,
      );
      expect(
        await controller.toggleMemorized(
          const AyahPosition(surah: 112, ayah: 1),
        ),
        isTrue,
      );
      expect(store.saveCount, 3);

      // A fresh controller over the same store = app restart.
      final restarted = LocalStateController(store);
      final state = await restarted.load();
      expect(state.lastPosition, const AyahPosition(surah: 36, ayah: 58));
      expect(
        restarted.isBookmarked(const AyahPosition(surah: 2, ayah: 255)),
        isTrue,
      );
      expect(
        restarted.isMemorized(const AyahPosition(surah: 112, ayah: 1)),
        isTrue,
      );

      // Toggling again removes.
      expect(
        await restarted.toggleBookmark(const AyahPosition(surah: 2, ayah: 255)),
        isFalse,
      );
      expect(
        restarted.isBookmarked(const AyahPosition(surah: 2, ayah: 255)),
        isFalse,
      );
    },
  );

  test('shared_preferences store persists across instances', () async {
    SharedPreferences.setMockInitialValues({});
    final first = LocalStateController(SharedPrefsLocalStore());
    await first.setLastPosition(const AyahPosition(surah: 18, ayah: 1));
    await first.toggleBookmark(const AyahPosition(surah: 18, ayah: 10));

    final second = LocalStateController(SharedPrefsLocalStore());
    final state = await second.load();
    expect(state.lastPosition, const AyahPosition(surah: 18, ayah: 1));
    expect(state.bookmarks, {const AyahPosition(surah: 18, ayah: 10)});
  });

  test('juz starts cover 30 ajza with known boundaries', () {
    final raw = File('assets/quran/quran.json').readAsStringSync();
    final data = QuranData.parse(raw);
    expect(data.juzCount, 30);
    expect(data.juzStart(1), (1, 1)); // Al-Fatiha 1
    expect(data.juzStart(2), (2, 142)); // Al-Baqarah 142
    expect(data.juzStart(30), (78, 1)); // An-Naba 1
    for (var juz = 1; juz <= 30; juz++) {
      final (surah, ayah) = data.juzStart(juz);
      expect(data.juzOf(surah, ayah), juz, reason: 'juz $juz start');
      expect(ayah, lessThanOrEqualTo(data.surah(surah).ayahCount));
    }
  });

  test('reloadFromStore drops wiped progress instead of reviving it', () async {
    final store = MemoryLocalStore();
    final controller = LocalStateController(store);
    await controller.toggleMemorized(const AyahPosition(surah: 1, ayah: 1));
    await controller.setLastPosition(const AyahPosition(surah: 36, ayah: 58));
    expect(controller.state.memorized, isNotEmpty);
    // حذف شامل/استعادة من الإعدادات يستبدل المخزن تحت المتحكم الحي.
    await store.save(LocalState());
    final reloaded = await controller.reloadFromStore();
    expect(reloaded.memorized, isEmpty);
    expect(reloaded.lastPosition, isNull);
    // أول تبديل تالٍ لا يُبعث التقدم الممسوح.
    await controller.toggleBookmark(const AyahPosition(surah: 2, ayah: 255));
    final persisted = await store.load();
    expect(persisted.memorized, isEmpty);
    expect(persisted.bookmarks, {const AyahPosition(surah: 2, ayah: 255)});
  });

  test('reloadFromStore picks up restored progress', () async {
    final store = MemoryLocalStore();
    final controller = LocalStateController(store);
    await controller.load();
    await store.save(
      LocalState(memorized: {const AyahPosition(surah: 112, ayah: 1)}),
    );
    final reloaded = await controller.reloadFromStore();
    expect(reloaded.memorized, {const AyahPosition(surah: 112, ayah: 1)});
  });
}
