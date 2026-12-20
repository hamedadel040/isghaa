# Local CI — إصغاء (Isghaa)

فحص محلي كامل للتطبيق والباك إند. **افتراضيًا: بلا شبكة، بلا تثبيت،
بلا رفع، بلا إنفاق.** أي خطوة تلمس الشبكة تحتاج تفعيلًا صريحًا
بمتغير بيئة (انظر الجداول تحت).

Local checks for the Flutter app + FastAPI backend. Safe defaults:
no network, no installs, no uploads, no spend. Network-touching
steps require explicit env opt-ins (tables below).

## التشغيل / Run

```bash
tools/ci/check.sh               # static + backend + app (الافتراضي)
tools/ci/check.sh --quick       # analyze + pytest + static (بلا flutter test/format)
tools/ci/check.sh --app         # Flutter فقط
tools/ci/check.sh --backend     # باك إند فقط
tools/ci/check.sh --static      # نظافة/أسرار/assets فقط
tools/ci/check.sh --fail-fast   # قف عند أول فشل
tools/ci/check.sh --help
```

كل سكربت يعمل وحده أيضًا: `check-app.sh` / `check-backend.sh` /
`check-static.sh` / `integration.sh`.

## ما يُفحص / What runs

| Suite | Steps |
|---|---|
| `check-static.sh` | مسح أسرار/روابط أنفاق تطوير (المواقع فقط، القيم لا تُطبع)، لا ملفات `.env` حقيقية، كل asset/font في `app/pubspec.yaml` موجود، `SOURCE.md` في كل `app/assets/*/`، JSON الأصول سليم، `bash -n` لسكربتات CI، YAML الـ workflow سليم، وبنية الـ workflow نفسها (`check_workflow.py` + اختباراته: actions مثبّتة بـSHA، صلاحيات قراءة فقط، أسرار في integration اليدوية فقط، المسارات المشار إليها موجودة، إصدارات runner/Flutter/Python مثبّتة ومتسقة مع المستودع)، اختبارات `app/tools` (محاسبة الحجم/الحزم)، وروابط Markdown النسبية في وثائق المستودع تحلّ لملفات موجودة |
| `check-backend.sh` | إصدارات python/pytest، `compileall`، استيراد `fastapi/httpx/app.main`، `pytest backend/tests`، و`pytest eval/tests kaggle/tests` |
| `check-app.sh` | إصدارات flutter/dart، `flutter pub get --offline`، `dart format` check، `flutter analyze`، `flutter test` |
| `integration.sh` | **لا يعمل افتراضيًا أبدًا** — انظر تحت |

اكتشاف الأدوات: Flutter من `$FLUTTER_BIN` ثم `PATH` ثم
`~/workspace/flutter-sdk` ومواقع معروفة و`app/android/local.properties`.
Python من `$PYTHON_BIN` ثم `backend/.venv` ثم `python3`.
إن غابت أداة يفشل الفحص بوضوح (exit 2) مع طريقة الإصلاح، ولا يُثبَّت شيء تلقائيًا.

## التقارير / Reports

كل تشغيل يكتب مجلدًا جديدًا:

```
tools/ci/reports/<UTC-timestamp>-<suite>-<pid>/
  summary.md        # جدول النتائج PASS/FAIL/WARN/SKIP
  summary.tsv       # نفس البيانات بصيغة آلية
  logs/<step>.log   # مخرجات كل خطوة كاملة
  backend-junit.xml / extra-py-junit.xml
tools/ci/reports/LATEST.txt   # مسار أحدث تقرير
```

التقارير مستثناة من git (`reports/.gitignore`). لتغيير المكان:
`CI_REPORT_DIR=/path tools/ci/check.sh`.

أكواد الخروج: `0` نجاح، `1` فشل فحص، `2` خطأ إعداد/أداة مفقودة/وسائط خاطئة.

## متغيرات البيئة / Env knobs

| Variable | Effect |
|---|---|
| `FLUTTER_BIN`, `PYTHON_BIN` | مسار صريح للأداة |
| `CI_ALLOW_NETWORK=1` | يسمح بـ `flutter pub get` أونلاين (الافتراضي `--offline`) |
| `CI_ALLOW_NETWORK=1 CI_INSTALL_DEPS=1` | معًا فقط: `pip install -r backend/requirements-dev.txt` |
| `CI_SKIP_PUB_GET=1` | تخطي pub get |
| `CI_FORMAT_MODE=check\|warn\|off` | فحص التنسيق: يفشل (افتراضي) / تحذير / إيقاف |
| `CI_QUICK=1` | تخطي format و`flutter test` |
| `CI_COVERAGE=1` | `flutter test --coverage` |
| `CI_ANALYZE_FATAL=1` | `flutter analyze --fatal-infos --fatal-warnings` |
| `CI_FLUTTER_TEST_ARGS`, `CI_PYTEST_ARGS` | وسائط إضافية |
| `CI_SKIP_EXTRA_PY=1` | تخطي eval/kaggle tests |
| `CI_FAIL_FAST=1` | قف عند أول فشل |
| `CI_STEP_TIMEOUT=<sec>` | مهلة لكل خطوة (0 = بلا مهلة، الافتراضي) |
| `CI_REPORT_DIR=<dir>` | مكان التقرير |

