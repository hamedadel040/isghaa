# شروط استخدام «إصغاء» — مسودة قبل الإطلاق / Isghaa Terms of Use — Pre-launch Draft

> **الحالة / Status:** مسودة مبنية على سلوك الكود الفعلي في
> 2026-12-20، لا وعود مخترعة. لا خدمة إنتاجية ولا جهة مشغّلة ولا
> جهة اتصال منشورة بعد؛ قبل أي نشر عام تُستكمل هوية المشغّل وجهة
> الاتصال والقانون الواجب التطبيق بعد مراجعة قانونية وشرعية،
> وتُحدَّث نسخة التطبيق (`lib/legal.dart`) وهذا الملف معًا.
> استخدام نسخة تطويرية يعني قبول أنها تجريبية.
>
> **Status:** A draft based on the actual code behavior on
> 2026-12-20, with no invented promises. There is no production
> service, published operator, or contact yet; before any public
> release the operator identity, contact, and governing law must
> be completed after legal and scholarly review, updating the
> in-app version (`lib/legal.dart`) and this file together. Using
> a development build means accepting that it is experimental.

---

## العربية

### 1. مجاني ورخصة الكود

إصغاء مجاني للمستخدم بلا إعلانات وبلا اشتراكات في الكود الحالي،
وكود التطبيق والباك إند برخصة AGPL-3.0-or-later (النص الرسمي في
ملف `LICENSE`). المحتوى الديني وخطوط المصحف وتسجيلات القراء
ونموذج التحليل ليست تحت AGPL؛ لكلٍّ منها شروط مصدره الموثقة في
صفحة «حول / المصادر» وملفات `SOURCE.md`، ولا يجوز تجاوزها بحجة
رخصة الكود. بث/تنزيل تسجيلات القراء غير مفعّل بعد لعدم اكتمال
تحقق التراخيص.

### 2. الذكاء الاصطناعي مساعد لا معلّم مجاز

تصحيح التلاوة بنموذج Quran Muaalem على خادم، وهو مساعد قد يخطئ
في كشف الأخطاء أو يفوّت أخطاء، وليس بديلًا عن شيخ أو معلّم متقن
مجاز، ولا يمنح إجازة؛ القرآن يؤخذ بالمشافهة. اعرض تلاوتك على
معلّم مجاز للضبط النهائي والإجازة. التصحيح الآلي حاليًا لرواية
حفص فقط حتى لا يُحسب اختلاف رواية صحيح خطأً؛ باقي الروايات
للمصحف والاستماع والحفظ اليدوي دون تصحيح آلي. نتائج أي نموذج
تجريبي/وهمي موسومة كذلك (`is_fake`) ولا تُعتمد تصحيحًا حقيقيًا.

### 3. المحتوى الديني وحدوده

نص المصحف والأذكار والتفسير والترجمات منقولة من مصادرها الموثقة
في «حول / المصادر» دون تعديل منا؛ إن لاحظت خطأ فالمرجع المصحف
المطبوع المعتمد ومعلّمك. الأحاديث المعروضة بلا درجات في مصدرها
الحالي فلا نعرض درجة مخترعة، ويلزمها مراجعة شرعية قبل الإطلاق.
مواقيت الصلاة والقبلة والتاريخ الهجري حسابات تقريبية تعتمد على
موقعك المختار وطريقة الحساب وقد تختلف عن إعلان جهتك المحلية؛
اعتمد إعلان جهتك عند الاختلاف. حاسبة الزكاة أداة حساب مساعدة لا
فتوى. دروس التجويد شرح تعليمي مختصر لا يغني عن التلقي على
معلّم.

### 4. الاستخدام المقبول وحدود الخدمة

استخدم التطبيق لغرضه: حفظ القرآن وتلاوته وتعلّمه. لا ترفع صوتًا
لا تملك حق استخدامه، ولا تحاول تعطيل خدمة التحليل أو تجاوز
حدودها التقنية (حجم/مدة الصوت، سعة الطابور) أو الوصول لبيانات
غيرك، ولا تستخدم نفق تطوير أو عنوانًا أدخلته بما يخالف شروط
مضيفه. الحصة اليومية الحالية في الباك إند (30 دقيقة محللة
افتراضيًا لكل معرّف حصة) لا ترفض الطلب عند تجاوزها بل تخفض
أولويته في طابور متدرج؛ امتلاء الطابور سعةً قد يردّ الطلب مؤقتًا
(503) مع تلميح إعادة محاولة. قد تتغير الحدود والحصص مع السعة
الفعلية وتُعلن في التطبيق. لا ضمان توفر أو زمن استجابة: الخدمة
قد تتوقف أو تتأخر، خصوصًا في مرحلة التطوير.

