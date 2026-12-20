import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show ByteData, CachingAssetBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/memory_caches.dart';
import 'package:muaalem_app/mutashabihat.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/translation.dart';
import 'package:muaalem_app/unified_search.dart';

/// إخلاء الكاشات عند ضغط الذاكرة: بعد زيارة كل الأقسام تبقى
/// نسخ محللة ثابتة (قياس منطقي على بيئة التطوير، لا جهاز
/// حقيقي). الإخلاء يجب أن يسقطها كلها دون كسر أي وظيفة:
/// مرجع مفتوح يبقى صالحًا، وإعادة التحميل تعيد بناء نسخة
/// جديدة بنتائج مطابقة.
/// Bundle يقرأ ملفات مصدر الحزم في المستودع: الروايات والأردية
/// غير مضمّنة في التطبيق، وكاش تحميلها يُختبر عبر seam الحقن.
class _FileBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.view(Uint8List.fromList(await File(key).readAsBytes()).buffer);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'release drops every static cache; reload rebuilds identically',
    () async {
      // زيارة كل الأقسام: تحميل كل مصدر وبناء المشتقات (بحث
      // مصحف/معرفة/موحّد) كما يفعل مستخدم تنقّل في التطبيق كله.
      final quran = await QuranData.load();
      final quranHits = quran.search('الحي القيوم').length;
      final knowledge = await KnowledgeData.load();
      final knowledgeHits = knowledge.search('الصلاة').length;
      final tafsir = await TafsirData.load();
      final adhkar = await AdhkarData.load();
      final hadith = await HadithData.load();
      final tajweed = await TajweedData.load();
      final bundle = _FileBundle();
      final riwaya = await RiwayaData.load(Riwaya.warsh, bundle: bundle);
      final translation = await TranslationData.load(
        TranslationEdition.urdu,
        bundle: bundle,
      );
      final mutashabihat = await MutashabihatIndex.load();
      final unified = await UnifiedSearchIndex.load();
      final unifiedHits = unified.search('الحي القيوم').totalMatches;

      // حجم منطقي محتجَز قبل الإخلاء (حروف النصوص المحللة).
      final retainedChars =
          quran.surahs.fold<int>(
            0,
            (sum, s) => sum + s.verses.fold<int>(0, (a, v) => a + v.length),
          ) +
          knowledge.sections.fold<int>(
            0,
            (sum, s) => sum + s.items.fold<int>(0, (a, i) => a + i.text.length),
          ) +
          tafsir.surahTafsir(2).fold<int>(0, (a, v) => a + v.length);
      debugPrint(
        'BENCH retained before release: sampleChars=$retainedChars '
        'unifiedEntries=${unified.entryCount} '
        'unifiedPostings=${unified.postingCount} '
        'mutashabihatPostings=${mutashabihat.postingCount}',
      );
      expect(retainedChars, greaterThan(1000000));

      releaseReconstructibleCaches();

      // المراجع المفتوحة تبقى صالحة بعد الإخلاء.
      expect(quran.surah(2).ayahCount, 286);
      expect(riwaya.surahs.length, 114);
      expect(translation.totalEntries, 6236);
      expect(unified.search('الحي القيوم').totalMatches, unifiedHits);

      // إعادة التحميل تبني نسخًا جديدة (الكاش أُخلي فعلًا)
      // بنتائج مطابقة، فلا وظيفة انكسرت.
      final quran2 = await QuranData.load();
      expect(identical(quran2, quran), isFalse);
      expect(quran2.search('الحي القيوم').length, quranHits);
      // البحث التقريبي يعيد بناء المشتقات المُخلاة كسولًا.
      expect(quran.search('الحي القيوم').length, quranHits);

      final knowledge2 = await KnowledgeData.load();
      expect(identical(knowledge2, knowledge), isFalse);
      expect(knowledge2.search('الصلاة').length, knowledgeHits);
      // نصوص بحث النسخة القديمة أُخليت لكن بحثها يعيد بناءها.
      expect(knowledge.search('الصلاة').length, knowledgeHits);

      expect(identical(await TafsirData.load(), tafsir), isFalse);
      expect(identical(await AdhkarData.load(), adhkar), isFalse);
      expect(identical(await HadithData.load(), hadith), isFalse);
      expect(identical(await TajweedData.load(), tajweed), isFalse);
      expect(
        identical(
          await RiwayaData.load(Riwaya.warsh, bundle: _FileBundle()),
          riwaya,
        ),
        isFalse,
      );
      // حقن bundle يتجاوز كاش الروايات قراءة وكتابة، فلا
      // نسخة محقونة تُحتجز أصلًا لتُخلى (انظر riwayat.dart).
      expect(RiwayaData.cachedCountForTesting, 0);
      expect(
        identical(
          await TranslationData.load(
            TranslationEdition.urdu,
            bundle: _FileBundle(),
          ),
          translation,
        ),
        isFalse,
      );
      expect(TranslationData.cachedCountForTesting, 1);
      expect(identical(await MutashabihatIndex.load(), mutashabihat), isFalse);

      final unified2 = await UnifiedSearchIndex.load();
      expect(identical(unified2, unified), isFalse);
      expect(unified2.entryCount, unified.entryCount);
      expect(unified2.search('الحي القيوم').totalMatches, unifiedHits);
      // إعادة الفتح التالية من الكاش الجديد نفسه.
      expect(identical(await UnifiedSearchIndex.load(), unified2), isTrue);
    },
  );

  test('repeated release is safe', () {
    releaseReconstructibleCaches();
    releaseReconstructibleCaches();
  });
}
