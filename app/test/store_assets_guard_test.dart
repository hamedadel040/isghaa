// SPDX-License-Identifier: AGPL-3.0-or-later
/// حارس أصول المتجر: نصوص `docs/store-listing.md` ومواصفات
/// اللقطات وخريطة إقرارات الخصوصية تبقى صادقة مقابل حدود
/// الإصدار الحالي (لا خدمة تصحيح إنتاجية، تصحيح حفص فقط عند
/// التفعيل، صوت قرّاء غير مرخّص)، وبلا آيات تسويقية، و«مفتوح
/// المصدر» في ملحق المطورين فقط لا في نص المستخدم، وحقول
/// المتجر ضمن حدودها. أي انحراف = فشل هنا قبل أي تقديم.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw StateError('ملف أصول متجر مفقود: $path');
  }
  return file.readAsStringSync();
}

/// قسم من ملف بين عنوانين (شاملًا عنوان البداية).
String _section(String text, String start, String end) {
  final from = text.indexOf(start);
  if (from < 0) throw StateError('عنوان قسم مفقود: $start');
  final to = text.indexOf(end, from + start.length);
  if (to <= from) throw StateError('نهاية قسم مفقودة: $end');
  return text.substring(from, to);
}

void main() {
  final listing = _read('../docs/store-listing.md');
  final screenshots = _read('../docs/store/screenshots-spec.md');
  final dataSafety = _read('../docs/store/data-safety.md');
  final privacy = _read('docs/privacy-policy.md');

  // نص المستخدم في النسخة أ: من بدايتها حتى النسخة ب المقفلة.
  final variantA = _section(listing, '## النسخة أ', '## النسخة ب');
  final devAppendix = listing.substring(
    listing.indexOf('## ملحق للمطورين فقط'),
  );

  test('النسخة أ صادقة: لا تصحيح مفعّل، حفص فقط، قرّاء غير مرخّصين', () {
    expect(
      variantA,
      contains('خدمة تصحيح التلاوة بالذكاء الاصطناعي غير مفعّلة بعد'),
    );
    expect(variantA, contains('لرواية حفص عن عاصم فقط'));
    expect(variantA, contains('تراخيصها لم تكتمل بعد'));
    expect(variantA, contains('not enabled yet'));
    expect(variantA, contains('Hafs'));
    // لا عنوان/وصف قصير يدّعي تصحيحًا في النسخة الحالية.
    final fieldsAr = _section(variantA, '### العربية', '**الوصف الكامل');
    expect(fieldsAr, isNot(contains('تصحيح التلاوة')));
    expect(fieldsAr, isNot(contains('ذكاء اصطناعي لرواية')));
  });

  test('«مفتوح المصدر» للمطورين فقط لا في نص مستخدم المتجر', () {
    expect(variantA, isNot(contains('مفتوح المصدر')));
    expect(variantA.toLowerCase(), isNot(contains('open source')));
    expect(variantA, contains('مجاني بالكامل، بلا'));
    expect(devAppendix, contains('مفتوح المصدر'));
    expect(devAppendix, contains('لا يُلصق في صفحة المتجر'));
  });

  test('لا ادعاءات محظورة ولا آيات تسويقية في النسخة أ', () {
    for (final banned in [
      'دقة ٩٥',
      'بديل الشيخ',
      'احصل على إجازة',
      'معتمد شرعيًا',
      'مراجَع شرعيًا',
      'ملايين المستخدمين',
      'كبار القراء',
      'جلسات مباشرة مع مشايخ',
      'آلاف الفتاوى',
      'خصوصية ١٠٠٪',
      'مجاني للأبد',
      '®',
    ]) {
      expect(variantA, isNot(contains(banned)), reason: 'ادعاء محظور: $banned');
    }
    expect(listing, contains('لا آيات في التسويق'));
    expect(screenshots, contains('لا آيات في التسويق'));
  });

  test('حقول النسخة أ ضمن حدود المتجرين ووصفها الكامل تحت 4000', () {
    // العناوين والأوصاف القصيرة مكتوبة في الملف مع عدّها؛ نعيد
    // عدّ النصوص نفسها هنا حتى لا يصدّق الملف نفسه بنفسه.
    const fields = <String, int>{
      'إصغاء: حفظ القرآن الكريم': 30,
      'مصحف وحفظ ومراجعة وأذكار ومواقيت صلاة. مجاني بالكامل، بلا إعلانات.': 80,
      'حفظ القرآن ومراجعته': 30,
      'قرآن,حفظ,تسميع,تلاوة,تجويد,مصحف,أذكار,مواقيت الصلاة,قبلة,تفسير,متشابهات':
          100,
      'Isghaa: Quran Memorization': 30,
      'Mushaf, memorization and review plans, adhkar, prayer times. Free, no ads.':
          80,
      'Memorize & review the Quran': 30,
      'quran,memorization,hifz,recitation,tajweed,mushaf,adhkar,prayer times,qibla,tafsir':
          100,
    };
    fields.forEach((text, limit) {
      expect(listing, contains(text), reason: 'حقل متجر مفقود: $text');
      expect(text.runes.length, lessThanOrEqualTo(limit), reason: text);
    });
    final fullAr = _section(
      variantA,
      '**الوصف الكامل — العربية (النسخة أ)**',
      '### English',
    );
    final fullEn = _section(
      variantA,
      '**Full description — English (Variant A)**',
      '---',
    );
    expect(fullAr.runes.length, lessThan(4000));
    expect(fullEn.runes.length, lessThan(4000));
  });

  test('مواصفات اللقطات كاملة الأبعاد وقواعد المحتوى', () {
    for (final spec in [
      '512×512',
      '1024×500',
      '1080×1920',
      '1320×2868',
      '2064×2752',
      'بلا ألفا',
      'بيانات تجريبية آمنة',
      'من البناء الفعلي',
    ]) {
      expect(screenshots, contains(spec), reason: 'مواصفة لقطات: $spec');
    }
    expect(screenshots, contains('لا تعليق ولا'));
    expect(screenshots, contains('صوت قرّاء'));
  });

  test('خريطة إقرارات الخصوصية مربوطة بإعداد البناء والكود', () {
    expect(dataSafety, contains('Data safety'));
    expect(dataSafety, contains('App Privacy'));
    expect(dataSafety, contains('ISGHAA_API_BASE_URL'));
    expect(dataSafety, contains('isghaa.vercel.app/packs'));
    expect(dataSafety, contains('LicenseStatus.unverified'));
    // تنزيل الحزم مفعّل اختياريًا: لا إقرار «لا بيانات» معه.
    expect(dataSafety, contains('لا تُختار'));
  });

  test('سياسة الخصوصية مطابقة للكود في النقاط المصححة', () {
    // الاستعادة/الحذف: تنفيذ إنتاجي خامل بلا إعداد بناء + PKCE.
    expect(privacy, contains('account_recovery_client.dart'));
    expect(privacy, contains('isghaa.password_reset_pkce.v1'));
    expect(privacy, isNot(contains('منفذ غير مفعّل في هذا')));
    expect(privacy, isNot(contains('port\nthat is not enabled')));
    // حزم المحتوى: تنزيل اختياري مفعّل، لا «غير مفعّل».
    expect(privacy, isNot(contains('التنزيل غير مفعّل حاليًا')));
    expect(privacy, isNot(contains('downloading is not')));
    // خادم التجربة debug أو نسخة تجربة صريحة فقط في النسختين
    // (بوابة trial_gate.dart)، لا debug وحده.
    expect(privacy, contains('في بناء debug أو نسخة تجربة صريحة فقط'));
    expect(
      privacy,
      contains('In a debug build or an explicit trial build only'),
    );
  });
}
