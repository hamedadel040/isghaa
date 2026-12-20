# عقد API النهائي — باك إند إصغاء / Isghaa API contract (v1)

> **هذه الوثيقة هي المرجع المعياري لعقد الـAPI**، و`README.md` ملخص
> لها. أي تغيير في مسار/حقل/رمز خطأ/حدّ يجب أن يحدّث هذه الوثيقة
> و`tests/test_api_contract.py` في التغيير نفسه؛ الاختبارات تثبّت
> العقد وتمنع الانحراف الصامت. الخدمة مجانية بالكامل: لا اشتراك ولا
> دفع ولا إعلانات في أي مسار، ولا رفض بسبب الحصة (انظر §6).
>
> This document is the canonical API contract; the README summarises
> it. Contract tests pin every route, field set, error code, and
> default limit below.

## 1. الإصدارات وسياسة التوافق / Versions & compatibility

أربعة أرقام إصدار مختلفة، لا تخلط بينها:

| الرقم | القيمة الحالية | المعنى |
|---|---|---|
| إصدار مسار الـAPI | `/v1` | نسخة عقد HTTP كلها (`/v1/devices/register`, `/v1/analyze`, `/v1/jobs/{id}`) |
| إصدار الخدمة | `0.1.0` | حقل `version` في `/health` و`/ready` (و`info.version` في OpenAPI عند تفعيله) |
| إصدار عقد النتيجة | `result.contract_version = 3` | شكل نتيجة التحليل داخل المهمة (v1 حقول مسطحة، v2 أضاف `position`، v3 أضاف `summary`) |
| إصدار توكن الجهاز | بادئة `v1.` | صيغة التوكن الموقّع نفسه، مستقلة عن إصدار المسار |

سياسة التوافق داخل `/v1` (إضافية فقط):

- لا حذف ولا إعادة تسمية ولا تغيير نوع أو معنى لأي حقل أو مسار أو
  رمز خطأ قائم. التغيير الكاسر يتطلب `/v2` يعمل بالتوازي، ولا يُزال
  `/v1` إلا بعد إعلان إهمال (deprecation) بمهلة معلنة.
- قد تظهر حقول جديدة في أي استجابة؛ على العميل تجاهل الحقول غير
  المعروفة. وقد تظهر رموز أخطاء جديدة؛ على العميل معالجة الرمز
  المجهول بحسب حالة HTTP (مثلًا أي `503` = أعد المحاولة لاحقًا، أي
  `429` = انتظر `Retry-After`).
- `result.errors[].type` مجموعة مفتوحة يعرّفها الموديل (مثل
  `tajweed`)؛ `severity` واحدة من `low|medium|high`. قيم جديدة في
  أيٍّ منهما لا تكسر العميل: اعرض الرسالة كما هي.
- الحقول الزائدة في الطلب تُتجاهل (جسم التسجيل كله متجاهَل، حقول
  form إضافية في `/v1/analyze` متجاهَلة) — لا تعتمد على رفضها.
- المسارات القانونية بلا شرطة أخيرة وبحالة الأحرف كما هي مكتوبة؛
  طريقة غير مدعومة على مسار معروف تعيد `405 METHOD_NOT_ALLOWED`
  مع هيدر `Allow` (لكن على المسارات المحمية تُفحص المصادقة أولًا:
  بلا اعتماد صالح تعيد `401` قبل `405`، حتى لا يُكتب جسم رفع غير
  مصرّح على القرص). `HEAD` غير مدعوم؛ فحوص الصحة تستخدم `GET`.
- `/docs` و`/openapi.json` مغلقان افتراضيًا (`404 NOT_FOUND`) ولا
  يُفتحان إلا بـ`ISGHAA_ENABLE_DOCS=1` للتطوير. OpenAPI المولّد
  مساعد، وليس بديلًا عن هذه الوثيقة (لا يصف رموز الأخطاء ولا الحدود).

## 2. المسارات / Routes

| الطريقة والمسار | المصادقة | النجاح | الغرض |
|---|---|---|---|
| `GET /health` | لا | `200` | حياة العملية فقط (liveness) |
| `GET /ready` | لا | `200` / `503` | جاهزية استقبال الحركة (readiness) |
| `GET /metrics` | مقاييس (§3) | `200` نص Prometheus | عدّادات مجمعة للمشغّل |
| `GET /admin/monitor.json` | مقاييس | `200` JSON مجمع | بيانات لوحة المراقبة المحلية |
| `GET /admin/monitor` | مقاييس | `200` HTML | لوحة مراقبة محلية بلا أصول خارجية |
| `POST /v1/devices/register` | لا | `201` | هوية جهاز مجهولة + توكن موقّع |
| `POST /v1/analyze` | جهاز (أو قديم) | `202` | قبول تسجيل للتحليل (حفص فقط) |
| `GET /v1/jobs/{job_id}` | صاحب المهمة | `200` | حالة المهمة ونتيجتها |

