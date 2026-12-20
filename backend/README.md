# إصغاء — باك إند تحليل التلاوة / Isghaa Recitation-Analysis Backend

هيكل باك إند (Python + FastAPI) لتحليل التلاوة وتصحيحها بالذكاء الاصطناعي
لرواية **حفص فقط** حاليًا. الموديل الحقيقي (Quran Muaalem الكبير، ~606M)
مربوط خلف واجهة `ModelPort` في `app/muaalem_model.py` ويُفعَّل بـ
`ISGHAA_MODEL_BACKEND=muaalem`؛ الافتراضي موديل وهمي حتمي للاختبارات،
ونتائجه موسومة بوضوح أنها وهمية (`is_fake=true`).

FastAPI backend for AI recitation correction (**Hafs only** for now).
The real Quran Muaalem model (~606M) is wired behind `ModelPort` in
`app/muaalem_model.py` and enabled with `ISGHAA_MODEL_BACKEND=muaalem`;
the default is a deterministic fake model whose results are explicitly
labelled fake (`is_fake=true`). Pre-release: there is no hosted
production service yet, and no reciter recordings are bundled or
streamed. Free and open source under
**AGPL-3.0-or-later**. Model weights are under the Quran Muaalem
License (QML) v1.0 and are downloaded separately, never redistributed
in this repo.

## التشغيل / Run

```bash
cd backend
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt        # runtime
.venv/bin/pip install -r requirements-dev.txt    # + pytest/httpx
.venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000
.venv/bin/python -m pytest -q                    # tests
```

الإعدادات كلها من متغيرات بيئة — انظر `.env.example`
(`ISGHAA_DEVICE_TOKEN_SECRET` للإنتاج، `ISGHAA_MAX_AUDIO_BYTES`,
`ISGHAA_MAX_AUDIO_SECONDS`, `ISGHAA_DAILY_QUOTA_MINUTES`,
`ISGHAA_MAX_CONCURRENCY`, `ISGHAA_QUEUE_MAX_SIZE`,
`ISGHAA_MODEL_BACKEND=fake|muaalem`, …).

## التشغيل الإنتاجي / Production operation

دليل التشغيل الإنتاجي الكامل (نشر، TLS/reverse proxy، مراقبة، نسخ
احتياطي، حوادث، تراجع، قائمة ما قبل الإطلاق، والفجوات الصريحة بين
الدليل والكود الحالي) في
[`docs/production-runbook.md`](docs/production-runbook.md). هو دليل
مكتوب فقط؛ لا يوجد نشر منفّذ بناءً عليه بعد.

## عقد الـAPI / API contract

> **المرجع المعياري الكامل** (مسارات، طلب/استجابة، كل رموز الأخطاء،
> حدود الحجم/المدة/الحصة/المعدل، إصدار `/v1` وسياسة التوافق
> الإضافية، وترتيب الفحوص) في
> [`docs/api-contract.md`](docs/api-contract.md)، ومثبَّت باختبارات
> عقد تمنع الانحراف في `tests/test_api_contract.py`. هذا القسم ملخص.

### `GET /health` — بدون توكن / no auth
حياة العملية فقط (liveness): يبقى أخضر أثناء تحميل الموديل وحتى لو
فشل الـwarmup، فلا يدخل المشغّل في حلقة إعادة تشغيل. بوابة الحركة هي
`/ready` أدناه.
```json
{"status":"ok","version":"0.1.0","model_backend":"fake",
 "model_name":"fake-deterministic-v1","is_fake_model":true,
 "store_backend":"memory","store_ok":true,
 "max_concurrency":2,"queue_depth":0,"running_jobs":0,
 "daily_quota_minutes":30.0,"device_auth_enabled":true,
 "shared_token_enabled":false,"idempotency_supported":true,
 "model_ready":true,"warmup_state":"ready"}
```

### `GET /ready` — جاهزية / readiness، بدون توكن
`200` فقط بعد نجاح warmup الموديل عند الإقلاع (تحميل الأوزان +
استدلال صامت تجريبي) وسلامة المخزن؛ `503` أثناء التحميل
(`warmup_state:"pending"`) أو بعد فشله (`"failed"` — عندها يرفض
`POST /v1/analyze` بـ`503 MODEL_NOT_READY` قبل خصم الحصة، والإصلاح
إعادة تشغيل بعد معالجة السبب). يعرض الجهاز/الدقة المحلولة فعليًا
(`compute.device/dtype/cuda_capability/warnings`) للتحقق أن النسخة
على الكارت المقصود — بلا مسار الموديل ولا اسم الكارت ولا أي سر.
`ISGHAA_MODEL_WARMUP=0` يعطّل الـwarmup (تحميل كسول عند أول مهمة)
ويظهر `warmup_state:"disabled"` بصدق: الجاهزية حينها لا تثبت سلامة
الأوزان.

### `GET /metrics` + `GET /admin/monitor` — مقاييس ولوحة مراقبة محلية
عدّادات مجمعة داخل العملية فقط: طلبات HTTP حسب مجموعة مسار ثابتة
وحالة الرد، طلبات التحليل (`accepted|idempotent_replay|queue_full|model_not_ready`)،
المهام المنتهية (`succeeded|failed|timeout|cancelled`) ونسبة النجاح،
الأخطاء حسب نوع ثابت (`auth|rate_limited|validation|audio|...`)،
هيستوجرام زمن التحليل، عمق الطابور/الجاري، حجوزات الحصة
(داخل/فوق الحصة) والدقائق المحجوزة/المستردة، `isghaa_model_ready`
وعدّاد الـwarmup. لا هويات ولا معرّفات مهام ولا أسماء ملفات ولا صوت
ولا مسارات ولا قيم إعدادات في أي label أو في JSON اللوحة.

