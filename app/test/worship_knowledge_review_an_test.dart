// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة طبقة العبادة/المعرفة/المجمع (an):
/// - نصوص أحاديث المصدر تحمل وسم `<br>` حرفيًا (٤٢ موضعًا في
///   البيانات المدمجة) فكانت تظهر للمستخدم داخل النص، وتدخل
///   البحث ككلمة «br» وهمية.
/// - استبدال مخزن الأذكار من الوالد أثناء قراءة بطيئة: ضغطة
///   أثناء إعادة التحميل كانت تحفظ حالة المخزن القديم فوق
///   المخزن الجديد قبل وصول محفوظه، ثم يدهس المحفوظُ الضغطة.
/// - اكتمال تشغيل ملف محلي أثناء انتظار pause/seek كان يُدهس
///   بحالة «متوقف مؤقتًا» بعدها، وسرعة NaN كانت تقفز للحد الأقصى.
/// - تنسيق أحجام الصوت عند حد الوحدة كان يعرض «1024 KB»،
///   وتقدير حجم أقل من ثانية كان صفرًا.
/// - حجز متطوعين يفشل تحقق اسمه كان يستهلك رقم تسلسل الانتظار.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/audio_library.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/hadith_page.dart';
import 'package:muaalem_app/local_player.dart';
import 'package:muaalem_app/volunteers.dart';

