import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';

// الـasset لم يُسجَّل في pubspec بعد (يسجّله المنسق)، فتُقرأ البيانات هنا
// من الملف مباشرة وتُحلَّل بنفس AdhkarData.parse التي يستخدمها التحميل.
AdhkarData loadFromFile() =>
    AdhkarData.parse(File(adhkarAssetPath).readAsStringSync());

void main() {
  test('loads morning/evening/after-prayer with sane counts', () {
    final data = loadFromFile();
    expect(data.categories.map((c) => c.id), [
      'morning',
      'evening',
      'after_prayer',
    ]);
    expect(data.category('morning').items.length, 24);
    expect(data.category('evening').items.length, 23);
    expect(data.category('after_prayer').items.length, 13);
    expect(data.attribution, contains('CC BY 4.0'));
    for (final category in data.categories) {
      for (final dhikr in category.items) {
        expect(dhikr.text.trim(), isNotEmpty);
        expect(dhikr.repeat, greaterThanOrEqualTo(1));
        expect(dhikr.reference, startsWith('حصن المسلم'));
      }
    }
    // التسبيح بعد الصلاة 33/33/33 كما في المصدر.
    final after = data.category('after_prayer').items;
    expect(after.where((d) => d.repeat == 33).length, 3);
  });

  test('counter decrements, advances on completion, and resets', () {
    final counter = DhikrCounter(const [
      Dhikr(id: 'a', text: 'أ', repeat: 3),
      Dhikr(id: 'b', text: 'ب', repeat: 1),
    ]);
    expect(counter.remaining, 3);
    counter.tap();
    expect(counter.remaining, 2);
    expect(counter.index, 0);
    counter.tap();
    counter.tap(); // اكتمل الأول -> تقدم تلقائيًا
    expect(counter.index, 1);
    expect(counter.remaining, 1);
    expect(counter.completed, 1);
    counter.tap(); // اكتمل الأخير
    expect(counter.finished, isTrue);
    expect(counter.remaining, 0);
    expect(counter.completed, 2);
    counter.tap(); // ضغط بعد الانتهاء لا يغيّر شيئًا
    expect(counter.finished, isTrue);
    counter.reset();
    expect(counter.index, 0);
    expect(counter.remaining, 3);
    expect(counter.finished, isFalse);
  });

  testWidgets('view shows categories and counter tap decrements', (
    tester,
  ) async {
    final data = loadFromFile();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdhkarView(data: data, store: MemoryAdhkarProgressStore()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('أذكار الصباح'), findsWidgets);
    expect(find.text('أذكار المساء'), findsOneWidget);
    expect(find.text('أذكار بعد الصلاة'), findsOneWidget);
    // أول ذكر صباح تكراره 1؛ الضغط على البطاقة يتقدم للثاني (تكراره 3).
    expect(find.textContaining('المتبقي من ١'), findsOneWidget);
    await tester.ensureVisible(find.textContaining('اضغط للتسبيح'));
    await tester.pump();
    await tester.tap(find.textContaining('اضغط للتسبيح'));
    await tester.pump();
    expect(find.text('٣'), findsWidgets);
    expect(find.textContaining('المتبقي من ٣'), findsOneWidget);
  });
}
