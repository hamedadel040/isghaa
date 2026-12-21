import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/mushaf_pages.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/riwayat_page.dart';

// متانة طبقة المصحف: علامات مرجعية، بحث، تبديل روايات.
// نصوص وهمية قصيرة للاختبار فقط حيث يلزم مصحف مصغر.

QuranData fakeQuran() => QuranData.parse(
  jsonEncode({
    'surahs': [
      {
        'n': 1,
        'name': 'الفاتحة',
        'tname': 'Al-Faatiha',
        'ename': 'The Opening',
        'type': 'Meccan',
        'order': 5,
        'verses': ['نص أول للاختبار', 'نص ثان للاختبار'],
      },
      {
        'n': 2,
        'name': 'البقرة',
        'tname': 'Al-Baqara',
        'ename': 'The Cow',
        'type': 'Medinan',
        'order': 87,
        'verses': ['نص ثالث للاختبار'],
      },
    ],
    'juzStarts': [
      [1, 1],
    ],
    'pageStarts': [
      [1, 1],
      [2, 1],
    ],
  }),
);

Map<String, dynamic> fakeQuranJson() => jsonDecode(
  jsonEncode({
    'surahs': [
      {
        'n': 1,
        'name': 'الفاتحة',
        'tname': 'Al-Faatiha',
        'ename': 'The Opening',
        'type': 'Meccan',
        'order': 5,
        'verses': ['نص أول', 'نص ثان'],
      },
    ],
    'juzStarts': [
      [1, 1],
    ],
    'pageStarts': [
      [1, 1],
    ],
  }),
) as Map<String, dynamic>;

class _CountingStore implements LocalStore {
  _CountingStore(this.state);

  LocalState state;
  int loads = 0;
  Completer<void>? gate;

  @override
  Future<LocalState> load() async {
    loads++;
    await gate?.future;
    return LocalState.decode(state.encode());
  }

  @override
  Future<void> save(LocalState next) async {
    state = LocalState.decode(next.encode());
  }
}

class _FailingStore implements LocalStore {
  LocalState state = LocalState();
  bool failSaves = false;

  @override
  Future<LocalState> load() async => LocalState.decode(state.encode());

