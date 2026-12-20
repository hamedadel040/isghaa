import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/about_page.dart';
import 'package:muaalem_app/accessibility.dart';
import 'package:muaalem_app/device_identity.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/main.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// مصفوفة إجهاد واجهة آلية (طبقة 2026-12-19): الشاشات الأساسية
/// التسع × عرض ضيق (280/320dp) × مقياس خط (100%/150%/200%) ×
/// لغة الواجهة (عربي RTL / إنجليزي LTR) × ثيمات ممثلة (dawn فاتح،
/// night ليلي، contrastDark عالي التباين الداكن) = 36 تركيبة لكل
/// شاشة، 324 ضخّة. أي فيض تخطيط (RenderFlex overflow) أو استثناء
/// بناء/رسم يُسقط التركيبة ويُجمع مع بقية السقوطات بدل الوقوف عند
/// أولها، حتى تظهر خريطة الفيوض كاملة في تشغيل واحد.
///
/// طبقة ثانية: تمرير عميق حتى آخر المحتوى في أسوأ الهندسات
/// (280dp/200% باللغتين وثيمين، 320dp/200% إنجليزي، 280dp/150%
/// عربي ليلي) لأن قائمة كسولة لا تبني ما تحت الطية؛ الهندسات
/// الأوسع/الأصغر خطًا أقل ضيقًا أفقيًا من هذه، فلا تُمرَّر كلها.
///
/// طبقة ثالثة: الهيكل الكامل (HomeShell) بارتفاع واقعي: التنقل بين
/// التبويبات الخمسة، تسميات شريط التنقل داخل حدوده عند 200%، وفتح
/// درج «المجمع» وتمريره لآخره داخل عرض الشاشة.
///
/// قصّ المحتوى الصامت (maxLines/ellipsis) إسقاط أيضًا، عدا إعفاء
/// ضيق موثق عند _isPlatformSingleLine لاتفاقيات منصة بسطر واحد
/// (عنوان AppBar وlabel/hint حقل وDropdown) نصها الكامل في
/// semantics ولا تدعم اللفّ أصلًا.
///
/// حدود صريحة: بيئة اختبار widget لا جهاز حقيقي؛ لا TalkBack ولا
/// VoiceOver فعلي، وخط الاختبار Ahem (عرض الحرف = 1em، نحو ضعف
/// خطوط الأجهزة) يجعل المصفوفة أشد من الواقع، فالفيض هنا إشارة
/// قوية لا حكم نهائي على جهاز بعينه، وغيابه لا يثبت سلامة كل جهاز.
/// تشغيلها يستغرق نحو دقيقة؛ على /tmp صغير (tmpfs) قد يمتلئ من
/// مجلدات flutter_tools المتزامنة فيُعلَّق التجميع — وجّه TMPDIR
/// لقرص واسع عند التشغيل المتوازي.

const _widths = <double>[280, 320];
const _scales = <double>[1, 1.5, 2];
const _languages = <AppLanguage>[AppLanguage.ar, AppLanguage.en];
const _modes = <AppThemeMode>[
  AppThemeMode.dawn,
  AppThemeMode.night,
  AppThemeMode.contrastDark,
];

QuranData? _quran;

typedef _ScreenBuilder = Widget Function(Palette palette, AppThemeMode mode);

