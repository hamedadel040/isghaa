import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/local_player.dart';
import 'package:muaalem_app/local_player_page.dart';

LocalAudioItem item(
  String name, {
  LocalAudioSource source = LocalAudioSource.recording,
}) => LocalAudioItem(path: '/local/$name', name: name, source: source);

/// مشغل وهمي يتأخر بدء تشغيله حتى يُكمل الاختبار البوابة يدويًا.
class DelayedFakePlayer extends FakeLocalPlayer {
  final Completer<void> gate = Completer<void>();

  @override
  Future<void> play(String path, {required double rate}) async {
    await gate.future;
    return super.play(path, rate: rate);
  }
}

class FakePicker implements LocalAudioPicker {
  FakePicker(this.result);

  final LocalAudioPickResult result;
  int calls = 0;

  @override
  Future<LocalAudioPickResult> pickAndImport() async {
    calls++;
    return result;
  }
}

void main() {
  group('isSupportedAudioPath / formatPlaybackDuration', () {
    test('accepts supported extensions case-insensitively', () {
      expect(isSupportedAudioPath('/a/b.mp3'), isTrue);
      expect(isSupportedAudioPath('/a/b.M4A'), isTrue);
      expect(isSupportedAudioPath(r'C:\a\b.wav'), isTrue);
      expect(isSupportedAudioPath('/a/b.txt'), isFalse);
      expect(isSupportedAudioPath('/a/noext'), isFalse);
      expect(isSupportedAudioPath('/a/.mp3'), isFalse);
      expect(isSupportedAudioPath('/a/b.'), isFalse);
    });

    test('formats durations', () {
      expect(formatPlaybackDuration(Duration.zero), '0:00');
      expect(formatPlaybackDuration(const Duration(seconds: 65)), '1:05');
      expect(
        formatPlaybackDuration(const Duration(hours: 1, seconds: 3)),
        '1:00:03',
      );
      expect(formatPlaybackDuration(const Duration(seconds: -5)), '0:00');
    });
  });

  group('scanLocalAudio / importAudioFile (real temp files)', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('local_player_test');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    Future<File> write(String relative, {DateTime? modified}) async {
      final file = File('${root.path}/$relative');
      await file.parent.create(recursive: true);
      await file.writeAsBytes([1, 2, 3]);
      if (modified != null) await file.setLastModified(modified);
      return file;
    }

    test('scans app folders recursively, newest first, skips junk', () async {
      await write('recordings/old.wav', modified: DateTime(2026, 1, 1));
      await write('recordings/new.wav', modified: DateTime(2026, 2, 1));
      await write('lessons/unit1/lesson.mp3', modified: DateTime(2026, 3, 1));
      await write('lessons/notes.txt');
      await write('audio/picked.m4a', modified: DateTime(2026, 1, 15));

      final items = await scanLocalAudio([
        (
          dir: Directory('${root.path}/recordings'),
          source: LocalAudioSource.recording,
        ),
        (
          dir: Directory('${root.path}/lessons'),
          source: LocalAudioSource.lesson,
        ),
        (dir: Directory('${root.path}/audio'), source: LocalAudioSource.picked),
        // مجلد غير موجود: يُتخطى بهدوء.
        (
          dir: Directory('${root.path}/missing'),
          source: LocalAudioSource.lesson,
        ),
        // نفس المجلد مرتين: لا تكرار.
        (
          dir: Directory('${root.path}/recordings'),
          source: LocalAudioSource.recording,
        ),
      ]);

      expect(items.map((i) => i.name), [
        'lesson.mp3',
        'new.wav',
        'picked.m4a',
        'old.wav',
      ]);
      expect(items.first.source, LocalAudioSource.lesson);
      expect(items.first.bytes, 3);
    });

    test('import copies, uniquifies names, sanitizes preferred name', () async {
      final src = await write('outside/dars.mp3');
      final dest = Directory('${root.path}/audio');

      final first = await importAudioFile(src.path, dest);
      expect(first.path, '${dest.path}/dars.mp3');
      expect(first.source, LocalAudioSource.picked);
      expect(await File(first.path).exists(), isTrue);

      final second = await importAudioFile(
        src.path,
        dest,
        preferredName: '../dars.mp3',
      );
      expect(second.name, 'dars (1).mp3');

      // ملف داخل مجلد الوجهة أصلًا: يُعاد كما هو دون نسخة جديدة.
      final again = await importAudioFile(first.path, dest);
      expect(again.path, first.path);
    });

    test('import rejects unsupported extension', () async {
      final src = await write('outside/doc.pdf');
      expect(
        () => importAudioFile(src.path, Directory('${root.path}/audio')),
        throwsArgumentError,
      );
    });
  });

  group('LocalPlayerController with FakeLocalPlayer', () {
    late FakeLocalPlayer player;
    late LocalPlayerController controller;
    final a = item('a.wav');
    final b = item('b.mp3', source: LocalAudioSource.lesson);
    final c = item('c.m4a', source: LocalAudioSource.picked);

    setUp(() async {
      player = FakeLocalPlayer();
      controller = LocalPlayerController(player: player);
      await controller.setItems([a, b, c]);
    });

    tearDown(() => controller.dispose());

    test('play / pause / resume / stop with clear phases', () async {
      expect(controller.phase, LocalPlayerPhase.idle);
      expect(await controller.playItem(a), isTrue);
      expect(controller.phase, LocalPlayerPhase.playing);
      expect(controller.current, a);
      expect(player.playedPaths, ['/local/a.wav']);
      expect(player.playedRates, [1.0]);

      await controller.togglePlayPause();
      expect(controller.phase, LocalPlayerPhase.paused);
      expect(player.pauseCount, 1);

      await controller.togglePlayPause();
      expect(controller.phase, LocalPlayerPhase.playing);
      expect(player.resumeCount, 1);

      await controller.stop();
      expect(controller.phase, LocalPlayerPhase.idle);
      expect(controller.position, Duration.zero);
      expect(controller.current, a); // يبقى مختارًا لإعادة التشغيل

      await controller.togglePlayPause();
      expect(controller.phase, LocalPlayerPhase.playing);
      expect(player.playedPaths.length, 2);
    });

    test('position/duration streams clamp and drive progress', () async {
      await controller.playItem(a);
      player.emitDuration(const Duration(seconds: 100));
      player.emitPosition(const Duration(seconds: 25));
      await pumpEventQueue();
      expect(controller.progress, 0.25);

      player.emitPosition(const Duration(seconds: 500));
      await pumpEventQueue();
      expect(controller.position, const Duration(seconds: 100));
      expect(controller.progress, 1.0);
    });

    test('seek clamps to duration; seekBy moves relatively', () async {
      await controller.playItem(a);
      player.emitDuration(const Duration(seconds: 60));
      await pumpEventQueue();

      await controller.seekTo(const Duration(seconds: 90));
      expect(player.seeks.last, const Duration(seconds: 60));

      await controller.seekTo(const Duration(seconds: 20));
      await controller.seekBy(const Duration(seconds: 10));
      expect(controller.position, const Duration(seconds: 30));
      await controller.seekBy(const Duration(seconds: -45));
      expect(controller.position, Duration.zero);
    });

    test('complete sets completed; seeking back pauses there', () async {
      await controller.playItem(a);
      player.emitDuration(const Duration(seconds: 60));
      await pumpEventQueue();
      player.complete();
      await pumpEventQueue();
      expect(controller.phase, LocalPlayerPhase.completed);
      expect(controller.position, const Duration(seconds: 60));

      await controller.seekTo(const Duration(seconds: 10));
      expect(controller.phase, LocalPlayerPhase.paused);
      expect(controller.position, const Duration(seconds: 10));

      // إعادة التشغيل بعد الانتهاء من زر التشغيل.
      player.complete();
      await pumpEventQueue();
      await controller.togglePlayPause();
      expect(controller.phase, LocalPlayerPhase.playing);
      expect(player.playedPaths.length, 2);
    });

    test('rate clamps, applies live, and is used on next play', () async {
      await controller.setRate(1.5); // بلا ملف حالي: تُحفظ فقط
      expect(player.ratesSet, isEmpty);

      await controller.playItem(a);
      expect(player.playedRates, [1.5]);

      await controller.setRate(0.75);
      expect(player.ratesSet, [0.75]);

      await controller.setRate(99);
      expect(controller.rate, 2.0);
      await controller.setRate(0.01);
      expect(controller.rate, 0.5);
    });

    test('next/previous walk the list without wrapping', () async {
      expect(controller.hasPrevious, isFalse);
      expect(await controller.playNext(), isTrue); // يبدأ من الأول
      expect(controller.current, a);
      expect(await controller.playPrevious(), isFalse);

      expect(await controller.playNext(), isTrue);
      expect(controller.current, b);
      expect(await controller.playNext(), isTrue);
      expect(controller.current, c);
      expect(controller.hasNext, isFalse);
      expect(await controller.playNext(), isFalse);
      expect(controller.current, c);

      expect(await controller.playPrevious(), isTrue);
      expect(controller.current, b);
    });

    test('play failure is an error state; toggle retries', () async {
      player.playError = StateError('bad codec');
      expect(await controller.playItem(a), isFalse);
      expect(controller.phase, LocalPlayerPhase.error);
      expect(controller.messageAr, contains('تعذّر تشغيل'));
      expect(controller.current, a);

      player.playError = null;
      await controller.togglePlayPause();
      expect(controller.phase, LocalPlayerPhase.playing);
    });

    test('addItems dedupes and prepends; removeItem stops current', () async {
      final d = item('d.opus', source: LocalAudioSource.picked);
      expect(controller.addItems([d, a]), 1);
      expect(controller.items.first, d);
      expect(controller.items.length, 4);

      await controller.playItem(d);
      await controller.removeItem(d);
      expect(controller.current, isNull);
      expect(controller.phase, LocalPlayerPhase.idle);
      expect(player.stopCount, greaterThan(0));
      expect(controller.items, isNot(contains(d)));
    });

    test('removing during loading does not resurrect playback', () async {
      final delayed = DelayedFakePlayer();
      final c2 = LocalPlayerController(player: delayed);
      addTearDown(c2.dispose);
      await c2.setItems([a, b]);

      final playing = c2.playItem(a);
      expect(c2.phase, LocalPlayerPhase.loading);
      await c2.removeItem(a);
      expect(c2.current, isNull);
      expect(c2.phase, LocalPlayerPhase.idle);

      delayed.gate.complete();
      expect(await playing, isFalse);
      expect(c2.current, isNull);
      expect(c2.phase, LocalPlayerPhase.idle);
    });

    test('setItems dropping the current file stops playback', () async {
      await controller.playItem(b);
      await controller.setItems([a, c]);
      expect(controller.current, isNull);
      expect(controller.phase, LocalPlayerPhase.idle);
      expect(player.stopCount, greaterThan(0));
    });
  });

  group('LocalPlayerPage', () {
    testWidgets('lists local files, plays, pauses, changes speed, picks', (
      tester,
    ) async {
      final player = FakeLocalPlayer();
      final controller = LocalPlayerController(player: player);
      addTearDown(controller.dispose);
      final picked = item('from-device.mp3', source: LocalAudioSource.picked);
      final picker = FakePicker(
        LocalAudioPickResult(items: [picked], skipped: 1),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: LocalPlayerPage(
            controller: controller,
            picker: picker,
            scanner: () async => [
              item('tasmee_1.wav'),
              item('lesson1.mp3', source: LocalAudioSource.lesson),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('المشغل المحلي'), findsOneWidget);
      // صدق النطاق: لا محتوى خارجي حتى التراخيص.
      expect(find.textContaining('لا توجد هنا تسجيلات قرّاء'), findsOneWidget);
      expect(find.text('tasmee_1.wav'), findsOneWidget);
      expect(find.text('lesson1.mp3'), findsOneWidget);
      expect(find.textContaining('تسجيلي'), findsWidgets);

      // تشغيل من القائمة.
      await tester.tap(find.text('tasmee_1.wav'));
      await tester.pumpAndSettle();
      expect(controller.phase, LocalPlayerPhase.playing);
      expect(find.textContaining('جارٍ التشغيل'), findsWidgets);

      // إيقاف مؤقت من زر التحكم الرئيسي.
      await tester.tap(find.byTooltip('إيقاف مؤقت'));
      await tester.pumpAndSettle();
      expect(controller.phase, LocalPlayerPhase.paused);

      // سرعة 1.5×.
      await tester.tap(find.text('1.5×'));
      await tester.pumpAndSettle();
      expect(controller.rate, 1.5);
      expect(player.ratesSet, contains(1.5));

      // اختيار ملف من الجهاز يضيفه للقائمة مع تنبيه عن المتروك.
      await tester.tap(find.text('اختر ملفات صوت من جهازك'));
      await tester.pumpAndSettle();
      expect(picker.calls, 1);
      expect(controller.items.first, picked);
      expect(find.textContaining('تعذّر نسخ ١ ملف'), findsOneWidget);
      // العنصر الجديد في مقدمة القائمة أسفل بطاقة التشغيل:
      // نمرر إليه لأنه خارج الشاشة في ListView كسولة.
      await tester.scrollUntilVisible(find.text('from-device.mp3'), 200);
      expect(find.text('from-device.mp3'), findsOneWidget);
    });

    testWidgets('empty state explains where files come from', (tester) async {
      final controller = LocalPlayerController(player: FakeLocalPlayer());
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: LocalPlayerPage(
            controller: controller,
            picker: FakePicker(
              const LocalAudioPickResult(items: [], skipped: 0),
            ),
            scanner: () async => [],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('لا ملفات صوت محلية بعد'), findsOneWidget);
      expect(find.text('اختر ملفات صوت من جهازك'), findsOneWidget);
    });
  });
}
