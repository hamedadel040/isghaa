// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة متخصص عبادة/معرفة/مجمع (ab): عيوب وُجدت وأُصلحت،
/// كل اختبار يثبت سلوكًا كان مكسورًا قبلها:
/// - تحليل الأذكار كان يقبل بيانات بلا إسناد مصدر (شرط CC BY)
///   وبمعرفات فئات/أذكار مكررة داخل الفئة ونصوص فارغة وتكرار
///   كسري يُقتطع صامتًا، خلاف أخواته (حديث/معرفة/تفسير/تجويد).
/// - مرجع آية التجويد (مثال/تمرين) كان يُفحص من الأسفل فقط،
///   فآية 9999 في سورة قصيرة تمرّ ثم تنهار بطاقة المثال عند
///   فهرسة verses[ayah - 1] مباشرة.
/// - محلّل الإحداثيات اليدوية كان يحذف حرف الاتجاه من أي موضع
///   («3N0» تصير 30) ويقبل الترميز العلمي («3e1» تصير 30)،
///   فيحوّل إدخالًا ملتبسًا إلى موقع آخر بصمت.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/adhkar.dart';
import 'package:muaalem_app/location.dart';
import 'package:muaalem_app/tajweed.dart';

void main() {
  group('تحليل الأذكار يتحقق كأخواته', () {
    Map<String, dynamic> validData() => {
      'source': {'attribution': 'OpenDua (CC BY 4.0)'},
      'categories': [
        {
          'id': 'morning',
          'title': 'أذكار الصباح',
          'items': [
            {'id': 'dua-1', 'text': 'ذكر', 'repeat': 3},
          ],
        },
      ],
    };

    String encode(Map<String, dynamic> data) => jsonEncode(data);

    test('البيانات السليمة والـasset الحقيقي يمران', () {
      expect(AdhkarData.parse(encode(validData())).categories, hasLength(1));
      final real = AdhkarData.parse(File(adhkarAssetPath).readAsStringSync());
      expect(real.categories, isNotEmpty);
      expect(real.attribution, isNotEmpty);
    });

    test('بلا إسناد مصدر لا تُعرض أذكار (شرط ترخيص CC BY)', () {
      final noSource = validData()..remove('source');
      expect(() => AdhkarData.parse(encode(noSource)), throwsFormatException);
      final blankAttribution = validData();
      (blankAttribution['source'] as Map)['attribution'] = '  ';
      expect(
        () => AdhkarData.parse(encode(blankAttribution)),
        throwsFormatException,
      );
    });

    test('معرف فئة مكرر أو فئة فارغة أو بلا عنوان تُرفض', () {
      final duplicate = validData();
      (duplicate['categories'] as List).add({
        'id': 'morning',
        'title': 'مكررة',
        'items': [
          {'id': 'dua-2', 'text': 'ذكر', 'repeat': 1},
        ],
      });
      expect(() => AdhkarData.parse(encode(duplicate)), throwsFormatException);

      final empty = validData();
      ((empty['categories'] as List).first as Map)['items'] = const [];
      expect(() => AdhkarData.parse(encode(empty)), throwsFormatException);

      final noCategories = validData()..['categories'] = const [];
      expect(
        () => AdhkarData.parse(encode(noCategories)),
        throwsFormatException,
      );
    });

    test('معرف ذكر مكرر داخل الفئة ونص فارغ وتكرار كسري تُرفض', () {
      final duplicateItem = validData();
      (((duplicateItem['categories'] as List).first as Map)['items'] as List)
          .add({'id': 'dua-1', 'text': 'ذكر آخر', 'repeat': 1});
      expect(
        () => AdhkarData.parse(encode(duplicateItem)),
        throwsFormatException,
      );

      final blankText = validData();
      ((((blankText['categories'] as List).first as Map)['items'] as List).first
              as Map)['text'] =
          '   ';
      expect(() => AdhkarData.parse(encode(blankText)), throwsFormatException);

      // تكرار 2.9 كان يُقتطع إلى 2 صامتًا فيتغير العدد المنشور.
      final fractional = validData();
      ((((fractional['categories'] as List).first as Map)['items'] as List)
                  .first
              as Map)['repeat'] =
          2.9;
      expect(() => AdhkarData.parse(encode(fractional)), throwsFormatException);

      final zeroRepeat = validData();
      ((((zeroRepeat['categories'] as List).first as Map)['items'] as List)
                  .first
              as Map)['repeat'] =
          0;
      expect(() => AdhkarData.parse(encode(zeroRepeat)), throwsFormatException);
    });

    test('أنواع شاذة ترمي FormatException لا TypeError', () {
      expect(() => AdhkarData.parse('[]'), throwsFormatException);
      expect(
        () => AdhkarData.parse('{"source":{},"categories":"x"}'),
        throwsFormatException,
      );
      final badItem = validData();
      ((badItem['categories'] as List).first as Map)['items'] = ['x'];
      expect(() => AdhkarData.parse(encode(badItem)), throwsFormatException);
    });
  });

  group('مرجع آية التجويد داخل حدود سورتها', () {
    test('مثال بآية خارج السورة يُرفض عند التحليل لا ينهار عند العرض', () {
      expect(
        () => TajweedExample.fromJson({
          'surah': 112, // الإخلاص: 4 آيات بعدّ حفص
          'ayah': 9999,
          'focus': 'موضع',
          'note': 'شرح',
        }),
        throwsFormatException,
      );
      // آخر آية في السورة تمرّ.
      final ok = TajweedExample.fromJson({
        'surah': 112,
        'ayah': 4,
        'focus': 'موضع',
        'note': 'شرح',
      });
      expect(ok.ayah, 4);
    });

    test('تمرين بآية خارج السورة يُرفض عند التحليل', () {
      expect(
        () => TajweedExercise.fromJson({
          'id': 'ex-1',
          'kind': 'identifyRule',
          'question': 'سؤال',
          'surah': 108, // الكوثر: 3 آيات
          'ayah': 4,
          'focus': 'موضع',
          'choices': ['أ', 'ب'],
          'correctIndex': 0,
          'explanation': 'تعليل',
          'errorType': 'nun_izhar',
        }),
        throwsFormatException,
      );
    });

    test('أنواع شاذة في التمرين ترمي FormatException لا TypeError', () {
      expect(
        () => TajweedExercise.fromJson({
          'id': 'ex-1',
          'kind': 'identifyRule',
          'question': 'سؤال',
          'surah': 1,
          'ayah': 1,
          'focus': 'موضع',
          'choices': 'ليست قائمة',
          'correctIndex': 0,
          'explanation': 'تعليل',
          'errorType': 'nun_izhar',
        }),
        throwsFormatException,
      );
      expect(
        () => TajweedExercise.fromJson({
          'id': 'ex-1',
          'kind': 7,
          'question': 'سؤال',
          'surah': 1,
          'ayah': 1,
          'focus': 'موضع',
          'choices': ['أ', 'ب'],
          'correctIndex': 'صفر',
          'explanation': 'تعليل',
          'errorType': 9,
        }),
        throwsFormatException,
      );
    });
  });

  group('الإحداثيات اليدوية لا تُحوَّل بصمت', () {
    test('حرف اتجاه داخل الرقم أو مكرر يُرفض برسالة لا موقع آخر', () {
      expect(parseManualCoordinates('3N0', '31').isValid, isFalse);
      expect(parseManualCoordinates('30NN', '31').isValid, isFalse);
      expect(parseManualCoordinates('30', '3E1').isValid, isFalse);
      expect(parseManualCoordinates('30', '31EW').isValid, isFalse);
    });

    test('الترميز العلمي والمسافات الداخلية لا تُخمَّن', () {
      expect(parseManualCoordinates('3e1', '31').isValid, isFalse);
      expect(parseManualCoordinates('30', '3.1e1').isValid, isFalse);
      expect(parseManualCoordinates('3 0', '31').isValid, isFalse);
      expect(parseManualCoordinates('3°0', '31').isValid, isFalse);
    });

    test('الصيغ المشروعة تبقى: حرف طرفي ودرجة وفاصلة عربية', () {
      final a = parseManualCoordinates('33.86° S', '151.21E');
      expect(a.isValid, isTrue);
      expect(a.coordinates!.latitude, closeTo(-33.86, 1e-9));
      expect(a.coordinates!.longitude, closeTo(151.21, 1e-9));

      final b = parseManualCoordinates('N 30.0444', '٣١٫٢٣٥٧');
      expect(b.isValid, isTrue);
      expect(b.coordinates!.latitude, closeTo(30.0444, 1e-9));
      expect(b.coordinates!.longitude, closeTo(31.2357, 1e-9));

      final c = parseManualCoordinates('-33.86', '-151.21');
      expect(c.isValid, isTrue);
      expect(c.coordinates!.latitude, closeTo(-33.86, 1e-9));
    });
  });
}
