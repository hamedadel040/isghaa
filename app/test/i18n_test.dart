// i18n: key completeness in both languages, RTL/LTR direction, and local
// persistence of the language choice.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/language_switcher.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/settings_page.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('AppStrings completeness', () {
    test('ar and en expose exactly the same keys', () {
      expect(
        AppStrings.ar.asMap.keys.toSet(),
        AppStrings.en.asMap.keys.toSet(),
      );
      expect(AppStrings.ar.asMap.length, AppStrings.keyCount);
      expect(AppStrings.en.asMap.length, AppStrings.keyCount);
      expect(AppStrings.keyCount, greaterThan(150));
    });

    test('no string is empty or whitespace-only in either language', () {
      for (final entry in AppStrings.ar.asMap.entries) {
        expect(entry.value.trim(), isNotEmpty, reason: 'ar.${entry.key}');
      }
      for (final entry in AppStrings.en.asMap.entries) {
        expect(entry.value.trim(), isNotEmpty, reason: 'en.${entry.key}');
      }
    });

    test('templates keep the same placeholders in both languages', () {
      Set<String> placeholders(String s) =>
          RegExp(r'\{(\w+)\}').allMatches(s).map((m) => m.group(1)!).toSet();
      for (final key in AppStrings.ar.asMap.keys) {
        expect(
          placeholders(AppStrings.en.asMap[key]!),
          placeholders(AppStrings.ar.asMap[key]!),
          reason: key,
        );
      }
    });

    test('five main screens + nav are translated, Arabic is the source', () {
      expect(AppStrings.ar.navHome, 'الرئيسية');
      expect(AppStrings.ar.navMushaf, 'المصحف');
      expect(AppStrings.ar.navTasmee, 'التسميع');
      expect(AppStrings.ar.navProgress, 'التقدم');
      expect(AppStrings.ar.navWorship, 'العبادة');
      expect(AppStrings.en.navHome, 'Home');
      expect(AppStrings.en.navMushaf, 'Mushaf');
      expect(AppStrings.en.navTasmee, 'Tasmee');
      expect(AppStrings.en.navProgress, 'Progress');
      expect(AppStrings.en.navWorship, 'Worship');
      expect(AppStrings.ar.homeTitle, isNot(AppStrings.en.homeTitle));
      expect(
        AppStrings.ar.tasmeeDisclaimer,
        isNot(AppStrings.en.tasmeeDisclaimer),
      );
    });

    test('drawer sections: same stable ids/order, translated titles', () {
      final ar = AppStrings.ar.drawerSections;
      final en = AppStrings.en.drawerSections;
      // 19 قسمًا حيًّا + قسم التطوير (debug): حُذف المكرر/الميت
      // (مسابقات=اختبارات، نسخة=إعدادات، فتاوى مؤجلة، قراء
      // معطّلون، مركز معلم قيد البناء) — تبسيط 2026-12-21.
      expect(ar.length, 20);
      expect([for (final s in ar) s.id], [for (final s in en) s.id]);
      expect(ar.first.id, 'unifiedSearch');
      expect(ar.last.id, 'about');
      for (var i = 0; i < ar.length; i++) {
        expect(ar[i].title.trim(), isNotEmpty);
        expect(en[i].title.trim(), isNotEmpty);
        expect(ar[i].subtitle.trim(), isNotEmpty);
        expect(en[i].subtitle.trim(), isNotEmpty);
      }
    });

    test('new layers are in the drawer in both languages', () {
      for (final strings in [AppStrings.ar, AppStrings.en]) {
        final ids = [for (final s in strings.drawerSections) s.id];
        expect(
          ids,
          containsAll([
            'riwayat',
            'translation',
            'contentPacks',
            'circles',
            'stats',
            'localPlayer',
          ]),
        );
      }
      expect(AppStrings.en.drawerRiwayatTitle, 'Riwayat');
      expect(AppStrings.ar.drawerStatsTitle, 'الإحصاءات');
    });

    test('parameterized formatters substitute values in both languages', () {
      // Typed formatters localize their numbers: Arabic-Indic
      // digits in Arabic, Western in English.
      expect(AppStrings.ar.ayahResults(3), contains('٣'));
      expect(AppStrings.en.ayahResults(3), 'Ayah results (3)');
      expect(AppStrings.en.surahAyah('Al-Kahf', 8), 'Surah Al-Kahf, ayah 8');
      expect(AppStrings.ar.surahAyah('الكهف', 8), contains('الكهف'));
      expect(AppStrings.en.memorizedOfTotal(10, 6236), contains('6236'));
      expect(AppStrings.ar.memorizedOfTotal(10, 6236), contains('١٠'));
      expect(AppStrings.ar.percentLabel('12.5'), '١٢٫٥٪');
      expect(AppStrings.en.percentLabel('12.5'), '12.5%');
      // No placeholder may survive formatting.
      for (final s in [AppStrings.ar, AppStrings.en]) {
        expect(s.juzLabel(30), isNot(contains('{')));
        expect(s.pageLabel(604), isNot(contains('{')));
        expect(s.ayahCount(286), isNot(contains('{')));
      }
    });
  });

  group('direction & locale', () {
    test('Arabic is RTL, English is LTR', () {
      expect(AppLanguage.ar.textDirection, TextDirection.rtl);
      expect(AppLanguage.en.textDirection, TextDirection.ltr);
      expect(AppLanguage.ar.isRtl, isTrue);
      expect(AppLanguage.en.isRtl, isFalse);
      expect(AppLanguage.ar.locale, const Locale('ar'));
      expect(AppLanguage.en.locale, const Locale('en'));
    });

    test('fromCode falls back to Arabic for unknown/missing values', () {
      expect(AppLanguage.fromCode('en'), AppLanguage.en);
      expect(AppLanguage.fromCode('ar'), AppLanguage.ar);
      expect(AppLanguage.fromCode(null), AppLanguage.ar);
      expect(AppLanguage.fromCode('fr'), AppLanguage.ar);
      expect(AppLanguage.fromCode(''), AppLanguage.ar);
    });
  });

  group('persistence', () {
    test('SharedPrefs store round-trips under its own key', () async {
      SharedPreferences.setMockInitialValues({});
      const store = SharedPrefsLanguageStore();
      expect(await store.load(), AppLanguage.ar); // default
      await store.save(AppLanguage.en);
      expect(await store.load(), AppLanguage.en);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SharedPrefsLanguageStore.key), 'en');
      // Must not collide with LocalState's key.
      expect(SharedPrefsLanguageStore.key, isNot('isghaa.local_state.v1'));
    });

    test('corrupt stored value loads as Arabic, never throws', () async {
      SharedPreferences.setMockInitialValues({
        SharedPrefsLanguageStore.key: 'xx-unknown',
      });
      expect(await const SharedPrefsLanguageStore().load(), AppLanguage.ar);
    });

    test('controller defaults to Arabic, persists and notifies', () async {
      final store = MemoryLanguageStore();
      final controller = LanguageController(store);
      expect(controller.language, AppLanguage.ar);
      expect(controller.textDirection, TextDirection.rtl);

      var notifications = 0;
      controller.addListener(() => notifications++);
      await controller.setLanguage(AppLanguage.en);
      expect(controller.language, AppLanguage.en);
      expect(controller.strings.navHome, 'Home');
      expect(store.saveCount, 1);
      expect(notifications, 1);

      // A fresh controller over the same store restores the choice.
      final restored = LanguageController(store);
      await restored.load();
      expect(restored.language, AppLanguage.en);
      expect(restored.textDirection, TextDirection.ltr);

      // Toggle cycles ar -> en -> id -> ar.
      await controller.toggle();
      expect(controller.language, AppLanguage.id);
      await controller.toggle();
      expect(controller.language, AppLanguage.ar);
      controller.dispose();
      restored.dispose();
    });
  });

  group('widgets', () {
    testWidgets('switcher flips language, strings, and direction', (
      tester,
    ) async {
      final store = MemoryLanguageStore();
      final controller = LanguageController(store);
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => AppLanguageScope(
              language: controller.language,
              child: LocalizedDirectionality(
                language: controller.language,
                child: Scaffold(
                  body: Builder(
                    builder: (context) => Column(
                      children: [
                        Text(context.strings.navHome),
                        LanguageSwitcher(controller: controller),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('الرئيسية'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('الرئيسية'))),
        TextDirection.rtl,
      );

      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();

      expect(controller.language, AppLanguage.en);
      expect(store.saveCount, 1);
      expect(find.text('Home'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('Home'))),
        TextDirection.ltr,
      );
      // Native names stay visible in both directions.
      expect(find.text('العربية'), findsOneWidget);
      controller.dispose();
    });

    testWidgets('context.strings falls back to Arabic without a scope', (
      tester,
    ) async {
      late AppStrings captured;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              captured = context.strings;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(captured.navWorship, 'العبادة');
    });
  });

  group('main screens wiring', () {
    testWidgets('app: Arabic RTL by default, English LTR after switch', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final controller = LanguageController.instance;
      await controller.setLanguage(AppLanguage.ar);
      // Pre-load the local mushaf asset on the real clock so the
      // Mushaf tab renders its loaded state inside the fake-async test.
      await tester.runAsync(() => QuranData.load());
      await tester.pumpWidget(const MuaalemApp());
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // أول فتح: ترحيب البطاقة وحده بلا «أهلًا بك» مكررة فوقه؛
      // بعد التخطي تعود ترويسة الرئيسية.
      expect(find.text('أهلًا بك في إصغاء'), findsOneWidget);
      expect(find.text('أهلًا بك'), findsNothing);
      expect(find.text('الرئيسية'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('أهلًا بك في إصغاء'))),
        TextDirection.rtl,
      );
      await tester.tap(find.byKey(const ValueKey('onboardingSkip')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('أهلًا بك'), findsOneWidget);

      await controller.setLanguage(AppLanguage.en);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Welcome'), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('أهلًا بك'), findsNothing);
      expect(
        Directionality.of(tester.element(find.text('Welcome'))),
        TextDirection.ltr,
      );

      // Tasmee: riwaya chips and hints follow the UI language, and the
      // Hafs-only rule still keys on the stable id, not the label.
      await tester.tap(find.text('Tasmee'));
      // One real session (no demo card): wait for local data, then the
      // single riwaya selector and start button are in English.
      for (var i = 0; i < 40 && find.text('Hafs').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      expect(find.text('Hafs'), findsOneWidget);
      expect(find.text('Tap to start tasmee'), findsNothing);
      expect(find.text('Start the tasmee session'), findsOneWidget);
      await tester.ensureVisible(find.text('Warsh'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Warsh'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.textContaining('AI correction is not available for Warsh'),
        findsOneWidget,
      );
      // Manual session remains available for non-Hafs riwayat.
      expect(find.text('Start the tasmee session'), findsOneWidget);

      // Mushaf: tabs/search hint in English once local data loads.
      await tester.tap(find.text('Mushaf'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.text('Surahs'), findsOneWidget);
      expect(find.text('Bookmarks'), findsOneWidget);

      // Progress title/subtitle in English.
      await tester.tap(find.text('Progress'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.text(
          'Your journey is saved on your device — no account, no pressure.',
        ),
        findsOneWidget,
      );

      await controller.setLanguage(AppLanguage.ar);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('الرئيسية'), findsOneWidget);
    });

    testWidgets('settings: English LTR, switch back to Arabic RTL', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = LanguageController.instance;
      await controller.setLanguage(AppLanguage.en);
      await tester.pumpWidget(
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) => MaterialApp(
            builder: (context, child) => AppLanguageScope(
              language: controller.language,
              child: LocalizedDirectionality(
                language: controller.language,
                child: child!,
              ),
            ),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final title in const [
        'Settings',
        'Language',
        'Mushaf font',
        'Prayer times & notifications',
        'Downloads & cache',
        'Backup & restore',
        'Privacy & your data',
        'Egypt',
      ]) {
        expect(find.text(title), findsWidgets, reason: title);
      }
      expect(
        Directionality.of(tester.element(find.text('Mushaf font'))),
        TextDirection.ltr,
      );
      // Quran preview text stays RTL even in the English UI.
      final preview = find.byKey(const ValueKey('settings-mushaf-preview'));
      expect(Directionality.of(tester.element(preview)), TextDirection.rtl);

      await tester.tap(find.text('العربية'));
      await tester.pumpAndSettle();
      expect(find.text('الإعدادات'), findsWidgets);
      expect(find.text('خط المصحف'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('خط المصحف'))),
        TextDirection.rtl,
      );
      expect(controller.language, AppLanguage.ar);
    });

    test('settings templates format cleanly in both languages', () {
      for (final s in [AppStrings.ar, AppStrings.en]) {
        final body = s.fmt(s.settingsDeleteAllBodyTemplate, {
          'downloads': s.settingsDeleteDownloadsSegment,
        });
        expect(body, isNot(contains('{')));
        expect(
          s.fmt(s.settingsCacheClearedTemplate, {
            'size': '1 MB',
            'count': 2,
            'skipped': '',
          }),
          isNot(contains('{')),
        );
      }
      expect(AppStrings.en.settingsDeleteTypeWord, 'DELETE');
      expect(AppStrings.ar.settingsDeleteTypeWord, 'حذف');
    });

    test('settings logic messages exist in English too', () {
      for (final item in kLocalDataRegistry) {
        expect(item.titleEnglish.trim(), isNotEmpty, reason: item.key);
        expect(item.descriptionEnglish.trim(), isNotEmpty, reason: item.key);
      }
      const e = BackupException('عربي', 'English');
      expect(e.messageFor(english: true), 'English');
      expect(e.messageFor(english: false), 'عربي');
      const parsed = ParsedBackup(
        version: 1,
        exportedAt: null,
        entries: {'isghaa.language.v1': 'en'},
        downloads: [],
      );
      expect(parsed.summaryFor(english: true), contains('Interface language'));
      expect(parsed.summaryArabic, contains('لغة الواجهة'));
      const report = WipeReport(
        prefsKeysRemoved: 3,
        downloadsDeleted: false,
        notificationsCancelled: 0,
        filesDeleted: 1,
        errorsArabic: [],
        warningsArabic: ['تحذير'],
        warningsEnglish: ['warning'],
      );
      expect(report.summaryFor(english: true), contains('warning'));
      expect(report.summaryArabic, contains('تحذير'));
    });

    testWidgets('embedded main-screen components follow English LTR', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final data = await tester.runAsync(() => QuranData.load());
      Widget harness(Widget child) => MaterialApp(
        home: AppLanguageScope(
          language: AppLanguage.en,
          child: LocalizedDirectionality(
            language: AppLanguage.en,
            child: Scaffold(body: SingleChildScrollView(child: child)),
          ),
        ),
      );

      await tester.pumpWidget(harness(TasmeeSessionView(data: data!)));
      await tester.pump();
      expect(find.text('New tasmee session'), findsOneWidget);
      expect(find.text('Start the tasmee session'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('New tasmee session'))),
        TextDirection.ltr,
      );

      await tester.pumpWidget(harness(WirdPage(data: data)));
      await tester.pump();
      // إنشاء الخطة في صفحة مستقلة لا على شاشة الورد.
      expect(find.text('New khatma plan'), findsOneWidget);
      expect(find.text('Start the khatma'), findsNothing);
      await tester.ensureVisible(find.text('New khatma plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'New khatma plan'));
      await tester.pumpAndSettle();
      expect(find.text('Start the khatma'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(harness(HifzTodayPage(data: data)));
      await tester.pump();
      expect(find.text('New memorization plan'), findsOneWidget);
      expect(find.text('Start the plan'), findsOneWidget);
    });
  });
}
