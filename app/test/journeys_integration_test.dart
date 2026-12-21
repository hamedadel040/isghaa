// اختبارات تكامل واجهة: رحلات كاملة بمحاكاة الواجهة داخل التطبيق
// الحقيقي (MuaalemApp) لا صفحات معزولة — قراءة وحفظ آية، تسميع يدوي،
// ورد/ختمة، وبحث موحّد يصل لنتيجة ويفتحها. كل رحلة تتحقق أيضًا من
// الحفظ المحلي أو من بقاء الحالة بعد مغادرة القسم والعودة إليه.
//
// ملاحظات بيئة الاختبار:
// - تُحمَّل الـassets مرة واحدة على الساعة الحقيقية في setUpAll حتى
//   تكتمل FutureBuilderات داخل زمن الاختبار الوهمي من الكاش.
// - فتح قسم العبادة يعيد جدولة الإشعارات عند كل فتح؛ منصة
//   الإشعارات غير مسجلة في بيئة الاختبار، وفشلها يجب أن يُلتقط
//   في الواجهة ولا يعطّل الرحلة (سلوك مقصود ومختبَر هنا ضمنًا).
// - لا pumpAndSettle أثناء جلسة تسميع جارية أو قسم العبادة: مؤقت
//   الجلسة وعدّاد مواقيت الصلاة دوريان ولا يستقران أبدًا.
import 'dart:convert';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/unified_search.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;

  setUpAll(() async {
    data = await QuranData.load();
    // تسخين كاش الـassets لكل مصادر البحث والأذكار.
    await UnifiedSearchIndex.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await LanguageController.instance.setLanguage(AppLanguage.ar);
    await tester.pumpWidget(const MuaalemApp());
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// ينتظر ظهور عنصر مع إعطاء الـassets فرصة على الساعة الحقيقية.
  Future<void> pumpUntilFound(
    WidgetTester tester,
    Finder finder, {
    int tries = 40,
  }) async {
    for (var i = 0; i < tries; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.pump(const Duration(milliseconds: 100));
      if (finder.evaluate().isNotEmpty) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(finder, findsWidgets, reason: 'لم يظهر العنصر المنتظر: $finder');
  }

  /// يضخ الزمن على إطارات متتابعة: انتقالات الصفحات والدرج لا
  /// تكتمل بقفزة زمنية واحدة في إطار واحد.
  Future<void> pumpFrames(WidgetTester tester, int milliseconds) async {
    for (var elapsed = 0; elapsed < milliseconds; elapsed += 100) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tapAndPump(
    WidgetTester tester,
    Finder finder, {
    int milliseconds = 400,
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
    // pageBack يبحث عن BackButton من flutter/material، والتطبيق
    // يستخدم material_ui فلا يجده؛ نضغط زر الرجوع الظاهر نفسه.
    await tester.tap(find.byType(BackButton));
    await pumpFrames(tester, 900);
  }

  group('رحلات كاملة بمحاكاة الواجهة', () {
    testWidgets('قراءة وحفظ آية: مصحف ← قارئ ← علامة وحفظ ← عودة ومتابعة', (
      tester,
    ) async {
      await pumpApp(tester);
      await goTab(tester, 'المصحف');
      await pumpUntilFound(tester, find.byType(TextField));

      // بحث داخل المصحف عن سورة وفتحها من الفهرس.
      await tester.enterText(find.byType(TextField), 'الكهف');
      await tester.pump(const Duration(milliseconds: 400));
      final surahCard = find.widgetWithText(SoftCard, 'الكهف');
      await pumpUntilFound(tester, surahCard);
      await tapAndPump(tester, surahCard, milliseconds: 500);
      expect(find.text('سورة الكهف'), findsOneWidget);

      // الضغط على الآية الثانية يحفظ موضع الوقوف، ثم علامة + حفظ.
      final ayah2 = find.textContaining(
        data.surah(18).verses[1].substring(0, 18),
      );
      // القائمة كسولة: الآية الثانية قد لا تكون مبنية بعد تحت الطية.
      await tester.scrollUntilVisible(
        ayah2.first,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await pumpFrames(tester, 300);
      // الصفحة المتصلة فقرة واحدة: ننقر موضع مقطع الآية الثانية
      // نفسه لا مركز الفقرة، فيفتح ورقة إجراءاتها.
      Future<void> tapAyah2() async {
        final paragraph = tester.renderObject<RenderParagraph>(ayah2.first);
        final plain = tester.widget<Text>(ayah2.first).textSpan!.toPlainText();
        final index = plain.indexOf(data.surah(18).verses[1].substring(0, 18));
        final box = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: index, extentOffset: index + 5),
            )
            .first;
        await tester.tapAt(paragraph.localToGlobal(box.toRect().center));
        await pumpFrames(tester, 800);
      }

      await tapAyah2();
      await tapAndPump(
        tester,
        find.byKey(const ValueKey('ayah-action-bookmark')),
        milliseconds: 200,
      );
      await tapAyah2();
      await tapAndPump(
        tester,
        find.byKey(const ValueKey('ayah-action-memorized')),
        milliseconds: 200,
      );

      // الحفظ وصل فعلًا إلى التخزين المحلي لا الذاكرة فقط.
      final persisted = await LocalStateController(SharedPrefsLocalStore())
          .load();
      const position = AyahPosition(surah: 18, ayah: 2);
      expect(persisted.lastPosition, position);
      expect(persisted.bookmarks, contains(position));
      expect(persisted.memorized, contains(position));

      // عودة للمصحف: العلامة ظاهرة في تبويبها وتفتح القارئ عندها.
      await backAndPump(tester);
      await tapAndPump(tester, find.text('الإشارات'));
      final bookmarkCard = find.text('سورة الكهف، الآية ٢');
      await pumpUntilFound(tester, bookmarkCard);
      await tapAndPump(tester, bookmarkCard, milliseconds: 500);
      expect(find.text('سورة الكهف'), findsOneWidget);
      await backAndPump(tester);

      // الرئيسية تعرض «أكمل من حيث وقفت» عند نفس الآية وتفتحها.
      await goTab(tester, 'الرئيسية');
      expect(find.text('أكمل من حيث وقفت'), findsOneWidget);
      final continueCard = find.text('سورة الكهف، الآية ٢');
      await pumpUntilFound(tester, continueCard);
      await tapAndPump(tester, continueCard, milliseconds: 500);
      expect(find.text('سورة الكهف'), findsOneWidget);
      await backAndPump(tester);
    });

    testWidgets('تسميع يدوي: اختيار نطاق ← كشف وتقييم ← ملخص ← جلسة جديدة', (
      tester,
    ) async {
      await pumpApp(tester);
      await goTab(tester, 'التسميع');
      await pumpUntilFound(tester, find.text('جلسة تسميع جديدة'));

      // تضييق النطاق إلى أول ٣ آيات من الفاتحة من قائمة «إلى آية».
      final toAyahDropdown = find.byType(DropdownButton<int>).at(2);
      await tapAndPump(tester, toAyahDropdown);
      await tester.tap(find.text('٣').last);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('الفاتحة ١–٣: ٣ آية'), findsOneWidget);

      await tapAndPump(
        tester,
        find.byKey(const ValueKey('tasmeeStartSession')),
      );
      // الآيات مخفية في البداية.
      expect(find.textContaining('الآية مخفية. سمّعها'), findsOneWidget);
      expect(find.text('الآية ١ من ٣ • أتممت ٠ • تعثرت في ٠'), findsOneWidget);

      // كشف تدريجي يُظهر نص الآية الأولى الحقيقي.
      await tapAndPump(
        tester,
        find.byKey(const ValueKey('tasmeeRevealNext')),
        milliseconds: 200,
      );
      expect(
        find.textContaining(data.surah(1).verses.first.substring(0, 12)),
        findsWidgets,
      );

      // تقييم يدوي: إتمام يتقدم، وتعثر يتقدم، مع سطر تقدم محدّث.
      await tapAndPump(
        tester,
        find.byKey(const ValueKey('tasmeeMarkCompleted')),
        milliseconds: 200,
      );
      expect(find.text('الآية ٢ من ٣ • أتممت ١ • تعثرت في ٠'), findsOneWidget);
      await tapAndPump(
        tester,
        find.byKey(const ValueKey('tasmeeMarkStumbled')),
        milliseconds: 200,
      );
      expect(find.text('الآية ٣ من ٣ • أتممت ١ • تعثرت في ١'), findsOneWidget);

      // تنقّل للخلف والأمام داخل النطاق.
      await tapAndPump(tester, find.text('السابقة'), milliseconds: 200);
      expect(find.textContaining('الآية ٢ من ٣'), findsOneWidget);
      await tapAndPump(tester, find.text('التالية'), milliseconds: 200);
      expect(find.textContaining('الآية ٣ من ٣'), findsOneWidget);

      // إنهاء: ملخص بالأعداد وآية التعثر، ثم جلسة جديدة تعيد الاختيار.
      await tapAndPump(
        tester,
        find.byKey(const ValueKey('tasmeeFinishSession')),
      );
      expect(find.text('ملخص الجلسة'), findsOneWidget);
      expect(find.text('الفاتحة ١–٣ • رواية حفص'), findsOneWidget);
      expect(find.text('آيات التعثر'), findsOneWidget);
      expect(find.text('٢'), findsOneWidget);
      await tapAndPump(tester, find.byKey(const ValueKey('tasmeeNewSession')));
      expect(find.text('جلسة تسميع جديدة'), findsOneWidget);
    });

    testWidgets('ورد: إنشاء خطة ← إنجاز اليوم ← بقاؤها بعد مغادرة القسم', (
      tester,
    ) async {
      await pumpApp(tester);

      // ورد اليوم افتراضي في الرئيسية؛ إنشاء الخطة بصفحة مستقلة.
      final setupTitle = find.text('خطة ختمة جديدة');
      await tester.scrollUntilVisible(
        setupTitle,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(setupTitle, findsOneWidget);
      await tapAndPump(tester, setupTitle);

      // وضع صفحات يوميًا، صفحتان كل يوم. عناصر صفحة الإنشاء
      // ظاهرة كلها؛ ensureVisible داخل تمريرها يفقد العنصر.
      await tester.tap(find.widgetWithText(ChoiceChip, 'صفحات يوميًا'));
      await pumpFrames(tester, 300);
      await tester.tap(find.widgetWithText(ChoiceChip, '٢'));
      await pumpFrames(tester, 300);
      expect(find.text('٢ صفحة كل يوم'), findsOneWidget);
      await tester.tap(find.text('ابدأ الختمة'));
      await pumpFrames(tester, 1000);

      expect(find.text('تقدم الختمة: ٠٪'), findsOneWidget);
      expect(find.text('ورد اليوم (اليوم ١)'), findsOneWidget);
      expect(find.textContaining('من الفاتحة ١ إلى'), findsOneWidget);

      // إنجاز ورد اليوم يتقدم بالخطة ليومها الثاني ويُحفظ محليًا.
      await tapAndPump(tester, find.text('أتممت القراءة'));
      expect(find.text('ورد اليوم (اليوم ٢)'), findsOneWidget);
      expect(find.textContaining('أنجزت ١ من'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      final savedPlan = WirdPlan.decode(prefs.getString('isghaa_wird_plan'));
      expect(savedPlan, isNotNull);
      expect(savedPlan!.completedDays, 1);
      expect(savedPlan.currentDay?.dayIndex, 2);

      // الإنجاز سُجّل مؤرخًا في سجل الإحصاء اليومي بآيات اليوم الأول.
      // التسجيل غير متزامن على طابور السجل (ويعمل في المنطقة
      // الجذر)، فلا تكفي ضخّات الزمن الوهمي: انتظار حقيقي
      // محدود حتى يظهر المفتاح، بدل قراءة سباقية (فشل CI
      // 2026-12-21 حين سبقته رحلة تسميع في الملف نفسه).
      String? statsRaw;
      for (var i = 0; i < 40 && statsRaw == null; i++) {
        statsRaw = prefs.getString('isghaa.stats_log.v1');
        if (statsRaw != null) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(statsRaw, isNotNull);
      final statsJson = jsonDecode(statsRaw!) as Map<String, dynamic>;
      final entries = statsJson['entries'] as List<dynamic>;
      expect(entries.length, 1);
      final entry = entries.single as Map<String, dynamic>;
      expect(entry['kind'], 'wird');
      expect(entry['ayahs'], savedPlan.previousDay!.ayahCount);

      // مغادرة القسم والعودة: الخطة تُستعاد من الحفظ لا من الذاكرة.
      await goTab(tester, 'العبادة');
      await goTab(tester, 'الرئيسية');
      final day2 = find.text('ورد اليوم (اليوم ٢)');
      await tester.scrollUntilVisible(
        day2,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(day2, findsOneWidget);
      expect(find.text('ابدأ الختمة'), findsNothing);
    });

    testWidgets('بحث موحد: من المجمع ← نتيجة مصنفة ← فتح نصها الكامل', (
      tester,
    ) async {
      await pumpApp(tester);

      // فتح المجمع (الدرج) والدخول للبحث الموحد.
      await tester.tap(find.byIcon(Icons.menu));
      await pumpFrames(tester, 800);
      expect(find.text('المجمع'), findsOneWidget);
      await tapAndPump(tester, find.text('البحث الموحد'), milliseconds: 600);
      expect(find.text('البحث الموحّد'), findsOneWidget);
      // الحقل يظهر فورًا أثناء تجهيز الفهرس في الخلفية، فالانتظار
      // على ملخص المداخل نفسه لا على الحقل.
      await pumpUntilFound(tester, find.textContaining('مدخلًا'));
      expect(find.textContaining('مدخلًا'), findsOneWidget);

      // استعلام بلا نتائج ثم مسح والعودة لقائمة المصادر.
      await tester.enterText(find.byType(TextField), 'ققققزززز');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('لا نتائج مطابقة'), findsOneWidget);
      await tester.tap(find.byTooltip('مسح البحث'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('مدخلًا'), findsOneWidget);

      // عبارة آية الكرسي بلا تشكيل تصل لنتيجتها المصنفة بمصدرها.
      await tester.enterText(find.byType(TextField), 'الحي القيوم');
      await tester.pump(const Duration(milliseconds: 400));
      final hitTitle = find.textContaining('سورة البقرة — الآية 255');
      await pumpUntilFound(tester, hitTitle);
      expect(hitTitle, findsOneWidget);
      expect(find.textContaining('صفحة المصحف 42'), findsOneWidget);
      expect(find.textContaining('القرآن الكريم ('), findsOneWidget);

      // فتح النتيجة يعرض نص الآية الكامل في ورقة سفلية.
      await tapAndPump(tester, hitTitle, milliseconds: 600);
      final fullText = find.byType(SelectableText);
      expect(fullText, findsOneWidget);
      expect(
        tester.widget<SelectableText>(fullText).data,
        data.surah(2).verses[254],
      );

      // إغلاق الورقة والعودة للرئيسية.
      await tester.tapAt(const Offset(600, 120));
      await pumpFrames(tester, 900);
      expect(find.byType(SelectableText), findsNothing);
      await backAndPump(tester);
      expect(find.text('الرئيسية'), findsOneWidget);
      expect(find.text('المجمع'), findsNothing);
    });
  });
}
