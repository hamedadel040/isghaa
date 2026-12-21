// i18n completeness/overflow guards (2026-12-19 layer review).
//
// What the older suites already pin: AppStrings key equality and
// Indonesian completeness (i18n_indonesian_test), wrapped .tr/.trf
// coverage (i18n_subpages_test), terminology bans
// (terminology_test), 360dp/200% main-screen overflow
// (core_screens_a11y_test). This file closes the gaps that review
// found: English had no Arabic-script/digit guard (four English
// strings shipped Arabic-Indic digits), Arabic percent/digit
// policy was unenforced, fmt/trf leaked Western digits into the
// Arabic UI, labels reached through variables (section/topic labels,
// adhkar category titles, generated quiz questions) fell back to
// Arabic in English/Indonesian, and overflow was untested at
// 320dp, in Indonesian, and on the drawer/subpages.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/about_page.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hadith.dart' hide normalizeArabic;
import 'package:muaalem_app/hijri_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/language_switcher.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/quiz_page.dart';
import 'package:muaalem_app/settings_page.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/zakat_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _arabic = RegExp(r'[\u0621-\u064A]');
final _arabicDigits = RegExp(r'[\u0660-\u0669\u06F0-\u06F9]');

Map<String, int> _placeholderCounts(String s) {
  final counts = <String, int>{};
  for (final m in RegExp(r'\{(\w+)\}').allMatches(s)) {
    counts[m.group(1)!] = (counts[m.group(1)!] ?? 0) + 1;
  }
  return counts;
}

