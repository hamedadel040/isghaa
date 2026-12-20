/// منطق حاسبة زكاة المال البسيطة في «إصغاء» — حساب محلي صرف.
///
/// حدود مقصودة وواضحة:
/// - تقدير مساعد لزكاة النقد المدّخر فقط بنسبة 2.5% إذا بلغ النصاب،
///   وليس فتوى ولا بديلًا عن سؤال عالم موثوق.
/// - لا أسعار ذهب جاهزة هنا ولا من الإنترنت: سعر الجرام والنصاب
///   يدخلهما المستخدم بنفسه محليًا، فلا رقم قديم يضلّله.
/// - لا يحسب حولان الحول، ولا عروض التجارة، ولا الديون (له أو عليه)،
///   ولا الذهب/الفضة والحلي، ولا الأسهم والرواتب وغيرها؛ لهذه أحكام
///   وتفاصيل وخلافات لا تختصرها حاسبة بسيطة.
///
/// الميراث: لا حاسبة هنا عمدًا. القوائم أسفل الملف توثّق تعقيده وما
/// يلزم قبل بناء أي حاسبة ميراث مراجعة شرعيًا وتقنيًا.
library;

/// نسبة زكاة المال: ربع العشر.
const double zakatRate = 0.025;

/// جرامات الذهب الشائعة لتقدير النصاب، قيمة ابتدائية قابلة للضبط
/// في الواجهة وليست حكمًا ملزمًا من التطبيق؛ للمستخدم أن يغيّرها
/// أو يدخل مبلغ النصاب مباشرة كما يفتيه عالم يثق به.
const double defaultNisabGoldGrams = 85;

/// نتيجة تقدير بسيط واحد.
class ZakatResult {
  const ZakatResult({
    required this.wealth,
    required this.nisab,
    required this.reachesNisab,
    required this.zakatDue,
  });

  /// المال الذي أدخله المستخدم.
  final double wealth;

  /// النصاب الذي أدخله المستخدم أو اشتُق من سعر الذهب الذي أدخله.
  final double nisab;

  /// هل بلغ المال النصاب (أكبر منه أو مساوٍ له)؟
  final bool reachesNisab;

  /// الزكاة التقديرية: 2.5% من المال عند بلوغ النصاب، وإلا صفر.
  final double zakatDue;
}

void _requireFinite(double value, String name) {
  if (value.isNaN || value.isInfinite) {
    throw ArgumentError.value(value, name, 'يجب أن يكون رقمًا منتهيًا');
  }
}

/// تقدير زكاة مال نقدي بسيط.
///
/// - [wealth]: المال المدّخر الذي يريد المستخدم تقدير زكاته.
/// - [nisab]: مبلغ النصاب بعملة المال نفسها، يضبطه المستخدم.
///
/// يرمي [ArgumentError] عند مال سالب، أو نصاب صفر/سالب، أو قيم
/// غير منتهية. المال الصفري نتيجة صحيحة: لا زكاة في هذا التقدير.
ZakatResult calculateZakat({required double wealth, required double nisab}) {
  _requireFinite(wealth, 'wealth');
  _requireFinite(nisab, 'nisab');
  if (wealth < 0) {
    throw ArgumentError.value(wealth, 'wealth', 'لا يكون المال سالبًا');
  }
  if (nisab <= 0) {
    throw ArgumentError.value(nisab, 'nisab', 'يجب أن يكون النصاب أكبر من صفر');
  }
  final reaches = wealth >= nisab;
  return ZakatResult(
    wealth: wealth,
    nisab: nisab,
    reachesNisab: reaches,
    zakatDue: reaches ? wealth * zakatRate : 0,
  );
}

/// اشتقاق مبلغ النصاب من سعر جرام الذهب الذي يدخله المستخدم محليًا.
///
/// لا يوجد سعر افتراضي هنا إطلاقًا: [goldPricePerGram] من المستخدم
/// وحده، و[grams] قابلة للضبط (الافتراضي [defaultNisabGoldGrams]).
double nisabFromGoldPrice({
  required double goldPricePerGram,
  double grams = defaultNisabGoldGrams,
}) {
  _requireFinite(goldPricePerGram, 'goldPricePerGram');
  _requireFinite(grams, 'grams');
  if (goldPricePerGram <= 0) {
    throw ArgumentError.value(
      goldPricePerGram,
      'goldPricePerGram',
      'يجب أن يكون سعر الجرام أكبر من صفر',
    );
  }
  if (grams <= 0) {
    throw ArgumentError.value(
      grams,
      'grams',
      'يجب أن تكون الجرامات أكبر من صفر',
    );
  }
  final nisab = goldPricePerGram * grams;
  // مدخلان منتهيان قد يفيض حاصل ضربهما إلى ما لا نهاية؛ لا يمر
  // نصاب غير منتهٍ إلى الحساب أو الواجهة.
  _requireFinite(nisab, 'nisab');
  return nisab;
}

