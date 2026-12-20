// SPDX-License-Identifier: AGPL-3.0-or-later
// مراجعة متخصص مصحف/تسميع/حفظ (حزمة ak):
// 1) مخازن هذه الطبقة كانت تتجاهل `false` من SharedPreferences
//    فتعلن نجاحًا لم يصل القرص: الحالة المحلية (علامات/محفوظة/
//    موضع أخير — وتراجع المتحكم المصمم للرمي لم يعمل أبدًا)،
//    لقطة جلسة التسميع حفظًا ومسحًا (مسح منتهية بـfalse يُبعثها
//    للاستئناف)، إعدادات الإخفاء (إعلان الفشل في الشاشة ميت)،
//    وسجل إحصاءات الأخطاء (تراجع الصفحة وإعلانها ميتان). صارت
//    كلها ترمي StateError كبقية مخازن الطبقات السابقة.
// 2) طابع ملحوظة/جلسة إحصاءات مستحيل (2026-02-31، إزاحة
//    +99:99) كان tryParse يطبّعه ليوم/أسبوع آخر صامتًا؛ يسقط
//    العنصر وحده الآن ويبقى السليم.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/error_stats.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/tasmee_hiding.dart';
import 'package:muaalem_app/tasmee_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.flutter.io/shared_preferences');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mockPrefs({required bool writesSucceed}) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getAll' => <String, Object>{},
        'setString' || 'remove' => writesSucceed,
        _ => null,
      };
    });
    SharedPreferences.resetStatic();
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      SharedPreferences.resetStatic();
    });
  }

  group('مخازن المصحف/التسميع لا تعلن نجاحًا كاذبًا', () {
    test('الحالة المحلية: setString بـfalse يرمي والمتحكم يتراجع', () async {
      mockPrefs(writesSucceed: false);
      await expectLater(
        SharedPrefsLocalStore().save(LocalState()),
        throwsStateError,
      );
      final controller = LocalStateController(SharedPrefsLocalStore());
      const position = AyahPosition(surah: 2, ayah: 255);
      await expectLater(controller.toggleBookmark(position), throwsStateError);
      expect(controller.isBookmarked(position), isFalse);
      await expectLater(controller.toggleMemorized(position), throwsStateError);
      expect(controller.isMemorized(position), isFalse);
      await expectLater(controller.setLastPosition(position), throwsStateError);
      expect(controller.state.lastPosition, isNull);
    });

    test('لقطة الجلسة: الحفظ والمسح بـfalse يرميان', () async {
      mockPrefs(writesSucceed: false);
      const store = SharedPrefsTasmeeSessionStore();
      const snapshot = TasmeeSessionSnapshot(
        riwaya: TasmeeRiwaya.hafs,
        surahNumber: 1,
        fromAyah: 1,
        toAyah: 2,
        currentIndex: 0,
        marks: [AyahMark.pending, AyahMark.pending],
        revealed: [false, false],
        extraRevealedWords: {},
        hiding: TasmeeHidingSettings(),
        elapsedSeconds: 0,
      );
      await expectLater(store.save(snapshot), throwsStateError);
      await expectLater(store.clear(), throwsStateError);
    });

    test('إعدادات الإخفاء وإحصاءات الأخطاء بـfalse ترميان', () async {
      mockPrefs(writesSucceed: false);
      await expectLater(
        const SharedPrefsTasmeeHidingStore().save(const TasmeeHidingSettings()),
        throwsStateError,
      );
      await expectLater(
        SharedPrefsErrorStatsStore().save(ErrorStatsLog()),
        throwsStateError,
      );
    });

    test('الكتابة الناجحة لا ترمي', () async {
      mockPrefs(writesSucceed: true);
      await SharedPrefsLocalStore().save(LocalState());
      await const SharedPrefsTasmeeHidingStore().save(
        const TasmeeHidingSettings(),
      );
      await SharedPrefsErrorStatsStore().save(ErrorStatsLog());
      await const SharedPrefsTasmeeSessionStore().clear();
    });
  });

  group('طابع إحصاءات مستحيل يسقط وحده', () {
    String logJson(String at) => jsonEncode({
      'v': 1,
      'seq': 0,
      'records': [
        {
          'id': 'bad',
          'code': 'madd',
          'surah': 1,
          'ayah': 1,
          'uncertain': false,
          'source': 'manual',
          'at': at,
        },
        {
          'id': 'good',
          'code': 'madd',
          'surah': 1,
          'ayah': 2,
          'uncertain': false,
          'source': 'manual',
          'at': '2026-02-28T10:00:00.000',
        },
      ],
      'sessions': [
        {
          'jobId': 'bad-job',
          'at': at,
          'surah': 1,
          'ayahStart': 1,
          'ayahEnd': 2,
        },
        {
          'jobId': 'good-job',
          'at': '2026-02-28T10:00:00.000Z',
          'surah': 1,
          'ayahStart': 1,
          'ayahEnd': 2,
        },
      ],
    });

    for (final at in [
      '2026-02-31T10:00:00.000',
      '2026-02-28T25:00:00.000',
      '2026-02-28T10:00:00.000+99:99',
      '2026-02-28T10:00:00.000+03:99',
    ]) {
      test('$at لا يُطبَّع ليوم آخر', () {
        final log = ErrorStatsLog.decode(logJson(at));
        expect(log.records.map((r) => r.id), ['good']);
        expect(log.sessions.map((s) => s.jobId), ['good-job']);
        expect(log.records.single.at, DateTime(2026, 2, 28, 10));
      });
    }
  });
}
