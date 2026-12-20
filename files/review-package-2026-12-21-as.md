# حزمة as — APK تجربة release صغير قابل للتحديث (2026-12-21)

أولوية التقييم الأولى فقط (`files/evaluation-2026-12-21.md`): بناء
release موقّع ثابت مقسّم صغير. لا طبقات تحصين، لا موقع، لا
commit/push/نشر/إنفاق/إرسال من هذه الحزمة — الدفع ورفع الأسرار على
الأب (الخطوات الدقيقة أدناه).

## ما نُفّذ في الشجرة

1. **Workflow جديد `.github/workflows/android-release-apk.yml`**
   («Android release trial APK»): عند كل push على `main` ويدويًا،
   يبني `flutter build apk --release --split-per-abi` (AOT) بـFlutter
   3.50.3 وJDK 17، actions مثبّتة بـSHA كاملة، `permissions:
   contents: read`، بلا `pull_request` (الأسرار لا تقترب من كود
   غير موثوق). يرفع artifact منفصلًا واضحًا
   **`isghaa-release-trial-apks`** (30 يومًا) فيه
   `app-arm64-v8a-release.apk` + `app-armeabi-v7a-release.apk` +
   `app-x86_64-release.apk` + `SHA256SUMS.txt`، وملخص الـrun يعرض
   الأحجام والبصمات وبصمة شهادة التوقيع SHA-256 (معلومة عامة)
   ليتأكد المجرّب أن كل بناء يحمل الشهادة الثابتة نفسها، ويتحقق
   `apksigner verify` من توقيع كل APK قبل الرفع.
2. **توقيع ثابت عبر أسرار Actions** — أربعة أسرار فقط، لا أي سر في
   الشجرة أو هذا التقرير:
   `ISGHAA_RELEASE_KEYSTORE_BASE64`، `ISGHAA_RELEASE_STORE_PASSWORD`،
   `ISGHAA_RELEASE_KEY_ALIAS`، `ISGHAA_RELEASE_KEY_PASSWORD`.
   الـworkflow يفك الـkeystore على الـrunner المؤقت خارج مساحة
   العمل ويكتب `app/android/key.properties` (مُهمل في git) بقيم من
   البيئة دون طباعتها.
3. **فشل صريح بلا fallback صامت**: أول خطوة في الـworkflow تتحقق
   من الأسرار الأربعة وتفشل فورًا مسمّيةً الغائب منها. وفوقها حارس
   Gradle جديد في `app/android/app/build.gradle.kts`:
   `ISGHAA_REQUIRE_RELEASE_SIGNING=1` (يضعه الـworkflow) مع غياب
   `key.properties` = `GradleException`، و`key.properties` ناقص
   المفاتيح يفشل أيضًا بدل تخمين. الرجوع لتوقيع debug بقي محليًا
   فقط لـ`flutter run --release`.
4. **versionCode متزايد تلقائيًا**: `--build-number = 1000000 +
   github.run_number`، و`--split-per-abi` يضيف 1000×مؤشر المعمارية
   (+2000 لـarm64)، فكل بناء لاحق أعلى من سابقه ويُثبَّت تحديثًا
   فوقه محتفظًا بالبيانات المحلية. تحذير موثق في الـworkflow
   والوثائق: لا تخفض القاعدة أبدًا، وإن أُعيدت تسمية ملف
   الـworkflow (run_number يبدأ من 1 لworkflow جديد) ارفع القاعدة
   فوق آخر versionCode شُحن أولًا. `--build-name=1.0.0` مطابق
   لثابت الإصدار داخل التطبيق.
5. **توثيق `app/docs/release.md`**: قسم «Trial release APK
   (updateable)» كامل — الإعداد لمرة واحدة، خطوات التجربة على
   الهاتف، والانتقال الأول من debug (تصدير نسخة احتياطية مشفرة من
   داخل التطبيق، إلغاء تثبيت debug، تثبيت release، استعادة —
   مرة واحدة فقط لا كل بناء). حُدّثت فقرة التوقيع القديمة
   (placeholder) لتعكس الواقع الجديد.
6. **اختبار ثابت جديد** في `app/test/release_security_test.dart`
   يثبّت: split/release لا debug، أسماء الأسرار الأربعة، رسالة
   الفشل الصريح، حارس Gradle، قاعدة versionCode ورقم الـrun، اسم
   الـartifact، وغياب مُشغِّل `pull_request`.

## مقارنة الحجم

| البناء | الحجم | ملاحظة |
|---|---|---|
| debug universal الحالي (مقاس 2026-12-21) | **181.5 MB** | JIT، 3 معماريات، Vulkan validation، شهادة جديدة كل run، versionCode ثابت |
| release split arm64 (تقدير موسوم) | **~25–40 MB** | AOT، معمارية واحدة، شهادة ثابتة، versionCode متزايد |

