# تطبيق Supabase على staging — دليل تشغيل آمن (إصغاء)

> **الحالة الصريحة: المخطط مطبق على مشروع `isghaa` الحي (٨
> جداول)؛ هذا الدليل لبيئات staging/التجربة فقط، لا لإعادة
> التطبيق على الحي.** السكربت والاختبارات هنا مختبَرة محليًا
> بوهميات (fake psql) وثابتًا فقط. إثبات عزل RLS حيًا يكون
> باختبار المستخدمين الحقيقيين (`RLS-REAL-USERS.md`، جاهز ولم
> يُشغَّل) — قبل نجاحه لا تُفعَّل الحسابات لمستخدمين.

## الأدوات

| الملف | الدور |
|---|---|
| `scripts/staging_apply.py` | فحص مسبق + خطة + تطبيق متتبَّع + تحقق. **dry-run افتراضيًا** |
| `tests/rls_isolation.sql` | اختبار عزل مستخدمين حي على staging (transaction تنتهي بـROLLBACK دائمًا) |
| `scripts/staging_rollback.sql` | تراجع staging فقط، محروس بعبارة تأكيد داخل الجلسة |
| `verify.sql` | استعلامات قراءة فقط يدوية في SQL editor (بديل بصري للتحقق) |
| `tests/test_staging_apply.py` | اختبارات محلية وهمية لبوابات الأمان |

الـmigrations نفسها DDL عادي **غير idempotent** (إعادة تشغيلها
تفشل). الـidempotency هنا من جدول تتبع
`private.isghaa_migration_history` (version + name + SHA-256 للملف)
يُكتب داخل نفس transaction الـmigration وتحت advisory lock:
إعادة التشغيل تطبق المتبقي فقط أو لا شيء. أي انحراف — ملف تغيّر
بعد تطبيقه (checksum drift)، نسخة مطبقة غير موجودة في المستودع،
فجوة في الترتيب، أو جداول/سياسات موجودة بلا سجل تتبع (طُبّقت
يدويًا من SQL editor أو `supabase db push`) — يوقف السكربت بدل
التخمين. **لا تخلط طرق التطبيق على نفس قاعدة البيانات.**

## المتطلبات

- `psql` على جهاز المشغّل (السكربت Python 3 قياسي، بلا حزم).
- قاعدة staging منفصلة عن الحي (مشروع Supabase منفصل أو
  `supabase start` محليًا بـDocker). لا تبدأ بالمشروع الحي.
- دور اتصال بصلاحيات مالك: إنشاء في `public` وtrigger على
  `auth.users` (على Supabase: دور `postgres` عبر اتصال مباشر أو
  pooler بوضع session). مفتاح `service_role`/API لا يكفي ولا
  يُستخدم هنا.
- نسخة احتياطية/نقطة استعادة قبل أي تطبيق، حتى على staging.

## الأسرار

الاتصال عبر متغيرات بيئة libpq فقط: `PGHOST` و`PGPORT`
و`PGDATABASE` و`PGUSER`، وكلمة المرور عبر `PGPASSWORD` أو
`~/.pgpass` — **أبدًا على سطر الأوامر** (تظهر في قائمة العمليات)
ولا في ملف داخل المستودع ولا في سجل. السكربت لا يطبع قيم
الاتصال، ويمررها لـ`psql` عبر البيئة لا argv، وينقّح مخرجات
`psql` من أي قيمة اتصال قبل طباعتها، ويفرض `PGSSLMODE=require`
للأهداف البعيدة ما لم يضبط المشغّل `PGSSLMODE` صراحة بنفسه.

```bash
export PGHOST=... PGPORT=5432 PGDATABASE=postgres PGUSER=...
# كلمة المرور من مدير أسرار/جلسة آمنة، لا من ملف في المستودع:
export PGPASSWORD=...        # أو ~/.pgpass بصلاحيات 600
export ISGHAA_TARGET_ENV=staging
```

## خطوات التشغيل

### 1) Dry-run محلي (الافتراضي، بلا أي اتصال)

```bash
python3 supabase/scripts/staging_apply.py
```

فحص مسبق للملفات: أسماء `YYYYMMDDHHMMSS_name.sql` مرتبة وفريدة،
غير فارغة، بلا أشكال أسرار، بلا transaction control (السكربت
يلفّ كل migration في transaction)، بلا أوامر psql meta. يطبع
الخطة وبصمة SHA-256 مختصرة لكل ملف. لا يتصل بشيء.

### 2) فحص الهدف للقراءة فقط + بصمة الهدف (fingerprint)

```bash
python3 supabase/scripts/staging_apply.py --check-db
```

استعلامات قراءة فقط: إصدار Postgres، وجود أدوار
`anon/authenticated/service_role` و`auth.users`/`auth.uid()`،
صلاحيات الإنشاء والـtrigger، حالة سجل التتبع، وأي جداول/سياسات
موجودة سلفًا. يطبع خطة «مطبق/معلّق» و**fingerprint** للهدف
(هاش قصير من host/port/db/user — لا يكشف القيم). قارنه بما
تتوقعه لقاعدة staging قبل المتابعة؛ هو ما ستؤكد به في الخطوة 4.

### 3) نسخة احتياطية

خذ snapshot/نسخة من لوحة Supabase أو `pg_dump` إلى مكان خارج
المستودع. التراجع بعد بيانات حقيقية = استعادة نسخة أو migration
أمامية، لا حذف.