  @override
  Future<void> save(LocalState next) async {
    if (failSaves) throw StateError('disk full (test)');
    state = LocalState.decode(next.encode());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mushaf search robustness', () {
    test('non-positive limit returns no results, never one', () {
      final data = fakeQuran();
      expect(data.search('نص', limit: 0), isEmpty);
      expect(data.search('نص', limit: -3), isEmpty);
      expect(data.searchDetailed('نص', limit: 0).results, isEmpty);
    });

    test('symbol-only surah query matches nothing, not every surah', () {
      final data = fakeQuran();
      expect(data.searchSurahs('---'), isEmpty);
      expect(data.searchSurahs('ًً'), isEmpty);
      expect(data.searchSurahs(''), hasLength(2));
      expect(data.searchSurahs('   '), hasLength(2));
    });

    test('surah search: prefix, latin spellings, english, arabic digits', () {
      final data = fakeQuran();
      expect(data.searchSurahs('سورة البقرة').map((s) => s.number), [2]);
      expect(data.searchSurahs('fatiha').map((s) => s.number), [1]);
      expect(data.searchSurahs('baqarah').map((s) => s.number), [2]);
      expect(data.searchSurahs('cow').map((s) => s.number), [2]);
      expect(data.searchSurahs('٢').map((s) => s.number), [2]);
      expect(data.searchSurahs('2').map((s) => s.number), [2]);
    });

    test('surah search: «سورة»/surah prefix with number or latin name', () {
      final data = fakeQuran();
      // صيغة طبيعية يكتبها المستخدم: كلمة «سورة» ثم الرقم، بأي أرقام.
      expect(data.searchSurahs('سورة ٢').map((s) => s.number), [2]);
      expect(data.searchSurahs('سورة 2').map((s) => s.number), [2]);
      expect(data.searchSurahs('surah 2').map((s) => s.number), [2]);
      expect(data.searchSurahs('Surah Al-Baqara').map((s) => s.number), [2]);
      expect(data.searchSurahs('sura fatiha').map((s) => s.number), [1]);
      // اسم ورقم معًا: كلاهما يجب أن يطابق، لا تجاهل صامت لأحدهما.
      expect(data.searchSurahs('البقرة ٢').map((s) => s.number), [2]);
      expect(data.searchSurahs('al-baqara 2').map((s) => s.number), [2]);
      expect(data.searchSurahs('البقرة ١'), isEmpty);
      expect(data.searchSurahs('al-baqara 1'), isEmpty);
    });

    test('normalize strips maddah/hamza marks and unifies farsi letters', () {
      expect(normalizeArabic('السَّمَآء'), 'السماء');
      expect(normalizeArabic('ٱقْرَأْ'), 'اقرا');
      // ي/ك فارسيتان من لوحات مفاتيح أخرى.
      expect(normalizeArabic('یوم کبیر'), 'يوم كبير');
    });

    test('truncated flag tells the UI more results exist', () {
      final data = fakeQuran();
      final limited = data.searchDetailed('نص', limit: 2);
      expect(limited.results, hasLength(2));
      expect(limited.truncated, isTrue);
      final full = data.searchDetailed('نص', limit: 50);
      expect(full.results, hasLength(3));
      expect(full.truncated, isFalse);
    });

    test('explicit ayah reference finds exactly that ayah', () {
      final data = fakeQuran();
      // صيغة المرجع المعتادة لا توجد في نص آية، فكانت تعود
      // «لا نتائج» رغم أنها أدق ما يكتبه الباحث عن آية بعينها.
      for (final query in ['1:2', '١:٢', '1/2', ' 1 : 2 ']) {
        final outcome = data.searchDetailed(query);
        expect(outcome.results, hasLength(1), reason: query);
        expect(outcome.results.single.surah.number, 1, reason: query);
        expect(outcome.results.single.ayah, 2, reason: query);
        expect(outcome.approximate, isFalse, reason: query);
        expect(outcome.truncated, isFalse, reason: query);
      }
      expect(data.search('٢:١').single.surah.number, 2);
      // مرجع خارج المصحف أو متضخم: لا نتيجة، لا أقرب آية
      // ولا فيض تحليل.
      for (final query in [
        '2:2',
        '3:1',
        '1:0',
        '0:1',
        '999999999999:1',
        '1:999999999999',
      ]) {
        expect(data.searchDetailed(query).results, isEmpty, reason: query);
      }
      // حدّ غير موجب يبقى لا نتائج حتى للمرجع الصريح.
      expect(data.search('1:2', limit: 0), isEmpty);
    });
  });

  group('corrupt mushaf data', () {
    test('parse rejects non-string verses as FormatException', () {
      final json = fakeQuranJson();
      ((json['surahs'] as List).first as Map)['verses'] = [123];
      expect(() => QuranData.parse(jsonEncode(json)), throwsFormatException);
    });

    test('parse rejects out-of-order surahs and empty verses', () {
      final json = fakeQuranJson();
      ((json['surahs'] as List).first as Map)['n'] = 7;
      expect(() => QuranData.parse(jsonEncode(json)), throwsFormatException);

      final json2 = fakeQuranJson();
      ((json2['surahs'] as List).first as Map)['verses'] = ['  '];
      expect(() => QuranData.parse(jsonEncode(json2)), throwsFormatException);
    });

    test('parse rejects juz/page starts not beginning at 1:1 or repeated', () {
      final json = fakeQuranJson();
      json['juzStarts'] = [
        [1, 2],
      ];
      expect(() => QuranData.parse(jsonEncode(json)), throwsFormatException);

      final json2 = fakeQuranJson();
      json2['pageStarts'] = [
        [1, 1],
        [1, 1],
      ];
      expect(() => QuranData.parse(jsonEncode(json2)), throwsFormatException);

      final json3 = fakeQuranJson();
      json3['pageStarts'] = [
        [1, 1],
        [9, 1],
      ];
      expect(() => QuranData.parse(jsonEncode(json3)), throwsFormatException);
    });

    test('parse rejects unknown surah type and bad revelation order', () {
      // نوع مجهول كان يُقرأ «مدنية» صامتًا، وترتيب نزول خارج
      // ١..١١٤ أو مكرر كان يُعرض كحقيقة.
      final json = fakeQuranJson();
      ((json['surahs'] as List).first as Map)['type'] = 'Unknown';
      expect(() => QuranData.parse(jsonEncode(json)), throwsFormatException);

      for (final order in [0, 115, -1]) {
        final bad = fakeQuranJson();
        ((bad['surahs'] as List).first as Map)['order'] = order;
        expect(
          () => QuranData.parse(jsonEncode(bad)),
          throwsFormatException,
          reason: 'order $order',
        );
      }

      final duplicate = fakeQuranJson();
      final second = Map<String, dynamic>.from(
        (duplicate['surahs'] as List).first as Map,
      )..['n'] = 2;
      (duplicate['surahs'] as List).add(second);
      expect(
        () => QuranData.parse(jsonEncode(duplicate)),
        throwsFormatException,
      );

      // فهرس السور الكامل يرفض التلف نفسه، لا المصحف وحده.
      Map<String, dynamic> indexJson(void Function(Map) mutate) {
        final surahs = [
          for (var n = 1; n <= 114; n++)
            {
              'n': n,
              'name': 'اسم تجريبي $n',
              'tname': 'Synthetic $n',
              'ename': 'Synthetic $n',
              'type': 'Meccan',
              'order': n,
              'ayas': hafsAyahCounts[n - 1],
            },
        ];
        mutate(surahs.first);
        return {'surahs': surahs};
      }

      expect(
        () => SurahIndex.parse(
          jsonEncode(indexJson((s) => s['type'] = 'Unknown')),
        ),
        throwsFormatException,
      );
      expect(
        () => SurahIndex.parse(jsonEncode(indexJson((s) => s['order'] = 2))),
        throwsFormatException,
      );
    });

    test('out-of-range references throw ArgumentError, not wrong answers', () {
      final data = fakeQuran();
      expect(() => data.surah(0), throwsArgumentError);
      expect(() => data.surah(3), throwsArgumentError);
      expect(() => data.juzOf(1, 3), throwsArgumentError);
      expect(() => data.pageOf(0, 1), throwsArgumentError);
      expect(() => data.juzStart(2), throwsArgumentError);
    });
  });

  group('bookmarks robustness', () {
    test('fromKey accepts canonical digits only', () {
      expect(AyahPosition.fromKey('2:255'), isNotNull);
      expect(AyahPosition.fromKey('+2:255'), isNull);
      expect(AyahPosition.fromKey(' 2:255'), isNull);
      expect(AyahPosition.fromKey('0x2:255'), isNull);
      expect(AyahPosition.fromKey('2: 255'), isNull);
    });

    test('LocalState drops impossible positions at construction', () {
      final state = LocalState(
        lastPosition: const AyahPosition(surah: 999, ayah: 1),
        bookmarks: {
          const AyahPosition(surah: 1, ayah: 1),
          const AyahPosition(surah: 2, ayah: 999),
        },
        memorized: {const AyahPosition(surah: 0, ayah: 1)},
      );
      expect(state.lastPosition, isNull);
      expect(state.sortedBookmarks, [const AyahPosition(surah: 1, ayah: 1)]);
      expect(state.memorized, isEmpty);
      expect(state.memorizedFraction, 0);
    });

    test('controller ignores impossible positions', () async {
      final controller = LocalStateController(MemoryLocalStore());
      expect(
        await controller.toggleBookmark(
          const AyahPosition(surah: 114, ayah: 7),
        ),
        isFalse,
      );
      await controller.setLastPosition(const AyahPosition(surah: 1, ayah: 99));
      expect(controller.state.bookmarks, isEmpty);
      expect(controller.state.lastPosition, isNull);
    });

    test(
      'concurrent load is shared and a toggle during it is not lost',
      () async {
        final store = _CountingStore(
          LocalState(bookmarks: {const AyahPosition(surah: 1, ayah: 1)}),
        );
        store.gate = Completer<void>();
        final controller = LocalStateController(store);
        final first = controller.load();
        final second = controller.load();
        final toggle = controller.toggleBookmark(
          const AyahPosition(surah: 1, ayah: 2),
        );
        store.gate!.complete();
        await Future.wait([first, second, toggle]);
        expect(store.loads, 1);
        expect(controller.state.bookmarks, {
          const AyahPosition(surah: 1, ayah: 1),
          const AyahPosition(surah: 1, ayah: 2),
        });
        expect(store.state.bookmarks, controller.state.bookmarks);
      },
    );

    test('failed save rolls the bookmark back instead of diverging', () async {
      final store = _FailingStore();
      final controller = LocalStateController(store);
      await controller.load();
      store.failSaves = true;
      await expectLater(
        controller.toggleBookmark(const AyahPosition(surah: 36, ayah: 1)),
        throwsStateError,
      );
      expect(
        controller.isBookmarked(const AyahPosition(surah: 36, ayah: 1)),
        isFalse,
      );
      // وبعد زوال الفشل يعمل التبديل عاديًا (الطابور لا يتعطل).
      store.failSaves = false;
      expect(
        await controller.toggleBookmark(const AyahPosition(surah: 36, ayah: 1)),
        isTrue,
      );
      expect(store.state.bookmarks, {const AyahPosition(surah: 36, ayah: 1)});
    });

    test('rapid double toggle ends unbookmarked on disk too', () async {
      final store = _FailingStore();
      final controller = LocalStateController(store);
      const pos = AyahPosition(surah: 18, ayah: 1);
      final a = controller.toggleBookmark(pos);
      final b = controller.toggleBookmark(pos);
      expect(await a, isTrue);
      expect(await b, isFalse);
      expect(controller.state.bookmarks, isEmpty);
      expect(store.state.bookmarks, isEmpty);
    });
  });

  group('riwayat robustness', () {
    RiwayaData loadFromFile(Riwaya riwaya) =>
        RiwayaData.parse(riwaya, File(riwaya.assetPath).readAsStringSync());

    test('parse rejects mismatched font and empty attribution', () {
      final raw = File(Riwaya.warsh.assetPath).readAsStringSync();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      (json['source'] as Map<String, dynamic>)['fontFamily'] = 'OtherFont';
      expect(
        () => RiwayaData.parse(Riwaya.warsh, jsonEncode(json)),
        throwsFormatException,
      );

      final json2 = jsonDecode(raw) as Map<String, dynamic>;
      (json2['source'] as Map<String, dynamic>)['attribution'] = ' ';
      expect(
        () => RiwayaData.parse(Riwaya.warsh, jsonEncode(json2)),
        throwsFormatException,
      );
    });

    test('parse rejects non-string verse as FormatException', () {
      final raw = File(Riwaya.warsh.assetPath).readAsStringSync();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      (((json['surahs'] as List).first as Map)['verses'] as List)[0] = 42;
      expect(
        () => RiwayaData.parse(Riwaya.warsh, jsonEncode(json)),
        throwsFormatException,
      );
    });

    testWidgets('switching riwaya never shows old text under the new name', (
      tester,
    ) async {
      final warsh = loadFromFile(Riwaya.warsh);
      final qaloon = loadFromFile(Riwaya.qaloon);
      final gate = Completer<RiwayaData>();
      await tester.pumpWidget(
        MaterialApp(
          home: RiwayatPage(
            dataLoader: (riwaya) =>
                riwaya == Riwaya.warsh ? Future.value(warsh) : gate.future,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(warsh.ayahText(1, 1)!), findsOneWidget);

      await tester.tap(find.text('قالون عن نافع'));
      await tester.pump();
      // أثناء التحميل: لا نص ورش معروضًا باسم/خط قالون.
      expect(find.text(warsh.ayahText(1, 1)!), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      gate.complete(qaloon);
      await tester.pumpAndSettle();
      expect(find.text(qaloon.ayahText(1, 1)!), findsOneWidget);
    });

    testWidgets('generic load error offers retry that recovers', (
      tester,
    ) async {
      final warsh = loadFromFile(Riwaya.warsh);
      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: RiwayatPage(
            dataLoader: (riwaya) async {
              attempts++;
              if (attempts == 1) throw StateError('corrupt (test)');
              return warsh;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('إعادة المحاولة'), findsOneWidget);
      await tester.tap(find.text('إعادة المحاولة'));
      await tester.pumpAndSettle();
      expect(find.text(warsh.ayahText(1, 1)!), findsOneWidget);
    });
  });

  testWidgets('page reader can bookmark an ayah like the surah reader', (
    tester,
  ) async {
    final controller = LocalStateController(MemoryLocalStore());
    await tester.pumpWidget(
      MaterialApp(
        home: MushafPageReaderPage(
          data: fakeQuran(),
          initialPage: 1,
          bookmarkController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // الصفحة المتصلة بلا أيقونات آيات: ضغط أول آية يفتح
    // الإجراءات، ومنها الإشارة المرجعية.
    expect(find.byIcon(Icons.bookmark_border), findsNothing);
    final textRect = tester.getRect(find.byType(ContinuousAyahText).first);
    await tester.tapAt(textRect.topRight + const Offset(-24, 24));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ayah-action-bookmark')));
    await tester.pumpAndSettle();
    expect(
      controller.isBookmarked(const AyahPosition(surah: 1, ayah: 1)),
      isTrue,
    );
  });

  group('page jump parsing', () {
    test('rejects sign, hex and inner spaces', () {
      expect(parsePageNumber('+5', 604), isNull);
      expect(parsePageNumber('0x10', 604), isNull);
      expect(parsePageNumber('5 0', 604), isNull);
      expect(parsePageNumber('٥٠', 604), 50);
      expect(parsePageNumber('050', 604), 50);
    });
  });
}