لا توجد مسارات أخرى. أي مسار آخر `404 NOT_FOUND` بالمغلف الموحد (§7).
مسارات المقاييس/المراقبة سطح مشغّل لا سطح عميل: حقولها مجمعة فقط
(لا هويات ولا معرّفات مهام ولا صوت) وقد تتسع إضافيًا دون إصدار جديد.

كل الاستجابات تحمل `X-Content-Type-Options: nosniff` و
`Cache-Control: no-store` و`Referrer-Policy: no-referrer`. CORS مغلق
افتراضيًا ويُفتح بأصول دقيقة في `ISGHAA_CORS_ORIGINS` فقط (لا `*`).

## 3. المصادقة والهوية / Auth & identity

- **الإنتاج**: توكن جهاز من `POST /v1/devices/register` يُرسل
  `Authorization: Bearer v1.…`. الهوية (مفتاح الحصة ومالك المهمة)
  تأتي من التوقيع المتحقق فقط؛ `X-Client-Id` يُتجاهل مع توكن الجهاز.
- **قديم/تطوير فقط**: `ISGHAA_API_TOKEN` المشترك + `X-Client-Id`
  (نمط `^[A-Za-z0-9._-]{1,128}$`، غيابه = `anonymous`) في نطاق هوية
  منفصل: لا يقرأ مهام جهاز ولا يستهلك حصة جهاز. لا يُشحن في التطبيق.
- بلا أي اعتماد مضبوط تُقفل الـAPI (`401`) ما لم يُضبط
  `ISGHAA_ALLOW_UNAUTHENTICATED=1` صراحةً للتطوير المحلي؛ وضبط سر
  جهاز أو توكن مشترك يغلق المسار المفتوح حتى لو بقي علم التطوير.
- المصادقة على `/v1/analyze` و`/v1/jobs/*` تتم **قبل** تحليل
  multipart وفحص حد المعدل: جسم غير مصرّح لا يُكتب على القرص.
- المهمة تُقرأ بهوية صاحبها فقط؛ غيره (أو معرّف مجهول/منتهي
  الاحتفاظ) يعيد `404 JOB_NOT_FOUND` لا `403`، فلا تُؤكَّد الوجود.
- المقاييس: إن ضُبط `ISGHAA_METRICS_TOKEN` (≥16 حرفًا) فهو لازم
  (`Bearer` أو `X-Metrics-Token` أو Basic بكلمة سر = التوكن)؛ بدونه
  loopback فقط. `ISGHAA_METRICS_ENABLED=0` يعيد `404 METRICS_DISABLED`
  للثلاثة. الرفض `401 METRICS_UNAUTHORIZED` مع `WWW-Authenticate`.
- كل `401` على سطح الجهاز/المشترك يحمل `WWW-Authenticate: Bearer`.
  محاولات المصادقة الفاشلة محدودة المعدل لكل IP (§6): النجاح لا
  يستهلك الميزانية، وبعد استنفادها يُرفض السطح قبل التحقق
  (`429 RATE_LIMITED` + `Retry-After`) حتى من الاعتماد الصحيح من
  الـIP نفسه، حتى تنقضي النافذة (ضرر NAT محدود بستين ثانية).
- الأسرار الثلاثة (سر توكن الجهاز، التوكن المشترك القديم، توكن
  المقاييس) يجب أن تكون قيمًا متمايزة؛ إعادة استخدام القيمة نفسها
  لغرضين خطأ إقلاع، حتى لا يسرّب أضعفها الباقي.

## 4. الطلبات والاستجابات / Requests & responses

### `GET /health` → `200` دائمًا ما دامت العملية حية
يبقى أخضر أثناء warmup الموديل وبعد فشله؛ بوابة الحركة هي `/ready`.
الحقول بالضبط: `status:"ok"`, `version`, `model_backend`
(`fake|muaalem`), `model_name`, `is_fake_model`, `store_backend`
(`memory|redis|postgres`), `store_ok`, `max_concurrency`,
`queue_depth` و`running_jobs` (قد يكونا `null` إن تعذّرت قراءة
المخزن)، `daily_quota_minutes`, `device_auth_enabled`,
`shared_token_enabled`, `idempotency_supported:true`, `model_ready`,
`warmup_state` (`pending|ready|failed|disabled`).

