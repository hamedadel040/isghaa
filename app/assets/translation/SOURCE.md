# مصدر بيانات ترجمات معاني القرآن (الإنجليزية والإندونيسية والتركية والأردية والبنغالية والفرنسية والإسبانية والصينية واليابانية والروسية والبرتغالية)

## المصدر

- **الترجمة:** English Translation - Rowwad Translation Center،
  ترجمة فريق مركز روّاد للترجمة بالتعاون مع مكتب الدعوة بالربوة
  وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com
  (كما في وصف صفحة المصدر).
- **المصدر الرقمي:** موسوعة القرآن الكريم QuranEnc.com، مفتاح
  `english_rwwad`: https://quranenc.com/en/browse/english_rwwad
- **الإصدار:** 1.0.22 (آخر تحديث عند المصدر: 09/12/2026، كما
  ظهر في صفحة المصدر يوم التنزيل).
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي الموثق في
  https://quranenc.com/en :
  `GET https://quranenc.com/api/v1/translation/sura/english_rwwad/{sura}`
  لكل سورة من 1 إلى 114.

## الترخيص والشروط

QuranEnc.com تنشر شروط إعادة النشر صراحة في صفحتها الرئيسية
(https://quranenc.com/en ، «The translations may be downloaded
and re-published under these terms and conditions»)، وهي الشروط
نفسها الموثقة لطبقة التفسير في `assets/tafsir/SOURCE.md`:

> 1. No modification, addition, or deletion of the content.
> 2. Clearly referring to the publisher and the source (QuranEnc.com).
> 3. Mentioning the version number when re-publishing the translation.
> 4. Notifying the source (QuranEnc.com) of any note on the translation.
> 5. Updating the translation according to the latest version issued
>    from the source (QuranEnc.com).
> 6. Inappropriate advertisements must not be included when displaying
>    translations of the meanings of the Noble Quran.

التزامنا بها:

1. نص الترجمة وحواشيها منقولان حرفيًا من حقلي `translation` و
   `footnotes` في رد الـAPI، بلا تعديل أو إضافة أو حذف.
2. الإسناد ظاهر مع كل عرض للترجمة في الواجهة
   (`AyahTranslationView` و`TranslationPage`)، وفي حقل
   `source.attribution` داخل ملف البيانات.
3. رقم الإصدار 1.0.22 مذكور في الإسناد وفي هذا الملف.
4. أي ملاحظة على النص تُبلَّغ إلى QuranEnc.com (لا ملاحظات حتى الآن).
5. عند صدور إصدار أحدث من المصدر يجب تحديث البيانات (شرط مستمر:
   يُراجَع قبل كل إصدار للتطبيق).
6. التطبيق مجاني بلا إعلانات أصلًا.

ملاحظة ترخيص التطبيق: كود التطبيق AGPL، لكن نص الترجمة نفسه
يبقى خاضعًا لشروط QuranEnc.com أعلاه ولا ينتقل إلى AGPL؛ لذلك
لا يجوز تعديل النص حتى لو سمحت رخصة الكود بتعديل الكود.

## بدائل فُحصت

- **Tanzil translations** (مثل Pickthall وYusuf Ali): شروط
  Tanzil لترجماته تقصر الاستعمال على غير التجاري وتشترط إذن
  المترجم أو الناشر لما عداه؛ ترجمة Pickthall (1930) نفسها
  قديمة، لكن طبعة Tanzil منها معدّلة في مواضع، ففضّلنا مصدرًا
  بشروط إعادة نشر صريحة وموثقة كما في طبقة التفسير.
- **Quran Foundation / quran.com API:** شروط المطوّرين تمنع
  إعادة نشر المحتوى أو تضمينه في مستودع عام؛ لا يناسب تضمينًا
  كاملًا دون اتصال في تطبيق مفتوح المصدر.

## ما أُخذ وكيف حُوِّل

`english_rwwad.json` في هذا المجلد إعادة هيكلة آلية فقط:

- أُخذ حقلا `translation` و`footnotes` لكل آية كما هما حرفيًا،
  ورُتّبا في `surahs[].verses[]` (`t` و`f`) بترتيب الآيات، مع
  بيانات المصدر في `source`.
- لم يُؤخذ حقل `arabic_text` (نص الآية موجود أصلًا من Tanzil في
  `assets/quran/quran.json`).
- لم يُكتب أو يُلخَّص أو يُعدَّل أي نص ترجمة يدويًا.

## التحقق والأعداد

- 114 سورة، 6236 مدخل ترجمة — يطابق عدد آيات كل سورة في
  `assets/quran/quran.json` سورةً سورة، وتسلسل `sura`/`aya` في
  ردود الـAPI متصل بلا فجوات، ولا مدخل فارغ، و2217 مدخلًا له
  حواشٍ منقولة معه.
- حجم الملف: 1,192,546 بايت (نحو 1.1 MiB).
- SHA-256: `4be85cc38291f5d20dbdf3abd48ea397725f0f37c01456d97f23057aa81e0bba`
- الربط سورة/آية بالترجمة واختبارات عينة آيات في
  `test/translation_test.dart`.

## ملحق 2026-12-19: الترجمة الإندونيسية

- **الترجمة:** Indonesian Translation - Ministry of Religious
  Affairs، صادرة عن وزارة الشؤون الدينية الإندونيسية ومطوَّرة
  بإشراف مركز روّاد للترجمة (كما في وصف صفحة المصدر).
- **المصدر الرقمي:** QuranEnc.com، مفتاح `indonesian_affairs`:
  https://quranenc.com/en/browse/indonesian_affairs
- **الإصدار:** 1.0.1 (آخر تحديث عند المصدر: 23/06/2025، كما
  ظهر في صفحة المصدر وقائمة الـAPI يوم التنزيل). اللغة `id`
  والاتجاه `ltr` كما يعلنهما المصدر في قائمة الترجمات.
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي نفسه:
  `GET https://quranenc.com/api/v1/translations/list` للبيانات
  الوصفية، ثم
  `GET https://quranenc.com/api/v1/translation/sura/indonesian_affairs/{sura}`
  لكل سورة من 1 إلى 114، بأداة
  `tools/fetch_quranenc_translation.py` (قابلة لإعادة التشغيل
  للوفاء بشرط التحديث لأحدث إصدار قبل كل إصدار للتطبيق).
