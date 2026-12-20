import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/legal.dart';

// مسودة الخصوصية/الشروط يجب أن تصف الكود الحالي بصدق: هذه
// الاختبارات تحرس التحفظات الجوهرية من الحذف أو الانزلاق لوعود
// مخترعة (حسابات، حذف تلقائي محلي، احتفاظ خادمي منعدم...).
void main() {
  String allAr(List<LegalSection> sections) =>
      sections.map((s) => '${s.titleAr}\n${s.bodyAr}').join('\n');
  String allEn(List<LegalSection> sections) =>
      sections.map((s) => '${s.titleEn}\n${s.bodyEn}').join('\n');
  String allId(List<LegalSection> sections) =>
      sections.map((s) => '${s.titleId}\n${s.bodyId}').join('\n');

  group('محتوى المسودة', () {
    test('كل قسم مكتمل باللغتين', () {
      for (final section in [...kPrivacySections, ...kTermsSections]) {
        expect(section.titleAr.trim(), isNotEmpty);
        expect(section.bodyAr.trim(), isNotEmpty);
        expect(section.titleEn.trim(), isNotEmpty);
        expect(section.bodyEn.trim(), isNotEmpty);
        expect(section.titleId.trim(), isNotEmpty);
        expect(section.bodyId.trim(), isNotEmpty);
      }
      expect(kPrivacySections.length, greaterThanOrEqualTo(10));
      expect(kTermsSections.length, greaterThanOrEqualTo(7));
    });

    test('الخصوصية تصرّح بالحدود الفعلية لا بوعود', () {
      final ar = allAr(kPrivacySections);
      final en = allEn(kPrivacySections);
      // مسودة ولا إنتاج بعد.
      expect(ar, contains('مسودة قبل الإطلاق'));
      expect(en, contains('pre-launch draft'));
      // حساب اختياري خامل والضيف كامل، ومزامنة تقدم بزر صريح فقط.
      expect(ar, contains('الاستخدام كامل كضيف على الجهاز دائمًا'));
      expect(ar, contains('خامل تمامًا ما لم'));
      expect(ar, contains('مزامنة التقدم بزر صريح فقط'));
      expect(ar, contains('لا مزامنة تلقائية أبدًا'));
      expect(ar, contains('جدولا الخطة/الإحصاءات غير مطبقين'));
      expect(ar, contains('خطة حفظك منقّاة من إشارات تسميع'));
      expect(ar, contains('إحصاءات نشاطك اليومية المجمّعة'));
      expect(ar, contains('ولا تُزامَن إعدادات التطبيق'));
      // عائلة خادم اختيارية بموافقة مسجلة، محلية لا تُرفع،
      // وجدول الموافقة غير مطبق حيًا فالمشاركة مرفوضة مغلقة.
      expect(ar, contains('عائلتك المحلية على'));
      expect(ar, contains('الجهاز لا تُرفع أبدًا'));
      expect(ar, contains('بموافقة صريحة مسجلة'));
      expect(ar, contains('جدول موافقة مشاركة'));
      expect(ar, contains('فترفض الواجهة'));
      expect(en, contains('local'));
      expect(en, contains('family on the device is never uploaded'));
      expect(en, contains('recorded explicit consent'));
      expect(en, contains('consent table is not'));
      expect(en, contains('plan/statistics tables are not applied'));
      expect(en, contains('stripped of AI tasmee signals'));
      expect(en, contains('Guest use on the device is always complete'));
      expect(en, contains('fully'));
      expect(en, contains('inactive unless the build is configured'));
      expect(en, contains('Progress sync is by explicit button only'));
      expect(en, contains('never automatic'));
      // التسجيل المحلي لا يُحذف تلقائيًا.
      expect(ar, contains('لا يُحذف تلقائيًا بعد التحليل'));
      expect(en, contains('not auto-deleted after analysis'));
      // احتفاظ ذاكرة الخادم مصرّح به.
      expect(ar, contains('في ذاكرة عملية الخادم'));
      expect(en, contains('server process memory'));
      // الموقع اختياري ولا يُرسل، والإشعارات محلية.
      expect(ar, contains('لا يُرسل الموقع لأي خادم'));
      expect(en, contains('does not send location to any server'));
      expect(ar, contains('اختيارات الإعداد الأول'));
      expect(en, contains('first-setup choices'));
      expect(ar, contains('سجلّ أسباب التذكيرات الهادئة'));
      expect(ar, contains('لا بحث صوتيًا في'));
      expect(en, contains('no voice '));
      expect(ar, contains('خوادم مقدّمها'));
      expect(ar, contains('بلا خادم دفع'));
      expect(en, contains('no push server'));
      // حدود حذف الكل والنسخة المشفرة وترحيل القديمة الصريحة.
      expect(ar, contains('XChaCha20-Poly1305'));
      expect(en, contains('XChaCha20-Poly1305'));
      expect(ar, contains('غير المشفّرة'));
      expect(en, contains('unencrypted'));
      // الحذف الشامل يشمل الصوت المستورد والدروس وحزم المحتوى،
      // وحزم المحتوى ومفتاح منع التكرار وIP حد المعدل مصرّح بها.
      expect(ar, contains('مجلدات التسجيلات والصوت المستورد'));
      expect(en, contains('imported-audio, local-lessons, and content-pack'));
      expect(ar, contains('حزم المحتوى الاختيارية'));
      expect(en, contains('content-pack downloads'));
      // تنزيل الحزم مفعّل وموثّق المضيف والتحقق وكشف IP.
      expect(ar, contains('isghaa.vercel.app/packs'));
      expect(en, contains('isghaa.vercel.app/packs'));
      expect(ar, contains('SHA-256'));
      expect(ar, contains('يكشف للمضيف عنوان IP'));
      expect(en, contains('reveals your IP address'));
      expect(ar, isNot(contains('لا خادم حزم بعد')));
      expect(en, isNot(contains('no pack server yet')));
      expect(ar, contains('Idempotency-Key'));
      expect(en, contains('Idempotency-Key'));
      expect(ar, contains('لحدّ معدل'));
      expect(en, contains('rate limiting'));
      // تدقيق 2026-12-20: تجديد جلسة تلقائي عند فتح الحساب،
      // حقول عائلة الخادم، النسختان التلقائيتان المحليتان،
      // spool الباك إند ومسح اليتامى المشروط، وحدود الجرد.
      final id = allId(kPrivacySections);
      expect(ar, contains('توكن التحديث وحده تلقائيًا عند فتح قسم'));
      expect(en, contains('send the refresh token alone'));
      expect(id, contains('mengirim token penyegaran saja'));
      expect(ar, contains('بصمة كود الدعوة'));
      expect(en, contains('invite-code fingerprint'));
      expect(id, contains('sidik jari kode undangan'));
      expect(ar, contains('نسخة أمان قبل الاسترجاع اليدوي'));
      expect(en, contains('pre-restore safety copy'));
      expect(id, contains('salinan pengaman sebelum pemulihan'));
      expect(ar, contains('مسح اليتامى عند الإقلاع التالي يعمل فقط'));
      expect(en, contains('orphan sweep at next startup runs only'));
      expect(id, contains('pembersihan berkas yatim'));
      expect(ar, contains('لا يُفحص حضوره الفعلي حاليًا'));
      expect(en, contains('does not currently check its actual presence'));
      expect(ar, isNot(contains('وكلها تظهر في جرد الخصوصية')));
      expect(en, isNot(contains('all are listed in the privacy inventory')));
      // لا ادعاءات كاذبة شائعة.
      expect(ar, isNot(contains('نحذف تسجيلك من جهازك تلقائيًا')));
      expect(en.toLowerCase(), isNot(contains('we never store anything')));
    });

    test('الشروط تصرّح بحدود الذكاء الاصطناعي والمجانية', () {
      final ar = allAr(kTermsSections);
      final en = allEn(kTermsSections);
      expect(ar, contains('ليس بديلًا عن شيخ'));
      expect(en, contains('not a substitute for a qualified'));
      expect(ar, contains('حفص فقط'));
      expect(en, contains('Hafs-only'));
      expect(ar, contains('AGPL-3.0-or-later'));
      expect(en, contains('AGPL-3.0-or-later'));
      expect(ar, contains('لا ضمان توفر'));
      expect(en, contains('No availability is guaranteed'));
      // لا ادعاء «لا حساب» مع عميل حساب اختياري خامل في الكود.
      expect(ar, isNot(contains('لأنه لا حساب ولا نسخة لدينا')));
      expect(en, isNot(contains('there is no account and no copy')));
      expect(ar, contains('في الاستخدام المحلي كضيف'));
      expect(en, contains('in local guest use'));
    });

    test('وثائق docs موجودة ومتسقة في التحفظات', () {
      final privacy = File('docs/privacy-policy.md').readAsStringSync();
      final terms = File('docs/terms-of-use.md').readAsStringSync();
      for (final doc in [privacy, terms]) {
        expect(doc, contains('مسودة'));
        expect(doc, contains('Draft'));
        expect(doc, contains(kLegalDraftDate));
      }
      expect(privacy, contains('لا يُحذف تلقائيًا بعد'));
      expect(privacy, contains('audio_deleted'));
      expect(privacy, contains('X-Client-Id'));
      expect(privacy, contains('اختيارات الإعداد الأول'));
      expect(privacy, contains('first-setup choices'));
      expect(privacy, contains('لا بحث صوتيًا في التطبيق'));
      expect(privacy, contains('no voice search'));
      // وثائق docs لا تنفي عائلة الخادم/الحساب الاختياري.
      expect(privacy, contains('عائلة الخادم الاختيارية'));
      expect(privacy, contains('optional server family'));
      expect(privacy, contains('isghaa.pre_restore_safety.v1'));
      expect(privacy, contains('ISGHAA_TMP_DIR'));
      expect(privacy, isNot(contains('ولا تُرسل لخادم في الكود الحالي')));
      expect(terms, isNot(contains('لأنه لا حساب ولا نسخة لدينا')));
      expect(terms, isNot(contains('there are no accounts,')));
      expect(terms, contains('AGPL-3.0-or-later'));
      expect(terms, contains('privacy-policy.md'));
    });
  });

  group('صفحة الخصوصية والشروط', () {
    testWidgets('عربية افتراضيًا مع تبويبين وتبديل للإنجليزية', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: LegalPage()));

      expect(find.text('الخصوصية والشروط (مسودة)'), findsOneWidget);
      expect(find.text('الحساب اختياري والضيف كامل'), findsOneWidget);

      await tester.tap(find.text('الشروط'));
      await tester.pumpAndSettle();
      expect(find.text('مجاني بالكامل'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('legal-language-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('Privacy & Terms (draft)'), findsOneWidget);
      expect(find.text('Fully free'), findsOneWidget);

      await tester.tap(find.text('Privacy'));
      await tester.pumpAndSettle();
      expect(find.text('Optional account, complete guest use'), findsOneWidget);
    });

    testWidgets('بطاقة الروابط تفتح التبويب المطلوب', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LegalLinksCard())),
      );

      expect(find.text('سياسة الخصوصية (مسودة)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('legal-open-terms')));
      await tester.pumpAndSettle();
      expect(find.text('مجاني بالكامل'), findsOneWidget);
    });
  });
}
