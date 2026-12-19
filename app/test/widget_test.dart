import 'package:material_ui/material_ui.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/main.dart';

void main() {
  testWidgets('shows five main sections', (tester) async {
    await tester.pumpWidget(const MuaalemApp());
    expect(find.text('الرئيسية'), findsOneWidget);
    expect(find.text('المصحف'), findsOneWidget);
    expect(find.text('التسميع'), findsOneWidget);
    expect(find.text('التقدم'), findsOneWidget);
    expect(find.text('العبادة'), findsOneWidget);
  });

  testWidgets('AI tasmee is Hafs-only, manual session stays for others', (
    tester,
  ) async {
    await tester.pumpWidget(const MuaalemApp());
    await tester.tap(find.text('التسميع'));
    // جلسة واحدة حقيقية: محدد رواية واحد، بلا ميكروفون تجريبي وهمي.
    for (var i = 0; i < 40 && find.text('حفص').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    expect(find.text('حفص'), findsOneWidget);
    expect(find.text('اضغط وابدأ التسميع'), findsNothing);
    expect(find.byKey(const ValueKey('tasmeeStartSession')), findsOneWidget);

    // ورش: تنبيه غياب AI، والجلسة اليدوية نفسها تبقى متاحة.
    await tester.tap(find.text('ورش'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('التصحيح الذكي غير متاح'), findsOneWidget);
    expect(find.byKey(const ValueKey('tasmeeStartSession')), findsOneWidget);
  });
}