/// الشاشات الأساسية ببنّائيها؛ الإعدادات بمخازن ذاكرة حتى لا تلمس
/// قرصًا، والقارئ بالفاتحة (آية طويلة حقيقية تُختبر منفصلة أدناه).
Map<String, _ScreenBuilder> get _screens => {
  'home': (p, _) => Scaffold(
    body: HomePage(palette: p, onGo: (_) {}),
  ),
  'mushaf': (p, _) => Scaffold(body: MushafPage(palette: p)),
  'reader': (p, _) =>
      SurahReaderPage(palette: p, data: _quran!, surah: _quran!.surah(1)),
  'tasmee': (p, _) => Scaffold(body: TasmeePage(palette: p)),
  'progress': (p, _) => Scaffold(body: ProgressPage(palette: p)),
  'worship': (p, mode) => Scaffold(
    body: WorshipPage(palette: p, mode: mode, onThemeChanged: (_) {}),
  ),
  // الدرج داخل جسم ضيق: يُقيَّد بعرض الشاشة (أضيق من 304 الافتراضية
  // على 320)، فهو إجهاد محافظ؛ هندسة الدرج الحقيقية في طبقة الهيكل.
  'drawer': (p, mode) => Scaffold(
    body: AppDrawer(palette: p, mode: mode, onThemeChanged: (_) {}),
  ),
  'settings': (p, mode) => SettingsPage(
    controller: SettingsController(store: MemorySettingsStore()),
    notificationSettings: NotificationSettings(),
    onNotificationSettingsChanged: (_) {},
    notificationStore: MemoryNotificationSettingsStore(),
    locationStore: MemoryLocationChoiceStore(),
    deviceTokenStore: MemoryDeviceTokenStore(),
    themeModeName: mode.name,
    onThemeModeNameChanged: (_) {},
    palette: SettingsPalette(
      surface: p.surface,
      primary: p.primary,
      accent: p.accent,
      text: p.text,
      muted: p.muted,
    ),
  ),
  'about': (p, _) => AboutPage(
    palette: AboutPalette(
      surface: p.surface,
      primary: p.primary,
      accent: p.accent,
      text: p.text,
      muted: p.muted,
    ),
  ),
};

Widget _app({
  required Widget home,
  required AppThemeMode mode,
  required AppLanguage language,
  required double scale,
}) {
  final p = Palette.of(mode);
  return MaterialApp(
    theme: accessibleTheme(
      A11yPalette(
        background: p.background,
        surface: p.surface,
        primary: p.primary,
        accent: p.accent,
        text: p.text,
        muted: p.muted,
        brightness: p.brightness,
      ),
      highContrast: mode == AppThemeMode.contrastDark,
    ),
    locale: language.locale,
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: AppLanguageScope(
        language: language,
        child: LocalizedDirectionality(language: language, child: child!),
      ),
    ),
    home: home,
  );
}

/// يفرّغ كل الاستثناءات المتراكمة ويرجع أول سطر من كلٍّ منها،
/// مع سطر creator إن وُجد حتى يُعرف موضع الفيض من التقرير وحده.
List<String> _drainExceptions(WidgetTester tester) {
  final out = <String>[];
  Object? e;
  while ((e = tester.takeException()) != null) {
    var detail = e.toString();
    // toString وحده سطر واحد؛ موضع الويدجت المسبب في التشخيصات.
    if (e is FlutterError) detail = e.toStringDeep();
    if (e is FlutterErrorDetails) {
      final nodes = e.informationCollector?.call() ?? const [];
      detail = '$detail\n${nodes.map((n) => n.toStringDeep()).join('\n')}';
      if (e.exception is FlutterError) {
        detail = '$detail\n${(e.exception as FlutterError).toStringDeep()}';
      }
    }
    final headline = e.toString().split('\n').first.trim();
    final where = detail
        .split('\n')
        .where(
          (l) =>
              l.contains('creator:') ||
              RegExp(r'lib/\w+\.dart:\d+').hasMatch(l),
        )
        .map((l) => l.trim())
        .firstOrNull;
    out.add(where == null ? headline : '$headline [$where]');
  }
  return out;
}