الحماية: إن ضُبط `ISGHAA_METRICS_TOKEN` (≥16 حرفًا) فهو لازم —
`Authorization: Bearer <token>` أو `X-Metrics-Token` أو Basic
بكلمة سر = التوكن (للمتصفح وPrometheus). بلا توكن: الاتصالات
المحلية (loopback) فقط، فاللوحة أداة محلية افتراضيًا؛ ضبط التوكن
لازم قبل الكشط من جهاز آخر أو التمرير عبر reverse proxy (أو لا
تمرّر `/metrics` و`/admin` عند الـproxy أصلًا). تعطيل كامل:
`ISGHAA_METRICS_ENABLED=0` (`404` للثلاثة). فشل المصادقة محدود
المعدل لكل IP على سطحي الجهاز/المشترك (120/دقيقة) والمقاييس
(60/دقيقة) حتى لا تُخمَّن الاعتمادات بلا سقف، والأسرار الثلاثة
(جهاز/مشترك/مقاييس) يجب أن تكون قيمًا متمايزة وإلا فشل الإقلاع.

`GET /admin/monitor` صفحة HTML عربية واحدة بلا أي أصول خارجية،
تقرأ `GET /admin/monitor.json` كل ٥ ثوانٍ وتعرض البطاقات وجدولي
الأخطاء وطلبات HTTP. العدّادات لكل عملية وتتصفّر مع إعادة التشغيل
(دلالة Prometheus المعتادة)؛ مع نسخ متعددة اجمع عند الكاشط.

تنبيهات محلية بلا إرسال لأي جهة: مقيّم `app/alerts.py` يعرض
حالة `alerts` في اللوحة والـJSON (مخزن واقع، موديل غير جاهز،
موديل وهمي كملحوظة دائمة، تشبع طابور 70/90%، نسبة فشل ورفض
`QUEUE_FULL`/`RATE_LIMITED` كفروق داخل نافذة منزلقة 5 دقائق)،
وفاحص `scripts/check_alerts.py` بكود خروج للـcron/systemd على
الجهاز نفسه، وقواعد `ops/prometheus-alerts.yml` لكاشط ذاتي
الاستضافة. العتبات والحدود الصريحة (لا إرسال/Sentry بعد،
القواعد لم تُشغَّل على Prometheus حقيقي) في
[`docs/alerting.md`](docs/alerting.md).

### `POST /v1/devices/register` — هوية جهاز مجهولة → `201`
بدون حسابات ولا بيانات شخصية: الخادم يولّد `device_id` عشوائيًا
ويعيد توكنًا موقّعًا HMAC بسر `ISGHAA_DEVICE_TOKEN_SECRET` (≥32 حرفًا؛
التسجيل معطّل `503` بدونه)، صالحًا `ISGHAA_DEVICE_TOKEN_TTL_SECONDS`
(افتراضي 30 يومًا). أي معرّف يرسله العميل يُتجاهل — لا يمكن ادعاء
هوية موجودة. التسجيل محدود المعدل لكل IP
(`ISGHAA_DEVICE_REGISTER_RATE_LIMIT_PER_MINUTE`، افتراضي 10) لإبطاء
حصد الحصص بسكّ هويات. يُحفظ التوكن في keystore المنصة؛ فقدانه أو
انتهاؤه يعني تسجيلًا جديدًا بهوية جديدة (مهام قديمة لا تُقرأ).
```json
{"device_id":"…","device_token":"v1.…","token_type":"device",
 "issued_at":"…","expires_at":"…","expires_in_seconds":2592000,
 "daily_quota_minutes":30.0}
```

### `POST /v1/analyze` — `multipart/form-data` → `202`
| الحقل / field | النوع | ملاحظة |
|---|---|---|
| `file` | audio file | `wav/mp3/m4a/ogg/webm/aac/flac`، حد حجم/مدة قابل للضبط |
| `surah` | int 1–114 | |
| `ayah_start`, `ayah_end` | int | يُتحقق من النطاق مقابل عدد آيات السورة |
| `riwaya` | string | `hafs` (افتراضي) — غيرها يُرفض `422 RIWAYA_NOT_SUPPORTED_FOR_AI` |
| `duration_seconds` | float, optional | لازم لغير WAV؛ WAV تُحسب مدته خادميًا. فكّ الصوت الخادمي مقيد بالمدة المحسوبة على الحصة (+ثانية سماح) فلا يُحلَّل تسجيل طويل مُعلَن قصيرًا كاملًا بثمن قصير |

المصادقة: `Authorization: Bearer <device_token>` من التسجيل أعلاه.
الهوية (مفتاح الحصة ومالك المهمة) تأتي **من التوقيع المتحقق فقط** —
`X-Client-Id` يُتجاهل مع توكن الجهاز، فلا انتحال بهيدر. توقيع مزوّر/
معدَّل/بسر خاطئ → `401 DEVICE_TOKEN_INVALID`، ومنتهٍ →
`401 DEVICE_TOKEN_EXPIRED`. المصادقة تتم قبل تحليل multipart فلا
يُكتب جسم طلب غير مصرّح على القرص.

