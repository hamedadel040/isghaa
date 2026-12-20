import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/knowledge_page.dart';

/// بيانات معرفة اصطناعية تعدّ مرات تنفيذ البحث فعليًا.
class _CountingKnowledgeData extends KnowledgeData {
  _CountingKnowledgeData(List<KnowledgeSection> sections)
    : super(sections: sections);

  int searchCount = 0;

  @override
  List<KnowledgeItem> search(String query, {String? sectionId}) {
    searchCount++;
    return super.search(query, sectionId: sectionId);
  }
}

void main() {
  group('تقدم عدّاد الأذكار موزون بالتكرار', () {
    Dhikr dhikr(String id, int repeat) =>
        Dhikr(id: id, text: 'نص تجريبي $id', repeat: repeat);

    test('الشريط يتحرك داخل ذكر طويل التكرار لا يقفز عند آخره', () {
      final counter = DhikrCounter([dhikr('a', 100), dhikr('b', 1)]);
      expect(counter.progress, 0);
      for (var i = 0; i < 50; i++) {
        counter.tap();
      }
      expect(counter.completed, 0);
      expect(counter.progress, closeTo(50 / 101, 1e-9));
      for (var i = 0; i < 50; i++) {
        counter.tap();
      }
      expect(counter.index, 1);
      expect(counter.progress, closeTo(100 / 101, 1e-9));
      counter.tap();
      expect(counter.finished, isTrue);
      expect(counter.progress, 1);
    });

    test('القفز لذكر لاحق يعدّ ما قبله مكتملًا كالقائمة', () {
      final counter = DhikrCounter([dhikr('a', 3), dhikr('b', 1)]);
      counter.jumpTo(1);
      expect(counter.progress, closeTo(3 / 4, 1e-9));
      counter.reset();
      expect(counter.progress, 0);
    });
  });

  testWidgets('بحث المعرفة لا يُعاد مسحه عند كل ضغطة قبل التأجيل', (
    tester,
  ) async {
    final item = KnowledgeItem(
      id: 'a-1',
      title: 'عنوان تجريبي',
      text: 'نص تجريبي عن الصبر والإحسان',
      sectionId: 'a',
      sectionTitle: 'قسم تجريبي',
    );
    final data = _CountingKnowledgeData([
      KnowledgeSection(
        id: 'a',
        title: 'قسم تجريبي',
        status: KnowledgeSectionStatus.available,
        items: [item],
        attribution: 'Synthetic attribution (MIT)',
      ),
    ]);
    await tester.pumpWidget(
      MaterialApp(home: KnowledgePage(dataLoader: () async => data)),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'صبر');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(data.searchCount, 1);
    expect(find.text('عنوان تجريبي'), findsOneWidget);

    // ضغطة أخرى: إعادة البناء الفورية (لزر المسح) تعرض نتائج
    // الاستعلام السابق دون إعادة مسح النصوص قبل انقضاء التأجيل.
    await tester.enterText(find.byType(TextField), 'صبر إحسان');
    await tester.pump();
    expect(data.searchCount, 1);
    expect(find.text('عنوان تجريبي'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(data.searchCount, 2);
    expect(find.text('عنوان تجريبي'), findsOneWidget);
  });
}
