import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/about_page.dart';
import 'package:muaalem_app/i18n.dart';

// النصوص المتوقعة منقولة من assets/quran/SOURCE.md وassets/adhkar/SOURCE.md
// وREADME.md، فأي تغيير في الإسنادات يجب أن ينعكس هنا وفي الملفات معًا.
void main() {
  testWidgets('AboutPage تعرض الإسنادات والتراخيص والتنبيهات', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AboutPage()));

    // العنوان والمجانية والترخيص والشعار المؤقت.
    expect(find.text('حول / المصادر'), findsOneWidget);
    expect(find.textContaining('مجاني بالكامل'), findsWidgets);
    expect(find.textContaining('بلا اشتراكات'), findsWidgets);
    // «مفتوح المصدر» للمطورين فقط، لا تظهر للمستخدم العادي.
    expect(find.textContaining('مفتوح المصدر'), findsNothing);
    expect(find.textContaining('الشعار الحالي مؤقت'), findsOneWidget);

    // تنبيه الذكاء الاصطناعي وسياسة حذف الصوت.
    expect(find.textContaining('ليس بديلًا عن شيخ'), findsOneWidget);
    expect(
      find.textContaining('يحذف نسخته المؤقتة بعد انتهاء'),
      findsOneWidget,
    );
    expect(find.textContaining('يبقى حتى تحذفه'), findsOneWidget);
    expect(find.text('سياسة الخصوصية (مسودة)'), findsOneWidget);
    expect(find.text('شروط الاستخدام (مسودة)'), findsOneWidget);

    // أقسام المصادر مطوية؛ تُفتح كلها قبل فحص الإسنادات.
    for (final tile in find.byType(ExpansionTile).evaluate()) {
      await tester.ensureVisible(find.byWidget(tile.widget));
      await tester.pumpAndSettle();
      await tester.tap(find.byWidget(tile.widget));
      await tester.pumpAndSettle();
    }

    // إسناد Tanzil وترخيصه وإشعار حقوق النشر الحرفي.
    expect(find.textContaining('Tanzil'), findsWidgets);
    expect(find.textContaining('CC BY 3.0'), findsWidgets);
    expect(find.textContaining('https://tanzil.net'), findsWidgets);
    expect(
      find.textContaining('Copyright (C) 2007-2026 Tanzil Project'),
      findsOneWidget,
    );

    // إسناد OpenDua / حصن المسلم وترخيصه ونص الإسناد الحرفي.
    expect(find.textContaining('OpenDua'), findsWidgets);
    expect(find.textContaining('حصن المسلم'), findsWidgets);
    expect(find.textContaining('CC BY 4.0'), findsWidgets);
    expect(find.textContaining('https://opendua.org'), findsWidgets);
    // ترد أيضًا في قسم المعرفة (أدعية حصن المسلم من المصدر نفسه).
    expect(find.textContaining('OpenDua dataset v0.0.5'), findsWidgets);
    expect(find.textContaining('makes no ownership claim'), findsOneWidget);

    // إسناد المعرفة (ويكي مصدر CC BY-SA، أسماء MIT) وخط المصحف OFL،
    // من assets/knowledge/SOURCE.md وassets/fonts/SOURCE.md.
    expect(find.textContaining('ابن حبان'), findsWidgets);
    expect(find.textContaining('ابن كثير'), findsWidgets);
    expect(find.textContaining('CC BY-SA 4.0'), findsWidgets);
    expect(find.textContaining('esmaulhusna_muslimbg'), findsWidgets);
    expect(find.textContaining('Amiri Quran'), findsWidgets);
    expect(find.textContaining('OFL-1.1'), findsWidgets);

    // إسنادا البنغالية وخط النستعليق (أحدث طبقتين) مذكوران
    // بإصداريهما، لا غائبان خلف إسنادات أقدم.
    expect(
      find.textContaining('Bengali Translation - Rowwad Translation Center'),
      findsOneWidget,
    );
    expect(find.textContaining('1.1.4'), findsWidgets);
    expect(find.textContaining('Noto Nastaliq Urdu'), findsWidgets);
    expect(find.textContaining('3.009'), findsWidgets);
    expect(find.textContaining('Noto Sans Bengali'), findsWidgets);
    expect(find.textContaining('3.011'), findsWidgets);
    // إسناد الإسبانية (أحدث طبعة) مذكور بإصداره.
    expect(
      find.textContaining('Spanish Translation - Isa Garcia'),
      findsOneWidget,
    );
    expect(find.textContaining('1.0.2'), findsWidgets);
    // إسناد الصينية (أحدث طبعة) مذكور بإصداره.
    expect(
      find.textContaining('Chinese Translation - Muhammad Suleiman'),
      findsOneWidget,
    );
    expect(find.textContaining('1.0.8'), findsWidgets);
    // إسناد اليابانية مذكور بإصداره.
    expect(
      find.textContaining('Japanese Translation - Saeed Sato'),
      findsOneWidget,
    );
    expect(find.textContaining('1.0.13'), findsWidgets);
    // إسناد الروسية (أحدث طبعة) مذكور بإصداره.
    expect(
      find.textContaining('Russian Translation - Rowwad Translation Center'),
      findsOneWidget,
    );
    expect(find.textContaining('1.0.1'), findsWidgets);
    // إسناد البرتغالية (أحدث طبعة) مذكور بإصداره.
    expect(
      find.textContaining('Portuguese Translation - Helmi Nasr'),
      findsOneWidget,
    );
    expect(find.textContaining('1.4.1'), findsWidgets);
  });

  testWidgets('عناوين الأقسام عناوين دلالية ولا فيض عند 320 وخط 200%', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    for (final language in AppLanguage.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: AppLanguageScope(
            language: language,
            child: const MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(2)),
              child: AboutPage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$language top');
      // مرّر لآخر الصفحة: أطول إسنادات (روابط/عناوين لاتينية
      // داخل عربي) لا تفيض أفقيًا.
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -6000),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$language bottom');
    }
    // عنوان قسم إسناد يُقرأ كعنوان (header) لقارئ الشاشة.
    await tester.pumpWidget(const MaterialApp(home: AboutPage()));
    await tester.pumpAndSettle();
    final headerData = tester
        .getSemantics(find.text('مصدر ترجمات المعاني — QuranEnc.com'))
        .getSemanticsData();
    expect(headerData.label, 'مصدر ترجمات المعاني — QuranEnc.com');
    expect(headerData.flagsCollection.isHeader, isTrue);
    handle.dispose();
  });
}
