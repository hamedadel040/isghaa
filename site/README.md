# موقع «إصغاء» التعريفي — Isghaa website

موقع ثابت عربي (RTL، الافتراضي) / إنجليزي (LTR) للتعريف بالمشروع،
جاهز للنشر على Vercel. بلا JavaScript تنفيذي (كتل JSON-LD وصفية فقط)
وبلا مكتبات أو خطوط خارجية
وبلا ملفات تعريف ارتباط أو تحليلات أو تتبّع من أي نوع؛ الرابط
الخارجي الوحيد هو مستودع المشروع
<https://github.com/hamedadel040/isghaa>.

A static Arabic (RTL, default) / English (LTR) site introducing the
project, ready to deploy on Vercel. No executable JavaScript (only
descriptive JSON-LD data blocks), no external
libraries or fonts, no cookies, analytics, or tracking; the only
external link is the project repository above.

## البنية / Layout

```
site/
  index.html        العربية — الرئيسية (تعريف، مزايا، حالة، تنزيل قريبًا)
  privacy.html      سياسة الخصوصية (مسودة قبل الإطلاق، موسومة)
  terms.html        شروط الاستخدام (مسودة قبل الإطلاق، موسومة)
  en/index.html     English home
  en/privacy.html   Privacy policy (pre-launch draft, labelled)
  en/terms.html     Terms of use (pre-launch draft, labelled)
  404.html          صفحة غير موجودة عربي/إنجليزي
  styles.css        كل التنسيق (وضع فاتح/داكن، تباين AA، reduced-motion)
  logo-temp.webp    الشعار المؤقت (موسوم في الصفحات؛ 640×640؛ وهو أيضًا
                    صورة og:image/twitter:image مؤقتًا حتى الشعار النهائي)
  vercel.json       cleanUrls + ترويسات أمان (CSP بلا سكربتات تنفيذية)
  sitemap.xml       الصفحات الست القابلة للفهرسة فقط + hreflang
  robots.txt        سماح كامل + مؤشر إلى sitemap.xml
  tests/check_site.py  فحص محلي بلا شبكة (انظر أدناه)
  tests/check_live.py  فحص قراءة فقط للمنشور: روابط/ترويسات/حزم/Range
```

روابط الصفحات بلا امتداد (`privacy`، `en/terms`) اعتمادًا على
`cleanUrls` في `vercel.json`؛ عند الاستضافة في مكان آخر بلا هذه
الخاصية يجب تفعيل ما يعادلها أو إعادة الامتدادات `.html`.
تنبيه: `trailingSlash:false` يخدم `/en` بلا شرطة أخيرة، فالروابط
النسبية داخل `en/index.html` تُحلّ إلى الجذر (الصفحات العربية)؛
لذلك روابطها مطلقة من الجذر (`/en/privacy` إلخ)، وأي رابط بشرطة
أخيرة (`en/`) يكلّف إعادة توجيه 308. `check_live.py --offline`
يتحقق من الروابط بمنطق عنوان الخدمة الفعلي لا بمسار الملف.

## النشر على Vercel / Deploying to Vercel

تعديلات SEO في هذه الطبقة ملفات جاهزة ولم تُنشر بعد؛ الخطوات عند قرار النشر:

1. في مشروع Vercel المخصص للمشروع (`isghaa`): **Root Directory =
   `site`**، وFramework Preset = **Other**، وبلا Build Command وبلا
   Output Directory (الملفات ثابتة كما هي).
2. أو من الطرفية بعد تسجيل الدخول: `vercel --cwd site` للمعاينة،
   و`vercel --cwd site --prod` للإنتاج. لا أسرار ولا متغيرات بيئة
   يحتاجها الموقع.
3. النطاق المعتمد للروابط المطلقة هو `https://isghaa.vercel.app`:
   `canonical` و`hreflang` (عربي/إنجليزي/`x-default`=العربية) ووسوم
   Open Graph وTwitter card وJSON-LD محافظ (WebSite/WebPage فقط، بلا
   تقييمات أو أسعار أو عروض) و`sitemap.xml` و`robots.txt` كلها جاهزة
   بهذا النطاق. صورة المشاركة هي الشعار المؤقت `logo-temp.webp`
   (640×640، موسومة كنص بديل مؤقت)؛ عند الشعار النهائي استبدلها —
   ويُفضّل حينها PNG/JPG بمقاس 1200×630 لتوافق أوسع مع منصات المشاركة.
   عند تغيير النطاق لاحقًا حدّث هذه الروابط كلها دفعة واحدة
   (`check_site.py` يثبّت النطاق الحالي وسيُفشل الفحص عند أي انحراف).
4. حدّث قسم «هذا الموقع» في صفحتي الخصوصية بتوثيق سجلات مضيف
   النشر الفعلي قبل الإعلان الرسمي.

## الاختبار المحلي / Local checks

```bash
python3 site/tests/check_site.py   # من جذر المشروع
python3 site/tests/check_live.py --offline  # روابط المصدر + بصمات الحزم محليًا
python3 site/tests/check_live.py   # المنشور فعليًا (قراءة فقط، عينات Range صغيرة)
python3 -m http.server 8765 --directory site   # معاينة محلية
# ملحوظة: خادم بايثون لا يطبّق cleanUrls، فافتح /privacy.html عنده؛
# على Vercel يعمل /privacy. الفحص أعلاه يتحقق من الروابط بمنطق cleanUrls.
```

الفحص يتحقق من: doctype و`lang`/`dir` والعناوين والميتا، `h1`
واحد وترتيب العناوين، `alt` وأبعاد الصور، سلامة الروابط الداخلية
والأجزاء (`#features` إلخ)، أن الرابط الخارجي الوحيد هو GitHub
المشروع (عدا روابط canonical/hreflang لنطاق الموقع نفسه)، غياب أي
سكربت تنفيذي/نموذج/موارد خارجية/متعقّبات مع تحليل JSON-LD ورفض أي
تقييمات/أسعار/عروض فيه، تطابق canonical/hreflang/OG/Twitter لكل صفحة
قابلة للفهرسة، أن `sitemap.xml` يدرج تلك الصفحات الست فقط وأن
`robots.txt` لا يحجب شيئًا ويشير إليه، وجود
عبارات الصدق الإلزامية (حفص فقط، شعار مؤقت، تنزيل قريبًا، لا
اعتماد شرعي، أقسام غير مفعّلة)، غياب الادعاءات المحظورة في
`docs/store-listing.md`، وتباين ألوان WCAG AA (≥4.5:1) في الوضعين
الفاتح والداكن.

## حدود صدق لا تُكسر عند التحرير / Honesty limits

- التنزيل «قريبًا» بزر معطّل، بلا روابط متاجر، حتى توجد نسخة
  حقيقية مختبَرة وخدمة تحليل إنتاجية (بوابة `docs/store-listing.md`).
- لا نسبة دقة للذكاء الاصطناعي، ولا ادعاء اعتماد شرعي، ولا ذكر
  صوت قرّاء أو فتاوى أو جلسات مباشرة كمزايا — كلها غير مفعّلة.
- التصحيح الآلي حفص فقط، والشعار مؤقت وموسوم، والخصوصية والشروط
  مسودتان موسومتان حتى المشغّل/المضيف/المراجعة القانونية.
- أي تعديل محتوى يمرّ على `check_site.py` و`check_live.py --offline` قبل النشر، ثم `check_live.py` على المنشور بعده.