> ملاحظة: إن فشل `dart format` check فالإصلاح
> `(cd app && dart format lib test)` ثم إعادة الفحص —
> أو مؤقتًا `CI_FORMAT_MODE=warn` أثناء العمل الجاري.

## Integration — مشروطة، لا تعمل افتراضيًا

`check.sh` لا يشغّلها إلا بـ `--integration` أو `CI_INTEGRATION=1`،
وحتى عندها كل هدف يحتاج متغيره الخاص؛ غير المضبوط = `SKIP` بلا أي اتصال.
الأسرار من البيئة فقط ولا تُطبع أبدًا (الروابط تُعرض host:port فقط).

```bash
# مثال محلي آمن: باك إند شغال عندك على 8000
ISGHAA_IT_BACKEND_URL=http://127.0.0.1:8000 tools/ci/check.sh --integration

# كل الأهداف (اختياري، كلٌّ على حدة)
ISGHAA_IT_BACKEND_URL=https://your-backend.example \
ISGHAA_IT_API_TOKEN=... \
ISGHAA_IT_ANALYZE=1 \
ISGHAA_IT_REDIS_URL=redis://127.0.0.1:6379/0 \
ISGHAA_IT_POSTGRES_DSN=postgresql://user:pass@127.0.0.1:5432/isghaa \
ISGHAA_IT_MODEL_PATH=models/muaalem-model-v3_2 \
  tools/ci/integration.sh
```

| Variable | Check |
|---|---|
| `ISGHAA_IT_BACKEND_URL` | `GET /health` = 200 و`status=ok` و`store_ok` ليس false |
| `ISGHAA_IT_ANALYZE=1` (+ URL) | يرفع WAV صامتًا مولّدًا (ثانيتان، بلا تلاوة حقيقية) إلى `/v1/analyze` ويتابع الـ job حتى النجاح — فعّله فقط ضد باك إند تتحكم فيه |
| `ISGHAA_IT_API_TOKEN` | Bearer token لفحص analyze (لا يُطبع) |
| `ISGHAA_IT_REDIS_URL` | `PING` (يحتاج `backend/requirements-store.txt`) |
| `ISGHAA_IT_POSTGRES_DSN` | `SELECT 1` (يحتاج `backend/requirements-store.txt`) |
| `ISGHAA_IT_MODEL_PATH` | مجلد الموديل موجود وفيه `config.json` — **لا يحمّل الموديل ولا يستخدم GPU** |
| `ISGHAA_IT_TIMEOUT` | مهلة الطلب بالثواني (افتراضي 10) |

`CI_INTEGRATION=1` بلا أي هدف مضبوط = خطأ إعداد (exit 2) حتى لا
يمرّ تشغيل فارغ على أنه نجاح.

## GitHub Actions

`.github/workflows/ci.yml` منشور مع المشروع على GitHub
(hamedadel040/isghaa) ويعمل على push وطلبات السحب؛ حالة كل
تشغيل في تبويب Actions بالمستودع، ولا يُدّعى نجاحه دون النظر
إليه. الفحص المحلي أعلاه هو نفسه ما تشغّله الوظائف.
الوظائف تشغّل نفس سكربتات `tools/ci/` (static / backend / app على
push إلى `main` وعلى PR — فروع العمل يغطيها الـPR حتى لا يُدفع
ثمن نفس الـcommit مرتين، ويمكن التشغيل يدويًا على أي فرع)،
وintegration يدوية فقط (`workflow_dispatch` + تفعيل
الخيار + أسرار `ISGHAA_IT_*` في إعدادات المستودع).
كل الـactions مثبّتة بـcommit SHA كامل، و`.github/dependabot.yml`
يقترح تحديثاتها أسبوعيًا بـPR للمراجعة. اعتماديات الباك إند على
الـrunner تُثبَّت بـ`backend/requirements-ci-constraints.txt`
(الإصدارات المُتحقق منها محليًا بالضبط، لا أحدث ما تحلّه حدود
`>=`)، و`flutter pub get` يعمل بـ`--enforce-lockfile` حتى يُختبر
حل `pubspec.lock` المُسلَّم فقط. وفحص
`tools/ci/check_workflow.py` (ضمن static) يمنع انحراف البنية:
triggers وصلاحيات وأسرار وإصدارات مثبّتة كما هي موثقة في الـworkflow.
لا نشر، لا deploy، لا رفع artifacts؛ الملخص يُكتب في صفحة التشغيل فقط.
