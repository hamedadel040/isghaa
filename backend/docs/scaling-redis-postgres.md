# نقل الطابور والحصة والمهام إلى Redis/Postgres — تصميم وخطوات

> **الحالة الحالية (صريحة):** الافتراضي ما زال ذاكرة عملية واحدة
> (`ISGHAA_STORE_BACKEND=memory`)، والتنفيذ الدائم الاختياري
> **منفّذ** خلف الواجهات نفسها: `app/redis_store.py` و
> `app/postgres_store.py`، يُفعَّل بمتغيرات بيئة فقط
> (`ISGHAA_STORE_BACKEND=redis|postgres` + URL/DSN) وتبعياته في
> `requirements-store.txt` الاختياري. اختبارات عقد واحدة للثلاثة
> تعمل بـfakes بلا خادم (`tests/test_store_backends.py`)؛ إثبات
> سكربتات Lua/SQL ضد خادم حقيقي اختبار integration مُبوَّب
> بمتغيرات بيئة ولم يُشغَّل بعد في بيئة التطوير هذه (لا خادم
> متاح) — لا يُدّعى تشغيل إنتاجي قبل ذلك. هذا المستند يوثّق
> المنفّذ فعليًا وحدوده وخطوات ما بعده.

## الواجهات الحالية / Current ports (`app/ports.py`)

| الواجهة | ذاكرة (افتراضي) | Redis | Postgres |
|---|---|---|---|
| `QuotaPort` | `DailyQuota` | `RedisQuota` | `PostgresQuota` |
| `JobStorePort` | `InMemoryJobStore` | `RedisJobStore` | `PostgresJobStore` |
| `JobQueuePort` | `JobQueue` | `RedisJobQueue` | `PostgresJobQueue` |
| `IdempotencyPort` | `InMemoryIdempotencyStore` | `RedisIdempotencyStore` | `PostgresIdempotencyStore` |
| `ModelPort` | `FakeModel` / `MuaalemModelPort` (حفص فقط) | — | — |

الـAPI يعتمد على الواجهات فقط؛ الاختيار في
`app/store_backends.py` من الإعدادات، ويمكن حقن تنفيذ بديل في
`create_app(settings, quota=…, job_store=…, queue=…)`. سجل المهمة
الدائم هو `Job.to_record()` (JSON، **بدون** مسار/بايتات الصوت
أبدًا) ويُعاد بناؤه بـ`app/job_record.py`.

### ثوابت يجب أن يحافظ عليها أي تنفيذ دائم

1. **الحجز ذرّي**: حكم تجاوز الحصة (الاستخدام *قبل* هذا الحجز) والخصم
   خطوة واحدة؛ لا سباق يمرّر طلبات فوق الحد بأولوية عادية.
2. **التجاوز لا يرفض أبدًا**: فوق الحصة = أولوية منخفضة في طابور
   متدرج + رسالة واضحة؛ `503 QUEUE_FULL` لسعة الطابور العامة فقط،
   و`429 IDENTITY_QUEUE_LIMIT` لسقف منتظري الهوية الواحدة فقط.
3. **الاسترداد ليوم الحجز** (`quota_day` في اللقطة والسجل)، لا يوم
   الاسترداد — مهمة تفشل بعد منتصف الليل لا تصنع دقائق لليوم الجديد.
4. **الهوية من توكن الجهاز الموقّع فقط** (`device:<id>`)؛ مسار
   التوكن المشترك القديم في نطاق `legacy:<client-id>` منفصل ولا
   يمس حصة/مهام جهاز. المهمة تُقرأ بهوية صاحبها فقط (404 لغيره).
5. **الصوت لا يدخل المخزن الدائم**: ملف مؤقت محلي للـworker يُحذف
   بعد التحليل دائمًا (انظر «تسليم الصوت» أدناه).
6. **منع التجويع والعدالة**: مفتاح جدولة واحد في التنفيذات
   الثلاثة — النطاق (عادية/منخفضة معمّرة بعد
   `ISGHAA_LOW_PRIORITY_MAX_WAIT_SECONDS` قبل منخفضة حديثة)، ثم
   جولة عدالة مختومة عند الإرسال بعدد مهام الهوية
   المنتظرة/الجارية، ثم الوصول. وسقفا قبول ذرّيان: سعة عامة
   وسقف منتظرين لكل هوية
   (`ISGHAA_QUEUE_MAX_WAITING_PER_IDENTITY`). الختم ثابت لا يُعاد
   حسابه عند المطالبة (إعادة الحساب تنهار إلى FIFO).
