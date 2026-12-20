// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة متخصص عبادة/معرفة/مجمع (ac): عيوب وُجدت وأُصلحت،
/// كل اختبار يثبت سلوكًا كان مكسورًا قبلها، ببيانات اصطناعية
/// فقط — لا نصوص دينية ولا درجات حديث من عندنا:
/// - تحليل الحديث كان يرمي TypeError من cast على الأنواع
///   الشاذة خلاف عقد FormatException في أخواته، ومصنعا
///   الأذكار العامان كانا بابًا خلفيًا يقبلان نصًا فارغًا
///   ويقتطعان تكرارًا كسريًا صامتًا.
/// - موقع محفوظ بمعرّف مدينة وإحداثيات أخرى كان يعرض اسم
///   المدينة فوق مواقيت غيرها، وموقع جهاز بمعرّف مدينة قديم
///   كان يُسمّى باسمها بالإنجليزية/الإندونيسية.
/// - مولّد الاختبارات كان ينهار باختيار من قائمة فارغة عند
///   بيانات ضيقة (كل السور أطول من سقف المستوى أو لا أذكار).
/// - تقدم تجويد مستعاد كان يقبل إصدارًا مجهولًا وتركيبات
///   مستحيلة (إتمام بلا محاولة) تضخّم عدّاد الإتمام.
/// - صف الصلاة القادمة كان مميزًا بصريًا فقط لقارئ الشاشة،
///   وبحث المعرفة كان يمسح نصوصًا ضخمة عند كل ضغطة.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/hadith.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/knowledge.dart';
import 'package:muaalem_app/knowledge_page.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/prayer_times.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/quiz.dart';
import 'package:muaalem_app/tajweed.dart';

