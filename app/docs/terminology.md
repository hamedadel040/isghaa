# قاموس مصطلحات إصغاء — Terminology glossary (Arabic / English / Indonesian)

مرجع ملزم لكل نص ظاهر في التطبيق. العربية هي لغة المصدر؛ الإنجليزية
والإندونيسية (Bahasa Indonesia، لغة الواجهة الثالثة) ترجمتا واجهة فقط. المحتوى الديني نفسه (نص القرآن، الأذكار، الحديث، التفسير،
أسماء السور والقراء) لا يُترجم هنا ويبقى بلغته مع اتجاه RTL صريح.

أماكن النصوص:

- الشاشات الرئيسية والأقسام: `AppStrings` في `lib/i18n.dart`
  (عربي/إنجليزي/إندونيسي بحقول مطلوبة، فالمترجم نفسه يفرض الاكتمال).
- الصفحات الفرعية: النص العربي عند موضع الاستدعاء + `kEnglishUi`
  و`kIndonesianUi` في `lib/i18n.dart` (مفتاحهما النص العربي حرفيًا
  ومجموعتا مفاتيحهما متطابقتان آليًا؛ تغيير النص العربي يستلزم تغيير
  مواضع الاستدعاء والمفتاحين معًا). النص الذي يصل الواجهة عبر متغير
  (قالب تنبيه مثلًا) يحتاج مفتاحًا أيضًا، وإلا سقط صامتًا إلى العربية.
- استثناءات موثقة: ثلاثيات `_t` المحلية في `lib/content_packs_page.dart`،
  وحقول `titleEn`/`titleId` و`sourceNoteEn`/`sourceNoteId` في كتالوج
  الحزم، وتسميات `labelAr` في ملفات المنطق (تُترجم عبر الخريطتين)،
  وسجلات ثلاثية الحقول (قانوني/موقع/مواقيت/هجري/نسخ احتياطي).

يفرض `test/terminology_test.dart` و`test/i18n_indonesian_test.dart`
و`test/i18n_completeness_guard_test.dart` هذا القاموس آليًا:
مصطلحات مرفوضة، أزواج معتمدة، اكتمال `asMap` والخريطتين،
وترجمة كل تسمية تمر عبر متغير، وسياسة الأرقام/النسبة، وفيض
٣٢٠dp بخط ٢٠٠٪ باللغات الثلاث.

## ١. مصطلحات الحفظ والتسميع

