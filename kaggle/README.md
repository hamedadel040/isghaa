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

## خادم تجربة التحليل عبر نفق (muaalem-api-tunnel.ipynb)
نوت بوك ثانٍ (`muaalem-api-tunnel.ipynb` + `muaalem_api_tunnel.py` مكافئ حرفيًا، يُولَّد بـ`build_notebook.py`): **يشغّل باك إند المشروع الحقيقي نفسه** (`backend/app`، عقد v3) بالموديل الحقيقي على GPU ‏float16 ‏(T4)، خلف بوابة مفتاح تجربة عشوائي يُطبع **مرة واحدة** في بانر المخرجات، ويفتح نفق Cloudflare سريعًا مجانيًا بلا حساب ويطبع الرابط العام، ثم يبقي الجلسة حية ويراقب النفق ويعيد فتحه برابط جديد مع backoff لو مات. كود الباك إند يأتي من `ISGHAA_BACKEND_DIR` إن ضُبط، أو `../backend` بجوار السكربت في نسخة repo، أو shallow clone للمستودع العام (`ISGHAA_REPO_URL`/`ISGHAA_REPO_REF`، الافتراضي `main` ويُطبع commit المحلول؛ ثبّت ref على commit لجلسة قابلة للتكرار).
- العقد هو عقد الباك إند الحالي حرفيًا: `GET /health` و`GET /ready`، ثم `POST /v1/devices/register` (201)، ثم `POST /v1/analyze` multipart ‏(202 مهمة) و`GET /v1/jobs/{job_id}` حتى `succeeded|failed` — بطابور وحصة وidempotency وغلاف أخطاء موحّد. غير حفص يُرفض `422 RIWAYA_NOT_SUPPORTED_FOR_AI`. لا يوجد مسار `/analyze` القديم المتزامن.
- **بوابة المفتاح:** كل المسارات تتطلب `X-API-Key` بما فيها `/health` وتسجيل الجهاز (التسجيل مجهول بطبيعته، فبلا بوابة يستطيع أي من يعرف الرابط سكّ هويات وحرق حصة GPU). الرفض `401 TRIAL_KEY_REJECTED` (ليس `UNAUTHORIZED` حتى لا يعيد التطبيق تسجيل الجهاز عبثًا)، وفشل المصادقة محدود المعدل لكل عميل وعالميًا ‏(429 `TRIAL_RATE_LIMITED` مع `Retry-After`)، والمقارنة ثابتة الزمن على bytes. مصادقة الباك إند نفسها (device token) تعمل داخل البوابة كما في الإنتاج، بسرّ جهاز جديد لكل جلسة لا يُطبع أبدًا.
- إعدادات الجلسة الافتراضية: تزامن تحليل 1 (موديل مقيم واحد على كارت واحد والطابور يحمل الباقي)، metrics معطّلة (لا admin عبر نفق عام)، `ISGHAA_TRUSTED_PROXY_IPS=127.0.0.1` لأن cloudflared هو المدخل الوحيد، وwarmup يبدأ فورًا ومراقب يطبع `MODEL READY` عند الجاهزية. الخادم على 127.0.0.1 فقط، وaccess log معطّل، وهيدرز أمنية على كل رد.
- `MUAALEM_TUNNEL_FAKE_MODEL=1` للاختبار المحلي فقط: باك إند بموديل وهمي **موسوم** `is_fake=true` وبانر تحذيري صريح — لا تصحيح حقيقي.
- **اختبارات محلية:** `kaggle/tests/` تختبر البوابة والعقد على الباك إند الحقيقي بموديل وهمي موسوم (مفتاح على كل المسارات، 401/429، register→analyze→poll، رفض غير حفص، غياب المسار القديم، تطابق النوت بوك مع السكربت). التشغيل: `backend/.venv/bin/python -m pytest kaggle/tests -q`.
- **متبقٍّ موثق:** تنزيل `cloudflared` من GitHub `latest` عبر HTTPS بلا checksum مثبت (لا تنشر Cloudflare checksums لهذه الملفات) — مقبول لنفق تجربة مؤقت لا لإنتاج.
- **مؤقت صراحة:** الرابط والمفتاح عشوائيان كل تشغيل ويموتان بقفل جلسة Kaggle (خمول أو نفاد حصة GPU). جسر تجربة/تطوير فقط، لا إنتاج، ولا سيرفر دائم على Kaggle.
- التشغيل: استورد النوت بوك، فعّل GPU T4 x2 وInternet، ثم Run All وانسخ الرابط والمفتاح من البانر. في التطبيق: الدرج ← «إعدادات تجربة التحليل» ← لصق الرابط والمفتاح ← حفظ ← اختبار الاتصال، ثم التحليل من التسميع (حفص فقط). الخلية الأخيرة لا تنتهي عمدًا طالما تريد الرابط حيًا، و**اقفل الجلسة عند الانتهاء** حتى لا تُحرق حصة GPU.