التوكن المشترك القديم `ISGHAA_API_TOKEN` + `X-Client-Id` باقٍ
**اختياريًا للتطوير/التوافق فقط** — من يملكه يستطيع اختيار أي
`X-Client-Id` قديم، فلا يُشحن في التطبيق ولا يحرس إنتاجًا. هوياته في
نطاق `legacy:` منفصل: لا يقرأ مهام جهاز ولا يستهلك حصة جهاز حتى لو
سمّى معرّف الجهاز نفسه. بلا أي اعتماد (لا سر جهاز ولا توكن مشترك)
تُقفل الـAPI (401) ما لم يُضبط `ISGHAA_ALLOW_UNAUTHENTICATED=1`
صراحةً للتطوير المحلي — وضبط سر/توكن يغلق المسار المفتوح حتى لو
بقي علم التطوير. الـjob لا يُقرأ إلا بهوية صاحبه (404 لغيره). حد
معدل الإرسال `ISGHAA_RATE_LIMIT_PER_MINUTE` (افتراضي 20/دقيقة لكل
IP+هوية، وسقف تجميعي لكل IP بثلاثة أضعافه حتى لا يُتجاوز بتدوير
هويات مسجلة حديثًا؛ عناوين IPv6 تُجمع في /64 واحدة) يعيد
`429 RATE_LIMITED` مع `Retry-After`، ويُفحص قبل تحليل multipart
فلا يُكتب رفع محدود المعدل على القرص. استعلام المهمة
`GET /v1/jobs/{id}` محدود أيضًا بسقف سخي (300/دقيقة لكل IP+هوية
و900/دقيقة تجميعيًا لكل IP، `429 RATE_LIMITED`) حتى لا يفيض
الاستعلام على قفل مخزن Postgres المشترك. تنظيف الاحتفاظ
(نتائج منتهية وسجلات idempotency) يعمل عند الإقلاع وكل دقيقة
في الخلفية، فلا تنتظر انتهاءات الاحتفاظ حركة مستخدمين. حجم الجسم مقيد بالبايتات
الفعلية أثناء البث أيضًا، فالرفع chunked بلا `Content-Length`
يُوقف عند السقف (`413`) بدل أن يُخزَّن كاملًا أولًا، ولجسم أي مسار
غير صوتي سقف صغير (16KiB افتراضيًا)، ولقراءة الجسم كله مهلة
(`ISGHAA_REQUEST_BODY_TIMEOUT_SECONDS`، افتراضي 120: رفع بالتنقيط
يُرفض `408 REQUEST_TIMEOUT`)، والتأطير الغامض (تكرار
`Content-Length`/`Authorization` أو اجتماعه مع
`Transfer-Encoding`) يُرفض `400 BAD_REQUEST`، ونوع محتوى غير
multipart على التحليل يُرفض `415` قبل تخزين الجسم. اللوجات تمر
بمرشّح تنقية مركزي (`app/log_safety.py`): لا صوت ولا نص
فونيمات/تفريغ ولا توكنات/أسرار/DSN ولا رسائل استثناءات خام،
ومعرّف المهمة وسلاسل الاستعلام منقّاة من لوج وصول uvicorn. CORS مغلق
افتراضيًا ويُفتح بأصول دقيقة في `ISGHAA_CORS_ORIGINS` فقط؛ `/docs`
مغلق إلا بـ`ISGHAA_ENABLE_DOCS=1`. محتوى الملف يُتحقق من ترويسته
(magic bytes) لا امتداده فقط، وffmpeg مقيد ببروتوكول `file`
وبقائمة demuxers الصوت المسموحة فقط وبسقف مدة/زمن فك وخيط واحد
وبيئة نظيفة بلا أسرار العملية، ومخرجاته مقيدة الحجم أثناء القراءة
وstderr مهمل لا يُخزَّن ولا يُسجَّل.

عدم تكرار الرفع (idempotency): هيدر اختياري `Idempotency-Key`
(التطبيق يرسله دائمًا: مفتاح ثابت لكل محاولة منطقية). الخادم يربطه
لكل هوية ببصمة محتوى (SHA-256 لبايتات الصوت + السورة/النطاق/الرواية؛
لا اسم ملف ولا مدة معلنة). إعادة رفع التسجيل نفسه — بنفس المفتاح أو
بمفتاح جديد — تعيد المهمة الأصلية `202` مع `idempotent_replay:true`
وهيدر `Idempotent-Replay: true`، بلا تحليل مكرر وبلا خصم حصة ثانٍ
(لقطة الحصة المعادة هي الأصلية، والحالة تُقرأ حية من المهمة).
نفس المفتاح بمحتوى مختلف → `409 IDEMPOTENCY_KEY_CONFLICT` بلا مهمة
ولا خصم؛ تكرار يصل أثناء استلام الأول → `409
IDEMPOTENCY_IN_PROGRESS` مع `Retry-After` والإعادة بنفس المفتاح
تستعيد المهمة. مفتاح مشوّه → `422 INVALID_IDEMPOTENCY_KEY`. بلا
الهيدر يبقى السلوك القديم حرفيًا (كل رفع مهمة جديدة). مهمة فشلت
(حصتها رُدّت) أو حُذف سجلها لا تحجب الإعادة: الرفع التالي يبدأ
مهمة جديدة. السجلات تنتهي بعد `ISGHAA_IDEMPOTENCY_RETENTION_SECONDS`
(افتراضي 24 ساعة؛ النافذة الفعلية مقيدة أيضًا باحتفاظ المهمة
`ISGHAA_JOB_RETENTION_SECONDS`)، وتصمد عبر إعادة التشغيل فقط مع
مخزن Redis/Postgres الدائم — بالذاكرة المحلية تنساها إعادة
التشغيل كالحصة والمهام. لا يُخزَّن الصوت ولا المفتاح/الهوية الخامان
(هاشات فقط)، والنسخة المكررة المرفوعة تُحذف فورًا. إعادة الرفع
تُحسب في حد المعدل (حماية إساءة) لكن لا في الحصة. `/health` يعلن
`idempotency_supported:true`. التفاصيل في `app/idempotency.py`.

