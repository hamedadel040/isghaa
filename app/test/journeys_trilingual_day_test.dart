// رحلات «يوم كامل» شاملة داخل التطبيق الحقيقي (MuaalemApp) بثلاث
// لغات (عربي/إنجليزي/إندونيسي): بدء أول مرة وتخطي الترحيب، مصحف
// (بحث بالاسم المعروض في لغة الواجهة نفسها، فتح قارئ، علامة وحفظ
// آية)، تسميع يدوي (كشف وتقييم وملخص)، عبادة (أذكار بعدّادها ثم
// ورد/ختمة تُنجز)، إعدادات (خط المصحف يُحفظ)، نسخ احتياطي مشفّر
// يُصدَّر فعلًا وصفحة استرجاع يدوي، ثم إعادة تشغيل التطبيق بنفس
// التخزين للتحقق من بقاء كل شيء. كل خطوة تتحقق من أثر حقيقي
// (تخزين محلي/وجهة/نص مشفّر) لا من مجرد ظهور عنوان.
//
// ملاحظات بيئة الاختبار (كما في journeys_integration_test):
// - تُحمَّل الـassets مرة في setUpAll على الساعة الحقيقية.
// - لا pumpAndSettle في العبادة/التسميع: مؤقتات دورية لا تستقر.
// - تصدير النسخة المشفّرة يعمل Argon2id في isolate حقيقي، فنتناوب
//   runAsync/pump حتى يظهر الحوار.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// إعداد رحلة لغة واحدة: السورة تُبحث بالاسم كما تعرضه الواجهة
/// بهذه اللغة بالضبط، لا بالعربية دائمًا.
typedef _Journey = ({
  AppLanguage language,
  int surah,
  // آية مختلفة لكل رحلة: حالة القراءة singleton تعيش طوال عملية
  // الاختبار، فعلامة آية واحدة كانت تُطفأ بضغطة الرحلة التالية.
  int ayah,
  String searchQuery,
  String displayName,
});

