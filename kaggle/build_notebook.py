#!/usr/bin/env python3
"""Regenerate muaalem-api-tunnel.ipynb from muaalem_api_tunnel.py.

The notebook's script cell is the .py file verbatim (one source of
truth; kaggle/tests pins the parity). Run after editing the script:

    python3 kaggle/build_notebook.py
"""
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent

INTRO = """# خادم تجربة «إصغاء» المؤقت عبر نفق Kaggle

يشغّل **الباك إند الحقيقي نفسه** (`backend/app`، عقد v3) بموديل `obadx/muaalem-model-v3_2` على GPU ‏(float16 على T4)، خلف بوابة مفتاح عشوائي، ويفتح نفق Cloudflare سريعًا مجانيًا بلا حساب، ويطبع **الرابط العام والمفتاح (مرة واحدة فقط)** في المخرجات ويبقي الجلسة حية. كود الباك إند يُستنسخ من مستودع المشروع العام (يُطبع الـcommit في السجل؛ ثبّت `ISGHAA_REPO_REF` على commit بعينه لجلسة قابلة للتكرار).

- كل المسارات تتطلب هيدر `X-API-Key` بالمفتاح المطبوع، بما فيها `/health` — حتى لا يسكّ أي عابر هوية جهاز ويحرق حصة GPU.
- العقد هو عقد الباك إند الحالي حرفيًا: `GET /health` و`GET /ready`، و`POST /v1/devices/register` (هوية جهاز مجهولة)، و`POST /v1/analyze` ‏(multipart: `file` + `surah` + `ayah_start` + `ayah_end` + `riwaya=hafs`، يرجع 202 ومهمة في طابور بحصة وidempotency)، و`GET /v1/jobs/{id}` للمتابعة. التصحيح لحفص فقط، والصوت يُحذف بعد التحليل.
- في التطبيق: الدرج ← «إعدادات تجربة التحليل» ← الصق الرابط والمفتاح ← حفظ ← «اختبار الاتصال»، ثم حلّل من التسميع. قد يظهر الرابط قبل اكتمال تحميل الموديل؛ اختبار الاتصال يقول «الموديل ما زال يُحمَّل» حتى تظهر `MODEL READY` هنا.

**تنبيه صريح:** الرابط مؤقت وعشوائي كل تشغيل، ويموت بقفل جلسة Kaggle (12 ساعة كحد أقصى، أو خمول، أو نفاد حصة GPU الأسبوعية). هذا جسر تجربة/تطوير فقط وليس استضافة إنتاج، واستخدام Kaggle كسيرفر دائم مخالف لشروطه. فعّل من Settings: ‏Accelerator ← GPU T4 x2 وInternet قبل التشغيل، واقفل الجلسة عند الانتهاء حتى لا تُحرق حصة GPU.
"""

DEPS_CELL = '''# Pinned deps: same measured sets as benchmark_muaalem.py.
# quran-muaalem declares only lower bounds, so unpinned pip pulled
# transformers 5.20.2, which broke AutoFeatureExtractor/GenerationMixin
# imports with Kaggle numpy and the model never loaded. The script cell
# also self-installs with fallbacks, so this cell is a fast path.
# torch is NOT reinstalled: Kaggle's CUDA build satisfies >=2.7.0.
import subprocess, sys
specs = [
    "transformers==4.55.4", "numpy==2.2.6", "tokenizers==0.22.2",
    "huggingface_hub>=0.34,<1.0", "quran-muaalem==0.4.6",
    "fastapi>=0.110,<1.0", "uvicorn>=0.29,<1.0", "python-multipart>=0.0.18",
]
try:
    subprocess.check_call([sys.executable, "-m", "pip", "install", "-q"] + specs)
    print("pinned deps installed")
except Exception as exc:
    print("primary install failed, script cell will try fallbacks:", exc)
'''

SCRIPT_INTRO = """## سكربت الخادم والنفق الكامل
الخلية التالية هي نفس `muaalem_api_tunnel.py` حرفيًا (تُولَّد بـ`kaggle/build_notebook.py`). ستبقى تعمل (لا تنتهي) طالما تريد الرابط حيًا؛ أوقفها أو اقفل الجلسة عند الانتهاء حتى لا تُحرق حصة GPU.
"""


def _lines(text: str) -> list[str]:
    return text.splitlines(keepends=True)


def build() -> dict:
    script = (HERE / "muaalem_api_tunnel.py").read_text(encoding="utf-8")
    return {
        "cells": [
            {"cell_type": "markdown", "metadata": {},
             "source": _lines(INTRO)},
            {"cell_type": "code", "execution_count": None, "metadata": {},
             "outputs": [], "source": _lines(DEPS_CELL)},
            {"cell_type": "markdown", "metadata": {},
             "source": _lines(SCRIPT_INTRO)},
            {"cell_type": "code", "execution_count": None, "metadata": {},
             "outputs": [], "source": _lines(script)},
        ],
        "metadata": {
            "kernelspec": {"display_name": "Python 3",
                           "language": "python", "name": "python3"},
            "language_info": {"name": "python", "version": "3.12"},
        },
        "nbformat": 4,
        "nbformat_minor": 5,
    }


if __name__ == "__main__":
    out = HERE / "muaalem-api-tunnel.ipynb"
    out.write_text(
        json.dumps(build(), ensure_ascii=False, indent=1) + "\n",
        encoding="utf-8",
    )
    print("wrote", out)
