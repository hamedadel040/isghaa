// قراءة آمنة من SharedPreferences (طبقة استعادة البيانات التالفة).
//
// `prefs.getString` الخام يرمي TypeError إن كانت القيمة المحفوظة
// بنوع آخر (تلف، ترحيل إصدار غيّر نوع مفتاح، نسخة مستقبلية خزّنت
// int مكان String...). عند الإقلاع يجب أن يعني ذلك «لا قيمة» لا
// انهيارًا، فيقرأ كل مخزن عبر هذه الدوال بدل getters المكتوبة.
import 'package:shared_preferences/shared_preferences.dart';

/// قيمة [key] إن كانت String فعلًا، وإلا null (غائبة أو نوع خاطئ).
String? safePrefsString(SharedPreferences prefs, String key) {
  final value = prefs.get(key);
  return value is String ? value : null;
}

/// قيمة [key] إن كانت int فعلًا، وإلا null.
int? safePrefsInt(SharedPreferences prefs, String key) {
  final value = prefs.get(key);
  return value is int ? value : null;
}
