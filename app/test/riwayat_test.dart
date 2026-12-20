import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/riwayat.dart';
import 'package:muaalem_app/riwayat_page.dart';
import 'package:muaalem_app/settings.dart';

// تُقرأ البيانات هنا من الملفات مباشرة وتُحلَّل بنفس
// RiwayaData.parse التي يستخدمها التحميل من الـasset.
RiwayaData loadFromFile(Riwaya riwaya) =>
    RiwayaData.parse(riwaya, File(riwaya.assetPath).readAsStringSync());

void main() {
  test('all riwayat complete: 114 surahs, own ayah count each', () {
    for (final riwaya in Riwaya.values) {
      final data = loadFromFile(riwaya);
      expect(data.surahs.length, 114, reason: riwaya.name);
      expect(data.totalAyahs, riwaya.expectedAyahs, reason: riwaya.name);
      // الفاتحة 7 آيات تبدأ بالحمد (البسملة ليست آية فيها)،
      // والبقرة 285 بترقيم هذه الروايات لا 286 كما في حفص.
      expect(data.surah(1)!.ayahCount, 7, reason: riwaya.name);
      expect(data.surah(2)!.ayahCount, 285, reason: riwaya.name);
      expect(data.surah(114)!.ayahCount, 6, reason: riwaya.name);
      for (final surah in data.surahs) {
        expect(surah.verses.every((v) => v.trim().isNotEmpty), isTrue);
      }
    }
    // عدّ الدوري (المدني الأول) 6217، يختلف عن ورش وقالون 6214.
    expect(Riwaya.doori.expectedAyahs, 6217);
    expect(loadFromFile(Riwaya.doori).totalAyahs, 6217);
  });

  test('source attribution carries publisher, version, no-modify terms', () {
    for (final riwaya in Riwaya.values) {
      final source = loadFromFile(riwaya).source;
      expect(source.publisher, contains('مجمع الملك فهد'));
      expect(source.version, riwaya == Riwaya.doori ? '0.09' : '0.10');
      expect(source.key, riwaya.name);
      expect(source.fontFamily, riwaya.fontFamily);
      expect(source.attribution, contains('مجمع الملك فهد'));
      expect(source.attribution, contains('دون تعديل'));
    }
  });

  test('sample positions resolve and differ between the two riwayat', () {
    final warsh = loadFromFile(Riwaya.warsh);
    final qaloon = loadFromFile(Riwaya.qaloon);
    // موضع فرق ترقيم معروف: «وَأَوْصَىٰ» البقرة 131 هنا (132 حفص)،
    // والنصان مختلفان رسمًا بين الروايتين كما في المصدر.
    final warshAyah = warsh.ayahText(2, 131);
    final qaloonAyah = qaloon.ayahText(2, 131);
    expect(warshAyah, isNotNull);
    expect(qaloonAyah, isNotNull);
    expect(warshAyah, isNot(qaloonAyah));
    // عينات من أول المصحف وآخره غير فارغة ومتمايزة.
    final samples = <(int, int)>[(1, 1), (1, 7), (2, 1), (36, 1), (114, 6)];
    for (final data in [warsh, qaloon]) {
      final texts = {
        for (final (surah, ayah) in samples) data.ayahText(surah, ayah),
      };
      expect(texts.length, samples.length);
      expect(texts.every((t) => t != null && t.trim().isNotEmpty), isTrue);
    }
  });

  test('doori text is its own, not a copy of warsh or qaloon', () {
    final doori = loadFromFile(Riwaya.doori);
    final warsh = loadFromFile(Riwaya.warsh);
    final qaloon = loadFromFile(Riwaya.qaloon);
    // مواضع عينة يختلف فيها رسم الدوري عن الروايتين الأخريين
    // كما في بيانات المجمع، فلا يكون النص مستعارًا منهما.
    for (final (surah, ayah) in [(1, 1), (2, 131), (36, 1), (114, 6)]) {
      final text = doori.ayahText(surah, ayah);
      expect(text, isNotNull, reason: '$surah:$ayah');
      expect(text!.trim(), isNotEmpty);
      expect(text, isNot(warsh.ayahText(surah, ayah)), reason: '$surah:$ayah');
      expect(text, isNot(qaloon.ayahText(surah, ayah)), reason: '$surah:$ayah');
    }
    // أعداد آيات سور بعينها بعدّ الدوري تختلف عن ورش (هود 122
    // مقابل 121، والمزمل 20 مقابل 18) كما في المصدر.
    expect(doori.surah(11)!.ayahCount, 122);
    expect(warsh.surah(11)!.ayahCount, 121);
    expect(doori.surah(73)!.ayahCount, 20);
    expect(warsh.surah(73)!.ayahCount, 18);
    expect(doori.ayahText(1, 8), isNull);
    expect(doori.ayahText(115, 1), isNull);
  });

  test('AI correction stays Hafs-only for all riwayat', () {
    for (final riwaya in Riwaya.values) {
      expect(riwaya.aiCorrectionAvailable, isFalse);
    }
  });

  test('out-of-range references return null, never a substitute', () {
    final data = loadFromFile(Riwaya.warsh);
    expect(data.ayahText(0, 1), isNull);
    expect(data.ayahText(115, 1), isNull);
    expect(data.ayahText(1, 0), isNull);
    expect(data.ayahText(1, 8), isNull);
    expect(data.surah(0), isNull);
  });

  testWidgets('page shows riwaya choices, Hafs-only AI notice, attribution', (
    tester,
  ) async {
    final byRiwaya = {
      for (final riwaya in Riwaya.values) riwaya: loadFromFile(riwaya),
    };
    await tester.pumpWidget(
      MaterialApp(
        home: RiwayatPage(dataLoader: (riwaya) async => byRiwaya[riwaya]!),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('ورش عن نافع'), findsOneWidget);
    expect(find.text('قالون عن نافع'), findsOneWidget);
    expect(find.text('الدوري عن أبي عمرو'), findsOneWidget);
    expect(find.textContaining('حفص فقط'), findsOneWidget);
    expect(find.textContaining('مجمع الملك فهد'), findsWidgets);
    // أول آية من الفاتحة برواية ورش كما في المصدر حرفيًا.
    expect(find.text(byRiwaya[Riwaya.warsh]!.ayahText(1, 1)!), findsOneWidget);

    // التبديل إلى الدوري يعرض نصه هو وإسناده، لا نص ورش.
    await tester.tap(find.text('الدوري عن أبي عمرو'));
    await tester.pumpAndSettle();
    final doori = byRiwaya[Riwaya.doori]!;
    expect(find.text(doori.ayahText(1, 1)!), findsOneWidget);
    expect(find.text(byRiwaya[Riwaya.warsh]!.ayahText(1, 1)!), findsNothing);
    expect(find.textContaining('الدوري عن أبي عمرو'), findsWidgets);
    expect(find.textContaining('0.09'), findsWidgets);
  });

  testWidgets('حجم خط المصحف المحفوظ ينطبق بخط الرواية نفسه', (tester) async {
    final warsh = loadFromFile(Riwaya.warsh);
    await tester.pumpWidget(
      MaterialApp(
        home: RiwayatPage(
          dataLoader: (_) async => warsh,
          settingsStore: MemorySettingsStore(
            AppSettings(
              mushafText: MushafTextSettings(fontSize: 34, lineHeight: 2.2),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final verse = tester.widget<Text>(find.text(warsh.ayahText(1, 1)!));
    expect(verse.style?.fontSize, 34);
    expect(verse.style?.height, 2.2);
    // الحجم من إعدادات المصحف، والخط خط الرواية لا خط حفص.
    expect(verse.style?.fontFamily, Riwaya.warsh.fontFamily);
  });
}
