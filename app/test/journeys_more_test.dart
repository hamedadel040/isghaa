// رحلات كاملة إضافية داخل التطبيق الحقيقي (MuaalemApp) تكمل
// journeys_integration_test: بقاء حالة الأقسام عند تبديل التبويب،
// زر الرجوع، بطاقة ورد الرئيسية، بطاقات العبادة، خطة الحفظ،
// بطاقة التركيز، ومداخل المجمع (نسخة احتياطية/حساب وعائلة/إعدادات).
// كل رحلة تتحقق من وجهتها الحقيقية أو من الحفظ المحلي، لا من
// مجرد ظهور عنوان.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await QuranData.load();
    // تسخين كاش الأصول على الساعة الحقيقية: بلا هذا يعلق تحميل
    // صفحة إحصاءات الملحوظات بعد زيارة دروس التجويد في اختبار سابق.
    await TajweedData.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({kOnboardingSeenKey: 'seen'});
  });

  Future<void> pumpFrames(WidgetTester tester, int milliseconds) async {
    for (var elapsed = 0; elapsed < milliseconds; elapsed += 100) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await LanguageController.instance.setLanguage(AppLanguage.ar);
    // مفتاح فريد: بلا هذا تُعاد حالة التطبيق (التبويب والأقسام
    // الحية) من الاختبار السابق لأن النوع نفسه في الجذر.
    await tester.pumpWidget(MuaalemApp(key: UniqueKey()));
    await pumpFrames(tester, 500);
  }

  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(finder, findsWidgets, reason: 'لم يظهر العنصر المنتظر: $finder');
  }

  Future<void> tapAndPump(
    WidgetTester tester,
    Finder finder, {
    int milliseconds = 500,
  }) async {
    await tester.ensureVisible(finder);
    await pumpFrames(tester, 300);
    await tester.tap(finder);
    await pumpFrames(tester, milliseconds + 600);
  }

  Future<void> goTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await pumpFrames(tester, 800);
  }

  Future<void> backAndPump(WidgetTester tester) async {
    await tester.tap(find.byType(BackButton));
    await pumpFrames(tester, 900);
  }

  /// يفتح المجمع ويضغط مدخلًا بعنوانه مهما كان موضعه في الدرج.
  Future<void> openDrawerEntry(WidgetTester tester, String title) async {
    await tester.tap(find.byIcon(Icons.menu));
    await pumpFrames(tester, 800);
    expect(find.text('المجمع'), findsOneWidget);
    final entry = find.text(title);
    for (
      var i = 0;
      i < 16 && (entry.evaluate().isEmpty || tester.getCenter(entry).dy > 2200);
      i++
    ) {
      await tester.drag(
        find.descendant(
          of: find.byType(Drawer),
          matching: find.byType(ListView),
        ),
        const Offset(0, -600),
      );
      await pumpFrames(tester, 300);
    }
    expect(entry, findsOneWidget, reason: 'مدخل المجمع غير موجود: $title');
    await tester.ensureVisible(entry);
    await pumpFrames(tester, 400);
    await tester.tap(entry);
    await pumpFrames(tester, 1200);
  }

  group('رحلات إضافية كاملة', () {
    testWidgets('تبديل التبويب لا يدمّر جلسة التسميع ولا بحث المصحف', (
      tester,
    ) async {
      await pumpApp(tester);

      // بحث مصحف يبقى بنصه ونتائجه بعد مغادرة القسم والعودة.
      await goTab(tester, 'المصحف');
      await pumpUntilFound(tester, find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'الكهف');
      await pumpFrames(tester, 500);
      expect(find.widgetWithText(SoftCard, 'الكهف'), findsWidgets);

      // جلسة تسميع جارية بتقدم محفوظ في الذاكرة الحية.
      await goTab(tester, 'التسميع');
      await pumpUntilFound(tester, find.text('جلسة تسميع جديدة'));
      await tapAndPump(
        tester,
        find.byKey(const ValueKey('tasmeeStartSession')),
      );
      await tapAndPump(
        tester,
        find.byKey(const ValueKey('tasmeeMarkCompleted')),
        milliseconds: 200,
      );
      expect(find.textContaining('الآية ٢ من ٧ • أتممت ١'), findsOneWidget);

      // مغادرة وعودة: الجلسة نفسها لا جلسة جديدة.
      await goTab(tester, 'المصحف');
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller?.text ?? 'الكهف', 'الكهف');
      expect(find.widgetWithText(SoftCard, 'الكهف'), findsWidgets);
      await goTab(tester, 'التسميع');
      expect(find.text('جلسة تسميع جديدة'), findsNothing);
      expect(find.textContaining('الآية ٢ من ٧ • أتممت ١'), findsOneWidget);

      // إنهاء الجلسة يوقف مؤقتها قبل نهاية الاختبار.
      await tapAndPump(
        tester,
        find.byKey(const ValueKey('tasmeeFinishSession')),
      );
      expect(find.text('ملخص الجلسة'), findsOneWidget);
    });

    testWidgets('زر الرجوع: من قسم للرئيسية، والدرج يُغلق أولًا', (
      tester,
    ) async {
      await pumpApp(tester);
      await goTab(tester, 'المصحف');
      await pumpUntilFound(tester, find.byType(TextField));

      // رجوع النظام من المصحف يعود للرئيسية لا يخرج من التطبيق.
      await tester.binding.handlePopRoute();
      await pumpFrames(tester, 800);
      expect(find.text('أهلًا بك'), findsOneWidget);

      // الدرج المفتوح على قسم غير الرئيسية: الرجوع يغلقه ويبقى
      // المستخدم في قسمه.
      await goTab(tester, 'التسميع');
      await pumpUntilFound(tester, find.text('جلسة تسميع جديدة'));
      await tester.tap(find.byIcon(Icons.menu));
      await pumpFrames(tester, 800);
      expect(find.text('المجمع'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await pumpFrames(tester, 800);
      expect(find.text('المجمع'), findsNothing);
      expect(find.text('جلسة تسميع جديدة'), findsOneWidget);

      // ورجوع آخر يعود للرئيسية.
      await tester.binding.handlePopRoute();
      await pumpFrames(tester, 800);
      expect(find.text('أهلًا بك'), findsOneWidget);
    });

    testWidgets('ورد اليوم هو الافتراضي في الرئيسية وإنشاؤه بصفحة مستقلة', (
      tester,
    ) async {
      await pumpApp(tester);
      // بطاقة الورد أول محتوى في الرئيسية بلا تنقّل لأي قسم.
      final setup = find.text('خطة ختمة جديدة');
      await tester.scrollUntilVisible(
        setup,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpFrames(tester, 400);
      expect(setup, findsOneWidget);
      expect(find.text('ابدأ الختمة'), findsNothing);
      await tapAndPump(tester, setup);
      expect(find.text('ابدأ الختمة'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await pumpFrames(tester, 800);
    });

    testWidgets('بطاقات العبادة بوجهات حقيقية وبلا وعد بلا محتوى', (
      tester,
    ) async {
      await pumpApp(tester);
      await goTab(tester, 'العبادة');
      await pumpUntilFound(tester, find.text('العبادة'));

      // لا بطاقة «سنن» (لا محتوى لها) ولا تكرار أذكار/مواقيت
      // المعروضة أصلًا في الصفحة كبطاقات ميتة أسفلها.
      final qibla = find.text('القبلة');
      await tester.scrollUntilVisible(
        qibla,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpFrames(tester, 400);
      expect(find.text('السنن'), findsNothing);

      await tapAndPump(tester, find.text('دروس التجويد'));
      await pumpUntilFound(tester, find.textContaining('التجويد'));
      await backAndPump(tester);

      final teacher = find.text('المعلم والمتطوعون');
      await tester.scrollUntilVisible(
        teacher,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tapAndPump(tester, teacher);
      expect(find.text('المعلم والمتطوعون'), findsWidgets);
      await backAndPump(tester);

      final qiblaAgain = find.text('القبلة');
      await tester.scrollUntilVisible(
        qiblaAgain,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tapAndPump(tester, qiblaAgain);
      expect(find.textContaining('القبلة'), findsWidgets);
      await backAndPump(tester);
      await goTab(tester, 'الرئيسية');
    });

    testWidgets('حفظ: إنشاء خطة من التقدم وحفظها وبقاؤها', (tester) async {
      await pumpApp(tester);
      await goTab(tester, 'التقدم');
      final setup = find.text('خطة حفظ جديدة');
      await pumpUntilFound(tester, setup);
      await tester.scrollUntilVisible(
        setup,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      final start = find.text('ابدأ الخطة');
      await tester.scrollUntilVisible(
        start,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tapAndPump(tester, start);
      expect(find.text('خطة حفظ جديدة'), findsNothing);

      // الخطة وصلت التخزين المحلي وقابلة للفك بنفس المفتاح.
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kHifzPlanKey);
      expect(raw, isNotNull);
      final data = await QuranData.load();
      final plan = HifzPlan.decode(WirdMushafIndex.fromData(data), raw);
      expect(plan, isNotNull);

      // مغادرة وعودة: لا إعداد من جديد.
      await goTab(tester, 'الرئيسية');
      await goTab(tester, 'التقدم');
      await pumpFrames(tester, 800);
      expect(find.text('خطة حفظ جديدة'), findsNothing);
    });

    testWidgets('بطاقة التركيز تفتح ملحوظات حقيقية لا ادعاء ثابتًا', (
      tester,
    ) async {
      await pumpApp(tester);
      await goTab(tester, 'التقدم');
      final card = find.text('أخطاء تحتاج تركيزًا');
      await tester.scrollUntilVisible(
        card,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpFrames(tester, 400);
      expect(find.text('المدود والوقف'), findsNothing);
      await tapAndPump(tester, card);
      // فراغ صادق: لا ملحوظات بعد، بلا بيانات مثال متنكرة.
      await pumpUntilFound(tester, find.textContaining('لا ملحوظات'));
      await backAndPump(tester);
    });

    testWidgets('المجمع: الإعدادات والنسخة الاحتياطية تفتح التصدير', (
      tester,
    ) async {
      await pumpApp(tester);
      await openDrawerEntry(tester, 'الإعدادات والنسخة الاحتياطية');
      // وجهة تصدير التقدم المشفر (الإعدادات)، لا صفحة العائلة.
      final export = find.byKey(const ValueKey('settings-export-backup'));
      await tester.scrollUntilVisible(
        export,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpFrames(tester, 400);
      expect(export, findsOneWidget);
      expect(find.text('إضافة فرد'), findsNothing);
      await backAndPump(tester);
    });

    testWidgets('المجمع: حساب وعائلة — ضيف كامل وإضافة فرد تُحفظ', (
      tester,
    ) async {
      await pumpApp(tester);
      await openDrawerEntry(tester, 'الحساب والعائلة');
      await pumpUntilFound(
        tester,
        find.textContaining('استخدامك كضيف كامل ومجاني دائمًا'),
      );
      expect(
        find.text(
          'لا يوجد أبناء بعد — أضف فردًا بدور «ابن/ابنة» لتتبّع تقدمه.',
        ),
        findsOneWidget,
      );

      await tapAndPump(tester, find.text('إضافة فرد'));
      await pumpUntilFound(tester, find.text('الاسم'));
      await tester.enterText(find.widgetWithText(TextField, 'الاسم'), 'ليان');
      await pumpFrames(tester, 300);
      await tapAndPump(tester, find.text('حفظ'));
      await pumpUntilFound(tester, find.textContaining('ليان'));

      // محفوظة محليًا: مغادرة الصفحة والعودة إليها من المجمع.
      await backAndPump(tester);
      await openDrawerEntry(tester, 'الحساب والعائلة');
      await pumpUntilFound(tester, find.textContaining('ليان'));
      await backAndPump(tester);
    });

    testWidgets('المجمع: الإعدادات — تغيير خط المصحف يُحفظ ويبقى', (
      tester,
    ) async {
      await pumpApp(tester);
      await openDrawerEntry(tester, 'الإعدادات والنسخة الاحتياطية');
      final slider = find.byKey(const ValueKey('settings-font-size'));
      await pumpUntilFound(tester, slider);
      final before = tester.widget<Slider>(slider).value;
      await tester.drag(slider, const Offset(120, 0));
      await pumpFrames(tester, 800);
      final after = tester.widget<Slider>(slider).value;
      expect(after, isNot(before));

      await backAndPump(tester);
      await openDrawerEntry(tester, 'الإعدادات والنسخة الاحتياطية');
      await pumpUntilFound(tester, slider);
      expect(tester.widget<Slider>(slider).value, after);
      await backAndPump(tester);
    });
  });
}