void main() {
  group('تحليل الحديث والأذكار: FormatException لا TypeError', () {
    test('حديث بأنواع شاذة في الجذر والفئة والمدخل يُرفض بعقده', () {
      expect(() => HadithData.parse('[]'), throwsFormatException);
      expect(() => HadithData.parse('"نص"'), throwsFormatException);
      final badCategory = jsonEncode({
        'source': {
          'name': 'Synthetic',
          'url': 'https://example.invalid/h',
          'license': 'Synthetic',
          'attribution': 'Synthetic https://example.invalid/h',
        },
        'categories': ['ليست كائنًا'],
      });
      expect(() => HadithData.parse(badCategory), throwsFormatException);
      final badItem = jsonEncode({
        'source': {
          'name': 'Synthetic',
          'url': 'https://example.invalid/h',
          'license': 'Synthetic',
          'attribution': 'Synthetic https://example.invalid/h',
        },
        'categories': [
          {
            'id': 'a',
            'title': 'مجموعة تجريبية',
            'items': ['ليس كائنًا'],
          },
        ],
      });
      expect(() => HadithData.parse(badItem), throwsFormatException);
    });

    test('مصنعا الأذكار بنفس صرامة المحلّل', () {
      // تكرار كسري كان يُقتطع إلى 2 صامتًا.
      expect(
        () => Dhikr.fromJson({'id': 'd1', 'text': 'ذكر تجريبي', 'repeat': 2.9}),
        throwsFormatException,
      );
      expect(
        () => Dhikr.fromJson({'id': 'd1', 'text': '   ', 'repeat': 3}),
        throwsFormatException,
      );
      expect(
        () => Dhikr.fromJson({'id': 'd1', 'text': 'ذكر تجريبي', 'repeat': 0}),
        throwsFormatException,
      );
      expect(
        () => Dhikr.fromJson({'id': 7, 'text': 'ذكر تجريبي', 'repeat': 3}),
        throwsFormatException,
      );
      final ok = Dhikr.fromJson({
        'id': 'd1',
        'text': 'ذكر تجريبي',
        'repeat': 3,
      });
      expect(ok.repeat, 3);

      expect(
        () => AdhkarCategory.fromJson({
          'id': 'c1',
          'title': 'فئة تجريبية',
          'items': const [],
        }),
        throwsFormatException,
      );
      expect(
        () => AdhkarCategory.fromJson({
          'id': 'c1',
          'title': 'فئة تجريبية',
          'items': [
            {'id': 'd1', 'text': 'ذكر تجريبي', 'repeat': 1},
            {'id': 'd1', 'text': 'ذكر تجريبي آخر', 'repeat': 1},
          ],
        }),
        throwsFormatException,
      );
      expect(
        () => AdhkarCategory.fromJson({
          'id': 'c1',
          'title': 'فئة تجريبية',
          'items': ['ليس كائنًا'],
        }),
        throwsFormatException,
      );
    });
  });

  group('الموقع المحفوظ: الاسم والإحداثيات من مدينة واحدة', () {
    test('معرّف مدينة بإحداثيات أخرى تُفرض إحداثيات المدينة واسمها', () {
      final restored = LocationChoice.decode(
        jsonEncode({
          'v': 1,
          'latitude': 51.5074,
          'longitude': -0.1278,
          'source': 'city',
          'labelArabic': 'مدينة أخرى',
          'cityId': 'cairo',
        }),
      );
      expect(restored, isNotNull);
      final cairo = knownCityById('cairo')!;
      expect(restored!.latitude, cairo.coordinates.latitude);
      expect(restored.longitude, cairo.coordinates.longitude);
      expect(restored.labelArabic, cairo.arabicName);
    });

    test('مدينة مجهولة تُرفض، وموقع جهاز لا يحتفظ بمعرّف مدينة', () {
      expect(
        LocationChoice.decode(
          jsonEncode({
            'v': 1,
            'latitude': 30.0444,
            'longitude': 31.2357,
            'source': 'city',
            'labelArabic': 'x',
            'cityId': 'no-such-city',
          }),
        ),
        isNull,
      );
      final device = LocationChoice.decode(
        jsonEncode({
          'v': 1,
          'latitude': 51.5074,
          'longitude': -0.1278,
          'source': 'device',
          'labelArabic': 'موقعي الحالي',
          'cityId': 'cairo',
        }),
      );
      expect(device, isNotNull);
      expect(device!.cityId, isNull);
      expect(
        device.displayLabelForLanguage(AppLanguage.en),
        'My current location',
      );
      expect(
        device.displayLabelForLanguage(AppLanguage.id),
        'Lokasi saya saat ini',
      );
    });
  });

  group('مولّد الاختبارات ببيانات ضيقة لا ينهار', () {
    test('كل السور أطول من سقف السهل ولا أذكار: لا أسئلة ولا انهيار', () {
      final mini = QuranData.parse(
        jsonEncode({
          'surahs': [
            for (var n = 1; n <= 2; n++)
              {
                'n': n,
                'name': 'تجريبية $n',
                'tname': 'Synthetic $n',
                'ename': 'Synthetic $n',
                'type': 'Meccan',
                'order': n,
                'verses': [
                  for (var v = 1; v <= 60; v++)
                    'كلمات تجريبية فريدة للسورة $n والموضع $v هنا تمامًا',
                ],
              },
          ],
          'juzStarts': [
            [1, 1],
          ],
          'pageStarts': [
            [1, 1],
          ],
        }),
      );
      final questions = QuizGenerator(
        quran: mini,
        adhkar: const AdhkarData(categories: []),
        seed: 7,
      ).generate(count: 10, difficulty: QuizDifficulty.easy);
      expect(questions, isEmpty);
    });
  });

  group('تقدم التجويد المستعاد متسق ومُصدَّر', () {
    test('إصدار مجهول لا يُقرأ، والمستحيل يُسقط وحده', () {
      expect(
        TajweedProgress.decode(
          '{"v":2,"lessons":{"a":{"completed":true,"bestCorrect":1,'
          '"bestTotal":2,"attempts":1}}}',
        ).lessons,
        isEmpty,
      );
      final restored = TajweedProgress.decode(
        jsonEncode({
          'v': 1,
          'lessons': {
            'good': {
              'completed': true,
              'bestCorrect': 3,
              'bestTotal': 4,
              'attempts': 1,
            },
            // إتمام بلا محاولة واحدة: يضخّم عدّاد الإتمام.
            'fake-done': {
              'completed': true,
              'bestCorrect': 0,
              'bestTotal': 0,
              'attempts': 0,
            },
            // محاولة بلا إتمام مستحيلة من recordAttempt.
            'fake-attempt': {
              'completed': false,
              'bestCorrect': 2,
              'bestTotal': 4,
              'attempts': 1,
            },
          },
        }),
      );
      expect(restored.lessons.keys, ['good']);
      expect(restored.isCompleted('good'), isTrue);
    });
  });

  group('واجهة ووصولية', () {
    testWidgets('صف الصلاة القادمة له تسمية دلالية صريحة', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrayerTimesCard(
              latitude: 30.0444,
              longitude: 31.2357,
              timezoneOffsetHours: 2,
              locationName: 'القاهرة',
              clock: () => DateTime(2026, 12, 20, 10),
            ),
          ),
        ),
      );
      await tester.pump();
      // بانر «القادمة» وصفّها في القائمة: تسميتان لا واحدة.
      expect(find.bySemanticsLabel(RegExp(r'^القادمة:')), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('بحث المعرفة مؤجل لا عند كل ضغطة', (tester) async {
      final data = KnowledgeData.parse(
        jsonEncode({
          'sections': [
            {
              'id': 'a',
              'title': 'قسم تجريبي',
              'status': 'available',
              'attribution': 'Synthetic attribution',
              'items': [
                {'id': 'a-1', 'title': 'مدخل المدرسة', 'text': 'نص تجريبي'},
              ],
            },
          ],
        }),
      );
      await tester.pumpWidget(
        MaterialApp(home: KnowledgePage(dataLoader: () async => data)),
      );
      await tester.pumpAndSettle();
      expect(find.text('قسم تجريبي'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'المدرسه');
      await tester.pump();
      // قبل انقضاء التأجيل لم يُجرَ البحث بعد.
      expect(find.text('قسم تجريبي'), findsOneWidget);
      expect(find.text('مدخل المدرسة'), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('مدخل المدرسة'), findsOneWidget);
      expect(find.text('قسم تجريبي'), findsNothing);
    });
  });
}
