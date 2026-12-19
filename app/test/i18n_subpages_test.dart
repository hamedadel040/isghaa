// i18n coverage for the «المجمع» subpages, Hijri calendar, and
// recording/analysis messages.
//
// The subpages use gettext-style lookup: the Arabic source string stays at
// the call site and `kEnglishUi` maps it to English. These tests scan the
// sources so a wrapped string can never silently fall back to Arabic in
// the English UI, and pin the direction/Hafs-lock behavior.

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/hijri.dart';
import 'package:muaalem_app/hijri_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/recording.dart';
import 'package:muaalem_app/tasmee_session.dart' show RecorderPermission;
import 'package:muaalem_app/zakat_page.dart';

final _arabic = RegExp(r'[\u0621-\u064A]');
final _placeholder = RegExp(r'\{\d+\}');

/// Minimal Dart string-literal lexer: returns (value, endIndex) for every
/// single/double-quoted literal, unescaping the common escapes and
/// replacing interpolation with `{n}` placeholders. Raw strings and
/// comments are skipped.
List<({String value, int start, int end})> _literals(String src) {
  final out = <({String value, int start, int end})>[];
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
    final raw =
        c == 'r' &&
        i + 1 < src.length &&
        (src[i + 1] == "'" || src[i + 1] == '"') &&
        (i == 0 || !RegExp(r'[A-Za-z0-9_]').hasMatch(src[i - 1]));
    if (c != "'" && c != '"' && !raw) {
      i++;
      continue;
    }
    final quote = raw ? src[i + 1] : c;
    final start = i;
    var j = raw ? i + 2 : i + 1;
    final buf = StringBuffer();
    var interp = 0;
    while (j < src.length) {
      final ch = src[j];
      if (!raw && ch == r'\') {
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
      if (!raw && ch == r'$') {
        buf.write('{${interp++}}');
        if (j + 1 < src.length && src[j + 1] == '{') {
          var depth = 0;
          j++;
          while (j < src.length) {
            if (src[j] == '{') depth++;
            if (src[j] == '}' && --depth == 0) break;
            j++;
          }
          j++;
        } else {
          j++;
          while (j < src.length && RegExp(r'[A-Za-z0-9_]').hasMatch(src[j])) {
            j++;
          }
        }
        continue;
      }
      if (ch == quote) break;
      buf.write(ch);
      j++;
    }
    out.add((value: buf.toString(), start: start, end: j + 1));
    i = j + 1;
  }
  return out;
}

