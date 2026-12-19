# سياسة الأمان / Security Policy

إصغاء مشروع مجاني مفتوح المصدر (AGPL-3.0-or-later) قيد بناء نشط
ولم يُطلق للعامة بعد؛ لا توجد خدمة إنتاجية مستضافة حتى الآن.
هذه السياسة تخص كود المستودع
[hamedadel040/isghaa](https://github.com/hamedadel040/isghaa)
وما سيُشغَّل منه لاحقًا.

Isghaa is a free, open-source (AGPL-3.0-or-later) project under
active development and not yet publicly launched; there is no
hosted production service yet. This policy covers this repository
and anything later run from it.

## الإبلاغ الخاص / Private reporting

- **لا تنشر تفاصيل ثغرة أو سرًّا مسرّبًا في قضية (issue) عامة.**
  استخدم الإبلاغ الخاص عن الثغرات في GitHub للمستودع:
  <https://github.com/hamedadel040/isghaa/security/advisories/new>
  (يتطلب تفعيل Private vulnerability reporting في إعدادات
  المستودع؛ إن لم يفتح الرابط، تواصل خاصًا مع مشرفي المشروع عبر
  GitHub دون نشر التفاصيل).
- صف: الأثر، خطوات إعادة الإنتاج، الملفات/المسارات المعنية،
  وإصدار/التزام الكود. لا ترفق تسجيلات صوتية شخصية ولا بيانات
  مستخدمين ولا أسرارًا حقيقية؛ أمثلة مُنقّحة تكفي.
- إن سرّبت سرًّا (مفتاح/توكن/رابط نفق تطوير) بالخطأ في التزام أو
  قضية: أبلغ خاصًا فورًا **ودوّر السر/أبطله**؛ حذفه من الالتزام
  وحده لا يكفي لأنه يبقى في التاريخ والنسخ.

Do not post vulnerability details or leaked secrets in a public
issue. Use GitHub private vulnerability reporting for this
repository (link above; it requires the repository setting to be
enabled — if the link does not open, contact the maintainers
privately via GitHub without publishing details). Include impact,
reproduction steps, affected paths, and the code version/commit.
Never attach personal recordings, user data, or real secrets. If
you accidentally leak a secret, report privately at once and
rotate/revoke it; deleting it from a commit is not enough.

## النطاق / Scope

داخل النطاق: كود التطبيق (`app/`) والباك إند (`backend/`) وأدوات
الفحص (`tools/ci/`) وقوالب/إعدادات المستودع، بما فيه تسريب صوت
المستخدم أو بياناته، تجاوز هوية الجهاز/الحصة، أو عرض نتيجة نموذج
وهمي (`is_fake`) كتصحيح حقيقي.

خارج النطاق: مواقع وخدمات الغير (مصادر المحتوى، Kaggle،
Cloudflare، نموذج Quran Muaalem نفسه) — أبلغ أصحابها؛ وخطأ في نص
ديني أو ترخيص محتوى يُبلَّغ بقالب «محتوى/ترخيص» في القضايا لا
هنا، ما لم يصاحبه خطر أمني.

In scope: app, backend, CI tooling, and repository configuration
code — including leaks of user audio/data, device-identity or
quota bypass, or fake-model results presented as real correction.
Out of scope: third-party sites/services (content sources, Kaggle,
Cloudflare, the Quran Muaalem model itself); religious-text or
content-license errors go through the content/license issue
template unless they carry a security risk.

## الإصدارات المدعومة والتوقعات / Supported versions & expectations

لا إصدارات منشورة بعد؛ الإصلاحات تذهب إلى الفرع الرئيسي الحالي
فقط، ولا وعود بمهل رد أو مكافآت (المشروع يُموَّل تبرعًا ليبقى
مجانيًا). نراجع البلاغات الجدية بأولوية، وننسب الفضل للمبلّغ عند
النشر إن رغب. الاختبار الأمني على نسختك المحلية مرحب به؛ لا
تختبر ضد أي خدمة مستقبلية بما يضر مستخدميها أو بياناتهم.

No releases are published yet; fixes land on the current main
branch only, with no promised response times or bounties (the
project is donation-funded to stay free). Serious reports are
reviewed with priority, and reporters are credited on disclosure
if they wish. Security testing against your own local copy is
welcome; do not test against any future service in ways that harm
its users or their data.
