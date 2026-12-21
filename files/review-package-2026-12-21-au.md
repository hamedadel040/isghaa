# حزمة au — متابعة Android release trial APK run

أولوية واحدة فقط: متابعة أحدث run لبناء نسخة التجربة release حتى اكتماله.
لا طبقات جديدة، لا موقع، لا commit/push من هذه الحزمة.

## النتيجة: نجاح

- **الـrun:** 50696432616 «Android release trial APK» — completed / success.
  - رابط الـrun: https://github.com/hamedadel040/isghaa/actions/runs/50696432616
  - Head: `a3d0527` على main («Add signed release trial APK workflow»).
  - Job «Build release trial APK»: بدأ 2026-12-20T23:44:34Z واكتمل
    2026-12-20T23:50:18Z (5m 44s)، بلا خطوات فاشلة.
  - versionName ‏1.0.0، build-number ‏1000001 (+1000 لكل فهرس ABI من
    `--split-per-abi`).

## الـartifact

مؤكد عبر GitHub API وصفحة الـrun:

- الاسم: **isghaa-release-trial-apks** (Artifact ID ‏17395035596).
- الحجم: **43,822,774 بايت** (≈41.8 MiB كما تعرضه صفحة الـrun).
- Digest: `sha256:937912d601eb9249802b09d6392b447ada93c013e46150ed06eff0850812ca22`
- غير منتهٍ؛ ينتهي 2027-01-19T23:50:12Z (retention ‏30 يومًا).
- رابط التنزيل:
  https://github.com/hamedadel040/isghaa/actions/runs/50696432616/artifacts/17395035596

## أحجام APK لكل معمارية

من سجل الـjob (`ls -l` وSHA256SUMS بعد البناء):

| الملف | الحجم (بايت) | الحجم التقريبي | SHA-256 |
|---|---|---|---|
| `app-arm64-v8a-release.apk` | 27,511,026 | 27.5 MB | `0bc098773fc1df5af21f74b74ba8393a4c337dfb1d53a4012cd7bd2dd2a1f1de` |
| `app-armeabi-v7a-release.apk` | 25,917,506 | 25.9 MB | `777f6767e8f378703f648f93632e0f6dc45b55518d862674c7ca17672e44e0ff` |
| `app-x86_64-release.apk` | 28,943,382 | 28.9 MB | `3324e6a9e89758b21da0755f6f1ef011c541fd0c84a2651aaa67da9fb17864b3` |

الـartifact يضم الـAPKs الثلاثة + `SHA256SUMS.txt`.

## بصمة الشهادة

`apksigner verify` نجح على الـAPKs الثلاثة («signature OK» لكل واحد)،
وبصمة شهادة التوقيع الثابتة للتجربة (V2 Signer، من `--print-certs`
على arm64):

```
certificate SHA-256 digest: d1b6c77fc3e5728dab5e21ecb52557bf360f8b3935417f4b6cccbdd969df9fd3
```

هذه البصمة هي مرجع سلسلة التحديث: كل بناء تجربة لاحق يجب أن يحمل
البصمة نفسها ليثبّت فوق السابق ويحفظ البيانات المحلية.

## حدود صادقة

- نسخة تجربة sideload موقعة بمفتاح تجربة ثابت، ليست نسخة متجر ولا
  مفتاح رفع متجر؛ الانتقال لنسخة متجر لاحقًا سيحتاج إلغاء تثبيت
  (نسخة احتياطية داخل التطبيق أولًا).
- الانتقال الأول من APK الـdebug القديم يحتاج إلغاء تثبيت لاختلاف
  الشهادة (تصدير نسخة احتياطية ثم استعادتها بعد التثبيت).
- نجاح البناء لا يعني تجربة على جهاز حقيقي بعد، ولا باك إند
  إنتاجي ولا دقة مقيسة ولا اعتماد شرعي.
