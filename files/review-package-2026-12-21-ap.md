# حزمة ap — متابعة بناء Android debug APK فقط (2026-12-21)

أولوية واحدة: متابعة GitHub Actions run الخاص بـAndroid debug APK بعد
آخر دفع حتى اكتماله، وإصلاح عائق البناء فقط إن فشل. لا طبقات تحصين
جديدة ولا موقع ولا commit/push/نشر/إنفاق/إرسال.

## الـrun المتابَع

- Run ‏50692290681 (workflow «Android debug APK») على head ‏59f5c6a
  «Add Android debug APK workflow, fix adhkar load race»، أُنشئ
  2026-12-20T23:03:58Z، وتوبع حتى اكتمل.
- النتيجة: **failure** في job ‏«Build debug APK»، خطوة
  «Build debug APK» (‏`flutter build apk --debug`)، بعد نحو 5 دقائق
  ونصف. خطوة رفع الـartifact لم تُنفَّذ، فلا artifact ‏`isghaa-debug-apk`
  من هذا الـrun ولا حجم يُؤكَّد.

## التشخيص من سجل الـjob

فشل دمج المانيفست في مهمة `:app:processDebugMainManifest`:

- `app/android/app/src/debug/AndroidManifest.xml` يضبط
  `android:usesCleartextTraffic="true"` (تطوير فقط: باك إند محلي عبر
  مضيف المحاكي).
- `app/android/app/src/main/AndroidManifest.xml` يضبط السمة نفسها
  صراحة `false` (release: https فقط).
- بلا `tools:replace` يرفض الـmanifest merger القيمتين المتعارضتين
  ويفشل البناء: «Manifest merger failed: Attribute
  application@usesCleartextTraffic value=(true) … is also present …
  value=(false)». بقية البناء (تنزيل NDK، تجميع Java) مرّ حتى هذه
  النقطة؛ لا عائق آخر ظهر في السجل.

## الإصلاح في الشجرة (عائق البناء فقط)

- `app/android/app/src/debug/AndroidManifest.xml`: إضافة namespace
  ‏`tools` و`tools:replace="android:usesCleartextTraffic"` على عنصر
  `<application>` في debug وحده، مع تعليق يشرح السبب. قيمة release
  ‏(`false` في main) لم تُمسّ، وcleartext يبقى مفتوحًا في debug فقط
  كما كان مقصودًا.
- `app/test/release_security_test.dart`: تأكيدان ثابتان في اختبار
  مانيفست أندرويد القائم يمنعان رجوع العيب (debug يفتح cleartext
  وبـ`tools:replace` صريح).

## التحقق

- XML المانيفست المعدّل سليم البنية (تحقق بمحلّل XML).
- الاختبار المعدّل وحده محليًا: **ناجح** (‏1/1، «All tests passed!»).
- لا ادعاء نجاح بناء APK قبل دفع الإصلاح وظهور run أخضر وartifact
  ‏`isghaa-debug-apk` فعليًا؛ الدفع خارج صلاحية هذه الحزمة.

## حدود صادقة

الـAPK المقصود debug-signed للتجربة على هاتف حقيقي، ليس إصدار متجر.
لا خدمة موديل إنتاجية ولا دقة مقيسة ولا اعتماد شرعي موثق، صوت القراء
معطل بلا ترخيص، الشعار مؤقت، الفتاوى وإخراج الصوت مؤجلان، AI حفص
فقط. ليست جاهزية بيتا خارجية.