| العربية | English | ملاحظة |
|---|---|---|
| التسميع | Tasmee | اسم القسم والفعل الاسمي: التسميع من الحفظ للتصحيح. لا تُستخدم Recitation له، حتى لا تختلط بالتلاوة. |
| سمّع | recite from memory | الفعل. |
| جلسة تسميع | tasmee session | |
| تسميع يدوي | manual tasmee | بلا ذكاء اصطناعي (الروايات غير حفص). |
| طريقة الإخفاء | Hiding method | اختيار إخفاء الآيات/الكلمات في التسميع اليدوي. |
| إخفاء كلمات متزايد | Gradual word hiding | مستويات ٢٥٪/٥٠٪/٧٥٪/١٠٠٪ من الكلمات، نمط ثابت متداخل. |
| تلميح (أول كلمة/حرف) | hint (first-word / first letter) | مساعدة هادئة؛ الكشف عند الحاجة لا ينقص شيئًا، ولا يُسجَّل عدد التلميحات. |
| كلمة مخفية / تبدأ بـ… | hidden word / starts with … | تسميتا قارئ الشاشة مكان رمزي الإخفاء والتلميح في التسميع (`tasmeeHiddenWordLabel`/`tasmeeHintedWordTemplate`). |
| التلاوة | recitation | القراءة عمومًا، لا التسميع من الحفظ. |
| القراءة | reading | قراءة المصحف/الرواية يدويًا. |
| الحفظ (للقرآن) | memorization | لا تخلط مع حفظ البيانات. |
| حفظ (بيانات/زر) | Save / saved | سياق البيانات فقط. |
| محفوظ (آيات) | memorized | |
| المراجعة | review | مراجعة المحفوظ. |
| مراجعة متباعدة | spaced review | |
| مراجعة شرعية | scholarly review | سياق الاعتماد، لا الحفظ. |
| الورد | wird | مقدار القراءة اليومي؛ يُنقحر ولا يُترجم. |
| الختمة | khatma | |
| السبق | sabaq (new lesson) | الشرح بين قوسين عند أول تعريف فقط. |
| السبقي | sabqi (recent review) | |
| المنزل | manzil (older review) | |
| المتشابهات | similar ayahs (mutashabihat) | |
| الإتقان | mastery | |
| ملحوظة | note | لفظ رحيم مقصود بدل «خطأ» في تقرير التسميع. |
| أخطاء تحتاج تركيزًا | Mistakes to focus on | عنوان قسم التقدم فقط. |
| النتيجة | Score | في التسميع والاختبارات. نتيجة البحث/التحليل: result. |
| زيادة / حذف / إبدال (أنواع ملحوظة التلاوة) | Addition / Omission / Substitution | حذف هنا إسقاط حرف/كلمة، لا زر Delete. تُترجم بنوعها في `DevRecitationError.labelFor` لا بالمفتاح المشترك. |
| حكم تجويد | Tajweed rule | أسماء الأحكام نفسها منقحرة (Izhar halqi، Idgham with ghunnah…). |
| تشكيل | Diacritics | |

## ٢. المصحف والروايات