```bash
TOKEN=$(curl -s -X POST localhost:8000/v1/devices/register | python3 -c 'import json,sys; print(json.load(sys.stdin)["device_token"])')
curl -X POST localhost:8000/v1/analyze \
  -H "Authorization: Bearer $TOKEN" \
  -F file=@recitation.wav -F surah=1 -F ayah_start=1 -F ayah_end=7 -F riwaya=hafs
```
```json
{"job_id":"…","status":"queued","priority":"normal","over_quota":false,
 "queue_position":1,"poll_url":"/v1/jobs/…","idempotent_replay":false,
 "quota":{"daily_limit_minutes":30.0,"used_minutes":0.5,
          "remaining_minutes":29.5,"over_quota":false,
          "quota_day":"2026-12-19"},
 "message_ar":"…","message_en":"…"}
```

### `GET /v1/jobs/{job_id}`
`status`: `queued → running → succeeded | failed`، ومعه `priority`,
`over_quota`, `request`, `result` (عند النجاح: `model_name`, `is_fake`,
`contract_version`, `summary`, `warnings`, `errors[]` بكل خطأ: `ayah`,
`type`, `severity`, `message_ar/en`, `word_index`, `is_fake`،
و`position` الاختياري وحقول المحاذاة)، `error` (عند الفشل فقط:
`ANALYSIS_FAILED | ANALYSIS_TIMEOUT | ANALYSIS_CANCELLED |
SERVICE_SHUTDOWN`، مع رد الحصة وحذف الصوت دائمًا)، `audio_deleted`،
والطوابع الزمنية.

عقد مواضع الكلمات (أُضيف في v2، إضافي ومتوافق خلفيًا؛ الحالي v3
أدناه): كل حقول v1 المسطحة تبقى كما هي اسمًا ونوعًا ومعنى،
والعملاء القدامى يتجاهلون الحقول الجديدة. كل خطأ قد يحمل
`position: {surah, ayah, word_index, word_index_in_range}` أو `null`:
`word_index` فهرس الكلمة (0-based) داخل الآية، و`word_index_in_range`
فهرسها عبر كلمات النطاق المطلوب كله، وأيٌّ منهما قد يكون `null` إن
لم يعرفه الموديل — لا يُخترع موضع. الموضع غير المتسق مع الطلب أو
الحقول المسطحة (سورة مختلفة، آية خارج النطاق، فهرس سالب/غير مطابق)
يُرسَل `null` وتبقى الملحوظة نفسها. الموديل الوهمي يرسل موضعًا
موسومًا `is_fake=true`. الموديل الحقيقي يحدد الكلمة بمحاذاة
(`app/word_alignment.py`) لمواضع `quran-transcript` الموثقة
`uthmani_pos`/`ph_pos` (نطاقات نصف مفتوحة) على حدود كلمات مبنية
من نصوص الآيات نفسها و`mappings` التي غذّت `explain_error`؛
وعند غياب النطاقات يُستخدم تطابق تسلسلي محافظ لـ`expected_ph`
إن كان وحيدًا. كل خطأ يحمل أيضًا حقولًا إضافية:
`alignment_confidence` (درجة ثقة إرشادية لطريقة الإسناد، ليست
دقة مقيسة)، و`alignment_uncertain`، و`alignment_method`. إن لم
يُسنَد الخطأ لكلمة واحدة بالضبط (نطاق يعبر كلمات، نقطة إدراج على
حد كلمة، بيانات ناقصة/غير صالحة) يبقى `word_index=null` مع
`alignment_uncertain=true` — لا يُخترع موضع ولا تُظلَّل كلمة.

ملخص النتيجة (v3، إضافي): `result.contract_version=3` ويضيف
`result.summary`: `range_ayah_count`، `total_errors`،
`certain_errors` (أخطاء غير موسومة `alignment_uncertain`)،
`uncertain_errors`، `high_severity_certain_errors`،
`reference_word_count` (كلمات النطاق المرجعية أو `null`)، و
`coverage_ratio` (نسبة الفونيمات المسموعة إلى المرجعية، بسقف ١؛
إشارة اكتمال إرشادية لا درجة دقة، و`null` إن لم يبلّغ الموديل
أعداد فونيمات — والمجهول يُعامل غير مؤكد، لا مكتملًا). الموديل
الوهمي يترك التغطية وعدد الكلمات `null` دائمًا. العميل يستخدم
الملخص حتى لا تؤثر نتيجة غير مؤكدة أو جزئية أو تجريبية في خطة
الحفظ المتكيفة.

