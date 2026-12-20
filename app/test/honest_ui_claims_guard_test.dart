// SPDX-License-Identifier: AGPL-3.0-or-later
/// حارس عبارات الواجهة الصادقة: العبارات المبالغة الموثقة في
/// `files/shariah-review-pack-2026-12-19.md` §12 (عنوان درج القراء
/// والتنزيل الاختياري رغم تعطيل الصوت، «جلسات مع شيوخ متطوعين» رغم
/// المحلية فقط، «الشيخ موثق» و«كل درس مراجع قبل النشر» و«سجل درسًا
/// كشيخ معتمد» و«أسئلة من بنك موثق») لا تعود إلى واجهة بأي لغة
/// (عربي/إنجليزي/إندونيسي) ما دام الواقع: لا اعتماد شرعي موثق،
/// لا صوت قراء مرخّص، لا بث مباشر، لا دروس منشورة، لا بنك أسئلة
/// معتمد، والفتاوى مؤجلة. البدائل الصادقة (قيد بناء/غير مفعّل بعد)
/// مثبتة هنا، والأزرار بلا فعل حقيقي معطّلة لا صامتة.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/i18n.dart';

void main() {
  final libFiles = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();
  final libText = {for (final f in libFiles) f.path: f.readAsStringSync()};
  final allLib = libText.values.join('\n');

  test('العبارات المبالغة الموثقة غائبة من كل lib باللغات الثلاث', () {
    const forbidden = [
      // عربي — الموثقة في حزمة المراجعة الشرعية §12 وما يماثلها.
      'الشيخ موثق، والمشاركة',
      'كل درس مراجع قبل النشر، ومصنف وقابل للتنزيل',
      'سجل درسًا جديدًا كشيخ معتمد',
      'أسئلة مراجعة من بنك موثق',
      'جلسات مع شيوخ متطوعين',
      'العفاسي والحصري والمنشاوي، تنزيل اختياري',
      'فتاوى موثقة',
      'مجاز وموثق الهوية',
      'دروس شيوخ مراجعة ومصنفة وقابلة للتنزيل',
      'شيخ يبدأ لايف',
      'كل سؤال له مصدر ومراجعة شرعية',
      'المعلم المباشر',
      'غير منزّلة — التنزيل اختياري للاستخدام دون اتصال',
      'البث هو الافتراضي والتنزيل اختياري، لكن',
      // إنجليزي.
      'Sessions with volunteer sheikhs',
      'optional downloads',
      'The sheikh is verified, and participation',
      'Every lesson is reviewed before publishing, categorized',
      'Record a new lesson as an accredited sheikh',
      'Review questions from a verified bank',
      'Verified fatwas',
      'Live teacher',
      'Certified and identity-verified',
      // إندونيسي.
      'Sesi dengan para syaikh sukarelawan',
      'unduhan opsional',
      'Syaikh terverifikasi, dan keikutsertaan',
      'Setiap pelajaran ditinjau sebelum diterbitkan, terkategori',
      'Soal ulangan dari bank terverifikasi',
      'Fatwa terverifikasi',
      'Guru langsung',
      'Bersanad dan identitas terverifikasi',
    ];
    for (final phrase in forbidden) {
      expect(allLib, isNot(contains(phrase)), reason: phrase);
    }
  });

  test('عناوين الدرج صادقة باللغات الثلاث: محلي/غير مفعّل', () {
    expect(AppStrings.ar.drawerLiveTeacherTitle, 'المعلم والمتطوعون');
    expect(AppStrings.en.drawerLiveTeacherTitle, 'Teacher and volunteers');
    expect(AppStrings.id.drawerLiveTeacherTitle, 'Guru dan sukarelawan');
    for (final s in [AppStrings.ar, AppStrings.en, AppStrings.id]) {
      expect(s.drawerLiveTeacherSubtitle, contains('محلي'), reason: 'ar');
      break;
    }
    expect(AppStrings.en.drawerLiveTeacherSubtitle, contains('local'));
    expect(AppStrings.en.drawerLiveTeacherSubtitle, contains('no live'));
    expect(AppStrings.id.drawerLiveTeacherSubtitle, contains('lokal'));
    expect(AppStrings.id.drawerLiveTeacherSubtitle, contains('belum'));
    expect(AppStrings.ar.drawerRecitersSubtitle, contains('غير مفعّلة بعد'));
    expect(AppStrings.en.drawerRecitersSubtitle, contains('not enabled yet'));
    expect(AppStrings.id.drawerRecitersSubtitle, contains('belum diaktifkan'));
    // لا أسماء قراء في العنوان الفرعي ما دام الصوت معطّلًا.
    for (final s in [AppStrings.ar, AppStrings.en, AppStrings.id]) {
      expect(s.drawerRecitersSubtitle, isNot(contains('عفاسي')));
      expect(s.drawerRecitersSubtitle, isNot(contains('Alafasy')));
    }
  });

  test('بدائل قيد البناء موجودة ومترجمة إنجليزيًا وإندونيسيًا', () {
    const honestKeys = [
      'قيد البناء: لا بث مباشر ولا شيخ متصل بعد',
      'قيد البناء: لا دروس منشورة بعد',
      'لا شيخ معتمد متصل بعد',
      'تسجيل الدروس للشيوخ المعتمدين — غير مفعّل بعد',
      'إرسال الطلب غير مفعّل بعد',
      'روابط البث والتنزيل غير مفعّلة بعد: تُفعَّل فقط بعد التحقق من مصادر تسجيلات القراء وتراخيص البث والتنزيل. الأحجام المعروضة تقديرية لما بعد التفعيل (Opus ‏24kbps).',
      'غير متاحة بعد — لا بث ولا تنزيل قبل اكتمال التراخيص',
    ];
    for (final key in honestKeys) {
      expect(kEnglishUi[key], isNotNull, reason: key);
      expect(kIndonesianUi[key], isNotNull, reason: key);
      expect(kEnglishUi[key], isNot(key), reason: key);
      expect(kIndonesianUi[key], isNot(key), reason: key);
    }
  });

  test('لا دوريات ولا سباقات ولا أسئلة مخترعة في المسابقات', () {
    // صفحتا المسابقات/الاختبارات التجريبيتان حُذفتا: كانتا تعرضان
    // «دوري المستوى» و«سباق الجزء» وسؤالًا دينيًا مكتوبًا يدويًا
    // بلا مصدر محلي موثق. القسمان يفتحان QuizPage الحقيقية
    // المولّدة من المصحف والأذكار المحلية فقط.
    for (final banned in [
      'دوري المستوى',
      'سباق الجزء',
      'ما أول سورة نزلت',
      'تنافس في الخير',
    ]) {
      expect(allLib, isNot(contains(banned)), reason: banned);
    }
  });

  test('لا زر صامت بلا فعل في main: غير المفعّل معطّل صراحة', () {
    expect(libText['lib/main.dart'], isNot(contains('onPressed: () {}')));
  });

  test('قيود ثابتة في الواجهة: مجاني، حفص فقط، فتاوى مؤجلة', () {
    expect(AppStrings.ar.drawerAboutSubtitle, contains('مجاني بالكامل'));
    expect(AppStrings.ar.drawerAboutSubtitle, contains('بلا إعلانات'));
    expect(AppStrings.ar.drawerRiwayatSubtitle, contains('لحفص فقط'));
    expect(AppStrings.ar.drawerFatwaSubtitle, contains('مؤجل'));
    // «مفتوح المصدر» لا يظهر في نصوص واجهة الناس (للمطورين فقط).
    for (final s in [AppStrings.ar, AppStrings.en, AppStrings.id]) {
      for (final value in s.asMap.values) {
        expect(value, isNot(contains('مفتوح المصدر')));
        expect(value.toLowerCase(), isNot(contains('open source')));
        expect(value.toLowerCase(), isNot(contains('open-source')));
      }
    }
  });
}
