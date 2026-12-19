// رحلة مستخدم جديد من أول فتح حتى أول تسميع: ترحيب قصير أول مرة
// فقط (قابل للتخطي، محفوظ محليًا، يشرح مجاني/ضيف/حفص AI/مصير
// الصوت)، لا يظهر في الفتحات اللاحقة، وزرّه يقود لجلسة تسميع
// حقيقية واحدة بلا بطاقة تجريبية وهمية. ودرج «المجمع» يصل فعلًا
// لصفحة حزم المحتوى.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/content_packs_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _noop() {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await LanguageController.instance.setLanguage(AppLanguage.ar);
  });

  Future<void> pumpApp(WidgetTester tester, {Key? key}) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MuaalemApp(key: key));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
    }
    expect(finder, findsWidgets, reason: 'لم يظهر: $finder');
  }

  testWidgets('أول فتح: ترحيب يشرح الأساسيات، والتخطي يحفظ ولا يعود', (
    tester,
  ) async {
    await LanguageController.instance.setLanguage(AppLanguage.ar);
    await pumpApp(tester);

    expect(find.byKey(const ValueKey('onboardingCard')), findsOneWidget);
    expect(find.textContaining('مجاني بالكامل وبلا حساب'), findsOneWidget);
    expect(find.textContaining('اختر السورة ونطاق الآيات'), findsOneWidget);
    expect(find.textContaining('التصحيح الذكي لحفص فقط'), findsOneWidget);
    // مصير الصوت بصدق: نسخة الخادم تُحذف، وملف الجهاز يبقى حتى
    // يحذفه المستخدم — لا وعد بحذف تلقائي شامل.
    expect(
      find.textContaining('تُحذف من الخادم بعد انتهاء المهمة'),
      findsOneWidget,
    );
    expect(find.textContaining('يبقى حتى تحذفه بنفسك'), findsOneWidget);
    // الترحيب لا يحجب التطبيق: أقسام التنقل حاضرة وقابلة للوصول.
    expect(find.text('التسميع'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('onboardingSkip')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('onboardingCard')), findsNothing);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kOnboardingSeenKey), 'seen');

    // فتح لاحق (حالة جديدة كليًا، نفس التخزين): لا ترحيب.
    await pumpApp(tester, key: UniqueKey());
    expect(find.byKey(const ValueKey('onboardingCard')), findsNothing);
    expect(find.text('أهلًا بك'), findsOneWidget);
  });

  testWidgets('مستخدم عائد: لا ترحيب من الأساس', (tester) async {
    SharedPreferences.setMockInitialValues({kOnboardingSeenKey: 'seen'});
    await LanguageController.instance.setLanguage(AppLanguage.ar);
    await pumpApp(tester);
    expect(find.byKey(const ValueKey('onboardingCard')), findsNothing);
  });

  testWidgets('زر البدء: يحفظ ويقود لأول جلسة تسميع حقيقية', (tester) async {
    await LanguageController.instance.setLanguage(AppLanguage.ar);
    await pumpApp(tester);

    await tester.tap(find.byKey(const ValueKey('onboardingStart')));
    await pumpUntilFound(tester, find.text('جلسة تسميع جديدة'));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kOnboardingSeenKey), 'seen');

    // جلسة واحدة: محدد رواية واحد وبلا ميكروفون وهمي، والافتراضي
    // الفاتحة كاملة فيبدأ المستخدم بخطوة واحدة.
    expect(find.text('حفص'), findsOneWidget);
    expect(find.text('اضغط وابدأ التسميع'), findsNothing);
    await tester.ensureVisible(
      find.byKey(const ValueKey('tasmeeStartSession')),
    );
    await tester.tap(find.byKey(const ValueKey('tasmeeStartSession')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // الآيات مخفية في البداية، والكشف التدريجي متاح.
    expect(find.textContaining('الآية مخفية. سمّعها'), findsOneWidget);
    expect(find.byKey(const ValueKey('tasmeeRevealNext')), findsOneWidget);
  });

  testWidgets('الترحيب بالإنجليزية LTR وبنفس الحقائق', (tester) async {
    await LanguageController.instance.setLanguage(AppLanguage.en);
    await pumpApp(tester);

    expect(find.text('Welcome to Isghaa'), findsOneWidget);
    expect(
      find.textContaining('Completely free, with no account'),
      findsOneWidget,
    );
    expect(find.textContaining('AI correction is Hafs-only'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('Welcome to Isghaa'))),
      TextDirection.ltr,
    );
    await tester.tap(find.byKey(const ValueKey('onboardingSkip')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('onboardingCard')), findsNothing);
  });

  testWidgets('الترحيب على هاتف ضيق بخط 200% بلا فيض', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: AppLanguageScope(
            language: AppLanguage.ar,
            child: const LocalizedDirectionality(
              language: AppLanguage.ar,
              child: Scaffold(
                body: SingleChildScrollView(
                  padding: EdgeInsets.all(16),
                  child: OnboardingCard(onStartTasmee: _noop),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('onboardingCard')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('المجمع يصل لحزم المحتوى المفعّلة مع رسالة المصدر', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({kOnboardingSeenKey: 'seen'});
    await LanguageController.instance.setLanguage(AppLanguage.ar);
    // مجلد مستندات حقيقي مؤقت حتى تُبنى الصفحة بمديرها الإنتاجي
    // المفعّل (بلا أي ضغطة تنزيل فلا شبكة في الاختبار).
    final docs = Directory.systemTemp.createTempSync('packs-journey-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => docs.path);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await ContentPacksRoutePage.resetSharedManagerForTesting();
      if (docs.existsSync()) docs.deleteSync(recursive: true);
    });
    await pumpApp(tester);
    await tester.tap(find.byIcon(Icons.menu));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final packs = find.text('حزم المحتوى');
    for (
      var i = 0;
      i < 12 && (packs.evaluate().isEmpty || tester.getCenter(packs).dy > 2000);
      i++
    ) {
      await tester.drag(
        find.descendant(
          of: find.byType(Drawer),
          matching: find.byType(ListView),
        ),
        const Offset(0, -500),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(packs, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(packs);
    await tester.pump(const Duration(seconds: 2));
    tester
        .widget<InkWell>(
          find.ancestor(of: packs, matching: find.byType(InkWell)).first,
        )
        .onTap!();
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    for (
      var i = 0;
      i < 30 && find.text('ترجمات المعاني').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(find.text('ترجمات المعاني'), findsOneWidget);
    expect(find.text('تنزيل'), findsWidgets);
    expect(find.textContaining('isghaa.vercel.app/packs'), findsWidgets);
    expect(find.textContaining('التصحيح الذكي لحفص فقط'), findsWidgets);
  });
}