أخطاء موحدة / uniform errors — **كل** خطأ HTTP بالمغلف نفسه، بما
فيه أخطاء الإطار (مسار مجهول/طريقة خاطئة/تحقق حقول):
`{"detail":{"code":"…","message_ar":"…","message_en":"…"}}`
(`VALIDATION_ERROR` يضيف `detail.fields` بلا قيم مُدخلة مُعادة) —
`401 UNAUTHORIZED | DEVICE_TOKEN_INVALID | DEVICE_TOKEN_EXPIRED |
DEVICE_TOKEN_REVOKED | METRICS_UNAUTHORIZED`،
`404 JOB_NOT_FOUND | NOT_FOUND | METRICS_DISABLED`،
`400 BAD_REQUEST`، `405 METHOD_NOT_ALLOWED`،
`408 REQUEST_TIMEOUT`، `413 AUDIO_TOO_LARGE | REQUEST_TOO_LARGE`،
`415 UNSUPPORTED_MEDIA_TYPE`،
`422 VALIDATION_ERROR | RIWAYA_NOT_SUPPORTED_FOR_AI | INVALID_SURAH |
INVALID_AYAH_RANGE | AYAH_OUT_OF_RANGE | UNSUPPORTED_AUDIO_FORMAT |
EMPTY_AUDIO | DURATION_REQUIRED | AUDIO_TOO_LONG |
INVALID_IDEMPOTENCY_KEY | INVALID_CLIENT_ID`،
`429 RATE_LIMITED | IDENTITY_QUEUE_LIMIT` (مع `Retry-After`)،
`409 IDEMPOTENCY_KEY_CONFLICT | IDEMPOTENCY_IN_PROGRESS` (الثاني مع
`Retry-After`)،
`503 DEVICE_REGISTRATION_DISABLED | MODEL_NOT_READY | QUEUE_FULL |
SERVICE_UNAVAILABLE` (الأوسطان مع `Retry-After`؛ امتلاء سعة مؤقت،
ليس رفض حصة). الجدول الكامل بمعنى كل رمز وترتيب الفحوص في
[`docs/api-contract.md`](docs/api-contract.md) §6–§7.

## الحصة والطابور / Quota & queue

- حصة مقترحة: **30 دقيقة صوت محلل يوميًا** لكل جهاز (هوية التوكن
  الموقّع)، تُخصم بمدة الصوت عند قبول الطلب (حجز مسبق يمنع تجاوز
  السباق)، وتُردّ ليوم الحجز نفسه لو فشل التحليل أو امتلأ الطابور
  أو أُوقف الخادم قبل بدء المهمة.
- تجاوز الحصة **لا يرفض الطلب أبدًا**: يدخل طابورًا متدرجًا بأولوية
  أقل (`priority:"low"`, `over_quota:true`) مع رسالة واضحة عربي/إنجليزي،
  ويُحلَّل عند توفر سعة. وظيفة بدأت داخل الحصة تحتفظ بأولويتها حتى لو
  عبرت الخط.
- منع التجويع: مهمة منخفضة الأولوية انتظرت أكثر من
  `ISGHAA_LOW_PRIORITY_MAX_WAIT_SECONDS` (افتراضي 300) تنضم لنطاق
  العادية في الجدولة، وأي مهمة انتظرت ضعف ذلك تدخل نطاقًا صلبًا
  متقدمًا فلا يتجاوز الانتظار حدًا بلا نهاية تحت حمل مستدام.
- عدالة بين المستخدمين: ترتيب المطالبة (نطاق الأولوية، ثم «جولة
  عدالة» تُختم عند الإرسال بعدد مهام الهوية المنتظرة/الجارية، ثم
  الوصول) فلا تحتل هوية مغمّرة العمال ولا تدفع واصلًا لاحقًا خلف
  خلفيتها كلها، ولا ينفجر مخزون منخفض معمّر قبل العادية دفعة
  واحدة. وسقف مهام منتظرة لكل هوية
  (`ISGHAA_QUEUE_MAX_WAITING_PER_IDENTITY`، افتراضي 16) يرفض فائض
  تلك الهوية وحدها بـ`429 IDENTITY_QUEUE_LIMIT` + `Retry-After`
  (حصة مردودة، صوت محذوف) بينما يُقبل غيرها؛ السعة العامة
  (`ISGHAA_QUEUE_MAX_SIZE`، افتراضي 1000) ترفض بـ`503 QUEUE_FULL`.
  لا أيٌّ منهما رفض حصة.
- مهلة تحليل قصوى `ISGHAA_ANALYSIS_TIMEOUT_SECONDS` (افتراضي 600):
  موديل عالق لا يحجز العامل والحصة وملف الصوت للأبد — المهمة تفشل
  بـ`ANALYSIS_TIMEOUT` وتُردّ الحصة ويُحذف الصوت ويتحرر العامل.
  (الإلغاء لا يقتل خيط استدلال بدأ فعلًا؛ ينتهي وحده في الخلفية.)
- أقصى انتظار في الطابور `ISGHAA_QUEUE_MAX_WAIT_SECONDS`
  (افتراضي 3600) في التنفيذات الثلاثة: مهمة تجاوزته وهي منتظرة
  تفشل بـ`QUEUE_WAIT_TIMEOUT` وتُردّ حصتها ويُحذف صوتها، فلا يبقى
  تسجيل على القرص خلف طابور عميق بلا حد. ومهلة إحماء الموديل
  `ISGHAA_MODEL_WARMUP_TIMEOUT_SECONDS` (افتراضي 900) تجعل تحميلًا
  عالقًا فشل جاهزية صريحًا بدل `/ready` معلّقة للأبد.
