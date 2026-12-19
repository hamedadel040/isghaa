import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'text_preview.dart';

// طبقة بيانات الأحاديث المحلية: الأربعون النووية والأربعون القدسية
// من fawazahmed0/hadith-api (The Unlicense) — انظر assets/hadith/SOURCE.md.
// كل شيء يعمل من الـasset المدمج، بلا شبكة. النصوص كما وردت في المصدر
// حرفيًا (تشمل الإسناد والتخريج)، ولم تُكتب أي نصوص يدويًا.

const hadithAssetPath = 'assets/hadith/hadith.json';

/// درجة حديث كما نشرها المصدر، إن وجدت.
class HadithGrade {
  const HadithGrade({required this.name, required this.grade});

  /// اسم المُدرِّج/المصدر كما ورد.
  final String name;

  /// نص الدرجة كما ورد.
  final String grade;

  factory HadithGrade.fromJson(Map<String, dynamic> json) => HadithGrade(
    name: json['name'] as String? ?? '',
    grade: json['grade'] as String? ?? '',
  );
}

class Hadith {
  Hadith({
    required this.id,
    required this.number,
    required this.text,
    required this.categoryId,
    required this.categoryTitle,
    this.arabicNumber,
    this.grades = const [],
    this.referenceBook,
    this.referenceHadith,
  });

  /// معرف ثابت مثل `nawawi-1`.
  final String id;

  /// رقم الحديث داخل مجموعته كما في المصدر.
  final int number;

  /// النص الكامل كما نشره المصدر (بالإسناد والتخريج إن وردا فيه).
  final String text;

  final String categoryId;

  /// عنوان المجموعة/التصنيف، مثل «الأربعون النووية».
  final String categoryTitle;

  final int? arabicNumber;

  /// الدرجات كما نشرها المصدر؛ فارغة إن لم ينشر درجة منفصلة.
  final List<HadithGrade> grades;

  /// مرجع المصدر: رقم الكتاب ورقم الحديث داخله.
  final int? referenceBook;
  final int? referenceHadith;

  /// معاينة قصيرة للقوائم: أول جزء من النص دون قطع كلمة إن أمكن.
  /// تُفلطح أول 141 حرفًا فقط لا النص كله في كل إعادة بناء قائمة.
  String get preview {
    final flat = flattenedPreviewPrefix(text, 140);
    if (flat.length <= 140) return flat;
    final cut = flat.lastIndexOf(' ', 140);
    return '${flat.substring(0, cut > 60 ? cut : 140)}…';
  }

  String? _normalizedText;
  String? _normalizedTitle;

  /// النص مطبّعًا للبحث، يُبنى مرة واحدة: قبل ذلك كان كل بحث
  /// (كل ضغطة في حقل البحث) يعيد تطبيع نص كل حديث وعنوان
  /// مجموعته من الصفر.
  String get normalizedText => _normalizedText ??= normalizeArabic(text);

  /// عنوان المجموعة مطبّعًا، بنفس كاش [normalizedText].
  String get normalizedTitle =>
      _normalizedTitle ??= normalizeArabic(categoryTitle);

  /// إسقاط النسخ المطبّعة عند ضغط الذاكرة؛ تُعاد كسولًا عند
  /// البحث التالي.
  void releaseNormalizedCache() {
    _normalizedText = null;
    _normalizedTitle = null;
  }
}

class HadithCategory {
  const HadithCategory({
    required this.id,
    required this.title,
    required this.items,
    this.sourceName,
  });

  final String id;
  final String title;

  /// اسم المجموعة كما في المصدر (بالإنجليزية).
  final String? sourceName;

  final List<Hadith> items;
}

class HadithData {
  const HadithData({required this.categories, this.attribution});

  final List<HadithCategory> categories;

  /// نص إسناد المصدر لعرضه في صفحة الأحاديث/«حول».
  final String? attribution;

  int get totalCount =>
      categories.fold(0, (sum, category) => sum + category.items.length);

  List<Hadith> get all => [for (final c in categories) ...c.items];

  HadithCategory category(String id) =>
      categories.firstWhere((c) => c.id == id);

  Hadith? byId(String id) {
    for (final hadith in all) {
      if (hadith.id == id) return hadith;
    }
    return null;
  }

  /// بحث نصي متسامح مع التشكيل واختلاف صور الحروف.
  ///
  /// الاستعلام الفارغ يعيد كل ما في النطاق. [categoryId] يحصر البحث
  /// في مجموعة واحدة. كل كلمات الاستعلام يجب أن تظهر (AND)، ويُبحث
  /// أيضًا في عنوان المجموعة ورقم الحديث.
  List<Hadith> search(String query, {String? categoryId}) {
    final List<Hadith> scope;
    if (categoryId == null) {
      scope = all;
    } else {
      final matches = categories.where((c) => c.id == categoryId);
      if (matches.isEmpty) return const [];
      scope = matches.first.items;
    }
    final terms = normalizeArabic(query)
        .split(' ')
        .where((term) => term.isNotEmpty)
        .toList();
    if (terms.isEmpty) return List.of(scope);
    return [
      for (final hadith in scope)
        if (_matches(hadith, terms)) hadith,
    ];
  }

