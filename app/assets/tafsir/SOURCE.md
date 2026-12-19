# مصدر بيانات التفسير

## المصدر

- **الكتاب:** التفسير الميسر.
- **الناشر:** مجمع الملك فهد لطباعة المصحف الشريف بالمدينة المنورة
  (كما في وصف صفحة المصدر: «صادر عن مجمع الملك فهد لطباعة المصحف
  الشريف بالمدينة المنورة»).
- **المصدر الرقمي:** موسوعة القرآن الكريم QuranEnc.com، مفتاح
  `arabic_moyassar`: https://quranenc.com/ar/browse/arabic_moyassar
- **الإصدار:** 1.0.1 (آخر تحديث عند المصدر: 09/11/2026، كما ظهر في
  صفحة المصدر يوم التنزيل).
- **تاريخ التنزيل:** 2026-12-18، من الـAPI الرسمي الموثق في
  https://quranenc.com/en/home/api :
  `GET https://quranenc.com/api/v1/translation/sura/arabic_moyassar/{sura}`
  لكل سورة من 1 إلى 114.

## الترخيص والشروط

QuranEnc.com تنشر شروط إعادة النشر صراحة في صفحتها الرئيسية
(https://quranenc.com/en/home ، نافذة «Terms and Policies»)، ونصها:

> Contents of the translations can be downloaded and re-published, with
> the following terms and conditions:
> 1. No modification, addition, or deletion of the content.
> 2. Clearly referring to the publisher and the source (QuranEnc.com).
> 3. Mentioning the version number when re-publishing the translation.
> 4. Notifying the source (QuranEnc.com) of any note on the translation.
> 5. Updating the translation according to the latest version issued
>    from the source (QuranEnc.com).
> 6. Inappropriate advertisements must not be included when displaying
>    translations of the meanings of the Noble Quran.

التزامنا بها:

1. نص التفسير منقول حرفيًا من حقل `translation` في رد الـAPI، بلا
   تعديل أو إضافة أو حذف (انظر «ما أُخذ وكيف حُوِّل»).
2. الإسناد ظاهر مع كل عرض للتفسير في الواجهة (`TafsirAyahView`)،
   وفي حقل `source.attribution` داخل ملف البيانات:
   «التفسير الميسر — الناشر: مجمع الملك فهد لطباعة المصحف الشريف —
   المصدر: QuranEnc.com — الإصدار 1.0.1».
3. رقم الإصدار 1.0.1 مذكور في الإسناد وفي هذا الملف.
4. أي ملاحظة على النص تُبلَّغ إلى QuranEnc.com (لا ملاحظات حتى الآن).
5. عند صدور إصدار أحدث من المصدر يجب تحديث البيانات (شرط مستمر:
   يُراجَع قبل كل إصدار للتطبيق).
6. التطبيق مجاني بلا إعلانات أصلًا.

ملاحظة ترخيص التطبيق: كود التطبيق AGPL، لكن نص التفسير نفسه يبقى
خاضعًا لشروط QuranEnc.com أعلاه ولا ينتقل إلى AGPL؛ لذلك لا يجوز
تعديل النص حتى لو سمحت رخصة الكود بتعديل الكود.

## بدائل فُحصت ورُفضت

- **Quran Foundation / quran.com API:** شروط المطوّرين الحالية
  (https://api-docs.quran.foundation/legal/developer-terms/ (كان
  api-docs.quran.com ويحوّل إليه الآن)) تمنع إعادة نشر
  المحتوى أو تضمينه في مستودع عام أو حزمة بيانات، وتقيّد التخزين؛
  لا يناسب تضمينًا كاملًا دون اتصال في تطبيق مفتوح المصدر.
- **مستودعات GitHub بترخيص MIT** (مثل spa5k/tafsir_api): ترخيص
  المستودع لا يثبت حق إعادة نشر نص التفسير نفسه من ناشره، فلم
  تُعتمد وحدها.
- **Tanzil:** ينشر نص القرآن وترجمات معانٍ، لا التفسير الميسر.

## ما أُخذ وكيف حُوِّل

`tafsir_muyassar.json` في هذا المجلد إعادة هيكلة آلية فقط:

- أُخذ حقل `translation` لكل آية كما هو حرفيًا، ورُتّب في
  `surahs[].verses[]` بترتيب الآيات، مع بيانات المصدر في `source`.
- لم يُؤخذ حقل `arabic_text` (نص الآية موجود أصلًا من Tanzil في
  `assets/quran/quran.json`)، وحقل `footnotes` فارغ في كل الردود.
- لم يُكتب أو يُلخَّص أو يُعدَّل أي نص تفسير يدويًا.

## التحقق والأعداد

- 114 سورة، 6236 مدخل تفسير — يطابق عدد آيات كل سورة في
  `assets/quran/quran.json` سورةً سورة، وتسلسل `sura`/`aya` في
  ردود الـAPI متصل بلا فجوات، ولا مدخل فارغ.
- حجم الملف: 2,531,969 بايت (نحو 2.4 MiB).
- SHA-256: `ab1bc171472517615413ccd0782b0bc8a1193879159825e2ba7713b4011efe48`
- الربط سورة/آية بالتفسير واختبارات عينة آيات في
  `test/tafsir_test.dart`.

## إعادة تحقق آلية (2026-12-19)

روابط هذا الملف كلها حية (HTTP 200؛ رابط شروط Quran Foundation
يحوّل الآن إلى api-docs.quran.foundation وحُدّث أعلاه). صفحة
المصدر ما تزال تعرض الإصدار 1.0.1، وعينة حية من الـAPI الرسمي
(سور 1 و112 و114) مطابقة حرفيًا لمداخل `tafsir_muyassar.json`
وحواشيها فارغة كما وُثّق. يبقى شرط التحديث لأحدث إصدار قائمًا
قبل كل إصدار للتطبيق. يتحقق `test/content_data_quality_test.dart`
آليًا من هاش الملف واكتمال إسناد الناشر/المصدر/الإصدار.
