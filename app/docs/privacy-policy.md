# سياسة خصوصية «إصغاء» — مسودة قبل الإطلاق / Isghaa Privacy Policy — Pre-launch Draft

> **الحالة / Status:** مسودة مبنية على تدقيق الكود الفعلي في
> 2026-12-20 (`app/lib/` + `backend/app/`)، لا وعود مخترعة. لا توجد
> بعد خدمة تحليل إنتاجية ولا مضيف نهائي ولا جهة اتصال منشورة، فهذه
> ليست سياسة سارية على خدمة عامة. قبل أي نشر عام يجب: تسمية
> المشغّل وجهة الاتصال، وتوثيق المضيف وبلد الاستضافة وسجلات الخادم
> (IP وغيرها) ومدد الاحتفاظ، ومراجعة قانونية، وتحديث نسخة التطبيق
> (`lib/legal.dart`) وهذا الملف معًا.
>
> **Status:** A draft based on an audit of the actual code on
> 2026-12-20 (`app/lib/` + `backend/app/`), with no invented
> promises. There is no production analysis service, final host, or
> published contact yet, so this is not a policy in force for a
> public service. Before any public release: name the operator and
> contact, document the host, hosting country, server logs (IP and
> other), and retention periods, get legal review, and update the
> in-app version (`lib/legal.dart`) and this file together.

---

## العربية

### 1. الحساب اختياري والضيف كامل

الاستخدام كامل كضيف على الجهاز دائمًا، ولا شيء محجوب خلف حساب.
يوجد في الكود عميل حساب اختياري (`lib/account_auth.dart`، Supabase
Auth عبر REST) للمزامنة والعائلة لاحقًا، لكنه خامل تمامًا ما لم
يُهيَّأ البناء بعنوان مشروع ومفتاح عام عبر `--dart-define` وقت
البناء (لا مفاتيح في المصدر). عندها فقط، وبفعل صريح من المستخدم
(إنشاء حساب/تسجيل دخول)، يُرسل البريد وكلمة المرور HTTPS إلى خادم
الحساب المضبوط، وتُحفظ توكنات الجلسة وحدها في مخزن المنصة الآمن
(`isghaa.account_session.v1`؛ لا كلمة المرور أبدًا)، وتظهر في جرد
الخصوصية ويشملها «حذف كل البيانات»، ولا تدخل النسخة الاحتياطية.
مزامنة التقدم بزر صريح فقط داخل قسم الحساب ولا مزامنة تلقائية
أبدًا (`lib/progress_sync.dart` + `lib/progress_sync_page.dart`):
عند ضغط المستخدم الزر وهو مسجّل تُرفع وتُنزَّل آياته المحفوظة
وعلاماته المرجعية وآخر موضع قراءة وخطة حفظه منقّاة من إشارات
تسميع الذكاء الاصطناعي (معرّفات طلبات التحليل لا تغادر الجهاز)
وإحصاءات نشاطه اليومية المجمّعة لحسابه فقط؛ العائلة وإعدادات
التطبيق والأذكار وملحوظات الأخطاء والتسجيلات لا تُزامَن. لم
تُختبر المزامنة ضد خادم حي بعد، وجدولا الخطة/الإحصاءات
(`hifz_plan_state`/`stats_daily`) غير مطبقين على المشروع الحي
بعد فتعلن الواجهة تعذّرهما جزئيًا دون كسر باقي المزامنة، وإن
كان باقي مخطط الخادم مطبقًا (٨ جداول)، فالحساب غير مفعّل
لمستخدمين بعد.
وإن انتهى توكن الوصول المحفوظ فقد
يُرسل توكن التحديث وحده تلقائيًا عند فتح قسم الحساب لتجديد الجلسة،
بلا كلمة مرور وبلا مزامنة. عائلة الخادم الاختيارية مساحة مستقلة
بأفعال صريحة فقط (إنشاء/انضمام بدعوة/إدارة أعضاء/تحميل): تُرسل
فيها الأسماء التي تدخلها (اسم العائلة واسم العرض، واسم الطفل
المُدار وعمره الاختياري ودوره)، وبصمة كود الدعوة (والكود نفسه عند
قبوله)، وإصدار موافقة مشاركة تقدم الطفل، وملخص التقدم (آيات
محفوظة وهدف ورد ومنجزه ونقاط) ووقت تحديثه؛ ولا يُشارك ملخص طفل
إلا بموافقة صريحة مسجلة كما في نسخة التطبيق، وجدول الموافقة غير
مطبق على المشروع الحي بعد فترفض الواجهة مشاركة تقدم أي طفل حتى
تطبيقه، والعائلة غير مفعّلة لمستخدمين بعد. وملفات
العائلة المحلية والأطفال والحلقات والمعلمين المتطوعين سجلات محلية
على هذا الجهاز فقط ولا تُرفع لأي خادم. استعادة كلمة المرور وحذف الحساب
مبنيّان بتنفيذ إنتاجي (`lib/account_recovery.dart` +
`lib/account_recovery_client.dart`) لكنهما خاملان تمامًا ما لم
يُهيَّأ البناء بعنوان/مفتاح خادم الحساب وقت البناء (والاستعادة
تحتاج فوق ذلك رابط عودة HTTPS مضبوطًا وقت البناء): في بناء غير
مهيأ لا يُرسل بريد استعادة ولا يُحذف حساب والواجهة تعلن ذلك.
في بناء مهيأ وبفعل صريح منك: يُرسل بريدك لطلب الاستعادة إلى
خادم الحساب، ويُحفظ مُتحقق PKCE مؤقت في مخزن المنصة الآمن
(`isghaa.password_reset_pkce.v1`، عمره ساعتان، بنده في جرد
الخصوصية ويشمله «حذف كل البيانات» ولا يدخل النسخة الاحتياطية،
وإن كان الجرد لا يفحص حضوره الفعلي حاليًا)
ولا يُرسل منه إلا تحدّيه؛ وحذف الحساب يعيد مصادقتك بكلمة
المرور ثم يحذف الحساب وبياناته الخادمية فقط وتبقى البيانات
المحلية على الجهاز. ولم يُختبر أيٌّ من ذلك ضد خادم حي بعد؛ قبل تفعيل
الحساب لمستخدمين تُحدَّث هذه السياسة بالمضيف الفعلي وبلد
الاستضافة وما يُجمع وحقوق الحذف، وتُراجع قانونيًا.

### 2. ما يُخزَّن على جهازك

محليًا فقط، في تخزين التطبيق المحلي (SharedPreferences) وملفات
مستندات التطبيق، ويظهر في جرد الخصوصية داخل الإعدادات
(`kLocalDataRegistry` في `lib/settings.dart`):

