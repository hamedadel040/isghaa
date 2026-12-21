// SPDX-License-Identifier: AGPL-3.0-or-later
// بوابة إدخال خادم تجربة التحليل المؤقت (نفق Kaggle) في «إصغاء».
//
// القاعدة: النسخة العادية (متجر/إنتاج) لا تعرف أي خادم تجربة:
// لا قسم في الدرج، لا شاشة إدخال، لا قراءة لإعداد محفوظ، وأي
// عنوان/مفتاح قديم على الجهاز يُمسح ذاتيًا. الاستثناءان الوحيدان
// وقت الترجمة:
//   - بناء debug (تطوير)، أو
//   - بناء تجربة صريح بـ`--dart-define=ISGHAA_TRIAL_ENDPOINT_ENTRY=true`
//     (workflow الـrelease trial APK وحده يمرّره؛ انظر
//     .github/workflows/android-release-apk.yml وapp/docs/release.md).
//
// حتى في بناء التجربة الافتراضي مغلق: بلا عنوان ومفتاح يدخلهما
// المستخدم بنفسه لا يخرج أي طلب شبكة، وزر التحليل يعرض رسالة
// صادقة أن الخدمة غير مفعّلة في هذه النسخة. لا عنوان ولا مفتاح
// مثبّتان في الكود أبدًا.
import 'package:flutter/foundation.dart' show kDebugMode;

/// هل بُنيت هذه النسخة كنسخة تجربة تسمح بإدخال خادم مؤقت؟
/// ثابت وقت ترجمة: غياب الـdart-define يعني false، وفروع البوابة
/// تُحذف من ثنائي النسخة العادية (tree-shaking).
const bool kTrialEndpointEntryEnabled = bool.fromEnvironment(
  'ISGHAA_TRIAL_ENDPOINT_ENTRY',
);

/// هل إدخال/استخدام خادم التجربة متاح في هذه النسخة أصلًا؟
const bool kDevTunnelEnabled = kDebugMode || kTrialEndpointEntryEnabled;