/// تحويل نص مدخل إلى رقم، مع قبول الأرقام العربية المشرقية (٠١٢٣)
/// والفارسية (۰۱۲۳)، وفاصلة الآلاف، والفاصلة العشرية العربية (٫)
/// أو النقطة. يعيد null عند نص فارغ أو غير صالح.
///
/// يقبل إشارة سالبة في البداية عمدًا لتلتقطها رسائل التحقق في
/// الواجهة برسالة واضحة بدل رفض صامت.
///
/// [dotThousands] لواجهة تكتب المبلغ بالنقطة فاصلَ آلاف والفاصلة
/// عشرية (الإندونيسية: «100.000» مئة ألف و«12,5» اثنا عشر ونصف):
/// بلا هذا يقرأ الوضع الافتراضي «100.000» مئةً فقط، فيصغر المبلغ
/// ألف مرة بصمت. في هذا الوضع مجموعات النقطة ثلاثات منتظمة فقط،
/// و«85.5» مرفوضة لا تُخمَّن.
double? parseAmount(String raw, {bool dotThousands = false}) {
  var text = raw.trim();
  if (text.isEmpty || text.length > 64) return null;
  const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
  const persianDigits = '۰۱۲۳۴۵۶۷۸۹';
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    final arabicIndex = arabicDigits.indexOf(char);
    final persianIndex = persianDigits.indexOf(char);
    if (arabicIndex >= 0) {
      buffer.write(arabicIndex);
    } else if (persianIndex >= 0) {
      buffer.write(persianIndex);
    } else if (char == '٫') {
      // علامة عشرية صريحة: تُكتب بعلامة الوضع الجاري حتى لا
      // تلتبس بنقطة الآلاف في وضع dotThousands.
      buffer.write(dotThousands ? ',' : '.');
    } else if (char == '٬' ||
        char == ' ' ||
        char == '_' ||
        char == '\u00A0' ||
        char == '\u202F' ||
        char == '\u2009') {
      // فاصل آلاف بمسافة (بما فيها غير القابلة للكسر والضيقة
      // التي تلصقها البنوك/الجداول عند النسخ)/شرطة سفلية/٬:
      // يُوحَّد مسافةً ويُتحقق
      // من انتظامه أدناه بدل تجاهله أينما وقع («12 34» كانت
      // تُقرأ 1234 صامتة، و«1_0» عشرة).
      buffer.write(' ');
    } else {
      buffer.write(char);
    }
  }
  text = buffer.toString();
  if (text.contains(' ')) {
    // تجميع منتظم فقط: مجموعة أولى 1..3 أرقام ثم ثلاثات،
    // والكسر بعد العلامة العشرية بلا فواصل. مسافات متكررة
    // بين المجموعات تُطوى واحدة.
    final collapsed = text.replaceAll(RegExp(r' +'), ' ');
    final grouped = dotThousands
        ? RegExp(r'^-?\d{1,3}( \d{3})+(,\d*)?$')
        : RegExp(r'^-?\d{1,3}( \d{3})+([.,]\d*)?$');
    if (!grouped.hasMatch(collapsed)) return null;
    text = collapsed.replaceAll(' ', '');
  }
  if (dotThousands) {
    // النقطة فاصل آلاف بثلاثات منتظمة، والفاصلة عشرية وحيدة.
    final grouped = RegExp(r'^-?\d{1,3}(\.\d{3})+(,\d*)?$');
    final plain = RegExp(r'^-?(\d+(,\d*)?|,\d+)$');
    if (grouped.hasMatch(text)) {
      text = text.replaceAll('.', '').replaceFirst(',', '.');
    } else if (plain.hasMatch(text)) {
      text = text.replaceFirst(',', '.');
    } else {
      return null;
    }
  }
  // الفاصلة اللاتينية ملتبسة: "100,000" فاصل آلاف، و"12,5" عشرية.
  // مجموعات آلاف منتظمة (ثلاثات) تُحذف، وفاصلة وحيدة غيرها عشرية.
  if (text.contains(',')) {
    final thousands = RegExp(r'^-?\d{1,3}(,\d{3})+(\.\d+)?$');
    if (thousands.hasMatch(text)) {
      text = text.replaceAll(',', '');
    } else if (','.allMatches(text).length == 1 && !text.contains('.')) {
      text = text.replaceFirst(',', '.');
    } else {
      return null;
    }
  }
  // صورة عشرية صريحة فقط: لا ترميز علمي (1e5) ولا إشارة + ولا
  // كلمات خاصة؛ ما يقبله double.tryParse أوسع مما تعنيه خانة مبلغ.
  if (!RegExp(r'^-?(\d+(\.\d*)?|\.\d+)$').hasMatch(text)) return null;
  final value = double.tryParse(text);
  if (value == null || value.isNaN || value.isInfinite) return null;
  return value;
}

