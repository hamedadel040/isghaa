import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/hifz_today_page.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/wird.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QuranData data;
  late WirdMushafIndex index;
  final day0 = DateTime(2026, 1, 1);
  DateTime day(int n) => day0.add(Duration(days: n));

  setUpAll(() async {
    data = await QuranData.load();
    index = WirdMushafIndex.fromData(data);
  });

  HifzPlan freshPlan({
    HifzSettings? settings,
    Set<AyahPosition> memorized = const {},
  }) => HifzPlan.create(
    index: index,
    settings: settings ?? HifzSettings(amountPerDay: 10),
    startDate: day0,
    memorized: memorized,
  );

  Set<AyahPosition> ayahs(int fromGlobal, int toGlobal) => {
    for (var g = fromGlobal; g <= toGlobal; g++) index.positionAt(g),
  };

  void expectNoOverlapOrDup(HifzDayTasks tasks) {
    final seen = <int>{};
    for (final range in tasks.all) {
      for (var g = range.startGlobal; g <= range.endGlobal; g++) {
        expect(seen.add(g), isTrue, reason: 'آية $g مكررة في مهام اليوم');
      }
    }
  }

  group('توليد مهام اليوم', () {
    test('خطة جديدة: سبق فقط من أول المصحف، بلا سبقي أو منزل', () {
      final tasks = freshPlan().tasksFor(day0);
      expect(tasks.sabaq, isNotNull);
      expect(tasks.sabaq!.start, const AyahPosition(surah: 1, ayah: 1));
      expect(tasks.sabaq!.ayahCount, 10);
      expect(tasks.sabaq!.done, isFalse);
      expect(tasks.sabqi, isEmpty);
      expect(tasks.manzil, isEmpty);
      expectNoOverlapOrDup(tasks);
    });

    test(
      'إنجاز السبق لا يولّد سبقًا ثانيًا في اليوم نفسه، ويدخل السبقي غدًا',
      () {
        var plan = freshPlan().completeSabaq(day0, ReviewOutcome.passed);
        final today = plan.tasksFor(day0);
        expect(today.sabaq!.done, isTrue);
        expect(today.sabaq!.startGlobal, 0);
        expect(plan.memorizedAyahs, 10);

        // محاولة ثانية في اليوم نفسه بلا أثر.
        expect(
          identical(plan.completeSabaq(day0, ReviewOutcome.mastered), plan),
          isTrue,
        );

        final tomorrow = plan.tasksFor(day(1));
        expect(tomorrow.sabaq!.startGlobal, 10);
        expect(tomorrow.sabqi, hasLength(1));
        expect(tomorrow.sabqi.single.startGlobal, 0);
        expect(tomorrow.manzil, isEmpty);
        expectNoOverlapOrDup(tomorrow);
      },
    );

    test('بعد أسبوع: السبقي آخر الدروس والمنزل الأقدم، بلا تكرار', () {
      var plan = freshPlan();
      for (var d = 0; d < 10; d++) {
        plan = plan.completeSabaq(day(d), ReviewOutcome.passed);
      }
      final tasks = plan.tasksFor(day(10));
      expect(tasks.sabaq!.startGlobal, 100);
      // دروس الأيام ٣..٩ (عمر ١..٧) في السبقي.
      expect(tasks.sabqi.map((r) => r.startGlobal), [
        30,
        40,
        50,
        60,
        70,
        80,
        90,
      ]);
      // دروس الأيام ٠..٢ أقدم من السبقي ففي المنزل (حصة أو مستحقة).
      expect(
        tasks.manzil.map((r) => r.startGlobal).toSet(),
        containsAll([0, 10, 20]),
      );
      expectNoOverlapOrDup(tasks);
    });

    test('مقدار بالصفحات: السبق يكمل صفحات كاملة', () {
      var plan = freshPlan(
        settings: HifzSettings(mode: HifzAmountMode.pages, amountPerDay: 1),
      );
      final first = plan.tasksFor(day0).sabaq!;
      expect(first.startPage, 1);
      expect(first.endPage, 1);
      expect(first.end, const AyahPosition(surah: 1, ayah: 7));

      plan = plan.completeSabaq(day0, ReviewOutcome.passed);
      final second = plan.tasksFor(day(1)).sabaq!;
      expect(second.startPage, 2);
      expect(second.endPage, 2);
      expect(second.startGlobal, first.endGlobal + 1);
    });

    test('الحفظ من الناس رجوعًا', () {
      var plan = freshPlan(
        settings: HifzSettings(
          amountPerDay: 5,
          start: const AyahPosition(surah: 114, ayah: 6),
          direction: HifzDirection.backward,
        ),
      );
      final first = plan.tasksFor(day0).sabaq!;
      expect(first.end, const AyahPosition(surah: 114, ayah: 6));
      expect(first.start, const AyahPosition(surah: 114, ayah: 2));

      plan = plan.completeSabaq(day0, ReviewOutcome.passed);
      final second = plan.tasksFor(day(1)).sabaq!;
      expect(second.endGlobal, first.startGlobal - 1);
      expect(second.ayahCount, 5);
    });

    test('السبق يملأ الفجوات ولا يتجاوز محفوظًا', () {
      // محفوظ: ٠..١٩ و٣٠..٣٩، والفجوة ٢٠..٢٩.
      final plan = freshPlan(memorized: {...ayahs(0, 19), ...ayahs(30, 39)});
      expect(plan.memorizedAyahs, 30);
      final sabaq = plan.tasksFor(day0).sabaq!;
      expect(sabaq.startGlobal, 20);
      expect(sabaq.endGlobal, 29);

      // فجوة أصغر من المقدار: لا يتجاوز المحفوظ بعدها.
      final smallGap = freshPlan(
        memorized: {...ayahs(0, 19), ...ayahs(25, 39)},
      );
      final capped = smallGap.tasksFor(day0).sabaq!;
      expect(capped.startGlobal, 20);
      expect(capped.endGlobal, 24);
    });

    test('المحفوظ السابق يدخل المنزل مباشرة لا السبقي', () {
      final plan = freshPlan(memorized: ayahs(0, 69));
      final tasks = plan.tasksFor(day0);
      expect(tasks.sabqi, isEmpty);
      expect(tasks.manzil, isNotEmpty);
      expect(tasks.sabaq!.startGlobal, 70);
      expectNoOverlapOrDup(tasks);
    });
  });

  group('المنزل الدوري', () {
    test('دورة كاملة تغطي القديم كله بلا تكرار أو فجوات', () {
      // ٧٠٠ آية محفوظة = ٧٠ نطاقًا قديمًا، دورة ٧ أيام.
      var plan = freshPlan(memorized: ayahs(0, 699));
      final seen = <int>{};
      for (var d = 0; d < 7; d++) {
        final manzil = plan.tasksFor(day(d)).manzil;
        expect(manzil, isNotEmpty, reason: 'منزل اليوم $d فارغ');
        for (final range in manzil) {
          expect(
            seen.add(range.startGlobal),
            isTrue,
            reason: 'نطاق ${range.startGlobal} تكرر في الدورة',
          );
          // التقييم الناجح يدفع الاستحقاق فلا يعود كمستحق متأخر.
          plan = plan.gradeChunk(
            range.startGlobal,
            ReviewOutcome.passed,
            day(d),
          );
        }
      }
      expect(seen, hasLength(70));
      expect(seen, {for (var i = 0; i < 70; i++) i * 10});
    });

    test('المستحق المتأخر يُضاف بسقف يومي والباقي ينتظر دوره', () {
      var plan = freshPlan(memorized: ayahs(0, 699));
      // بلا أي تقييم لأسبوعين: كل النطاقات السبعون فات استحقاقها،
      // لكن منزل اليوم لا يتحول جدارًا: حصة الدورة (١٠) + إضافي
      // مسقوف بقدرها (١٠) بالأولوية، و٥٠ تنتظر دورها ولا تسقط.
      final tasks = plan.tasksFor(day(14));
      expect(tasks.manzil, hasLength(20));
      expect(tasks.manzil.where((r) => r.overdue), hasLength(10));
      expect(tasks.deferredOverdueCount, 50);
      expectNoOverlapOrDup(tasks);
      // تقييم المعروض اليوم يُظهر الدفعة التالية غدًا، فالتراكم
      // يُصفّى تدريجيًا ولا يختفي شيء.
      for (final range in tasks.manzil) {
        plan = plan.gradeChunk(
          range.startGlobal,
          ReviewOutcome.passed,
          day(14),
        );
      }
      final tomorrow = plan.tasksFor(day(15));
      expect(tomorrow.manzil.where((r) => r.overdue), isNotEmpty);
      expect(tomorrow.deferredOverdueCount, lessThan(50));
    });

    test('تقييم الإضافي اليوم لا يعيد ملء سقفه بمؤجل آخر', () {
      var plan = freshPlan(memorized: ayahs(0, 699));
      final tasks = plan.tasksFor(day(14));
      final extras = tasks.manzil.where((r) => r.overdue).toList();
      expect(extras, hasLength(10));
      for (final range in extras) {
        plan = plan.gradeChunk(
          range.startGlobal,
          ReviewOutcome.passed,
          day(14),
        );
      }
      // اليوم نفسه: الإضافي المقيّم ظاهر منجزًا، ولا مؤجل جديد
      // حلّ محله، والمؤجل الباقي كما هو ينتظر غدًا.
      final sameDay = plan.tasksFor(day(14));
      final sameExtras = sameDay.manzil.where((r) => r.overdue).toList();
      expect(sameExtras, hasLength(10));
      expect(sameExtras.every((r) => r.done), isTrue);
      expect(
        sameExtras.map((r) => r.startGlobal).toSet(),
        extras.map((r) => r.startGlobal).toSet(),
      );
      expect(sameDay.deferredOverdueCount, 50);
      expect(sameDay.doneCount, 10);
      expectNoOverlapOrDup(sameDay);
      // وغدًا تظهر الدفعة التالية كالمعتاد.
      final tomorrow = plan.tasksFor(day(15));
      expect(tomorrow.manzil.where((r) => r.overdue && !r.done), isNotEmpty);
    });
  });

  group('المراجعة المتباعدة', () {
    test('الفاصل مثبّت على الفجوة الفعلية: مراجعة يومية لا تنفخه', () {
      var plan = freshPlan().completeSabaq(day0, ReviewOutcome.passed);
      int interval() => plan.chunks.single.intervalDays;
      expect(interval(), 1);

      // نجاح بعد فجوة يوم: فاصل ٣ (١ × ٢٫٥ مقربًا)، ومراجعات
      // سبقي يومية تالية لا تنفخه فوق ما أثبتته فجوة اليوم.
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day(1));
      expect(interval(), 3);
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day(2));
      expect(interval(), 3);
      plan = plan.gradeChunk(0, ReviewOutcome.mastered, day(3));
      expect(interval(), 3);
      // إتقان مبكر يرفع السهولة ببطء فقط.
      expect(plan.chunks.single.easeFactor, closeTo(2.55, 1e-9));
      expect(plan.chunks.single.dueOn, DateTime.utc(2026, 1, 7));

      plan = plan.gradeChunk(0, ReviewOutcome.struggled, day(4));
      expect(interval(), 1);
      expect(plan.chunks.single.lapses, 1);
      expect(plan.chunks.single.easeFactor, lessThan(2.55));
    });

    test('نجاح في موعد الاستحقاق يطيل الفاصل من المعلن', () {
      var plan = freshPlan().completeSabaq(day0, ReviewOutcome.passed);
      int interval() => plan.chunks.single.intervalDays;
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day(1));
      expect(interval(), 3);
      // مراجعة عند الاستحقاق (فجوة ٣): ٣ × ٢٫٥ = ٨.
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day(4));
      expect(interval(), 8);
      // فجوة أسبوع منزل بعدها: الأساس min(٨, ٧) فيستقر قرب ١٨.
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day(11));
      expect(interval(), 18);
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day(18));
      expect(interval(), 18);
    });

    test('تعثر بعد فاصل طويل يعيد لمراجعة قريبة بسقف أسبوع', () {
      var plan = freshPlan(memorized: ayahs(0, 9));
      // نجاحات متباعدة ترفع الفاصل، ثم تعثر: لا يبقى الاستحقاق
      // بعيدًا (كان تنصيف ١٨٠ يتركه ٩٠ يومًا).
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day(0));
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day(30));
      expect(plan.chunks.single.intervalDays, greaterThan(30));
      plan = plan.gradeChunk(0, ReviewOutcome.struggled, day(90));
      expect(plan.chunks.single.intervalDays, lessThanOrEqualTo(7));
      expect(
        plan.chunks.single.dueOn,
        DateTime.utc(
          2026,
          4,
          1,
        ).add(Duration(days: plan.chunks.single.intervalDays)),
      );
    });

    test('التقييم الثاني في اليوم نفسه بلا أثر', () {
      var plan = freshPlan().completeSabaq(day0, ReviewOutcome.passed);
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day(1));
      final again = plan.gradeChunk(0, ReviewOutcome.mastered, day(1));
      expect(identical(again, plan), isTrue);
      expect(plan.tasksFor(day(1)).sabqi.single.done, isTrue);
    });

    test('تقييم في يوم راحة أو قبل يوم الحفظ بلا أثر', () {
      var plan = freshPlan().completeSabaq(day0, ReviewOutcome.passed);
      // قبل يوم حفظ النطاق: لا حدث ولا تكييف مختلق.
      expect(
        identical(plan.gradeChunk(0, ReviewOutcome.struggled, day(-1)), plan),
        isTrue,
      );
      plan = plan.withRestDay(day(1), rest: true);
      final graded = plan.gradeChunk(0, ReviewOutcome.struggled, day(1));
      expect(identical(graded, plan), isTrue);
      expect(graded.events, hasLength(1));
      expect(graded.chunks.single.lapses, 0);
      // إلغاء الراحة يعيد التقييم كما كان.
      final resumed = plan
          .withRestDay(day(1), rest: false)
          .gradeChunk(0, ReviewOutcome.struggled, day(1));
      expect(resumed.chunks.single.lapses, 1);
    });

    test('نجاح نطاق محفوظ سابق للخطة لا يقصّر فاصله', () {
      var plan = freshPlan(memorized: ayahs(0, 9));
      expect(plan.chunks.single.intervalDays, 7);
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day0);
      expect(plan.chunks.single.intervalDays, greaterThan(7));
    });

    test('تعثر السبق نفسه يُسجَّل ويقصر السهولة', () {
      final plan = freshPlan().completeSabaq(day0, ReviewOutcome.struggled);
      expect(plan.chunks.single.lapses, 1);
      expect(plan.chunks.single.intervalDays, 1);
      expect(plan.chunks.single.easeFactor, lessThan(2.5));
    });
  });

  group('المزامنة والحفظ', () {
    test('ضمّ المحفوظ مرتين لا يكرر، والمواضع غير الصحيحة تُتجاهل', () {
      var plan = freshPlan();
      plan = plan.absorbMemorized({
        ...ayahs(0, 29),
        const AyahPosition(surah: 2, ayah: 999),
        // آية صفر/سالبة وسورة مستحيلة: كانت تبني نطاقًا قبل
        // المصحف ترفضه القراءة لاحقًا، أو ترمي بدل التجاهل.
        const AyahPosition(surah: 1, ayah: 0),
        const AyahPosition(surah: 1, ayah: -3),
        const AyahPosition(surah: 999, ayah: 1),
        const AyahPosition(surah: 0, ayah: 1),
      }, on: day0);
      expect(plan.memorizedAyahs, 30);
      expect(HifzPlan.decode(index, plan.encode()), isNotNull);
      final again = plan.absorbMemorized(ayahs(0, 29), on: day(1));
      expect(identical(again, plan), isTrue);
      expect(plan.tasksFor(day0).sabaq!.startGlobal, 30);
    });

    test('حفظ JSON واستعادته يحفظان الحالة والمهام', () {
      var plan = freshPlan(memorized: ayahs(0, 99));
      plan = plan.completeSabaq(day0, ReviewOutcome.mastered);
      plan = plan.gradeChunk(0, ReviewOutcome.struggled, day0);

      final restored = HifzPlan.decode(index, plan.encode());
      expect(restored, isNotNull);
      expect(restored!.settings, plan.settings);
      expect(restored.startDate, plan.startDate);
      expect(restored.chunks, plan.chunks);
      expect(restored.events, plan.events);
      expect(
        restored.tasksFor(day(1)).sabaq!.startGlobal,
        plan.tasksFor(day(1)).sabaq!.startGlobal,
      );
    });

    test('بيانات تالفة ترجع null ولا تنهار', () {
      expect(HifzPlan.decode(index, null), isNull);
      expect(HifzPlan.decode(index, ''), isNull);
      expect(HifzPlan.decode(index, 'not json'), isNull);
      expect(HifzPlan.decode(index, '{"v":1}'), isNull);
      // نطاقات متداخلة.
      final plan = freshPlan(memorized: ayahs(0, 19));
      final json = plan.toJson();
      (json['chunks'] as List).add((json['chunks'] as List).first);
      expect(HifzPlan.fromJson(index, json), isNull);
      // إصدار مستقبلي حاضر لا يُفسَّر بتخمين، وغيابه (قديم) يُقبل.
      final future = freshPlan().toJson()..['v'] = 2;
      expect(HifzPlan.fromJson(index, future), isNull);
      expect(HifzPlan.isValidJson(future), isFalse);
      final noVersion = freshPlan().toJson()..remove('v');
      expect(HifzPlan.fromJson(index, noVersion), isNotNull);
      // reviewed حاضر تالف لا يُبتلع كأنه «لا مراجعة فعلية».
      final badReviewed = freshPlan(memorized: ayahs(0, 9)).toJson();
      ((badReviewed['chunks'] as List).first
              as Map<String, dynamic>)['reviewed'] =
          '2026-02-31';
      expect(HifzPlan.fromJson(index, badReviewed), isNull);
      expect(HifzPlan.isValidJson(badReviewed), isFalse);
    });

    test('سنة تاريخ شاذة تُرفض، وقبل ١٠٠٠ تُكتب محشوة قابلة للمزامنة', () {
      final plan = freshPlan();
      final absurd = plan.toJson()..['startDate'] = '10000-01-01';
      expect(HifzPlan.fromJson(index, absurd), isNull);
      expect(HifzPlan.isValidJson(absurd), isFalse);
      final old = plan.toJson()..['startDate'] = '0999-01-01';
      final restored = HifzPlan.fromJson(index, old);
      expect(restored, isNotNull);
      expect(restored!.encode(), contains('"startDate":"0999-01-01"'));
    });

    test('استعادة بأحداث وإشارات AI مكررة لا تضاعف الصوت ولا تفقد الخطة', () {
      var plan = freshPlan().completeSabaq(day0, ReviewOutcome.passed);
      plan = plan.recordAiSignal(
        HifzAiSignal(date: day0, outcome: ReviewOutcome.passed, jobId: 'job-a'),
      );
      final json = plan.toJson();
      // حدث مكرر بنتيجة أشد، وإشارة بنفس المهمة، وأخرى بنفس اليوم.
      (json['events'] as List).add({
        'date': '2026-01-01',
        'chunk': 0,
        'kind': 'sabaq',
        'outcome': 'struggled',
      });
      (json['aiSignals'] as List).addAll(<Map<String, dynamic>>[
        {'date': '2026-01-02', 'outcome': 'struggled', 'job': 'job-a'},
        {'date': '2026-01-01', 'outcome': 'struggled', 'job': 'job-b'},
      ]);
      final restored = HifzPlan.fromJson(index, json);
      expect(restored, isNotNull);
      expect(restored!.events, hasLength(1));
      expect(restored.events.single.outcome, ReviewOutcome.struggled);
      expect(restored.aiSignals, hasLength(1));
      expect(restored.memorizedAyahs, plan.memorizedAyahs);
    });

    test('إعدادات غير صحيحة تُرفض', () {
      expect(() => HifzSettings(amountPerDay: 0), throwsArgumentError);
      expect(() => HifzSettings(sabqiDays: 31), throwsArgumentError);
      expect(() => HifzSettings(manzilCycleDays: 0), throwsArgumentError);
      // نقطة بداية تتجاوز طول السورة تُرفض عند الإنشاء.
      expect(
        () => freshPlan(
          settings: HifzSettings(
            start: const AyahPosition(surah: 2, ayah: 999),
          ),
        ),
        throwsArgumentError,
      );
      // آية صفر كانت تمر (فحص حد أعلى فقط) فيبدأ السبق قبل المصحف.
      expect(
        () => freshPlan(
          settings: HifzSettings(start: const AyahPosition(surah: 1, ayah: 0)),
        ),
        throwsArgumentError,
      );
      // وتغيير الإعدادات يرفضها كالإنشاء، لا يبني سبقًا خارج المصحف.
      expect(
        () => freshPlan().withSettings(
          HifzSettings(start: const AyahPosition(surah: 1, ayah: 0)),
        ),
        throwsArgumentError,
      );
    });

    test('سلسلة الأيام المتتالية', () {
      var plan = freshPlan();
      for (var d = 0; d < 3; d++) {
        plan = plan.completeSabaq(day(d), ReviewOutcome.passed);
      }
      expect(plan.streakDays(day(2)), 3);
      expect(plan.streakDays(day(3)), 3); // لم ينجز اليوم بعد
      expect(plan.streakDays(day(5)), 0);
    });

    test('بلوغ سقوف القراءة لا يجعل الخطة غير قابلة للقراءة', () {
      String fmt(DateTime d) =>
          '${d.year}-${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')}';
      Map<String, dynamic> saturatedJson() {
        final json = freshPlan(memorized: ayahs(0, 9)).toJson();
        final chunk = (json['chunks'] as List).single as Map<String, dynamic>;
        chunk['reps'] = 100000;
        chunk['lapses'] = 100000;
        json['events'] = [
          for (var i = 0; i < 50000; i++)
            {
              'date': fmt(day(i)),
              'chunk': 0,
              'kind': 'manzil',
              'outcome': 'passed',
            },
        ];
        (json['adaptive'] as Map<String, dynamic>)['restDays'] = [
          for (var i = 0; i < 3660; i++) fmt(day(i)),
        ];
        return json;
      }

      // تقييم فوق السقوف: العدّادات تتشبع والأحداث تبقى ٥٠٠٠٠
      // بالأحدث، فتبقى الخطة المحفوظة قابلة للقراءة بدل ضياعها.
      var plan = HifzPlan.fromJson(index, saturatedJson())!;
      plan = plan.gradeChunk(0, ReviewOutcome.passed, day(50000));
      expect(plan.chunks.single.repetitions, 100000);
      plan = plan.gradeChunk(0, ReviewOutcome.struggled, day(50001));
      expect(plan.chunks.single.lapses, 100000);
      expect(plan.events, hasLength(50000));
      expect(plan.events.first.date, DateTime.utc(2026, 1, 3));
      expect(HifzPlan.decode(index, plan.encode()), isNotNull);

      // يوم راحة فوق السقف يسقط الأقدم وحده وتبقى قابلة للقراءة.
      final rested = HifzPlan.fromJson(
        index,
        saturatedJson(),
      )!.withRestDay(day(3660), rest: true);
      expect(rested.adaptive.restDays, hasLength(3660));
      expect(rested.adaptive.restDays.first, DateTime.utc(2026, 1, 2));
      expect(
        rested.adaptive.restDays.last,
        DateTime.utc(2026, 1, 1).add(const Duration(days: 3660)),
      );
      expect(HifzPlan.decode(index, rested.encode()), isNotNull);
    });
  });

  group('واجهة اليوم', () {
    testWidgets('إنشاء خطة من الشاشة ثم إنجاز السبق', (tester) async {
      // بطاقة التكييف الرحيم أطالت الشاشة؛ viewport أطول لعرض الأقسام.
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      HifzPlan? changed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HifzTodayPage(
              data: data,
              today: day0,
              onPlanChanged: (p) => changed = p,
            ),
          ),
        ),
      );
      expect(find.text('خطة حفظ جديدة'), findsOneWidget);
      await tester.tap(find.text('ابدأ الخطة'));
      await tester.pump();

      expect(changed, isNotNull);
      expect(find.text('السبق'), findsOneWidget);
      expect(find.text('السبقي'), findsOneWidget);
      expect(find.text('المنزل'), findsOneWidget);

      await tester.tap(find.text('أنجزت السبق: ناجح'));
      await tester.pump();
      expect(changed!.memorizedAyahs, 10);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
    });

    testWidgets('خطة بمحفوظ سابق تعرض منزلًا قابلًا للتقييم', (tester) async {
      // بطاقة التكييف الرحيم أطالت الشاشة؛ viewport أطول لعرض الأقسام.
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final plan = freshPlan(memorized: ayahs(0, 699));
      HifzPlan? changed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HifzTodayPage(
              data: data,
              plan: plan,
              today: day0,
              onPlanChanged: (p) => changed = p,
            ),
          ),
        ),
      );
      expect(find.text('المنزل'), findsOneWidget);
      // أزرار تقييم المنزل ظاهرة (قد تحتاج تمريرًا في القائمة).
      await tester.scrollUntilVisible(find.text('متقن').first, 200);
      await tester.ensureVisible(find.text('متقن').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('متقن').first);
      await tester.pump();
      expect(changed, isNotNull);
      expect(changed!.events, hasLength(1));
      expect(changed!.events.single.outcome, ReviewOutcome.mastered);
    });

    testWidgets('تراكم مؤجل يظهر شرحًا رحيمًا لا جدار مهام', (tester) async {
      tester.view.physicalSize = const Size(800, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final plan = freshPlan(memorized: ayahs(0, 699));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HifzTodayPage(data: data, plan: plan, today: day(30)),
          ),
        ),
      );
      // منزل مسقوف (حصة + إضافي) وملحوظة أن الباقي ينتظر دوره.
      expect(find.textContaining('مستني دوره'), findsOneWidget);
      expect(find.textContaining('مفيش حاجة ضاعت'), findsOneWidget);
    });
  });
}