- **الشروط:** شروط إعادة نشر QuranEnc.com الستة نفسها الموثقة
  أعلاه، أعيد التحقق من عنوانها على الصفحة الرسمية
  https://quranenc.com/en يوم التنزيل («The translations may be
  downloaded and re-published under these terms and conditions»).
  الالتزام بها كما في الإنجليزية: نقل حرفي لحقلي `translation`
  و`footnotes` بلا تعديل أو حذف، وإسناد ظاهر مع كل عرض
  (`TranslationPage` و`AyahTranslationView` وحقل
  `source.attribution`) يذكر العنوان والمصدر ورقم الإصدار
  1.0.1، وإبلاغ أي ملاحظة إلى QuranEnc.com (لا ملاحظات حتى
  الآن)، وتحديث البيانات عند صدور إصدار أحدث، ولا إعلانات في
  التطبيق أصلًا. نص الترجمة يبقى خاضعًا لشروط QuranEnc.com ولا
  ينتقل إلى AGPL الخاصة بكود التطبيق.
- **التحويل:** إعادة هيكلة آلية فقط كالإنجليزية
  (`surahs[].verses[]` بحقلي `t` و`f`)، ولم يُؤخذ `arabic_text`.
  نُزّلت البيانات مرتين مستقلتين في اليوم نفسه وتطابق النص
  والحواشي حرفيًا بين التنزيلين (0 اختلاف).
- **التحقق والأعداد:** 114 سورة، 6236 مدخلًا يطابق عدد آيات كل
  سورة في `assets/quran/quran.json` سورةً سورة، وتسلسل
  `sura`/`aya` متصل بلا فجوات، ولا مدخل فارغ، و825 مدخلًا له
  حواشٍ منقولة معه.
- **الحجم والبصمة:** `indonesian_affairs.json` حجمه 1,332,939
  بايت، SHA-256:
  `bb8e4c929c191fc639c4174c459cf5885ea0057d2a73eedf3ad8b94f9d585a58`
- الربط بمبدّل اللغة في `TranslationPage` واختبارات الطبعتين في
  `test/translation_test.dart`.

## ملحق 2026-12-19: الترجمة التركية

- **الترجمة:** Turkish Translation - Rowwad Translation Center،
  ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة بالربوة
  وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com
  (كما في وصف صفحة المصدر).
- **المصدر الرقمي:** QuranEnc.com، مفتاح `turkish_rwwad`:
  https://quranenc.com/en/browse/turkish_rwwad
- **الإصدار:** 1.0.4 (آخر تحديث عند المصدر: 28/09/2025، كما
  ظهر في صفحة المصدر وقائمة الـAPI يوم التنزيل). اللغة `tr`
  والاتجاه `ltr` كما يعلنهما المصدر في قائمة الترجمات.
- **اختيار اللغة:** فُحصت الأردية أيضًا (`urdu_junagarhi`،
  إصدار 1.1.3، اتجاه `rtl`) لكن ملفها عند المصدر أكبر بكثير
  (XML نحو 6.4MB مقابل نحو 1.46MB للتركية)، فاختيرت التركية
  لحجم قريب من الطبعتين القائمتين ونفس فريق روّاد صاحب
  الترجمة الإنجليزية المدمجة.
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي نفسه:
  `GET https://quranenc.com/api/v1/translations/list` للبيانات
  الوصفية، ثم
  `GET https://quranenc.com/api/v1/translation/sura/turkish_rwwad/{sura}`
  لكل سورة من 1 إلى 114، بأداة
  `tools/fetch_quranenc_translation.py` (قابلة لإعادة التشغيل
  للوفاء بشرط التحديث لأحدث إصدار قبل كل إصدار للتطبيق).
- **الشروط:** شروط إعادة نشر QuranEnc.com الستة نفسها الموثقة
  أعلاه، أعيد التحقق من عنوانها على الصفحة الرسمية
  https://quranenc.com/en يوم التنزيل («The translations may be
  downloaded and re-published under these terms and conditions»).
  الالتزام بها كما في الطبعتين السابقتين: نقل حرفي لحقلي
  `translation` و`footnotes` بلا تعديل أو حذف، وإسناد ظاهر مع
  كل عرض (`TranslationPage` و`AyahTranslationView` وحقل
  `source.attribution` وصفحة «عن المشروع») يذكر العنوان
  والمصدر ورقم الإصدار 1.0.4، وإبلاغ أي ملاحظة إلى
  QuranEnc.com (لا ملاحظات حتى الآن)، وتحديث البيانات عند
  صدور إصدار أحدث، ولا إعلانات في التطبيق أصلًا. نص الترجمة
  يبقى خاضعًا لشروط QuranEnc.com ولا ينتقل إلى AGPL الخاصة
  بكود التطبيق.
- **التحويل:** إعادة هيكلة آلية فقط كالسابقتين
  (`surahs[].verses[]` بحقلي `t` و`f`)، ولم يُؤخذ `arabic_text`.
- **التحقق والأعداد:** 114 سورة، 6236 مدخلًا يطابق عدد آيات كل
  سورة في `assets/quran/quran.json` سورةً سورة (تتحقق الأداة
  قبل الكتابة)، وتسلسل `sura`/`aya` متصل بلا فجوات، ولا مدخل
  فارغ، و29 مدخلًا له حواشٍ منقولة معه.
- **الحجم والبصمة:** `turkish_rwwad.json` حجمه 979,426 بايت،
  SHA-256:
  `8f0e5cbebb170e53d1060a58f56b25c7be57c181fa011f44dbbe705768cc773e`
- الربط بمبدّل اللغة في `TranslationPage` (يُبنى من
  `TranslationEdition.values`) واختبارات الطبعات الثلاث في
  `test/translation_test.dart`. البحث الموحّد
  (`lib/unified_search.dart`) لا يشمل الترجمات أصلًا (لا
  الإنجليزية ولا الإندونيسية)، فلم يُضف إليه شيء.

## ملحق 2026-12-19: الترجمة الأردية

