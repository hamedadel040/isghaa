// مراجعة طبقة العبادة/المعرفة/المجمع (حزمة af): عيوب قابلة
// للإثبات في كاش التفسير، بحث بلا كلمات، فواصل مبلغ الزكاة،
// فيض محاولات التجويد، سباق تصحيح الهجري، NaN خط التركيز،
// خطأ حساس القبلة، إزاحات منطقة مستحيلة، وتحديث بيانات الأذكار.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show CachingAssetBundle, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/focus_mode.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/hijri_page.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/qibla.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/tafsir.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/zakat.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CountingFileBundle extends CachingAssetBundle {
  final Map<String, int> reads = {};

  @override
  Future<ByteData> load(String key) async {
    reads[key] = (reads[key] ?? 0) + 1;
    final bytes = await File(key).readAsBytes();
    return ByteData.view(Uint8List.fromList(bytes).buffer);
  }
}

class _StreamCompass implements CompassPort {
  _StreamCompass(this.stream);
  final Stream<double?> stream;
  @override
  Stream<double?> get headingStream => stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('كاش التفسير بمصدره', () {
    setUp(TafsirData.clearCacheForTesting);
    tearDown(TafsirData.clearCacheForTesting);

    test('حزمة محقونة لا تلوث الافتراضي ولا يخفيها', () async {
      final bundle = _CountingFileBundle();
      final injected = await TafsirData.load(bundle: bundle);
      // نفس الحزمة: الكاش يعمل كما كان.
      expect(
        identical(await TafsirData.load(bundle: bundle), injected),
        isTrue,
      );
      expect(bundle.reads[tafsirAssetPath], 1);
      // الافتراضي يقرأ asset التطبيق لا نسخة الحزمة المحقونة.
      final production = await TafsirData.load();
      expect(identical(production, injected), isFalse);
      expect(production.surahCount, 114);
      // وبعدها الحزمة المحقونة تُقرأ من جديد لا تأخذ كاش الافتراضي.
      final reinjected = await TafsirData.load(bundle: bundle);
      expect(identical(reinjected, production), isFalse);
      expect(bundle.reads[tafsirAssetPath], 2);
    });
  });

  group('بحث بلا كلمة فعلية', () {
    test('تشكيل/تطويل وحده لا يجعل كل المعرفة نتائج', () {
      final data = KnowledgeData(
        sections: [
          KnowledgeSection(
            id: 's',
            title: 'قسم',
            status: KnowledgeSectionStatus.available,
            attribution: 'مصدر',
            items: [
              KnowledgeItem(
                id: 'i1',
                title: 'مدخل',
                text: 'نص المدخل',
                sectionId: 's',
                sectionTitle: 'قسم',
              ),
            ],
          ),
        ],
      );
      expect(data.search(''), hasLength(1));
      expect(data.search('ًٌـ'), isEmpty);
      expect(data.search('مدخل'), hasLength(1));
    });

    test('تشكيل/تطويل وحده لا يجعل كل الأحاديث نتائج', () {
      final data = HadithData(
        attribution: 'مصدر https://example.com',
        sourceName: 'مصدر',
        sourceUrl: 'https://example.com',
        sourceLicense: 'ترخيص',
        categories: [
          HadithCategory(
            id: 'c',
            title: 'مجموعة',
            items: [
              Hadith(
                id: 'c-1',
                number: 1,
                text: 'نص الحديث',
                categoryId: 'c',
                categoryTitle: 'مجموعة',
              ),
            ],
          ),
        ],
      );
      expect(data.search(''), hasLength(1));
      expect(data.search('ًٌـ'), isEmpty);
      expect(data.search('الحديث'), hasLength(1));
    });
  });

  group('فواصل مبلغ الزكاة عند اللصق', () {
    test('مسافات غير قابلة للكسر/ضيقة فواصل آلاف منتظمة فقط', () {
      expect(parseAmount('100\u00A0000'), 100000);
      expect(parseAmount('100\u202F000'), 100000);
      expect(parseAmount('100\u2009000'), 100000);
      expect(parseAmount('12\u00A034'), isNull);
      expect(parseAmount('1\u202F0'), isNull);
    });
  });

  group('تقدم التجويد عند سقف المحاولات', () {
    test('محاولة بعد 100000 لا تضيع الإتمام عند إعادة التحميل', () {
      final progress = TajweedProgress({
        'lesson': const TajweedLessonProgress(
          completed: true,
          bestCorrect: 1,
          bestTotal: 1,
          attempts: 100000,
        ),
      });
      progress.recordAttempt('lesson', 1, 1);
      final restored = TajweedProgress.decode(progress.encode());
      expect(restored.isCompleted('lesson'), isTrue);
      expect(restored.of('lesson').attempts, 100000);
      expect(restored.of('lesson').bestCorrect, 1);
    });
  });

  group('خط وضع التركيز', () {
    test('NaN يُرفض في المنشئ ولا يقفز بالخط في copyWith', () {
      expect(
        () => FocusReadingSettings(fontSize: double.nan),
        throwsArgumentError,
      );
      expect(
        () => FocusReadingSettings(lineHeight: double.nan),
        throwsArgumentError,
      );
      final settings = FocusReadingSettings();
      expect(
        settings.copyWith(fontSize: double.nan).fontSize,
        FocusReadingSettings.defaultFontSize,
      );
      expect(
        settings.copyWith(lineHeight: double.nan).lineHeight,
        FocusReadingSettings.defaultLineHeight,
      );
    });
  });

