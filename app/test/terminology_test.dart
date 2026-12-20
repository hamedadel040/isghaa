// Terminology guard for docs/terminology.md: rejected Arabic/English
// terms must not return to visible strings, canonical pairs stay pinned,
// AppStrings.asMap covers every constructor field (so the completeness
// tests in i18n_test.dart really cover all keys), and every label that
// reaches the UI through a variable (labelAr/arabicLabel) has an English
// entry instead of silently falling back to Arabic.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/circles.dart';
import 'package:muaalem_app/content_packs.dart';
import 'package:muaalem_app/dev_endpoint.dart';
import 'package:muaalem_app/error_report.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/local_player.dart';
import 'package:muaalem_app/tajweed.dart';

final _arabic = RegExp(r'[\u0621-\u064A]');

/// String-literal values of a Dart source (comments skipped,
/// interpolation kept as-is). Enough for term scanning.
List<String> _literals(String src) {
  final out = <String>[];
  var i = 0;
  while (i < src.length) {
    final c = src[i];
    if (c == '/' && i + 1 < src.length && src[i + 1] == '/') {
      final nl = src.indexOf('\n', i);
      i = nl < 0 ? src.length : nl + 1;
      continue;
    }
    if (c == '/' && i + 1 < src.length && src[i + 1] == '*') {
      final close = src.indexOf('*/', i + 2);
      i = close < 0 ? src.length : close + 2;
      continue;
    }
    if (c != "'" && c != '"') {
      i++;
      continue;
    }
    final quote = c;
    var j = i + 1;
    final buf = StringBuffer();
    while (j < src.length) {
      final ch = src[j];
      if (ch == r'\') {
        final next = j + 1 < src.length ? src[j + 1] : '';
        buf.write(switch (next) {
          'n' => '\n',
          'r' => '\r',
          't' => '\t',
          _ => next,
        });
        j += 2;
        continue;
      }
      if (ch == quote) break;
      buf.write(ch);
      j++;
    }
    out.add(buf.toString());
    i = j + 1;
  }
  return out;
}

