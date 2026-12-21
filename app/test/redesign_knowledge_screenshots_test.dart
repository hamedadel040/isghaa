import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/hadith_page.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/knowledge_page.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/riwayat_page.dart';
import 'package:muaalem_app/session_tip.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/tafsir_page.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/tajweed_page.dart';
import 'package:muaalem_app/translation.dart';
import 'package:muaalem_app/translation_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

// توليد يدوي فقط:
// flutter test --update-goldens \
//   --dart-define=KNOWLEDGE_SHOT=before \
//   test/redesign_knowledge_screenshots_test.dart
// ثم KNOWLEDGE_SHOT=after بعد التعديل. بلا define يُتخطى في CI.
// البيانات تُحقن من الملفات بنفس parse الإنتاجي لأن تحميل
// الأصول الحقيقي لا يكتمل في زمن الاختبار الوهمي.
const _shot = String.fromEnvironment('KNOWLEDGE_SHOT');

String _read(String path) => File(path).readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = File('assets/fonts/AmiriQuran.ttf').readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();
  });

  testWidgets('لقطات أقسام المعرفة قبل/بعد', skip: _shot.isEmpty, (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    Future<void> pump(Widget home) async {
      SessionTipCard.resetForTesting();
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          home: home,
        ),
      );
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> shot(String name) => expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
        '../../files/redesign-screenshots/knowledge-$name-$_shot.png',
      ),
    );

    await pump(
      TajweedPage(
        data: TajweedData.parse(_read(tajweedAssetPath)),
        quran: QuranData.parse(_read(quranAssetPath)),
        store: MemoryTajweedProgressStore(),
      ),
    );
    await shot('tajweed');

    await pump(const RiwayatPage());
    await shot('riwayat');

    await pump(
      TranslationPage(data: TranslationData.parse(_read(translationAssetPath))),
    );
    await shot('translation');

    await pump(
      TafsirPage(
        surah: 112,
        ayah: 1,
        surahName: 'الإخلاص',
        data: TafsirData.parse(_read(tafsirAssetPath)),
        surahIndex: () async =>
            SurahIndex.parse(_read('assets/quran/surah_index.json')),
      ),
    );
    await shot('tafsir');

    await pump(
      HadithPage(
        dataLoader: () async => HadithData.parse(_read(hadithAssetPath)),
      ),
    );
    await tester.tap(find.byType(ListTile).first);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await shot('hadith-detail');

    await pump(
      KnowledgePage(
        dataLoader: () async => KnowledgeData.parse(_read(knowledgeAssetPath)),
      ),
    );
    await tester.tap(find.byType(ListTile).first);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await shot('knowledge-section');
  });
}