- آخر موضع قراءة، العلامات، الآيات المعلّمة محفوظة.
- خطط الورد والحفظ والمراجعة المتباعدة وتقدمها.
- نتائج الاختبارات، تقدم دروس التجويد، سجل نشاط الإحصاءات المؤرخ.
- سجلّ ملحوظات التسميع الشخصي (`isghaa.error_stats.v1`): نوع كل
  ملحوظة وسورتها وآيتها وتاريخها ومصدرها (تحليل حقيقي لحفص أو
  علامة يدوية) وجلسات التحليل المسجلة، لإحصاءات التقدم وروابط
  دروس التجويد. النتائج التجريبية ونتائج خادم تجربة التحليل لا تدخله،
  ولا يُرسل لأي خادم؛ يدخل النسخة الاحتياطية المشفرة ويشمله
  «حذف كل البيانات»، ويمكن حذف ملحوظة واحدة أو السجلّ كله من
  صفحة الإحصاءات نفسها.
- اختيارات الإعداد الأول الاختياري (هدف الحفظ والمستوى والرواية
  الافتراضية والورد) وعلامة رؤية الترحيب، وسجلّ أسباب التذكيرات
  الهادئة وأوقاتها (القسم 7).
- إعدادات التطبيق (خط المصحف، سقف الكاش، طريقة حساب المواقيت،
  مذهب العصر)، إعدادات الإشعارات، لغة الواجهة، تصحيح التاريخ
  الهجري.
- الموقع المختار (القسم 5).
- حالة مزامنة التقدم الاختيارية (`isghaa.progress_sync.v1`: ربط
  الحساب وقواعد دمج التقدم وخطة الحفظ المنقّاة وإحصاءات النشاط
  اليومية ووقت آخر مزامنة، بلا كلمات مرور أو توكنات)، وعلامة
  إصدار مخطط البيانات المحلية.
- نسختان تلقائيتان على الجهاز من بياناتك المحلية المؤهلة (ومنها
  الموقع والعائلة والأطفال) في التخزين المحلي العادي
  (SharedPreferences) لا المشفر بكلمة مرور: نسخة ما قبل ترقية
  شكل البيانات (`isghaa.migration_backup.v1`، قبل ترقية عند تحديث
  التطبيق) ونسخة أمان قبل الاسترجاع اليدوي
  (`isghaa.pre_restore_safety.v1`، قبل أي استرجاع/تراجع يدوي).
  لا تدخلان النسخة الاحتياطية ولا تغادران الجهاز، ويمكن حذف كل
  منهما من صفحة الاسترجاع اليدوي، ويشملهما «حذف كل البيانات».
- بيانات العائلة المحلية (أفراد وتقدم كل فرد)، وضع الأطفال (اسم
  مستعار اختياري، عمر تقريبي اختياري، نجوم وتقدم، وبصمة مملّحة
  لرقم قفل الوالدين — لا الرقم نفسه)، حلقات الحفظ المحلية (أسماء
  وأعضاء وسجل إنجاز)، والمعلمون المتطوعون والحجوزات المحلية.
- عنوان ومفتاح خادم تجربة التحليل المؤقت إن أدخلتهما بنفسك في
  بناء debug أو نسخة تجربة صريحة (القسم 4)؛ مصنّفان سرّيين ولا
  يدخلان النسخة الاحتياطية أبدًا. العنوان في SharedPreferences
  والمفتاح في مخزن أسرار نظام التشغيل (ومفتاح قديم في
  SharedPreferences يُرحَّل إليه ثم يُمسح منها)، ولهوية جهاز
  التجربة خانة آمنة منفصلة عن هوية الإنتاج. في النسخة العادية
  لا توجد شاشة تجربة أصلًا، وأي عنوان/مفتاح/هوية تركها تثبيت
  تجربة سابق تُمسح تلقائيًا.
- ملفات صوت: تسجيلاتك في مجلد `recordings/`، وملفات اخترتها
  للمشغل المحلي منسوخة إلى `audio/`، ودروس محلية في `lessons/`
  إن وُجدت (القسم 3).
- حزم محتوى اختيارية (ترجمات معاني/روايات) في `content_packs/` مع
  ملف مانيفست يسجل الحزمة المثبتة وإصدارها وتثبيتها وآخر استخدام
  لها؛ التنزيل بضغطتك فقط من صفحة الحزم أو بوابة تنزيل المحتوى (القسم 8)، ولا تدخل الحزم ولا
  المانيفست النسخة الاحتياطية، ويشملها «حذف كل البيانات».

قد تشمل نسخةُ جهازك الاحتياطية (Android/iOS) بعض هذه البيانات
على أندرويد النسخ الاحتياطي التلقائي للنظام معطّل لهذا التطبيق
(`allowBackup=false`)؛ على iOS قد تشملها نسخة جهازك بحسب إعداداتك
(لا استثناءات iOS مضبوطة بعد — قرار قبل الإطلاق). توكن هوية
الجهاز وجلسة الحساب في مخزن المنصة الآمن ويظهر حضورهما في جرد
الخصوصية؛ بند مُتحقق الاستعادة في الجرد لا يفحص حضوره الفعلي
حاليًا، والجرد لا يسرد ملفات الصوت/الحزم (تُدار من شاشاتها).

### 3. التسجيل الصوتي على الجهاز

لا يُستخدم الميكروفون إلا عندما تضغط زر التسجيل بنفسك وتمنح
الإذن (`lib/recording.dart`: WAV أحادي 16kHz). يُحفظ التسجيل ملفًا
في مجلد تسجيلات التطبيق على جهازك ويبقى حتى تحذفه بنفسك من شاشة
التسميع أو عبر «حذف كل البيانات المحلية»؛ **لا يُحذف تلقائيًا بعد
التحليل**. ملفات الصوت التي تختارها من جهازك للمشغل المحلي تُنسخ
إلى مجلد التطبيق وتبقى حتى تحذفها من المشغل أو عبر «حذف كل
البيانات» الذي يشمل `audio/` و`lessons/` أيضًا (القسم 9). اختيار
ملف من جهازك (صوت أو نسخة/تصدير للاستيراد) يقرأ الملف الذي
تختاره أنت فقط عبر منتقي ملفات النظام.

لا بحث صوتيًا في التطبيق: حقول البحث نصية عادية، وإن أمليت بزر
ميكروفون لوحة مفاتيح جهازك فالإملاء خدمة جهازك/لوحة مفاتيحك وقد
يعالج الصوت على خوادم مقدّمها بحسب جهازك وإعداداتك؛ التطبيق نفسه
لا يسجّل صوت البحث ولا يتعرّف عليه ولا يتحكم في معالجة لوحة
المفاتيح ولا يضمن أنها محلية (انظر `docs/voice-search.md`).

### 4. ما يُرسل عند طلب التحليل

