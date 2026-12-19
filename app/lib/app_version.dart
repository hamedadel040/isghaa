// SPDX-License-Identifier: AGPL-3.0-or-later
/// إصدار التطبيق المعروض والمُبلَّغ عنه في الدعم.
///
/// مصدر الحقيقة لبناء المتجر هو `version:` في `pubspec.yaml`
/// (Android: versionName/versionCode، iOS:
/// CFBundleShortVersionString/CFBundleVersion عبر Flutter).
/// هذه الثوابت مرآة داخل الكود لعرض الإصدار في «حول» ولربط
/// تقارير الأعطال بإصدار معروف؛ اختبار حارس
/// (`test/data_migrations_test.dart`) يفشل إن اختلفت عن pubspec،
/// فلا يخرج إصدار يعرض رقمًا غير رقمه الحقيقي.
///
/// سياسة الرفع (تفصيلها في `docs/versioning-and-migrations.md`):
/// - `kAppBuildNumber` يزيد مع كل بناء يُوزَّع، ولا يُعاد استخدامه
///   أبدًا (شرط المتجرين).
/// - `kAppVersionName` دلالي: كسر توافق/إزالة = major، ميزة =
///   minor، إصلاح = patch.
/// - إصدار مخطط البيانات المحلية مستقل تمامًا
///   (`kLocalDataSchemaVersion` في data_migrations.dart): رفع
///   إصدار التطبيق لا يعني ترقية بيانات، والعكس.
library;

/// اسم إصدار التطبيق (مرآة الجزء قبل `+` في pubspec).
const String kAppVersionName = '1.0.0';

/// رقم بناء التطبيق (مرآة الجزء بعد `+` في pubspec).
const int kAppBuildNumber = 1;

/// الإصدار الكامل كما يعرضه «حول»: `1.0.0+1`.
const String kAppVersionLabel = '$kAppVersionName+$kAppBuildNumber';
