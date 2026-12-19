// SPDX-License-Identifier: AGPL-3.0-or-later
/// أدوات نصية صغيرة لمعاينات القوائم وطيّ المسافات.
///
/// معاينة قائمة لا تحتاج إلا أول سطرين من النص، لكن أبواب كتب
/// المعرفة تصل إلى نحو 90 ألف حرف؛ فلطحتها كلها
/// (`replaceAll(RegExp(r'\s+'), ' ').trim()`) في كل إعادة بناء
/// للقائمة كانت تكلّف أكثر من مئة ميلي ثانية لجولة واحدة على
/// كل المداخل في بيئة التطوير. هنا نمسح من البداية فقط حتى
/// يتجاوز الناتج المفلطح الحد المطلوب، بلا RegExp وبلا نسخة
/// من النص كله.
library;

/// هل وحدة الترميز هذه مسافة كما يعرّفها `RegExp(r'\s')` في
/// Dart (مجموعة ECMAScript: المسافات وفواصل الأسطر وUnicode
/// space separators وBOM)؟ كلها في BMP فتكفي وحدة واحدة.
/// التطابق مع RegExp مثبّت بمسح BMP كله في الاختبارات.
bool isWhitespaceCodeUnit(int unit) =>
    unit == 0x20 || // space: الأشيع أولًا
    (unit >= 0x09 && unit <= 0x0D) || // \t \n \v \f \r
    unit == 0x00A0 ||
    unit == 0x1680 ||
    (unit >= 0x2000 && unit <= 0x200A) ||
    unit == 0x2028 ||
    unit == 0x2029 ||
    unit == 0x202F ||
    unit == 0x205F ||
    unit == 0x3000 ||
    unit == 0xFEFF;

/// أول [limit] + 1 حرفًا على الأكثر من [text] بعد طيّ كل تتابع
/// مسافات إلى مسافة واحدة وقصّ الطرفين — أي ما يعادل بداية
/// `text.replaceAll(RegExp(r'\s+'), ' ').trim()` حرفيًا.
///
/// إن كان النص المفلطح كله بطول [limit] أو أقل أُعيد كاملًا؛
/// وإن كان أطول أُعيدت أول [limit] + 1 وحدة ترميز منه بالضبط،
/// وهو كل ما تحتاجه معاينة تقطع عند [limit] وتتحقق هل تجاوزته.
/// المسح يتوقف عند بلوغ الحد فلا يقرأ بقية نص طويل أصلًا.
String flattenedPreviewPrefix(String text, int limit) {
  final buffer = StringBuffer();
  var pendingSpace = false;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (isWhitespaceCodeUnit(unit)) {
      if (buffer.isNotEmpty) pendingSpace = true;
      continue;
    }
    if (pendingSpace) {
      buffer.writeCharCode(0x20);
      pendingSpace = false;
      // المسافة المعلّقة حرف حقيقي في الناتج (يتبعها حرف غير
      // مسافة هو الحالي)؛ إن بلغت بها الحد + 1 فهذا كل المطلوب.
      if (buffer.length > limit) return buffer.toString();
    }
    buffer.writeCharCode(unit);
    if (buffer.length > limit) return buffer.toString();
  }
  return buffer.toString();
}