### `GET /ready` → `200` جاهز / `503` غير جاهز
`200` فقط بعد نجاح warmup (أو تعطيله صراحةً) وسلامة المخزن. الحقول:
`status` (`ready|not_ready`), `version`, `model_backend`,
`model_name`, `is_fake_model`, `compute` (جهاز/دقة محلولة أو `null`
للموديل الوهمي؛ بلا مسار موديل ولا اسم كارت ولا سر)، `store_backend`,
`store_ok`, `queue_depth`, `running_jobs`, `warmup_state`,
`model_ready`, `warmup_duration_seconds` (أو `null`). جسم `503` هنا
**ليس** مغلف خطأ؛ اقرأ `status/warmup_state`.

### `POST /v1/devices/register` → `201`
بلا جسم وبلا حسابات ولا بيانات شخصية؛ أي معرّف يرسله العميل يُتجاهل.
```json
{"device_id":"<32 hex>","device_token":"v1.…","token_type":"device",
 "issued_at":"<ISO-8601 UTC>","expires_at":"<ISO-8601 UTC>",
 "expires_in_seconds":2592000,"daily_quota_minutes":30.0}
```
فقدان التوكن أو انتهاؤه = تسجيل جديد بهوية جديدة (مهام قديمة لا
تُقرأ). بلا `ISGHAA_DEVICE_TOKEN_SECRET` (≥32 حرفًا):
`503 DEVICE_REGISTRATION_DISABLED`. حد معدل التسجيل في §6.

### `POST /v1/analyze` — `multipart/form-data` → `202`
| الحقل | النوع | القاعدة |
|---|---|---|
| `file` | ملف صوت (لازم) | امتداد ومحتوى (magic bytes) من `wav/mp3/m4a/ogg/webm/aac/flac` |
| `surah` | int (لازم) | 1–114 |
| `ayah_start`, `ayah_end` | int (لازمان) | `1 ≤ ayah_start ≤ ayah_end ≤` عدد آيات السورة (حفص) |
| `riwaya` | string | افتراضي `hafs`؛ مقبول أيضًا `hafs_an_asim`/`hafs-an-asim`/`حفص`/`حفص عن عاصم`؛ غيرها `422 RIWAYA_NOT_SUPPORTED_FOR_AI` — التصحيح الآلي حفص فقط حتى لا يُحسب اختلاف رواية صحيح خطأً |
| `duration_seconds` | float (اختياري) | لازم لغير WAV؛ مدة WAV تُحسب خادميًا وتتجاهل المعلنة. فكّ الصوت الخادمي مقيد بالمدة المحسوبة على الحصة (+سماح متناسب: ١٠٪ منها، بين ٢٠ms وثانية) |

هيدر اختياري `Idempotency-Key` (نمط `^[A-Za-z0-9._-]{8,128}$`؛
التطبيق يرسله دائمًا): إعادة رفع التسجيل نفسه (نفس المفتاح أو نفس
بصمة المحتوى: صوت + سورة/نطاق/رواية) تعيد المهمة الأصلية `202` مع
`idempotent_replay:true` وهيدر `Idempotent-Replay: true`، بلا تحليل
مكرر وبلا خصم حصة ثانٍ (لقطة الحصة هي الأصلية، و`status` حي من
المهمة، و`queue_position` الأصلي أو `0` عند تبنّي مهمة بعد انهيار).
نفس المفتاح بمحتوى مختلف `409 IDEMPOTENCY_KEY_CONFLICT` (ربط المفاتيح ببصمة واحدة مسقوف عند ٦٤ مفتاحًا: بعدها لا يُربط مفتاح جديد — إعادة التشغيل بالبصمة تعمل، ويُفقد فقط كشف تعارض ذلك المفتاح غير المربوط)؛ تكرار أثناء
الاستلام `409 IDEMPOTENCY_IN_PROGRESS` مع `Retry-After: 2`. بلا
الهيدر: كل رفع مهمة جديدة (سلوك قديم حرفيًا). مهمة فشلت أو حُذف
سجلها لا تحجب إعادة الرفع. نافذة الإعادة §6.

