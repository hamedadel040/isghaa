// طبقة 5: استعادة بيانات محلية تالفة وترحيل إصدارات وحدود حجم.
//
// المبدأ المُختبَر: JSON تالف/مقطوع/أنواع خاطئة/قيم خارج الحدود لا
// يكسر الإقلاع أبدًا، ويستعيد أكبر قدر سليم ممكن بلا فقدان صامت
// لبيانات سليمة أخرى في المخزن نفسه، والقوائم/النصوص المتضخمة
// محصورة بحدود تمنع DoS عند الإقلاع أو استيراد نسخة مصنوعة.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/circles.dart';
import 'package:muaalem_app/content_packs.dart';
import 'package:muaalem_app/device_identity.dart';
import 'package:muaalem_app/dev_endpoint.dart';
import 'package:muaalem_app/error_stats.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/hifz_plan.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/kids.dart';
import 'package:muaalem_app/local_store.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/notifications.dart';
import 'package:muaalem_app/onboarding.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/reciters.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/smart_reminders.dart';
import 'package:muaalem_app/stats.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:muaalem_app/tasmee_hiding.dart';
import 'package:muaalem_app/volunteers.dart';
import 'package:muaalem_app/wird.dart';
import 'package:shared_preferences/shared_preferences.dart';

String j(Object? value) => jsonEncode(value);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late WirdMushafIndex index;
  setUpAll(() async {
    index = WirdMushafIndex.fromData(await QuranData.load());
  });

  // نصوص تالفة عامة يجب ألا ترمي في أي decoder.
  const corruptRaws = <String?>[
    null,
    '',
    '   ',
    '{',
    '{"v":1,',
    'not json',
    '[]',
    '[1,2,3]',
    '42',
    '"text"',
    'true',
    '{"v":"x"}',
    '{"v":999}',
    '\x00\x01\x02',
    '{"a":',
  ];

  group('لا decoder يرمي على نص تالف/مقطوع', () {
    for (final raw in corruptRaws) {
      test('raw=${raw == null ? 'null' : jsonEncode(raw)}', () {
        expect(() => LocalState.decode(raw), returnsNormally);
        expect(() => KidsState.decode(raw), returnsNormally);
        expect(() => FamilyState.decode(raw), returnsNormally);
        expect(() => QuizHistory.decode(raw), returnsNormally);
        expect(() => TajweedProgress.decode(raw), returnsNormally);
        expect(() => LocationChoice.decode(raw), returnsNormally);
        expect(() => AppSettings.decode(raw), returnsNormally);
        expect(() => NotificationSettings.decode(raw), returnsNormally);
        expect(() => SmartReminderLedger.decode(raw), returnsNormally);
        expect(() => CirclesState.decode(raw), returnsNormally);
        expect(() => VolunteersState.decode(raw), returnsNormally);
        expect(() => StatsLog.decode(raw), returnsNormally);
        expect(() => OnboardingProfile.decode(raw), returnsNormally);
        expect(() => WirdPlan.decode(raw), returnsNormally);
        expect(() => HifzPlan.decode(index, raw), returnsNormally);
        expect(() => DeviceIdentity.fromStorageJson(raw), returnsNormally);
        expect(() => statsEventsFromHifzJson(raw), returnsNormally);
        expect(() => ErrorStatsLog.decode(raw), returnsNormally);
        expect(() => TasmeeHidingSettings.decode(raw), returnsNormally);
      });
    }

    test('تداخل JSON عميق جدًا لا يكسر الإقلاع', () {
      final deep = '${'[' * 5000}1${']' * 5000}';
      expect(() => LocalState.decode(deep), returnsNormally);
      expect(() => FamilyState.decode(deep), returnsNormally);
      expect(() => VolunteersState.decode(deep), returnsNormally);
    });
  });

  group('نوع قيمة SharedPreferences خاطئ لا يكسر التحميل', () {
    // قيمة محفوظة بنوع آخر (ترحيل/تلف/نسخة مستقبلية): getString
    // الخام يرمي TypeError، والمخازن يجب أن ترجع حالة آمنة.
    test('كل المخازن ترجع افتراضيًا آمنًا', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.local_state.v1': 42,
        'isghaa.kids.v1': true,
        'isghaa.family.v1': 3.5,
        'isghaa.quiz_history.v1': ['x'],
        'isghaa.tajweed_progress.v1': 7,
        'isghaa.location_choice.v1': false,
        'isghaa.settings.v1': 1,
        'isghaa.notification_settings.v1': 2,
        'isghaa.smart_reminder_ledger.v1': 3,
        'isghaa.circles.v1': 4,
        'isghaa.volunteers.v1': 5,
        'isghaa.stats_log.v1': 6,
        'isghaa.language.v1': 8,
        'isghaa.onboarding.v1': 9,
        'isghaa.onboarding_profile.v1': 10,
        'isghaa.dev_endpoint.base_url.v1': 11,
        'isghaa.dev_endpoint.api_key.v1': 12,
        'isghaa.error_stats.v1': 13,
        'isghaa.tasmee_hiding.v1': 14,
      });
      expect((await SharedPrefsLocalStore().load()).lastPosition, isNull);
      expect((await SharedPrefsKidsStore().load()).profile, isNull);
      expect((await SharedPrefsFamilyStore().load()).members, isEmpty);
      expect((await SharedPrefsQuizScoreStore().load()).records, isEmpty);
      expect((await SharedPrefsTajweedProgressStore().load()).lessons, isEmpty);
      expect(await SharedPrefsLocationChoiceStore().load(), isNull);
      expect(await SharedPrefsSettingsStore().load(), AppSettings());
      expect(
        (await SharedPrefsNotificationSettingsStore().load()).wirdHour,
        20,
      );
      expect(
        (await SharedPrefsSmartReminderLedgerStore().load()).entries,
        isEmpty,
      );
      expect((await SharedPrefsCirclesStore().load()).circles, isEmpty);
      expect((await SharedPrefsVolunteersStore().load()).sheikhs, isEmpty);
      expect((await SharedPrefsStatsLogStore().load()).entries, isEmpty);
      expect(await SharedPrefsLanguageStore().load(), AppLanguage.ar);
      final onboarding = SharedPrefsOnboardingStore();
      expect(await onboarding.hasSeen(), isFalse);
      expect(await onboarding.loadProfile(), isNull);
      final dev = await SharedPrefsDevEndpointStore(enabled: true).load();
      expect(dev.baseUrl, isEmpty);
      expect(dev.apiKey, isEmpty);
      expect((await SharedPrefsErrorStatsStore().load()).records, isEmpty);
      expect((await SharedPrefsTasmeeHidingStore().load()).wordLevel, 1);
    });
  });

  group('LocalState: إنقاذ جزئي وحدود', () {
    test('قائمة bookmarks بنوع خاطئ لا تُفقد الموضع والمحفوظ', () {
      final state = LocalState.decode(
        j({
          'v': 1,
          'lastPosition': {'surah': 2, 'ayah': 255},
          'bookmarks': 'oops',
          'memorized': ['1:1', '2:255'],
        }),
      );
      expect(state.lastPosition, const AyahPosition(surah: 2, ayah: 255));
      expect(state.bookmarks, isEmpty);
      expect(state.memorized, hasLength(2));
    });

    test('جدول عدد الآيات يطابق فهرس المصحف المضمّن', () {
      expect(AyahPosition.ayahCounts, hasLength(114));
      expect(
        AyahPosition.ayahCounts.fold<int>(0, (a, b) => a + b),
        index.totalAyahs,
      );
      for (var surah = 1; surah <= 114; surah++) {
        expect(
          AyahPosition.ayahCounts[surah - 1],
          index.data.surah(surah).ayahCount,
          reason: 'سورة $surah',
        );
      }
    });

    test('آية خارج حدود أي سورة تُرفض وحدها', () {
      expect(AyahPosition.fromKey('2:287'), isNull);
      expect(AyahPosition.fromKey('114:7'), isNull);
      expect(AyahPosition.fromJson({'surah': 2, 'ayah': 999999}), isNull);
      final state = LocalState.decode(
        j({
          'v': 1,
          'lastPosition': {'surah': 2, 'ayah': 999999},
          'bookmarks': ['2:286', '2:999999', 42, null, 'x:y'],
          'memorized': <String>[],
        }),
      );
      expect(state.lastPosition, isNull);
      expect(state.bookmarks, {const AyahPosition(surah: 2, ayah: 286)});
    });

    test('قائمة متضخمة محصورة بلا فقدان أول السليم', () {
      final state = LocalState.decode(
        j({
          'v': 1,
          'bookmarks': ['1:1', for (var i = 0; i < 200000; i++) 'bad-$i'],
          'memorized': <String>[],
        }),
      );
      expect(state.bookmarks, {const AyahPosition(surah: 1, ayah: 1)});
    });
  });

  group('Kids: تلف حقل لا يُسقط قفل الوالدين ولا الملف', () {
    Map<String, dynamic> goodLock() {
      final lock = ParentLock()..setPin('2468');
      return lock.toJson();
    }

    test('nickname بنوع خاطئ: القفل والنجوم يبقيان', () {
      final state = KidsState.decode(
        j({
          'v': 1,
          'profile': {
            'nickname': 42,
            'approxAge': 9,
            'stars': 17,
            'completedAyahs': ['112:1'],
            'completedSurahs': [112],
            'completedActivities': ['act-1'],
          },
          'lock': goodLock(),
        }),
      );
      expect(state.lock.hasPin, isTrue);
      expect(state.lock.verify('2468'), isTrue);
      expect(state.profile, isNotNull);
      expect(state.profile!.stars, 17);
      expect(state.profile!.completedAyahs, {'112:1'});
    });

    test('قوائم بنوع خاطئ لا تُسقط القفل', () {
      final state = KidsState.decode(
        j({
          'v': 1,
          'profile': {
            'nickname': 'نور',
            'stars': 3,
            'completedAyahs': 'oops',
            'completedSurahs': {'x': 1},
            'completedActivities': 5,
          },
          'lock': goodLock(),
        }),
      );
      expect(state.lock.verify('2468'), isTrue);
      expect(state.profile!.nickname, 'نور');
      expect(state.profile!.completedAyahs, isEmpty);
    });

    test('قيم خارج الحدود تُقصّ/تُرفض فرادى', () {
      final profile = KidsProfile.fromJson({
        'nickname': 'x' * 500,
        'approxAge': 99,
        'stars': -50,
        'completedAyahs': ['112:1', '999:1', '2:9999', 'junk', 7],
        'completedSurahs': [1, 0, 115, -3, 'x'],
        'completedActivities': ['ok', '', 'y' * 500],
      })!;
      expect(profile.nickname.length, lessThanOrEqualTo(30));
      expect(profile.approxAge, isNull);
      expect(profile.stars, 0);
      expect(profile.completedAyahs, {'112:1'});
      expect(profile.completedSurahs, {1});
      expect(profile.completedActivities, {'ok'});
    });

    test('نجوم متضخمة محصورة', () {
      final profile = KidsProfile.fromJson({'stars': 999999999})!;
      expect(profile.stars, lessThanOrEqualTo(1000000));
    });

    test('قفل ببصمة/ملح مشوّه لا يدّعي وجود PIN', () {
      for (final lockJson in [
        {'salt': 'zz', 'hash': 'yy', 'iterations': 60000},
        {'salt': 'a' * 5000, 'hash': 'b' * 5000, 'iterations': 60000},
        {'salt': 'aa' * 16, 'hash': null, 'iterations': 60000},
      ]) {
        expect(ParentLock.fromJson(lockJson).hasPin, isFalse);
      }
    });

    test('تكرارات KDF متضخمة محصورة ضد DoS عند التحقق', () {
      final lock = ParentLock()..setPin('2468');
      final json = lock.toJson()..['iterations'] = 100000000;
      final restored = ParentLock.fromJson(json);
      expect(restored.iterations, lessThanOrEqualTo(250000));
    });

    test('ملف قديم بلا completedActivities/iterations يترحّل', () {
      // صيغة ما قبل الأنشطة وما قبل حقل التكرارات (legacy 4096).
      final legacyLock = ParentLock();
      final salt = 'aa' * 16;
      // نبني بصمة legacy بنفس خوارزمية الملف عبر setPin ثم نعدّل
      // التكرارات يدويًا غير ممكن من الخارج؛ نتحقق من القبول البنيوي
      // وحدّ التكرارات الافتراضي فقط.
      legacyLock
        ..saltHex = salt
        ..hashHex = 'ab' * 32;
      final state = KidsState.decode(
        j({
          'v': 1,
          'profile': {
            'nickname': 'قديم',
            'approxAge': 8,
            'stars': 5,
            'completedAyahs': ['1:1'],
            'completedSurahs': <int>[],
          },
          'lock': {'salt': salt, 'hash': 'ab' * 32},
        }),
      );
      expect(state.profile!.completedActivities, isEmpty);
      expect(state.lock.hasPin, isTrue);
      expect(state.lock.iterations, 4096);
    });
  });

  group('Family: إنقاذ محلي صارم استيراد وحدود', () {
    Map<String, dynamic> member(String id, {Object? points = 10}) => {
      'id': id,
      'name': 'عضو $id',
      'role': 'child',
      'age': 10,
      'progress': {
        'memorizedAyahs': 100,
        'wirdTargetAyahs': 20,
        'wirdDoneAyahs': 5,
        'points': points,
        'updatedAt': '2026-01-01T00:00:00.000',
      },
      'createdAt': '2026-01-01T00:00:00.000',
    };

    test('عضو تالف محليًا لا يُفقد بقية العائلة', () {
      final state = FamilyState.decode(
        j({
          'v': 1,
          'members': [member('a'), member('b', points: 'x'), member('c')],
        }),
      );
      expect(state.members.map((m) => m.id), ['a', 'c']);
    });

    test('الاستيراد الصارم يرفض العضو التالف كله', () {
      expect(
        () => FamilyState.decodeStrict(
          j({
            'v': 1,
            'members': [member('a'), member('b', points: -1)],
          }),
        ),
        throwsA(isA<FamilyImportException>()),
      );
    });

    test('عدد أعضاء متضخم مرفوض استيرادًا ومحصور محليًا', () {
      final many = j({
        'v': 1,
        'members': [for (var i = 0; i < 5000; i++) member('m$i')],
      });
      expect(
        () => FamilyState.decodeStrict(many),
        throwsA(isA<FamilyImportException>()),
      );
      expect(FamilyState.decode(many).members.length, lessThanOrEqualTo(200));
    });

    test('نقاط/ورد خارج الحدود ومعرّف متضخم مرفوضة', () {
      expect(FamilyMember.fromJson(member('a', points: 999999999)), isNull);
      expect(FamilyMember.fromJson(member('x' * 5000)), isNull);
      final badWird = member('a');
      (badWird['progress'] as Map)['wirdDoneAyahs'] = 999999;
      expect(FamilyMember.fromJson(badWird), isNull);
    });

    test('عائلة قديمة بلا حقل v تُقرأ محليًا (ترحيل)', () {
      final state = FamilyState.decode(
        j({
          'members': [member('a')],
        }),
      );
      expect(state.members, hasLength(1));
    });
  });

  group('Quiz/Tajweed/Stats/SmartLedger حدود وإنقاذ', () {
    test('Quiz: سجلات فوق السقف تُقصّ للأحدث وقيم شاذة تُرفض', () {
      final history = QuizHistory.decode(
        j({
          'v': 1,
          'records': [
            for (var i = 0; i < 5000; i++)
              {
                'finishedAt': DateTime(2026)
                    .add(Duration(days: i))
                    .toIso8601String(),
                'difficulty': 'easy',
                'questionCount': 10,
                'correctCount': 5,
                'score': 50,
                'maxScore': 100,
                'durationSeconds': 60,
              },
            {
              'finishedAt': '2026-01-01T00:00:00.000',
              'difficulty': 'easy',
              'questionCount': 10,
              'correctCount': 5,
              'score': -999,
              'maxScore': 100,
              'durationSeconds': -5,
            },
          ],
        }),
      );
      expect(history.records.length, lessThanOrEqualTo(QuizHistory.maxRecords));
      expect(history.records.first.finishedAt.year, greaterThan(2030));
    });

    test('Quiz: records بنوع خاطئ = فارغ بلا رمي', () {
      expect(QuizHistory.decode('{"v":1,"records":"x"}').records, isEmpty);
    });

    test('Tajweed: أفضل نتيجة مستحيلة تُرفض والسليم يبقى', () {
      final progress = TajweedProgress.decode(
        j({
          'v': 1,
          'lessons': {
            'good': {
              'completed': true,
              'bestCorrect': 4,
              'bestTotal': 5,
              'attempts': 2,
            },
            'bad': {
              'completed': true,
              'bestCorrect': 999,
              'bestTotal': 5,
              'attempts': -1,
            },
            'x' * 5000: {
              'completed': true,
              'bestCorrect': 1,
              'bestTotal': 1,
              'attempts': 1,
            },
          },
        }),
      );
      expect(progress.lessons.keys, ['good']);
    });

    test('Stats: أحداث خطة حفظ متضخمة/شاذة محصورة', () {
      final events = statsEventsFromHifzJson(
        j({
          'v': 1,
          'chunks': [
            {
              's': 0,
              'e': 999999,
              'learned': '2026-01-01',
              'interval': 1,
              'ease': 2.5,
              'reps': 0,
              'lapses': 0,
              'due': '2026-01-02',
            },
            for (var i = 0; i < 50000; i++)
              {
                's': 0,
                'e': 9,
                'learned': '2026-01-01',
                'interval': 1,
                'ease': 2.5,
                'reps': 0,
                'lapses': 0,
                'due': '2026-01-02',
              },
          ],
          'events': <Object?>[],
        }),
      );
      expect(events.length, lessThanOrEqualTo(10000));
      expect(events.every((e) => e.ayahs <= 6236), isTrue);
    });

    test('SmartLedger: مفاتيح غريبة/متضخمة تُرفض والسليم يبقى', () {
      final ledger = SmartReminderLedger.decode(
        j({
          'v': 1,
          'entries': {
            'review:2026-01-01': '2026-01-01T17:00:00.000',
            'junk-key': '2026-01-01T17:00:00.000',
            'x' * 5000: '2026-01-01T17:00:00.000',
            'review:2026-01-02': 42,
            for (var i = 0; i < 5000; i++)
              'wirdBehind:20${10 + i % 80}-01-01': '2026-01-01T17:00:00.000',
          },
        }),
      );
      expect(ledger.entries.containsKey('review:2026-01-01'), isTrue);
      expect(ledger.entries.containsKey('junk-key'), isFalse);
      expect(ledger.entries.length, lessThanOrEqualTo(1000));
    });
  });

  group('Wird/Hifz حدود بنيوية', () {
    test('Wird: خطة لا تغطي المصحف كله أو صفحات شاذة مرفوضة', () {
      final plan = WirdPlan.byPagesPerDay(index: index, pagesPerDay: 20);
      final good = jsonDecode(plan.encode()) as Map<String, dynamic>;
      expect(WirdPlan.decode(j(good)), isNotNull);

      final truncated = jsonDecode(plan.encode()) as Map<String, dynamic>;
      (truncated['days'] as List).removeLast();
      expect(WirdPlan.decode(j(truncated)), isNull);

      final badPage = jsonDecode(plan.encode()) as Map<String, dynamic>;
      ((badPage['days'] as List).first as Map)['startPage'] = -50;
      expect(WirdPlan.decode(j(badPage)), isNull);

      final badValue = jsonDecode(plan.encode()) as Map<String, dynamic>;
      badValue['value'] = -5;
      expect(WirdPlan.decode(j(badValue)), isNull);
    });

    test('Hifz: chunks/events متضخمة ومقدار يومي شاذ مرفوضة', () {
      final plan = HifzPlan.create(
        index: index,
        settings: HifzSettings(amountPerDay: 10),
        startDate: DateTime(2026),
      );
      final hugeEvents = jsonDecode(plan.encode()) as Map<String, dynamic>;
      hugeEvents['events'] = [
        for (var i = 0; i < 200000; i++)
          {
            'date': '2026-01-01',
            'chunk': 0,
            'kind': 'sabaq',
            'outcome': 'passed',
          },
      ];
      expect(HifzPlan.decode(index, j(hugeEvents)), isNull);

      final hugeAmount = jsonDecode(plan.encode()) as Map<String, dynamic>;
      (hugeAmount['settings'] as Map)['amountPerDay'] = 999999999;
      expect(HifzPlan.decode(index, j(hugeAmount)), isNull);

      final badChunk = jsonDecode(plan.encode()) as Map<String, dynamic>;
      badChunk['chunks'] = [
        {
          's': 0,
          'e': 9,
          'learned': '2026-01-01',
          'interval': 1,
          'ease': 2.5,
          'reps': 999999999,
          'lapses': 0,
          'due': '2026-01-02',
        },
      ];
      expect(HifzPlan.decode(index, j(badChunk)), isNull);
    });

    test('Hifz قديمة بلا adaptive/aiSignals تترحّل', () {
      final plan = HifzPlan.create(
        index: index,
        settings: HifzSettings(amountPerDay: 10),
        startDate: DateTime(2026),
      );
      final old = jsonDecode(plan.encode()) as Map<String, dynamic>
        ..remove('adaptive')
        ..remove('aiSignals');
      expect(HifzPlan.decode(index, j(old)), isNotNull);
    });
  });

  group('Circles/Volunteers حدود', () {
    test('Circles: معرّفات متضخمة تُرفض والحلقة السليمة تبقى', () {
      Map<String, dynamic> circle(String id) => {
        'id': id,
        'name': 'حلقة',
        'description': '',
        'schedule': {
          'ayahsPerDay': 10,
          'weekdays': [1, 3],
          'startDate': '2026-01-01',
        },
        'members': [
          {
            'id': 'm1',
            'name': 'مشرف',
            'role': 'supervisor',
            'joinedAt': '2026-01-01T00:00:00.000',
          },
        ],
        'checkIns': <Object?>[],
        'createdAt': '2026-01-01T00:00:00.000',
      };
      final state = CirclesState.decode(
        j({
          'v': 1,
          'circles': [circle('x' * 5000), circle('good')],
        }),
      );
      expect(state.circles.map((c) => c.id), ['good']);
    });

    test('Volunteers: قوائم متضخمة مرفوضة بدل O(n²) عند الإقلاع', () {
      final state = VolunteersState.decode(
        j({
          'v': 1,
          'sheikhs': [
            for (var i = 0; i < 20000; i++)
              {
                'id': 's$i',
                'displayName': 'شيخ $i',
                'checks': <String>[],
                'revoked': false,
              },
          ],
          'sessions': <Object?>[],
          'bookings': <Object?>[],
          'bans': <Object?>[],
          'reports': <Object?>[],
          'moderationLog': <Object?>[],
          'nextSeq': 1,
        }),
      );
      // إما رفض كامل آمن أو قصّ محصور؛ لا قبول ٢٠ ألفًا.
      expect(state.sheikhs.length, lessThanOrEqualTo(500));
    });
  });

  group('Location/Settings/Notifications ترحيل وخصوصية', () {
    test('موقع جهاز دقيق من نسخة قديمة يُقرَّب عند القراءة', () {
      final choice = LocationChoice.decode(
        j({
          'v': 1,
          'latitude': 30.0444201,
          'longitude': 31.2357119,
          'source': 'device',
          'labelArabic': 'موقعي الحالي',
        }),
      )!;
      expect(choice.latitude, 30.044);
      expect(choice.longitude, 31.236);
    });

    test('cityId متضخم يُسقط وحده والإحداثيات تبقى', () {
      final choice = LocationChoice.decode(
        j({
          'v': 1,
          'latitude': 30.0,
          'longitude': 31.0,
          'source': 'manual',
          'labelArabic': 'يدوي',
          'cityId': 'x' * 5000,
        }),
      )!;
      expect(choice.cityId, isNull);
      expect(choice.latitude, 30.0);
    });

    test('إعدادات قديمة بلا focusReading/smart/doNotDisturb تترحّل', () {
      final settings = AppSettings.decode(
        j({
          'v': 1,
          'mushafText': {'fontSize': 30},
          'cacheCapBytes': 100 * 1024 * 1024,
          'calculationMethod': 'karachi',
          'asrMadhab': 'hanafi',
        }),
      );
      expect(settings.mushafText.fontSize, 30);
      expect(settings.focusReading.fontSize, 34);
      final notif = NotificationSettings.decode(
        j({'v': 1, 'wirdEnabled': true, 'wirdHour': 7}),
      );
      expect(notif.wirdHour, 7);
      expect(notif.smart.enabled, isFalse);
      expect(notif.doNotDisturb.muteDuringFocus, isTrue);
    });

    test('قيم إعدادات بأنواع خاطئة ترجع لافتراضيها فرادى', () {
      final settings = AppSettings.decode(
        j({
          'v': 1,
          'mushafText': {'fontSize': 'big', 'lineHeight': 2.2},
          'cacheCapBytes': 'lots',
          'calculationMethod': 42,
          'asrMadhab': null,
        }),
      );
      expect(settings.mushafText.fontSize, 26);
      expect(settings.mushafText.lineHeight, 2.2);
    });
  });

  group('Reciters restore/ContentPacks manifest/DeviceIdentity', () {
    test('restore بعنصر تالف لا يرمي ولا يطبّق جزئيًا بصمت', () {
      final manager = ReciterDownloadManager.production();
      final reciterId = kReciters.first.id;
      final applied = manager.restore([
        {
          'reciterId': reciterId,
          'surah': 1,
          'state': 'downloaded',
          'downloadedBytes': 1000,
          'totalBytes': 1000,
          'pinned': true,
          'attempts': 1,
          'lastUsed': null,
        },
        {
          'reciterId': reciterId,
          'surah': 999,
          'state': 'downloaded',
          'downloadedBytes': -5,
          'totalBytes': 1000,
          'pinned': false,
          'attempts': 0,
          'lastUsed': null,
        },
        {'reciterId': 42, 'surah': 'x'},
      ]);
      final state = manager.surahState(reciterId, 1);
      expect(state.downloadedBytes, 1000);
      expect(state.pinned, isTrue);
      // عنصر واحد فقط طُبّق؛ التالفان لا يُحسبان مستعادين.
      expect(applied, 1);
    });

    test('مانيفست حزم تالف/متضخم = لا شيء مثبت بلا رمي', () async {
      for (final manifest in [
        '{broken',
        '[]',
        j({
          for (var i = 0; i < 10000; i++)
            'pack$i': {'version': '9.9.9', 'bytes': 999999999, 'pinned': true},
        }),
        j({
          kContentPackCatalog.first.id: {
            'version': 'x' * 5000,
            'bytes': 999999999999,
            'pinned': true,
          },
        }),
      ]) {
        final store = InMemoryPackStore();
        await store.writeManifest(manifest);
        final manager = ContentPackManager(store: store);
        await manager.load();
        expect(manager.usageBytes, lessThan(1024 * 1024 * 1024));
      }
    });

    test('هوية جهاز بتوكن متضخم/انتهاء شاذ مرفوضة', () {
      expect(
        DeviceIdentity.fromStorageJson(
          j({
            'device_id': 'x' * 5000,
            'device_token': 't' * 100000,
            'expires_at': '2999-01-01T00:00:00.000Z',
          }),
        ),
        isNull,
      );
      expect(
        () => DeviceIdentity.fromRegisterJson({
          'device_id': 'd1',
          'device_token': 'tok',
          'token_type': 'device',
          'expires_in_seconds': 999999999999,
        }, now: DateTime.utc(2026)),
        throwsFormatException,
      );
    });
  });

  group('نسخة احتياطية: تحقق دلالي قبل الاستعادة', () {
    // نبني نسخة v1 صريحة ببصمة صحيحة عبر تصدير مشفّر ثم فكّه غير
    // ممكن من الخارج؛ بدلًا من ذلك نستخدم مسار parse مع بصمة محسوبة
    // بنفس CRC عبر إعادة بناء من ملف legacy معروف؟ الأسهل: تصدير
    // v2 من حالة مزروعة ثم تعديل الحمولة غير ممكن (AEAD). لذلك
    // نختبر الرفض الدلالي عبر v1 ببصمة نولّدها هنا بنفس الخوارزمية
    // الموثقة (CRC32 فوق تمثيل قانوني).
    String crc32Hex(String text) {
      var crc = 0xFFFFFFFF;
      for (final byte in utf8.encode(text)) {
        crc ^= byte;
        for (var i = 0; i < 8; i++) {
          crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
        }
      }
      return ((crc ^ 0xFFFFFFFF) & 0xFFFFFFFF)
          .toRadixString(16)
          .padLeft(8, '0');
    }

    String legacyBackup(Map<String, Object?> entries) {
      final typed = <String, Object?>{
        for (final e in entries.entries)
          e.key: {
            'type': e.value is int
                ? 'int'
                : e.value is List
                ? 'stringList'
                : 'string',
            'value': e.value,
          },
      };
      final sortedKeys = typed.keys.toList()..sort();
      final canonical = jsonEncode({
        'entries': {for (final k in sortedKeys) k: typed[k]},
        'downloads': <Object?>[],
      });
      return jsonEncode({
        'format': 'isghaa-backup',
        'version': 1,
        'exportedAt': '2026-01-01T00:00:00.000Z',
        'entries': typed,
        'downloads': <Object?>[],
        'checksum': crc32Hex(canonical),
      });
    }

    test('عائلة دلاليًا تالفة داخل نسخة سليمة البصمة تُرفض كلها', () {
      final backup = legacyBackup({
        'isghaa.family.v1': j({
          'v': 1,
          'members': [
            {
              'id': 'a',
              'name': 'عضو',
              'role': 'child',
              'progress': {
                'memorizedAyahs': 999999,
                'wirdTargetAyahs': 0,
                'wirdDoneAyahs': 0,
                'points': 0,
              },
            },
          ],
        }),
        'isghaa.language.v1': 'ar',
      });
      expect(
        () => LocalBackupService().parse(backup),
        throwsA(isA<BackupException>()),
      );
    });

    test('متطوعون مخالفون للثوابت داخل نسخة تُرفض', () {
      final backup = legacyBackup({
        'isghaa.volunteers.v1': j({
          'v': 1,
          'sheikhs': <Object?>[],
          'sessions': <Object?>[],
          'bookings': [
            {
              'id': 'b1',
              'sessionId': 'missing',
              'participantId': 'p1',
              'displayName': 'مشارك',
              'isMinor': false,
              'guardianPresent': false,
              'recordingConsent': false,
              'muted': false,
              'bookedAt': '2026-01-01T00:00:00.000',
              'seq': 1,
              'status': 'confirmed',
            },
          ],
          'bans': <Object?>[],
          'reports': <Object?>[],
          'moderationLog': <Object?>[],
          'nextSeq': 2,
        }),
      });
      expect(
        () => LocalBackupService().parse(backup),
        throwsA(isA<BackupException>()),
      );
    });

    test('عنصر واحد متضخم داخل نسخة يُرفض قبل الكتابة', () {
      final backup = legacyBackup({
        'isghaa.local_state.v1': j({
          'v': 1,
          'bookmarks': [for (var i = 0; i < 300000; i++) '1:1'],
        }),
      });
      expect(
        () => LocalBackupService().parse(backup),
        throwsA(isA<BackupException>()),
      );
    });

    test('خطة حفظ دلاليًا تالفة داخل نسخة تُرفض والسليمة تُقبل', () {
      final plan = HifzPlan.create(
        index: index,
        settings: HifzSettings(amountPerDay: 10),
        startDate: DateTime(2026),
      );
      final good = legacyBackup({'isghaa_hifz_plan': plan.encode()});
      expect(LocalBackupService().parse(good).entries, hasLength(1));

      // مقدار يومي مستحيل: HifzPlan.decode يرفض الخطة كلها، فقبوله
      // في النسخة كان يستبدل خطة سليمة ثم يفرّغها عند أول قراءة.
      final bad = jsonDecode(plan.encode()) as Map<String, dynamic>;
      (bad['settings'] as Map)['amountPerDay'] = 999999999;
      expect(HifzPlan.decode(index, j(bad)), isNull);
      expect(
        () => LocalBackupService().parse(
          legacyBackup({'isghaa_hifz_plan': j(bad)}),
        ),
        throwsA(isA<BackupException>()),
      );
    });

    test('تصدير من جهاز فيه قيم تالفة ينتج نسخة قابلة للاستعادة', () async {
      SharedPreferences.setMockInitialValues({
        // JSON مقطوع بنوع نصي صحيح، وإزاحة هجرية خارج الحدود،
        // ولغة مجهولة: كلها كانت تدخل التصدير ثم ترفض الاستعادة
        // النسخة كلها، فلا يمكن استعادة حتى السليم منها.
        'isghaa.local_state.v1': '{"v":1,"bookmarks":[',
        'isghaa.hijri.offset_days.v1': 99,
        'isghaa.language.v1': 'xx',
        'isghaa.theme.v1': 'night',
      });
      final service = LocalBackupService();
      final exported = await service.exportJson(password: 'test-password-1');
      final parsed = await service.parseAsync(
        exported,
        password: 'test-password-1',
      );
      expect(parsed.entries.keys, ['isghaa.theme.v1']);
      expect(parsed.entries['isghaa.theme.v1'], 'night');
    });

    test('مخازن صارمة الإصدار بإصدار تالف داخل نسخة تُرفض كلها', () {
      // circles/stats/error_stats ترجع فارغة إن لم يكن v==1؛
      // قبولها كان يستبدل بيانات سليمة ثم يفرّغها عند أول قراءة.
      for (final entry in {
        'isghaa.circles.v1': '{"v":"x","circles":[]}',
        'isghaa.stats_log.v1': '{"entries":[]}',
        'isghaa.error_stats.v1': '{"v":0,"records":[],"sessions":[]}',
        'isghaa.circles.v1 ': '{"v":1,"circles":"oops"}',
      }.entries) {
        final key = entry.key.trim();
        expect(
          () => LocalBackupService().parse(legacyBackup({key: entry.value})),
          throwsA(isA<BackupException>()),
          reason: entry.value,
        );
      }
      // والسليم منها يُقبل.
      final good = legacyBackup({
        'isghaa.circles.v1': '{"v":1,"circles":[]}',
        'isghaa.stats_log.v1': '{"v":1,"entries":[]}',
        'isghaa.error_stats.v1': '{"v":1,"seq":0,"records":[],"sessions":[]}',
      });
      expect(LocalBackupService().parse(good).entries, hasLength(3));
    });

    test('نسخة فارغة تمامًا تُرفض ولا تمسح بيانات الجهاز', () {
      expect(
        () => LocalBackupService().parse(legacyBackup({})),
        throwsA(isA<BackupException>()),
      );
    });

    test('موقع جهاز دقيق داخل نسخة يُقرَّب قبل الكتابة والتصدير', () async {
      final precise = j({
        'v': 1,
        'latitude': 30.0444201,
        'longitude': 31.2357119,
        'source': 'device',
        'labelArabic': 'موقعي الحالي',
      });
      final parsed = LocalBackupService().parse(
        legacyBackup({'isghaa.location_choice.v1': precise}),
      );
      final stored = parsed.entries['isghaa.location_choice.v1'] as String;
      expect(stored, isNot(contains('30.0444201')));
      expect(LocationChoice.decode(stored)!.latitude, 30.044);

      SharedPreferences.setMockInitialValues({
        'isghaa.location_choice.v1': precise,
      });
      final service = LocalBackupService();
      final exported = await service.exportJson(password: 'test-password-1');
      final reparsed = await service.parseAsync(
        exported,
        password: 'test-password-1',
      );
      expect(
        reparsed.entries['isghaa.location_choice.v1'],
        isNot(contains('31.2357119')),
      );
    });

    test('تصدير بلا أي بيانات صالحة يفشل بدل نسخة فارغة ميتة', () async {
      SharedPreferences.setMockInitialValues({
        'isghaa.circles.v1': '{"v":"x","circles":[]}',
      });
      await expectLater(
        LocalBackupService().exportJson(password: 'test-password-1'),
        throwsA(isA<BackupException>()),
      );
    });

    test('مفضلة درج في نسخة: سليمة تُطبَّع وغريبة تُرفض كلها', () {
      // غير مرتبة لكن معروفة وبلا تكرار: تُقبل مرتبة.
      final good = LocalBackupService().parse(
        legacyBackup({
          'isghaa.drawer_favorites.v1': ['zakat', 'hadith'],
          'isghaa.language.v1': 'ar',
        }),
      );
      expect(good.entries['isghaa.drawer_favorites.v1'], ['hadith', 'zakat']);
      // فارغة صراحة حالة شرعية.
      final empty = LocalBackupService().parse(
        legacyBackup({'isghaa.drawer_favorites.v1': <String>[]}),
      );
      expect(empty.entries['isghaa.drawer_favorites.v1'], isEmpty);

      // أي قيمة غريبة ترفض الملف كله قبل أي كتابة: معرف مجهول،
      // تكرار، عنصر غير نصي، معرف مفرط الطول، وعدد فوق المعروف.
      for (final bad in <Object?>[
        ['hadith', 'injected-section'],
        ['hadith', 'hadith'],
        ['hadith', 7],
        ['x' * 64],
        [for (var i = 0; i < 21; i++) 'hadith'],
        'hadith',
      ]) {
        expect(
          () => LocalBackupService().parse(
            legacyBackup({
              'isghaa.drawer_favorites.v1': bad,
              'isghaa.language.v1': 'ar',
            }),
          ),
          throwsA(isA<BackupException>()),
          reason: '$bad',
        );
      }
      // نوع معلن خاطئ لقائمة سليمة يُرفض أيضًا.
      final wrongType = jsonDecode(
        legacyBackup({
          'isghaa.drawer_favorites.v1': ['hadith'],
        }),
      ) as Map<String, dynamic>;
      ((wrongType['entries']
                  as Map<String, dynamic>)['isghaa.drawer_favorites.v1']
              as Map<String, dynamic>)['type'] =
          'string';
      expect(
        () => LocalBackupService().parse(jsonEncode(wrongType)),
        throwsA(isA<BackupException>()),
      );
    });

    test('نسخة قديمة سليمة دلاليًا تُقبل للترحيل', () {
      final backup = legacyBackup({
        'isghaa.local_state.v1':
            '{"v":1,"lastPosition":{"surah":2,"ayah":255},'
            '"bookmarks":["2:255"],"memorized":[]}',
        'isghaa.language.v1': 'ar',
      });
      final parsed = LocalBackupService().parse(backup);
      expect(parsed.legacyPlaintext, isTrue);
      expect(parsed.entries, hasLength(2));
    });
  });
}
