// SPDX-License-Identifier: AGPL-3.0-or-later
// الإخفاء التدريجي في التسميع اليدوي: منطق نقي حتمي (كلمات متزايدة
// متداخلة المستويات، تلميح أول كلمة/حرف، كشف كلمة عند الطلب)،
// حفظ محلي مسجل في النسخة الاحتياطية، وواجهة عربي/إنجليزي لا تكسر
// قفل التصحيح الذكي لغير حفص. نص الآيات من بيانات Tanzil المحلية
// عبر QuranData فقط، كما في الإنتاج.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/tasmee_hiding.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;

  setUpAll(() async {
    data = await QuranData.load();
  });

  group('إخفاء كلمات متزايد: حتمي ومتداخل', () {
    test('العدد بحسب المستوى: ربع/نصف/ثلاثة أرباع/الكل', () {
      expect(tasmeeHiddenWordCount(20, 1), 5);
      expect(tasmeeHiddenWordCount(20, 2), 10);
      expect(tasmeeHiddenWordCount(20, 3), 15);
      expect(tasmeeHiddenWordCount(20, 4), 20);
      // آية قصيرة: المستوى الأول يخفي كلمة واحدة على الأقل.
      expect(tasmeeHiddenWordCount(2, 1), 1);
      expect(tasmeeHiddenWordCount(1, 1), 1);
      expect(tasmeeHiddenWordCount(0, 2), 0);
      // مستوى خارج النطاق يُحصر ولا يرمي.
      expect(tasmeeHiddenWordCount(20, 0), 5);
      expect(tasmeeHiddenWordCount(20, 9), 20);
    });

    test('المجموعات متداخلة لكل أطوال الآيات الواقعية', () {
      // أطول آية (البقرة ٢٨٢) نحو ١٢٩ كلمة؛ نفحص حتى ١٤٠.
      for (var n = 1; n <= 140; n++) {
        var previous = const <int>{};
        for (var level = 1; level <= 4; level++) {
          final hidden = tasmeeHiddenWordIndices(n, level);
          expect(
            hidden.length,
            tasmeeHiddenWordCount(n, level),
            reason: 'n=$n level=$level',
          );
          expect(
            hidden.containsAll(previous),
            isTrue,
            reason: 'تداخل n=$n level=$level',
          );
          expect(hidden.every((i) => i >= 0 && i < n), isTrue);
          previous = hidden;
        }
        expect(previous.length, n, reason: 'المستوى ٤ يخفي الكل n=$n');
      }
    });

    test('حتمي وموزع على الآية لا ذيلًا مخفيًا فقط', () {
      final a = tasmeeHiddenWordIndices(20, 2);
      final b = tasmeeHiddenWordIndices(20, 2);
      expect(a, b);
      // ليست آخر ١٠ كلمات: الإخفاء منتشر فيسمّع المستخدم الآية كلها.
      expect(a, isNot({for (var i = 10; i < 20; i++) i}));
      expect(a.any((i) => i < 10), isTrue);
      expect(a.any((i) => i >= 10), isTrue);
    });
  });

  group('تقنيع آية حقيقية من البيانات المحلية', () {
    test('وضع الكلمات: المخفي لا يظهر في نص العرض', () {
      final ayah = data.surah(1).verses.first; // ٤ كلمات
      final masked = maskTasmeeAyah(
        ayah,
        const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 2),
      );
      expect(masked.totalWords, 4);
      expect(masked.hiddenWords, 2);
      expect(masked.shownWords, 2);
      final words = ayah.split(' ');
      final hiddenIndices = tasmeeHiddenWordIndices(4, 2);
      for (var i = 0; i < words.length; i++) {
        if (hiddenIndices.contains(i)) {
          expect(
            masked.displayText,
            isNot(contains(words[i])),
            reason: 'كلمة مخفية تسربت: $i',
          );
        } else {
          expect(masked.displayText, contains(words[i]));
        }
      }
      expect(masked.displayText, contains(kTasmeeWordMask));
    });

    test('أول كلمة تلميحًا والباقي مخفي', () {
      final ayah = data.surah(112).verses.first;
      final words = ayah.split(' ');
      final masked = maskTasmeeAyah(
        ayah,
        const TasmeeHidingSettings(mode: TasmeeHideMode.firstWord),
      );
      expect(masked.tokens.first.text, words.first);
      expect(masked.hiddenWords, words.length - 1);
      for (final word in words.skip(1)) {
        expect(masked.displayText, isNot(contains(word)));
      }
    });

    test('أول حرف من كل كلمة مع تشكيله، بلا كشف الكلمة', () {
      final ayah = data.surah(1).verses.first;
      final masked = maskTasmeeAyah(
        ayah,
        const TasmeeHidingSettings(mode: TasmeeHideMode.firstLetters),
      );
      expect(masked.hintedWords, masked.totalWords);
      expect(masked.hiddenWords, 0);
      for (final token in masked.tokens) {
        expect(token.hint, isTrue);
        expect(token.text, endsWith(kTasmeeHintMask));
      }
      for (final word in ayah.split(' ')) {
        expect(masked.displayText, isNot(contains(word)));
      }
      // أول حرف بتشكيله: بِ من بِسْمِ.
      expect(tasmeeFirstLetterHint(ayah.split(' ').first), 'بِ');
    });

    test('علامات الوقف المستقلة لا تُحسب كلمات وتبقى ظاهرة', () {
      final ayah = data.surah(2).verses.firstWhere((v) => v.contains(' ۚ '));
      final masked = maskTasmeeAyah(
        ayah,
        const TasmeeHidingSettings(mode: TasmeeHideMode.ayahs),
      );
      final rawTokens = ayah.split(' ');
      expect(masked.totalWords, rawTokens.length - 1);
      expect(masked.displayText, contains('ۚ'));
      expect(masked.isFullyHidden, isTrue);
      expect(isTasmeeWordToken('ۚ'), isFalse);
      expect(isTasmeeWordToken(rawTokens.first), isTrue);
    });

    test('وضع الآيات يخفي الكل، والكشف الكامل يتجاوز أي وضع', () {
      final ayah = data.surah(113).verses.first;
      for (final mode in TasmeeHideMode.values) {
        final masked = maskTasmeeAyah(
          ayah,
          TasmeeHidingSettings(mode: mode, wordLevel: 4),
          fullyRevealed: true,
        );
        expect(masked.isFullyShown, isTrue, reason: mode.name);
        expect(masked.displayText, ayah);
      }
    });
  });

  group('كشف تدريجي عند الطلب', () {
    test('كلمة كلمة بترتيب القراءة حتى تظهر الآية', () {
      final ayah = data.surah(112).verses.first;
      final words = ayah.split(' ');
      final controller = TasmeeHidingController(
        const TasmeeHidingSettings(mode: TasmeeHideMode.firstWord),
      );
      expect(controller.canRevealMore(0, ayah), isTrue);
      expect(controller.revealNextWord(0, ayah), isTrue);
      final masked = controller.maskedAyah(0, ayah);
      expect(masked.tokens[1].text, words[1]);
      expect(masked.tokens[2].hidden, isTrue);

      var guard = 0;
      while (controller.revealNextWord(0, ayah)) {
        expect(++guard, lessThan(20));
      }
      expect(controller.maskedAyah(0, ayah).isFullyShown, isTrue);
      expect(controller.revealNextWord(0, ayah), isFalse);
    });

    test('الكشف الإضافي يُحصر، وإعادة الضبط ترجع للإخفاء', () {
      final ayah = data.surah(1).verses.first;
      final masked = maskTasmeeAyah(
        ayah,
        const TasmeeHidingSettings(mode: TasmeeHideMode.ayahs),
        extraRevealedWords: 999,
      );
      expect(masked.isFullyShown, isTrue);

      final controller = TasmeeHidingController(
        const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 3),
      );
      controller.revealNextWord(0, ayah);
      controller.revealNextWord(1, ayah);
      controller.resetAyah(0);
      expect(controller.extraRevealedFor(0), 0);
      expect(controller.extraRevealedFor(1), 1);
      // تغيير الإعدادات يبدأ الكشف من الصفر.
      controller.updateSettings(
        const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 2),
      );
      expect(controller.extraRevealedFor(1), 0);
    });
  });

  group('إعدادات محفوظة محليًا ومسجلة', () {
    test('ترميز وفك، وتلف يعود للافتراضي الآمن', () {
      const settings = TasmeeHidingSettings(
        mode: TasmeeHideMode.firstLetters,
        wordLevel: 3,
      );
      expect(TasmeeHidingSettings.decode(settings.encode()), settings);
      expect(TasmeeHidingSettings.decode(null), const TasmeeHidingSettings());
      expect(
        TasmeeHidingSettings.decode('ليس json'),
        const TasmeeHidingSettings(),
      );
      expect(
        TasmeeHidingSettings.decode('{"mode":"مجهول","level":99}'),
        const TasmeeHidingSettings(wordLevel: 4),
      );
      expect(settings.hiddenPercent, 75);
    });

    test('المفتاح مسجل ويدخل النسخة الاحتياطية ويشمله الحذف', () async {
      final item = localDataItemForKey(SharedPrefsTasmeeHidingStore.key);
      expect(item, isNotNull);
      expect(item!.inBackup, isTrue);
      expect(item.valueKind, LocalDataValueKind.jsonString);

      SharedPreferences.setMockInitialValues({});
      const store = SharedPrefsTasmeeHidingStore();
      const settings = TasmeeHidingSettings(
        mode: TasmeeHideMode.words,
        wordLevel: 2,
      );
      await store.save(settings);
      expect(await store.load(), settings);

      // دورة نسخة احتياطية حقيقية: الإعداد يخرج ويرجع.
      final service = LocalBackupService(clock: () => DateTime.utc(2026));
      final envelope = await service.exportJson(password: 'correct-horse-42');
      final parsed = await service.parseAsync(
        envelope,
        password: 'correct-horse-42',
      );
      expect(
        parsed.entries[SharedPrefsTasmeeHidingStore.key],
        settings.encode(),
      );
      expect(parsed.summaryArabic, contains('طريقة إخفاء التسميع'));

      // الحذف الشامل يمسح كل مفاتيح prefs ومنها هذا المفتاح.
      final report = await wipeAllLocalData();
      expect(report.prefsKeysRemoved, greaterThan(0));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(SharedPrefsTasmeeHidingStore.key), isFalse);
      expect(await store.load(), const TasmeeHidingSettings());
    });
  });

  group('واجهة الجلسة', () {
    Future<void> pumpView(
      WidgetTester tester, {
      TasmeeHidingStore? store,
      TasmeeRiwaya riwaya = TasmeeRiwaya.hafs,
      AppLanguage language = AppLanguage.ar,
      int surahNumber = 1,
      int fromAyah = 1,
      int? toAyah,
    }) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: AppLanguageScope(
            language: language,
            child: Scaffold(
              body: SingleChildScrollView(
                child: TasmeeSessionView(
                  data: data,
                  hidingStore: store,
                  initialRiwaya: riwaya,
                  initialSurahNumber: surahNumber,
                  initialFromAyah: fromAyah,
                  initialToAyah: toAyah,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('إعداد محفوظ يُقرأ، والكشف كلمة كلمة حتى الاكتمال', (
      tester,
    ) async {
      final store = MemoryTasmeeHidingStore(
        const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 2),
      );
      await pumpView(tester, store: store);

      expect(find.text('طريقة الإخفاء'), findsOneWidget);
      final wordsChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('tasmeeHideMode-words')),
      );
      expect(wordsChip.selected, isTrue);
      expect(find.byKey(const ValueKey('tasmeeHideLevel-2')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();

      // الفاتحة ١: ٤ كلمات، المستوى ٢ يخفي كلمتين.
      expect(find.textContaining(kTasmeeWordMask), findsWidgets);
      expect(find.textContaining('٢ من ٤ كلمة'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeRevealNextWord')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeRevealNextWord')));
      await tester.pump();
      expect(find.textContaining('١ من ٤ كلمة'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tasmeeRevealNextWord')));
      await tester.pump();
      // اكتملت الآية كلمة كلمة فظهرت كاملة وتعطّل زر الكشف.
      expect(find.text(data.surah(1).verses.first), findsWidgets);
      final revealButton = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('tasmeeRevealNextWord')),
      );
      expect(revealButton.onPressed, isNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('تبديل الوضع أثناء الجلسة يُحفظ محليًا', (tester) async {
      final store = MemoryTasmeeHidingStore();
      await pumpView(tester, store: store);
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      // الافتراضي: إخفاء الآيات بأشرطة.
      expect(find.textContaining('الآية مخفية'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeHideMode-firstLetters')),
      );
      await tester.tap(
        find.byKey(const ValueKey('tasmeeHideMode-firstLetters')),
      );
      await tester.pump();
      expect(find.textContaining(kTasmeeHintMask), findsWidgets);
      expect(
        await store.load(),
        const TasmeeHidingSettings(mode: TasmeeHideMode.firstLetters),
      );
      expect(store.saveCount, 1);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('غير حفص: الإخفاء اليدوي يعمل وقفل الذكاء الاصطناعي باقٍ', (
      tester,
    ) async {
      final store = MemoryTasmeeHidingStore(
        const TasmeeHidingSettings(mode: TasmeeHideMode.firstWord),
      );
      await pumpView(tester, store: store, riwaya: TasmeeRiwaya.warsh);
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();

      expect(find.textContaining('تسميع يدوي بلا تصحيح ذكي'), findsOneWidget);
      expect(find.textContaining(kTasmeeWordMask), findsWidgets);
      expect(find.byKey(const ValueKey('tasmeeAnalyze')), findsNothing);
      expect(TasmeeRiwaya.warsh.aiCorrectionAvailable, isFalse);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('دلالات: المقنّع يُسمع «كلمة مخفية/تبدأ بـ» لا نقاطًا', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final store = MemoryTasmeeHidingStore(
        const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 2),
      );
      await pumpView(tester, store: store);
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();

      // بطاقة الآية وسطر القائمة كلاهما بتسمية مفهومة، ولا تسمية
      // تحمل رمز الإخفاء نفسه.
      expect(find.bySemanticsLabel(RegExp('كلمة مخفية')), findsWidgets);
      expect(find.bySemanticsLabel(RegExp('•••')), findsNothing);
      // زر كشف سطر القائمة مسمّى برقم الآية لا «كشف» وحدها.
      expect(find.bySemanticsLabel(RegExp('كشف — الآية')), findsWidgets);

      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeHideMode-firstLetters')),
      );
      await tester.tap(
        find.byKey(const ValueKey('tasmeeHideMode-firstLetters')),
      );
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp('تبدأ بـبِ')), findsWidgets);
      expect(find.bySemanticsLabel(RegExp('••')), findsNothing);

      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('أول كلمة: آية من كلمة واحدة بلا عدّاد مضلّل', (tester) async {
      // الرحمن ٦٤ آية من كلمة واحدة في البيانات المحلية؛ وضع أول
      // كلمة يظهرها كاملة أصلًا فلا معنى لـ«٠ من ١».
      final store = MemoryTasmeeHidingStore(
        const TasmeeHidingSettings(mode: TasmeeHideMode.firstWord),
      );
      await pumpView(
        tester,
        store: store,
        surahNumber: 55,
        fromAyah: 64,
        toAyah: 64,
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();

      expect(find.text(data.surah(55).verses[63]), findsWidgets);
      expect(find.textContaining('لم تظهر كاملة'), findsNothing);
      expect(find.textContaining('سمّع من حفظك'), findsNothing);
      final revealButton = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('tasmeeRevealNextWord')),
      );
      expect(revealButton.onPressed, isNull);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('إنجليزي: أسماء الأوضاع وزر الكشف مترجمة', (tester) async {
      final store = MemoryTasmeeHidingStore(
        const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 1),
      );
      await pumpView(tester, store: store, language: AppLanguage.en);
      expect(find.text('Hiding method'), findsOneWidget);
      expect(find.text('Gradual word hiding'), findsOneWidget);
      expect(find.text('First letter of each word'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      expect(find.text('Reveal the next word'), findsOneWidget);
      expect(find.textContaining('words not fully shown yet'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });
  });
}