### 5. بياناتك ومسؤوليتك عنها

تقدمك وبياناتك محلية على جهازك (انظر
[سياسة الخصوصية](privacy-policy.md))؛ أنت مسؤول عن نسخها
الاحتياطي وحماية جهازك وكلمات مرور تصديرك وأرقام قفل الوالدين.
فقدان الجهاز أو حذف البيانات أو نسيان كلمة مرور التصدير قد يعني
فقدانًا لا نستطيع استرجاعه في الاستخدام المحلي كضيف، إذ لا نسخة
خادمية عندها. وإن فعّلت حسابًا/مزامنة في بناء مهيأ فالنسخة
الخادمية جزئية بحسب سياسة الخصوصية ولا تشمل التسجيلات وملحوظات
الأخطاء والإعدادات، فلا تعتمد عليها وحدها نسخةً احتياطية. التسجيل
المحلي يبقى على جهازك حتى تحذفه؛ ونسخة الخادم المؤقتة تُحذف بعد
المهمة بحدود موثقة في سياسة الخصوصية.

### 6. الأطفال والعائلة والمعلمون

وضع الأطفال والعائلة المحلية والحلقات سجلات محلية يديرها وليّ
الأمر/المشرف على الجهاز نفسه؛ لا محادثة ولا جلسات مباشرة مفعّلة،
والحساب الاختياري وعائلة الخادم خاملان بلا إعداد بناء وغير
مفعّلين لمستخدمين بعد، ومشاركة ملخص تقدم طفل فيهما بموافقة صريحة
مسجلة فقط كما في سياسة الخصوصية. شارات/حجوزات المعلمين المتطوعين
الحالية سجل محلي تجريبي لا يثبت هوية أو إجازة أي شخص في الواقع،
ولا يجوز الاعتماد عليها وحدها للتواصل مع قاصر أو تسليمه أو دفع
مال. قبل تفعيل جلسات حقيقية يلزم تحقق هوية وإشراف وقواعد حماية
قاصرين على خادم (منها: لا جلسة خاصة مع قاصر، وحضور وليّ/مشرف
بحسب السياسة المعتمدة حينها) وتحديث هذه الشروط وسياسة الخصوصية.

### 7. إخلاء مسؤولية وتغيّر الشروط

يُقدَّم التطبيق «كما هو» في مرحلته الحالية دون ضمانات صريحة أو
ضمنية بحدود ما يسمح به القانون، ولا نضمن خلوه من الأخطاء أو
استمرار أي ميزة أو دقة أي حساب/تصحيح. قد تتغير الميزات والحدود
وهذه الشروط؛ التغيير الجوهري يُعلن داخل التطبيق قبل سريانه على
خدمة إنتاجية. رخصة AGPL تحكم الكود، وشروط مصادر المحتوى تحكم
محتواها، وهذه الشروط تحكم استخدام الخدمة. أي بنود مسؤولية/
تعويض/إنهاء/قانون واجب التطبيق تُصاغ بمراجعة قانونية قبل
الإطلاق ولا تُخترع هنا.

### ملحق (للمطورين)

مصادر الادعاءات: `LICENSE` و`README.md` (AGPL والمجانية)،
`lib/about_page.dart` (إسنادات المحتوى وتنبيه الذكاء الاصطناعي)،
`backend/app/config.py` + `quota.py` + `main.py` (الحصة والحدود
والطابور و503)، `lib/volunteers.dart` (حدود المتطوعين المحلية
وحماية القاصرين غير الخادمية)، `lib/kids.dart`/`family.dart`/
`circles.dart` (محلية فقط). فجوات قبل الإطلاق: مشغّل/اتصال/قانون/
مسؤولية بصياغة قانونية، مراجعة شرعية (حديث/محتوى)، شروط جلسات
المعلمين الحقيقية إن فُعّلت، وشروط أي مضيف/مصدر صوت قراء عند
تفعيله.

---

## English

### 1. Free; code licence

Isghaa is free for users, with no ads and no subscriptions in the
current code, and the app and backend code are under
AGPL-3.0-or-later (official text in the `LICENSE` file).
Religious content, mushaf fonts, reciter recordings, and the
analysis model are not under AGPL; each keeps its source terms as
documented on the About / Sources page and in `SOURCE.md` files,
and the code license does not override them. Reciter
streaming/downloads are not enabled yet pending license
verification.