استجابة القبول (وإعادة التشغيل بالحقول نفسها):
```json
{"job_id":"<32 hex>","status":"queued","priority":"normal|low",
 "over_quota":false,"queue_position":1,"poll_url":"/v1/jobs/<id>",
 "quota":{"daily_limit_minutes":30.0,"used_minutes":0.5,
          "remaining_minutes":29.5,"over_quota":false,
          "quota_day":"<YYYY-MM-DD UTC>"},
 "idempotent_replay":false,"message_ar":"…","message_en":"…"}
```
`status` عند القبول الجديد `queued`؛ عند الإعادة قد يكون أي حالة
حالية للمهمة الأصلية. `queue_position` موضع تقريبي لحظة القبول
(1-based؛ 1 = التالية للمطالبة، والجاري غير محسوب) بترتيب العدالة
في §6؛ قد يتغير فعليًا مع تقادم الأولوية المنخفضة ووصول مهام
لاحقة بجولة عدالة أقل، فهو إشارة انتظار لا وعد بزمن.

### `GET /v1/jobs/{job_id}` → `200`
```json
{"job_id":"…","status":"queued|running|succeeded|failed",
 "priority":"normal|low","over_quota":false,
 "request":{"surah":1,"ayah_start":1,"ayah_end":7,"riwaya":"hafs",
            "duration_seconds":30.0},
 "result":null,"error":null,"audio_deleted":false,
 "created_at":"<ISO-8601 UTC>","started_at":null,"finished_at":null}
```
- `result` غير `null` عند `succeeded` فقط عمليًا؛ `error` رمز فشل
  عند `failed` فقط: `ANALYSIS_FAILED` (خطأ موديل؛ لا نص استثناء
  أبدًا) أو `ANALYSIS_TIMEOUT` أو `ANALYSIS_CANCELLED` (إيقاف أثناء
  التحليل) أو `SERVICE_SHUTDOWN` (مهمة لم تبدأ/استُردت بعد موت نسخة).
  في كل فشل تُردّ الحصة ليوم الحجز ويُحذف الصوت.
- `audio_deleted` يؤكد حذف الملف المؤقت؛ يكون `false` أثناء
  الانتظار/التحليل و`true` بعد انتهاء المهمة بأي نتيجة.
- الطوابع ISO-8601 بتوقيت UTC؛ `started_at/finished_at` قد يكونا
  `null` قبل حدوثهما. النتيجة تنتهي بعد احتفاظ §6 ثم `404`.

`result` (عقد v3):
```json
{"model_name":"…","is_fake":false,"contract_version":3,
 "summary":{"range_ayah_count":7,"total_errors":0,"certain_errors":0,
   "uncertain_errors":0,"high_severity_certain_errors":0,
   "reference_word_count":null,"coverage_ratio":null},
 "warnings":["…"],
 "errors":[{"ayah":1,"type":"tajweed","severity":"low",
   "message_ar":"…","message_en":"…","word_index":0,"is_fake":false,
   "position":{"surah":1,"ayah":1,"word_index":0,
               "word_index_in_range":null},
   "alignment_confidence":null,"alignment_uncertain":false,
   "alignment_method":null,"tajweed_codes":["nun_ikhfa"]}]}
```
- `position` قد يكون `null` (موضع غير معروف/غير متسق — لا يُخترع
  موضع ولا تُظلَّل كلمة)؛ `word_index` فهرس 0-based داخل الآية و
  `word_index_in_range` عبر النطاق كله، وأيٌّ منهما قد يكون `null`.
  `alignment_uncertain:true` يعني لا تظليل. `alignment_confidence`
  درجة إرشادية لطريقة الإسناد (`null` أو 0–1)، ليست دقة مقيسة.
- `tajweed_codes` قائمة أكواد دروس تجويد التطبيق لأخطاء
  `type:"tajweed"` فقط (فارغة لغيرها وللحكم الملتبس — لا يُخمَّن
  حكم)، لربط الخطأ بدرسه في العميل.
- `summary.coverage_ratio` نسبة فونيمات مسموعة/مرجعية بسقف 1 أو
  `null` (مجهول = غير مؤكد، لا مكتمل)؛ إشارة اكتمال لا درجة دقة.
- الموديل الوهمي موسوم دائمًا: `is_fake:true` على النتيجة وكل خطأ
  وتحذير `FAKE_RESULT`؛ لا يُعرض للمستخدم كتصحيح حقيقي أبدًا.
  الوسم تفرضه طبقة الـAPI عند حدّ العامل ولا تثق به من الموديل:
  نتيجة موديل وهمي تدّعي `is_fake:false` تُوسم وهمية رغم ذلك.