التقدير من تفكيك التقييم: الأصول المضمّنة 8.88MiB خامًا (~3MiB
مضغوطًا) فقط؛ كتلة الـdebug كانت `libflutter.so`×3 ‏(~105MiB) +
`kernel_blob.bin` ‏(~36MiB مضغوطًا) + Vulkan ‏(~15MiB)، وكلها
غائبة عن release مقسّم. الرقم الحقيقي يظهر في ملخص أول run ناجح —
لم يُبنَ release فعليًا بعد، فلا ادعاء قياس.

## خطوات الأب الدقيقة (بالترتيب — الأسرار قبل الدفع)

رفع الأسرار لم يُنفَّذ هنا: مساعد GitHub المحفوظ لا يملك أمر أسرار
(`whoami/actions/create-repo/push-tree` فقط)، ولا Java/keytool في
بيئة العمل لتوليد keystore أصلًا. الخطوات:

1. على جهاز موثوق فيه JDK، ولّد مفتاح التجربة مرة واحدة بكلمات
   مرور عشوائية طويلة أبجدية-رقمية تُحفظ في مدير كلمات مرور، مع
   نسخة احتياطية غير متصلة من الـ`.jks` وكلماته (فقدانها = لا
   تحديث فوق التثبيتات القائمة أبدًا):

   ```sh
   keytool -genkeypair -v \
     -keystore isghaa-trial-release.jks \
     -alias isghaa-trial \
     -keyalg RSA -keysize 2048 -validity 10000
   base64 -w0 isghaa-trial-release.jks > isghaa-trial-release.jks.b64
   ```

   (macOS: `base64 -i isghaa-trial-release.jks -o isghaa-trial-release.jks.b64`.)
   هذا مفتاح تجربة جانبي، ليس مفتاح رفع متجر؛ بناء المتجر لاحقًا
   بشهادة مختلفة وسيتطلب إلغاء تثبيت مرة أخرى (نسخة احتياطية
   داخلية أولًا).
2. ارفع الأسرار الأربعة إلى `hamedadel040/isghaa` (Settings →
   Secrets and variables → Actions)، أو بـGitHub CLI بحيث لا تظهر
   القيم في سجل الأوامر:

   ```sh
   gh secret set ISGHAA_RELEASE_KEYSTORE_BASE64 < isghaa-trial-release.jks.b64
   gh secret set ISGHAA_RELEASE_STORE_PASSWORD   # يطلب القيمة تفاعليًا
   gh secret set ISGHAA_RELEASE_KEY_ALIAS --body isghaa-trial
   gh secret set ISGHAA_RELEASE_KEY_PASSWORD     # يطلب القيمة تفاعليًا
   ```
3. ادفع الشجرة الحالية إلى `main` (4 ملفات: workflow جديد +
   `build.gradle.kts` + `release.md` + اختبار). الدفع قبل رفع
   الأسرار يجعل run الـrelease أحمر عمدًا برسالة تسمّي الأسرار
   الغائبة — هذا هو السلوك المطلوب، لا عطل.
4. تابع run «Android release trial APK»: عند الخضرة نزّل
   **isghaa-release-trial-apks**، ثبّت `app-arm64-v8a-release.apk`،
   وقارن بصمة الشهادة في ملخص الـrun بين بناءين متتاليين، وجرّب
   تثبيت البناء الثاني فوق الأول دون إلغاء — بقاء البيانات هو
   إثبات إصلاح عيب التحديث، ولا يُدَّعى قبل حدوثه على هاتف.

## التحقق المنفّذ هنا

- YAML الـworkflow سليم، وكل كتل `run:` تمر `bash -n`،
  و`tools/ci/check_workflow.py` صفر مشاكل (يشمل الملف الجديد).
- حارس الأسرار مُحاكى محليًا: غيابها → خروج 1 مع تسميتها،
  حضورها → خروج 0. حساب versionCode مُتحقق (run 7 ⇒ build-number
  ‏1000007 وarm64 نهائي 1002007).
- `flutter test test/release_security_test.dart`: **15/15 ناجحة**
  (منها الاختبار الجديد؛ فشل أول بسبب ذكر `pull_request` في تعليق
  الترويسة فصُحّح الاختبار ليفحص المُشغِّل نفسه)، و`dart analyze`
  نظيف.
- مسح أنماط أسرار على الفرق كاملًا: نظيف. لا قيم سرية في الشجرة
  أو التقرير.

## حدود صادقة

- لم يُبنَ أي release APK بعد ولم تُرفع أسرار: النتيجة تكتمل عند
  خطوات الأب أعلاه وأول run أخضر وتثبيت تحديث فعلي على هاتف.
- الحجم 25–40MB تقدير موسوم لا قياس.
- لا باك إند إنتاجي داخل البناء (التحليل fail-closed)، لا دقة
  مقيسة، لا اعتماد شرعي، ليست بيتا خارجية ولا نسخة متجر.