### 2. AI is an aid, not a certified teacher

Recitation correction uses the Quran Muaalem model on a server;
it is an aid that can wrongly flag or miss errors, is not a
substitute for a qualified certified teacher, and grants no
ijazah; the Quran is taken by direct oral transmission. Present
your recitation to a certified teacher for final precision and
ijazah. AI correction is currently Hafs-only so a correct riwaya
difference is never marked wrong; other riwayat are for mushaf,
listening, and manual memorization without AI correction. Any
experimental/fake-model results are labelled as such (`is_fake`)
and must not be relied on as real correction.

### 3. Religious content and its limits

Mushaf text, adhkar, tafsir, and translations are reproduced from
their documented sources on the About / Sources page without
alteration by us; if you spot an error, the reference is the
approved printed mushaf and your teacher. Displayed hadith have
no grades in their current source, so we show no invented grade,
and they require scholarly review before launch. Prayer times,
qibla, and the Hijri date are approximate calculations depending
on your chosen location and calculation method and may differ
from your local authority's announcement; follow your local
authority where they differ. The zakat calculator is a
calculation aid, not a fatwa. Tajweed lessons are a brief
educational summary and do not replace learning from a teacher.

### 4. Acceptable use and service limits

Use the app for its purpose: memorizing, reciting, and learning
the Quran. Do not upload audio you have no right to use; do not
try to disrupt the analysis service, bypass its technical limits
(audio size/duration, queue capacity), or access others' data;
and do not use a development tunnel or an address you entered in
violation of its host's terms. The backend's current daily quota
(30 analyzed minutes by default per quota identifier) does not
reject requests when exceeded; it lowers their priority in a
gradual queue. A genuinely full queue may temporarily return the
request (503) with a retry hint. Limits and quotas may change
with real capacity and will be announced in the app. No
availability or response time is guaranteed: the service may stop
or be delayed, especially during development.

### 5. Your data and your responsibility

Your progress and data are local on your device (see the
[privacy policy](privacy-policy.md)); you are responsible for
backing them up and protecting your device, export passwords, and
parent-lock PINs. Losing the device, deleting data, or forgetting
an export password may mean loss we cannot recover in local guest
use, where there is no server copy. If you enable an
account/sync in a configured build, the server copy is partial
per the privacy policy and excludes recordings, error notes,
and settings, so do not rely on it alone as a backup. The local recording stays on
your device until you delete it; the server's temporary copy is
deleted after the job, within the limits documented in the
privacy policy.

### 6. Children, family, and teachers

Kids mode, local family, and circles are local records managed
by the guardian/supervisor on the same device; there is no
chat or live sessions enabled, and the optional account and
server family are inactive without build configuration and not
enabled for users yet, with any child progress-summary sharing
only by recorded explicit consent as in the privacy policy. Current
volunteer-teacher badges/bookings are an experimental local
record and do not prove anyone's real identity or ijazah, and
must not alone be relied on to contact or entrust a minor or to
pay money. Before real sessions are enabled, server-side identity
verification, moderation, and minor-protection rules are required
(including: no private session with a minor, and guardian/
moderator presence under the policy adopted then), and these
terms and the privacy policy must be updated.

### 7. Disclaimer and changes to terms

The app is provided "as is" at its current stage, without express
or implied warranties to the extent permitted by law, and we do
not guarantee it is error-free, that any feature will continue,
or the accuracy of any calculation/correction. Features, limits,
and these terms may change; material changes will be announced in
the app before taking effect on a production service. AGPL
governs the code, source terms govern their content, and these
terms govern use of the service. Any liability/indemnity/
termination/governing-law clauses will be drafted with legal
review before launch and are not invented here.

### Appendix (for developers)

Claim sources: `LICENSE` and `README.md` (AGPL, free),
`lib/about_page.dart` (content attributions, AI notice),
`backend/app/config.py` + `quota.py` + `main.py` (quota, limits,
queue, 503), `lib/volunteers.dart` (local-only volunteer limits,
non-server minor protection), `lib/kids.dart`/`family.dart`/
`circles.dart` (local only). Pre-launch gaps: operator/contact/
law/liability drafted legally, scholarly review (hadith/content),
real teacher-session terms if enabled, and terms for any host/
reciter-audio source when activated.