/// تنسيق مبلغ بفواصل آلاف ورقمين عشريين عند الحاجة فقط.
String formatAmount(double value) {
  _requireFinite(value, 'value');
  final abs = value.abs();
  // عند 1e21 فأكثر يعيد toStringAsFixed ترميزًا علميًا تنكسر معه
  // فواصل الآلاف؛ نعرضه كما هو نظيفًا بدل تجميع مشوّه.
  if (abs >= 1e21) return value.toString();
  final fixed = abs.toStringAsFixed(2);
  // قيمة سالبة تُقرَّب إلى صفر لا تُعرض «-0».
  final negative = value < 0 && fixed != '0.00';
  final parts = fixed.split('.');
  final intPart = parts[0];
  var fracPart = parts.length > 1 ? parts[1] : '';
  fracPart = fracPart.replaceFirst(RegExp(r'0+$'), '');
  final grouped = StringBuffer();
  for (var i = 0; i < intPart.length; i++) {
    if (i > 0 && (intPart.length - i) % 3 == 0) grouped.write(',');
    grouped.write(intPart[i]);
  }
  final sign = negative ? '-' : '';
  return fracPart.isEmpty ? '$sign$grouped' : '$sign$grouped.$fracPart';
}

/// تنبيهات حدود الحاسبة كما تظهر في الواجهة — مصدر واحد للحقيقة
/// حتى تختبرها الاختبارات ولا تنحرف الصياغة عن المقصود.
const List<String> zakatLimitations = [
  'هذا تقدير مساعد بسيط، وليس فتوى، ولا يغني عن سؤال عالم موثوق يعرف حالك.',
  'يحسب فقط: مالًا نقديًا مدّخرًا بلغ النصاب الذي ضبطته، بنسبة ٢٫٥٪.',
  'لا يتحقق من حولان الحول (مرور سنة قمرية على المال)، وهو شرط له تفاصيله.',
  'لا يشمل عروض التجارة وبضائعها، فلها تقويم وأحكام خاصة.',
  'لا يشمل الديون: ما لك عند الناس وما عليك، فلزكاتها وخصمها أحكام وخلاف.',
  'لا يشمل الذهب والفضة والحلي والأسهم والرواتب والعقار المؤجر ونحوها، ولكلٍّ أحكامه.',
  'سعر الذهب والنصاب تدخلهما أنت محليًا؛ التطبيق لا يجلب أسعارًا ولا يخزّن مدخلاتك.',
  'عند الشك أو اختلاط أنواع المال، راجع عالمًا قبل إخراج الزكاة.',
];

/// لماذا لا توجد حاسبة ميراث هنا: تعقيد شرعي حقيقي لا يُختصر.
const List<String> inheritanceComplexity = [
  'الميراث علم دقيق متشابك: أصحاب فروض مقدّرة، وعصبات يأخذون الباقي، وترتيب بينهم.',
  'الحجب: وجود وارث قد يحجب غيره كليًا أو ينقص نصيبه، ويتغير الحكم بتغير التركيبة كلها.',
  'العول والردّ: قد تزيد السهام عن التركة أو تنقص عنها، ولكل حالة معالجة مقررة.',
  'حالات خاصة وخلافية: الجد مع الإخوة، وذوو الأرحام، والحمل، والمفقود، وغيرها مما اختلف فيه الفقهاء.',
  'قبل القسمة حقوق مرتبة: تجهيز الميت، ثم الديون، ثم الوصية في حدودها، ثم الميراث.',
  'خطأ واحد في سهم وارث يظلم بقية الورثة؛ لذلك لا نقدّم حاسبة ميراث غير مراجعة.',
];

/// ما يلزم شرعيًا قبل أي حاسبة ميراث.
const List<String> inheritanceShariaReviewChecklist = [
  'اعتماد مرجعية شرعية واضحة: مذهب أو قول معتمد، أو عرض الخلاف بصدق عند وجوده.',
  'توثيق مصدر كل قاعدة (آية/حديث/إجماع/قول فقهي) وربطها بحالتها في المحرك.',
  'مراجعة عالم أو لجنة شرعية مؤهلة واعتماد مكتوب لنسخة القواعد قبل النشر.',
  'تغطية معتمدة للحجب والعول والردّ وذوي الأرحام والجد مع الإخوة والحالات الخاصة.',
  'بيان حدود الوصية والديون وترتيب الحقوق قبل القسمة داخل الواجهة نفسها.',
  'تنبيه صريح أن الناتج إرشادي وأن قسمة تركة حقيقية تُعرض على عالم/جهة مختصة.',
];

/// ما يلزم تقنيًا قبل أي حاسبة ميراث.
const List<String> inheritanceTechnicalReviewChecklist = [
  'محرك قواعد منفصل نقي قابل للاختبار، لا منطق مبعثر داخل الواجهة.',
  'حساب بالكسور الدقيقة (أعداد نسبية) لا بالأعداد العشرية، حتى لا تضيع فروق صغيرة.',
  'مجموعة حالات اختبار ذهبية معتمدة شرعيًا تغطي كل فرع، تُشغَّل مع كل تغيير.',
  'شرح قابل للتتبع لكل سهم: لماذا أخذ هذا الوارث هذا النصيب، وبأي قاعدة.',
  'إصدار مرقّم لمجموعة القواعد وسجل تغييرات، حتى يُعرف بأي نسخة حُسب أي ناتج.',
  'اختبارات حدود ومدخلات ناقصة/متناقضة ترفض الحساب بدل تخمين نتيجة.',
];