لا يُرفع أي صوت إلا عندما تطلب التحليل بنفسك. يُرسل حينها إلى
خدمة التحليل المضبوطة (`lib/analysis_client.dart`):

- ملف التسجيل (واسمه مشتق من اسم الملف المحلي، وهو طابع زمني).
- رقم السورة ونطاق الآيات والرواية (`hafs` فقط للتصحيح الآلي؛
  غيرها يُرفض محليًا قبل أي رفع).
- مدة الصوت عند الحاجة.
- مفتاح منع تكرار عشوائي (`Idempotency-Key`) يُولَّد في ذاكرة
  التطبيق لكل طلب تحليل منطقي ويُعاد استعماله عند إعادة محاولة
  الطلب نفسه فقط؛ لا يُحفظ على الجهاز. الخادم لا يخزّن المفتاح
  الخام ولا هويتك الخام في سجل منع التكرار، بل هاشات فقط: هاش
  المفتاح، وهاش بصمة المحتوى (SHA-256 للصوت + النطاق)، وهاش
  الهوية، مع رقم المهمة ولقطة الحصة الأصلية — لغرض وحيد هو إعادة
  مهمتك نفسها عند إعادة رفع التسجيل نفسه بلا تحليل مكرر أو خصم
  حصة ثانٍ. يُحتفظ بالسجل افتراضيًا ٢٤ ساعة
  (`ISGHAA_IDEMPOTENCY_RETENTION_SECONDS`، والنافذة الفعلية مقيدة
  باحتفاظ نتيجة المهمة) ثم يُحذف؛ والنسخة المكررة من الصوت
  تُحذف فورًا ولا تُخزَّن أبدًا.
- وعند أول تحليل فقط: تسجيل هوية جهاز مجهولة لدى خدمة التحليل
  (`POST /v1/devices/register` بلا جسم وبلا بيانات شخصية؛ المعرّف
  عشوائي يولّده الخادم). يُحفظ التوكن في مخزن المنصة الآمن على
  جهازك (Android KeyStore / iOS Keychain) ويُرفق
  `Authorization: Bearer` بطلبات التحليل والمهام للحصة اليومية
  وملكية المهمة، وينتهي بعد مدة يحددها الخادم (افتراضيًا ٣٠ يومًا)
  فيُعاد التسجيل بهوية جديدة. لا تسجيل عند فتح التطبيق ولا عند
  فحص الصحة ولا بلا تحليل، ولا يُرسل معرّف `X-Client-Id` القديم
  مع توكن الجهاز. التوكن لا يدخل النسخ الاحتياطي/التصدير ولا
  السجلات؛ و«حذف كل البيانات» يمسحه من المخزن الآمن ويبطل نسخة
  عميل التحليل في الذاكرة.

لا يُرسل موقعك ولا تقدمك ولا بيانات عائلتك/أطفالك مع طلب التحليل.
العنوان الافتراضي في الكود محلي للتطوير في debug فقط (`10.0.2.2:8000`)؛ لا خدمة
إنتاج مضبوطة بعد؛ خارج debug يفرض الكود HTTPS لعنوان الباك إند
ويرفض غيره محليًا قبل أي رفع، ويجب توثيق عنوان الإنتاج هنا قبل
الإطلاق.

في بناء debug أو نسخة تجربة صريحة فقط، إن أدخلت بنفسك عنوان
خادم تجربة مؤقت (مثل جلسة Kaggle تشغّلها بنفسك) ومفتاحه في
«إعدادات تجربة التحليل»، يُحفظان على جهازك فقط ويُرسل الصوت +
نطاق الآيات إلى ذلك العنوان الذي اخترته أنت، عبر HTTPS فقط،
بمفتاح بوابة `X-API-Key` وهوية جهاز تجربة منفصلة ومفتاح منع
تكرار `Idempotency-Key`، وبعقد الباك إند نفسه (تسجيل جهاز ثم
مهمة تحليل ومتابعتها). بلا إدخال لا يُرسل شيء لأي مكان.
واختبار الاتصال بضغطتك يتصل بالعنوان بمفتاح البوابة وبلا صوت،
فيكشف عنوان IP كأي طلب شبكة. هذه ليست خدمة إنتاج ولا يجوز
تقديمها للمستخدمين كذلك، ونتيجة التجربة لا تغذّي خطة الحفظ
ولا إحصاءات الأخطاء.

### 5. ماذا يفعل الباك إند الحالي بالصوت والبيانات

الباك إند الحالي (`backend/app/main.py`)، بصدق كامل:

- يخزّن جسم الطلب مؤقتًا أثناء الرفع (ذاكرة حتى 1MiB ثم ملف
  مؤقت يُغلق بنهاية الطلب)، ويكتب الصوت ملفًا مؤقتًا أثناء
  الانتظار في الطابور والتحليل، ثم يحذفه عند انتهاء المهمة
  نجاحًا أو فشلًا، وكذلك
  عند رفض الطلب (حجم/مدة/صيغة/نطاق/رواية) أو امتلاء الطابور،
  ويعيد علم `audio_deleted` في رد المهمة.
- الكود نفسه لا يكتب الصوت في قاعدة بيانات ولا يسجّله في
  سجلّات، ولا يستدعي أي خدمة تحليلات/تتبّع خارجية. النموذج
  يحلّل الملف المؤقت ولا يحتفظ به بحسب عقد `ModelPort`.
- نتيجة المهمة (نطاق الآيات، الأخطاء المكتشفة، الطوابع الزمنية،
  معرّف هوية الجهاز) تُحفظ لقراءتها ثم تُحذف تلقائيًا بعد مدة
  احتفاظ قصيرة (`ISGHAA_JOB_RETENTION_SECONDS`، ساعة افتراضيًا)؛
  وعدّادات الحصة اليومية (هوية + يوم + دقائق) تُحذف بعد نافذة
  الاسترداد (~48 ساعة: TTL في Redis، ومسح يومي في الذاكرة
  وPostgres). افتراضيًا هذا في ذاكرة عملية الخادم، واختياريًا في
  مخزن دائم Redis/Postgres (بلا صوت أبدًا) إن فعّله المشغّل.
- عنوان IP الخاص باتصالك يُستخدم داخل ذاكرة العملية فقط لحدّ
  معدل الطلبات/التسجيل (طوابع زمنية لنافذة 60 ثانية لكل
  IP+هوية، تُنظَّف بعدها)؛ لا يُكتب في قاعدة بيانات ولا في
  سجلّات التطبيق. سجلّات التطبيق نفسها تسجل معرّفات مهام وأخطاء
  تشغيلية، لا صوتًا ولا توكنات ولا عناوين IP؛ لكن سجل وصول خادم
  الويب (uvicorn) وأي وسيط/مضيف يعتمد على إعداد التشغيل ويجب
  توثيقه قبل الإطلاق.