- **الترجمة:** Urdu Translation - Muhammad Junagarhi، ترجمة محمد
  إبراهيم جوناگڑھی مطوَّرة بإشراف مركز روّاد للترجمة، والأصل متاح
  لإبداء الرأي والتقييم والتطوير المستمر (كما في وصف صفحة
  المصدر حرفيًا: "Translated by Muhammad Ibrahim Junagarhi,
  developed under the supervision of the Rowwad Translation Center.
  The original translation is available for the purpose of
  expressing opinion, evaluation, and continuous development.").
- **المصدر الرقمي:** QuranEnc.com، مفتاح `urdu_junagarhi`:
  https://quranenc.com/en/browse/urdu_junagarhi
- **الإصدار:** 1.1.3 (آخر تحديث عند المصدر: 13/08/2025، كما ظهر
  في صفحة المصدر وقائمة الـAPI يوم التنزيل). اللغة `ur`
  والاتجاه `rtl` كما يعلنهما المصدر في قائمة الترجمات، ويُعرض
  النص باتجاه RTL في الواجهة تبعًا لذلك لا تخمينًا.
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي نفسه:
  `GET https://quranenc.com/api/v1/translations/list` للبيانات
  الوصفية، ثم
  `GET https://quranenc.com/api/v1/translation/sura/urdu_junagarhi/{sura}`
  لكل سورة من 1 إلى 114، بأداة
  `tools/fetch_quranenc_translation.py` (قابلة لإعادة التشغيل
  للوفاء بشرط التحديث لأحدث إصدار قبل كل إصدار للتطبيق).
- **الشروط:** شروط إعادة نشر QuranEnc.com الستة نفسها الموثقة
  أعلاه، أعيد التحقق من عنوانها على الصفحة الرسمية
  https://quranenc.com/en يوم التنزيل («The translations may be
  downloaded and re-published under these terms and conditions»)،
  وهي تسمح بالتنزيل وإعادة النشر في تطبيق مجاني مع الالتزام
  بها: نقل حرفي لحقلي `translation` و`footnotes` بلا تعديل أو
  حذف، وإسناد ظاهر مع كل عرض (`TranslationPage` و
  `AyahTranslationView` وحقل `source.attribution` وصفحة «عن
  المشروع») يذكر العنوان والمصدر ورقم الإصدار 1.1.3، وإبلاغ أي
  ملاحظة إلى QuranEnc.com (لا ملاحظات حتى الآن)، وتحديث
  البيانات عند صدور إصدار أحدث، ولا إعلانات في التطبيق أصلًا.
  نص الترجمة يبقى خاضعًا لشروط QuranEnc.com ولا ينتقل إلى AGPL
  الخاصة بكود التطبيق.
- **التحويل:** إعادة هيكلة آلية فقط كالسابقات
  (`surahs[].verses[]` بحقلي `t` و`f`)، ولم يُؤخذ `arabic_text`.
  نُزّلت البيانات مرتين مستقلتين في اليوم نفسه وتطابقت البصمة
  SHA-256 بين التنزيلين حرفيًا.
- **التحقق والأعداد:** 114 سورة، 6236 مدخلًا يطابق عدد آيات كل
  سورة في `assets/quran/quran.json` سورةً سورة (تتحقق الأداة
  قبل الكتابة، وأعيد التحقق آليًا بعدها)، وتسلسل `sura`/`aya`
  متصل بلا فجوات، ولا مدخل فارغ، و4813 مدخلًا له حواشٍ منقولة
  معه. النص أردي فعلًا (حروف أردية خاصة مثل ے وھ وٹ وڈ وڑ
  حاضرة بكثافة).
- **الحجم والبصمة:** `urdu_junagarhi.json` حجمه 5,897,221 بايت
  (نحو 5.6 MiB، أكبر من الطبعات السابقة بسبب كثافة الحواشي)،
  SHA-256:
  `03f0a52b6a55918e5fa782307e80c87bc3a3cc1f33e2f7b316e100b8776a197e`
- الربط بمبدّل اللغة في `TranslationPage` (يُبنى من
  `TranslationEdition.values`، وزر «اردو» يبدّل النص والاتجاه
  والإسناد) واختبارات الطبعات الأربع في
  `test/translation_test.dart`.

## ملحق 2026-12-19: الترجمة البنغالية