void main() {
  group('rejected terms (docs/terminology.md §8)', () {
    // Arabic rejected forms in any visible string literal in lib/.
    // تعذّر (with shadda) does not contain the substring تعذر.
    const bannedArabic = [
      'تعذر',
      'كلمة سر',
      'الموديل',
      'موديل',
      'السيرفر',
      'توكن التحليل',
      'عايز',
      'يا بطل',
      'الثيم',
      'علامة مرجعية',
      'علامة الحفظ',
      'العلامات المرجعية',
    ];
    // English rejected forms; checked in every lib/ literal, because
    // visible English also lives outside i18n.dart (analysis error
    // messages, smart-reminder texts, legal pages). Documented
    // exceptions are exact literals that are not UI text: bundled
    // font family names and a source-data type value compared
    // against the Quran asset. URLs are stripped before checking
    // (opendua.org/licence keeps its source spelling, §6).
    const bannedEnglish = [
      'Qaloon',
      'Doori',
      'Smart correction',
      'smart correction',
      'Smart analysis',
      "Juz'",
      "juz'",
      'Meccan',
      'Medinan',
      'Hisn al-Muslim',
      'cancelled',
      'Cancelled',
      'dev tunnel',
      'Unintelligible',
      // American spelling (§6): analyzed/analyze, behavior, license.
      'analysed',
      'analyse',
      'behaviour',
      'licence',
    ];
    const englishLiteralExceptions = {
      'KFGQPCQaloon',
      'KFGQPCDoori',
      // قيمتا نوع السورة في بيانات المصدر المدمجة كما هما،
      // تُقارنان حرفيًا ولا تُعرضان على المستخدم (العرض Makki/Madani).
      'Meccan',
      'Medinan',
    };

    test('no rejected Arabic term in lib string literals', () {
      final hits = <String>[];
      for (final entity in Directory('lib').listSync()) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        for (final literal in _literals(entity.readAsStringSync())) {
          for (final term in bannedArabic) {
            if (literal.contains(term)) {
              hits.add('${entity.path}: $term in "$literal"');
            }
          }
          // ملف alone is a file; a profile is ملف شخصي.
          if (literal == 'إضافة ملف' || literal == 'حذف الملف') {
            hits.add('${entity.path}: profile without شخصي: "$literal"');
          }
        }
      }
      expect(hits, isEmpty, reason: hits.join('\n'));
    });

    test('no rejected English term in lib string literals', () {
      final hits = <String>[];
      final url = RegExp(r'https?://\S+');
      for (final entity in Directory('lib').listSync()) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        for (final literal in _literals(entity.readAsStringSync())) {
          if (englishLiteralExceptions.contains(literal)) continue;
          // asMap keys are field identifiers (mushafMeccan), not UI text.
          if (RegExp(r'^[a-z][A-Za-z0-9]*$').hasMatch(literal)) continue;
          // Interpolation expressions are code, not visible text:
          // an identifier like notificationsCancelled inside
          // ${...} is not the banned spelling in UI copy.
          final visible = literal
              .replaceAll(RegExp(r'\$\{[^}]*\}'), '')
              .replaceAll(RegExp(r'\$[A-Za-z_]\w*'), '')
              .replaceAll(url, '');
          for (final term in bannedEnglish) {
            if (visible.contains(term)) {
              hits.add('${entity.path}: $term in "$literal"');
            }
          }
          // Tafsir al-Muyassar always carries the al-.
          if (visible.contains('Tafsir Muyassar')) {
            hits.add('${entity.path}: Tafsir Muyassar without al-');
          }
        }
      }
      expect(hits, isEmpty, reason: hits.join('\n'));
    });
  });

  group('canonical pairs', () {
    test('section names and core terms', () {
      expect(AppStrings.ar.navTasmee, 'التسميع');
      expect(AppStrings.en.navTasmee, 'Tasmee');
      expect(AppStrings.en.tasmeeTitle, 'Tasmee');
      expect(AppStrings.en.drawerExamsTitle, 'Quizzes');
      expect(AppStrings.en.drawerHadithTitle, 'Hadith');
      expect(AppStrings.en.drawerZakatTitle, 'Zakat & inheritance');
      expect(AppStrings.en.drawerFamilyTitle, 'Account & family');
      expect(AppStrings.en.mushafMeccan, 'Makki');
      expect(AppStrings.en.mushafMedinan, 'Madani');
      expect(AppStrings.ar.themeTitle, 'المظهر');
      expect(AppStrings.en.themeTitle, 'Theme');
      expect(AppStrings.ar.mushafBookmarkTooltip, 'إشارة مرجعية');
    });

    test('kEnglishUi canonical values', () {
      expect(kEnglishUi['الاختبارات'], 'Quizzes');
      expect(kEnglishUi['الأحاديث'], 'Hadith');
      expect(kEnglishUi['إعادة المحاولة'], 'Try again');
      expect(kEnglishUi['متوسط'], 'Intermediate');
      expect(kEnglishUi['النتيجة'], 'Score');
      expect(kEnglishUi['أهلًا بك'], 'Welcome');
      expect(kEnglishUi.containsKey('يا بطل'), isFalse);
    });

    test('speech-error حذف is Omission, not the Delete button', () {
      DevRecitationError error(String kind) => DevRecitationError(
        uthmaniPos: const [],
        phPos: const [],
        errorType: 'normal',
        speechErrorType: kind,
        expectedPhonemes: '',
        predictedPhonemes: '',
        expectedLength: 0,
        predictedLength: 0,
        expectedTashkeel: null,
        predictedTashkeel: null,
        raw: const {},
      );
      expect(error('delete').labelFor(AppLanguage.en), startsWith('Omission'));
      expect(error('insert').labelFor(AppLanguage.en), startsWith('Addition'));
      expect(
        error('replace').labelFor(AppLanguage.en),
        startsWith('Substitution'),
      );
      expect(error('delete').labelFor(AppLanguage.ar), startsWith('حذف'));
      expect(kEnglishUi['حذف'], 'Delete');
    });
  });

  group('translation completeness', () {
    test('asMap covers every AppStrings constructor field', () {
      final src = File('lib/i18n.dart').readAsStringSync();
      final cls = src.substring(
        src.indexOf('class AppStrings'),
        src.indexOf('Map<String, String> get asMap'),
      );
      final fields =
          RegExp(r'required this\.(\w+)')
              .allMatches(cls)
              .map((m) => m.group(1)!)
              .toSet()
            // appLanguage is the instance's language tag for number
            // formatting, not a UI string, so it has no asMap entry.
            ..remove('appLanguage');
      expect(AppStrings.ar.asMap.keys.toSet(), fields);
      expect(AppStrings.keyCount, fields.length);
    });

    test('labels reached through variables have English entries', () {
      final labels = <String, String>{
        for (final v in TajweedLevel.values) 'TajweedLevel.$v': v.labelAr,
        for (final v in TajweedErrorType.values)
          'TajweedErrorType.$v': v.labelAr,
        for (final v in RecitationSeverity.values)
          'RecitationSeverity.$v': v.labelAr,
        for (final v in AnalysisJobStatus.values)
          'AnalysisJobStatus.$v': v.labelAr,
        for (final v in CircleRole.values) 'CircleRole.$v': v.arabicLabel,
        for (final v in FamilyRole.values) 'FamilyRole.$v': v.arabicLabel,
        for (final v in LocalAudioSource.values)
          'LocalAudioSource.$v': v.labelAr,
        for (final v in LocalPlayerPhase.values)
          'LocalPlayerPhase.$v': v.labelAr,
      };
      for (final entry in labels.entries) {
        expect(
          kEnglishUi.containsKey(entry.value),
          isTrue,
          reason: '${entry.key}: "${entry.value}" missing from kEnglishUi',
        );
        expect(
          _arabic.hasMatch(entry.value.tr(AppLanguage.en)),
          isFalse,
          reason: '${entry.key} stays Arabic in English UI',
        );
      }
    });

    test('content pack English titles and sources are Arabic-free', () {
      for (final pack in kContentPackCatalog) {
        expect(pack.titleEn, isNotNull, reason: pack.id);
        expect(pack.sourceNoteEn, isNotNull, reason: pack.id);
        expect(_arabic.hasMatch(pack.titleEn!), isFalse, reason: pack.id);
        expect(_arabic.hasMatch(pack.sourceNoteEn!), isFalse, reason: pack.id);
      }
    });
  });
}
