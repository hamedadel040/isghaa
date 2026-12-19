import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/quran_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('loads the complete local mushaf: 114 surahs, 6236 ayahs', () async {
    final data = await QuranData.load();
    expect(data.surahs.length, 114);
    expect(data.totalAyahs, 6236);
    expect(data.surah(1).name, 'الفاتحة');
    expect(data.surah(1).ayahCount, 7);
    expect(data.surah(2).ayahCount, 286);
    expect(data.surah(114).name, 'الناس');
    expect(data.juzOf(1, 1), 1);
    expect(data.pageOf(1, 1), 1);
    expect(data.juzOf(114, 6), 30);
    expect(data.pageOf(114, 6), 604);
  });

  test('search finds ayahs without diacritics', () async {
    final data = await QuranData.load();
    final kursi = data.search('الحي القيوم');
    expect(kursi, isNotEmpty);
    expect(kursi.first.surah.number, 2);
    expect(kursi.first.ayah, 255);

    final ikhlas = data.search('قل هو الله احد');
    expect(ikhlas.first.surah.number, 112);
    expect(ikhlas.first.ayah, 1);
  });
}