- مقاييس تشغيلية مجمعة فقط (عدّادات طلبات/أخطاء بأنواع ثابتة،
  بلا هويات ولا معرّفات مهام ولا مسارات خام) خلف بوابة محلية/
  مفتاح. وإن فعّل المشغّل قائمة إبطال أجهزة فهي بصمات SHA-256
  لمعرّفات أجهزة مبطلة في ملف على المضيف، لا المعرّفات نفسها.
- إن توقفت العملية قسرًا أثناء مهمة فقد يبقى الملف المؤقت: مسح
  اليتامى عند الإقلاع التالي يعمل فقط إن ضبط المشغّل مجلدًا
  مؤقتًا مخصصًا (`ISGHAA_TMP_DIR`)؛ وبلا ضبطه يبقى الملف في مجلد
  النظام المؤقت حتى تنظيفه، فلا ندّعي حذفًا تلقائيًا عندها.
- حدود حالية افتراضية: حجم صوت 10MiB، مدة 180 ثانية، حصة 30
  دقيقة محللة يوميًا لكل معرّف حصة (تجاوزها يخفض الأولوية ولا
  يرفض)، وكلها قابلة للضبط بمتغيرات بيئة.
- سجلات أي مضيف/وسيط مستقبلي (عناوين IP، توقيتات، أحجام طلبات)
  خارج هذا الكود؛ يجب توثيقها هنا قبل الإطلاق، ولا ندّعي غيابها.

### 6. الموقع

اختياري تمامًا: لا يُطلب الإذن إلا عندما تضغط «استخدام موقعي
الحالي» بنفسك (`lib/location.dart`)، قراءة واحدة بدقة متوسطة بلا
تتبّع مستمر، وتُقرَّب الإحداثيات لثلاث خانات عشرية (~100 متر)
قبل حفظها على جهازك لمواقيت الصلاة والقبلة فقط. لا يُرسل الموقع
لأي خادم من التطبيق الحالي. البديل دائمًا: مدينة مختارة أو
إحداثيات يدوية بلا إذن، أو الافتراضي (القاهرة).

### 7. الإشعارات

إشعارات الأذان والورد والتذكيرات الهادئة الاختيارية (مراجعة
مستحقة أو ورد متأخر، بحد أقصى إشعارين في اليوم) محلية مجدولة على
جهازك (`flutter_local_notifications`)، بلا خادم دفع وبلا معرّف
دفع. تُحسب من مواقيت مكانك المختار وخططك وإعداداتك المحلية،
ويُحفظ سجلّ صغير بأسباب التذكيرات الهادئة وأوقاتها على الجهاز
فقط لمنع تكرار السبب نفسه. تتحكم فيها من الإعدادات وأذونات
النظام (الإشعارات، والجدولة الدقيقة على أندرويد، وإعادة الجدولة
بعد إعادة التشغيل).

### 8. لا إعلانات ولا تتبّع ولا بيع بيانات؛ الشبكة الأخرى

الكود الحالي لا يحتوي حزم إعلانات أو تحليلات أو تتبّع أو تقارير
أعطال خارجية (انظر `pubspec.yaml`)، ولا يبيع بيانات. المحتوى
الديني مدمج في التطبيق ويعمل دون شبكة. بث/تنزيل تسجيلات القراء
غير مفعّل (كل القراء `LicenseStatus.unverified` ومنفذ التنزيل
يرفض) فلا اتصال بمصدر صوت خارجي للقراء حاليًا؛ قبل تفعيله يجب
توثيق المصدر وما يراه (مثل IP وطلبات الملفات) هنا. وتنزيل حزم
المحتوى الاختيارية (ترجمات/روايات) مفعّل من صفحة الحزم أو بوابة تنزيل المحتوى
وبضغطتك: تُجلب الملفات عبر HTTPS من `isghaa.vercel.app/packs`
(استضافة Vercel لموقع المشروع) وتُتحقق بصمة SHA-256 لكل ملف قبل
تثبيته، دون حساب أو معرّف تتبّع؛ لكن طلب التنزيل يكشف للمضيف
عنوان IP والحزمة المطلوبة (لغة/رواية) وتوقيتها وبيانات طلب
الشبكة المعتادة، وتُحفظ الملفات والمانيفست على جهازك (القسم 2).
المصحف (حفص) والأذكار والصلاة وترجمتا الإنجليزية والإندونيسية
مضمّنة في التطبيق وتعمل دون اتصال؛ بقية الترجمات والروايات
تُنزَّل مرة واحدة بضغطتك ثم تعمل دون اتصال، وإن حُذفت حزمتها أو
تلفت طُلب تنزيلها من جديد، ولا يُعرض بديل من لغة أو رواية أخرى
مكانها. لا روابط
خارجية تُفتح من التطبيق الحالي سوى ما يختاره المستخدم خارجيًا؛
روابط المصادر في «حول» نصوص معروضة.

### 9. النسخ الاحتياطي والتصدير والحذف والتحكم

- النسخة الاحتياطية المحلية من الإعدادات ملف **مشفّر بكلمة سر**
  يختارها المستخدم بتشفير قياسي (Argon2id + XChaCha20-Poly1305،
  صيغة v2 موثقة في `docs/encrypted-backup-format.md`) يشمل
  بياناتك المحلية المعروفة (ومنها الموقع والعائلة والأطفال
  والحلقات والمتطوعون) ولا يشمل أبدًا عنوان/مفتاح خادم التجربة
  ولا توكن هوية الجهاز ولا ملفات الصوت نفسها ولا حزم المحتوى
  ومانيفستها (بيانات تنزيلات قراء وصفية فقط إن رُبط المدير). نسيان كلمة السر = تعذر الاستعادة نهائيًا؛ احفظ الملف
  وكلمة السر منفصلين. النسخ القديمة غير المشفّرة (v1) تُستورد
  للترحيل فقط مع تحذير صريح ولا تُنشأ من جديد. أي ملف تشاركه
  بنفسك يخرج عن سيطرة التطبيق.
- تصدير العائلة منفصل ومحمي بكلمة مرور بتشفير قياسي (Argon2id +
  ChaCha20-Poly1305، صيغة v2؛ v1 القديمة للاستيراد فقط). نسيان
  كلمة المرور = تعذر الاستيراد.
