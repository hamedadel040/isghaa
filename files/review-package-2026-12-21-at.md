# حزمة at — إعداد توقيع release trial فعليًا (2026-12-21)

تكملة حزمة as: الأسرار رُفعت فعليًا والمفتاح وُلّد. لا قيم سرية في
هذا التقرير أو الشجرة. لا commit/push من هذه الحزمة — الدفع على
الأب، والأسرار صارت جاهزة قبله كما طلبت as.

## ما نُفّذ

1. **مساعد GitHub وُسّع بأمرَي أسرار Actions**
   (`~/workspace/custom-connectors/custom.github/bin/github_api.py`،
   ووثّقا في `CONNECTOR.md`):
   - `list-secrets --owner --repo`: أسماء فقط.
   - `set-secret --owner --repo --name --value-file <path|->`: يجلب
     المفتاح العام للريبو، يشفّر القيمة بـlibsodium
     `crypto_box_seal` (sealed box عبر ctypes على
     `libsodium.so.23` الموجودة على الجهاز — لا pynacl ولا
     cryptography مثبّتة، فلا اعتماد جديد)، ويرفع بـPUT. القيمة من
     ملف أو stdin أبدًا من argv، ولا تُطبع؛ التوكن عبر
     dynamic_credentials كالمعتاد ولم يظهر في أي مخرج. تحقق
     roundtrip محلي (keypair + seal + seal_open) ناجح قبل الرفع.
2. **Keystore تجربة ثابت وُلّد محليًا بـopenssl** (لا Java/keytool
   هنا): RSA 2048، شهادة ذاتية التوقيع CN=Isghaa Trial Release،
   صلاحية 10000 يوم، حاوية **PKCS12**، alias ‏`isghaa-trial`،
   كلمة مرور عشوائية 40 حرفًا أبجديًا-رقميًا (PKCS12 في Java
   يشارك كلمة المرور نفسها بين الحاوية والمفتاح، فسرّا كلمة المرور
   يحملان القيمة القوية نفسها). فُتحت الحاوية للتحقق وحُذف
   المفتاح الخاص المؤقت.
   - بصمة الشهادة العامة SHA-256 (ليست سرًا، للمقارنة مع ملخص
     أول run): `D1:B6:C7:7F:C3:E5:72:8D:AB:5E:21:EC:B5:25:57:BF:36:0F:8B:39:35:41:7F:4B:6C:CC:BD:D9:69:DF:9F:D3`
   - **النسخة الاحتياطية خارج الشجرة** في
     `~/workspace/user/isghaa-trial-signing/` (مجلد 700، ملفات
     600): `isghaa-trial-release.p12` + ملفا كلمة المرور + ملف
     الـalias. المكان فقط موثق هنا، بلا قيم. فقدان هذا المجلد =
     لا تحديث فوق التثبيتات القائمة، فاحتفظ بنسخة منه خارج هذا
     الجهاز أيضًا.
3. **الأسرار الأربعة رُفعت إلى `hamedadel040/isghaa`** وكلها
   201 Created، ثم تُحقق بـ`list-secrets` بالأسماء فقط:
   `ISGHAA_RELEASE_KEYSTORE_BASE64`،
   `ISGHAA_RELEASE_STORE_PASSWORD`، `ISGHAA_RELEASE_KEY_ALIAS`،
   `ISGHAA_RELEASE_KEY_PASSWORD`. ملف base64 المؤقت حُذف بعد الرفع.
4. **PKCS12 صريح في البناء**: الـworkflow يكتب
   `storeType=PKCS12` في `key.properties`، وGradle
   (`app/android/app/build.gradle.kts`) يقرؤه إن وُجد — لا تخمين
   لصيغة الحاوية. `apksigner` يقبل PKCS12 قياسيًا، وGradle/AGP
   يدعمه عبر `storeType`.

## التحقق

- `whoami` قبل أول تغيير: الحساب الصحيح.
- sealed-box roundtrip محلي ناجح؛ `list-secrets` قبل الرفع فارغ
  وبعده بالأسماء الأربعة.
- `flutter test test/release_security_test.dart`: **15/15 ناجحة**.
- `tools/ci/check_workflow.py`: صفر مشاكل.
- مسح الشجرة: لا keystore ولا كلمات مرور فيها؛ النسخة الوحيدة في
  `~/workspace/user/isghaa-trial-signing/` بصلاحيات مقيدة.

## الخطوة التالية (الأب)

ادفع الشجرة إلى `main` (workflow release + Gradle + docs +
اختبار + تقريرا as/at). الأسرار جاهزة، فأول run
«Android release trial APK» يجب أن يبني ويوقّع ويرفع
**isghaa-release-trial-apks**؛ قارن بصمة الشهادة في ملخص الـrun
بالبصمة أعلاه، وجرّب تثبيت بناء ثانٍ فوق الأول دون إلغاء — بقاء
البيانات هو الإثبات، ولا يُدَّعى قبل حدوثه على هاتف.

## حدود صادقة

- لم يُبنَ release APK بعد: إثبات PKCS12 مع Gradle/apksigner
  يكتمل بأول run أخضر، لا قبل.
- مفتاح تجربة جانبي، ليس مفتاح متجر؛ الانتقال للمتجر لاحقًا
  بشهادة مختلفة وإلغاء تثبيت مرة واحدة (نسخة احتياطية داخلية
  أولًا).
- لا باك إند إنتاجي، لا دقة مقيسة، لا اعتماد شرعي، ليست بيتا
  خارجية.
