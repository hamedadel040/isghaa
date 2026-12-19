import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show CachingAssetBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/translation.dart';

/// Bundle وهمي يقرأ من ملفات المشروع نفسها ويعدّ مرات القراءة
/// الفعلية، مع سلوك الكاش الحقيقي من [CachingAssetBundle]:
/// loadString يحتفظ بالنص حتى يُخلى بـevict.
class CountingFileBundle extends CachingAssetBundle {
  final Map<String, int> reads = {};

  @override
  Future<ByteData> load(String key) async {
    reads[key] = (reads[key] ?? 0) + 1;
    final bytes = await File(key).readAsBytes();
    return ByteData.view(Uint8List.fromList(bytes).buffer);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    RiwayaData.clearCacheForTesting();
    TranslationData.clearCacheForTesting();
    TafsirData.clearCacheForTesting();
  });

  test('riwayat: lazy per-riwaya load, bounded cache of one', () async {
    final bundle = CountingFileBundle();

    // لا شيء يُقرأ قبل الطلب، وطلب ورش يقرأ ورش فقط.
    expect(bundle.reads, isEmpty);
    final warsh = await RiwayaData.load(Riwaya.warsh, bundle: bundle);
    expect(warsh.surahs.length, 114);
    expect(bundle.reads, {Riwaya.warsh.assetPath: 1});
    expect(RiwayaData.cachedCountForTesting, 1);

    // إعادة الطلب نفسه من الكاش المحلَّل: بلا قراءة جديدة.
    final again = await RiwayaData.load(Riwaya.warsh, bundle: bundle);
    expect(identical(again, warsh), isTrue);
    expect(bundle.reads[Riwaya.warsh.assetPath], 1);

    // النص الخام أُخلي من كاش الـbundle بعد التحليل: loadString
    // مباشرة يعيد القراءة من الملف بدل إرجاع نسخة محفوظة.
    await bundle.loadString(Riwaya.warsh.assetPath);
    expect(bundle.reads[Riwaya.warsh.assetPath], 2);
    bundle.evict(Riwaya.warsh.assetPath);

    // فتح رواية أخرى يُخلي السابقة من كاش المحلَّل (حدّ واحد)،
    // فلا تتراكم الروايات الثلاث (~4.49MB خامًا) في الذاكرة.
    final qaloon = await RiwayaData.load(Riwaya.qaloon, bundle: bundle);
    expect(qaloon.surahs.length, 114);
    expect(RiwayaData.cachedCountForTesting, 1);
    expect(bundle.reads[Riwaya.qaloon.assetPath], 1);
    // مرجع الصفحة المفتوحة لورش يبقى صالحًا رغم الإخلاء.
    expect(warsh.surahs.first.verses, isNotEmpty);

    // إعادة فتح ورش بعد إخلائه تعيد قراءته وتحليله بنجاح.
    final reloaded = await RiwayaData.load(Riwaya.warsh, bundle: bundle);
    expect(reloaded.surahs.length, 114);
    expect(bundle.reads[Riwaya.warsh.assetPath], 3);
    expect(RiwayaData.cachedCountForTesting, 1);
  });

  test('translations: lazy per-edition load, bounded cache of one', () async {
    final bundle = CountingFileBundle();

    expect(bundle.reads, isEmpty);
    final english = await TranslationData.load(
      TranslationEdition.english,
      bundle: bundle,
    );
    expect(english.totalEntries, 6236);
    expect(bundle.reads, {TranslationEdition.english.assetPath: 1});
    expect(TranslationData.cachedCountForTesting, 1);

    final again = await TranslationData.load(
      TranslationEdition.english,
      bundle: bundle,
    );
    expect(identical(again, english), isTrue);
    expect(bundle.reads[TranslationEdition.english.assetPath], 1);

    // الخام مُخلى من كاش الـbundle.
    await bundle.loadString(TranslationEdition.english.assetPath);
    expect(bundle.reads[TranslationEdition.english.assetPath], 2);
    bundle.evict(TranslationEdition.english.assetPath);

    final turkish = await TranslationData.load(
      TranslationEdition.turkish,
      bundle: bundle,
    );
    expect(turkish.totalEntries, 6236);
    expect(TranslationData.cachedCountForTesting, 1);

    final reloaded = await TranslationData.load(
      TranslationEdition.english,
      bundle: bundle,
    );
    expect(reloaded.totalEntries, 6236);
    expect(bundle.reads[TranslationEdition.english.assetPath], 3);
    expect(TranslationData.cachedCountForTesting, 1);
  });

  test('tafsir: raw string evicted after parse, parsed cache reused', () async {
    final bundle = CountingFileBundle();
    final data = await TafsirData.load(bundle: bundle);
    expect(data.surahCount, 114);
    expect(bundle.reads, {tafsirAssetPath: 1});

    final again = await TafsirData.load(bundle: bundle);
    expect(identical(again, data), isTrue);
    expect(bundle.reads[tafsirAssetPath], 1);

    // لو بقي الخام (2.53MB) في كاش الـbundle لما أُعيدت قراءته.
    await bundle.loadString(tafsirAssetPath);
    expect(bundle.reads[tafsirAssetPath], 2);
  });

  test('startup asset is a tiny fraction of bundled JSON', () {
    // شاشة البدء تقرأ فهرس السور فقط؛ الباقي كسول عند فتح قسمه.
    const bundledJson = [
      'assets/quran/quran.json',
      'assets/quran/surah_index.json',
      'assets/adhkar/adhkar.json',
      'assets/hadith/hadith.json',
      'assets/tafsir/tafsir_muyassar.json',
      'assets/tajweed/tajweed.json',
      'assets/knowledge/knowledge.json',
      'assets/riwayat/warsh.json',
      'assets/riwayat/qaloon.json',
      'assets/riwayat/doori.json',
      'assets/translation/english_rwwad.json',
      'assets/translation/indonesian_affairs.json',
      'assets/translation/turkish_rwwad.json',
      'assets/translation/urdu_junagarhi.json',
      'assets/translation/bengali_rwwad.json',
      'assets/translation/french_rashid.json',
      'assets/translation/spanish_garcia.json',
      'assets/translation/chinese_suliman.json',
      'assets/translation/japanese_saeedsato.json',
      'assets/translation/russian_rwwad.json',
      'assets/translation/portuguese_nasr.json',
    ];
    final total = bundledJson.fold<int>(
      0,
      (sum, path) => sum + File(path).lengthSync(),
    );
    final startup = File('assets/quran/surah_index.json').lengthSync();
    // أرقام مقاسة 2026-12-19: بدء 12,651 من مجموع 26,118,420 (~0.05%).
    expect(startup, lessThan(total ~/ 100));
  });
}