  group('إزاحة منطقة زمنية مستحيلة في الطوابع المحفوظة', () {
    test('سجل التذكيرات الذكية يسقط +99:99 ويبقي الواقعي', () {
      final ledger = SmartReminderLedger.decode(
        jsonEncode({
          'v': 1,
          'entries': {
            'review:2026-12-19': '2026-12-19T10:00:00+99:99',
            'wirdBehind:2026-12-19': '2026-12-19T10:00:00+14:00',
            'review:2026-12-20': '2026-12-20T10:00:00+14:01',
            'wirdBehind:2026-12-20': '2026-12-20T10:00:00-12:00',
          },
        }),
      );
      expect(
        ledger.entries.keys,
        containsAll(['wirdBehind:2026-12-19', 'wirdBehind:2026-12-20']),
      );
      expect(ledger.entries, hasLength(2));
    });

    test('سجل جلسة الاختبار يرفض +99:99 ويقبل +03:00', () {
      Map<String, dynamic> record(String at) => {
        'finishedAt': at,
        'difficulty': 'easy',
        'questionCount': 1,
        'correctCount': 1,
        'score': 10,
        'maxScore': 10,
      };
      expect(
        QuizResultRecord.fromJson(record('2026-12-19T10:00:00+99:99')),
        isNull,
      );
      expect(
        QuizResultRecord.fromJson(record('2026-12-19T10:00:00+03:00')),
        isNotNull,
      );
    });
  });

  test('حمولة إشعار صلاة بلا صلاة لا تنهار ولا تنقّل', () {
    final notification = ScheduledNotification(
      id: 1,
      kind: NotificationKind.prayer,
      scheduledAt: DateTime(2026, 12, 20, 5),
      title: 't',
      body: 'b',
    );
    expect(notification.payload, 'prayer');
    expect(notificationDestinationForPayload(notification.payload), isNull);
    final withPrayer = ScheduledNotification(
      id: 2,
      kind: NotificationKind.prayer,
      prayer: Prayer.fajr,
      scheduledAt: DateTime(2026, 12, 20, 5),
      title: 't',
      body: 'b',
    );
    expect(withPrayer.payload, 'prayer:fajr');
  });

  testWidgets('خطأ تيار البوصلة بعد قراءة لا يجمّد اتجاهًا قديمًا', (
    tester,
  ) async {
    final controller = StreamController<double?>();
    addTearDown(controller.close);
    await tester.pumpWidget(
      MaterialApp(
        home: QiblaPage(compassPort: _StreamCompass(controller.stream)),
      ),
    );
    controller.add(136);
    await tester.pump();
    expect(find.byType(Slider), findsNothing);
    controller.addError(StateError('sensor died'));
    await tester.pump();
    // عودة لوضع «لا حساس»: منزلق يدوي وتنبيه، لا اتجاه مجمّد.
    expect(find.byType(Slider), findsOneWidget);
    expect(find.textContaining('لا يتوفر حساس بوصلة'), findsOneWidget);
  });

  testWidgets('تغيير بيانات الأذكار من الوالد يعيد عرضها', (tester) async {
    AdhkarData dataWith(String text) => AdhkarData(
      categories: [
        AdhkarCategory(
          id: 'morning',
          title: 'الصباح',
          items: [Dhikr(id: 'd1', text: text, repeat: 1)],
        ),
      ],
    );
    final store = MemoryAdhkarProgressStore();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdhkarView(data: dataWith('ذكر أول'), store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('ذكر أول'), findsWidgets);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdhkarView(data: dataWith('ذكر ثانٍ'), store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('ذكر ثانٍ'), findsWidgets);
    expect(find.text('ذكر أول'), findsNothing);
  });

  testWidgets('قراءة تصحيح الهجري المتأخرة لا تدهس اختيار المستخدم', (
    tester,
  ) async {
    const channel = MethodChannel('plugins.flutter.io/shared_preferences');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final gate = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getAll' => await gate.future.then(
          (_) => <String, Object>{'flutter.$kHijriOffsetPrefsKey': -1},
        ),
        'setInt' => true,
        _ => null,
      };
    });
    SharedPreferences.resetStatic();
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      SharedPreferences.setMockInitialValues({});
    });
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: HijriPage(today: DateTime(2026, 12, 20))),
    );
    await tester.pump();
    // المستخدم يختار +1 قبل اكتمال قراءة المحفوظ (-1).
    await tester.tap(find.text('+١'));
    await tester.pump();
    gate.complete();
    await tester.pump();
    await tester.pump();
    // شرائح أخرى في الصفحة (أيام الشهر/الختمات) مختارة أيضًا؛
    // الفحص لشرائح التصحيح وحدها بعناوينها.
    final selected = tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .where(
          (chip) =>
              chip.selected &&
              {'-١', 'بلا تصحيح', '+١'}.contains((chip.label as Text).data),
        )
        .toList();
    expect(selected, hasLength(1));
    expect((selected.single.label as Text).data, '+١');
  });
}