- تقرير تقدم PDF من صفحة الإحصاءات يُنشأ محليًا على الجهاز من
  بيانات التقدم المحلية ولا يُرفع إلى خادم، لكنه ملف **غير
  مشفَّر** من يصله يقرأه. أسماء الأبناء وتقدمهم من قسم العائلة
  لا تدخله إلا إن فتحت خيار تضمينها صراحة في حوار التصدير
  (مغلق افتراضيًا، وبلا أعمار)، واسم الملف وبياناته الوصفية بلا
  أسماء أشخاص. تحفظه أنت عبر نظام التشغيل، أو تشاركه بزر صريح
  يفتح ورقة مشاركة النظام فتختار الوجهة بنفسك؛ لا مشاركة
  تلقائية أبدًا، ولا يُرسل شيء قبل اختيارك وجهة في الورقة.
  لمشاركة النظام تُكتب نسخة مؤقتة واحدة في ذاكرة التطبيق
  المؤقتة (cache) حتى يقرأها التطبيق المستلم: تُحذف عند إلغاء
  الورقة، وتُنظَّف النسخ السابقة عند مشاركة لاحقة، ويشملها
  «حذف كل البيانات»، وقد يمسحها النظام مع الذاكرة المؤقتة.
  حذف نسخ التقرير التي حفظتها أو أرسلتها مسؤوليتك، و«حذف كل
  البيانات» لا يصل إلى ملفات حفظتها خارج التطبيق أو وصلت
  إلى غيرك.
- من الإعدادات ترى جرد ما هو محفوظ فعلًا، وتستطيع «حذف كل
  البيانات المحلية» بتأكيد مزدوج: يحذف كل مفاتيح التخزين المحلي
  بما فيها الأسرار والمفاتيح غير المعروفة، وتوكن هوية الجهاز من
  المخزن الآمن، ومجلدات `recordings/` و`audio/` و`lessons/`
  و`content_packs/`، وملفي تصدير العائلة والنسخة الاحتياطية داخل
  مستندات التطبيق، ونسخة تقرير PDF المؤقتة لمشاركة النظام في
  ذاكرة التطبيق المؤقتة،
  ويلغي الإشعارات المجدولة، ويحذف تنزيلات القراء إن كان مديرها
  مربوطًا بهذه الشاشة، مع تقرير صادق بما نجح وفشل وما لم يُربط.
- **حدود الحذف الحالية:** لا يشمل نسخًا صنعتها خارج التطبيق،
  ولا نسخة نظام التشغيل الاحتياطية. حذف التطبيق يخضع لسلوك نظام
  التشغيل. «حذف كل البيانات» يمسح جلسة الحساب ومُتحقق الاستعادة محليًا لكنه لا يحذف الحساب نفسه على الخادم (حذف الحساب تدفق مستقل في قسم الحساب، خامل في بناء غير مهيأ بخادم حساب)؛ بيانات خادم التحليل
  تنتهي بمدد القسم 5، ولا توجد آلية طلب حذف خادمية بعد — تُبنى
  قبل الإطلاق إن بقي أي احتفاظ خادمي أطول.

### 10. الأطفال

وضع الأطفال محلي بالكامل: اسم مستعار اختياري وعمر تقريبي اختياري
(3–17) وتقدم ونجوم على الجهاز، بلا حساب طفل ولا محادثة ولا
إعلانات ولا مقارنة/ترتيب ولا عقاب. قفل الوالدين برقم سري تُحفظ
بصمته المملّحة المكررة فقط. بيانات العائلة المحلية يدخلها وليّ الأمر على
الجهاز نفسه ولا تُرفع لخادم؛ عائلة الخادم الاختيارية وملخص تقدم
الطفل بموافقة مسجلة موصوفان في القسم 1 وغير مفعّلين لمستخدمين
بعد. أي جلسات معلمين
حقيقية مستقبلًا تحتاج قواعد حماية قاصرين خادمية وتحديث هذه
السياسة قبل التفعيل.

### 11. تغيّرات مستقبلية

تفعيل الحساب الاختياري لمستخدمين والمزامنة وبث القراء وجلسات المعلمين
المباشرة وخدمة التحليل الإنتاجية غير مفعّلة لمستخدمين بعد (بعض
عميلها موجود خاملًا بلا إعداد بناء). قبل تفعيل
أيٍّ منها: تحديث هذه السياسة بما يُجمع فعلًا وأين يُحفظ ومدة
حفظه وحقوق الحذف والجهات المعالجة، وإعلام المستخدم داخل
التطبيق، ومراجعة قانونية.

### ملحق تدقيق (للمطورين، ليس جزءًا من نص المستخدم)

| الادعاء | مصدره في الكود |
|---|---|
| حساب اختياري ومزامنة تقدم بزر صريح واستعادة/حذف حساب خاملة بلا إعداد بناء، لا مزامنة تلقائية/تحليلات/إعلانات | `lib/account_auth.dart` + `lib/account_recovery_client.dart` (dart-define فقط، PKCE في مخزن آمن ساعتين)؛ `local_store.dart`/`family.dart`/`kids.dart`/`circles.dart`/`volunteers.dart` محلية |
| التخزين المحلي وجرده | `kLocalDataRegistry` في `lib/settings.dart` |
| التسجيل محلي ولا يُحذف تلقائيًا | `lib/recording.dart` (`recordings/`، حذف يدوي)؛ لا حذف بعد `analyzeRecording` |
| رفع التحليل وحقوله | `lib/analysis_client.dart` (`/v1/analyze`، `X-Client-Id` اختياري) |
| خادم تجربة التحليل HTTPS ومحلي | `lib/dev_endpoint.dart` + `lib/trial_gate.dart` (بوابة بناء، فرض https، عنوان في SharedPreferences ومفتاح في مخزن آمن) |
| حذف صوت الخادم + احتفاظ قصير بالنتيجة | `backend/app/main.py` (spool جسم الطلب، `unlink`، مسح يتامى عند الإقلاع بشرط `ISGHAA_TMP_DIR`، `prune_finished`)؛ مخزن دائم اختياري بلا صوت |
| الموقع اختياري ومقرّب ولا يُرسل | `lib/location.dart` (3 خانات، دقة متوسطة، بفعل المستخدم) |
| إشعارات محلية بلا دفع | `lib/notifications.dart` + أذونات AndroidManifest/Info.plist |
| القراء غير مفعّلين | `lib/reciters.dart` (`unverified`، منفذ رافض) |
| نسخة مشفرة/تصدير عائلة مشفر | `lib/settings.dart` (Argon2id+XChaCha20-Poly1305 v2، v1 صريحة للترحيل فقط) / `lib/family.dart` (Argon2id+ChaCha20-Poly1305 v2) |
| حذف شامل وحدوده | `wipeAllLocalData`/`kWipedDocumentDirs` في `lib/settings.dart` (recordings/audio/lessons/content_packs) |
| حزم المحتوى مفعّلة من المصدر المنشور ومانيفستها محلي | `lib/content_packs.dart` (`production` على `kContentPackBaseUri`، بصمة SHA-256، `content_packs/manifest.json`) |
| مفتاح منع التكرار ذاكرة عميل، والخادم يحتفظ بهاشاته فقط | `lib/analysis_client.dart` (`Idempotency-Key`)؛ `backend/app/idempotency.py` (هاش مفتاح/بصمة/هوية، احتفاظ افتراضي 24h)؛ خادم التجربة يشغّل الباك إند نفسه فيحترمه |
| IP لحد المعدل ذاكرة فقط، مقاييس مجمعة | `_RateLimiter` و`_count_http` في `backend/app/main.py`؛ `backend/app/metrics.py` |
| احتفاظ الحصة ~48 ساعة بكل المخازن | `backend/app/quota.py` (مسح يومي)، `redis_store.py` (TTL 48h)، `postgres_store.py` (`prune_old`) |
| مفاتيح/مجلدات مسجلة كلها | `test/privacy_registry_guard_test.dart` يمسح `lib/` مقابل السجلّ وقائمة الحذف؛ حضور هوية الجهاز/جلسة الحساب يُفحص في `settings_page.dart`، وحضور مُتحقق PKCE لا يُفحص حاليًا |
| عائلة خادم اختيارية وحقولها وموافقة الطفل | `lib/family_sync.dart` (أسماء/عمر اختياري/دور، بصمة دعوة، إصدار موافقة، ملخص)؛ خاملة بلا إعداد وجدول الموافقة غير مطبق حيًا |
| نسختا ما قبل الترقية/الاسترجاع المحليتان | `lib/data_migrations.dart` + `lib/backup_restore.dart` (SharedPreferences عادية، خارج النسخة الاحتياطية، حذف يدوي/شامل) |