7. **انتهاء السجلات**: نتائج منتهية تُحذف بعد
   `ISGHAA_JOB_RETENTION_SECONDS`.
8. **عدم تكرار الرفع (idempotency)**: `Idempotency-Key` من العميل +
   بصمة محتوى خادمية (SHA-256 للصوت + النطاق) لكل هوية؛ إعادة رفع
   التسجيل نفسه تعيد المهمة الأصلية بلا خصم حصة ثانٍ، ونفس المفتاح
   بمحتوى مختلف `409`. الـclaim ذرّي (قفل/Lua/advisory lock) قبل
   حجز الحصة، والسجلات تنتهي بعد
   `ISGHAA_IDEMPOTENCY_RETENTION_SECONDS` (افتراضي 24 ساعة، والنافذة
   الفعلية مقيدة أيضًا باحتفاظ المهمة). بالذاكرة تنسى إعادة
   التشغيل السجلات؛ بـRedis/Postgres تصمد وتُشارك بين النسخ.
   التفاصيل في `app/idempotency.py`.

## المنفّذ فعليًا / التشغيل

```bash
.venv/bin/pip install -r requirements-store.txt
ISGHAA_STORE_BACKEND=redis    ISGHAA_REDIS_URL=redis://localhost:6379/0
# أو:
ISGHAA_STORE_BACKEND=postgres ISGHAA_POSTGRES_DSN=postgresql://…/isghaa
```

اختر واحدًا فقط. اختيار backend بدون URL/DSN أو حزمة = خطأ إقلاع
صريح (لا سقوط للذاكرة). الـURL/DSN من البيئة فقط ولا يُسجَّلان؛
`/health` يعرض `store_backend`/`store_ok` فقط.

**Redis فعليًا** (`ISGHAA_REDIS_KEY_PREFIX` افتراضي `isghaa`):
`quota:{identity}:<day>` عدّاد ms بـTTL ‏48 ساعة (حجز/ردّ Lua
ذرّي)؛ `job:{id}` سجل JSON؛ `jobs:finished` zset بزمن الانتهاء
للحذف بعد الاحتفاظ؛ `queue:normal|low|running` zsets أعضاؤها
`<seq>:<instance_id>:<identity_hash>:<fair_round>:<job_id>` (الهوية
مهشّرة في أعضاء الطابور؛ الأعضاء القديمة بلا هاش/جولة تُقرأ
بجولة 0 فلا تُحبس عند الترقية. سعة وسقف هوية وموضع وعمق
عالميون، والإرسال/المطالبة Lua بمفتاح `choose_next` نفسه تمامًا،
بمسح O(المنتظرين) محدود بالسعة العامة)؛ `instance:<id>` نبض بـTTL
‏30 ثانية؛ `idem:rec:{<identity_hash>}:<fingerprint>` سجل عدم تكرار
JSON و`idem:key:{<identity_hash>}:<key_hash>` ربط مفتاح ببصمة
و`idem:bind:…` فهرس ربط، كلها بـTTL الاحتفاظ والـclaim Lua ذرّي. لا lease لكل مهمة: استرداد مهام نسخة مات نبضها
(منتظرة/جارية) بتعليمها `failed/SERVICE_SHUTDOWN` وردّ حصتها.

**Postgres فعليًا**: جداول `isghaa_quota_daily`، `isghaa_jobs`،
`isghaa_idempotency_records` + `isghaa_idempotency_keys` (عدم تكرار
الرفع؛ claim داخل transaction بقفل advisory)
(سجل `record jsonb` + أعمدة `status/priority/instance_id/
enqueued_at/finished_at/seq/fair_round`؛ عمود `fair_round` يُضاف
بـ`ADD COLUMN IF NOT EXISTS` للجداول القائمة)؛ `isghaa_instances` (نبض) — تُنشأ
تلقائيًا عند الإقلاع إن وُجدت صلاحية DDL، وإلا تُنشأ مسبقًا من
`SCHEMA_DDL` في `app/postgres_store.py`. الحجز upsert ذرّي واحد،
إدخال الطابور بفحص السعتين وختم جولة العدالة داخل transaction
بقفل advisory، والمطالبة `FOR UPDATE SKIP LOCKED` بمفتاح العدالة
نفسه تمامًا (لا
التعميم المقترح سابقًا). اتصال واحد مقفل بقفل واحد حاليًا.
تنظيف صفوف حصة قديمة دوريًا (لا TTL تلقائي):