- **الترجمة:** Bengali Translation - Rowwad Translation Center،
  ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة
  بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع
  IslamHouse.com (كما في وصف صفحة المصدر حرفيًا:
  "Translated by the team of Rowwad Translation Center, in
  cooperation with the Dawah Association in Rabwah, the Islamic
  Content Service Association in Languages, and the
  IslamHouse.com website."). هي الطبعة البنغالية الوحيدة في
  قائمة ترجمات الـAPI الرسمية يوم التنزيل.
- **المصدر الرقمي:** QuranEnc.com، مفتاح `bengali_rwwad`:
  https://quranenc.com/en/browse/bengali_rwwad
- **الإصدار:** 1.1.4 (آخر تحديث عند المصدر: 23/11/2026، كما
  ظهر في صفحة المصدر وقائمة الـAPI يوم التنزيل). اللغة `bn`
  والاتجاه `ltr` كما يعلنهما المصدر في قائمة الترجمات، ويُعرض
  النص باتجاه LTR في الواجهة تبعًا لذلك لا تخمينًا.
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي نفسه:
  `GET https://quranenc.com/api/v1/translations/list` للبيانات
  الوصفية، ثم
  `GET https://quranenc.com/api/v1/translation/sura/bengali_rwwad/{sura}`
  لكل سورة من 1 إلى 114، بأداة
  `tools/fetch_quranenc_translation.py` (قابلة لإعادة التشغيل
  للوفاء بشرط التحديث لأحدث إصدار قبل كل إصدار للتطبيق).
- **الشروط:** شروط إعادة نشر QuranEnc.com الستة نفسها الموثقة
  أعلاه، أعيد التحقق منها على الصفحة الرسمية
  https://quranenc.com/en وصفحة «Terms of re-publishing»
  الرسمية يوم التنزيل («Contents of the translations can be
  downloaded and re-published, with the following terms and
  conditions»)، وهي تسمح بالتنزيل وإعادة النشر في تطبيق مجاني
  مع الالتزام بها: نقل حرفي لحقلي `translation` و`footnotes`
  بلا تعديل أو إضافة أو حذف، وإسناد ظاهر مع كل عرض
  (`TranslationPage` و`AyahTranslationView` وحقل
  `source.attribution` وصفحة «عن المشروع») يذكر العنوان
  والناشر والمصدر ورقم الإصدار 1.1.4، وإبلاغ أي ملاحظة إلى
  QuranEnc.com (لا ملاحظات حتى الآن)، وتحديث البيانات عند
  صدور إصدار أحدث، ولا إعلانات في التطبيق أصلًا. نص الترجمة
  يبقى خاضعًا لشروط QuranEnc.com ولا ينتقل إلى AGPL الخاصة
  بكود التطبيق.
- **التحويل:** إعادة هيكلة آلية فقط كالسابقات
  (`surahs[].verses[]` بحقلي `t` و`f`)، ولم يُؤخذ
  `arabic_text`.
- **التحقق والأعداد:** 114 سورة، 6236 مدخلًا يطابق عدد آيات كل
  سورة في `assets/quran/quran.json` سورةً سورة (تتحقق الأداة
  قبل الكتابة)، وتسلسل `sura`/`aya` متصل بلا فجوات، ولا مدخل
  فارغ، و1219 مدخلًا له حواشٍ منقولة معه. النص بنغالي فعلًا
  (حروف كتلة البنغالية U+0980–U+09FF حاضرة في العينات).
- **الحجم والبصمة:** `bengali_rwwad.json` حجمه 2,906,794 بايت
  (نحو 2.8 MiB)، SHA-256:
  `a2987c77c0324c373153ad1a41e800d6e116951dcd5e4ae2dda4ed3032e75da4`
- الربط بمبدّل اللغة في `TranslationPage` (يُبنى من
  `TranslationEdition.values`، وزر «বাংলা» يبدّل النص والاتجاه
  والإسناد) واختبارات الطبعات الخمس في
  `test/translation_test.dart` (تحميل وبحث بمرجع سورة/آية
  وإسناد ومبدّل). البحث الموحّد (`lib/unified_search.dart`)
  لا يشمل الترجمات أصلًا (لا أي طبعة)، فلم يُضف إليه شيء.

## ملحق 2026-12-19: الترجمة الفرنسية

- **الترجمة:** French Translation - Rachid Maach، ووصف صفحة
  المصدر حرفيًا: "Translated by Rashid Ma’ash" (اختلاف رسم
  الاسم بين العنوان والوصف كما عند المصدر، نُقل كما هو).
  فُحصت الطبعتان الفرنسيتان في قائمة ترجمات الـAPI الرسمية يوم
  التنزيل: `french_rashid` (إصدار 1.0.3، آخر تحديث 21/06/2026)
  و`french_montada` (French translation - Noor International
  Center، إصدار 1.0.0، آخر تحديث 24/06/2025)؛ اختيرت الأولى
  لأحدثيتها وإصدارها الأعلى.
- **المصدر الرقمي:** QuranEnc.com، مفتاح `french_rashid`:
  https://quranenc.com/en/browse/french_rashid
- **الإصدار:** 1.0.3 (آخر تحديث عند المصدر: 21/06/2026، كما
  ظهر في صفحة المصدر وقائمة الـAPI يوم التنزيل). اللغة `fr`
  والاتجاه `ltr` كما يعلنهما المصدر في قائمة الترجمات، ويُعرض
  النص باتجاه LTR في الواجهة تبعًا لذلك لا تخمينًا.
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي نفسه:
  `GET https://quranenc.com/api/v1/translations/list` للبيانات
  الوصفية، ثم
  `GET https://quranenc.com/api/v1/translation/sura/french_rashid/{sura}`
  لكل سورة من 1 إلى 114، بأداة
  `tools/fetch_quranenc_translation.py` (قابلة لإعادة التشغيل
  للوفاء بشرط التحديث لأحدث إصدار قبل كل إصدار للتطبيق).
- **الشروط:** شروط إعادة نشر QuranEnc.com الستة نفسها الموثقة
  أعلاه، أعيد التحقق من عنوانها على الصفحة الرسمية
  https://quranenc.com/en يوم التنزيل («The translations may
  be downloaded and re-published under these terms and
  conditions»)، وهي تسمح بالتنزيل وإعادة النشر في تطبيق مجاني
  مع الالتزام بها: نقل حرفي لحقلي `translation` و`footnotes`
  بلا تعديل أو إضافة أو حذف، وإسناد ظاهر مع كل عرض
  (`TranslationPage` و`AyahTranslationView` وحقل
  `source.attribution` وصفحة «عن المشروع») يذكر العنوان
  والمترجم والمصدر ورقم الإصدار 1.0.3، وإبلاغ أي ملاحظة إلى
  QuranEnc.com (لا ملاحظات حتى الآن)، وتحديث البيانات عند
  صدور إصدار أحدث، ولا إعلانات في التطبيق أصلًا. نص الترجمة
  يبقى خاضعًا لشروط QuranEnc.com ولا ينتقل إلى AGPL الخاصة
  بكود التطبيق.
- **التحويل:** إعادة هيكلة آلية فقط كالسابقات
  (`surahs[].verses[]` بحقلي `t` و`f`)، ولم يُؤخذ
  `arabic_text`. نُزّلت البيانات مرتين مستقلتين في اليوم نفسه
  وتطابقت البصمة SHA-256 بين التنزيلين حرفيًا.
- **التحقق والأعداد:** 114 سورة، 6236 مدخلًا يطابق عدد آيات كل
  سورة في `assets/quran/quran.json` سورةً سورة (تتحقق الأداة
  قبل الكتابة)، وتسلسل `sura`/`aya` متصل بلا فجوات، ولا مدخل
  فارغ، و1330 مدخلًا له حواشٍ منقولة معه. النص فرنسي فعلًا
  (علامات فرنسية مثل é وè وà وç حاضرة بكثافة، ولا حروف عربية
  في نص الترجمة).
- **الحجم والبصمة:** `french_rashid.json` حجمه 1,283,020
  بايت (نحو 1.2 MiB)، SHA-256:
  `bd10f6b32fd67dfa50e39d7cfac8270d439f77c48ac5bdff6a40f315913ef3b3`
- الربط بمبدّل اللغة في `TranslationPage` (يُبنى من
  `TranslationEdition.values`، وزر «Français» يبدّل النص
  والاتجاه والإسناد) واختبارات الطبعات الست في
  `test/translation_test.dart` (تحميل وبحث بمرجع سورة/آية
  وإسناد ومبدّل). البحث الموحّد (`lib/unified_search.dart`)
  لا يشمل الترجمات أصلًا (لا أي طبعة)، فلم يُضف إليه شيء.

## ملحق 2026-12-19: الترجمة الإسبانية

- **الترجمة:** Spanish Translation - Isa Garcia، ووصف صفحة
  المصدر حرفيًا: "Translated by Muhammad Isa Garcia". فُحصت
  الطبعات الإسبانية الثلاث في قائمة ترجمات الـAPI الرسمية يوم
  التنزيل: `spanish_garcia` (إصدار 1.0.2، آخر تحديث
  25/02/2026) و`spanish_montada_eu` (Spanish Translation - Noor
  International Center، إصدار 1.0.1، آخر تحديث 25/06/2025)
  و`spanish_montada_latin` (Spanish Translation (Latin American)
  - issued by Noor International، إصدار 1.0.1، آخر تحديث
  25/06/2025)؛ اختيرت الأولى لأحدثيتها وإصدارها الأعلى.
- **المصدر الرقمي:** QuranEnc.com، مفتاح `spanish_garcia`:
  https://quranenc.com/en/browse/spanish_garcia