**فجوات قبل الإطلاق:** مضيف/مشغّل/اتصال/قانون وسجلات المضيف
(ومنها سجل وصول uvicorn بحسب إعداد التشغيل)؛ استثناءات نسخ iOS
الاحتياطي؛ سجلات مضيف حزم المحتوى (Vercel) ومدد احتفاظها؛ آلية حذف/طلبات
بيانات خادمية؛ مراجعة قانونية وشرعية. (إدخال خادم التجربة خلف بوابة بناء
debug/نسخة تجربة ويُمسح خارجها؛ HTTPS مفروض؛ احتفاظ النتائج
قصير ومجدول.)

---

## English

### 1. Optional account, complete guest use

Guest use on the device is always complete, and nothing is locked
behind an account. The code contains an optional account client
(`lib/account_auth.dart`, Supabase Auth over REST) for later sync
and family features, but it is fully inactive unless the build is
configured with a project URL and public key via `--dart-define`
at build time (no keys in source). Only then, and only by the
user's explicit action (create account / sign in), are email and
password sent over HTTPS to the configured account server, and
only the session tokens are kept in platform secure storage
(`isghaa.account_session.v1`; never the password), shown in the
privacy inventory, covered by "Delete all data", and never
included in the backup. Progress sync is by explicit button only
inside the account section, never automatic
(`lib/progress_sync.dart` + `lib/progress_sync_page.dart`): when
the signed-in user taps it, only their memorized ayahs, bookmarks,
last reading position, their memorization plan stripped of AI
tasmee signals (analysis job ids never leave the device), and
their daily aggregated activity statistics for their account are
uploaded and downloaded; family, app settings, adhkar, error
notes, and recordings are not synced. Sync has not been tested
against a live server yet, and the plan/statistics tables
(`hifz_plan_state`/`stats_daily`) are not applied to the live
project yet, so the interface declares that part unavailable
without breaking the rest of sync; although the rest of the
server schema is applied (8 tables), accounts are not enabled
for users yet.
If a saved access token has
expired, opening the account section may automatically send the
refresh token alone to renew the session, with no password and
no sync. The optional server family is a separate space with
explicit actions only (create/join by invite/manage
members/load): it sends the names you enter (family and display
names, a managed child's name, optional age, and role), the
invite-code fingerprint (and the code itself when accepting),
the child progress-sharing consent version, and the progress
summary (memorized ayahs, wird target and done, points) with
its update time; a child summary is shared only with recorded
explicit consent as in the in-app text, the consent table is
not applied to the live project yet so the interface refuses
sharing any child progress until it is, and the family is not
enabled for users yet. Local family, kids, circles, and
volunteer-teacher records are local records on this device only
and are never uploaded to any server. Password recovery and account deletion are built with a
production implementation (`lib/account_recovery.dart` +
`lib/account_recovery_client.dart`) but are fully inactive
unless the build is configured with the account server URL/key
at build time (recovery additionally needs a build-time HTTPS
return link): in an unconfigured build no recovery email is
sent, no account is deleted, and the interface says so. In a
configured build, by your explicit action only: your email is
sent to the account server for the recovery request, and a
temporary PKCE verifier is kept in platform secure storage
(`isghaa.password_reset_pkce.v1`, two-hour lifetime, listed in
the privacy inventory, covered by "Delete all data", never in
backups, though the inventory entry does not currently check
its actual presence) of which only its challenge is sent; account deletion
re-authenticates you with your password, then deletes only the
account and its server data while local data stays on the
device. None of this has been tested against a live server
yet; before the account is enabled
for users, this policy will be updated with the actual host,
hosting country, what is collected, and deletion rights, and
reviewed legally.

### 2. What is stored on your device

Locally only, in the app's local storage (SharedPreferences) and
app documents, listed in the privacy inventory in Settings
(`kLocalDataRegistry` in `lib/settings.dart`):

- Last reading position, bookmarks, ayahs marked memorized.
- Wird, memorization, and spaced-review plans and progress.
- Quiz results, tajweed lesson progress, dated statistics log.
- Your personal recitation-note log (`isghaa.error_stats.v1`): each
  note's kind, surah, ayah, date, and source (real Hafs analysis or
  a manual mark), plus recorded analysis sessions, for progress
  statistics and tajweed lesson links. Experimental and
  development-tunnel results never enter it, and it is never sent
  to any server; it is included in the encrypted backup, covered by
  "Delete all data", and a single note or the whole log can be
  deleted from the statistics page itself.
- Your optional first-setup choices (memorization goal, level,
  default riwaya, and wird), the welcome-seen marker, and the
  gentle-reminder reason/time ledger (section 7).
- App settings (mushaf font, cache cap, prayer calculation
  method, Asr madhab), notification settings, interface
  language, Hijri date correction.
- Your chosen location (section 6).
- The optional progress-sync state (`isghaa.progress_sync.v1`:
  account binding, merge bases, the stripped memorization plan,
  daily activity statistics, and last sync time, with no
  passwords or tokens), and the local data-schema version marker.
- Two automatic on-device copies of your eligible local data
  (including location, family, and kids data) in ordinary local
  storage (SharedPreferences), not password-encrypted: a
  pre-upgrade copy (`isghaa.migration_backup.v1`, before a data
  layout upgrade when the app updates) and a pre-restore safety
  copy (`isghaa.pre_restore_safety.v1`, before any manual
  restore/undo). Neither enters backups or leaves the device,
  each can be deleted from the manual-restore page, and
  "Delete all data" covers both.