- التزامن داخل العملية `ISGHAA_MAX_CONCURRENCY` (افتراضي 2).
  الطابور والحصة والمهام خلف واجهات مجردة (`app/ports.py`:
  `QuotaPort`/`JobStorePort`/`JobQueuePort`). الافتراضي تنفيذ
  ذاكرة لعملية واحدة؛ ويوجد تنفيذ دائم اختياري Redis/Postgres
  خلف الواجهات نفسها يُفعَّل بمتغيرات بيئة فقط (القسم التالي).
  بالذاكرة: إعادة التشغيل تفقد الطابور/الحصة/المهام ونسخة واحدة
  فقط صالحة.
- حدود هوية مجهولة صريحة: سكّ هويات جديدة ممكن (Sybil) — حد معدل
  التسجيل يبطئ حصد الحصص ولا يمنعه. إلغاء جهاز بعينه ممكن دون
  كسر الباقي: ملف deny-list بهاشات معرّفات الأجهزة
  (`ISGHAA_REVOKED_DEVICES_FILE`) يُدار بـ`scripts/revoke_device.py`
  من shell الهوست (لا endpoint إداري) ويُطبَّق دون إعادة تشغيل؛
  التوكن الملغي يعيد `401 DEVICE_TOKEN_REVOKED`. تدوير السر يبقى
  خيار إلغاء الجميع. وحدّا IP (التسجيل/الإرسال) لا يثقان
  بـ`X-Forwarded-For` إلا من proxies مضبوطة صراحةً في
  `ISGHAA_TRUSTED_PROXY_IPS` (فارغ = لا ثقة؛ wildcard مرفوض)،
  بمسح السلسلة من اليمين فلا يصل تزوير مُسبق. التفاصيل والشروط
  (إلحاق الـproxy للهيدر، uvicorn `--no-proxy-headers`) والحدود:
  [`docs/device-revocation-and-proxy.md`](docs/device-revocation-and-proxy.md).

## مخزن دائم اختياري Redis/Postgres / Optional durable store

الافتراضي `ISGHAA_STORE_BACKEND=memory` (بدون أي تبعية إضافية).
لتشغيل أكثر من نسخة API بحصة وطابور وسجلات مهام مشتركة، اختر
واحدًا فقط من الاثنين (لا الاثنين معًا):

```bash
.venv/bin/pip install -r requirements-store.txt   # redis + psycopg[binary]
# Redis (>= 6):
ISGHAA_STORE_BACKEND=redis \
ISGHAA_REDIS_URL=redis://localhost:6379/0 \
  .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000
# أو Postgres (تُنشأ الجداول isghaa_* تلقائيًا إن وُجدت صلاحية DDL):
ISGHAA_STORE_BACKEND=postgres \
ISGHAA_POSTGRES_DSN=postgresql://user:pass@localhost:5432/isghaa \
  .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000
```

- متغيرات: `ISGHAA_STORE_BACKEND=memory|redis|postgres`،
  `ISGHAA_REDIS_URL` (`redis://` أو `rediss://` لـTLS)،
  `ISGHAA_REDIS_KEY_PREFIX` (افتراضي `isghaa`)،
  `ISGHAA_POSTGRES_DSN`. اختيار backend دائم بدون URL/DSN أو بدون
  الحزمة الاختيارية خطأ إقلاع صريح — لا سقوط صامت للذاكرة أبدًا.
  الـURL/DSN قد يحملان كلمة مرور: من البيئة فقط، ولا يظهران في
  `/health` ولا اللوجات (يظهر `store_backend` و`store_ok` فقط).
- السلوك مطابق للذاكرة ومختبَر بعقد واحد للثلاثة
  (`tests/test_store_backends.py`): خصم حصة ذرّي (Lua في Redis،
  upsert واحد في Postgres، بأعداد ms صحيحة) بحكم تجاوز قبل
  الخصم، ردّ ليوم الحجز بسقف صفر، أولوية عادية قبل منخفضة مع
  منع التجويع نفسه تمامًا، سعة طابور عالمية، وانتهاء سجلات
  منتهية بعد `ISGHAA_JOB_RETENTION_SECONDS` (مفاتيح حصة Redis
  تنتهي بعد 48 ساعة؛ صفوف حصة Postgres تُنظَّف دوريًا — SQL في
  مستند التوسع).
- **حد صريح — محلية الصوت**: المهمة تُنفَّذ فقط على النسخة التي
  استقبلت الرفع، لأن الصوت ملف مؤقت محلي يُحذف بعد التحليل ولا
  يدخل Redis/Postgres أبدًا (السجل الدائم بلا مسار/بايتات صوت).
  كل نسخة تنبض (heartbeat)؛ مهام نسخة ماتت (منتظرة أو جارية)
  تُسترد: تُعلَّم `failed/SERVICE_SHUTDOWN` وتُردّ حصتها، بدل أن
  تعلق للأبد. تنفيذ مهمة على نسخة أخرى يحتاج قرار تسليم صوت
  قصير العمر أولًا (`docs/scaling-redis-postgres.md`).
- حدود أخرى صريحة: استدعاءات المخزن متزامنة (sync) داخل حلقة
  الأحداث — أبقِ Redis/Postgres قريبين شبكيًا؛ Postgres باتصال
  واحد مقفل (pool خطوة تالية)؛ حد المعدل (rate limit) ما زال
  ذاكرة لكل عملية؛ توكنات الأجهزة stateless فلا تحتاج مخزنًا
  وانتهاؤها كما هو. اختبارات العقد تعمل بـfakes بلا خادم؛ إثبات
  سكربتات Lua/SQL نفسها يحتاج خادمًا حقيقيًا:
  `ISGHAA_TEST_REDIS_URL=… ISGHAA_TEST_POSTGRES_DSN=… .venv/bin/python -m pytest tests/test_store_backends.py -k real`
  (تُتخطى بدونهما).