- **الإصدار:** 1.0.2 (آخر تحديث عند المصدر: 25/02/2026، كما
  ظهر في قائمة الـAPI يوم التنزيل). اللغة `es` والاتجاه `ltr`
  كما يعلنهما المصدر في قائمة الترجمات، ويُعرض النص باتجاه
  LTR في الواجهة تبعًا لذلك لا تخمينًا.
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي نفسه:
  `GET https://quranenc.com/api/v1/translations/list` للبيانات
  الوصفية، ثم
  `GET https://quranenc.com/api/v1/translation/sura/spanish_garcia/{sura}`
  لكل سورة من 1 إلى 114، بأداة
  `tools/fetch_quranenc_translation.py` (قابلة لإعادة التشغيل
  للوفاء بشرط التحديث لأحدث إصدار قبل كل إصدار للتطبيق).
- **الشروط:** شروط إعادة نشر QuranEnc.com الستة نفسها الموثقة
  أعلاه، أعيد التحقق منها على الصفحة الرسمية
  https://quranenc.com/en يوم التنزيل («The translations may
  be downloaded and re-published under these terms and
  conditions» و«Contents of the translations can be downloaded
  and re-published, with the following terms and conditions:
  No modification, addition, or deletion of the content…»)،
  وهي تسمح بالتنزيل وإعادة النشر في تطبيق مجاني مع الالتزام
  بها: نقل حرفي لحقلي `translation` و`footnotes` بلا تعديل أو
  إضافة أو حذف، وإسناد ظاهر مع كل عرض (`TranslationPage` و
  `AyahTranslationView` وحقل `source.attribution` وصفحة «عن
  المشروع») يذكر العنوان والمترجم والمصدر ورقم الإصدار
  1.0.2، وإبلاغ أي ملاحظة إلى QuranEnc.com (لا ملاحظات حتى
  الآن)، وتحديث البيانات عند صدور إصدار أحدث، ولا إعلانات في
  التطبيق أصلًا. نص الترجمة يبقى خاضعًا لشروط QuranEnc.com
  ولا ينتقل إلى AGPL الخاصة بكود التطبيق.
- **التحويل:** إعادة هيكلة آلية فقط كالسابقات
  (`surahs[].verses[]` بحقلي `t` و`f`)، ولم يُؤخذ
  `arabic_text`. نُزّلت البيانات مرتين مستقلتين في اليوم نفسه
  وتطابقت البصمة SHA-256 بين التنزيلين حرفيًا.
- **التحقق والأعداد:** 114 سورة، 6236 مدخلًا يطابق عدد آيات كل
  سورة في `assets/quran/quran.json` سورةً سورة (تتحقق الأداة
  قبل الكتابة)، وتسلسل `sura`/`aya` متصل بلا فجوات، ولا مدخل
  فارغ، و1011 مدخلًا له حواشٍ منقولة معه. النص إسباني فعلًا
  (علامات إسبانية مثل á وé وí وó وú وñ وü و¡ و¿ وصورها
  الكبيرة حاضرة في 5540 مدخلًا، ولا حروف عربية في نص الترجمة).
- **الحجم والبصمة:** `spanish_garcia.json` حجمه 1,246,794
  بايت (نحو 1.2 MiB)، SHA-256:
  `3f342b8c0d4c7b95538cf9e96ff22c0b738af6fa08985bce9f80f11da2cc6973`
- الربط بمبدّل اللغة في `TranslationPage` (يُبنى من
  `TranslationEdition.values`، وزر «Español» يبدّل النص
  والاتجاه والإسناد) واختبارات الطبعات السبع في
  `test/translation_test.dart` (تحميل وبحث بمرجع سورة/آية
  وإسناد ومبدّل). البحث الموحّد (`lib/unified_search.dart`)
  لا يشمل الترجمات أصلًا (لا أي طبعة)، فلم يُضف إليه شيء.

## ملحق 2026-12-19: الترجمة الصينية

- **الترجمة:** Chinese Translation - Muhammad Suleiman، ووصف
  صفحة المصدر حرفيًا: "Translated by Muhammad Makeen. Reviewed
  by Muhammad Sulaiman and other language experts" (اختلاف رسم
  الاسم بين العنوان Suleiman والوصف Sulaiman كما عند المصدر،
  نُقل كما هو). فُحصت الطبعتان الصينيتان في قائمة ترجمات
  الـAPI الرسمية يوم التنزيل: `chinese_suliman` (إصدار 1.0.8،
  آخر تحديث 09/10/2025) و`chinese_makin` (Chinese Translation -
  Muhammad Makeen، إصدار 1.0.2، آخر تحديث 06/09/2022)؛ اختيرت
  الأولى لأحدثيتها وإصدارها الأعلى.
- **المصدر الرقمي:** QuranEnc.com، مفتاح `chinese_suliman`:
  https://quranenc.com/en/browse/chinese_suliman
- **الإصدار:** 1.0.8 (آخر تحديث عند المصدر: 09/10/2025، كما
  ظهر في صفحة المصدر وقائمة الـAPI يوم التنزيل). اللغة `zh`
  والاتجاه `ltr` كما يعلنهما المصدر في قائمة الترجمات، ويُعرض
  النص باتجاه LTR في الواجهة تبعًا لذلك لا تخمينًا.
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي نفسه:
  `GET https://quranenc.com/api/v1/translations/list` للبيانات
  الوصفية، ثم
  `GET https://quranenc.com/api/v1/translation/sura/chinese_suliman/{sura}`
  لكل سورة من 1 إلى 114، بأداة
  `tools/fetch_quranenc_translation.py` (قابلة لإعادة التشغيل
  للوفاء بشرط التحديث لأحدث إصدار قبل كل إصدار للتطبيق).
- **الشروط:** شروط إعادة نشر QuranEnc.com الستة نفسها الموثقة
  أعلاه، أعيد التحقق منها على الصفحة الرسمية
  https://quranenc.com/en يوم التنزيل («The translations may
  be downloaded and re-published under these terms and
  conditions» وقائمتها: «No modification, addition, or deletion
  of the content…» حتى «Inappropriate advertisements must not
  be included…»)، وهي تسمح بالتنزيل وإعادة النشر في تطبيق
  مجاني مع الالتزام بها: نقل حرفي لحقلي `translation` و
  `footnotes` بلا تعديل أو إضافة أو حذف، وإسناد ظاهر مع كل
  عرض (`TranslationPage` و`AyahTranslationView` وحقل
  `source.attribution` وصفحة «عن المشروع») يذكر العنوان
  والمترجم والمراجع والمصدر ورقم الإصدار 1.0.8، وإبلاغ أي
  ملاحظة إلى QuranEnc.com (لا ملاحظات حتى الآن)، وتحديث
  البيانات عند صدور إصدار أحدث، ولا إعلانات في التطبيق أصلًا.
  نص الترجمة يبقى خاضعًا لشروط QuranEnc.com ولا ينتقل إلى
  AGPL الخاصة بكود التطبيق.