- نتيجة موديل مشوّهة بنيويًا (نوع خاطئ، آية خارج النطاق المطلوب،
  `severity` خارج `low|medium|high`، قوائم/نصوص بلا سقف) لا
  تُخزَّن نجاحًا: تفشل المهمة `ANALYSIS_FAILED` مع ردّ الحصة وحذف
  الصوت، بدل نتيجة تُعرض جزئيًا أو تُخطئ كل استعلام. الحقول
  الإضافية المشوّهة (تغطية/alignment/موضع) تُنقّى لمجهول صريح
  (`null`) كما في الأعلى. و`TimeoutError` يرفعه الموديل نفسه قبل
  مهلة الخادم فشلُ موديل (`ANALYSIS_FAILED`) لا `ANALYSIS_TIMEOUT`؛
  الأخير لمهلة الخادم وحدها.

## 5. الخصوصية / Privacy

الصوت يُكتب ملفًا مؤقتًا (صلاحيات `0600`)، يُحلَّل، ثم **يُحذف
دائمًا** — نجاحًا أو خطأ موديل أو رفض طلب أو إعادة idempotency أو
امتلاء طابور أو تجاوز أقصى انتظار فيه — ولا يُخزَّن ولا يُسجَّل ولا
يدخل Redis/Postgres (السجل الدائم بلا مسار/بايتات صوت) ولا يحتفظ به
الموديل. بصمة idempotency هاش SHA-256 فقط، والمفتاح/الهوية الخامان
لا يُخزَّنان. اللوجات (تطبيق + uvicorn) تمر بمرشّح تنقية مركزي
(`app/log_safety.py`): لا بايتات صوت ولا نص فونيمات/تفريغ ولا توكنات
ولا أسرار ولا DSN ولا رسائل استثناءات خام (نوع الاستثناء وإطاراته
فقط)، ومعرّف المهمة في مسار لوج الوصول وسلاسل الاستعلام منقّاة.

## 6. الحدود والحصة / Limits & quota (الافتراضيات)

كل حد قابل للضبط بمتغير بيئة؛ القيم أدناه هي الافتراضية المثبتة
بالاختبارات. «يساوي الحد» مقبول دائمًا؛ الرفض لما **يتجاوزه**.

