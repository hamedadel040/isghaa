# محاولة تشغيل ختمة 5.9 في محاكي أندرويد — 2026-12-21

## الخلاصة
لم ينجح تشغيل التطبيق. المحاكي أقلع فعليًا مرتين ووصل `sys.boot_completed=1`، لكن خدمة الحزم (`package`) انهارت أثناء تثبيت APK في المحاولتين، ثم مات `system_server`، فلم يُثبَّت التطبيق ولم تُلتقط أي لقطة لصفحاته من المحاكي. المحاكي أُوقف في النهاية ولا عملية qemu تعمل.

## البيئة
- لا `/dev/kvm` ولا java/adb مسبقًا؛ 4 أنوية مشتركة (حد الخلية 1.5 CPU و6GiB ذاكرة)، RAM المضيف 7.8GiB وكان المتاح أقل من 1GiB أغلب الوقت.
- APK: `browser-download-20261221T060401.748511435Z-0-khatmah-5-9.apk`، 84,124,893 بايت، SHA256 `f9aea7b4ca65b17a8abc4a208c8c0ce42547e63ae570cd96095a9ff5e8241c9f` مطابق للمنشور.

## ما تم
1. تنزيل Temurin JRE 17 وAndroid command-line tools 12.0 في `~/workspace/android-sdk`.
2. `sdkmanager` فشل في جلب المستودع (Java لا يتعامل مع بروكسي البيئة: `NoSuchElementException` في `doTunneling`)، فثُبّتت الحزم يدويًا بتنزيل مباشر من dl.google.com: platform-tools 37.0.4، emulator 37.4.4 (17187113)، وصورة نظام `system-images;android-30;default;x86_64` (x86_64-30_r11).
3. إنشاء AVD يدويًا `khatmah30` (720x1600، نواتان، RAM 1536 رُفعت تلقائيًا إلى 2048) لأن avdmanager رفض لغياب `emulator/package.xml`.
4. الإقلاع الأول: رفض `-accel off` حتى ضُبط `ANDROID_I_WANT_MY_TCG=yes` (محاكاة TCG برمجية)، مع `-no-window -no-audio -no-boot-anim -gpu swiftshader_indirect -no-snapshot -wipe-data`. وصل `sys.boot_completed=1` بعد نحو 13 دقيقة (06:16–06:29 UTC).
5. التثبيت: `adb install` فشل `Failure calling service package: Broken pipe (32)`؛ الدفع إلى `/data/local/tmp/khatmah.apk` نجح (2.5MB/s) لكن `pm install` فشل بنفس الخطأ، واختفت خدمة `package` ثم توقف المحاكي كليًا.
6. الإقلاع الثاني بنفس AVD دون مسح: `boot=1` بعد نحو 6 دقائق (06:41–06:47 UTC)، لكن `pm install` رد `Can't find service: package` و`service check package` أكد غيابها رغم `boot_completed=1` (قيمة قديمة بعد موت system_server). ذاكرة المضيف المتاحة وقتها 78–87MiB وRSS qemu نحو 2.56GiB.
7. أُوقف المحاكي بـ`adb emu kill` وتأكد غياب أي عملية qemu.

## أين توقف ولماذا
العائق مزدوج: غياب KVM يجعل TCG بطيئًا جدًا (إقلاع 6–13 دقيقة)، وذاكرة الخلية (6GiB) لا تكفي ضيفًا بـ2GiB + SwiftShader + dexopt لتطبيق 80MB، فينهار `system_server`/خدمة الحزم عند التثبيت. محاولة أخف (صورة API 28) بدأت تنزيلها لكن توقفت قبل أي تشغيل منها.

## اللقطات
`files/khatmah-screenshots/00-boot.png` شاشة سوداء أثناء الإقلاع الأول فقط. ملفات `khatmah-wird/adhkar/prayer.png` الموجودة في المجلد ليست من هذا المحاكي (سبقت اكتمال إقلاعه) فلا تُنسب إليه.

## ما يلزم للنجاح
بيئة فيها KVM أو ذاكرة أكبر (8GiB+ حرة)؛ عندها نفس SDK وAVD الجاهزان في `~/workspace/android-sdk` يكفيان: إقلاع، `adb install`، تنقل ولقطات.
