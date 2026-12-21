// SPDX-License-Identifier: AGPL-3.0-or-later
// الإخفاء التدريجي في التسميع اليدوي: منطق نقي حتمي (كلمات متزايدة
// متداخلة المستويات، تلميح أول كلمة/حرف، كشف كلمة عند الطلب)،
// حفظ محلي مسجل في النسخة الاحتياطية، وواجهة عربي/إنجليزي لا تكسر
// قفل التصحيح الذكي لغير حفص. نص الآيات من بيانات Tanzil المحلية
// عبر QuranData فقط، كما في الإنتاج.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/design_system.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/tasmee_hiding.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late Map<Riwaya, RiwayaData> riwayat;

  setUpAll(() async {
    data = await QuranData.load();
    // الروايات غير مضمّنة (حزم عند الطلب): من ملفات مصدر الحزم.
    riwayat = {
      for (final r in Riwaya.values)
        r: RiwayaData.parse(r, File(r.assetPath).readAsStringSync()),
    };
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

  group('كاش التقنيع والكلمة التالية', () {
    test('التقنيع المتكرر يعيد النتيجة نفسها ويُبطَل عند الكشف', () {
      final ayah = data.surah(2).verses[254];
      final controller = TasmeeHidingController(
        const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 2),
      );
      final first = controller.maskedAyah(0, ayah);
      // نبضات مؤقت الجلسة تعيد البناء: لا إعادة تقنيع كل مرة.
      expect(identical(controller.maskedAyah(0, ayah), first), isTrue);
      final next = controller.nextRevealableWord(0, ayah);
      expect(next, isNotNull);
      expect(controller.revealNextWord(0, ayah), isTrue);
      final after = controller.maskedAyah(0, ayah);
      expect(identical(after, first), isFalse);
      expect(after.revealableWords, first.revealableWords - 1);
      expect(after.displayText, contains(next!));
      // تغيير الإعدادات يُبطل الكاش أيضًا.
      controller.updateSettings(
        const TasmeeHidingSettings(mode: TasmeeHideMode.firstLetters),
      );
      expect(controller.maskedAyah(0, ayah).hintedWords, greaterThan(0));
      expect(
        tasmeeNextRevealableWord(
          ayah,
          const TasmeeHidingSettings(mode: TasmeeHideMode.ayahs),
          extraRevealedWords: 999,
        ),
        isNull,
      );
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
      Future<RiwayaData> Function(Riwaya riwaya)? riwayaDataLoader,
      Size size = const Size(1200, 3000),
      double textScale = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: AppLanguageScope(
            language: language,
            child: Scaffold(
              body: SingleChildScrollView(
                child: TasmeeSessionView(
                  data: data,
                  hidingStore: store,
                  riwayaDataLoader:
                      riwayaDataLoader ?? (r) async => riwayat[r]!,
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
      // النص نص ورش نفسه: أول كلمة من فاتحة ورش ظاهرة تلميحًا،
      // وبسملة حفص (فاتحة حفص ١) غير موجودة أصلًا، والإسناد ظاهر.
      final warshFirstWord = riwayat[Riwaya.warsh]!
          .surah(1)!
          .verses
          .first
          .split(' ')
          .first;
      expect(find.textContaining(warshFirstWord), findsWidgets);
      expect(find.textContaining(data.surah(1).verses.first), findsNothing);
      expect(find.textContaining('مجمع الملك فهد'), findsOneWidget);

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

    testWidgets('دلالات: زر التقييم يُعلن حالته المختارة لقارئ الشاشة', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpView(tester, surahNumber: 1, fromAyah: 1, toAyah: 1);
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();

      // التقييم تبديلي (ضغطة ثانية تلغيه)؛ الأيقونة وحدها لا
      // تخبر قارئ الشاشة أن «أتممتها» هي الحالة الحالية.
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeMarkCompleted')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeMarkCompleted')));
      await tester.pump();
      expect(
        tester.getSemantics(find.bySemanticsLabel('أتممتها')),
        matchesSemantics(
          label: 'أتممتها',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasSelectedState: true,
          isSelected: true,
          hasTapAction: true,
        ),
      );

      await tester.tap(find.byKey(const ValueKey('tasmeeMarkCompleted')));
      await tester.pump();
      expect(
        tester.getSemantics(find.bySemanticsLabel('أتممتها')),
        matchesSemantics(
          label: 'أتممتها',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasSelectedState: true,
          isSelected: false,
          hasTapAction: true,
        ),
      );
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

    testWidgets('ورش: عدّ البقرة ٢٨٥ لا ٢٨٦ والنطاق يُحصر به', (tester) async {
      await pumpView(
        tester,
        store: MemoryTasmeeHidingStore(),
        riwaya: TasmeeRiwaya.warsh,
        surahNumber: 2,
        fromAyah: 1,
        toAyah: 286,
      );
      // ملخص النطاق بعدّ ورش، وزر البدء مفعّل بعد وصول النص.
      expect(find.textContaining('٢٨٥'), findsWidgets);
      final start = tester.widget<DsPrimaryButton>(
        find.byKey(const ValueKey('tasmeeStartSession')),
      );
      expect(start.onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('فشل تحميل نص الرواية: لا بدء بحفص وإعادة محاولة تنجح', (
      tester,
    ) async {
      var attempts = 0;
      await pumpView(
        tester,
        store: MemoryTasmeeHidingStore(),
        riwaya: TasmeeRiwaya.qalun,
        riwayaDataLoader: (r) async {
          attempts++;
          if (attempts == 1) throw StateError('asset missing');
          return riwayat[r]!;
        },
      );
      expect(find.textContaining('تعذّر تحميل نص هذه الرواية'), findsOneWidget);
      final start = tester.widget<DsPrimaryButton>(
        find.byKey(const ValueKey('tasmeeStartSession')),
      );
      expect(start.onPressed, isNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeRiwayaRetry')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeRiwayaRetry')));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('تعذّر تحميل نص هذه الرواية'), findsNothing);
      final startAfter = tester.widget<DsPrimaryButton>(
        find.byKey(const ValueKey('tasmeeStartSession')),
      );
      expect(startAfter.onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('تغيير طريقة الإخفاء وسط الجلسة يعيد إخفاء المكشوف', (
      tester,
    ) async {
      final store = MemoryTasmeeHidingStore();
      await pumpView(tester, store: store);
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      await tester.ensureVisible(find.text('اكشف هذه الآية'));
      await tester.tap(find.text('اكشف هذه الآية'));
      await tester.pump();
      expect(find.text(data.surah(1).verses.first), findsWidgets);

      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeHideMode-firstLetters')),
      );
      await tester.tap(
        find.byKey(const ValueKey('tasmeeHideMode-firstLetters')),
      );
      await tester.pump();
      // الطريقة الجديدة تنطبق فعلًا: لا آية كاملة ظاهرة تحتها.
      expect(find.text(data.surah(1).verses.first), findsNothing);
      expect(find.textContaining(kTasmeeHintMask), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('الكلمة المكشوفة تُعلن فورًا بصريًا ودلاليًا', (tester) async {
      final semantics = tester.ensureSemantics();
      final store = MemoryTasmeeHidingStore(
        const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 2),
      );
      await pumpView(tester, store: store);
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeRevealNextWord')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeRevealNextWord')));
      await tester.pump();
      expect(find.textContaining('كُشفت كلمة:'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('كُشفت كلمة:')), findsWidgets);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('فشل حفظ طريقة الإخفاء يُعلن ولا يُدّعى حفظه', (tester) async {
      await pumpView(tester, store: _FailingSaveStore());
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeHideMode-words')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeHideMode-words')));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('تعذّر حفظ طريقة الإخفاء'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('إعداد محفوظ يصل وسط الجلسة لا يقلب الإخفاء', (tester) async {
      final completer = Completer<TasmeeHidingSettings>();
      await pumpView(tester, store: _CompleterLoadStore(completer));
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      expect(find.textContaining('الآية مخفية'), findsOneWidget);
      completer.complete(
        const TasmeeHidingSettings(mode: TasmeeHideMode.firstLetters),
      );
      await tester.pump();
      await tester.pump();
      // ما زلنا على إخفاء الآيات داخل الجلسة الجارية.
      expect(find.textContaining('الآية مخفية'), findsOneWidget);
      expect(find.textContaining(kTasmeeHintMask), findsNothing);

      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeFinishSession')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeFinishSession')));
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeNewSession')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeNewSession')));
      await tester.pump();
      // عند العودة للاختيار يُعتمد الإعداد الواصل.
      final chip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('tasmeeHideMode-firstLetters')),
      );
      expect(chip.selected, isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('عرض ضيق وخط كبير: لا overflow في الإخفاء والجلسة', (
      tester,
    ) async {
      final store = MemoryTasmeeHidingStore(
        const TasmeeHidingSettings(mode: TasmeeHideMode.words, wordLevel: 3),
      );
      await pumpView(
        tester,
        store: store,
        size: const Size(360, 2400),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('tasmeeStartSession')),
      );
      await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('tasmeeRevealNextWord')),
        findsOneWidget,
      );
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

/// مخزن يفشل حفظه دائمًا لاختبار إعلان الفشل.
class _FailingSaveStore implements TasmeeHidingStore {
  @override
  Future<TasmeeHidingSettings> load() async => const TasmeeHidingSettings();

  @override
  Future<void> save(TasmeeHidingSettings settings) async =>
      throw StateError('disk full');
}

/// مخزن قراءته معلقة حتى يكملها الاختبار (وصول متأخر).
class _CompleterLoadStore implements TasmeeHidingStore {
  _CompleterLoadStore(this.completer);

  final Completer<TasmeeHidingSettings> completer;

  @override
  Future<TasmeeHidingSettings> load() => completer.future;

  @override
  Future<void> save(TasmeeHidingSettings settings) async {}
}