| الحد | الافتراضي | متغير البيئة | عند التجاوز |
|---|---|---|---|
| حجم ملف الصوت | 10 MiB (`10485760` بايت) | `ISGHAA_MAX_AUDIO_BYTES` | `413 AUDIO_TOO_LARGE` |
| حجم جسم الطلب كله | حد الصوت + 64 KiB هامش multipart على `/v1/analyze`؛ 16 KiB على أي مسار آخر | `ISGHAA_MAX_NON_AUDIO_BODY_BYTES` (غير الصوتي) | `413 AUDIO_TOO_LARGE` على `/v1/analyze`، و`413 REQUEST_TOO_LARGE` على أي مسار آخر؛ يُفحص بـ`Content-Length` وبالبايتات الفعلية أثناء البث (chunked أيضًا) |
| مهلة وصول جسم الطلب | 120 ثانية للجسم كله | `ISGHAA_REQUEST_BODY_TIMEOUT_SECONDS` | `408 REQUEST_TIMEOUT`؛ رفع بطيء بالتنقيط لا يحجز اتصالًا وملف spool بلا حد |
| تأطير HTTP | `Content-Length` رقمي واحد فقط، ولا يجتمع مع `Transfer-Encoding`، و`chunked` فقط، وترويسات مفردة بلا تكرار وبسقوف طول | — | `400 BAD_REQUEST` قبل المصادقة وقراءة الجسم |
| نوع محتوى التحليل | `multipart/form-data` بحدّ (boundary) سليم إن أُرسل `Content-Type` | — | `415 UNSUPPORTED_MEDIA_TYPE` قبل تخزين الجسم مؤقتًا (غياب الترويسة أو `application/x-www-form-urlencoded` يبقى `422 VALIDATION_ERROR` كالسابق) |
| مدة الصوت | 180 ثانية | `ISGHAA_MAX_AUDIO_SECONDS` | `422 AUDIO_TOO_LONG` (قسّم لمقاطع أقصر) |
| الحصة اليومية | 30 دقيقة محللة/هوية/يوم UTC | `ISGHAA_DAILY_QUOTA_MINUTES` | **لا رفض أبدًا**: أولوية `low` + `over_quota:true` + رسالة واضحة (طابور متدرج مجاني) |
| إرسال التحليل | 20/دقيقة لكل (IP+هوية)، وسقف تجميعي 60/دقيقة لكل IP | `ISGHAA_RATE_LIMIT_PER_MINUTE` (التجميعي = 3×) | `429 RATE_LIMITED` + `Retry-After` (ثوانٍ)؛ قبل قراءة الرفع |
| استعلام مهمة | 300/دقيقة لكل (IP+هوية)، 900/دقيقة لكل IP | — (ثابت) | `429 RATE_LIMITED` + `Retry-After` |
| تسجيل جهاز | 10/دقيقة لكل IP | `ISGHAA_DEVICE_REGISTER_RATE_LIMIT_PER_MINUTE` | `429 RATE_LIMITED` + `Retry-After` |
| فشل مصادقة جهاز/مشترك | 120 فشلًا/دقيقة لكل IP (ثابت) | — | `429 RATE_LIMITED` + `Retry-After` قبل التحقق؛ النجاح لا يُحسب |
| فشل مصادقة مقاييس | 60 فشلًا/دقيقة لكل أصل (ثابت) | — | `429 RATE_LIMITED` + `Retry-After` قبل التحقق؛ النجاح لا يُحسب |
| عمر توكن الجهاز | 30 يومًا (`2592000` ث) | `ISGHAA_DEVICE_TOKEN_TTL_SECONDS` (سقف إعداد 366 يومًا) | `401 DEVICE_TOKEN_EXPIRED` ثم تسجيل جديد |
| سعة الطابور المنتظر | 1000 مهمة | `ISGHAA_QUEUE_MAX_SIZE` | `503 QUEUE_FULL` + `Retry-After: 30` (أيضًا أثناء إيقاف الخادم)؛ تُردّ الحصة ويُحذف الصوت ويتحرر مفتاح idempotency |
| مهام منتظرة لكل هوية | 16 مهمة | `ISGHAA_QUEUE_MAX_WAITING_PER_IDENTITY` | `429 IDENTITY_QUEUE_LIMIT` + `Retry-After: 10` لهذه الهوية فقط (غيرها يُقبل عاديًا)؛ تُردّ الحصة ويُحذف الصوت ويتحرر مفتاح idempotency. سقف عدالة/ضغط خلفي، ليس رفض حصة |
| تزامن التحليل | 2 لكل عملية | `ISGHAA_MAX_CONCURRENCY` | انتظار في الطابور (لا رفض) |
| منع تجويع الأولوية المنخفضة | انضمام لنطاق العادية بعد 300 ث انتظار، ونطاق صلب متقدم بعد 600 ث لأي أولوية | `ISGHAA_LOW_PRIORITY_MAX_WAIT_SECONDS` (الصلب = ضعفه) | تُرتَّب داخل النطاق بجولة العدالة ثم الوصول (لا انفجار خلفية كاملة قبل العادية، ولا تجويع بلا حد لجولة عالية) |
| مهلة تحليل واحد | 600 ث | `ISGHAA_ANALYSIS_TIMEOUT_SECONDS` | مهمة `failed/ANALYSIS_TIMEOUT` + رد حصة + حذف صوت |
| أقصى انتظار في الطابور | 3600 ث | `ISGHAA_QUEUE_MAX_WAIT_SECONDS` | مهمة `failed/QUEUE_WAIT_TIMEOUT` + رد حصة + حذف صوت؛ لا يُحتفظ بتسجيل منتظرًا بلا حد |
| مهلة إحماء الموديل | 900 ث | `ISGHAA_MODEL_WARMUP_TIMEOUT_SECONDS` | فشل warmup صريح (`/ready` ‏503 و`MODEL_NOT_READY`) بدل جاهزية معلّقة للأبد |
| احتفاظ نتيجة مهمة منتهية | 3600 ث | `ISGHAA_JOB_RETENTION_SECONDS` | بعدها `404 JOB_NOT_FOUND` |
| نافذة idempotency | 24 ساعة، مقيدة فعليًا باحتفاظ المهمة | `ISGHAA_IDEMPOTENCY_RETENTION_SECONDS` | بعدها رفع جديد عادي |
| `X-Client-Id` (قديم) | `^[A-Za-z0-9._-]{1,128}$` | — | `422 INVALID_CLIENT_ID` |
| `Idempotency-Key` | `^[A-Za-z0-9._-]{8,128}$` | — | `422 INVALID_IDEMPOTENCY_KEY` |

