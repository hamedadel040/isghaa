# حزمة bh — CI ونظام تصميم موحّد (2026-12-21)

لا موقع ولا commit/push.

## أولًا: أحدث CI على GitHub

Head `f2fa377` («CI fixes, drawer search favorites, balanced home»):

- CI العام run 50765478007: **فشل** في Flutter فقط؛ Backend وStatic نجحا، Integration متخطى.
  السبب من السجل: chunk 1 ‏163 ناجحًا، chunk 2 ‏163 ناجحًا و1 متخطى (إصلاح السكربت يعمل)،
  ثم chunk لاحق 215 ناجحًا و1 فاشل و2 متخطاة.
  الفشل الحقيقي: اختبار `data_migrations_test` — مفاتيح الأسرار في السجل كلها
  مستثناة من لقطة الترقية، لكن `isghaa.trial_endpoint_api_key.v1` (وإخوته
  `isghaa.trial_device_identity.v1`) لم يكونا في `kMigrationExcludedKeys`.
  **الإصلاح:** أُضيف المفتاحان إلى مجموعة الاستثناء في `data_migrations.dart`.
- بناء debug APK run 50765477996: نجح.
- بناء release trial run 50765477855: كان جاريًا وقت الفحص الأخير.

فشل سابق إضافي كُشف محليًا وأُصلح: اختبار ثيم العبادة كان يبحث عن مبدّل
ثيم مكرر حُذف قصدًا في إعادة التصميم (مؤكد فشله على HEAD نظيف)؛ حُدّث
ليثبت غياب المكرر وأن الاختيار من الإعدادات.

## ثانيًا: Design System واحد تدريجيًا

جديد `app/lib/design_system.dart`:

- رموز: `DsSpacing` (4..28 وحشوة صفحة/بطاقة)، `DsRadius`
  (بطاقة 24، حقل 16، زر pill، ورقة سفلية 20)، `DsMotion`
  (150/250ms ومنحنى واحد وانتقال صفحة تلاشي+انزلاق خفيف يحترم
  تقليل الحركة)، `DsType` (مقياس خطوط موحّد، خط المصحف خارجه).
- مكونات: `DsCard`، `DsSectionHeader`، `DsPrimaryButton`.
  الألوان من لوحة الثيم عبر colorScheme، لا ألوان جديدة.

ربط الثيم العام (`accessibleTheme`) بالرموز فيصل كل الشاشات بلا
إعادة بناء: textTheme، iconTheme ‏24، انتقالات صفحات، أشكال
وحشوة أزرار pill، بطاقات بنصف قطر 24 وحدّ muted مرئي (كانت 16
بلا حدّ، مختلفة عن SoftCard)، حقول بنصف قطر 16، حوارات وأوراق
سفلية من الرموز.

ترحيل الشاشات الأكثر اختلافًا: `SoftCard` صارت تفويضًا لـ`DsCard`
و`PageShell` على رموز المسافة؛ أنصاف أقطار الزكاة والمشغل اليدوية
(14/16/18) صارت رموزًا. بقية الشاشات تستفيد من الثيم العام فورًا،
وترحيل مكوناتها اليدوية يكمل تدريجيًا.

## تحقق

- analyze كامل: نظيف. تنسيق: 288 ملفًا بلا تغيير.
- اختبارات: design_system + data_migrations + accessibility +
  theme_contrast_dark + zakat + local_player + ui_simplification
  = **108 ناجحة**.
- لقطات قبل/بعد للزكاة والمشغل والأطفال في
  `files/design-system-screenshots/` (before-*/after-*)، مولّدة
  باختبار `design_system_screenshots_test` المتخطى في CI
  (يُشغَّل يدويًا بـ`--run-skipped --update-goldens`؛ استثناء
  إضافة audioplayers في بيئة الاختبار لا يمنع توليد اللقطات).
- حد صريح: CI الكامل بعد الدفع هو الحكم النهائي؛ لا جهاز حقيقي بعد.
  الخطوة التالية عند الأب: دفع الشجرة فيصل التحديث داخل التطبيق.
