# حزمة قياس موديل المعلم على Kaggle

تقيس `obadx/muaalem-model-v3_2` الرسمي من Hugging Face: زمن التحميل، الذاكرة (RAM وVRAM)، استدلال مقاطع 5/10/20 ثانية على CPU وGPU، batch ‏4×10 ثوانٍ، وتزامن 1/2/4. النتيجة تقرير JSON واحد.

**تنبيه صريح:** الصوت الافتراضي مولّد صناعيًا للقياس الزمني فقط، وليس تلاوة، فلا يقيس دقة التصحيح. لقياس مقطع حقيقي إضافي ضع ملف WAV ‏16kHz mono وعرّف `REAL_AUDIO_PATH`.

## الملفات
- `muaalem-benchmark.ipynb` — النوت بوك الجاهز للرفع.
- `benchmark_muaalem.py` — نفس الكود كسكربت مستقل.
- `kernel-metadata.json` — قالب رفع Kaggle API، استبدل `YOUR_KAGGLE_USERNAME`.

## الرفع اليدوي (الأسهل)
1. افتح kaggle.com ← Create ← New Notebook ← File ← Import Notebook وارفع `muaalem-benchmark.ipynb`.
2. من Settings: Accelerator ← GPU T4 x2، وفعّل Internet (لتنزيل الموديل).
3. Run All. التقرير يظهر JSON في آخر خلية ويُحفظ `muaalem_benchmark.json` في Output.

## الرفع بـ Kaggle API
```bash
pip install kaggle   # يحتاج kaggle.json من إعدادات حسابك
# عدّل id في kernel-metadata.json لاسم مستخدمك
kaggle kernels push -p .
kaggle kernels output YOUR_KAGGLE_USERNAME/muaalem-benchmark -p ./out
```

## الإصدارات المثبتة (إصلاح فشل transformers 5.20.2)
التشغيل الأول فشل لأن `quran-muaalem` يعلن حدودًا دنيا فقط (`transformers>=4.55.0`، `numpy>=2.2.6`، `torch>=2.7.0`) فسحب pip ‏transformers 5.20.2 الذي كسر استيراد `AutoFeatureExtractor/GenerationMixin` مع numpy فلم يُحمّل الموديل. الحزمة الآن تثبّت:
- `transformers==4.55.4` — آخر باتش من 4.55 التي حُفظ بها الموديل v3_2 (framework versions في بطاقة الموديل: Transformers 4.55.0، PyTorch 2.8.0).
- `numpy==2.2.6` — الحد الأدنى المعلن في quran-muaalem 0.4.6 نفسه.
- `tokenizers==0.22.2` و`huggingface_hub>=0.34,<1.0` — نطاق توافق transformers 4.55.
- `quran-muaalem==0.4.6` — أحدث إصدار رسمي وقت الإصلاح.
- torch لا يُعاد تثبيته: نسخة Kaggle CUDA تحقق `>=2.7.0` وإعادة تثبيته قد تفقد بناء GPU.
- بديل احتياطي تلقائي عند فشل التثبيت أو الاستيراد: `transformers==4.57.6` (آخر 4.x) مع `numpy>=2.2.6,<2.4`، ثم ملاذ أخير `quran-muaalem --no-deps` مع تبعياته الخفيفة فقط (يتجاوز سلسلة nemo-toolkit الثقيلة غير اللازمة لموديل v3_2). التحقق من الاستيراد يتم في عملية فرعية قبل القياس، وفحص الإصدارات بالـmetadata دون استيراد transformers حتى لا يُخزّن إصدار مكسور في العملية. لو شغّلت خلية قديمة قبل هذا الإصلاح أعد تشغيل الـkernel ثم Run All.

## إصلاح dtype على GPU ‏(T4)
القياس الفعلي: CPU نجح، وGPU ‏T4 فشل في warmup بخطأ `expected scalar type Float but found BFloat16` داخل LayerNorm، لأن الكود كان يحمّل الموديل bfloat16 على CUDA بينما طبقات norm تبقى float32، وT4 ‏(sm_75) لا يدعم bf16 أصلًا. الإصلاح في `pick_dtype`: على CUDA يُستخدم **float16** للكروت قبل Ampere ‏(T4) وbfloat16 فقط من Ampere ‏(sm_80+)، ومدخلات الاستدلال العائمة تُحوّل لنفس dtype الموديل (`_cast_inputs`)، ولو فشل warmup في نصف الدقة يُعاد تحميل الموديل **float32** ويُعاد المحاولة مرة واحدة ويُوثق ذلك في التقرير (`dtype` و`dtype_fallback_from`). CPU يبقى float32 كما كان. للتجاوز اليدوي: `MUAALEM_GPU_DTYPE=float16|bfloat16|float32`.

## ملاحظات
- غياب GPU لا يوقف القياس: يعمل CPU ويطبع تحذيرًا صريحًا.
- فشل تنزيل الموديل أو تحميله يظهر في حقل `error` مع traceback مختصر داخل JSON، لا ينهار بصمت.
- أول تشغيل ينزّل حوالي 2.4GB أوزان FP32، فاصبر على خلية التحميل.

