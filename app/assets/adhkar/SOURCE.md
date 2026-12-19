# مصدر بيانات الأذكار

## المصدر

- **المجموعة:** حصن المسلم — سعيد بن علي بن وهف القحطاني.
- **البيانات:** OpenDua dataset **v0.0.5**، من Ihsan Labs في Human Development Fund.
- **الموقع:** https://opendua.org
- **صفحة المطوّرين والـAPI:** https://opendua.org/developers
- **تاريخ التنزيل:** 2026-12-18، من الـAPI الرسمي `https://api.opendua.org/v2`
  (مدخلات `entry-000066` إلى `entry-000073` و`entry-000075` إلى `entry-000098`).

## الترخيص

- **CC BY 4.0** على النص التحريري والبيانات الوصفية وبنية مجموعة البيانات:
  https://opendua.org/licence/data
  وhttps://creativecommons.org/licenses/by/4.0/
- OpenDua لا تدّعي ملكية النصوص الدينية نفسها (قرآن/حديث/دعاء)، وتطلب نسبة
  المجموعة إلى حصن المسلم وإيراد نص الإسناد التالي مع أي إعادة استخدام:

> OpenDua dataset v0.0.5 (https://opendua.org), by Ihsan Labs at the Human
> Development Fund. Based on Hisn al-Muslim by Sa'id ibn Ali ibn Wahf
> al-Qahtani. OpenDua editorial text, dataset structure and the recitation by
> Muhammad Jumah are licensed CC BY 4.0. OpenDua makes no ownership claim over
> the underlying religious texts.

## ما أُخذ وكيف حُوِّل

`adhkar.json` في هذا المجلد مشتق آليًا من مدخلات الـAPI كما هي، دون كتابة أي
نص ذكر يدويًا:

- **أذكار الصباح والمساء:** الفصل 27 من حصن المسلم (المدخلات 75–98). عند وجود
  صيغتين (morning/evening) في المصدر أُخذت صيغة كل فئة، وعند وجود صيغة واحدة
  (standard) أُخذت للفئتين. المدخل 95 مستثنى من المساء لأن تعليمة المصدر فيه:
  «Say this in the morning».
- **أذكار بعد الصلاة:** الفصل 25 (المدخلات 66–73)، وفُكّت المدخلات المركّبة
  إلى أذكار مفردة بعدّاد كلٍّ منها (مثل التسبيح 33/33/33).
- **التكرار** من حقل `times` في المصدر (الافتراضي 1 عند غيابه).
- **المرجع** هو رقم المدخل في حصن المسلم (`sourceReference`)؛ المصدر لا ينشر
  تخريجًا مفصّلًا لهذه المدخلات (حقل `references` فارغ)، فلم يُضف أي تخريج.
- **الملاحظة** (`note`) هي خطوات التعليم/الفضل كما نشرها المصدر بالإنجليزية
  (instruction/narration) دون ترجمة أو إضافة.
- لم تُستخدم التسجيلات الصوتية ولا الترجمة الإنجليزية ولا النقحرة.

## الأعداد

- الصباح: 24 ذكرًا — المساء: 23 ذكرًا — بعد الصلاة: 13 ذكرًا.