- Local family data (members and each member's progress), kids
  mode (optional nickname, optional approximate age, stars and
  progress, and a salted fingerprint of the parent-lock PIN —
  not the PIN itself), local memorization circles (names,
  members, achievement log), and local volunteer teachers and
  bookings.
- A temporary analysis-trial server address and key if you
  enter them yourself in a debug build or an explicit trial
  build only (section 4); classified secret and never in
  backups. The address is in SharedPreferences and the key in
  the OS secret store (an older key in SharedPreferences is
  migrated there, then wiped from it), with a separate secure
  slot for the trial device identity, apart from the production
  identity. The ordinary build has no trial screen at all, and
  any address/key/identity left by an earlier trial install is
  wiped automatically.
- Audio files: your recordings in `recordings/`, files you
  picked for the local player copied into `audio/`, and local
  lessons in `lessons/` if present (section 3).
- Optional content packs (meaning translations / riwayat) in
  `content_packs/` with a manifest recording the installed pack,
  its version, pin state, and last use; downloading happens at your tap only, from the packs page or a content download gate (section 8), packs and manifest never enter
  backups, and "Delete all data" covers them.

On Android the OS automatic backup is disabled for this app
(`allowBackup=false`); on iOS your device backup may include some
of this data depending on your settings (no iOS exclusions are set
yet — a pre-launch decision). The device identity token and
account session live in platform secure storage and their
presence is shown in the privacy inventory; the recovery
verifier entry does not currently check its actual presence,
and the inventory does not list audio files or packs (managed
from their own screens).

### 3. Voice recording on the device

The microphone is used only when you press record yourself and
grant permission (`lib/recording.dart`: 16kHz mono WAV). The
recording is saved as a file in the app's recordings folder on
your device and stays until you delete it from the tasmee screen
or via "Delete all local data"; **it is not auto-deleted after
analysis**. Audio files you pick for the local player are copied
into the app folder and remain until you delete them from the
player or via "Delete all data", which also covers `audio/` and
`lessons/` (section 9). Picking a file from your device (audio,
or a backup/export to import) reads only the file you choose via
the system file picker.

The app has no voice search: search fields are plain text fields,
and if you dictate with your device keyboard's microphone button,
dictation is your device/keyboard service and may process audio
on its provider's servers depending on your device and settings;
the app itself does not record or recognize search audio, does
not control keyboard processing, and does not guarantee it is
local (see `docs/voice-search.md`).

### 4. What is sent when you request analysis

No audio is uploaded unless you request analysis yourself. Then
the app sends to the configured analysis service
(`lib/analysis_client.dart`):

- The recording file (its name derives from the local filename,
  a timestamp).
- Surah, ayah range, and riwaya (`hafs` only for AI correction;
  others are rejected locally before any upload).
- Audio duration when needed.
- A random anti-duplicate key (`Idempotency-Key`) generated in
  app memory per logical analysis request and reused only when
  retrying that same request; it is not stored on the device.
  The server stores neither the raw key nor your raw identity in
  its anti-duplicate record — only hashes (key hash, content
  fingerprint hash of audio + range, identity hash) with the job
  id and original quota snapshot, solely so re-uploading the same
  recording returns your original job with no duplicate analysis
  or second quota charge. The record is kept 24 hours by default
  (`ISGHAA_IDEMPOTENCY_RETENTION_SECONDS`; the effective window
  is also bounded by job-result retention) and then deleted; a
  duplicate copy of the audio is deleted immediately and never
  stored.
- And only at your first analysis: registration of an anonymous
  device identity with the analysis service
  (`POST /v1/devices/register` with no body and no personal data;
  the identifier is random and server-generated). The token is
  kept in your platform secure storage (Android KeyStore / iOS
  Keychain) and attached as `Authorization: Bearer` to analysis
  and job requests for the daily quota and job ownership; it
  expires after a server-set period (30 days by default), after
  which a fresh identity is registered. Nothing is registered
  when you merely open the app, check health, or skip analysis,
  and the legacy `X-Client-Id` is not sent alongside the device
  token. The token never enters backups/exports or logs;
  "Delete all data" clears it from secure storage and invalidates
  the analysis client's in-memory copy.

Your location, progress, and family/kids data are not sent with
an analysis request. The default address in code is a local
development one (`10.0.2.2:8000`, debug only); no production
service is configured yet. Outside debug the code enforces an
HTTPS backend address and refuses anything else locally before any
upload; the production address must be documented here before
launch.

In a debug build or an explicit trial build only, if you enter
a temporary trial-server address (such as a Kaggle session you
run yourself) and its key in "Analysis trial settings"
yourself, they are stored only on your device and audio plus
ayah range go to the address you chose, over HTTPS only, with
an `X-API-Key` gateway key, a separate trial device identity,
and an `Idempotency-Key`, under the backend contract itself
(device registration, then an analysis job and its polling).
With nothing entered, nothing is sent anywhere. The connection
test, at your tap, contacts the address with the gateway key
and no audio, revealing your IP as any network request does.
That is not a production service and must not be presented to
users as one, and a trial result feeds neither the memorization
plan nor error statistics.

### 5. What the current backend does with audio and data

The current backend (`backend/app/main.py`), in full honesty:

- The request body is spooled while it uploads (memory up to
  1 MiB, then a temp file closed at the end of the request),
  and uploaded audio is written to a temporary file while
  queued and analyzed, then deleted when the job finishes
  (success or
  failure), and also on rejection (size/duration/format/range/
  riwaya) or a full queue, returning an `audio_deleted` flag.
- The code itself does not put audio in a database, log it, or
  call any external analytics/tracking service. The model
  analyzes the temp file and does not retain it under the
  `ModelPort` contract.
- The job result (ayah range, detected errors, timestamps,
  device identity) is kept so it can be read, then deleted
  automatically after a short retention
  (`ISGHAA_JOB_RETENTION_SECONDS`, one hour by default); daily
  quota counters (identity + day + minutes) are deleted after
  the refund window (~48 hours: a TTL in Redis, a daily sweep in
  memory and Postgres). By default this lives in server process
  memory, optionally in a durable Redis/Postgres store (never
  with audio) if the operator enables it.
- Your connection's IP address is used only in process memory
  for request/registration rate limiting (timestamps in a
  60-second window per IP+identity, cleaned up afterwards); it
  is not written to a database or to the application logs. The
  application logs record job identifiers and operational
  errors, not audio, tokens, or IP addresses; but the web
  server's access log (uvicorn) and any proxy/host depend on the
  run configuration and must be documented before launch.
- Operational metrics are aggregate only (request/error counters
  by fixed type, no identities, job ids, or raw paths) behind a
  local/key gate. If the operator enables a device-revocation
  list, it holds SHA-256 hashes of revoked device identifiers in
  a host file, not the identifiers themselves.
- If the process is killed mid-job, the temp file may remain:
  the orphan sweep at next startup runs only if the operator
  configured a dedicated temp directory (`ISGHAA_TMP_DIR`);
  without one the file stays in the system temp folder until
  that is cleaned, so no automatic deletion is claimed then.
- Current default limits: 10MiB audio, 180 seconds, 30 analyzed
  minutes/day per quota identifier (exceeding lowers priority,
  never rejects), all configurable via environment variables.
- Any future host/proxy logs (IP addresses, timings, request
  sizes) are outside this code; they must be documented here
  before launch, and we do not claim they are absent.

### 6. Location

Fully optional: permission is requested only when you press
"Use my current location" yourself (`lib/location.dart`), one
medium-accuracy reading with no continuous tracking, coordinates
rounded to three decimal places (~100 m) before saving on your
device for prayer times and qibla only. The current app does not
send location to any server. Alternatives always exist: a chosen
city or manual coordinates with no permission, or the default
(Cairo).

### 7. Notifications

Adhan, wird, and optional gentle smart reminders (a due review or
a behind wird, at most two a day) are local, scheduled on your
device (`flutter_local_notifications`), with no push server and no
push identifier. They are computed from your chosen place's prayer
times, your plans, and your local settings; a small on-device
ledger of smart-reminder reasons and times prevents repeats. You
control them in Settings and OS permissions (notifications, exact
alarms on Android, rescheduling after reboot).

### 8. No ads, tracking, or data sale; other network use

The current code contains no advertising, analytics, tracking, or
external crash-reporting packages (see `pubspec.yaml`) and does
not sell data. Religious content is bundled and works offline.
Reciter streaming/downloads are not enabled (all reciters
`LicenseStatus.unverified`, download port refuses), so there is
currently no connection to an external reciter-audio source;
before enabling it, the source and what it sees (such as IP and
file requests) must be documented here. Optional content-pack
downloads (translations/riwayat) are enabled from the packs page
or a content download gate, at your tap only: files are fetched over HTTPS from
`isghaa.vercel.app/packs` (the project site hosting on Vercel)
and every file is verified by its SHA-256 fingerprint before
install, with no account or tracking identifier; but a download
request reveals to the host your IP address, the requested pack
(language/riwaya), its timing, and ordinary network request
data, and the files and manifest are stored on your device
(section 2). The mushaf (Hafs), adhkar, prayer times and the
English and Indonesian translations are bundled in the app and
work offline; the other translations and riwayat download once
at your tap and then work offline, and if a pack is deleted or
corrupt you will be asked to download it again — no other
language or riwaya is shown in its place. Source links on the
About page are displayed text; the current app opens no external
links on its own.

### 9. Backups, exports, deletion, and control

- The local backup from Settings is a **password-encrypted** file
  using standard encryption (Argon2id + XChaCha20-Poly1305, format
  v2 documented in `docs/encrypted-backup-format.md`) containing
  your known local data (including location, family, kids,
  circles, volunteers), never the development-tunnel address/key,
  never the device identity token, never the audio files
  themselves, and never content packs or their manifest
  (reciter-download metadata only if the manager is connected). Forgetting the password makes restore
  impossible; keep the file and password separate. Old
  unencrypted backups (v1) import for migration only, with an
  explicit warning, and are never created again. Any file you
  share yourself leaves the app's control.
- Family export is separate and password-protected with standard
  encryption (Argon2id + ChaCha20-Poly1305, format v2; legacy v1
  is import-only). Forgetting the password makes import
  impossible.
- The progress-report PDF from the statistics page is created
  locally on the device from local progress data and is never
  uploaded to a server, but it is an **unencrypted** file that
  anyone receiving it can read. Children's names and progress
  from the family section enter it only if you explicitly turn
  on the include option in the export dialog (off by default,
  and without ages), and the file name and metadata carry no
  personal names. You save it through the operating system, or
  share it with an explicit button that opens the system share
  sheet so you pick the destination yourself; sharing is never
  automatic, and nothing is sent before you pick a destination
  in the sheet. For system sharing, one temporary copy is
  written to the app cache so the receiving app can read it: it
  is deleted if you cancel the sheet, earlier copies are cleaned
  on a later share, "delete all data" includes it, and the OS
  may clear it with the cache. Deleting report copies you saved
  or sent is your responsibility, and "delete all data" cannot
  reach files you saved outside the app or that reached someone
  else.
- Settings shows an inventory of what is actually stored, and
  "Delete all local data" (double confirmation) removes all
  local-storage keys including secrets and unknown keys, the
  device identity token from secure storage, the `recordings/`,
  `audio/`, `lessons/`, and `content_packs/` folders, the
  family-export and backup files in app documents, and the
  temporary progress-report PDF copy for system sharing in the
  app cache, cancels scheduled notifications, and deletes
  reciter downloads if their manager is connected to that screen,
  with an honest report of what succeeded, failed, or was not
  connected.
- **Current deletion limits:** it does not cover copies you made
  outside the app, or your OS backup. Deleting the app follows OS behavior.
  "Delete all data" clears the account session and recovery verifier locally but does not delete the account itself on the server (account deletion is a separate flow in the account section, inactive in a build not configured with an account server); analysis-server
  data expires per section 5, and there is no server deletion-
  request mechanism yet — to be built before launch if any longer
  server retention remains.

### 10. Children

Kids mode is fully local: optional nickname, optional approximate
age (3–17), progress and stars on the device, with no child
account, chat, ads, comparison/ranking, or punishment. The parent
lock stores only a salted, iterated fingerprint of the PIN.
Local family data is entered by the guardian on the same
device and is never uploaded; the optional server family and
consented child progress summary are described in section 1
and are not enabled for users yet. Any future real teacher
sessions require server-side minor-protection rules and a policy
update before activation.

### 11. Future changes

Enabling the optional account for users, sync, reciter streaming, live teacher
sessions, and a production analysis service are not enabled
for users yet (some client code exists, inactive without
build configuration). Before enabling any of them: update this policy with what
is actually collected, where it is stored, retention, deletion
rights, and processors; inform users in the app; and get legal
review.

### Audit appendix (for developers, not user-facing text)

See the Arabic appendix table above; it maps each claim to its
code source. Pre-launch gaps: host/operator/contact/law and host
logs (including the uvicorn access log per run configuration);
iOS backup exclusions; content-pack host (Vercel) logs and their
retention; a server data-deletion/request mechanism; legal and
scholarly review.
(Trial-server entry is behind a debug/trial-build gate and wiped
outside it; HTTPS is enforced; result retention is short and
scheduled.)
