// مراجعة متخصص لطبقة المصحف والبحث والعلامات وآخر موضع:
// إزالة علامة لا تعيد إضافتها، بحث لاتيني/فارسي يجد السورة،
// وبيانات فهرس/تفسير غير متطابقة لا تنهار ولا تُعرض كسليمة.
// نصوص وهمية للاختبار فقط. اختبارات الواجهة في
// mushaf_search_bookmarks_review_test.dart (يستورد main.dart).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/unified_search.dart';

class _FailingStore implements LocalStore {
  _FailingStore(this.state);

  LocalState state;
  bool failSaves = false;

  @override
  Future<LocalState> load() async => LocalState.decode(state.encode());

  @override
  Future<void> save(LocalState next) async {
    if (failSaves) throw StateError('disk full (test)');
    state = LocalState.decode(next.encode());
  }
}

QuranData _miniQuran() => QuranData.parse(
  jsonEncode({
    'surahs': [
      {
        'n': 1,
        'name': 'اسم تجريبي أول',
        'tname': 'Al-Faatiha',
        'ename': 'The Opening',
        'type': 'Meccan',
        'order': 5,
        'verses': ['نص تجريبي أول'],
      },
      {
        'n': 2,
        'name': 'اسم تجريبي ثان',
        'tname': 'Al-Baqara',
        'ename': 'The Cow',
        'type': 'Medinan',
        'order': 87,
        'verses': ['نص تجريبي ثان'],
      },
    ],
    'juzStarts': [
      [1, 1],
    ],
    'pageStarts': [
      [1, 1],
    ],
  }),
);

TafsirData _syntheticTafsir() => TafsirData.parse(
  jsonEncode({
    'source': {
      'title': 'عنوان تجريبي',
      'publisher': 'ناشر تجريبي',
      'source': 'SyntheticEnc',
      'key': 'synthetic_key',
      'version': '9.9',
      'url': 'https://example.invalid/synthetic_key',
      'attribution': 'عنوان تجريبي — SyntheticEnc — 9.9',
    },
    'surahs': [
      for (var n = 1; n <= 114; n++)
        {
          'n': n,
          'verses': [
            for (var v = 1; v <= hafsAyahCounts[n - 1]; v++)
              'تفسير تجريبي $n-$v كلمةمميزة',
          ],
        },
    ],
  }),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('bookmarks: removal is idempotent, never a toggle', () {
    test('removing an absent bookmark does not add it', () async {
      final store = _FailingStore(LocalState());
      final controller = LocalStateController(store);
      const position = AyahPosition(surah: 2, ayah: 255);

      expect(await controller.removeBookmark(position), isFalse);
      expect(controller.isBookmarked(position), isFalse);
      expect(store.state.bookmarks, isEmpty);
    });

    test('removing a present bookmark persists; failure rolls back', () async {
      const position = AyahPosition(surah: 18, ayah: 10);
      final store = _FailingStore(LocalState(bookmarks: {position}));
      final controller = LocalStateController(store);
      await controller.load();

      store.failSaves = true;
      await expectLater(controller.removeBookmark(position), throwsStateError);
      expect(controller.isBookmarked(position), isTrue);

      store.failSaves = false;
      expect(await controller.removeBookmark(position), isTrue);
      expect(controller.isBookmarked(position), isFalse);
      expect(store.state.bookmarks, isEmpty);
      // إزالة ثانية (قائمة قديمة/سطح آخر أزالها) لا تعيدها.
      expect(await controller.removeBookmark(position), isFalse);
      expect(store.state.bookmarks, isEmpty);
    });
  });

  group('corrupt index data is rejected, not displayed as fact', () {
    test('SurahIndex rejects an ayah count shifted from Hafs counts', () {
      final json = {
        'surahs': [
          for (var n = 1; n <= 114; n++)
            {
              'n': n,
              'name': 'اسم تجريبي $n',
              'tname': 'Synthetic $n',
              'ename': 'Synthetic $n',
              'type': 'Meccan',
              'order': n,
              'ayas': n == 1 ? hafsAyahCounts[0] + 1 : hafsAyahCounts[n - 1],
            },
        ],
      };
      expect(() => SurahIndex.parse(jsonEncode(json)), throwsFormatException);
    });

    test('tafsir entries survive a quran dataset shorter than tafsir', () {
      // مصحف مقطوع/مصغر مع تفسير كامل: لا انهيار في بناء الفهرس،
      // ومداخل التفسير خارج المصحف تبقى قابلة للبحث بلا جز/صفحة
      // مختلقة.
      final index = UnifiedSearchIndex.fromData(
        quranData: _miniQuran(),
        tafsirData: _syntheticTafsir(),
      );
      final outcome = index.search(
        'كلمةمميزة',
        sources: {SearchSource.tafsir},
        limit: 5,
      );
      expect(outcome.hits, isNotEmpty);
      expect(outcome.countsBySource[SearchSource.tafsir], 6236);
    });
  });

  group('unified search normalization matches mushaf search', () {
    test('Farsi/Urdu letter forms and high hamza unify', () {
      // ی ک ہ ھ ے كما على لوحات فارسية/أردية، وٴ همزة عالية.
      expect(normalizeSearchText('یك ہدھ ے'), 'يك هده ي');
      expect(normalizeSearchText('شيٴ'), 'شي');
      expect(normalizeSearchText('ٲٳٵ'), 'ااا');
      expect(normalizeSearchText('ٶٷ'), 'وي');
    });

    test('latin transliteration spellings fold like surah search', () {
      expect(normalizeSearchText('Al-Faatiha'), 'al fatiha');
      expect(normalizeSearchText('baqarah'), 'baqara');
      expect(normalizeSearchText('Ar-Rahmaan'), 'ar rahman');
      expect(normalizeSearchText('Yaa-Seen'), 'ya sin');
      // الطيّ على الطرفين: كتابة المستخدم الشائعة تطابق النقحرة.
      final index = UnifiedSearchIndex.fromData(quranData: _miniQuran());
      for (final query in ['fatiha', 'fatihah', 'baqara', 'baqarah', 'cow']) {
        final outcome = index.search(query, sources: {SearchSource.quran});
        expect(outcome.hits, isNotEmpty, reason: query);
        expect(outcome.isApproximate, isFalse, reason: query);
      }
    });

    test('approximate flag describes displayed hits after filtering', () {
      final index = UnifiedSearchIndex.fromEntries([
        SearchEntry(
          source: SearchSource.knowledge,
          ref: 'knowledge:x',
          title: 'عنوان تجريبي',
          location: 'موضع تجريبي',
          displayText: 'نص فيه كلمة الكتاب واضحة',
        ),
      ]);
      // «الكتااب» خطأ إملائي لا مطابقة حرفية له؛ النتيجة التقريبية
      // في المعرفة. العدّ قبل الفلتر يبقى في شريحة المعرفة، لكن
      // العلم يصف المعروض وحده فلا إشعار تقريبي فوق قائمة فارغة؛
      // وبلا فلتر يظهر العلم مع النتيجة نفسها.
      final outcome = index.search('الكتااب', sources: {SearchSource.quran});
      expect(outcome.hits, isEmpty);
      expect(outcome.countsBySource[SearchSource.knowledge], 1);
      expect(outcome.isApproximate, isFalse);
      final unfiltered = index.search('الكتااب');
      expect(unfiltered.hits, isNotEmpty);
      expect(unfiltered.isApproximate, isTrue);
    });
  });
}
