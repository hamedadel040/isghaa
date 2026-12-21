# حزمة ba — متابعة بناء release trial ورابط arm64 المباشر

- أحدث Android release trial run: **50714755851** على head `f30dafb`
  («Reference-first audit of complex sections»)، بدأ 2026-12-21T02:30:37Z
  واكتمل **success** بلا خطوات فاشلة (وظيفة «Build release trial APK»).
- artifact: `isghaa-release-trial-apks` رقم 17401459269،
  43,805,266 بايت، ينتهي 2027-01-20T02:36:42Z.
- نُزّل الـartifact عبر GitHub API (التوكن لا يغادر api.github.com)،
  وفُكّ، وتحققت بصمات SHA-256 الثلاثة مطابقة لملف `SHA256SUMS.txt`:
  - arm64-v8a: 27,510,850 بايت (27.5MB)،
    `754fa3a103b2487a39609f2d85500bfc311c4a9ac820eb15d1879f266dbc03a8`
  - armeabi-v7a: 25,900,942 بايت
  - x86_64: 28,943,206 بايت
- نُسخ arm64 باسم `isghaa-arm64-v8a.apk` إلى
  `hidden_files/apk-ba/` استعدادًا للرفع بتخزين Muse المدمج.
- **الرفع لم يتم**: بطاقة موافقة الإرسال الخارجي انتهت دون رد
  (approval_expired)، فلا رابط مباشر بعد، ولم يُعَد المحاولة التزامًا
  بقاعدة عدم إعادة ما لم يُعتمد. يلزم اعتماد المستخدم لإعادة الرفع.
- لا commit/push في هذه الحزمة.
- حد صادق: نسخة تجربة sideload موقعة بمفتاح التجربة الثابت، ليست نسخة
  متجر، ونجاح البناء لا يعني تجربة جهاز حقيقي بعد.