/// قصّ صامت: نص تجاوز maxLines (ellipsis أو clip) لا يرمي استثناء
/// فيض، لكن المستخدم يفقد جزءًا منه عند خط كبير/عرض ضيق. أي نص
/// محتوى مقصوص يُسقط التركيبة؛ الإصلاح تكديس/لفّ لا حذف محتوى.
///
/// إعفاء ضيق موثق لاتفاقيات منصة بسطر واحد لا تدعم اللفّ أصلًا:
/// عنوان AppBar، وlabel/hint/helper داخل InputDecorator، وتلميح/
/// عناصر DropdownButton. نصها الكامل يصل قارئ الشاشة عبر semantics،
/// وخط الاختبار (Ahem، عرض الحرف = 1em) أعرض بنحو الضعف من خطوط
/// الأجهزة، فيقصّها في الاختبار عند هندسات تتسع لها فعليًا. ما
/// أمكن تحسينه منها حُسّن في الكود (تسمية بحث قصيرة، hint يلفّ،
/// helper بلا سقف) لكنه لا يُحرَس هنا؛ قصّ أي نص خارج هذه الأسلاف
/// الثلاثة ما زال إسقاطًا صلبًا.
bool _isPlatformSingleLine(Element element) {
  var exempt = false;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is AppBar ||
        widget is InputDecorator ||
        widget.runtimeType.toString().startsWith('DropdownButton')) {
      exempt = true;
      return false;
    }
    return true;
  });
  return exempt;
}

List<String> _clippedTexts(WidgetTester tester) {
  final out = <String>[];
  for (final finder in <Finder>[
    find.byType(Text),
    find.byType(SelectableText),
  ]) {
    for (final element in finder.evaluate()) {
      if (_isPlatformSingleLine(element)) continue;
      final render = element.renderObject;
      if (render is RenderParagraph && render.didExceedMaxLines) {
        final text = render.text.toPlainText().replaceAll('\n', ' ');
        out.add(
          'clipped: "${text.length > 60 ? '${text.substring(0, 60)}…' : text}"',
        );
      }
    }
  }
  return out;
}

/// كل ما يُسقط تركيبة: استثناءات متراكمة + نصوص مقصوصة صامتًا.
/// بعد فشل تخطيط قد لا تكون الشجرة قابلة للمسح أصلًا، فالاستثناء
/// وحده يكفي لإسقاط التركيبة ولا نلمس عناصر غير مكتملة الحجم.
List<String> _problems(WidgetTester tester) {
  final exceptions = _drainExceptions(tester);
  if (exceptions.isNotEmpty) return exceptions;
  return _clippedTexts(tester).toSet().toList();
}

Future<void> _pumpCombo(
  WidgetTester tester, {
  required _ScreenBuilder build,
  required double width,
  required double scale,
  required AppLanguage language,
  required AppThemeMode mode,
  double height = 800,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    _app(
      home: build(Palette.of(mode), mode),
      mode: mode,
      language: language,
      scale: scale,
    ),
  );
  // إطاران: الأول للبناء، والثاني لما يصل من تحميل محلي غير متزامن
  // (بيانات المصحف مخزنة مسبقًا، التفضيلات وهمية) ولأنيميشن دخول قصير.
  await tester.pump(const Duration(milliseconds: 60));
  await tester.pump(const Duration(milliseconds: 350));
}