- **التحويل:** إعادة هيكلة آلية فقط كالسابقات
  (`surahs[].verses[]` بحقلي `t` و`f`)، ولم يُؤخذ
  `arabic_text`. نُزّلت البيانات مرتين مستقلتين في اليوم نفسه
  وتطابقت البصمة SHA-256 بين التنزيلين حرفيًا.
- **التحقق والأعداد:** 114 سورة، 6236 مدخلًا يطابق عدد آيات
  كل سورة في `assets/quran/quran.json` سورةً سورة (تتحقق
  الأداة قبل الكتابة)، وتسلسل `sura`/`aya` متصل بلا فجوات،
  ولا مدخل فارغ، و0 مدخل له حواشٍ (الطبعة بلا حواشٍ في
  المصدر إطلاقًا، نُقلت فارغة كما هي). النص صيني مبسط فعلًا
  (حروف CJK في المداخل الـ6236 كلها، وعلامات مبسطة مثل 这
  حاضرة بكثافة ولا علامات تقليدية مقابلة).
- **الحجم والبصمة:** `chinese_suliman.json` حجمه 846,029
  بايت (نحو 0.8 MiB)، SHA-256:
  `f79e1e83bee6651bb1473af4def3587b3e75895b9873b465ab744a1096c374b7`
- **الخط:** لا خط صيني مدمج (حجمه كبير)؛ يُعرض بخط الثيم مع
  سقوط لخطوط نظام صينية مبسطة (Noto Sans CJK SC وPingFang SC
  وغيرها في `TranslationEdition.chinese.fontFamilyFallback`).
- الربط بمبدّل اللغة في `TranslationPage` (يُبنى من
  `TranslationEdition.values`، وزر «中文» يبدّل النص والاتجاه
  والإسناد) وحزمة محتوى اختيارية `translation-zh` في كتالوج
  `lib/content_packs.dart` واختبارات الطبعات الثماني في
  `test/translation_test.dart` (تحميل وبحث بمرجع سورة/آية
  وإسناد ومبدّل وفيض 320dp عند خط 200%). البحث الموحّد
  (`lib/unified_search.dart`) لا يشمل الترجمات أصلًا (لا أي
  طبعة)، فلم يُضف إليه شيء.

## ملحق 2026-12-19: الترجمة اليابانية

- **الترجمة:** Japanese Translation - Saeed Sato، ووصف صفحة
  المصدر حرفيًا: "Translated by Saeed Sato, developed under
  the supervision of the Rowwad Translation Center. The
  original translation is available for the purpose of
  expressing opinion, evaluation, and continuous
  development." هي الطبعة اليابانية الوحيدة في قائمة ترجمات
  الـAPI الرسمية يوم التنزيل. فُحصت الكورية أيضًا فلا طبعة
  كورية في القائمة إطلاقًا (78 ترجمة، لا مفتاح ولا لغة
  `ko`)، فلم يُضف شيء كوري.
- **المصدر الرقمي:** QuranEnc.com، مفتاح
  `japanese_saeedsato`:
  https://quranenc.com/en/browse/japanese_saeedsato
- **الإصدار:** 1.0.13 (آخر تحديث عند المصدر: 24/06/2026،
  كما ظهر في صفحة المصدر وقائمة الـAPI يوم التنزيل). اللغة
  `ja` والاتجاه `ltr` كما يعلنهما المصدر في قائمة
  الترجمات، ويُعرض النص باتجاه LTR في الواجهة تبعًا لذلك
  لا تخمينًا.
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي نفسه:
  `GET https://quranenc.com/api/v1/translations/list`
  للبيانات الوصفية، ثم
  `GET https://quranenc.com/api/v1/translation/sura/japanese_saeedsato/{sura}`
  لكل سورة من 1 إلى 114، بأداة
  `tools/fetch_quranenc_translation.py` (قابلة لإعادة
  التشغيل للوفاء بشرط التحديث لأحدث إصدار قبل كل إصدار
  للتطبيق).
- **الشروط:** شروط إعادة نشر QuranEnc.com الستة نفسها
  الموثقة أعلاه، أعيد التحقق منها على الصفحة الرسمية
  https://quranenc.com/en وصفحة الطبعة يوم التنزيل
  («The translations may be downloaded and re-published
  under these terms and conditions» وقائمتها: «No
  modification, addition, or deletion of the content…» حتى
  «Inappropriate advertisements must not be included…»)،
  وهي تسمح بالتنزيل وإعادة النشر في تطبيق مجاني مع
  الالتزام بها: نقل حرفي لحقلي `translation` و`footnotes`
  بلا تعديل أو إضافة أو حذف، وإسناد ظاهر مع كل عرض
  (`TranslationPage` و`AyahTranslationView` وحقل
  `source.attribution` وصفحة «عن المشروع») يذكر العنوان
  والمترجم والمصدر ورقم الإصدار 1.0.13، وإبلاغ أي ملاحظة
  إلى QuranEnc.com (لا ملاحظات حتى الآن)، وتحديث البيانات
  عند صدور إصدار أحدث، ولا إعلانات في التطبيق أصلًا. نص
  الترجمة يبقى خاضعًا لشروط QuranEnc.com ولا ينتقل إلى
  AGPL الخاصة بكود التطبيق.
- **التحويل:** إعادة هيكلة آلية فقط كالسابقات
  (`surahs[].verses[]` بحقلي `t` و`f`)، ولم يُؤخذ
  `arabic_text`. نُزّلت البيانات مرتين مستقلتين في اليوم
  نفسه وتطابقت البصمة SHA-256 بين التنزيلين حرفيًا
  (`cmp` بلا أي اختلاف).
- **التحقق والأعداد:** 114 سورة، 6236 مدخلًا يطابق عدد
  آيات كل سورة في `assets/quran/quran.json` سورةً سورة
  (تتحقق الأداة قبل الكتابة)، وتسلسل `sura`/`aya` متصل
  بلا فجوات، ولا مدخل فارغ، و3484 مدخلًا له حواشٍ منقولة
  معه. النص ياباني فعلًا (هيراغانا في 6213 مدخلًا،
  وكاتاكانا في 3565، وكانجي في 6215، ولا حروف عربية ولا
  هانغول كورية في نص الترجمة).
- **الحجم والبصمة:** `japanese_saeedsato.json` حجمه
  2,682,641 بايت (نحو 2.6 MiB)، SHA-256:
  `5a1caf930f6a601844581303a0ec90f545f1bde2778ed13044f68f9ad963af13`
