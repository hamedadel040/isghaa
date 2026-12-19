# مصدر بيانات الأحاديث

## المصدر

- **المشروع:** fawazahmed0/hadith-api — «Free Hadith API Service with
  Multiple Languages and Multiple Grades».
- **المستودع:** https://github.com/fawazahmed0/hadith-api (الفرع `1`، وهو
  الفرع الافتراضي ونسخة الـAPI المنشورة).
- **تاريخ التنزيل والتحقق:** 2026-12-18، من الملفات الخام في المستودع:
  - `editions/ara-nawawi.json` — Forty Hadith of an-Nawawi
    (SHA-256: `91f559b90422005b768bb449426d87d2e6fabbb43ac3a31e5c24c50ca77465e6`،
    49,340 بايت، 42 حديثًا).
  - `editions/ara-qudsi.json` — Forty Hadith Qudsi
    (SHA-256: `8645482e46b9ab145b3a8b740ffc7dc6902cc1cc0a1845da35b2057ec23bb55a`،
    55,258 بايت، 40 حديثًا).

## الترخيص (تم التحقق منه من المصدر نفسه)

- ملف `LICENSE` في جذر المستودع (فرع `1`) هو نص **The Unlicense**
  حرفيًا: «This is free and unencumbered software released into the
  public domain… Anyone is free to copy, modify, publish, use, compile,
  sell, or distribute… for any purpose, commercial or non-commercial».
- GitHub API للمستودع يؤكد: `license.spdx_id = Unlicense`.
- الترخيص لا يشترط إسنادًا، لكننا نُبقي الإسناد التالي في التطبيق وفي
  هذا الملف من باب الأمانة العلمية، وهو محفوظ أيضًا داخل
  `hadith.json` في حقل `source.attribution`:

> Hadith texts: fawazahmed0/hadith-api
> (https://github.com/fawazahmed0/hadith-api), released under The
> Unlicense. Collections: Forty Hadith of an-Nawawi; Forty Hadith Qudsi.

## بدائل فُحصت ولم تُستخدم

- **AhmedBaset/hadith-json** (من sunnah.com): لا ملف ترخيص للبيانات في
  المستودع، فلا إذن موثق بإعادة التوزيع — استُبعد.
- **sunnah.com API**: يتطلب مفتاحًا وشروط استخدام خاصة، وليس مجموعة
  بيانات مفتوحة الترخيص قابلة للتضمين — استُبعد لهذه الطبقة المحلية.

## ما أُخذ وكيف حُوِّل

`hadith.json` في هذا المجلد (107,497 بايت، SHA-256:
`0540a1c7c814e7c5b18bd33b689265621f1079fce34d67802aee48dd9c05b2e2`)
مشتق آليًا من الملفين أعلاه،
دون كتابة أو تعديل أي نص حديث يدويًا:

- فئتان بحسب المجموعة: «الأربعون النووية» (42) و«الأربعون القدسية» (40).
  المصدر لا ينشر أبوابًا/موضوعات داخل هاتين المجموعتين (قسم واحد فقط)،
  فالتصنيف بالمجموعة هو ما يتيحه المصدر، ولم تُخترع موضوعات.
- لكل حديث: `number` و`arabicNumber` و`text` كما وردت حرفيًا (النص
  يشمل الإسناد والتخريج كما نشرهما المصدر)، و`reference`
  (`book`/`hadith`)، و`grades` كما وردت — وهي **فارغة في المصدر**
  لهاتين المجموعتين، فلا تُعرض درجة منفصلة ولا تُخترع.
- لم تُستخدم الترجمات ولا أي طبعات أخرى من المشروع.

## ملاحظة مراجعة

النصوص منقولة آليًا من المصدر المرخّص أعلاه؛ يُنصح بمراجعة شرعية/
تحريرية قبل الإطلاق العام كما هو مخطط لبقية المحتوى الديني في التطبيق.

## إعادة تحقق آلية (2026-12-19)

أُعيد تنزيل ملفي المصدر وملف `LICENSE` من الفرع `1` في هذا التاريخ:
الهاشات والحجمان مطابقان لما أعلاه حرفيًا، ونص `LICENSE` ما يزال
The Unlicense، وحقول `text`/`grades`/`reference` لكل حديث في
`hadith.json` مطابقة للمصدر الحي بلا أي فرق (82/82)، و`grades`
ما تزال فارغة في المصدر فلا درجة معروضة. روابط هذا الملف حية
(HTTP 200). يتحقق `test/content_data_quality_test.dart` آليًا من
هاش الملف المدمج واكتمال حقول المصدر والترخيص والإسناد.
