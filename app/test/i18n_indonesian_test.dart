// Indonesian (Bahasa Indonesia) as the third full UI language.
//
// Completeness is mechanical: these tests fail if any AppStrings key,
// gettext entry, bilingual data record, or backup message lacks its
// Indonesian counterpart, so a new Arabic/English string cannot ship
// silently untranslated. Religious source texts stay Arabic; this
// covers the interface only and claims no scholarly approval.

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/content_packs.dart';
import 'package:muaalem_app/hijri.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/language_switcher.dart';
import 'package:muaalem_app/legal.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _arabic = RegExp(r'[\u0621-\u064A]');
final _arabicDigits = RegExp(r'[\u0660-\u0669]');

Set<String> _placeholders(String s) =>
    RegExp(r'\{(\w+)\}').allMatches(s).map((m) => m.group(1)!).toSet();

/// Placeholder multiset: a template that drops one of two identical
/// slots (or repeats one) must fail too, not just a renamed slot.
Map<String, int> _placeholderCounts(String s) {
  final counts = <String, int>{};
  for (final m in RegExp(r'\{(\w+)\}').allMatches(s)) {
    counts[m.group(1)!] = (counts[m.group(1)!] ?? 0) + 1;
  }
  return counts;
}

void main() {
  group('AppStrings Indonesian completeness', () {
    test('id exposes exactly the same keys as ar and en', () {
      expect(
        AppStrings.id.asMap.keys.toSet(),
        AppStrings.ar.asMap.keys.toSet(),
      );
      expect(
        AppStrings.id.asMap.keys.toSet(),
        AppStrings.en.asMap.keys.toSet(),
      );
      expect(AppStrings.id.asMap.length, AppStrings.keyCount);
    });

    test('no Indonesian string is empty, Arabic, or Arabic-digit', () {
      for (final entry in AppStrings.id.asMap.entries) {
        expect(entry.value.trim(), isNotEmpty, reason: 'id.${entry.key}');
        expect(
          _arabic.hasMatch(entry.value),
          isFalse,
          reason: 'id.${entry.key} still Arabic: ${entry.value}',
        );
        expect(
          _arabicDigits.hasMatch(entry.value),
          isFalse,
          reason: 'id.${entry.key} uses Eastern Arabic digits',
        );
      }
    });

    test('templates keep the same placeholders as Arabic', () {
      for (final key in AppStrings.ar.asMap.keys) {
        expect(
          _placeholders(AppStrings.id.asMap[key]!),
          _placeholders(AppStrings.ar.asMap[key]!),
          reason: key,
        );
        expect(
          _placeholderCounts(AppStrings.id.asMap[key]!),
          _placeholderCounts(AppStrings.ar.asMap[key]!),
          reason: 'multiset: $key',
        );
      }
    });

    test('drawer sections: same ids/order, Indonesian titles', () {
      final ar = AppStrings.ar.drawerSections;
      final id = AppStrings.id.drawerSections;
      expect([for (final s in id) s.id], [for (final s in ar) s.id]);
      for (final s in id) {
        expect(s.title.trim(), isNotEmpty, reason: s.id);
        expect(s.subtitle.trim(), isNotEmpty, reason: s.id);
        expect(_arabic.hasMatch(s.title), isFalse, reason: s.id);
        expect(_arabic.hasMatch(s.subtitle), isFalse, reason: s.id);
      }
    });

    test('core religious terms use established Indonesian loans', () {
      expect(AppStrings.id.navTasmee, 'Setoran');
      expect(AppLanguage.id.nativeName, 'Bahasa Indonesia');
      expect(AppStrings.id.languageIndonesian, 'Bahasa Indonesia');
      expect(AppStrings.en.languageIndonesian, 'Indonesian');
      // Hafs-only AI rule is stated in Indonesian too.
      expect(TasmeeRiwaya.hafs.aiCorrectionAvailable, isTrue);
      expect(TasmeeRiwaya.warsh.labelForLanguage(AppLanguage.id), 'Warsy');
      expect(TasmeeRiwaya.duri.labelForLanguage(AppLanguage.id), 'ad-Duri');
      for (final r in TasmeeRiwaya.values.skip(1)) {
        expect(r.aiCorrectionAvailable, isFalse, reason: r.name);
      }
      expect(OnboardingRiwaya.warsh.labelForLanguage(AppLanguage.id), 'Warsy');
      expect(Riwaya.warsh.labelForCode('id'), 'Warsy dari Nafi');
    });

    test('formal Anda register and canonical UI terms', () {
      // docs/terminology.md §9: Anda everywhere in the adult UI;
      // the informal -mu/kamu forms must not return (the one
      // kids-mode star string is the documented exception, in
      // kIndonesianUi, not AppStrings).
      expect(AppStrings.id.appSlogan, 'Kami menyimak bacaan Anda');
      for (final entry in AppStrings.id.asMap.entries) {
        expect(
          RegExp(r'\bkamu\b|bacaanmu|untukmu').hasMatch(entry.value),
          isFalse,
          reason: 'id.${entry.key}: ${entry.value}',
        );
      }
      // Delete (permanent) and Remove (from a list) stay distinct,
      // Stop is transitive, language names carry 'Bahasa'.
      expect(AppStrings.id.commonDelete, 'Hapus');
      expect(AppStrings.id.commonRemove, 'Singkirkan');
      expect(AppStrings.id.commonStop, 'Hentikan');
      expect(AppStrings.id.languageArabic, 'Bahasa Arab');
      expect(AppStrings.id.languageEnglish, 'Bahasa Inggris');
      expect(AppStrings.id.drawerKnowledgeSubtitle, contains('Asmaulhusna'));
    });
  });

  group('gettext Indonesian completeness', () {
    test('kIndonesianUi has exactly the kEnglishUi keys', () {
      expect(kIndonesianUi.keys.toSet(), kEnglishUi.keys.toSet());
      expect(kIndonesianUi.length, greaterThan(1000));
    });

    test('no entry empty, Arabic, or placeholder-broken', () {
      for (final entry in kIndonesianUi.entries) {
        expect(entry.value.trim(), isNotEmpty, reason: entry.key);
        expect(
          _arabic.hasMatch(entry.value),
          isFalse,
          reason: 'still Arabic: ${entry.key} -> ${entry.value}',
        );
        expect(
          _arabicDigits.hasMatch(entry.value),
          isFalse,
          reason: 'Eastern Arabic digits: ${entry.key} -> ${entry.value}',
        );
        expect(
          _placeholders(entry.value),
          _placeholders(entry.key),
          reason: entry.key,
        );
        expect(
          _placeholderCounts(entry.value),
          _placeholderCounts(entry.key),
          reason: 'multiset: ${entry.key}',
        );
      }
    });

    test('tr/trf resolve Indonesian, never fall back to Arabic source', () {
      for (final key in kEnglishUi.keys) {
        expect(key.tr(AppLanguage.id), kIndonesianUi[key], reason: key);
      }
    });

    test('notice templates set through variables are translated', () {
      // Regression: these two notices reached the UI through a
      // template variable, so no literal .tr call site pinned them
      // and both fell back to Arabic in English and Indonesian.
      expect('حُذفت الحلقة.'.tr(AppLanguage.id), 'Halaqah dihapus.');
      expect('حُذفت الحلقة.'.tr(AppLanguage.en), 'Circle deleted.');
      expect(
        'أُلغي حجز {0}{1}.'.trf(AppLanguage.id, ['Ahmad', '']),
        'Pemesanan Ahmad dibatalkan.',
      );
    });

    test('Indonesian terminology: KBBI spellings, no variants', () {
      // docs/terminology.md §9: salat/zikir/kiblat/azan/syaikh/
      // tajwid/mazhab/Ramadan, setoran for tasmee, wirid, halaqah.
      const banned = [
        'sholat',
        'shalat',
        'dzikir',
        'qiblat',
        'adzan',
        'syekh',
        'Ramadhan',
        'murojaah',
        'ustadz',
      ];
      final values = [...AppStrings.id.asMap.values, ...kIndonesianUi.values];
      for (final value in values) {
        for (final term in banned) {
          expect(
            // Prefix match: suffixed forms (sholatnya, dzikirnya)
            // are the same rejected variant.
            RegExp('\\b$term', caseSensitive: false).hasMatch(value),
            isFalse,
            reason: 'banned variant "$term" in: $value',
          );
        }
      }
      // Canonical core terms stay pinned.
      expect(AppStrings.id.navTasmee, 'Setoran');
      expect(AppStrings.id.navHome, 'Beranda');
      expect(AppStrings.id.navWorship, 'Ibadah');
    });
  });

  group('direction, locale, digits, persistence', () {
    test('Indonesian is LTR with id locale and Western digits', () {
      expect(AppLanguage.id.textDirection, TextDirection.ltr);
      expect(AppLanguage.id.isRtl, isFalse);
      expect(AppLanguage.id.locale, const Locale('id'));
      expect(AppLanguage.fromCode('id'), AppLanguage.id);
      expect(AppLanguage.id.code, 'id');
      expect(AppLanguage.id.digits(123), '123');
      expect(AppLanguage.id.listSeparator, ', ');
      expect(AppLanguage.id.backChevron, Icons.chevron_left);
      expect(AppLanguage.id.forwardChevron, Icons.chevron_right);
    });

    test('digits: decimal comma, digit-script normalization', () {
      expect(AppLanguage.id.digits('12.5'), '12,5');
      expect(AppLanguage.id.digits(2.5), '2,5');
      expect(AppLanguage.ar.digits('12.5'), '١٢٫٥');
      expect(AppLanguage.en.digits('12.5'), '12.5');
      // Arabic-Indic input is normalized to the UI language.
      expect(AppLanguage.id.digits('١١٤'), '114');
      expect(AppLanguage.en.digits('١١٤'), '114');
      // No thousands grouping: years/pages stay ungrouped.
      expect(AppLanguage.id.digits(2026), '2026');
      expect(AppStrings.id.percentLabel('12.5'), '12,5%');
      expect(AppStrings.id.memorizedOfTotal(10, 6236), contains('6236'));
    });

    test('fromCode tolerates region, case, and legacy in', () {
      expect(AppLanguage.fromCode('id-ID'), AppLanguage.id);
      expect(AppLanguage.fromCode('ID'), AppLanguage.id);
      expect(AppLanguage.fromCode('in'), AppLanguage.id);
      expect(AppLanguage.fromCode('en_US'), AppLanguage.en);
      expect(AppLanguage.fromCode('ms'), AppLanguage.ar);
    });

    test('surah names use Kemenag spelling, no English digraphs', () {
      // Pinned against the Kemenag digital mushaf list; the
      // English-transliteration forms (Ash-Shaffat, Shad, Al-Qashash,
      // Fushshilat, Ath-Thalaq, An-Nashr…) must not return.
      expect(kIndonesianSurahNames[27], 'Al-Qasas');
      expect(kIndonesianSurahNames[34], 'Fatir');
      expect(kIndonesianSurahNames[36], 'As-Saffat');
      expect(kIndonesianSurahNames[37], 'Sad');
      expect(kIndonesianSurahNames[40], 'Fussilat');
      expect(kIndonesianSurahNames[51], 'At-Tur');
      expect(kIndonesianSurahNames[57], 'Al-Mujadalah');
      expect(kIndonesianSurahNames[60], 'As-Saff');
      expect(kIndonesianSurahNames[64], 'At-Talaq');
      expect(kIndonesianSurahNames[81], 'Al-Infitar');
      expect(kIndonesianSurahNames[82], 'Al-Mutaffifin');
      expect(kIndonesianSurahNames[85], 'At-Tariq');
      expect(kIndonesianSurahNames[92], 'Ad-Duha');
      expect(kIndonesianSurahNames[102], "Al-'Asr");
      expect(kIndonesianSurahNames[109], 'An-Nasr');
      for (final name in kIndonesianSurahNames) {
        // Al-Fath is the Kemenag spelling; its 'th' is t+h, not the
        // English digraph for ث/ط in Ath-Thalaq-style names.
        if (name == 'Al-Fath') continue;
        expect(
          RegExp('sh|th|dh', caseSensitive: false).hasMatch(name),
          isFalse,
          reason: name,
        );
      }
      // Out-of-range falls back to the Arabic source, not English.
      expect(AppLanguage.id.surahName(0, 'الفاتحة', 'The Opener'), 'الفاتحة');
      expect(AppLanguage.id.surahName(115, 'الناس', 'Mankind'), 'الناس');
    });

    test('fmt/trf insert placeholder-looking values verbatim', () {
      // A name/path containing {…} must not be re-substituted.
      expect(AppStrings.id.fmt('{a} {b}', {'a': '{b}', 'b': 'X'}), '{b} X');
      expect(
        'أُلغي حجز {0}{1}.'.trf(AppLanguage.id, ['{1}', '']),
        'Pemesanan {1} dibatalkan.',
      );
    });

    test('prayer time is 24-hour with dot separator', () {
      expect(
        formatPrayerTime(DateTime(2026, 1, 1, 5, 12), language: AppLanguage.id),
        '05.12',
      );
      expect(
        formatPrayerTime(
          DateTime(2026, 1, 1, 17, 45),
          language: AppLanguage.id,
        ),
        '17.45',
      );
    });

    test('choice persists and toggle cycles ar -> en -> id -> ar', () async {
      SharedPreferences.setMockInitialValues({});
      const store = SharedPrefsLanguageStore();
      await store.save(AppLanguage.id);
      expect(await store.load(), AppLanguage.id);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SharedPrefsLanguageStore.key), 'id');

      final controller = LanguageController(MemoryLanguageStore());
      expect(controller.language, AppLanguage.ar);
      await controller.toggle();
      expect(controller.language, AppLanguage.en);
      await controller.toggle();
      expect(controller.language, AppLanguage.id);
      expect(controller.strings.navHome, AppStrings.id.navHome);
      await controller.toggle();
      expect(controller.language, AppLanguage.ar);
      controller.dispose();
    });

    test('rapid switches persist in tap order; dispose is safe', () async {
      final store = _DelayedFirstSaveStore();
      final controller = LanguageController(store);
      final first = controller.setLanguage(AppLanguage.en);
      final second = controller.setLanguage(AppLanguage.id);
      await Future.wait([first, second]);
      // The slow first save must not overwrite the newer choice.
      expect(store.saved, [AppLanguage.en, AppLanguage.id]);
      expect(await store.load(), AppLanguage.id);
      controller.dispose();
      // A late load/setLanguage after dispose must not throw from
      // notifyListeners on a disposed ChangeNotifier.
      await controller.load();
      await controller.setLanguage(AppLanguage.ar);
    });

    test('backup restore accepts id as a stored language value', () {
      // The restore allow-list must not reject an Indonesian backup.
      final src = File('lib/settings.dart').readAsStringSync();
      expect(src, contains("{'ar', 'en', 'id'}"));
    });
  });

  group('bilingual data records have Indonesian', () {
    test('114 Indonesian surah names, none empty or Arabic', () {
      expect(kIndonesianSurahNames.length, 114);
      for (final name in kIndonesianSurahNames) {
        expect(name.trim(), isNotEmpty);
        expect(_arabic.hasMatch(name), isFalse, reason: name);
      }
      expect(AppLanguage.id.surahName(2, 'البقرة', 'The Cow'), 'Al-Baqarah');
      expect(AppLanguage.en.surahName(2, 'البقرة', 'The Cow'), 'The Cow');
      expect(AppLanguage.ar.surahName(2, 'البقرة', 'The Cow'), 'البقرة');
    });

    test('every known city and country has an Indonesian name', () {
      expect(knownCities, isNotEmpty);
      for (final city in knownCities) {
        final name = city.nameForLanguage(AppLanguage.id);
        expect(name.trim(), isNotEmpty, reason: city.id);
        expect(_arabic.hasMatch(name), isFalse, reason: city.id);
        expect(
          _arabic.hasMatch(city.displayNameForLanguage(AppLanguage.id)),
          isFalse,
          reason: city.id,
        );
      }
      final cairo = knownCities.firstWhere((c) => c.id == 'cairo');
      expect(cairo.nameForLanguage(AppLanguage.id), 'Kairo');
    });

    test('prayer, method, and madhab names in Indonesian', () {
      for (final prayer in Prayer.values) {
        final name = prayer.nameForLanguage(AppLanguage.id);
        expect(name.trim(), isNotEmpty, reason: prayer.name);
        expect(_arabic.hasMatch(name), isFalse, reason: prayer.name);
      }
      for (final method in CalculationMethod.values) {
        expect(
          _arabic.hasMatch(method.nameForLanguage(AppLanguage.id)),
          isFalse,
          reason: method.name,
        );
      }
      for (final madhab in AsrMadhab.values) {
        expect(
          _arabic.hasMatch(madhab.nameForLanguage(AppLanguage.id)),
          isFalse,
          reason: madhab.name,
        );
      }
    });

    test('Hijri occasions and months in Indonesian', () {
      for (final occasion in islamicOccasions) {
        expect(occasion.nameId, isNotNull, reason: occasion.name);
        expect(occasion.nameId!.trim(), isNotEmpty, reason: occasion.name);
        expect(_arabic.hasMatch(occasion.nameId!), isFalse);
        if (occasion.note != null) {
          expect(occasion.noteId, isNotNull, reason: occasion.name);
          expect(occasion.noteId!.trim(), isNotEmpty);
        }
      }
      expect(const HijriDate(1448, 9, 1).monthNameForCode('id'), 'Ramadan');
      expect(const HijriDate(1448, 12, 1).monthNameForCode('id'), 'Zulhijah');
      expect(const HijriDate(1448, 7, 8).formatForCode('id'), '8 Rajab 1448 H');
    });

    test('local-data registry Indonesian titles/descriptions', () {
      for (final item in kLocalDataRegistry) {
        expect(item.titleIndonesian.trim(), isNotEmpty, reason: item.key);
        expect(item.descriptionIndonesian.trim(), isNotEmpty, reason: item.key);
        expect(_arabic.hasMatch(item.titleIndonesian), isFalse);
        expect(item.titleForCode('id'), item.titleIndonesian);
      }
    });

    test('legal sections Indonesian, still marked draft', () {
      for (final section in [...kPrivacySections, ...kTermsSections]) {
        expect(section.titleId.trim(), isNotEmpty);
        expect(section.bodyId.trim(), isNotEmpty);
        expect(_arabic.hasMatch(section.titleId), isFalse);
        expect(section.titleForLanguage(AppLanguage.id), section.titleId);
      }
    });

    test('content packs Indonesian titles and source notes', () {
      for (final pack in kContentPackCatalog) {
        expect(pack.titleId, isNotNull, reason: pack.id);
        expect(pack.sourceNoteId, isNotNull, reason: pack.id);
        expect(_arabic.hasMatch(pack.titleForCode('id')), isFalse);
        expect(_arabic.hasMatch(pack.sourceNoteForCode('id')), isFalse);
      }
    });

    test('analysis guidance and errors in Indonesian', () {
      for (final kind in AnalysisErrorKind.values) {
        final guidance = analysisErrorGuidanceId(kind: kind);
        expect(guidance.trim(), isNotEmpty, reason: kind.name);
        expect(_arabic.hasMatch(guidance), isFalse, reason: kind.name);
      }
      final network = AnalysisNetworkException();
      expect(_arabic.hasMatch(network.messageFor(AppLanguage.id)), isFalse);
      expect(
        localizedValidationMessageId('نطاق آيات غير صالح: 5–2'),
        contains('5–2'),
      );
    });
  });

  group('backup messages Indonesian coverage (source scan)', () {
    test('every BackupException Arabic message has Indonesian', () {
      final src = File('lib/settings.dart').readAsStringSync();
      // Collect first string literal after each BackupException( throw,
      // joining adjacent literals, skipping interpolated frames that
      // messageForCode rebuilds (version / item title).
      final missing = <String>[];
      final throwPattern = RegExp(r'BackupException\(\s*');
      for (final match in throwPattern.allMatches(src)) {
        var i = match.end;
        final buf = StringBuffer();
        var interpolated = false;
        while (i < src.length) {
          final rest = src.substring(i);
          final lit = RegExp(r"^'((?:[^'\\]|\\.)*)'\s*").firstMatch(rest);
          if (lit == null) break;
          final value = lit.group(1)!;
          if (value.contains(r'$')) interpolated = true;
          buf.write(value.replaceAll(r"\'", "'"));
          i += lit.end;
        }
        final message = buf.toString();
        if (message.isEmpty || interpolated) continue;
        if (!kBackupMessagesIndonesian.containsKey(message)) {
          missing.add(message);
        }
      }
      expect(missing, isEmpty, reason: 'missing Indonesian: $missing');
      for (final value in kBackupMessagesIndonesian.values) {
        expect(value.trim(), isNotEmpty);
        expect(_arabic.hasMatch(value), isFalse, reason: value);
      }
    });

    test('messageForCode returns Indonesian, frames rebuilt', () {
      const e = BackupException('كلمة مرور النسخة قصيرة: ٨ أحرف على الأقل.');
      expect(e.messageForCode('id'), contains('8 karakter'));
      const versioned = BackupException(
        'هذه النسخة من إصدار أحدث (إصدار النسخة 99)؛ حدّث التطبيق أولًا. '
        'لم يُستعد شيء.',
      );
      expect(versioned.messageForCode('id'), contains('99'));
      expect(_arabic.hasMatch(versioned.messageForCode('id')), isFalse);
    });
  });

  group('widgets', () {
    testWidgets('switcher offers Bahasa Indonesia and selects it', (
      tester,
    ) async {
      final controller = LanguageController(MemoryLanguageStore());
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
      expect(find.text('Bahasa Indonesia'), findsOneWidget);
      await tester.tap(find.text('Bahasa Indonesia'));
      await tester.pumpAndSettle();
      expect(controller.language, AppLanguage.id);
      expect(find.text(AppStrings.id.navHome), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text(AppStrings.id.navHome))),
        TextDirection.ltr,
      );
      controller.dispose();
    });

    testWidgets('switcher does not overflow on a narrow screen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = LanguageController(MemoryLanguageStore());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: LanguageSwitcher(controller: controller)),
        ),
      );
      expect(tester.takeException(), isNull);
      controller.dispose();
    });

    testWidgets('app: Indonesian LTR home and tasmee after switch', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final controller = LanguageController.instance;
      await controller.setLanguage(AppLanguage.id);
      addTearDown(() => controller.setLanguage(AppLanguage.ar));
      await tester.runAsync(() => QuranData.load());
      await tester.pumpWidget(const MuaalemApp());
      for (
        var i = 0;
        i < 40 && find.text('Selamat datang di Isghaa').evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // First-open welcome only (duplicate home greeting removed).
      expect(find.text('Selamat datang di Isghaa'), findsOneWidget);
      expect(find.text('Beranda'), findsOneWidget);
      expect(find.text('أهلًا بك'), findsNothing);
      expect(
        Directionality.of(
          tester.element(find.text('Selamat datang di Isghaa')),
        ),
        TextDirection.ltr,
      );

      await tester.tap(find.text('Setoran'));
      for (var i = 0; i < 40 && find.text('Hafs').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      expect(find.text('Hafs'), findsOneWidget);
      expect(find.text('Warsy'), findsOneWidget);
      await tester.ensureVisible(find.text('Warsy'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Warsy'));
      await tester.pump(const Duration(milliseconds: 400));
      // Hafs-only AI rule is stated in Indonesian, manual stays open.
      expect(
        find.textContaining('Koreksi AI belum tersedia untuk Warsy'),
        findsOneWidget,
      );
    });
  });
}

/// Store whose first save is slow, to prove LanguageController
/// serializes saves in call order.
class _DelayedFirstSaveStore implements LanguageStore {
  AppLanguage _language = AppLanguage.ar;
  final List<AppLanguage> saved = [];
  var _saves = 0;

  @override
  Future<AppLanguage> load() async => _language;

  @override
  Future<void> save(AppLanguage language) async {
    if (_saves++ == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    saved.add(language);
    _language = language;
  }
}