## الخصوصية / Privacy

الصوت يُكتب ملفًا مؤقتًا، يُحلَّل، ثم **يُحذف دائمًا** — نجاحًا أو
خطأً في الموديل أو رفضًا للطلب — ولا يُخزَّن ولا يُسجَّل. `audio_deleted`
في رد المهمة يؤكد الحذف. على الموديل ألا ينسخ الصوت أو يحتفظ به.

Audio is written to a temp file, analysed, and **always deleted**
(success, model error, or rejection). It is never stored or logged.

## ربط موديل المعلم الحقيقي وقياسه / Wiring the real Muaalem model

نقطة الربط: `app/muaalem_model.py` (`MuaalemModelPort` +
`RealMuaalemRunner`) تنفّذ `ModelPort` في `app/model_port.py`
(`app/muaalem_adapter.py` مجرد shim توافق). التفعيل:

```bash
.venv/bin/pip install -r requirements-model.txt
.venv/bin/pip install --no-deps quran-muaalem==0.4.6   # انظر الملف: تجنّب nemo/CUDA
# تنزيل الأوزان الرسمية خارج git (QML v1.0، لا تُعاد توزيعها هنا):
.venv/bin/python -c "from huggingface_hub import snapshot_download; \
  snapshot_download('obadx/muaalem-model-v3_2', local_dir='../models/muaalem-model-v3_2')"
ISGHAA_MODEL_BACKEND=muaalem \
ISGHAA_MODEL_PATH=../models/muaalem-model-v3_2 \
  .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000
```

- الموديل يُحمَّل **مرة واحدة** لكل عملية ويبقى مقيمًا، والاستدلال في
  thread حتى لا يتجمد الـevent loop. ملحوظة: `quran-muaalem` يفرض
  `float32` على CPU مهما كان `ISGHAA_MODEL_DTYPE`، فالذاكرة المقيمة
  للأوزان ~2.4GiB.
- **GPU**: `ISGHAA_MODEL_DEVICE=auto|cpu|cuda|cuda:N` (الافتراضي
  `auto`: CUDA إن ظهر كارت، وإلا CPU؛ طلب `cuda` صريح بلا كارت
  صالح يُفشل الـwarmup بصوت عالٍ ولا يرجع CPU بصمت). الدقة
  `ISGHAA_MODEL_DTYPE=auto` تختار الآمن للكارت (`app/compute_device.py`):
  CPU ‏`float32`، كروت T4 وأمثالها (sm_70-79) ‏`float16`،
  Ampere فأحدث (sm_80+) ‏`bfloat16` — درس Kaggle المقاس
  2026-12-18: `bfloat16` على T4 مات في LayerNorm عند الـwarmup.
  دقة صريحة غير آمنة للكارت تُقصّ للآمنة مع تحذير يظهر في
  `/ready`، ولو فشل warmup بنصف دقة على CUDA يُعاد التحميل مرة
  بـ`float32` ويُوثَّق `dtype_fallback_from`. نسخة لكل كارت:
  عملية لكل replica مثبّتة بـ`cuda:N` أو `CUDA_VISIBLE_DEVICES`.
  تنبيه تثبيت: `requirements-model.txt` مثبّت على عجلة torch
  للـCPU؛ لتشغيل GPU ثبّت بناء torch الـCUDA المناسب لدرايفر
  الكارت من فهرس PyTorch الرسمي بدل سطر torch فيه (لا تثبّت
  الاثنين)، وباقي الحزم كما هي. هذا المسار مختبر بوحدات وهمية
  وقياس Kaggle السابق، لا على كارت إنتاج بعد.
- **Warmup/readiness**: عند الإقلاع يُحمَّل الموديل ويُجرى استدلال
  صامت تجريبي في الخلفية؛ `/health` يرد فورًا و`/ready` يخضرّ
  بعده فقط (انظر عقد الـAPI). أثناء التحميل تدخل المهام الطابور
  وتنتظر؛ وبعد فشل الـwarmup تُرفض بـ`503` قبل الحصة.
- الصوت يُفكّ خادميًا بـffmpeg إلى 16kHz mono، والنص العثماني المرجعي
  لحفص يأتي من بيانات `quran-transcript` المرخصة — مع ضمّ بسملة
  افتتاح السورة من حقلها المنفصل `bismillah_uthmani` إلى الآية 1
  كما يدمجها Tanzil في التطبيق، حتى يتطابق المرجع و`word_index`
  مع الآية المعروضة (الفاتحة والتوبة و27:30 بلا تغيير) — والأخطاء تُحوَّل
  لعقد `RecitationError` مع `is_fake=false` وإشعار الذكاء الاصطناعي
  الإلزامي في ترخيص QML. حفص فقط: باقي الروايات مرفوضة للتصحيح.
- قياس CPU/GPU (زمن/ذاكرة/تزامن فقط، لا دقة):
  `.venv/bin/python scripts/benchmark_muaalem.py --model-path ../models/muaalem-model-v3_2 --device auto`
  والنتائج في `../files/muaalem-cpu-benchmark-2026-12-18.md`.
- التوسع بنسخ worker/replicas خلف الطابور (نسخة مثبّتة لكل كارت)،
  لا برفع تزامن عملية واحدة فوق ما يدعمه القياس على الكارت
  المستهدف قبل تحديد عدد الكروت.

## اختبار حمل محلي (موديل وهمي) / Local load test (fake model)

