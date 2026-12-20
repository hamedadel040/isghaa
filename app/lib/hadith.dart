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

  factory HadithGrade.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    final grade = json['grade'];
    // درجة بلا مُدرِّج أو بلا نص تُعرض فارغة وتُوهم بأنها حكم
    // موثق؛ تُرفض بدل ابتلاعها صامتًا.
    if (name is! String ||
        name.trim().isEmpty ||
        grade is! String ||
        grade.trim().isEmpty) {
      throw const FormatException('hadith grade needs name and grade text');
    }
    return HadithGrade(name: name, grade: grade);
  }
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

  /// النص كما يُعرض: المصدر ينشر فواصل أسطر بصيغة HTML
  /// (`<br>`) داخل النص، وهي ترميز عرض لا جزء من الحديث؛
  /// عرضها حرفيًا كان يطبع «<br>» وسط النص في ٣١ حديثًا من
  /// البيانات المدمجة. [text] نفسه يبقى حرفيًا كما نُشر،
  /// وهنا يُستبدل الوسم وحده بسطر جديد دون مساس بأي حرف آخر.
  String get displayText =>
      text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');

  /// معاينة قصيرة للقوائم: أول جزء من النص دون قطع كلمة إن أمكن.
  /// تُفلطح أول 141 حرفًا فقط لا النص كله في كل إعادة بناء قائمة.
  String get preview {
    final flat = flattenedPreviewPrefix(displayText, 140);
    if (flat.length <= 140) return flat;
    var cut = flat.lastIndexOf(' ', 140);
    if (cut <= 60) cut = 140;
    // لا قطع داخل زوج سوروجيت (حرف خارج BMP) فيفسد النص المعروض،
    // كما في معاينة المعرفة.
    final unit = flat.codeUnitAt(cut - 1);
    if (unit >= 0xD800 && unit <= 0xDBFF) cut--;
    return '${flat.substring(0, cut)}…';
  }

  String? _normalizedText;
  String? _normalizedTitle;

  /// النص مطبّعًا للبحث، يُبنى مرة واحدة: قبل ذلك كان كل بحث
  /// (كل ضغطة في حقل البحث) يعيد تطبيع نص كل حديث وعنوان
  /// مجموعته من الصفر.
  // من [displayText] لا [text]: وسم `<br>` الخام كان يدخل
  // البحث كلمةَ «br» وهمية تطابق ٣١ حديثًا لا علاقة لها بها.
  String get normalizedText => _normalizedText ??= normalizeArabic(displayText);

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
  const HadithData({
    required this.categories,
    required this.attribution,
    required this.sourceName,
    required this.sourceUrl,
    required this.sourceLicense,
  });

  final List<HadithCategory> categories;

  /// نص إسناد المصدر لعرضه في صفحة الأحاديث/«حول». إلزامي:
  /// بيانات حديث بلا إسناد ظاهر لا تُعرض أصلًا.
  final String attribution;

  /// اسم المصدر ورابطه وترخيصه كما في ملف البيانات، لفحص
  /// اكتمال الإسناد آليًا بدل الاكتفاء بسطر حر.
  final String sourceName;
  final String sourceUrl;
  final String sourceLicense;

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
        .toSet()
        .toList();
    if (terms.isEmpty) {
      // كبحث المعرفة: فراغ فعلي يعيد النطاق، وتشكيل/تطويل وحده
      // لا يجعل كل الأحاديث «نتائج» لبحث بلا كلمة.
      return query.trim().isEmpty ? List.of(scope) : const [];
    }
    // أول عشرين كلمة تمسح النطاق كله، وما بعدها يُتحقق منه على
    // المرشحين فقط: إهمال ما بعد العشرين كان يعيد نتائج لا
    // تحقق AND كاملًا، ومسح الكل بكل الكلمات مكلف بلا داعٍ.
    final head = terms.take(20).toList();
    final tail = terms.skip(20).toList();
    return [
      for (final hadith in scope)
        if (_matches(hadith, head) && (tail.isEmpty || _matches(hadith, tail)))
          hadith,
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

  /// يحلّل ملف البيانات ويتحقق من اكتمال الإسناد والترخيص
  /// وسلامة البنية (معرفات فريدة، أرقام متسلسلة، نصوص غير
  /// فارغة). أي خلل يرمي [FormatException] فتظهر حالة خطأ
  /// التحميل بدل عرض حديث بلا مصدر أو برقم منزاح.
  static HadithData parse(String raw) {
    // أنواع شاذة (قائمة/نص في الجذر أو فئة أو مدخل) ترمي
    // FormatException كعقد التحليل، لا TypeError من cast قبل
    // أي فحص — كما في أخواته معرفة/تفسير/تجويد/أذكار.
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('hadith data is not an object');
    }
    final json = decoded;
    final source = json['source'];
    if (source is! Map<String, dynamic>) {
      throw const FormatException('hadith data missing source block');
    }
    String reqSource(String key) {
      final value = source[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('hadith source missing "$key"');
      }
      return value;
    }

    final sourceName = reqSource('name');
    final sourceUrl = reqSource('url');
    final sourceLicense = reqSource('license');
    final attribution = reqSource('attribution');
    if (!sourceUrl.startsWith('https://')) {
      throw FormatException('hadith source url not https: $sourceUrl');
    }
    if (!attribution.contains(sourceUrl)) {
      throw const FormatException(
        'hadith attribution must carry the source url',
      );
    }
    final rawCategories = json['categories'];
    if (rawCategories is! List || rawCategories.isEmpty) {
      throw const FormatException('hadith data has no categories');
    }
    final categories = <HadithCategory>[];
    final categoryIds = <String>{};
    final itemIds = <String>{};
    for (final rawCategory in rawCategories) {
      if (rawCategory is! Map<String, dynamic>) {
        throw const FormatException('hadith category is not an object');
      }
      final category = rawCategory;
      final id = category['id'];
      final title = category['title'];
      final sourceNameOfCategory = category['sourceName'];
      if (id is! String ||
          id.trim().isEmpty ||
          title is! String ||
          title.trim().isEmpty ||
          (sourceNameOfCategory != null &&
              (sourceNameOfCategory is! String ||
                  sourceNameOfCategory.trim().isEmpty))) {
        throw const FormatException('hadith category missing id/title');
      }
      if (!categoryIds.add(id)) {
        throw FormatException('duplicate hadith category id: $id');
      }
      final rawItems = category['items'];
      if (rawItems is! List || rawItems.isEmpty) {
        throw FormatException('hadith category $id has no items');
      }
      final items = <Hadith>[];
      for (var i = 0; i < rawItems.length; i++) {
        final rawItem = rawItems[i];
        if (rawItem is! Map<String, dynamic>) {
          throw FormatException('hadith item in $id is not an object');
        }
        final item = _hadithFromJson(
          rawItem,
          categoryId: id,
          categoryTitle: title,
        );
        if (item.number != i + 1) {
          throw FormatException(
            'hadith $id out of sequence at index $i: ${item.number}',
          );
        }
        if (item.id != '$id-${item.number}') {
          throw FormatException(
            'hadith id ${item.id} does not match $id-${item.number}',
          );
        }
        if (!itemIds.add(item.id)) {
          throw FormatException('duplicate hadith id: ${item.id}');
        }
        items.add(item);
      }
      categories.add(
        HadithCategory(
          id: id,
          title: title,
          sourceName: sourceNameOfCategory as String?,
          items: items,
        ),
      );
    }
    return HadithData(
      categories: categories,
      attribution: attribution,
      sourceName: sourceName,
      sourceUrl: sourceUrl,
      sourceLicense: sourceLicense,
    );
  }

  static Hadith _hadithFromJson(
    Map<String, dynamic> json, {
    required String categoryId,
    required String categoryTitle,
  }) {
    final rawReference = json['reference'];
    final id = json['id'];
    final number = json['number'];
    final text = json['text'];
    final arabicNumber = json['arabicNumber'];
    final rawGrades = json['grades'];
    // الأرقام أعداد صحيحة حصرًا: 1.5 كان يُقتطع إلى 1 فيمر
    // التسلسل برقم لم ينشره المصدر، والأنواع الشاذة ترمي
    // FormatException لا TypeError من cast.
    if (id is! String ||
        id.trim().isEmpty ||
        number is! int ||
        number < 1 ||
        text is! String ||
        text.trim().isEmpty ||
        (arabicNumber != null && (arabicNumber is! int || arabicNumber < 1)) ||
        (rawReference != null && rawReference is! Map<String, dynamic>) ||
        (rawGrades != null && rawGrades is! List)) {
      throw FormatException('hadith entry incomplete: $id');
    }
    final reference = rawReference as Map<String, dynamic>?;
    final referenceBook = reference?['book'];
    final referenceHadith = reference?['hadith'];
    if (reference != null &&
        (referenceBook is! int ||
            referenceBook < 1 ||
            referenceHadith is! int ||
            referenceHadith < 1)) {
      throw FormatException('hadith $id has incomplete source reference');
    }
    return Hadith(
      id: id,
      number: number,
      text: text,
      categoryId: categoryId,
      categoryTitle: categoryTitle,
      arabicNumber: arabicNumber as int?,
      grades: [
        for (final grade in (rawGrades as List? ?? const []))
          if (grade is Map<String, dynamic>)
            HadithGrade.fromJson(grade)
          else
            throw FormatException('hadith $id grade is not an object'),
      ],
      referenceBook: referenceBook as int?,
      referenceHadith: referenceHadith as int?,
    );
  }

  static HadithData? _cached;

  /// تحميل جارٍ يُشارَك بين النداءات المتزامنة: بدونه كل نداء
  /// قبل اكتمال الأول يحلّل الـasset نسخةً إضافية بذاكرة عابرة
  /// مضاعفة. و[_generation] يرتفع عند الإخلاء حتى لا يعيد
  /// تحميلٌ بدأ قبله ملءَ الكاش بعد ضغط الذاكرة.
  static Future<HadithData>? _loading;
  static var _generation = 0;

  /// يُحلَّل مرة واحدة ويُخزَّن: إعادة فتح الشاشة أو بناء فهرس
  /// البحث لا تعيد قراءة الـasset وتحليله.
  static Future<HadithData> load() {
    if (_cached != null) return Future.value(_cached);
    final loading = _loading;
    if (loading != null) return loading;
    final future = _load(_generation);
    _loading = future;
    future.then((_) => _forget(future), onError: (_) => _forget(future));
    return future;
  }

  static void _forget(Future<HadithData> future) {
    if (identical(_loading, future)) _loading = null;
  }

  static Future<HadithData> _load(int generation) async {
    final raw = await rootBundle.loadString(hadithAssetPath);
    try {
      final data = parse(raw);
      if (generation == _generation) _cached = data;
      return data;
    } finally {
      // إخلاء النص الخام من كاش rootBundle؛ المحلَّل في _cached يكفي.
      rootBundle.evict(hadithAssetPath);
    }
  }

  /// إخلاء عند ضغط الذاكرة: يُسقط المرجع الثابت والنسخ
  /// المطبّعة لكل حديث (حتى لو صفحة مفتوحة تحتفظ بالبيانات)؛
  /// إعادة الفتح تعيد التحليل من الـasset.
  static void releaseCache() {
    _generation++;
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
    // الأرقام العربية المشرقية والفارسية إلى غربية، فيطابق بحث
    // «٢» رقم الحديث 2 ونصًا فيه «2» والعكس، كما في بقية البحث.
    if (rune >= 0x0660 && rune <= 0x0669) {
      buffer.writeCharCode(0x30 + rune - 0x0660);
      continue;
    }
    if (rune >= 0x06F0 && rune <= 0x06F9) {
      buffer.writeCharCode(0x30 + rune - 0x06F0);
      continue;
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