```sql
DELETE FROM isghaa_quota_daily WHERE quota_day < CURRENT_DATE - 2;
DELETE FROM isghaa_instances WHERE heartbeat_at < now() - interval '1 day';
```

**محلية الصوت (حدّ التنفيذ الحالي)**: المطالبة لمهام النسخة نفسها
فقط، لأن الصوت ملف مؤقت على نسخة الاستقبال ويُحذف بعد التحليل.
الحصة والسجلات والسعة مشتركة بين النسخ، والتنفيذ لا ينتقل. فصل
workers على أجهزة أخرى ينتظر قرار تسليم الصوت أدناه.

أقسام «خيار Redis/Postgres» التالية هي مبررات التصميم الأصلية؛
عند اختلافها عن هذا القسم فهذا القسم هو المنفّذ.

## خيار Redis (تصميم)

مفاتيح مقترحة (هوية الجهاز داخل `{…}` كـhash-tag لتوافق Cluster):

```
isghaa:quota:{device:<id>}:<YYYY-MM-DD>     string, integer milliseconds
isghaa:queue:normal                          zset, score = enqueue epoch ms
isghaa:queue:low                             zset, score = enqueue epoch ms
isghaa:job:{<job_id>}                        hash, fields = Job.to_record()
isghaa:job-lease:{<job_id>}                  string, TTL = visibility timeout
isghaa:ratelimit:{<ip>:<identity>}           zset sliding window (أو INCR+EXPIRE)
isghaa:register-ratelimit:{<ip>}             نفس الفكرة لتسجيل الأجهزة
```

- **الحصة بأعداد صحيحة (ms)** لا float، لتجنب أخطاء التقريب.
  الحجز سكربت Lua واحد (ذرّي): يقرأ `before`، `INCRBY`، يضبط
  `EXPIRE` ‏48 ساعة عند الإنشاء، ويعيد `{before, after}` فيُحسب
  `over_quota = before >= limit`. الاسترداد Lua بـ`MAX(0, …)`.
- **المطالبة (claim)** سكربت Lua: إن كان أقدم عنصر في `queue:low`
  تجاوز حد الانتظار → `ZPOPMIN low`، وإلا `ZPOPMIN normal`، وإلا
  `ZPOPMIN low`. مع المطالبة يُكتب `status=running` في hash المهمة
  ويُنشأ lease بـTTL؛ worker يمدد الـlease (heartbeat) أثناء
  التحليل، وانتهاؤه دون إتمام = إعادة إدراج بعدد محاولات أقصى ثم
  `failed` (dead-letter). عند الحالة النهائية: `EXPIRE` على hash
  المهمة بمدة الاحتفاظ بدل مهمة تنظيف منفصلة.
- بديل Streams + consumer groups يعطي PEL وإعادة تسليم جاهزة، لكن
  أولويتين + منع تجويع أصعب فيه؛ لذلك sorted sets + Lua هو المقترح.
- توكنات الأجهزة stateless (HMAC) فلا تحتاج تخزينًا. اختياريًا عند
  الحاجة للإلغاء الفردي: `isghaa:revoked-devices` (set) يُفحص عند
  التحقق — يضيف lookup لكل طلب، فلا يُفعَّل إلا لسبب إساءة فعلي.

## خيار Postgres

```sql
CREATE TABLE quota_daily (
    identity    text        NOT NULL,   -- 'device:<id>' | 'legacy:<id>'
    quota_day   date        NOT NULL,   -- UTC
    used_ms     bigint      NOT NULL DEFAULT 0 CHECK (used_ms >= 0),
    PRIMARY KEY (identity, quota_day)
);

CREATE TABLE jobs (
    id            text PRIMARY KEY,
    identity      text        NOT NULL,
    priority      text        NOT NULL CHECK (priority IN ('normal','low')),
    over_quota    boolean     NOT NULL,
    status        text        NOT NULL
                  CHECK (status IN ('queued','running','succeeded','failed')),
    request       jsonb       NOT NULL,  -- surah/ayah/riwaya/duration
    result        jsonb,                 -- null until succeeded
    error         text,
    audio_deleted boolean     NOT NULL DEFAULT false,
    quota_day     date        NOT NULL,
    attempts      int         NOT NULL DEFAULT 0,
    lease_expires_at timestamptz,
    created_at    timestamptz NOT NULL DEFAULT now(),
    started_at    timestamptz,
    finished_at   timestamptz
);
CREATE INDEX jobs_claim_idx    ON jobs (status, priority, created_at);
CREATE INDEX jobs_identity_idx ON jobs (identity, created_at DESC);
CREATE INDEX jobs_prune_idx    ON jobs (finished_at) WHERE finished_at IS NOT NULL;
```