```bash
.venv/bin/pip install -r requirements-dev.txt   # httpx للعميل
.venv/bin/python scripts/load_test.py           # أمر واحد
```

دفعات متزامنة متدرجة (10/50/100/250) بهويات متميزة ضد uvicorn
حقيقي على loopback في عملية منفصلة، بموديل وهمي موسوم
`is_fake=true` سريع وآخر بنوم مضبوط (0.2s) بدل الاستدلال، زائد
خط أساس تسلسلي وسيناريوهات حصة (أولوية منخفضة بلا رفض) وامتلاء
طابور (`503 QUEUE_FULL`) وحد معدل (`429`) ومعدل مستدام مُيقَّع
open-loop تحت معدل تصريف الوهمي النائم وفوقه (قبول كامل مقابل
تخفيف صريح بـ`QUEUE_FULL`، مع قياس انحراف الإيقاع والمعدل
المحقق). يقيس زمن الإرسال
والانتظار والتحليل ونهاية-لنهاية (p50/p95)، وعمق الطابور
المعيّن، والقبول/الرفض، والأخطاء، وRSS عملية الخادم تقريبًا،
ويتحقق أن كل نتيجة موسومة وهمية والصوت محذوف بلا بقايا. التقرير
بأرقام مقاسة فعلًا وحدودها الصريحة في
[`docs/load-test-report.md`](docs/load-test-report.md)؛
`--quick` لفحص دخان صغير دون الكتابة فوق التقرير، و
`--json-out` للنتائج الخام. **هذه ليست سعة إنتاج** ولا تقول
شيئًا عن زمن/ذاكرة الموديل الحقيقي (انظر قياس
`scripts/benchmark_muaalem.py` أعلاه) ولا عن شبكة/TLS/مخزن دائم/
تعدد نسخ. اختبار pytest خفيف للطبقة نفسها في
`tests/test_load_test.py`.

## البنية / Layout

```
backend/
  app/
    main.py            # FastAPI app factory + endpoints
    config.py          # Settings from environment
    device_auth.py     # anonymous device identity (HMAC-signed tokens)
    device_revocation.py  # per-device revocation deny-list (hashed ids, file)
    client_ip.py       # trusted-proxy X-Forwarded-For resolution for IP limits
    ports.py           # QuotaPort/JobStorePort/JobQueuePort interfaces
    model_port.py      # ModelPort protocol + deterministic FakeModel
    muaalem_model.py   # real Muaalem model behind ModelPort (Hafs)
    compute_device.py  # auto/cpu/cuda[:N] + safe dtype per GPU capability
    metrics.py         # Prometheus-text metrics + warmup readiness state
    monitor.py         # local dashboard HTML/JSON + metrics access gate
    alerts.py          # local alert evaluator (rolling window, no sending)
    muaalem_adapter.py # backward-compatible re-export shim
    jobs.py            # asyncio priority queue + anti-starvation
    quota.py           # daily analysed-minutes quota
    idempotency.py     # Idempotency-Key + content-fingerprint replay
    word_alignment.py  # error -> word position (contract v2/v3)
    job_record.py      # durable record -> Job (no audio, ever)
    redis_store.py     # optional Redis quota/store/queue adapters
    postgres_store.py  # optional Postgres quota/store/queue adapters
    store_backends.py  # ISGHAA_STORE_BACKEND selection (memory default)
    quran.py           # ayah counts (Tanzil) + Hafs-only check
    audio.py           # format allowlist + WAV duration
  docs/api-contract.md       # canonical API contract (routes/errors/limits/versioning)
  docs/production-runbook.md  # written-only ops guide; nothing deployed from it yet
  docs/scaling-redis-postgres.md  # durable store design + operation + limits
  docs/device-revocation-and-proxy.md  # revoke one device + trusted-proxy IP
  docs/alerting.md     # local alerts: evaluator + checker + Prometheus rules
  ops/prometheus-alerts.yml  # alert rules for a self-hosted Prometheus scrape
  scripts/benchmark_muaalem.py  # CPU/GPU timing/memory benchmark (no accuracy)
  scripts/load_test.py  # local fake-model load test -> docs/load-test-report.md
  scripts/check_alerts.py  # local alert check CLI (exit code, sends nothing)
  scripts/release_ops.py   # local snapshot/verify/restore/prune/health (deploys nothing)
  docs/release-rollback.md # local release & rollback plan + drill record
  scripts/revoke_device.py  # admin CLI: revoke/unrevoke/check/list one device
  scripts/verify_transcript_vs_tanzil.py  # reference-text consistency check
  tests/               # pytest (API, model contract, device security, ports, store backends)
  requirements.txt / requirements-dev.txt / requirements-model.txt
  requirements-store.txt  # optional redis/psycopg (durable backend only)
  .env.example
```

## الترخيص / License

AGPL-3.0-or-later — مجاني ومفتوح المصدر، ولا يجوز أخذه وإغلاقه وبيع
اشتراكات عليه. النص الرسمي الكامل لترخيص AGPLv3 في ملف `LICENSE`
بجذر الباك إند (من gnu.org).

محتوى المصحف والأذكار والنموذج ليست تحت AGPL؛ لكل منها
ترخيصها المنفصل الموثق في ملفات `SOURCE.md` بجوارها في المشروع.
لا تسجيلات قراء مضمّنة أو مبثوثة حاليًا (مؤجلة حتى تحقق موثق من
التراخيص).
بيانات عدد الآيات من Tanzil (CC BY 3.0).
