import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/quran_data.dart';

void main() {
  setUp(() {
    // أول اختبار يضخّ التطبيق كاملًا فيبدأ تحميل بيانات المصحف
    // في منطقة fake-async وينتهي قبل اكتماله؛ التحميل المعلّق
    // يبقى في كاش QuranData/rootBundle فيعلّق فتح التسميع في
    // الاختبار التالي للأبد (حفص لا يظهر أبدًا). الإخلاء قبل
    // كل اختبار كما في onboarding_journey_test.
    QuranData.clearCacheForTesting();
    SurahIndex.clearCacheForTesting();
    rootBundle.clear();
  });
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
    // محدد الرواية بعد زر البدء (ابدأ أولًا، اضبط ثانيًا) فيقع تحت
    // الطية على سطح الاختبار، وقد يتأخر تحميل بيانات المصحف تحت
    // حمل CI؛ الانتظار على وجوده في الشجرة (skipOffstage: false)
    // بسقف واسع، ثم تمريره للعرض قبل أي تأكيد/نقر — النقر على
    // رقاقة خارج الشاشة كان يضيع فلا يظهر تنبيه حفص فقط أصلًا.
    for (
      var i = 0;
      i < 200 && find.text('حفص', skipOffstage: false).evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    await tester.ensureVisible(find.text('حفص', skipOffstage: false));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('حفص'), findsOneWidget);
    expect(find.text('اضغط وابدأ التسميع'), findsNothing);
    expect(
      find.byKey(const ValueKey('tasmeeStartSession'), skipOffstage: false),
      findsOneWidget,
    );

    // ورش: تنبيه غياب AI، والجلسة اليدوية نفسها تبقى متاحة.
    await tester.ensureVisible(find.text('ورش'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('ورش'));
    await tester.pump(const Duration(milliseconds: 500));
    final warning = find.textContaining(
      'التصحيح الذكي غير متاح',
      skipOffstage: false,
    );
    expect(warning, findsOneWidget);
    await tester.ensureVisible(warning);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('التصحيح الذكي غير متاح'), findsOneWidget);
    final startSession = find.byKey(
      const ValueKey('tasmeeStartSession'),
      skipOffstage: false,
    );
    expect(startSession, findsOneWidget);
    await tester.ensureVisible(startSession);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('tasmeeStartSession')), findsOneWidget);
  });
}