- **حجز الحصة ذرّي بجملة واحدة** (`used_before` من نفس الجملة):

  ```sql
  INSERT INTO quota_daily (identity, quota_day, used_ms)
  VALUES ($1, $2, $3)
  ON CONFLICT (identity, quota_day)
  DO UPDATE SET used_ms = quota_daily.used_ms + EXCLUDED.used_ms
  RETURNING used_ms - $3 AS used_before_ms, used_ms;
  ```

  الاسترداد: `UPDATE … SET used_ms = GREATEST(0, used_ms - $3)
  WHERE identity=$1 AND quota_day=$2`.
- **المطالبة** بـ`FOR UPDATE SKIP LOCKED` (workers متعددة بلا تصادم)،
  مع ترقية المنخفضة المُعمّرة. ملحوظة: ترتيب «كل المنخفضة المُعمّرة
  قبل العادية FIFO» تعميم عادل لمنع التجويع الحالي (الذي يرقّي
  الأقدم فقط) — يُتحقق منه باختبار عقد قبل اعتماده:

  ```sql
  WITH next AS (
      SELECT id FROM jobs
      WHERE status = 'queued'
      ORDER BY
          CASE WHEN priority = 'low'
                AND created_at < now() - $low_max_wait::interval THEN 0
               WHEN priority = 'normal' THEN 1
               ELSE 2 END,
          created_at
      FOR UPDATE SKIP LOCKED
      LIMIT 1
  )
  UPDATE jobs j
  SET status = 'running', started_at = now(),
      attempts = attempts + 1,
      lease_expires_at = now() + $lease::interval
  FROM next WHERE j.id = next.id
  RETURNING j.*;
  ```

- تنظيف دوري: حذف `finished_at` الأقدم من الاحتفاظ، وحذف صفوف
  `quota_daily` الأقدم من يومين، وإعادة إدراج `running` منتهية
  الـlease (محاولات قصوى ثم `failed` + استرداد حصة).
- حد المعدل (rate limit) يبقى في الذاكرة/الـproxy أو جدول
  `rate_limit_buckets` بـ`INSERT … ON CONFLICT` عند تعدد النسخ.

**أيهما أولًا؟** لا تُشغّل الاثنين معًا في البداية. Postgres إن كانت
قاعدة بيانات مشغّلة أصلًا (حسابات/مزامنة عائلة لاحقًا) وتريد
معاملات وفحصًا سهلًا؛ Redis إن كان عنق الزجاجة معدل الطابور/الحصة.
الواجهات نفسها في الحالتين، فالقرار قابل للعكس.

## تسليم الصوت عند تعدد الـworkers (قرار قبل التوسع)

حاليًا: API والـworker عملية واحدة، الصوت ملف مؤقت محلي يُحذف بعد
التحليل. عند فصل الـworkers على أجهزة أخرى يلزم تسليم قصير العمر:
إما رفع مباشر للـworker المطالِب، أو object storage مشفّر بـTTL
دقائق يُحذف بعد التحليل مع lifecycle expiry كشبكة أمان. هذا يغيّر
وضع الخصوصية (الصوت يغادر جهازًا واحدًا) فيحتاج قرارًا صريحًا
وتوثيقًا للمستخدم قبل التنفيذ — لا يُفترض ضمنيًا. في كل الأحوال:
لا صوت في Redis/Postgres، ولا في سجل المهمة، ولا في اللوجات.

## خطوات النقل المرحلية

1. ✅ **الواجهات والسجل القابل للتسلسل** (`app/ports.py`,
   `Job.to_record()`, حقن في `create_app`) + اختبارات عقد محلية.
