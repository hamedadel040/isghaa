import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/design_system.dart';

void main() {
  test('رموز نظام التصميم ثابتة ومتدرجة', () {
    expect(DsSpacing.xs < DsSpacing.sm, isTrue);
    expect(DsSpacing.sm < DsSpacing.md, isTrue);
    expect(DsSpacing.md < DsSpacing.lg, isTrue);
    expect(DsRadius.card, BorderRadius.circular(DsRadius.xl));
    expect(DsRadius.input, BorderRadius.circular(DsRadius.md));
    expect(DsMotion.fast < DsMotion.standard, isTrue);
  });

  testWidgets('الثيم العام يطبق نظام التصميم على البطاقة والزر والحقل', (
    tester,
  ) async {
    final theme = accessibleTheme(A11yPalette.dawn);
    expect(theme.textTheme.headlineLarge?.fontSize, 30);
    expect(theme.textTheme.bodyLarge?.height, 1.6);
    final cardShape = theme.cardTheme.shape! as RoundedRectangleBorder;
    expect(cardShape.borderRadius, DsRadius.card);
    expect(cardShape.side.color, A11yPalette.dawn.muted);
    final buttonShape =
        theme.filledButtonTheme.style!.shape!.resolve({})!
            as RoundedRectangleBorder;
    expect(buttonShape.borderRadius, DsRadius.button);
    final inputBorder =
        theme.inputDecorationTheme.border! as OutlineInputBorder;
    expect(inputBorder.borderRadius, DsRadius.input);
    expect(theme.iconTheme.size, 24);
    expect(
      theme.pageTransitionsTheme.builders[TargetPlatform.android],
      isNotNull,
    );
  });

  testWidgets('DsCard وDsSectionHeader وDsPrimaryButton تعمل', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: accessibleTheme(A11yPalette.dawn),
        home: Scaffold(
          body: Column(
            children: [
              const DsSectionHeader(title: 'عنوان', subtitle: 'وصف'),
              DsCard(onTap: () => tapped++, child: const Text('بطاقة')),
              DsPrimaryButton(label: 'ابدأ', onPressed: () => tapped++),
            ],
          ),
        ),
      ),
    );
    expect(find.text('عنوان'), findsOneWidget);
    await tester.tap(find.text('بطاقة'));
    await tester.tap(find.text('ابدأ'));
    expect(tapped, 2);
  });
}