| العربية | English | ملاحظة |
|---|---|---|
| المصحف | mushaf | Mushaf في العناوين وبداية الجملة. |
| سورة / السورة | surah / Surah {name} | Surah قبل الاسم/الرقم كعنوان. |
| آية / آيات | ayah / ayahs | Ayah {n} كعنوان مستقل؛ ayah {n} داخل جملة. |
| الجزء / الأجزاء | Juz {n} / Juz | بلا فاصلة علوية: لا Juz'. |
| صفحة | page | Page {n} كعنوان. |
| الرواية / الروايات | riwaya / riwayat | |
| حفص، ورش، قالون، الدوري | Hafs, Warsh, Qalun, al-Duri | لا Qaloon ولا Doori. |
| مكية / مدنية | Makki / Madani | لا Meccan/Medinan. |
| مصحف المدينة | Madinah mushaf | |
| إشارة مرجعية | bookmark | لا «علامة مرجعية» ولا «علامة الحفظ». |
| التفسير الميسر | Tafsir al-Muyassar | دائمًا بـ al-. |
| ترجمة المعاني | Translation of meanings | عنوان القسم؛ الجمع: Translations of meanings. |
| حصن المسلم | Hisnul Muslim | اسم الكتاب كما في المصدر. |
| الأحاديث | Hadith | عنوان القسم مفردًا كاسم جنس؛ العدد: {n} hadiths. |
| الأذكار / ذكر | adhkar / dhikr | |
| مواقيت الصلاة | Prayer times | |
| القبلة | qibla | |
| الأذان | adhan | |
| التجويد | tajweed | |
| الفتاوى | Fatwas | |
| الزكاة | zakat | النصاب: nisab. |
| التقويم الهجري | Hijri calendar | أسماء الشهور بصيغها الشائعة بالفاصلة (Rabi' al-awwal، Sha'ban، Dhu al-Qa'dah) استثناء موثق من قاعدة حذف الفاصلة. |

## ٣. الأشخاص والأقسام

| العربية | English | ملاحظة |
|---|---|---|
| المجمع | The Complex | درج الأقسام غير اليومية. |
| الرئيسية / المصحف / التسميع / التقدم / العبادة | Home / Mushaf / Tasmee / Progress / Worship | شريط التنقل. |
| الاختبارات | Quizzes | عنوان القسم دائمًا؛ اختبار حي (للاعتماد): live test. |
| المسابقات | Competitions | |
| شيخ | sheikh | شيوخ: sheikhs. |
| معلم | teacher | المعلم المباشر: Live teacher. |
| معلم متقن مجاز | qualified, certified teacher | متقن = qualified، مجاز = certified. |
| إجازة | ijaza | |
| موثق / توثيق | verified / verification | موثق بالكامل: fully verified. |
| اعتماد / معتمد | accreditation / accredited | اعتماد اللجنة، لا يخلط مع التوثيق. |
| متطوع | volunteer | |
| حلقة (حفظ) | (memorization) circle | |
| مشرف / عضو / مشارك | supervisor / member / participant | |
| جلسة | session | حجز: booking، مقعد: seat، قائمة الانتظار: waitlist، غرفة الانتظار: waiting room. |
| ولي الأمر | parent/guardian | كاسم دور؛ في الجمل الجارية والعناوين القصيرة: parent (Parent PIN، Parent settings). |
| وضع الأطفال | Kids mode | اسم القسم؛ الأطفال عمومًا: children. |
| العائلة | family | الحساب والعائلة: Account & family. |
| ملف شخصي | profile | ملف وحده = file. لا «إضافة ملف» بمعنى profile. |
| حساب | account | اختياري دائمًا في الصياغة. |

## ٤. الذكاء الاصطناعي والتحليل

| العربية | English | ملاحظة |
|---|---|---|
| التصحيح الذكي / التصحيح بالذكاء الاصطناعي | AI correction | لا Smart correction. الصيغة القصيرة عربيًا للعناوين، والكاملة للشرح. |
| التحليل الذكي | AI analysis | لا Smart analysis. |
| الذكاء الاصطناعي | AI | |
| النموذج | model | لا «الموديل» في النص الظاهر. |
| الخادم | server | لا «السيرفر». |
| رمز التحليل | analysis token | لا «توكن التحليل» في النص الظاهر. |
| تحليل تلاوتي | Analyze my recitation | |
| طابور التحليل | analysis queue | |
| نفق التطوير | development tunnel | لا dev tunnel في النص الظاهر؛ مؤقت دائمًا في الصياغة. |
| تذكيرات هادئة ذكية | Gentle smart reminders | اسم ميزة إشعارات، ليست تصحيحًا بالذكاء؛ smart هنا مقصودة. |

## ٥. واجهة عامة وأفعال

| العربية | English | ملاحظة |
|---|---|---|
| إعدادات | Settings | |
| المظهر | Theme | لا «الثيم». |
| خط المصحف | Mushaf font | |
| كلمة المرور | password | لا «كلمة سر». |
| الرقم السري | PIN | لولي الأمر. |
| حذف / إزالة / مسح | Delete / Remove / Clear | حذف نهائي، إزالة من قائمة، مسح كاش/بحث/حقول. |
| إلغاء | Cancel | ملغاة: canceled (إملاء أمريكي). |
| إعادة المحاولة / حاول مرة أخرى | Try again | لا Retry في الأزرار. |
| اختر | Choose | لا Pick (منتقي الملفات: file picker اسم أداة). |
| اضغط | Tap | لا Click/Press إلا الضغط المطول: long-press. |
| تنزيل | download | من الشبكة/الحزم. مشروع تنزيل Tanzil اسم علم. |
| تحميل | load / loading | من الجهاز/الذاكرة. |
| رفع | upload | |
| تشغيل / إيقاف / إيقاف مؤقت / استئناف | Play / Stop / Pause / Resume | إيقاف وحده لا تعني Pause. |
| منزّلة / غير منزّلة | Downloaded / Not downloaded | بالشدة. |
| الكاش | cache | لفظ تقني مستقر في الإعدادات؛ سقف الكاش: cache cap، مثبّت: pinned. |
| النسخة الاحتياطية | backup | تصدير/استيراد: export/import، مزامنة: sync. |
| تنبيه | Note / Notice | تنبيه الذكاء الاصطناعي: AI notice. |
| إشعارات | notifications | لا تخلط مع تنبيه. |
| وضع تركيز القراءة | Reading focus mode | قراءة المصحف بملء الشاشة؛ الخروج: Exit focus mode. |
| عدم الإزعاج داخل إصغاء | Do not disturb in Isghaa | يكتم إشعارات التطبيق وحده، لا نظام التشغيل؛ يُصرَّح بالحد في الواجهة دائمًا. |
| زيادة (مقدار) / إنقاص | Increase / Decrease | زيادة كملحوظة تلاوة: Addition (انظر §١). |
| أتممتها / تعثرت فيها | I completed it / I stumbled on it | أزرار بضمير المتكلم؛ في ملخص الجلسة: Completed / Stumbled. |
| مبتدئ / متوسط / متقدم | Beginner / Intermediate / Advanced | لا Medium للمستوى. |
| عناوين الأقسام المركبة | & | Zakat & inheritance، Account & family، Competitions & quizzes. |

## ٦. صيغ المخاطبة والأسلوب

- العربية فصحى مبسطة، لا عامية في الواجهة (لا «عايز»؛ الصيغة: إن أردت).
- المخاطبة بالمذكر العام في الأوامر (اختر، اضغط، ابدأ) بلا صيغ مؤنثة
  موازية، وتجنب الألقاب المذكرة في التحية (لا «يا بطل»؛ التحية: أهلًا بك).
- الإنجليزية أمريكية الإملاء: canceled، organize، center، license
  (روابط المصادر تبقى كما هي، مثل opendua.org/licence).
- النقحرة بلا فاصلة علوية للعين/الهمزة: Quran، ayah، juz، riwaya
  (استثناء أسماء الشهور الهجرية في §٢).
- المصطلحات المنقحرة صغيرة الحرف داخل الجملة (wird، mushaf، tasmee)
  وكبيرة في العناوين وبداية الجملة.
- الأرقام في الواجهة العربية بالأرقام العربية المشرقية (٠١٢٣) عبر
  `digits()` وفي النصوص الحرفية (٦٠٤ صفحات، ١١٤ سورة، ٢٫٥٪).
  تبقى الأرقام الغربية في: الإصدارات، الإحداثيات، أمثلة الإدخال،
  والمواصفات التقنية (24kbps). الإنجليزية بالأرقام الغربية دائمًا،
  ولا أرقام عربية مشرقية في أي نص إنجليزي/إندونيسي. القيم الرقمية
  الممررة إلى `fmt`/`trf` تُوَطَّن تلقائيًا بأرقام اللغة (فلا تُلفّ
  يدويًا)، والنصية (أسماء/إصدارات/إحداثيات) تبقى حرفيًا.
- علامة النسبة في العربية ٪، وفي الإنجليزية %.
- عدد الآيات بمطابقة الاسم: آية واحدة/آيتان/٥ آيات/١١ آية،
  و`1 ayah`/`5 ayahs`، و`ayat` ثابتة إندونيسيًا (`ayahCount`).
- أسئلة الاختبارات المولّدة وعناوين فئات الأذكار وموضوعات
  الامتحانات واجهةٌ تُترجم كغيرها؛ الاقتباس (آية/ذكر) واسم مرجع
  الذكر (حصن المسلم) يبقيان عربيًا RTL.
- علامات الاقتباس: العربية «…»، الإنجليزية “…”.

## ٧. رسائل الأخطاء

- النمط الأساسي: «تعذّر + مصدر» (بالشدة دائمًا، لا «تعذر») ←
  `Could not + verb` (Could not load…، Could not play).
- حالات مسماة تبقى كما هي: فشل التحليل (Analysis failed)،
  فشل التنزيل (Download failed)، حدث خطأ (Something went wrong).
- رد غير مفهوم ← Unparseable response (لا Unintelligible).
- الرسالة تقول ما حدث وما بقي آمنًا (تسجيلك محفوظ على جهازك) وخطوة
  تالية واحدة، بلا لوم وبلا «please» زائدة في الإنجليزية.
- أخطاء الخادم غير المعروفة تمر كما هي ولا تُخترع ترجمتها.

## ٨. مصطلحات مرفوضة (يمنعها الاختبار)

عربيًا في النص الظاهر: تعذر (بلا شدة)، كلمة سر، الموديل/موديل،
السيرفر، توكن التحليل، عايز، يا بطل، الثيم، إضافة ملف/حذف الملف
(بمعنى profile)، علامة مرجعية/علامة الحفظ، منزلة (بلا شدة بمعنى
downloaded)، إيقاف بمعنى Pause.

إنجليزيًا: Qaloon، Doori، Smart/smart correction، Smart analysis،
Juz'/juz'، Meccan، Medinan، Hisn al-Muslim، Tafsir Muyassar (بلا al-)،
cancelled/Cancelled، dev tunnel، Unintelligible، Tests عنوانًا
للاختبارات، Hadiths عنوانًا للأحاديث، Retry زرًا لإعادة المحاولة،
Medium مستوى، Recitation اسمًا لقسم التسميع، والإملاء البريطاني
analysed/analyse/behaviour/licence (الأمريكي: analyzed/analyze/
behavior/license؛ روابط المصادر مستثناة كما في §٦). يفحص الاختبار
كل نصوص `lib/` لا `i18n.dart` وحده، لأن الإنجليزية الظاهرة تعيش
أيضًا في رسائل أخطاء التحليل ونصوص التذكيرات والصفحات القانونية؛
الاستثناءات الموثقة أسماء خطوط مدمجة وقيمة نوع في بيانات المصدر.

## ٩. الإندونيسية (Bahasa Indonesia)

لغة الواجهة الثالثة، LTR، أرقام غربية، والوقت ٢٤ ساعة بنقطة
(`05.12`)، والفاصلة العشرية فاصلة (`30,0444`). الإملاء المعتمد
إملاء KBBI/وزارة الشؤون الدينية للألفاظ الدينية المستعارة، لا
النقحرة العربية ولا الإنجليزية. أسماء السور بالترجمة الصوتية
الإندونيسية المستقرة (`Asy-Syams`، `Al-Kahf`، `Warsy`، `ad-Duri`)
لأن السور تُعرف بها هناك، لا بترجمة المعنى. مرجع إملاء أسماء السور
قائمة المصحف الرقمي لوزارة الشؤون الدينية (Kemenag): `Al-Qasas`،
`Fatir`، `As-Saffat`، `Sad`، `Fussilat`، `At-Tur`، `Al-Mujadalah`،
`As-Saff`، `At-Talaq`، `Al-Infitar`، `Al-Mutaffifin`، `At-Tariq`،
`Ad-Duha`، `Al-'Asr`، `An-Nasr` — لا نقحرة إنجليزية (`sh`/`th`/`dh`:
لا `Ash-Shaffat` ولا `Shad` ولا `Al-Qashash` ولا `An-Nashr`). نص القرآن والأذكار
والحديث والتفسير يبقى عربيًا RTL كما في الإنجليزية، وتقرير PDF
يبقى عربيًا مصرَّحًا بذلك في الواجهة. لا اعتماد شرعي/لغوي خارجي
لهذه الترجمة بعد؛ مراجعة أهل اللغة مطلوبة قبل الإطلاق.

| العربية | Bahasa Indonesia | ملاحظة |
|---|---|---|
| التسميع | Setoran | الاسم المستقر في إندونيسيا لتسميع الحفظ؛ لا Tasmi'. |
| التلاوة / القراءة | bacaan / membaca | |
| الحفظ / محفوظ | hafalan / dihafal | حفظ البيانات: simpan/tersimpan. |
| المراجعة | ulangan | لا murojaah في الواجهة. |
| الورد / الختمة | wirid / khataman | |
| السبق/السبقي/المنزل | sabaq/sabqi/manzil | كما هي. |
| المتشابهات | ayat-ayat mutasyabihat | |
| ملحوظة | catatan | لفظ رحيم كما في العربية. |
| المصحف / سورة / آية / جزء | mushaf / surah / ayat / juz | |
| الرواية | riwayat | حفص Hafs، ورش Warsy، قالون Qalun، الدوري ad-Duri. |
| مكية / مدنية | Makkiyah / Madaniyah | |
| إشارة مرجعية | penanda | |
| التفسير الميسر | Tafsir al-Muyassar | |
| ترجمة المعاني | Terjemahan makna | |
| الحديث / الأذكار | hadis / zikir | لا dzikir. |
| مواقيت الصلاة | waktu salat | الفجر Subuh، الشروق Terbit، الظهر Zuhur، العصر Asar، المغرب Magrib، العشاء Isya. لا sholat/shalat. |
| القبلة / الأذان | kiblat / azan | لا qiblat/adzan. |
| التجويد | tajwid | |
| المذهب | mazhab | العصر: Asar (شافعي Syafi'i، حنفي Hanafi). |
| المجمع | Kompleks | درج الأقسام. |
| الرئيسية/المصحف/التسميع/التقدم/العبادة | Beranda/Mushaf/Setoran/Kemajuan/Ibadah | شريط التنقل. |
| شيخ / معلم / متطوع | syaikh / guru / sukarelawan | لا syekh/ustadz في الواجهة. |
| حلقة / مشرف / عضو | halaqah / pembimbing / anggota | |
| حجز / قائمة الانتظار | pemesanan / daftar tunggu | |
| وضع الأطفال / العائلة | mode anak / keluarga | |
| التصحيح بالذكاء الاصطناعي | Koreksi AI | لحفص فقط، ويُصرَّح بذلك بالإندونيسية أيضًا. |
| إعدادات / المظهر | Pengaturan / Tema | |
| كلمة المرور / الرقم السري | kata sandi / PIN | |
| الكاش / النسخة الاحتياطية | tembolok / cadangan | ملف: berkas؛ تنزيل: unduh. |
| إشعارات / تذكير | notifikasi / pengingat | |
| رمضان / عيد الفطر | Ramadan / Idulfitri | لا Ramadhan. |
| المخاطبة | Anda | رسمية مهذبة في كل الواجهة؛ لا `kamu` ولا لاحقة `-mu` (الشعار: `Kami menyimak bacaan Anda`). استثناء موثق: نص نجمة وضع الأطفال الودي للطفل (`untukmu`). |
| حذف / إزالة / إيقاف | Hapus / Singkirkan / Hentikan | حذف نهائي، وإزالة من قائمة بلا حذف، وإيقاف متعدٍّ (لا `Berhenti` اللازمة لزر الإيقاف). |
| صالح/غير صالح (بيانات) | valid / tidak valid | لا `sah`/`tidak sah` للبيانات والمدخلات والعناوين. |
| مراجعة شرعية | peninjauan syariah | لا `peninjauan ilmiah`؛ `ilmiah` للعلمي التجريبي، والاعتماد الشرعي `syariah`. |
| الأسماء الحسنى | Asmaulhusna | الاسم المستقر، لا `99 Nama` وحده. |
| أسماء اللغات | Bahasa Arab / Bahasa Inggris / Bahasa Indonesia | بـ`Bahasa` دائمًا كاسم لغة. |

مرفوض إندونيسيًا ويمنعه الاختبار (بما فيه الصيغ ذات اللواحق مثل
`sholatnya`): sholat، shalat، dzikir، qiblat، adzan، syekh،
Ramadhan، murojaah، ustadz. الأرقام العشرية بفاصلة عبر `digits()`
(`12,5%`)، وأسماء السور بلا `sh`/`th`/`dh` إنجليزية.