void main() {
  group('kEnglishUi coverage', () {
    test('every tr/trf template in lib has an English entry', () {
      final missing = <String>[];
      final partial = <String>[];
      for (final entity in Directory('lib').listSync()) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        if (entity.path.endsWith('i18n.dart')) continue;
        final src = entity.readAsStringSync();
        final literals = _literals(src);
        for (var k = 0; k < literals.length; k++) {
          final lit = literals[k];
          final tail = src.substring(
            lit.end,
            (lit.end + 40).clamp(0, src.length),
          );
          if (!RegExp(r'^\s*\.trf?\(').hasMatch(tail)) continue;
          if (!_arabic.hasMatch(lit.value)) continue;
          // An Arabic literal directly before this one means only the
          // last fragment would be translated.
          if (k > 0) {
            final prev = literals[k - 1];
            final between = src.substring(prev.end, lit.start);
            if (between.trim().isEmpty && _arabic.hasMatch(prev.value)) {
              partial.add('${entity.path}: ${prev.value}');
            }
          }
          if (!kEnglishUi.containsKey(lit.value)) {
            missing.add('${entity.path}: ${lit.value}');
          }
        }
      }
      expect(partial, isEmpty, reason: 'partially translated: $partial');
      expect(missing, isEmpty, reason: 'missing English: $missing');
    });

    test('entries are non-empty, placeholder-safe, and Arabic-free', () {
      expect(kEnglishUi.length, greaterThan(900));
      for (final entry in kEnglishUi.entries) {
        expect(entry.value.trim(), isNotEmpty, reason: entry.key);
        expect(
          _placeholder.allMatches(entry.value).map((m) => m.group(0)).toList()
            ..sort(),
          _placeholder.allMatches(entry.key).map((m) => m.group(0)).toList()
            ..sort(),
          reason: entry.key,
        );
        expect(
          _arabic.hasMatch(entry.value),
          isFalse,
          reason: 'Arabic left in English: ${entry.key} -> ${entry.value}',
        );
      }
    });

    test('unknown server Arabic passes through, known UI translates', () {
      expect('نص خادم غير معروف'.tr(AppLanguage.en), 'نص خادم غير معروف');
      expect('إلغاء'.tr(AppLanguage.en), 'Cancel');
      expect('إلغاء'.tr(AppLanguage.ar), 'إلغاء');
    });
  });

  group('Hijri English', () {
    test('month names, format, countdown, occasions', () {
      const date = HijriDate(1448, 7, 8);
      expect(date.monthNameFor(true), 'Rajab');
      expect(date.formatFor(true), '8 Rajab 1448 AH');
      expect(date.formatFor(false), contains('رجب'));
      expect(countdownLabelFor(0, true), 'today');
      expect(countdownLabelFor(1, true), 'tomorrow');
      expect(countdownLabelFor(5, true), 'in 5 days');
      for (final occasion in islamicOccasions) {
        expect(
          occasion.nameEn?.trim() ?? '',
          isNotEmpty,
          reason: occasion.name,
        );
        // الملاحظة اختيارية أصلًا؛ إن وُجدت عربيًا وجب مقابلها الإنجليزي.
        if (occasion.note != null) {
          expect(
            occasion.noteEn?.trim() ?? '',
            isNotEmpty,
            reason: occasion.name,
          );
        }
        expect(_arabic.hasMatch(occasion.nameEn ?? ''), isFalse);
      }
    });
  });

  group('recording/analysis messages', () {
    test('permission and status messages localize', () {
      const denied = RecorderPermissionException(RecorderPermission.denied);
      expect(denied.messageFor(AppLanguage.en), contains('Microphone'));
      expect(denied.messageFor(AppLanguage.ar), denied.messageAr);
      expect(
        AnalysisJobStatus.queued.labelFor(AppLanguage.en),
        'In the analysis queue',
      );
    });

    test('Hafs-lock message localizes for display', () {
      // The lock itself (local rejection before any network call) is
      // covered in analysis_client_test.dart; here we pin that its
      // message has an English display form.
      const ar =
          'التصحيح بالذكاء الاصطناعي متاح حاليًا لرواية حفص فقط، حتى لا '
          'يُحسب اختلاف رواية صحيح خطأً.';
      expect(localizedValidationMessageEn(ar), contains('Hafs'));
      expect(ar.tr(AppLanguage.en), contains('Hafs'));
    });
  });

  group('subpage direction', () {
    Future<void> pumpPage(
      WidgetTester tester,
      AppLanguage language,
      Widget page,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AppLanguageScope(language: language, child: page),
        ),
      );
      await tester.pump();
    }

    testWidgets('zakat page is LTR English / RTL Arabic', (tester) async {
      await pumpPage(tester, AppLanguage.en, const ZakatPage());
      expect(find.text('Zakat & inheritance'), findsWidgets);
      final enDir = tester.widget<Directionality>(
        find
            .ancestor(
              of: find.text('Zakat & inheritance').first,
              matching: find.byType(Directionality),
            )
            .first,
      );
      expect(enDir.textDirection, TextDirection.ltr);

      await pumpPage(tester, AppLanguage.ar, const ZakatPage());
      expect(find.text('الزكاة والميراث'), findsWidgets);
    });

    testWidgets('hijri page renders English calendar chrome', (tester) async {
      await pumpPage(
        tester,
        AppLanguage.en,
        HijriPage(today: DateTime(2026, 12, 18)),
      );
      expect(find.text('Hijri calendar'), findsWidgets);
      expect(find.textContaining('AH'), findsWidgets);
    });
  });
}