- **الخط:** لا خط ياباني مدمج (حجمه كبير)؛ يُعرض بخط
  الثيم مع سقوط لخطوط نظام يابانية (Noto Sans CJK JP
  وHiragino Sans وغيرها في
  `TranslationEdition.japanese.fontFamilyFallback`) حتى
  تظهر أشكال الكانجي اليابانية لا الصينية.
- الربط بمبدّل اللغة في `TranslationPage` (يُبنى من
  `TranslationEdition.values`، وزر «日本語» يبدّل النص
  والاتجاه والإسناد) وحزمة محتوى اختيارية
  `translation-ja` في كتالوج `lib/content_packs.dart`
  واختبارات الطبعات التسع في `test/translation_test.dart`
  (تحميل وبحث بمرجع سورة/آية وإسناد ومبدّل وفيض 320dp
  عند خط 200%). البحث الموحّد
  (`lib/unified_search.dart`) لا يشمل الترجمات أصلًا (لا
  أي طبعة)، فلم يُضف إليه شيء.

## ملحق 2026-12-19: الترجمة الروسية

- **الترجمة:** Russian Translation - Rowwad Translation
  Center، ووصف صفحة المصدر حرفيًا: "Translated by the team
  of the Rowwad Translation Center, in cooperation with the
  Rabwah Dawah Association, the Islamic Content Service
  Association in Languages, and the IslamHouse.com website."
  فُحصت الطبعتان الروسيتان المنشورتان على موقع QuranEnc
  الرسمي يوم التنزيل: `russian_rwwad` (إصدار 1.0.1، آخر
  تحديث 29/03/2026) و`russian_aboadel` (Russian Translation
  by Abu Adel، إصدار 1.0.0، آخر تحديث 14/02/2026)؛ اختيرت
  الأولى لأحدثيتها وإصدارها الأعلى، وكلتاهما كاملة في API
  السور (6236 مدخلًا بلا فراغ عند الفحص).
- **غياب عن قائمة الـAPI:** قائمة
  `GET https://quranenc.com/api/v1/translations/list` يوم
  التنزيل حملت 78 ترجمة بلا أي طبعة روسية وبلا لغة `ru`،
  رغم نشر الطبعتين على الموقع الرسمي وخدمتهما في API السور
  الرسمي نفسه. لذلك تحمل أداة الجلب بيانات وصفية احتياطية
  (`FALLBACK_METADATA`) منقولة حرفيًا من صفحة الطبعة
  الرسمية، وتُستخدم فقط إن غاب المفتاح عن القائمة؛ إن ظهر
  فيها لاحقًا تقدَّم بيانات القائمة (للوفاء بشرط التحديث
  لأحدث إصدار قبل كل إصدار للتطبيق). الموقع القديم
  (old.quranenc.com) كان يسمي طبعة روّاد «(in progress)»
  بينما عنوانها على الموقع الحالي بلا ذلك، وبياناتها كاملة
  114 سورة/6236 مدخلًا كما تحقق أدناه.
- **المصدر الرقمي:** QuranEnc.com، مفتاح `russian_rwwad`:
  https://quranenc.com/en/browse/russian_rwwad
- **الإصدار:** 1.0.1 (آخر تحديث عند المصدر: 29/03/2026،
  كما ظهر في صفحة المصدر يوم التنزيل). اللغة `ru` كما
  تظهر «Ru» في صفحة الطبعة، والاتجاه `ltr` (الروسية تُكتب
  يسارًا ليمين)، ويُعرض النص باتجاه LTR في الواجهة.
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي نفسه:
  `GET https://quranenc.com/api/v1/translation/sura/russian_rwwad/{sura}`
  لكل سورة من 1 إلى 114، بأداة
  `tools/fetch_quranenc_translation.py` (قابلة لإعادة
  التشغيل للوفاء بشرط التحديث لأحدث إصدار قبل كل إصدار
  للتطبيق).
- **الشروط:** شروط إعادة نشر QuranEnc.com الستة نفسها
  الموثقة أعلاه، أعيد التحقق منها على الصفحة الرسمية
  https://quranenc.com/en وصفحة «Terms of re-publishing»
  الرسمية يوم التنزيل («The translations may be downloaded
  and re-published under these terms and conditions»
  وقائمتها: «No modification, addition, or deletion of the
  content…» حتى «Inappropriate advertisements must not be
  included…»)، وهي تسمح بالتنزيل وإعادة النشر في تطبيق
  مجاني مع الالتزام بها: نقل حرفي لحقلي `translation` و
  `footnotes` بلا تعديل أو إضافة أو حذف، وإسناد ظاهر مع كل
  عرض (`TranslationPage` و`AyahTranslationView` وحقل
  `source.attribution` وصفحة «عن المشروع») يذكر العنوان
  والناشر والمصدر ورقم الإصدار 1.0.1، وإبلاغ أي ملاحظة
  إلى QuranEnc.com (لا ملاحظات حتى الآن)، وتحديث البيانات
  عند صدور إصدار أحدث، ولا إعلانات في التطبيق أصلًا. نص
  الترجمة يبقى خاضعًا لشروط QuranEnc.com ولا ينتقل إلى
  AGPL الخاصة بكود التطبيق.
- **التحويل:** إعادة هيكلة آلية فقط كالسابقات
  (`surahs[].verses[]` بحقلي `t` و`f`)، ولم يُؤخذ
  `arabic_text`. نُزّلت البيانات مرتين مستقلتين في اليوم
  نفسه وتطابقت البصمة SHA-256 بين التنزيلين حرفيًا
  (`cmp` بلا أي اختلاف).
- **التحقق والأعداد:** 114 سورة، 6236 مدخلًا يطابق عدد
  آيات كل سورة في `assets/quran/quran.json` سورةً سورة
  (تتحقق الأداة قبل الكتابة)، وتسلسل `sura`/`aya` متصل
  بلا فجوات، ولا مدخل فارغ، و73 مدخلًا له حواشٍ منقولة
  معه. النص روسي فعلًا (سيريلية في المداخل الـ6236 كلها،
  وحروف روسية مميزة مثل ы وэ وю وя وё وщ حاضرة بكثافة،
  ولا حروف عربية في نص الترجمة؛ 8 حواشٍ فيها مقتطفات
  عربية منقولة كما هي).
- **الحجم والبصمة:** `russian_rwwad.json` حجمه 1,546,560
  بايت (نحو 1.5 MiB)، SHA-256:
  `b9f894be1fa782b552f59b7b2d0d0860c784421216d7110354eaa370ab52623c`
- **الخط:** لا خط روسي مدمج؛ يُعرض بخط الثيم/النظام
  (يحمل السيريلية) مع سقوط لنسخ عربي لمقتطفات الحواشي
  العربية (`TranslationEdition.russian.fontFamilyFallback`).