تفاصيل الحصة: تُخصم المدة عند قبول الطلب (حجز مسبق يمنع سباق
التجاوز)؛ حكم التجاوز على الاستخدام **قبل** الخصم، فمهمة تبدأ داخل
الحصة تحتفظ بالأولوية العادية حتى لو عبرت الخط. لقطة `quota` بعد
الخصم، و`used/remaining` مقربتان لأربع خانات عشرية، و`quota_day`
يوم UTC للحجز (الردّ يعود ليومه حتى عبر منتصف الليل). إعادة
idempotency تُحسب في حد المعدل لا في الحصة. حدود المعدل نافذة
منزلقة 60 ثانية لكل عملية (IPv6 تُجمع في `/64`؛ `X-Forwarded-For`
لا يُوثق إلا من proxies مضبوطة صراحةً). سكّ هويات مجهولة جديدة
ممكن (Sybil): حد التسجيل يبطئ حصد الحصص ولا يمنعه — حدّ صريح.

ترتيب الجدولة داخل الطابور (عدالة بين المستخدمين، متطابق في
الذاكرة وRedis وPostgres): (1) النطاق — العادية والمنخفضة المعمّرة
(انتظرت ≥ حد منع التجويع) أولًا، والمنخفضة الحديثة بعدهما؛
(2) جولة العدالة — تُختم عند الإرسال بعدد مهام الهوية نفسها
المنتظرة/الجارية حينها، فالمهمة الأولى لهوية جديدة تسبق الثانية
والثالثة… لهوية مغمّرة ولا تُدفع خلف خلفيتها كلها؛ (3) ترتيب
الوصول. الحصة تحدد النطاق فقط؛ سقف الهوية المنتظرة يحدّ احتلال
هوية واحدة للطابور العام وقرص الصوت المنتظر. سكّ هويات جديدة
(Sybil) يلتف على العدالة والحصة معًا؛ حدّا التسجيل والمعدل
التجميعي لكل IP يبطئانه ولا يمنعانه — حدّ صريح.

ترتيب فحوص `/v1/analyze` (يحدد أي رمز يعود عند تعدد الأخطاء):
سلامة الترويسات/التأطير ← حجم الجسم المعلن ← مصادقة ← حد معدل ←
نوع المحتوى وصحة `Idempotency-Key` ← حجم الجسم الفعلي ومهلته أثناء
البث ← جاهزية الموديل (`MODEL_NOT_READY`) ←
رواية ← نطاق سورة/آيات ← امتداد الصيغة ← حجم الملف ← فراغه ←
محتواه (magic) ← مدته ← idempotency ← حصة ← سعة الطابور.
أخطاء تحقق الحقول (`VALIDATION_ERROR`) تحدث عند تحليل multipart،
أي بعد المصادقة وحد المعدل وحجم الجسم.

## 7. الأخطاء الموحدة / Uniform errors

كل خطأ HTTP — بما فيه أخطاء الإطار (مسار مجهول، طريقة خاطئة، تحقق
حقول) — بالمغلف نفسه، بلا استثناء:
```json
{"detail":{"code":"…","message_ar":"…","message_en":"…"}}
```
`VALIDATION_ERROR` وحده يضيف `detail.fields:[{"loc":["body","surah"],
"type":"…","msg":"…"}]` (بلا قيم مُدخلة مُعادة). الرسائل للعرض
البشري وقد تتحسن صياغتها؛ **الرمز وحالة HTTP هما العقد**، فلا
تفرّع على نص الرسالة. لا نص استثناء ولا مسار ملف ولا سر في أي خطأ.

