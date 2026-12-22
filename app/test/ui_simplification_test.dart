// SPDX-License-Identifier: AGPL-3.0-or-later
/// تبسيط الواجهة (تقييم 2026-12-21، مسار 1): أول شاشة بلا جدار
/// نص وزر التسميع هو الأساسي، ودرج «المجمع» مجمّع في أربع
/// مجموعات واضحة بصفوف مدمجة، وبلا مداخل مكررة أو ميتة
/// (المسابقات=الاختبارات، النسخة=الإعدادات، الفتاوى المؤجلة،
/// القراء المعطّلون، مركز المعلم قيد البناء).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/mushaf_pages.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('درج المجمع: مجمّع وبلا مكرر/ميت', () {
    test('الأقسام الحية فقط، في أربع مجموعات مرتبة، باللغات الثلاث', () {
      for (final s in [AppStrings.ar, AppStrings.en, AppStrings.id]) {
        final release = s.drawerSectionsFor(includeDev: false);
        expect(release.length, 19, reason: s.appLanguage.name);
        final ids = [for (final section in release) section.id];
        // المكرر والميت خارج الدرج.
        for (final dead in [
          'competitions', // = exams، نفس الصفحة
          'backup', // = settings، نفس الصفحة
          'fatwa', // مؤجل حتى اتفاق رسمي
          'reciters', // صوت معطّل حتى التراخيص
          'liveTeacher', // مركز قيد البناء؛ جلسات المتطوعين باقية
        ]) {
          expect(ids, isNot(contains(dead)), reason: dead);
        }
        expect(ids.where((id) => id == 'exams').length, 1);
        expect(ids, contains('volunteers'));
        // أربع مجموعات، كل قسم في مجموعته، بترتيب متصل لا يتكرر.
        final groups = <String>[];
        for (final section in release) {
          expect(section.group.trim(), isNotEmpty, reason: section.id);
          if (groups.isEmpty || groups.last != section.group) {
            expect(
              groups,
              isNot(contains(section.group)),
              reason: 'مجموعة غير متصلة: ${section.group}',
            );
            groups.add(section.group);
          }
        }
        expect(groups, [
          s.drawerGroupLearn,
          s.drawerGroupPractice,
          s.drawerGroupFamily,
          s.drawerGroupApp,
        ]);
        // عنوان الإعدادات يقول إن النسخة الاحتياطية داخله.
        final settings = release.singleWhere((e) => e.id == 'settings');
        expect(settings.title, s.drawerSettingsTitle);
      }
      expect(AppStrings.ar.drawerSettingsTitle, 'الإعدادات والنسخة الاحتياطية');
      expect(AppStrings.ar.drawerGroupLearn, 'اقرأ وتعلّم');
      expect(AppStrings.ar.drawerGroupPractice, 'مارس وتابع');
      expect(AppStrings.ar.drawerGroupFamily, 'العائلة والمجتمع');
      expect(AppStrings.ar.drawerGroupApp, 'التطبيق وجهازي');
    });

    testWidgets('الدرج يعرض عناوين المجموعات وصفوفًا مدمجة', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await LanguageController.instance.setLanguage(AppLanguage.ar);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: AppDrawer(palette: Palette.dawn)),
        ),
      );
      await tester.pump();
      // أول مجموعة وأقسامها ظاهرة بلا تمرير، والميت غائب.
      expect(find.text('اقرأ وتعلّم'), findsOneWidget);
      expect(find.text('البحث الموحد'), findsOneWidget);
      expect(find.text('التفسير'), findsOneWidget);
      expect(find.text('الفتاوى'), findsNothing);
      expect(find.text('المسابقات'), findsNothing);
      expect(find.text('مكتبة القراء'), findsNothing);
      // صف مدمج بلا قصّ: العنوان والوصف يلفّان بدل ellipsis
      // (عند 200% كان القصّ يخفي اسم القسم). خط الاختبار Ahem
      // عرضه نحو ضعف خطوط الأجهزة فيلفّ الوصف أسطرًا أكثر
      // ويرفع الصف لنحو 142dp هنا، بينما على جهاز حقيقي يبقى
      // سطرين على الأكثر؛ السقف يحرس عودة البطاقات العملاقة
      // دون فرض قصّ المحتوى.
      final row = find.byKey(const ValueKey('drawerRow-unifiedSearch'));
      expect(row, findsOneWidget);
      expect(tester.getSize(row).height, lessThanOrEqualTo(150));
      // بقية المجموعات أسفل التمرير: سحب يدوي محدود (لا
      // scrollUntilVisible الذي يعلق مع درج داخل جسم الشاشة).
      // الصفوف أطول بعد اللفّ، فالسحبات أكثر حتى آخر مجموعة.
      for (var i = 0; i < 10; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('التطبيق وجهازي'), findsOneWidget);
      expect(find.text('الإعدادات والنسخة الاحتياطية'), findsOneWidget);
      expect(find.text('النسخة الاحتياطية'), findsNothing);
    });
  });

  group('أول شاشة: بلا جدار نص', () {
    testWidgets('سطر واحد وزر تسميع أساسي مملوء', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await LanguageController.instance.setLanguage(AppLanguage.ar);
      var started = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                OnboardingCard(
                  onStartTasmee: () => started = true,
                  store: MemoryOnboardingStore(),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final s = AppStrings.ar;
      expect(find.text(s.onboardingTitle), findsOneWidget);
      expect(find.text(s.onboardingFreeGuest), findsOneWidget);
      // فقرات الشرح القديمة غائبة من بوابة الدخول.
      expect(find.text(s.onboardingHow), findsNothing);
      expect(find.text(s.onboardingHafsOnly), findsNothing);
      expect(find.text(s.onboardingAudio), findsNothing);
      // التسميع هو الفعل الأساسي المملوء؛ الإعداد ثانوي نصي.
      final start = find.byKey(const ValueKey('onboardingStart'));
      expect(tester.widget(start), isA<FilledButton>());
      final setup = find.byKey(const ValueKey('onboardingSetup'));
      expect(tester.widget(setup), isA<TextButton>());
      expect(find.byKey(const ValueKey('onboardingSkip')), findsOneWidget);
      // البطاقة كلها قصيرة: أقل من ربع شاشة هاتف، لا 60% منها.
      final card = find.byKey(const ValueKey('onboardingCard'));
      // خط بيئة الاختبار أعرض من خط الجهاز؛ الحد هنا يثبت
      // أنها ليست ~60% كما كانت، لا قياس جهاز.
      expect(tester.getSize(card).height, lessThan(844 * 0.42));
      await tester.tap(start);
      await tester.pump();
      expect(started, isTrue);
    });
  });

  group('المصحف: الصفحات افتراضيًا كالمصحف الورقي', () {
    testWidgets('يفتح على الصفحات وزر الإكمال، والفهارس ثانوية', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      await LanguageController.instance.setLanguage(AppLanguage.ar);
      await tester.runAsync(QuranData.load);
      await tester.pumpWidget(
        const MaterialApp(
          home: AppLanguageScope(
            language: AppLanguage.ar,
            child: LocalizedDirectionality(
              language: AppLanguage.ar,
              child: Scaffold(body: MushafPage(palette: Palette.dawn)),
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // الافتراضي: الصفحات (زر بدء/إكمال + شبكة صفحات)، لا فهرس سور.
      expect(find.byKey(const ValueKey('mushafContinuePage')), findsOneWidget);
      expect(find.text('ابدأ القراءة من صفحة ١'), findsOneWidget);
      expect(find.text('الفهرس'), findsNothing);
      // ترتيب التبويبات: الصفحات أولًا ثم السور/الأجزاء/الإشارات.
      final pagesX = tester.getCenter(find.text('الصفحات')).dx;
      final surahsX = tester.getCenter(find.text('السور')).dx;
      expect(pagesX, greaterThan(surahsX)); // RTL: الأول أقصى اليمين
      // زر الإكمال يفتح قارئ الصفحة ١.
      await tester.tap(find.byKey(const ValueKey('mushafContinuePage')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining('صفحة ١ من ٦٠٤'), findsOneWidget);
    });

    testWidgets('تقليب بالسحب: يمينًا للتالية ويسارًا للسابقة في العربية', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await LanguageController.instance.setLanguage(AppLanguage.ar);
      final data = (await tester.runAsync(QuranData.load))!;
      expect(data.pageCount, 604);
      await tester.pumpWidget(
        MaterialApp(home: MushafPageReaderPage(data: data, initialPage: 10)),
      );
      await tester.pump();
      expect(find.textContaining('صفحة ١٠ من ٦٠٤'), findsOneWidget);
      await tester.fling(
        find.byKey(const ValueKey('mushafPageSwipe')),
        const Offset(400, 0),
        1200,
      );
      await tester.pump();
      expect(find.textContaining('صفحة ١١ من ٦٠٤'), findsOneWidget);
      await tester.fling(
        find.byKey(const ValueKey('mushafPageSwipe')),
        const Offset(-400, 0),
        1200,
      );
      await tester.pump();
      expect(find.textContaining('صفحة ١٠ من ٦٠٤'), findsOneWidget);
    });
  });

  group('إصلاحات لقطات إعادة التصميم (2026-12-21)', () {
    testWidgets('أول فتح: ترحيب واحد وفعل تسميع رئيسي واحد', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await LanguageController.instance.setLanguage(AppLanguage.ar);
      await tester.pumpWidget(
        MaterialApp(
          home: AppLanguageScope(
            language: AppLanguage.ar,
            child: LocalizedDirectionality(
              language: AppLanguage.ar,
              child: Scaffold(
                body: HomePage(palette: Palette.dawn, onGo: (_) {}),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final s = AppStrings.ar;
      // ترحيب البطاقة وحده، بلا «أهلًا بك» ثانية فوقه.
      expect(find.text(s.onboardingTitle), findsOneWidget);
      expect(find.text(s.homeTitle), findsNothing);
      // فعل رئيسي واحد: «ابدأ أول تسميع» بلا نية يوم وزرها.
      expect(find.byKey(const ValueKey('onboardingStart')), findsOneWidget);
      expect(find.text(s.homeIntentionTitle), findsNothing);
      expect(find.text(s.homeStartTasmee), findsNothing);
      // بعد التخطي تعود ترويسة الرئيسية ونية اليوم وزرها.
      await tester.tap(find.byKey(const ValueKey('onboardingSkip')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(s.onboardingTitle), findsNothing);
      expect(find.text(s.homeTitle), findsOneWidget);
      expect(find.text(s.homeIntentionTitle), findsOneWidget);
      expect(find.text(s.homeStartTasmee), findsOneWidget);
    });

    testWidgets('المصحف: تبويب سطر واحد، بلا شرح إملاء، شبكة مكثفة', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await LanguageController.instance.setLanguage(AppLanguage.ar);
      await tester.runAsync(QuranData.load);
      await tester.pumpWidget(
        const MaterialApp(
          home: AppLanguageScope(
            language: AppLanguage.ar,
            child: LocalizedDirectionality(
              language: AppLanguage.ar,
              child: Scaffold(body: MushafPage(palette: Palette.dawn)),
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // «الصفحات» سطر واحد لا ينكسر، وبلا أيقونة اختيار تزاحمه.
      final segmented = tester.widget<SegmentedButton<int>>(
        find.byType(SegmentedButton<int>),
      );
      expect(segmented.showSelectedIcon, isFalse);
      expect(tester.getSize(find.text('الصفحات')).height, lessThan(30));
      // لا شرح إملاء ثابت تحت البحث.
      expect(find.textContaining('الإملاء من لوحة مفاتيح'), findsNothing);
      // شبكة مكثفة: بلاطة أضيق وأقصر، وصفحة ٢٠ داخل الشاشة.
      final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithMaxCrossAxisExtent;
      expect(delegate.maxCrossAxisExtent, 72);
      expect(delegate.mainAxisExtent, 90);
      expect(find.text('٢٠'), findsOneWidget);
      expect(tester.getRect(find.text('٢٠')).bottom, lessThanOrEqualTo(844));
    });

    test('تنبيه AI مختصر مع بقاء المعنى القانوني باللغات الثلاث', () {
      final ar = AppStrings.ar.tasmeeDisclaimer;
      expect(ar, contains('قد يخطئ'));
      expect(ar, contains('ليس بديلًا عن معلم متقن مجاز'));
      expect(ar.length, lessThan(110));
      expect(AppStrings.en.tasmeeDisclaimer, contains('can make mistakes'));
      expect(
        AppStrings.en.tasmeeDisclaimer,
        contains('not a substitute for a qualified, certified teacher'),
      );
      expect(AppStrings.id.tasmeeDisclaimer, contains('bisa keliru'));
      expect(AppStrings.id.tasmeeDisclaimer, contains('bukan pengganti guru'));
    });
  });
}