## API تطوير مؤقتة عبر نفق (muaalem-api-tunnel.ipynb)
نوت بوك ثانٍ (`muaalem-api-tunnel.ipynb` + `muaalem_api_tunnel.py` مكافئ حرفيًا): نفس الإصدارات المثبتة، يحمّل الموديل على GPU ‏float16 ‏(T4)، يشغّل FastAPI بمفتاح API عشوائي يُطبع **مرة واحدة** في بانر المخرجات (مثال curl فيه placeholder، وإعادة فتح النفق لا تعيد طباعة المفتاح)، ويفتح نفق Cloudflare سريعًا مجانيًا بلا حساب (ينزّل `cloudflared` تنزيلًا ذرّيًا ويتحقق أنه يعمل، ويشغّل quick tunnel) ويطبع الرابط العام ومثال curl، ثم يبقي الجلسة حية ويراقب النفق ويعيد فتحه برابط جديد مع backoff لو مات.
- `GET /health` بلا مصادقة لكن مع rate limit: الحالة و`ready` والجهاز وdtype.
- `POST /analyze` بهيدر `X-API-Key`: multipart فيه `file` صوت و`surah` و`ayah_start` و`ayah_end` و`riwaya=hafs` (غير حفص يُرفض 422). الرد JSON: زمن التحليل، الفونيمات المتوقعة والمرجعية، قائمة الأخطاء من `explain_error`، وإشعار AI الإلزامي عربي/إنجليزي. الصوت يُفك في الذاكرة ولا يُخزَّن، وملف الـspool المؤقت يُغلق (فيُحذف) على كل المسارات.
- **تحصين خادمي (2026-12-18):** المصادقة في ASGI middleware قبل قراءة الجسم، وكل مسار عدا `/health` يتطلب المفتاح (`/docs` و`/openapi.json` معطّلة أصلًا)؛ مقارنة مفتاح ثابتة الزمن على bytes؛ rate limiting لكل عميل وعالميًا ‏(تحليل 20/دقيقة للعميل و60 عالميًا، فشل مصادقة 10/دقيقة، health ‏120/دقيقة؛ الرد 429 مع `Retry-After`)؛ سقف جسم طلب يُفرض أثناء الـstreaming قبل تحليل multipart ‏(413 حتى مع chunked بلا Content-Length)؛ حدود 25MB و180 ثانية و60 آية للطلب مع تحقق من نطاق الآيات بعدد آيات السورة الفعلي؛ فحص magic bytes للصوت (zip/غير الصوت يُرفض 422 قبل ffmpeg) وسقف فك ترميز `ffmpeg -t` ضد التمدد؛ تزامن تحليل محدود (2) مع مهلة انتظار ثم 503؛ أخطاء عميل عامة بـ`error_id` والـtraceback في لوج الخادم فقط؛ هيدرز أمنية على كل رد وCORS معطّل إلا بقائمة origins صريحة (`MUAALEM_CORS_ORIGINS`)؛ الخادم على 127.0.0.1 فقط و`proxy_headers` معطّل. متغيرات ضبط اختيارية: `MUAALEM_RATE_*_PER_MIN` و`MUAALEM_MAX_AYAHS` و`MUAALEM_MAX_CONCURRENT` و`MUAALEM_QUEUE_TIMEOUT`.
- **اختبارات محلية:** `kaggle/tests/` فيها 53 اختبار pytest بموديل وهمي (401/429/413/422/503، health، عدم تسريب traceback/مسارات، إغلاق spool، فك WAV احتياطي، طباعة المفتاح مرة واحدة). التشغيل: `python -m pytest kaggle/tests -q` (يحتاج fastapi/httpx/pytest/numpy؛ ffmpeg إن وُجد).
- **متبقٍّ موثق:** تنزيل `cloudflared` من GitHub `latest` عبر HTTPS بلا checksum مثبت (لا تنشر Cloudflare checksums لهذه الملفات) — مقبول لنفق تطوير مؤقت لا لإنتاج؛ لا مهلة قتل لاستدلال الموديل نفسه إن علق داخل GPU (التزامن المحدود والـ503 يخففان الأثر)؛ هوية العميل للـrate limit تعتمد `CF-Connecting-IP` من حافة Cloudflare لأن المنفذ محلي ولا مدخل إلا النفق.
- **مؤقت صراحة:** الرابط عشوائي كل تشغيل ويموت بقفل جلسة Kaggle (12 ساعة كحد أقصى أو خمول أو نفاد حصة GPU). جسر تطوير فقط، لا إنتاج، ولا سيرفر دائم على Kaggle.
- التشغيل: استورد النوت بوك، فعّل GPU T4 x2 وInternet، ثم Run All وانسخ الرابط والمفتاح من المخرجات. الخلية الأخيرة لا تنتهي عمدًا طالما تريد الرابط حيًا، واقفل الجلسة عند الانتهاء حتى لا تُحرق حصة GPU.