2. ✅ تنفيذ adapterي Redis وPostgres خلف
   `ISGHAA_STORE_BACKEND=memory|redis|postgres` باعتماديات اختيارية
   (`requirements-store.txt`) واختبارات عقد واحدة للثلاثة بـfakes.
   ⏳ المتبقي من هذه الخطوة: تشغيل اختبار الـintegration المُبوَّب
   ضد خادم Redis وPostgres حقيقيين (CI/testcontainers) قبل أي
   تشغيل إنتاجي بهما.
3. تشغيل ظل (shadow): كتابة مزدوجة للحصة/المهام ومقارنة النتائج
   دون تأثير على الردود، حتى تتطابق.
4. قطع عند حد يوم UTC (الحصة تبدأ نظيفة): إيقاف قبول، تصريف الطابور
   المحلي، تبديل التنفيذ، تحقق `/health` + طلب حقيقي كامل.
5. فصل workers الموديل عمليات/نسخ مستقلة تطالب من الطابور؛ نسخ API
   عديمة الحالة خلف load balancer. التزامن لكل worker من قياس
   فعلي (CPU/GPU) لا افتراض.
6. قياس قبل أي ادعاء سعة: زمن انتظار الطابور p50/p95، معدل إتمام،
   نسبة المنخفضة المُرقّاة، أخطاء/استردادات — ثم قرار عدد النسخ.
   هدف 10,000 طلب/ثانية مرحلي لاحق، لا يُدّعى من هذا التصميم وحده.

## حدود صريحة للوضع الحالي

- بالذاكرة (الافتراضي): إعادة تشغيل العملية تفقد الطابور والحصة
  والمهام، ونسخة واحدة فقط (نسختان = حصتان وطابوران منفصلان).
- بالدائم: الحصة والسجلات والسعة مشتركة وتنجو من إعادة التشغيل،
  لكن مهمة منتظرة/جارية على نسخة ماتت لا تُستأنف (الصوت محلي
  ويُمسح عند إقلاع نسختها) — تُسترد `failed` مع ردّ الحصة بعد
  انتهاء النبض (حتى ~دقيقة). `ISGHAA_TMP_DIR` لكل نسخة على حدة،
  لا يُشارك بين نسخ حية أبدًا (مسح اليتامى عند الإقلاع).
- استدعاءات المخزن الدائم متزامنة داخل حلقة الأحداث (مهلات
  اتصال/قراءة مضبوطة في Redis)؛ أبقِ الخادم قريبًا شبكيًا.
  Postgres باتصال واحد مقفل: عنق زجاجة مقصود مؤقتًا، والـpool
  خطوة تالية قبل أحمال كبيرة. حد المعدل ما زال ذاكرة لكل عملية
  (نسخ أكثر = حد فعّال أعلى؛ يُضبط عند الـproxy).
- هوية الجهاز مجهولة قابلة للسكّ (Sybil): حد معدل التسجيل لكل IP
  يبطئ حصد الحصص ولا يمنعه؛ المنع الأقوى يحتاج attestation
  (Play Integrity / App Attest) أو حسابات اختيارية — قرار منتج لاحق.
- توكن الجهاز stateless: لا إلغاء فردي؛ تدوير السر يلغي الجميع
  (يعيدون التسجيل بهوية جديدة).
- حد معدل الإرسال لكل (IP + هوية) مع سقف تجميعي لكل IP بثلاثة
  أضعافه (IPv6 يُجمع في /64): تدوير هويات من نفس IP لم يعد يفتح
  دلاء بلا حد، لكنه ما يزال يضاعف الحصة اليومية بسكّ هويات
  (يحدّه معدل التسجيل). حد المعدل ذاكرة لكل عملية.
- مدة الصوت لغير WAV معلنة من العميل (`duration_seconds`) لحجز
  الحصة؛ WAV تُقاس خادميًا. فكّ الصوت مقيد بالمدة المحجوزة
  (+ثانية سماح) فلا يُحلَّل تسجيل طويل مُعلَن قصيرًا كاملًا
  بثمن قصير؛ القياس الخادمي الكامل قبل الحجز يبقى تحسينًا
  لاحقًا (ffprobe) لا شرطًا لإغلاق ثغرة الحصة.
- تدوير `ISGHAA_DEVICE_TOKEN_SECRET` يبطل كل التوكنات
  (`DEVICE_TOKEN_INVALID`)؛ على التطبيق إعادة التسجيل عند 401
  بهذا الكود أو `DEVICE_TOKEN_EXPIRED` بدل إعادة المحاولة بنفسه.