String _comboLabel(
  String screen,
  double width,
  double scale,
  AppLanguage language,
  AppThemeMode mode,
) =>
    '$screen ${width.toInt()}dp ${(scale * 100).toInt()}% '
    '${language.name} ${mode.name}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    _quran = await QuranData.load();
  });

  group('مصفوفة إجهاد كاملة: 9 شاشات × 36 تركيبة بلا فيض/استثناء', () {
    for (final entry in _screens.entries) {
      testWidgets(entry.key, (tester) async {
        addTearDown(tester.view.reset);
        final failures = <String>[];
        var combos = 0;
        for (final width in _widths) {
          for (final scale in _scales) {
            for (final language in _languages) {
              for (final mode in _modes) {
                combos++;
                await _pumpCombo(
                  tester,
                  build: entry.value,
                  width: width,
                  scale: scale,
                  language: language,
                  mode: mode,
                );
                for (final e in _problems(tester)) {
                  failures.add(
                    '${_comboLabel(entry.key, width, scale, language, mode)}: $e',
                  );
                }
              }
            }
          }
        }
        expect(combos, 36, reason: 'حجم مصفوفة ${entry.key}');
        expect(
          failures,
          isEmpty,
          reason: 'فيوض/استثناءات ${entry.key}:\n${failures.join('\n')}',
        );
      });
    }
  });

  group('تمرير عميق لآخر المحتوى في أسوأ الهندسات', () {
    const worst = <(double, double, AppLanguage, AppThemeMode)>[
      (280, 2, AppLanguage.ar, AppThemeMode.dawn),
      (280, 2, AppLanguage.en, AppThemeMode.contrastDark),
      (320, 2, AppLanguage.en, AppThemeMode.dawn),
      (280, 1.5, AppLanguage.ar, AppThemeMode.night),
    ];
    for (final entry in _screens.entries) {
      testWidgets('${entry.key} scroll-to-end', (tester) async {
        addTearDown(tester.view.reset);
        final failures = <String>[];
        for (final (width, scale, language, mode) in worst) {
          await _pumpCombo(
            tester,
            build: entry.value,
            width: width,
            scale: scale,
            language: language,
            mode: mode,
          );
          final label = _comboLabel(entry.key, width, scale, language, mode);
          for (final e in _problems(tester)) {
            failures.add('$label top: $e');
          }
          final scrollables = find.byType(Scrollable);
          if (scrollables.evaluate().isEmpty) continue;
          final state = tester.state<ScrollableState>(scrollables.first);
          final position = state.position;
          var steps = 0;
          // خطوة بارتفاع نافذة العرض تقريبًا حتى لا يقفز فوق محتوى
          // لم يُبنَ؛ سقف خطوات يحمي من قائمة لا نهائية.
          while (position.pixels < position.maxScrollExtent - 1 &&
              steps < 260) {
            steps++;
            final target = (position.pixels + 700).clamp(
              0.0,
              position.maxScrollExtent,
            );
            position.jumpTo(target);
            await tester.pump(const Duration(milliseconds: 40));
            for (final e in _problems(tester)) {
              failures.add('$label scroll@$target: $e');
            }
            // محتوى كسول قد يمدّ الحد الأقصى بعد البناء؛ الحلقة
            // تعيد قراءته كل خطوة.
          }
          expect(
            position.pixels,
            greaterThanOrEqualTo(position.maxScrollExtent - 1),
            reason: '$label وصل لآخر المحتوى في $steps خطوة',
          );
        }
        expect(
          failures,
          isEmpty,
          reason: 'فيوض تمرير ${entry.key}:\n${failures.join('\n')}',
        );
      });
    }
  });

  testWidgets('قارئ: آية طويلة حقيقية (البقرة 255) عند أسوأ هندسة', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final failures = <String>[];
    for (final (language, mode) in <(AppLanguage, AppThemeMode)>[
      (AppLanguage.ar, AppThemeMode.dawn),
      (AppLanguage.en, AppThemeMode.contrastDark),
    ]) {
      await _pumpCombo(
        tester,
        build: (p, _) => SurahReaderPage(
          palette: p,
          data: _quran!,
          surah: _quran!.surah(2),
          highlightAyah: 255,
        ),
        width: 280,
        scale: 2,
        language: language,
        mode: mode,
      );
      // قفزة التمييز لآية بعيدة تحتاج إطارات تصحيح متتابعة.
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        for (final e in _problems(tester)) {
          failures.add('${language.name}/${mode.name} frame$i: $e');
        }
      }
      expect(
        // رقم الآية بأرقام لغة الواجهة (مشرقية للعربية).
        find.textContaining(RegExp(r'۝(255|٢٥٥)')),
        findsWidgets,
        reason: '${language.name} وصل لآية الكرسي',
      );
    }
    expect(failures, isEmpty, reason: failures.join('\n'));
  });

  group('هيكل كامل بارتفاع واقعي عند 200%', () {
    for (final (width, height) in <(double, double)>[(280, 640), (320, 740)]) {
      for (final language in _languages) {
        for (final mode in <AppThemeMode>[
          AppThemeMode.dawn,
          AppThemeMode.contrastDark,
        ]) {
          testWidgets(
            'shell ${width.toInt()}x${height.toInt()} ${language.name} '
            '${mode.name}',
            (tester) async {
              addTearDown(tester.view.reset);
              final p = Palette.of(mode);
              await _pumpCombo(
                tester,
                build: (_, _) =>
                    HomeShell(palette: p, mode: mode, onThemeChanged: (_) {}),
                width: width,
                scale: 2,
                language: language,
                mode: mode,
                height: height,
              );
              expect(_problems(tester), isEmpty, reason: 'فتح الهيكل');

              // شريط التنقل نما لحدّه وتسمياته داخل حدوده عموديًا
              // وأفقيًا (لا قصّ صامت عند 200%).
              final bar = tester.getRect(find.byType(NavigationBar));
              expect(bar.height, navigationBarHeightFor(2));
              expect(bar.left, greaterThanOrEqualTo(0));
              expect(bar.right, lessThanOrEqualTo(width));
              final labels = find.descendant(
                of: find.byType(NavigationBar),
                matching: find.byType(Text),
              );
              expect(labels, findsNWidgets(5));
              for (final element in labels.evaluate()) {
                final rect = tester.getRect(find.byWidget(element.widget));
                expect(
                  rect.top,
                  greaterThanOrEqualTo(bar.top - 0.5),
                  reason: 'تسمية تنقل مقصوصة من أعلى: $rect vs $bar',
                );
                expect(
                  rect.bottom,
                  lessThanOrEqualTo(bar.bottom + 0.5),
                  reason: 'تسمية تنقل مقصوصة من أسفل: $rect vs $bar',
                );
                expect(rect.left, greaterThanOrEqualTo(-0.5));
                expect(rect.right, lessThanOrEqualTo(width + 0.5));
              }

              // التنقل عبر التبويبات الخمسة كلها بلا فيض.
              final destinations = find.byType(NavigationDestination);
              expect(destinations, findsNWidgets(5));
              for (var i = 0; i < 5; i++) {
                await tester.tap(destinations.at(i));
                await tester.pump(const Duration(milliseconds: 400));
                await tester.pump(const Duration(milliseconds: 400));
                expect(_problems(tester), isEmpty, reason: 'تبويب $i');
              }

              // درج المجمع: يفتح داخل عرض الشاشة ويُمرَّر لآخره.
              final scaffold = tester.state<ScaffoldState>(
                find.byType(Scaffold).first,
              );
              scaffold.openDrawer();
              await tester.pump(const Duration(milliseconds: 400));
              await tester.pump(const Duration(milliseconds: 400));
              expect(_problems(tester), isEmpty, reason: 'فتح الدرج');
              final drawerRect = tester.getRect(find.byType(Drawer));
              expect(
                drawerRect.left,
                greaterThanOrEqualTo(-0.5),
                reason: 'درج يخرج يسار الشاشة: $drawerRect',
              );
              expect(
                drawerRect.right,
                lessThanOrEqualTo(width + 0.5),
                reason: 'درج يخرج يمين الشاشة: $drawerRect',
              );
              final drawerScroll = find.descendant(
                of: find.byType(Drawer),
                matching: find.byType(Scrollable),
              );
              final position = tester
                  .state<ScrollableState>(drawerScroll.first)
                  .position;
              var steps = 0;
              while (position.pixels < position.maxScrollExtent - 1 &&
                  steps < 160) {
                steps++;
                position.jumpTo(
                  (position.pixels + 600).clamp(0.0, position.maxScrollExtent),
                );
                await tester.pump(const Duration(milliseconds: 40));
                expect(
                  _problems(tester),
                  isEmpty,
                  reason: 'تمرير الدرج خطوة $steps',
                );
              }
              scaffold.closeDrawer();
              await tester.pump(const Duration(milliseconds: 400));
              expect(_problems(tester), isEmpty, reason: 'غلق الدرج');
            },
          );
        }
      }
    }
  });
}