void main() {
  group('hadith: source <br> markup is not shown as text', () {
    HadithData data() => HadithData(
      categories: [
        HadithCategory(
          id: 'a',
          title: 'مجموعة',
          items: [
            Hadith(
              id: 'a-1',
              number: 1,
              text: 'نص أول<br>نص ثانٍ<br/>[رواه مثال]',
              categoryId: 'a',
              categoryTitle: 'مجموعة',
            ),
          ],
        ),
      ],
      attribution: 'source https://example.invalid',
      sourceName: 'source',
      sourceUrl: 'https://example.invalid',
      sourceLicense: 'Unlicense',
    );

    test('display text turns <br> into line breaks, source untouched', () {
      final hadith = data().byId('a-1')!;
      expect(hadith.displayText, 'نص أول\nنص ثانٍ\n[رواه مثال]');
      expect(hadith.text, contains('<br>'));
      expect(hadith.preview, isNot(contains('<br')));
    });

    test('search does not match the markup as a word', () {
      expect(data().search('br'), isEmpty);
      expect(data().search('ثانٍ رواه'), hasLength(1));
    });

    testWidgets('detail page shows no literal <br>', (tester) async {
      final hadith = data().byId('a-1')!;
      await tester.pumpWidget(
        MaterialApp(
          home: HadithDetailPage(hadith: hadith, attribution: 'إسناد'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('<br'), findsNothing);
      expect(find.textContaining('نص أول'), findsOneWidget);
    });
  });

  group('adhkar: store swap while its load is pending', () {
    testWidgets('tap during reload merges instead of overwriting', (
      tester,
    ) async {
      const data = AdhkarData(
        categories: [
          AdhkarCategory(
            id: 'morning',
            title: 'أذكار الصباح',
            items: [Dhikr(id: 'm1', text: 'ذكر صباح', repeat: 3)],
          ),
          AdhkarCategory(
            id: 'evening',
            title: 'أذكار المساء',
            items: [Dhikr(id: 'e1', text: 'ذكر مساء', repeat: 2)],
          ),
        ],
      );
      DateTime clock() => DateTime(2026, 12, 21, 9);
      final storeA = MemoryAdhkarProgressStore();
      Widget app(AdhkarProgressStore store) => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AdhkarView(data: data, store: store, clock: clock),
          ),
        ),
      );
      await tester.pumpWidget(app(storeA));
      await tester.pumpAndSettle();

      // مخزن جديد قراءته معلّقة، وفيه تقدم مساء مكتمل محفوظ اليوم.
      final storeB = _DelayedStore(
        const AdhkarProgress(
          dateKey: '2026-12-21',
          selectedCategoryId: 'evening',
          categories: {
            'evening': AdhkarCategoryProgress(
              index: 0,
              dhikrId: 'e1',
              remaining: 0,
              finished: true,
            ),
          },
        ),
      );
      await tester.pumpWidget(app(storeB));
      await tester.pump();

      // ضغطة تسبيح أثناء قراءة المخزن الجديد (الشاشة القديمة ظاهرة).
      await tester.ensureVisible(find.textContaining('اضغط للتسبيح'));
      await tester.pump();
      await tester.tap(find.textContaining('اضغط للتسبيح'));
      await tester.pump();

      // لا حفظ فوق المخزن الجديد قبل وصول محفوظه.
      expect(storeB.saves, isEmpty);

      storeB.completeLoad();
      await tester.pumpAndSettle();

      // الضغطة بقيت (المتبقي ٢ من ٣) وتقدم المساء المحفوظ لم يُمحَ.
      expect(find.text('٢'), findsOneWidget);
      expect(storeB.saves, isNotEmpty);
      final saved = storeB.saves.last;
      expect(saved.selectedCategoryId, 'morning');
      expect(saved.categories['morning']!.remaining, 2);
      expect(saved.categories['evening']!.finished, isTrue);
    });
  });

  group('local player: completion during pending operations', () {
    test(
      'pause finishing after completion does not resurrect paused',
      () async {
        final player = _DelayedPausePlayer();
        final controller = LocalPlayerController(player: player);
        addTearDown(controller.dispose);
        const item = LocalAudioItem(
          path: '/tmp/a.mp3',
          name: 'a.mp3',
          source: LocalAudioSource.picked,
        );
        await controller.playItem(item);
        expect(controller.phase, LocalPlayerPhase.playing);

        final pausing = controller.pause();
        player.complete();
        await Future<void>.delayed(Duration.zero);
        expect(controller.phase, LocalPlayerPhase.completed);
        player.releasePause();
        await pausing;
        expect(controller.phase, LocalPlayerPhase.completed);
      },
    );

    test('NaN rate keeps current rate instead of jumping to max', () async {
      final player = FakeLocalPlayer();
      final controller = LocalPlayerController(player: player);
      addTearDown(controller.dispose);
      await controller.setRate(double.nan);
      expect(controller.rate, 1.0);
      expect(player.ratesSet, isEmpty);
    });
  });

  group('audio library sizes', () {
    test('formatBytes promotes at the unit boundary', () {
      expect(formatBytes(1023), '1023 B');
      expect(formatBytes(1024), '1 KB');
      expect(formatBytes(1024 * 1024 - 1), '1.0 MB');
      expect(formatBytes(1024 * 1024 * 1024 - 1), '1.00 GB');
    });

    test('estimateBytes counts sub-second audio', () {
      expect(
        estimateBytes(const Duration(milliseconds: 500), AudioTier.opusStream),
        1500,
      );
    });
  });

  group('volunteers: failed booking consumes no waitlist sequence', () {
    test('invalid display name leaves nextSeq unchanged', () {
      final now = DateTime.utc(2026, 12, 21, 10);
      final sheikh = SheikhProfile(
        id: 'sheikh-1',
        displayName: 'معلم',
        checks: VerificationCheck.values.toSet(),
      );
      final state = VolunteersState(sheikhs: [sheikh]);
      final session = state.scheduleSession(
        sheikhId: 'sheikh-1',
        title: 'جلسة',
        startsAt: now.add(const Duration(days: 1)),
        durationMinutes: 45,
        capacity: 10,
        audience: SessionAudience.adults,
        now: now,
      );
      final before = state.nextSeq;
      expect(
        () => state.bookSeat(
          sessionId: session.id,
          participantId: 'p1',
          displayName: '\u200B\u202E',
          ageYears: 30,
          now: now,
        ),
        throwsA(isA<VolunteersException>()),
      );
      expect(state.nextSeq, before);
      expect(state.bookings, isEmpty);
    });
  });
}

/// مخزن قراءته معلّقة حتى [completeLoad]، ويسجل كل حفظ.
class _DelayedStore implements AdhkarProgressStore {
  _DelayedStore(this.saved);

  final AdhkarProgress saved;
  final _completer = Completer<AdhkarProgress?>();
  final List<AdhkarProgress> saves = [];

  void completeLoad() => _completer.complete(saved);

  @override
  Future<AdhkarProgress?> load() => _completer.future;

  @override
  Future<void> save(AdhkarProgress progress) async => saves.add(progress);
}

class _DelayedPausePlayer extends FakeLocalPlayer {
  final _pauseGate = Completer<void>();

  void releasePause() => _pauseGate.complete();

  @override
  Future<void> pause() async {
    pauseCount++;
    await _pauseGate.future;
  }
}