| الحالة | الرموز | متى / ملاحظة |
|---|---|---|
| `401` | `UNAUTHORIZED` | اعتماد مفقود/غير صالح (غير توكن جهاز) (+`WWW-Authenticate: Bearer`) |
| `401` | `DEVICE_TOKEN_INVALID` / `DEVICE_TOKEN_EXPIRED` / `DEVICE_TOKEN_REVOKED` | توقيع مزوّر/معدَّل، انتهاء، إلغاء فردي (الأخيران: سجّل من جديد) (+`WWW-Authenticate: Bearer`) |
| `401` | `METRICS_UNAUTHORIZED` | مقاييس بلا توكن/loopback (+`WWW-Authenticate`) |
| `404` | `JOB_NOT_FOUND` | مهمة مجهولة/ليست لك/منتهية الاحتفاظ |
| `404` | `NOT_FOUND` / `METRICS_DISABLED` | مسار مجهول (منه `/v2/…` و`/docs` المغلق) / مقاييس معطلة |
| `405` | `METHOD_NOT_ALLOWED` | طريقة خاطئة على مسار معروف (+`Allow`) |
| `409` | `IDEMPOTENCY_KEY_CONFLICT` / `IDEMPOTENCY_IN_PROGRESS` | §4 (الثاني +`Retry-After: 2`) |
| `400` | `BAD_REQUEST` | تأطير/ترويسات غامضة أو مكررة أو متضاربة (§6) |
| `408` | `REQUEST_TIMEOUT` | جسم الطلب لم يكتمل قبل مهلته (§6) |
| `413` | `AUDIO_TOO_LARGE` / `REQUEST_TOO_LARGE` | §6 |
| `415` | `UNSUPPORTED_MEDIA_TYPE` | `Content-Type` غير multipart على `/v1/analyze` (§6) |
| `422` | `VALIDATION_ERROR` | حقل لازم مفقود/نوع خاطئ (+`fields`) |
| `422` | `RIWAYA_NOT_SUPPORTED_FOR_AI` | رواية غير حفص للتصحيح الآلي |
| `422` | `INVALID_SURAH` / `INVALID_AYAH_RANGE` / `AYAH_OUT_OF_RANGE` | سورة خارج 1–114 / نطاق مقلوب أو يبدأ قبل 1 / نهاية بعد عدد آيات السورة |
| `422` | `UNSUPPORTED_AUDIO_FORMAT` / `EMPTY_AUDIO` / `DURATION_REQUIRED` / `AUDIO_TOO_LONG` | امتداد أو محتوى غير مدعوم / ملف فارغ / مدة غير قابلة للتحديد أو غير موجبة/غير منتهية / فوق حد المدة |
| `422` | `INVALID_IDEMPOTENCY_KEY` / `INVALID_CLIENT_ID` | نمط هيدر غير صالح (§6) |
| `429` | `RATE_LIMITED` | أي حد معدل في §6 (+`Retry-After`) |
| `429` | `IDENTITY_QUEUE_LIMIT` | مهام هذه الهوية المنتظرة عند سقفها في §6 (+`Retry-After: 10`)؛ انتظر انتهاء بعض مهامك ثم أعد الإرسال |
| `503` | `DEVICE_REGISTRATION_DISABLED` | لا سر توكن جهاز مضبوط |
| `503` | `MODEL_NOT_READY` | فشل warmup الموديل؛ قبل خصم الحصة (+`Retry-After: 30`) |
| `503` | `QUEUE_FULL` | سعة الطابور ممتلئة، ليس رفض حصة (+`Retry-After: 30`) |
| `503` | `SERVICE_UNAVAILABLE` | مخزن دائم (حصة/طابور/idempotency) غير متاح؛ لا مهمة ولا خصم، والصوت محذوف |
| `403`/غيرها | `FORBIDDEN` / `HTTP_ERROR` / `INTERNAL_ERROR` | أخطاء إطار/داخلية نادرة بالمغلف نفسه — بما فيها استثناء غير معالج (`500 INTERNAL_ERROR` بترويسات الأمان، بلا نص استثناء)؛ `5xx` أعد المحاولة لاحقًا |

أخطاء المهمة نفسها ليست أخطاء HTTP: تظهر في `GET /v1/jobs/{id}`
بحقل `error` (§4) مع `200`.

## 8. حدود صريحة / Explicit limits

- لا خدمة إنتاج مستضافة بعد؛ هذا عقد الكود الحالي المختبر، والموديل
  الافتراضي وهمي موسوم حتى يُفعَّل Muaalem الحقيقي.
- حد المعدل ذاكرة لكل عملية؛ تعدد النسخ يحتاج حدًا مشتركًا قبل
  الاعتماد على الأرقام عالميًا. الحصة/الطابور/المهام ذاكرة افتراضيًا
  (إعادة التشغيل تفقدها) أو Redis/Postgres اختياريًا بنفس العقد.
- مدة غير WAV معلنة من العميل حتى فكّ خادمي كامل؛ مقيدة بحد المدة
  والحصة وسقف فكّ الموديل، لكنها ليست قياسًا خادميًا بعد.
- لا دفع ولا اشتراك ولا إعلان في العقد؛ تجاوز الحصة يبطئ الأولوية
  فقط، والخدمة مجانية للجميع.
- حدود الـfakes في الاختبارات: الموديل الوهمي حتمي موسوم ولا يقيس
  جودة/زمن Muaalem؛ وfakes الـRedis/Postgres تحاكي دلالات Lua/SQL
  بالإرسال على علامات التعليق، فتثبت منطق المحولات وتكافؤ العقد لا
  صحة السكربتات/الاستعلامات على خادم حقيقي — ذلك يحتاج integration
  tests مسيّجة ببيئة (`ISGHAA_TEST_REDIS_URL`/`ISGHAA_TEST_POSTGRES_DSN`)
  ضد خادم فعلي قبل أي ادعاء إنتاج للمخزن الدائم.