- الربط بمبدّل اللغة في `TranslationPage` (يُبنى من
  `TranslationEdition.values`، وزر «Русский» يبدّل النص
  والاتجاه والإسناد) وحزمة محتوى اختيارية
  `translation-ru` في كتالوج `lib/content_packs.dart`
  واختبارات الطبعات العشر في `test/translation_test.dart`
  (تحميل وبحث بمرجع سورة/آية وإسناد ومبدّل وفيض 320dp
  عند خط 200%). البحث الموحّد
  (`lib/unified_search.dart`) لا يشمل الترجمات أصلًا (لا
  أي طبعة)، فلم يُضف إليه شيء.

## ملحق 2026-12-19: الترجمة البرتغالية

- **الترجمة:** Portuguese Translation - Helmi Nasr، ووصف صفحة
  المصدر حرفيًا: "Translated by Dr. Helmi Nasr, developed under
  the supervision of Rowwad Translation Center". هي الطبعة
  البرتغالية الوحيدة في قائمة ترجمات الـAPI الرسمية يوم
  التنزيل (لا مفتاح برتغالي آخر ولا لغة `pt` أخرى).
- **المصدر الرقمي:** QuranEnc.com، مفتاح `portuguese_nasr`:
  https://quranenc.com/en/browse/portuguese_nasr
- **الإصدار:** 1.4.1 (آخر تحديث عند المصدر: 23/02/2026، كما
  ظهر في صفحة المصدر وقائمة الـAPI يوم التنزيل). اللغة `pt`
  والاتجاه `ltr` كما يعلنهما المصدر في قائمة الترجمات، ويُعرض
  النص باتجاه LTR في الواجهة تبعًا لذلك لا تخمينًا.
- **تاريخ التنزيل:** 2026-12-19، من الـAPI الرسمي نفسه:
  `GET https://quranenc.com/api/v1/translations/list`
  للبيانات الوصفية، ثم
  `GET https://quranenc.com/api/v1/translation/sura/portuguese_nasr/{sura}`
  لكل سورة من 1 إلى 114، بأداة
  `tools/fetch_quranenc_translation.py` (قابلة لإعادة
  التشغيل للوفاء بشرط التحديث لأحدث إصدار قبل كل إصدار
  للتطبيق).
- **الشروط:** شروط إعادة نشر QuranEnc.com الستة نفسها
  الموثقة أعلاه، أعيد التحقق منها على الصفحة الرسمية
  https://quranenc.com/en وصفحة «Terms of re-publishing»
  الرسمية يوم التنزيل («The translations may be downloaded
  and re-published under these terms and conditions»
  وقائمتها: «No modification, addition, or deletion of the
  content…» حتى «Inappropriate advertisements must not be
  included…»)، وهي تسمح بالتنزيل وإعادة النشر في تطبيق
  مجاني مع الالتزام بها: نقل حرفي لحقلي `translation` و
  `footnotes` بلا تعديل أو إضافة أو حذف، وإسناد ظاهر مع كل
  عرض (`TranslationPage` و`AyahTranslationView` وحقل
  `source.attribution` وصفحة «عن المشروع») يذكر العنوان
  والمترجم والمصدر ورقم الإصدار 1.4.1، وإبلاغ أي ملاحظة إلى
  QuranEnc.com (لا ملاحظات حتى الآن)، وتحديث البيانات عند
  صدور إصدار أحدث، ولا إعلانات في التطبيق أصلًا. نص الترجمة
  يبقى خاضعًا لشروط QuranEnc.com ولا ينتقل إلى AGPL الخاصة
  بكود التطبيق.
- **التحويل:** إعادة هيكلة آلية فقط كالسابقات
  (`surahs[].verses[]` بحقلي `t` و`f`)، ولم يُؤخذ
  `arabic_text`. نُزّلت البيانات مرتين مستقلتين في اليوم
  نفسه وتطابقت البصمة SHA-256 بين التنزيلين حرفيًا
  (`cmp` بلا أي اختلاف). محاولة التنزيل الثاني الأولى
  تعثّرت بمهلة مصافحة SSL عند المصدر ولم تُكتب أي بيانات
  منها، ثم أُعيدت المحاولة في اليوم نفسه بالأداة نفسها إلى
  مجلد مؤقت مستقل دون الكتابة فوق ملف التنزيل الأول،
  فاكتملت (114 سورة، 6236 مدخلًا، 1972 بحواشٍ، إصدار
  1.4.1) وتطابقت مع الملف المدمج حجمًا وبصمةً و`cmp`.
- **التحقق والأعداد:** 114 سورة، 6236 مدخلًا يطابق عدد
  آيات كل سورة في `assets/quran/quran.json` سورةً سورة
  (تتحقق الأداة قبل الكتابة، وأعيد التحقق آليًا بعدها)،
  وتسلسل `sura`/`aya` متصل بلا فجوات، ولا مدخل فارغ، و1972
  مدخلًا له حواشٍ منقولة معه. النص برتغالي فعلًا (علامات
  برتغالية مثل ã وõ وç وá وé وí وó وú وà وâ وê وô،
  بحروف كبيرة وصغيرة، حاضرة في 5599 مدخلًا من نص الترجمة،
  ولا حروف عربية في نص الترجمة؛ حاشيتان فيهما
  مقتطفات عربية منقولة كما هي).
- **الحجم والبصمة:** `portuguese_nasr.json` حجمه 1,233,832
  بايت (نحو 1.2 MiB)، SHA-256:
  `fc93289cc60f4ce5a4ab00e80d725ba63eb02ab3399c953b0a89d8589497a8c0`
  (بصمة التنزيلين المستقلين معًا — انظر التحويل أعلاه).
- **الخط:** لا خط برتغالي مدمج؛ يُعرض بخط الثيم (يحمل
  اللاتينية بعلاماتها) مع سقوط لنسخ عربي لمقتطفات الحواشي
  العربية (`TranslationEdition.portuguese.fontFamilyFallback`).
- الربط بمبدّل اللغة في `TranslationPage` (يُبنى من
  `TranslationEdition.values`، وزر «Português» يبدّل النص
  والاتجاه والإسناد) وحزمة محتوى اختيارية
  `translation-pt` في كتالوج `lib/content_packs.dart`
  واختبارات الطبعات الإحدى عشرة في
  `test/translation_test.dart` (تحميل وبحث بمرجع سورة/آية
  وإسناد ومبدّل وفيض 320dp عند خط 200%). البحث الموحّد
  (`lib/unified_search.dart`) لا يشمل الترجمات أصلًا (لا
  أي طبعة)، فلم يُضف إليه شيء.