### 4) التطبيق (بوابات صريحة كلها قبل أي اتصال)

```bash
python3 supabase/scripts/staging_apply.py --apply \
  --confirm "APPLY ISGHAA STAGING" \
  --confirm-target <fingerprint من الخطوة 2>
```

البوابات: `ISGHAA_TARGET_ENV=staging` بالضبط + عبارة التأكيد حرفيًا
+ fingerprint مطابق للهدف الحالي (تأكيد *أي* قاعدة، لا مجرد نية
التطبيق). ثم: bootstrap لجدول التتبع (RLS مفعّل، بلا أي صلاحيات
لأدوار API)، وكل migration معلّقة في transaction واحدة
(advisory lock + حارس «غير مطبقة» + جسم الـmigration + سطر
التتبع)، فشل أي خطوة يرجع بتلك الـmigration كاملة. إعادة
التشغيل بعد نجاح كامل: «nothing to apply» + تحقق، بلا أي DDL.

### 5) التحقق البنيوي وRLS (يُشغَّل تلقائيًا بعد التطبيق)

```bash
python3 supabase/scripts/staging_apply.py --verify   # قراءة فقط
```

يفحص: الجداول الثمانية، RLS عليها كلها، مصفوفة السياسات الـ21
حرفيًا وكلها `authenticated` فقط، غياب سياسات `(true)`، `anon`
بلا صلاحيات جداول ولا تنفيذ RPCs، مصفوفة GRANT الـ30 حرفيًا،
الـRPCs الثلاثة security definer بـ`search_path` فارغ، دوال
`private` الـ12 وإغلاق schema أمام `anon`، الـtriggers الـ13
ومنها trigger التسجيل على `auth.users`، قواعد حذف FK (CASCADE
عدا رابطي SET NULL الموثقين)، وتطابق سجل التتبع مع ملفات
المستودع وبصماتها. أي FAIL = القاعدة غير صالحة للاستخدام.

### 6) اختبار عزل المستخدمين الحي

```bash
psql -X -v ON_ERROR_STOP=1 -f supabase/tests/rls_isolation.sql
```

يحاكي أدوار PostgREST (`SET LOCAL ROLE` + `request.jwt.claim.sub`)
داخل transaction واحدة تنتهي بـROLLBACK: ولي/طفل مرتبط/غريب/anon،
رؤية العائلة والمقاعد والتقدم، دعوة برضا صاحب الحساب وعدم إعادة
استخدامها، نقاط الطفل محروسة، `ayah_marks` لصاحبها فقط حتى أمام
الولي، حماية آخر ولي، وحذف حساب كامل. أي فشل يرفع
`ISOLATION FAIL: ...`. لا يُشغَّل على production أبدًا رغم
الـROLLBACK. ملاحظة: إدخال صفوف دنيا في `auth.users` يفترض
افتراضات مخطط Auth الحالي؛ إن أضاف Supabase أعمدة NOT NULL
مستقبلًا فموضع التعديل هو إدخال البذرة فقط.

### 7) بعد نجاح staging فقط

- إعدادات Auth في اللوحة (ليست SQL): تأكيد البريد، حد أدنى لكلمة
  المرور، قوالب البريد، حدود المعدل.
- قرار التطبيق على المشروع الحي خطوة منفصلة بقرار صريح ونسخة
  احتياطية؛ نفس السكربت يعمل لكن `ISGHAA_TARGET_ENV=staging`
  بوابة مقصودة تمنع التشغيل العرضي — تغييرها قرار واعٍ موثق،
  لا تعديل عابر.

## التراجع

- **قبل أي بيانات حقيقية (staging فقط)**:
  `scripts/staging_rollback.sql` يحذف كائنات هذه الـmigrations
  بالاسم (trigger التسجيل، الجداول الثمانية، RPCs، دوال
  `private`، سجل التتبع، ثم schema `private` بلا CASCADE فيفشل
  ويرجع بالكل إن وُجد شيء غير متوقع). محروس: يرفض العمل ما لم
  تُضبط عبارة التأكيد في نفس جلسة psql (انظر ترويسة الملف).
- **بعد بيانات مستخدمين حقيقية**: ممنوع الحذف. استعادة نسخة
  احتياطية أو migration أمامية مصممة لهجرة البيانات.
- **تطبيق جزئي فاشل**: كل migration ذرّية، فإما مطبقة ومسجلة أو
  غير موجودة. أصلح السبب وأعد التشغيل؛ سيكمل من المعلّق.
- **انحراف checksum**: لا تعدّل migration مطبقة أبدًا؛ أضف
  migration جديدة بالتعديل.

## الاختبارات المحلية (بلا قاعدة حية)

```bash
python3 -m unittest discover -s supabase/tests -v
```

تغطي: dry-run الافتراضي بلا اتصال، بوابات التأكيد الثلاث قبل أي
اتصال، ترتيب التطبيق وذرّيته، إعادة التشغيل idempotent، رفض
الانحراف/الفجوة/الحالة الجزئية، تنقيح الأسرار من المخرجات،
وبنية ملفي العزل والتراجع. **حدودها**: وهمية/ثابتة؛ لا تثبت
تنفيذ SQL على Postgres ولا سلوك RLS حيًا — ذلك هو تشغيل staging
أعلاه، وهو لم يحدث بعد.