  bool _matches(Hadith hadith, List<String> terms) {
    final text = hadith.normalizedText;
    final title = hadith.normalizedTitle;
    return terms.every(
      (term) =>
          text.contains(term) ||
          title.contains(term) ||
          '${hadith.number}' == term,
    );
  }

  static HadithData parse(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final source = json['source'] as Map<String, dynamic>?;
    final categories = <HadithCategory>[];
    for (final rawCategory in json['categories'] as List) {
      final category = rawCategory as Map<String, dynamic>;
      final id = category['id'] as String;
      final title = category['title'] as String;
      categories.add(
        HadithCategory(
          id: id,
          title: title,
          sourceName: category['sourceName'] as String?,
          items: [
            for (final rawItem in category['items'] as List)
              _hadithFromJson(
                rawItem as Map<String, dynamic>,
                categoryId: id,
                categoryTitle: title,
              ),
          ],
        ),
      );
    }
    return HadithData(
      categories: categories,
      attribution: source?['attribution'] as String?,
    );
  }

  static Hadith _hadithFromJson(
    Map<String, dynamic> json, {
    required String categoryId,
    required String categoryTitle,
  }) {
    final reference = json['reference'] as Map<String, dynamic>?;
    return Hadith(
      id: json['id'] as String,
      number: (json['number'] as num).toInt(),
      text: json['text'] as String,
      categoryId: categoryId,
      categoryTitle: categoryTitle,
      arabicNumber: (json['arabicNumber'] as num?)?.toInt(),
      grades: [
        for (final grade in (json['grades'] as List? ?? const []))
          HadithGrade.fromJson(grade as Map<String, dynamic>),
      ],
      referenceBook: (reference?['book'] as num?)?.toInt(),
      referenceHadith: (reference?['hadith'] as num?)?.toInt(),
    );
  }

  static HadithData? _cached;

  /// يُحلَّل مرة واحدة ويُخزَّن: إعادة فتح الشاشة أو بناء فهرس
  /// البحث لا تعيد قراءة الـasset وتحليله.
  static Future<HadithData> load() async {
    if (_cached != null) return _cached!;
    final raw = await rootBundle.loadString(hadithAssetPath);
    try {
      return _cached = parse(raw);
    } finally {
      // إخلاء النص الخام من كاش rootBundle؛ المحلَّل في _cached يكفي.
      rootBundle.evict(hadithAssetPath);
    }
  }

  /// إخلاء عند ضغط الذاكرة: يُسقط المرجع الثابت والنسخ
  /// المطبّعة لكل حديث (حتى لو صفحة مفتوحة تحتفظ بالبيانات)؛
  /// إعادة الفتح تعيد التحليل من الـasset.
  static void releaseCache() {
    final cached = _cached;
    if (cached != null) {
      for (final category in cached.categories) {
        for (final item in category.items) {
          item.releaseNormalizedCache();
        }
      }
    }
    _cached = null;
  }
}

/// تطبيع عربي للبحث: حذف التشكيل والتطويل، وتوحيد صور الألف والياء
/// والتاء المربوطة والهمزات، وطيّ المسافات.
String normalizeArabic(String input) {
  // طيّ المسافات داخل الحلقة (مسافة معلّقة) بدل نسخة ثانية
  // بـRegExp ثم trim، والحلقة على وحدات الترميز: الحذف
  // والتوحيد كلها في BMP وأزواج السوروجيت تمر كما هي.
  // التكافؤ مع الصورة القديمة مثبّت في الاختبارات.
  final buffer = StringBuffer();
  var pendingSpace = false;
  for (var i = 0; i < input.length; i++) {
    final rune = input.codeUnitAt(i);
    // التشكيل (فتحة..سكون، شدة) والألف الخنجرية والتطويل.
    if ((rune >= 0x064B && rune <= 0x065F) ||
        rune == 0x0670 ||
        rune == 0x0640) {
      continue;
    }
    if (isWhitespaceCodeUnit(rune)) {
      if (buffer.isNotEmpty) pendingSpace = true;
      continue;
    }
    if (pendingSpace) {
      buffer.writeCharCode(0x20);
      pendingSpace = false;
    }
    buffer.writeCharCode(switch (rune) {
      0x0622 || 0x0623 || 0x0625 || 0x0671 => 0x0627, // آ أ إ ٱ ← ا
      0x0649 || 0x0626 => 0x064A, // ى ئ ← ي
      0x0629 => 0x0647, // ة ← ه
      0x0624 => 0x0648, // ؤ ← و
      _ => rune,
    });
  }
  return buffer.toString();
}