void main() {
  group('English completeness (mirror of the Indonesian guards)', () {
    test('no English AppStrings value is Arabic or Arabic-digit', () {
      for (final entry in AppStrings.en.asMap.entries) {
        expect(
          _arabic.hasMatch(entry.value),
          isFalse,
          reason: 'en.${entry.key} still Arabic: ${entry.value}',
        );
        expect(
          _arabicDigits.hasMatch(entry.value),
          isFalse,
          reason: 'en.${entry.key} Arabic-Indic digits: ${entry.value}',
        );
      }
    });

    test('no English gettext value uses Arabic-Indic digits', () {
      // Regression: '(٠–٦٢٣٦)' and '(٢٫٥٪)' shipped in English.
      for (final entry in kEnglishUi.entries) {
        expect(
          _arabicDigits.hasMatch(entry.value),
          isFalse,
          reason: '${entry.key} -> ${entry.value}',
        );
      }
      expect('احسب التقدير (٢٫٥٪)'.tr(AppLanguage.en), contains('2.5%'));
    });

    test('English templates keep placeholder multisets', () {
      for (final key in AppStrings.ar.asMap.keys) {
        expect(
          _placeholderCounts(AppStrings.en.asMap[key]!),
          _placeholderCounts(AppStrings.ar.asMap[key]!),
          reason: key,
        );
      }
    });

    test('English canonical terms, no rejected variants', () {
      final banned = [
        RegExp(r'\btasmi\b', caseSensitive: false),
        RegExp(r'\bkhatmah\b', caseSensitive: false),
        RegExp(r'\bazkar\b|\bathkar\b', caseSensitive: false),
        RegExp(r'\bmoshaf\b', caseSensitive: false),
        RegExp(r'\btajwid\b', caseSensitive: false),
        RegExp(r'\bwirid\b', caseSensitive: false),
        RegExp(r'\bhadeeth\b', caseSensitive: false),
        RegExp(r'\btafseer\b', caseSensitive: false),
        RegExp(r'\bMeccan\b|\bMedinan\b'),
      ];
      for (final value in [
        ...AppStrings.en.asMap.values,
        ...kEnglishUi.values,
      ]) {
        for (final pattern in banned) {
          expect(pattern.hasMatch(value), isFalse, reason: value);
        }
      }
      expect(AppStrings.en.navTasmee, 'Tasmee');
      expect(AppStrings.en.mushafMeccan, 'Makki');
      expect(AppStrings.en.mushafMedinan, 'Madani');
    });

    test('Indonesian is not a copy of English (long strings)', () {
      // Proper names/titles may legitimately match; anything else
      // identical and long is an untranslated copy-paste.
      const allowed = {
        'التفسير الميسر',
        'التفسير الميسر — الجزء {0} — ',
        'سورة {0} — {1} — ',
        'محمد صديق المنشاوي',
        'محمود خليل الحصري',
        'مشاري راشد العفاسي',
        '{0} • {1} • ×{2}',
        'الجزء {0}',
        'سورة {0} • آية {1}',
      };
      for (final entry in kEnglishUi.entries) {
        if (entry.value.length > 15 &&
            kIndonesianUi[entry.key] == entry.value) {
          expect(allowed, contains(entry.key), reason: entry.key);
        }
      }
    });
  });

  group('Arabic digit/percent policy (terminology §6)', () {
    test('Arabic percent is ٪, never Latin %', () {
      for (final entry in AppStrings.ar.asMap.entries) {
        expect(
          entry.value.contains('%'),
          isFalse,
          reason: 'ar.${entry.key}: ${entry.value}',
        );
      }
      expect(AppStrings.ar.wirdProgressTemplate, contains('٪'));
    });

    test('Western digits in Arabic only for versions/coords/tech', () {
      const allowed = {
        'mushafSourceNote', // CC BY 3.0
        'settingsBackupSubtitle', // Argon2id + XChaCha20-Poly1305
        'locationLatitudeLabel', // coordinate input range
        'locationLongitudeLabel',
      };
      for (final entry in AppStrings.ar.asMap.entries) {
        if (RegExp(r'[0-9]').hasMatch(entry.value)) {
          expect(allowed, contains(entry.key), reason: entry.key);
        }
      }
    });

    test('fmt/trf localize numeric args, strings stay verbatim', () {
      // Regression: raw numeric args rendered Western digits in the
      // Arabic UI (wird day/percent, adhkar counters, quiz scores).
      expect(
        AppStrings.ar.fmt(AppStrings.ar.wirdTodayTemplate, {'day': 3}),
        contains('٣'),
      );
      expect(
        AppStrings.ar.fmt(AppStrings.ar.wirdProgressTemplate, {'percent': 40}),
        'تقدم الختمة: ٤٠٪',
      );
      expect(
        AppStrings.en.fmt(AppStrings.en.wirdProgressTemplate, {'percent': 40}),
        contains('40%'),
      );
      expect(
        AppStrings.id.fmt('{value}', {'value': 2.5}),
        '2,5',
        reason: 'Indonesian decimal comma',
      );
      // String args (names, versions, coordinates) are untouched.
      expect(AppStrings.ar.fmt('{v}', {'v': '1.2.3'}), '1.2.3');
      expect('سؤال {0} من {1}'.trf(AppLanguage.ar, [2, 10]), contains('٢'));
      expect('سؤال {0} من {1}'.trf(AppLanguage.en, [2, 10]), contains('2'));
      expect(
        '{0}'.trf(AppLanguage.ar, ['{0}']),
        '{0}',
        reason: 'placeholder-looking string arg stays verbatim',
      );
    });

    test('ayah count noun agreement in all three languages', () {
      expect(AppStrings.ar.ayahCount(1), 'آية واحدة');
      expect(AppStrings.ar.ayahCount(2), 'آيتان');
      expect(AppStrings.ar.ayahCount(5), '٥ آيات');
      expect(AppStrings.ar.ayahCount(10), '١٠ آيات');
      expect(AppStrings.ar.ayahCount(11), '١١ آية');
      expect(AppStrings.ar.ayahCount(286), '٢٨٦ آية');
      expect(AppStrings.en.ayahCount(1), '1 ayah');
      expect(AppStrings.en.ayahCount(5), '5 ayahs');
      expect(AppStrings.id.ayahCount(1), '1 ayat');
      expect(AppStrings.id.ayahCount(5), '5 ayat');
    });
  });

  group('open-source wording never reaches ordinary users', () {
    test('no مفتوح المصدر / open source / sumber terbuka in UI strings', () {
      final pattern = RegExp(
        r'مفتوح المصدر|open[ -]source|sumber terbuka',
        caseSensitive: false,
      );
      for (final strings in [AppStrings.ar, AppStrings.en, AppStrings.id]) {
        for (final entry in strings.asMap.entries) {
          expect(
            pattern.hasMatch(entry.value),
            isFalse,
            reason: '${strings.appLanguage.code}.${entry.key}',
          );
        }
      }
      for (final map in [kEnglishUi, kIndonesianUi]) {
        for (final entry in map.entries) {
          expect(pattern.hasMatch(entry.value), isFalse, reason: entry.key);
        }
      }
    });
  });

  group('labels reached through variables are translated', () {
    test('level and topic labels exist in both maps', () {
      // Regression: حديث/تجويد chips rendered Arabic in en/id.
      for (final label in const [
        'مبتدئ',
        'متوسط',
        'متقدم',
        'حافظ',
        'قرآن',
        'حديث',
        'فقه',
        'تجويد',
        'سيرة',
        'أذكار',
      ]) {
        expect(kEnglishUi, contains(label), reason: 'en: $label');
        expect(kIndonesianUi, contains(label), reason: 'id: $label');
        expect(
          _arabic.hasMatch(label.tr(AppLanguage.en)),
          isFalse,
          reason: label,
        );
        expect(
          _arabic.hasMatch(label.tr(AppLanguage.id)),
          isFalse,
          reason: label,
        );
      }
      expect('حديث'.tr(AppLanguage.en), 'Hadith');
      expect('تجويد'.tr(AppLanguage.id), 'Tajwid');
    });

    test('adhkar category titles are translated', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final data = await AdhkarData.load();
      expect(data.categories, isNotEmpty);
      for (final category in data.categories) {
        expect(kEnglishUi, contains(category.title), reason: category.id);
        expect(kIndonesianUi, contains(category.title), reason: category.id);
      }
      expect('أذكار الصباح'.tr(AppLanguage.en), 'Morning adhkar');
      expect('أذكار الصباح'.tr(AppLanguage.id), 'Zikir pagi');
    });

    test(
      'generated quiz questions localize chrome, quote stays Arabic',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        final quran = await QuranData.load();
        final adhkar = await AdhkarData.load();
        final hadith = await HadithData.load();
        final tafsir = await TafsirData.load();
        final questions = QuizGenerator(
          quran: quran,
          adhkar: adhkar,
          hadith: hadith,
          tafsir: tafsir,
          seed: 7,
        ).generate(count: 33, difficulty: QuizDifficulty.medium);
        expect(questions.length, greaterThanOrEqualTo(16));
        final types = questions.map((q) => q.type).toSet();
        expect(types.length, greaterThanOrEqualTo(9), reason: '$types');
        for (final q in questions) {
          for (final language in [AppLanguage.en, AppLanguage.id]) {
            final prompt = q.promptFor(language);
            expect(prompt.trim(), isNotEmpty, reason: q.id);
            expect(
              _arabic.hasMatch(prompt),
              isFalse,
              reason: '${language.code} prompt ${q.id}: $prompt',
            );
            // Dhikr sources cite the reference book by its Arabic
            // name (حصن المسلم) — a proper-name citation, kept
            // as-is; everything around it is localized.
            if (q.type == QuizQuestionType.dhikrCompletion ||
                q.type == QuizQuestionType.dhikrRepeat) {
              expect(
                q.sourceFor(language),
                contains(
                  language == AppLanguage.en ? 'local adhkar' : 'zikir lokal',
                ),
                reason: '${language.code} source ${q.id}',
              );
            } else if (q.type == QuizQuestionType.ayahMeaning) {
              // Tafsir attribution is a republication citation kept
              // verbatim; the chrome around it is localized.
              expect(
                q.sourceFor(language),
                contains(tafsir.source.attribution),
              );
            } else {
              expect(
                _arabic.hasMatch(q.sourceFor(language)),
                isFalse,
                reason:
                    '${language.code} source ${q.id}: ${q.sourceFor(language)}',
              );
            }
            // Explanation chrome is localized; a quoted ayah/dhikr
            // inside it stays Arabic by design.
            expect(
              q.explanationFor(language),
              isNot(q.explanation),
              reason: '${language.code} explanation ${q.id}',
            );
            final options = q.optionsFor(language);
            expect(options.length, q.options.length, reason: q.id);
            if (q.type != QuizQuestionType.ayahCompletion &&
                q.type != QuizQuestionType.dhikrCompletion &&
                q.type != QuizQuestionType.hadithCompletion &&
                q.type != QuizQuestionType.ayahMeaning) {
              for (final option in options) {
                expect(
                  _arabic.hasMatch(option),
                  isFalse,
                  reason: '${language.code} option ${q.id}: $option',
                );
              }
            }
            expect(
              q.correctOptionFor(language),
              options[q.correctIndex],
              reason: q.id,
            );
          }
          // Arabic chrome digits are Arabic-Indic via trf (pinned
          // in the fmt/trf test above); a cited reference inside
          // the explanation (حصن المسلم 93) keeps its source form.
        }
      },
    );
  });

  group('overflow: 320dp, 200% text, all three languages', () {
    for (final language in AppLanguage.values) {
      testWidgets('app tabs + drawer ${language.code}', (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = LanguageController.instance;
        await controller.setLanguage(language);
        addTearDown(() => controller.setLanguage(AppLanguage.ar));
        await tester.runAsync(() => QuranData.load());
        await tester.pumpWidget(const MuaalemApp());
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull, reason: 'home');

        final s = language.strings;
        for (final label in [
          s.navMushaf,
          s.navTasmee,
          s.navProgress,
          s.navWorship,
          s.navHome,
        ]) {
          final finder = find.text(label);
          expect(finder, findsWidgets, reason: 'nav $label');
          await tester.tap(finder.first, warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.takeException(), isNull, reason: 'tab $label');
        }

        final state = tester.state<ScaffoldState>(find.byType(Scaffold).first);
        state.openDrawer();
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull, reason: 'drawer');
        await tester.drag(
          find.byType(Scrollable).last,
          const Offset(0, -800),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: 'drawer scroll');
      });

      testWidgets('subpages ${language.code}', (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.runAsync(() => QuranData.load());
        final pages = <String, Widget>{
          'settings': const SettingsPage(),
          'quiz': const QuizPage(),
          'zakat': const ZakatPage(),
          'hijri': HijriPage(today: DateTime(2026, 12, 19)),
          'about': const AboutPage(),
          'switcher': Scaffold(
            body: LanguageSwitcher(
              controller: LanguageController(MemoryLanguageStore(language)),
            ),
          ),
        };
        for (final entry in pages.entries) {
          await tester.pumpWidget(
            MaterialApp(
              home: AppLanguageScope(
                language: language,
                child: LocalizedDirectionality(
                  language: language,
                  child: MediaQuery(
                    data: const MediaQueryData(
                      textScaler: TextScaler.linear(2),
                    ),
                    child: entry.value,
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 500));
          expect(
            tester.takeException(),
            isNull,
            reason: '${language.code} ${entry.key}',
          );
          final scrollable = find.byType(Scrollable);
          if (scrollable.evaluate().isNotEmpty) {
            await tester.drag(
              scrollable.first,
              const Offset(0, -600),
              warnIfMissed: false,
            );
            await tester.pump(const Duration(milliseconds: 300));
            expect(
              tester.takeException(),
              isNull,
              reason: '${language.code} ${entry.key} scroll',
            );
          }
        }
      });
    }
  });
}
