# بيئة بناء Android — الحالة والخطوات (إصغاء)

آخر فحص محلي: 2026-12-19. **لا يوجد بناء Android مُتحقق منه بعد**:
لم يُبنَ APK/AAB على هذه الآلة إطلاقًا، وكل ما تحت «الناقص» يمنع ذلك
حاليًا. هذا الملف توثيق تحضيري، وليس إثبات جاهزية نشر.

## ما هو موجود فعلًا

- Flutter 3.50.3 (stable) + Dart 3.14.3 في `~/workspace/flutter-sdk`
  (ليس على `PATH`؛ استخدم المسار الكامل أو أضفه). `flutter doctor`
  يؤكد: Flutter سليم، وAndroid toolchain مفقود بالكامل.
- إعدادات المشروع: Gradle wrapper 9.5.0، AGP 9.3.1، Kotlin 2.4.20
  (`android/settings.gradle.kts`)، `compileSdk = 37` (يتطلبه
  flutter_local_notifications 23)، `minSdk = 24` و`targetSdk = 36`
  (افتراضي Flutter الحالي)، NDK `28.2.13676358` (افتراضي Flutter)،
  Java/Kotlin target 17، desugaring مفعّل للإشعارات المجدولة.
- أيقونات legacy لكل الكثافات + adaptive icon
  (`mipmap-anydpi-v26` + foregrounds + monochrome للثيمات) من اللوجو
  المؤقت، وsplash لأندرويد 12+ (`values-v31`) فوق الـ legacy.
  الهوية مؤقتة (`docs/icons.md`)؛ أعد التوليد عند اعتماد النهائية.
- منطق توقيع release جاهز في `android/app/build.gradle.kts`: يقرأ
  `android/key.properties` إن وُجد (git-ignored مع `*.jks`/`*.keystore`)،
  وإلا وقّع بمفاتيح debug — بناء محلي للتجربة فقط، **غير قابل للنشر**.
  القالب: `android/key.properties.example`.
- أذونات الـ manifest الرئيسي موثقة في `docs/release.md`. ملحوظة
  دمج: `VIBRATE` ونسخة ثانية من `POST_NOTIFICATIONS`/`RECORD_AUDIO`
  تأتي من manifests الإضافات (flutter_local_notifications وrecord)
  وستظهر في الـ manifest المدمج النهائي؛ `VIBRATE` إذن عادي غير
  حساس لكنه جزء من بصمة الأذونات المعروضة للمستخدم/المتجر.

## الناقص على هذه الآلة (يمنع أي بناء Android)

1. **JDK**: لا `java`/`javac`/`keytool` إطلاقًا. يلزم JDK 17
   (حد Flutter/AGP الأدنى؛ Gradle 9.5 يحتاج JVM 17+ للتشغيل).
   يُفضّل تثبيت JDK 17 أو 21 LTS فقط — لا أحدث من اللازم بلا تحقق
   توافق AGP/Kotlin.
2. **Android SDK**: لا `ANDROID_HOME` ولا `adb`/`sdkmanager`.
   يلزم: command-line tools + `platform-tools` + منصة
   `platforms;android-37` (لأن compileSdk=37، رغم target=36) +
   build-tools متوافقة مع AGP 9.3.1 (اختر أحدث 37.x يعرضها
   `sdkmanager --list`) + NDK `28.2.13676358` + قبول التراخيص.
   لا حاجة لـ Android Studio كاملًا؛ أدوات سطر الأوامر تكفي وأخف.
   الحجم التقديري مجملًا بضعة GB (الـ NDK هو الأثقل) — القرص هنا
   فيه مساحة كافية، لكن التثبيت مؤجل بقرار صاحب المشروع.
3. **مفتاح توقيع**: لا `key.properties` ولا keystore. ينشئه المالك
   بنفسه (أدناه)؛ كلمات السر لا تمر بالمحادثة ولا تدخل git أبدًا.
4. **جهاز/محاكي اختبار**: لا جهاز متصل ولا emulator (يحتاج SDK +
   system image ثقيلة). بلا اختبار جهاز حقيقي لا تُعتمد الأذونات
   ولا الإشعارات الدقيقة ولا التسجيل فعليًا، مهما نجحت الاختبارات.