const _journeys = <_Journey>[
  (
    language: AppLanguage.ar,
    surah: 18,
    ayah: 1,
    searchQuery: 'الكهف',
    displayName: 'الكهف',
  ),
  (
    language: AppLanguage.en,
    surah: 18,
    ayah: 2,
    searchQuery: 'The Cave',
    displayName: 'The Cave',
  ),
  (
    language: AppLanguage.id,
    surah: 91,
    ayah: 1,
    searchQuery: 'Asy-Syams',
    displayName: 'Asy-Syams',
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;

  setUpAll(() async {
    data = await QuranData.load();
    await AdhkarData.load();
  });

  test('كل اسم سورة معروض بأي لغة واجهة يجد سورته في بحث المصحف', () {
    // الرحلة الإندونيسية كشفت أن Asy-Syams المعروضة لا تُوجد
    // (النقحرة Ash-Shams)؛ هذا يعمم الفحص على السور كلها واللغات
    // الثلاث حتى لا ينكسر اسم واحد صامتًا.
    for (final surah in data.surahs) {
      expect(
        data.searchSurahs(surah.name).map((s) => s.number),
        contains(surah.number),
        reason: 'الاسم العربي لا يجد سورة ${surah.number}',
      );
      expect(
        data.searchSurahs(surah.englishName).map((s) => s.number),
        contains(surah.number),
        reason: 'الاسم الإنجليزي ${surah.englishName} لا يجد سورته',
      );
      expect(
        data
            .searchSurahs(
              kIndonesianSurahNames[surah.number - 1],
              alsoMatchNames: kIndonesianSurahNames,
            )
            .map((s) => s.number),
        contains(surah.number),
        reason:
            'الاسم الإندونيسي ${kIndonesianSurahNames[surah.number - 1]} '
            'لا يجد سورته',
      );
    }
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await LanguageController.instance.setLanguage(AppLanguage.ar);
  });

  Future<void> pumpFrames(WidgetTester tester, int milliseconds) async {
    for (var elapsed = 0; elapsed < milliseconds; elapsed += 100) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpApp(
    WidgetTester tester,
    AppLanguage language, {
    bool freshInstall = true,
  }) async {
    if (freshInstall) {
      // داخل منطقة الاختبار لا setUp: سلسلة عمليات المتحكم
      // المدرجة من منطقة أخرى لا تتقدم داخل الزمن الوهمي.
      LocalStateController.instance.resetForTesting();
    }
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await LanguageController.instance.setLanguage(language);
    // مفتاح فريد: إعادة تشغيل حقيقية بلا حالة حية من اختبار سابق.
    await tester.pumpWidget(MuaalemApp(key: UniqueKey()));
    await pumpFrames(tester, 600);
  }

  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(finder, findsWidgets, reason: 'لم يظهر العنصر المنتظر: $finder');
  }

  Future<void> tapAndPump(
    WidgetTester tester,
    Finder finder, {
    int milliseconds = 500,
  }) async {
    await tester.ensureVisible(finder.first);
    await pumpFrames(tester, 300);
    await tester.tap(finder.first);
    await pumpFrames(tester, milliseconds + 600);
  }

  Future<void> goTab(WidgetTester tester, String label) async {
    // شاشة الاختبار واسعة: التنقل Rail جانبي لا شريط سفلي.
    var tab = find.descendant(
      of: find.byType(NavigationRail),
      matching: find.text(label),
    );
    if (tab.evaluate().isEmpty) {
      tab = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      );
    }
    expect(tab, findsOneWidget, reason: 'تبويب غير موجود: $label');
    await tester.tap(tab);
    await pumpFrames(tester, 900);
  }

  Future<void> backAndPump(WidgetTester tester) async {
    await tester.tap(find.byType(BackButton).first);
    await pumpFrames(tester, 900);
  }

  /// يفتح المجمع ويضغط مدخلًا بعنوانه مهما كان موضعه في الدرج.
  Future<void> openDrawerEntry(
    WidgetTester tester,
    AppStrings s,
    String title,
  ) async {
    await tester.tap(find.byIcon(Icons.menu));
    await pumpFrames(tester, 800);
    expect(find.text(s.drawerTitle), findsOneWidget);
    final entry = find.text(title);
    for (
      var i = 0;
      i < 16 && (entry.evaluate().isEmpty || tester.getCenter(entry).dy > 2200);
      i++
    ) {
      await tester.drag(
        find.descendant(
          of: find.byType(Drawer),
          matching: find.byType(ListView),
        ),
        const Offset(0, -600),
      );
      await pumpFrames(tester, 300);
    }
    expect(entry, findsOneWidget, reason: 'مدخل المجمع غير موجود: $title');
    await tester.ensureVisible(entry);
    await pumpFrames(tester, 400);
    await tester.tap(entry);
    await pumpFrames(tester, 1200);
  }

  for (final journey in _journeys) {
    final lang = journey.language;
    final s = AppStrings.of(lang);

    testWidgets(
      'يوم كامل (${lang.code}): بدء←مصحف←تسميع←أذكار وورد←إعدادات ونسخة←إعادة تشغيل',
      (tester) async {
        await pumpApp(tester, lang);

        // --- البدء: ترحيب أول مرة بلغة الواجهة واتجاهها، وتخطٍّ يُحفظ.
        expect(find.byKey(const ValueKey('onboardingCard')), findsOneWidget);
        expect(find.text(s.onboardingTitle), findsOneWidget);
        expect(
          Directionality.of(tester.element(find.text(s.onboardingTitle))),
          lang.textDirection,
        );
        await tapAndPump(
          tester,
          find.byKey(const ValueKey('onboardingSkip')),
          milliseconds: 200,
        );
        expect(find.byKey(const ValueKey('onboardingCard')), findsNothing);
        expect(find.text(s.homeTitle), findsOneWidget);
        var prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(kOnboardingSeenKey), 'seen');
        // حفظ اختيار اللغة نفسه مختبَر في رحلة التبديل أسفل؛ هنا
        // اللغة مضبوطة قبل الإقلاع كما لو اختارها المستخدم سابقًا.

        // --- المصحف: بحث بالاسم المعروض بهذه اللغة، فتح القارئ،
        // علامة + حفظ على آية الرحلة، وكلها تصل التخزين.
        await goTab(tester, s.navMushaf);
        await pumpUntilFound(tester, find.byType(TextField));
        await tester.enterText(find.byType(TextField), journey.searchQuery);
        await pumpFrames(tester, 600);
        final surahCard = find.widgetWithText(SoftCard, journey.displayName);
        await pumpUntilFound(tester, surahCard);
        await tapAndPump(tester, surahCard);
        expect(find.text(s.surahLabel(journey.displayName)), findsOneWidget);

        // الضغط على الآية نفسها يحفظ موضع الوقوف عندها.
        final ayahText = find.textContaining(
          data.surah(journey.surah).verses[journey.ayah - 1].substring(0, 18),
        );
        await tester.scrollUntilVisible(
          ayahText.first,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        // الصفحة المتصلة فقرة واحدة بلا أيقونات بجانب الآيات:
        // ننقر موضع مقطع الآية نفسه فتفتح ورقة إجراءاتها.
        Future<void> tapAyah() async {
          final paragraph = tester.renderObject<RenderParagraph>(
            ayahText.first,
          );
          final plain = tester
              .widget<Text>(ayahText.first)
              .textSpan!
              .toPlainText();
          final index = plain.indexOf(
            data.surah(journey.surah).verses[journey.ayah - 1].substring(0, 18),
          );
          final box = paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: index, extentOffset: index + 5),
              )
              .first;
          await tester.tapAt(paragraph.localToGlobal(box.toRect().center));
          await pumpFrames(tester, 800);
        }

        await tapAyah();
        await pumpUntilFound(
          tester,
          find.byKey(const ValueKey('ayah-action-bookmark')),
        );
        await tapAndPump(
          tester,
          find.byKey(const ValueKey('ayah-action-bookmark')),
          milliseconds: 200,
        );
        await tapAyah();
        await tapAndPump(
          tester,
          find.byKey(const ValueKey('ayah-action-memorized')),
          milliseconds: 200,
        );

        final persisted = await LocalStateController(SharedPrefsLocalStore())
            .load();
        final position = AyahPosition(surah: journey.surah, ayah: journey.ayah);
        expect(persisted.lastPosition, position);
        expect(persisted.bookmarks, contains(position));
        expect(persisted.memorized, contains(position));
        await backAndPump(tester);

        // --- التسميع اليدوي: جلسة افتراضية، كشف، إتمام وتعثر، ملخص.
        await goTab(tester, s.navTasmee);
        await pumpUntilFound(tester, find.text(s.tasmeeNewSessionTitle));
        await tapAndPump(
          tester,
          find.byKey(const ValueKey('tasmeeStartSession')),
        );
        await tapAndPump(
          tester,
          find.byKey(const ValueKey('tasmeeRevealNext')),
          milliseconds: 200,
        );
        await tapAndPump(
          tester,
          find.byKey(const ValueKey('tasmeeMarkCompleted')),
          milliseconds: 200,
        );
        await tapAndPump(
          tester,
          find.byKey(const ValueKey('tasmeeMarkStumbled')),
          milliseconds: 200,
        );
        await tapAndPump(
          tester,
          find.byKey(const ValueKey('tasmeeFinishSession')),
        );
        expect(find.text(s.tasmeeSummaryTitle), findsOneWidget);
        await tapAndPump(
          tester,
          find.byKey(const ValueKey('tasmeeNewSession')),
        );
        expect(find.text(s.tasmeeNewSessionTitle), findsOneWidget);

        // --- العبادة: أذكار المساء بعدّادها، ثم ورد يُنشأ ويُنجز.
        await goTab(tester, s.navWorship);
        // أذكار الصباح/المساء زرّان بعرض كامل بمنطق ختمة، لا شرائح.
        final eveningChip = find.text('أذكار المساء'.tr(lang));
        await tester.scrollUntilVisible(
          eveningChip,
          400,
          scrollable: find.byType(Scrollable).first,
        );
        await pumpFrames(tester, 400);
        await tapAndPump(tester, eveningChip, milliseconds: 200);
        // أول ذكر مساء تكراره ١: ضغطة واحدة تُكمله وتتقدم للثاني (٣).
        final counter = find.text(
          s.fmt(s.adhkarTapRemainingTemplate, {'repeat': 1}),
        );
        await tester.ensureVisible(counter);
        await pumpFrames(tester, 300);
        await tester.tap(counter);
        await pumpFrames(tester, 400);
        expect(
          find.text(s.fmt(s.adhkarProgressTemplate, {'done': 1, 'total': 23})),
          findsOneWidget,
        );
        expect(
          find.text(s.fmt(s.adhkarTapRemainingTemplate, {'repeat': 3})),
          findsOneWidget,
        );

        // الورد أول الرئيسية بمنطق ختمة، وإنشاء الخطة صفحته الخاصة.
        await goTab(tester, s.navHome);
        final wirdSetup = find.text(s.wirdNewPlan);
        await tester.scrollUntilVisible(
          wirdSetup,
          500,
          scrollable: find.byType(Scrollable).first,
        );
        await pumpFrames(tester, 400);
        await tapAndPump(tester, wirdSetup);
        await pumpUntilFound(tester, find.text(s.wirdStart));
        await tapAndPump(tester, find.text(s.wirdStart));
        await pumpUntilFound(tester, find.text(s.wirdDoneToday));
        await tapAndPump(tester, find.text(s.wirdDoneToday));
        prefs = await SharedPreferences.getInstance();
        final savedPlan = WirdPlan.decode(prefs.getString(kWirdPlanKey));
        expect(savedPlan, isNotNull);
        expect(savedPlan!.completedDays, 1);
        await goTab(tester, s.navHome);

        // --- الإعدادات من المجمع: خط المصحف يتغير ويُحفظ محليًا.
        await openDrawerEntry(tester, s, s.drawerSettingsTitle);
        final slider = find.byKey(const ValueKey('settings-font-size'));
        await pumpUntilFound(tester, slider);
        final before = tester.widget<Slider>(slider).value;
        await tester.drag(slider, const Offset(120, 0));
        await pumpFrames(tester, 900);
        final after = tester.widget<Slider>(slider).value;
        expect(after, isNot(before));
        prefs = await SharedPreferences.getInstance();
        final savedSettings = AppSettings.decode(
          prefs.getString(SharedPrefsSettingsStore.key),
        );
        expect(savedSettings.mushafText.fontSize, after);

        // --- النسخ الاحتياطي: تصدير مشفّر بكلمة مرور من نفس الصفحة.
        final exportButton = find.byKey(
          const ValueKey('settings-export-backup'),
        );
        await tester.scrollUntilVisible(
          exportButton,
          500,
          scrollable: find.byType(Scrollable).first,
        );
        await pumpFrames(tester, 400);
        await tester.tap(exportButton);
        await pumpFrames(tester, 900);
        expect(
          find.byKey(const ValueKey('settings-backup-password')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('settings-backup-password')),
          'journey-pass-42',
        );
        await tester.enterText(
          find.byKey(const ValueKey('settings-backup-password-confirm')),
          'journey-pass-42',
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-backup-password-submit')),
        );
        // Argon2id في isolate حقيقي: انتظار حقيقي + ضخ إطارات.
        final backupJson = find.byKey(const ValueKey('settings-backup-json'));
        for (var i = 0; i < 200 && backupJson.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(backupJson, findsOneWidget);
        final backupText = tester.widget<SelectableText>(backupJson).data!;
        expect(backupText, contains('isghaa-backup'));
        expect(backupText, contains('xchacha20-poly1305'));
        // مشفّرة فعلًا: علامة المستخدم لا تظهر صريحة في الملف.
        expect(backupText, isNot(contains('${journey.surah}:1')));
        await tester.tap(find.text(s.commonClose));
        await pumpFrames(tester, 900);

        // صفحة الاسترجاع اليدوي تفتح من الإعدادات وترجع إليها.
        final manualRestore = find.byKey(
          const ValueKey('settings-open-manual-restore'),
        );
        await tester.ensureVisible(manualRestore);
        await pumpFrames(tester, 300);
        await tester.tap(manualRestore);
        await pumpFrames(tester, 1200);
        expect(find.text('الاسترجاع اليدوي'.tr(lang)), findsOneWidget);
        await backAndPump(tester);
        await backAndPump(tester);
        expect(find.text(s.homeTitle), findsOneWidget);

        // --- إعادة تشغيل بنفس التخزين: لا ترحيب، والمتابعة والورد باقيان.
        await pumpApp(tester, lang, freshInstall: false);
        expect(find.byKey(const ValueKey('onboardingCard')), findsNothing);
        expect(find.text(s.homeTitle), findsOneWidget);
        final continueCard = find.text(
          s.surahAyah(journey.displayName, journey.ayah),
        );
        await tester.scrollUntilVisible(
          continueCard,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await pumpFrames(tester, 400);
        expect(find.text(s.homeContinueTitle), findsOneWidget);
        expect(continueCard, findsOneWidget);

        final day2 = find.text(s.fmt(s.wirdTodayTemplate, {'day': 2}));
        await tester.scrollUntilVisible(
          day2,
          500,
          scrollable: find.byType(Scrollable).first,
        );
        await pumpFrames(tester, 400);
        expect(day2, findsOneWidget);
        await goTab(tester, s.navHome);
      },
    );
  }

  testWidgets(
    'تبديل اللغة من المجمع: عربي←إنجليزي←إندونيسي يُحفظ ويقلب الاتجاه',
    (tester) async {
      SharedPreferences.setMockInitialValues({kOnboardingSeenKey: 'seen'});
      await pumpApp(tester, AppLanguage.ar);
      expect(find.text('الرئيسية'), findsWidgets);

      await tester.tap(find.byIcon(Icons.menu));
      await pumpFrames(tester, 800);
      expect(find.text('المجمع'), findsOneWidget);

      Future<void> switchTo(String nativeName) async {
        await tester.tap(find.byType(PopupMenuButton<AppLanguage>));
        await pumpFrames(tester, 700);
        await tester.tap(find.text(nativeName).last);
        await pumpFrames(tester, 900);
      }

      await switchTo('English');
      expect(find.text('The Complex'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('The Complex'))),
        TextDirection.ltr,
      );
      var prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SharedPrefsLanguageStore.key), 'en');

      await switchTo('Bahasa Indonesia');
      expect(find.text('Kompleks'), findsOneWidget);
      prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SharedPrefsLanguageStore.key), 'id');

      // إغلاق الدرج: التبويبات نفسها بالإندونيسية لا العنوان فقط.
      await tester.binding.handlePopRoute();
      await pumpFrames(tester, 800);
      expect(find.text('Kompleks'), findsNothing);
      final homeTab = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Beranda'),
      );
      expect(homeTab, findsOneWidget);
      expect(find.text('Selamat datang'), findsOneWidget);
    },
  );
}