5. **قرارات مالك قبل أول نشر** (لا تُحسم في الكود صامتًا):
   - `applicationId = app.muaalem.muaalem_app` placeholder؛ لا يمكن
     تغييره بعد أول رفع للمتجر. يُنصح بهوية نهائية باسم «إصغاء»
     قبل أي رفع، مع محاذاة iOS bundle id إن رُغب.
   - `version: 1.0.0+1` في `pubspec.yaml` placeholder.
   - R8/minify/shrink غير مفعّلة حاليًا (افتراضي القالب). تفعيلها
     يصغّر الحجم لكنه يحتاج اختبار جهاز كامل (reflection في
     الإضافات) — لا تُفعَّل بلا ذلك الاختبار.
   - `ACCESS_FINE_LOCATION`: الدقة التقريبية تكفي للمواقيت/القبلة؛
     الإبقاء على FINE يزيد تدقيق Play. قرار إبقاء/حذف للمالك بعد
     اختبار أجهزة (بعضها لا يعطي موضعًا بدونه كما في تعليق الـ
     manifest).

## خطوات التحضير (عند قرار التثبيت، مرة واحدة)

```bash
# 1) JDK 17/21 LTS من مصدر رسمي، ثم:
export JAVA_HOME=<jdk-dir>
# 2) Android command-line tools (من developer.android.com) ثم:
export ANDROID_HOME=<sdk-dir>
sdkmanager "platform-tools" "platforms;android-37" \
  "build-tools;<أحدث 37.x من sdkmanager --list>" \
  "ndk;28.2.13676358"
# 3) ربط Flutter وقبول التراخيص:
flutter config --android-sdk "$ANDROID_HOME" --jdk-dir "$JAVA_HOME"
flutter doctor --android-licenses
flutter doctor -v   # يجب أن يصبح Android toolchain ✓
```

## التوقيع (المالك فقط، مرة واحدة)

```bash
keytool -genkeypair -v -keystore ~/isghaa-upload.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
cp android/key.properties.example android/key.properties
# املأ القيم محليًا؛ خزّن نسخة احتياطية مشفرة من .jks وكلمات السر
# خارج المستودع — فقدان مفتاح الرفع قبل Play App Signing يعقّد النشر.
```

عند إنشاء تطبيق Play: فعّل **Play App Signing** (Google يحتفظ بمفتاح
التوقيع النهائي، ومفتاحنا يبقى مفتاح رفع قابلًا للاستبدال عند الفقد).

## أوامر البناء والتحقق (بعد التحضير)

```bash
flutter pub get && flutter analyze && flutter test
# حزمة المتجر (AAB) — العنوان الإنتاجي إلزامي وقت البناء:
flutter build appbundle --release \
  --dart-define=ISGHAA_API_BASE_URL=https://<production-host>
# APK للتجربة الجانبية على جهاز فقط (ليس للنشر):
flutter build apk --release --split-per-abi \
  --dart-define=ISGHAA_API_BASE_URL=https://<production-host>
# تحقق: التوقيع ليس debug، والأذونات المدمجة كما هو متوقع:
apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
aapt2 dump permissions build/app/outputs/flutter-apk/app-release.apk
```

بدون `key.properties` سينجح البناء موقّعًا بـ debug — لا ترفع ناتجًا
كهذا لأي متجر. وبدون `--dart-define` للعنوان يفشل التحليل مغلقًا
(`BACKEND_NOT_CONFIGURED`) كما في `docs/release.md`.

## بوابات النشر المستقبلي (خارج الكود، بصدق)

- حساب Google Play Developer (رسوم تسجيل لمرة واحدة — إنفاق بقرار
  المالك، لم يُدفع شيء)، وسياسات وقت التقديم: targetSdk المطلوب
  حينها، نموذج Data safety (ميكروفون/موقع/إشعارات)، إعلان
  `SCHEDULE_EXACT_ALARM` كحالة أذان/منبّه، وتبرير الموقع الدقيق إن
  بقي، وسياسة خصوصية مستضافة برابط عام (المسودة في
  `docs/privacy-policy.md` تحتاج استضافة ومراجعة قانونية).
- أصول المتجر: أيقونة 512×512، feature graphic، لقطات شاشة حقيقية
  من جهاز، تصنيف محتوى — كلها بعد الهوية النهائية لا المؤقتة.
- متطلبات اختبار مغلق/تجريبي قد تفرضها Play على الحسابات الجديدة
  وقت التقديم؛ تُتحقق من وثائق Play الرسمية حينها لا من الذاكرة.
- لا اعتماد شرعي ولا تراخيص صوت قرّاء محسومة بعد (انظر README) —
  البناء التقني لا يعني جاهزية إطلاق.
