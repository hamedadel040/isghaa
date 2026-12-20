import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'text_preview.dart';

// طبقة بيانات «المعرفة» المحلية: السيرة النبوية (ابن حبان)، قصص الأنبياء
// (ابن كثير)، أسماء الله الحسنى، وأدعية حصن المسلم — كلها من مصادر مفتوحة
// موثقة الترخيص، انظر assets/knowledge/SOURCE.md. كل شيء يعمل من الـasset
// المدمج، بلا شبكة، ولم يُكتب أي نص ديني يدويًا.
//
// القسم الذي يتعذّر له مصدر موثق يبقى في البيانات بحالة underReview مع
// سبب التعذّر، ويعرضه الويدجت كقسم «قيد المراجعة» بدل اختراع محتوى.

const knowledgeAssetPath = 'assets/knowledge/knowledge.json';

enum KnowledgeSectionStatus { available, underReview }

class KnowledgeItem {
  KnowledgeItem({
    required this.id,
    required this.title,
    required this.text,
    required this.sectionId,
    required this.sectionTitle,
    this.subtitle,
    this.note,
    this.reference,
  });

  final String id;
  final String title;

  /// النص الأساسي كما ورد في المصدر (باب كتاب، أو دعاء، أو معنى اسم).
  final String text;

  final String sectionId;
  final String sectionTitle;

  /// سطر ثانوي: اسم الكتاب/الجزء، أو عنوان الباب في المصدر، أو نقحرة الاسم.
  final String? subtitle;

  /// ملاحظة/معنى إضافي كما ورد في المصدر (مثل المعنى الإنجليزي للدعاء).
  final String? note;

  /// مرجع المصدر كما نُشر (رقم حصن المسلم، صفحة ويكي مصدر...).
  final String? reference;

  /// معاينة قصيرة للقوائم: أول جزء من النص دون قطع كلمة إن أمكن.
  String get preview {
    // أول 141 حرفًا مفلطحًا فقط: أبواب الكتب هنا بعشرات آلاف
    // الحروف، وفلطحتها كاملة في كل إعادة بناء قائمة إهدار.
    // إن عاد أكثر من 140 فالنص أطول من المعاينة حتمًا، وأول
    // 141 حرفًا هي كل ما يقرأه منطق القطع أدناه.
    final flat = flattenedPreviewPrefix(text, 140);
    if (flat.length <= 140) return flat;
    var cut = flat.lastIndexOf(' ', 140);
    if (cut <= 60) cut = 140;
    // لا قطع داخل زوج سوروجيت (حرف خارج BMP) فيفسد النص المعروض.
    final unit = flat.codeUnitAt(cut - 1);
    if (unit >= 0xD800 && unit <= 0xDBFF) cut--;
    return '${flat.substring(0, cut)}…';
  }

  String? _haystack;

  /// نص مطبّع للبحث، يُبنى مرة واحدة (أبواب الكتب الكلاسيكية طويلة).
  String get haystack => _haystack ??= normalizeKnowledgeText(
    [title, subtitle ?? '', text, note ?? '', reference ?? ''].join(' '),
  );

  /// إسقاط نص البحث المطبّع (نسخة ثانية من النص) عند ضغط
  /// الذاكرة؛ يُعاد بناؤه كسولًا عند البحث التالي.
  void releaseHaystack() => _haystack = null;
}

class KnowledgeSection {
  const KnowledgeSection({
    required this.id,
    required this.title,
    required this.status,
    required this.items,
    this.subtitle,
    this.note,
    this.attribution,
    this.unavailableReason,
  });

  final String id;
  final String title;
  final KnowledgeSectionStatus status;
  final List<KnowledgeItem> items;

  /// وصف قصير للمصدر/النطاق، مثل اسم الكتاب.
  final String? subtitle;

  /// تنبيه تحريري يعرض أعلى القسم (طبيعة النص، لغة الشرح...).
  final String? note;

  /// نص إسناد المصدر وترخيصه، يعرض في أسفل القسم.
  final String? attribution;

  /// سبب التعذّر عند غياب مصدر موثق (حالة underReview فقط).
  final String? unavailableReason;

  bool get isAvailable => status == KnowledgeSectionStatus.available;
}

class KnowledgeData {
  const KnowledgeData({required this.sections});

  final List<KnowledgeSection> sections;

  /// مداخل الأقسام المتاحة فقط: مدخل «قيد المراجعة» غير مراجع
  /// فلا يُحسب ولا يُسترجع بمعرفه، كما لا يُبحث ولا يُفهرس.
  int get totalCount => sections.fold(
    0,
    (sum, section) => sum + (section.isAvailable ? section.items.length : 0),
  );

  KnowledgeSection section(String id) => sections.firstWhere((s) => s.id == id);

  KnowledgeItem? byId(String id) {
    for (final section in sections) {
      if (!section.isAvailable) continue;
      for (final item in section.items) {
        if (item.id == id) return item;
      }
    }
    return null;
  }

  /// بحث نصي متسامح مع التشكيل واختلاف صور الحروف.
  ///
  /// الاستعلام الفارغ يعيد كل ما في النطاق. [sectionId] يحصر البحث في
  /// قسم واحد؛ وبدونه يبحث في كل الأقسام المتاحة. كل كلمات الاستعلام
  /// يجب أن تظهر (AND). أقسام «قيد المراجعة» لا تُبحث ولا تعيد نتائج.
  List<KnowledgeItem> search(String query, {String? sectionId}) {
    final List<KnowledgeItem> scope;
    if (sectionId == null) {
      scope = [
        for (final section in sections)
          if (section.isAvailable) ...section.items,
      ];
    } else {
      final matches = sections.where((s) => s.id == sectionId);
      if (matches.isEmpty || !matches.first.isAvailable) return const [];
      scope = matches.first.items;
    }
    final terms = normalizeKnowledgeText(query)
        .split(' ')
        .where((term) => term.isNotEmpty)
        .toSet()
        .toList();
    if (terms.isEmpty) {
      // استعلام فارغ فعلًا يعيد النطاق، أما تشكيل/تطويل وحده
      // فيُطبَّع إلى لا شيء: إرجاع كل المداخل «نتائج» له بحثًا
      // لم يطلب شيئًا يضلّل عدّاد النتائج وقائمة البحث.
      return query.trim().isEmpty ? List.of(scope) : const [];
    }
    // أول عشرين كلمة تمسح النطاق كله، وما بعدها يُتحقق منه على
    // المرشحين فقط: إهمال ما بعد العشرين كان يعيد نتائج لا
    // تحقق AND كاملًا، ومسح الكل بكل الكلمات مكلف بلا داعٍ.
    final head = terms.take(20).toList();
    final tail = terms.skip(20).toList();
    return [
      for (final item in scope)
        if (head.every(item.haystack.contains) &&
            tail.every(item.haystack.contains))
          item,
    ];
  }

  /// يحلّل ملف البيانات ويتحقق من سلامته كأخواته (حديث/تفسير/
  /// تجويد): معرفات فريدة، وقسم متاح لا يُعرض بلا مداخل ولا بلا
  /// إسناد مصدر، ومدخل متاح بلا عنوان/نص لا يمر. أي خلل يرمي
  /// [FormatException] فتظهر حالة خطأ التحميل بدل محتوى ناقص
  /// الإسناد أو معرف مكرر يخلط مدخلين في البحث والتنقل.
  static KnowledgeData parse(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('knowledge data is not an object');
    }
    final rawSections = decoded['sections'];
    if (rawSections is! List) {
      throw const FormatException('knowledge data missing sections');
    }
    String reqText(Map<String, dynamic> json, String key, String where) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('knowledge $where missing "$key"');
      }
      return value;
    }

    String? optText(Map<String, dynamic> json, String key, String where) {
      final value = json[key];
      if (value == null) return null;
      if (value is! String) {
        throw FormatException('knowledge $where "$key" is not text');
      }
      return value.trim().isEmpty ? null : value;
    }

    final sections = <KnowledgeSection>[];
    final sectionIds = <String>{};
    final itemIds = <String>{};
    for (final rawSection in rawSections) {
      if (rawSection is! Map<String, dynamic>) {
        throw const FormatException('knowledge section is not an object');
      }
      final section = rawSection;
      final id = reqText(section, 'id', 'section');
      final title = reqText(section, 'title', 'section $id');
      if (!sectionIds.add(id)) {
        throw FormatException('duplicate knowledge section id: $id');
      }
      // إغلاق آمن: لا يُتاح قسم إلا بحالة available صريحة؛
      // أي قيمة أخرى (قيد مراجعة أو خطأ بيانات) تبقيه محجوبًا
      // عن العرض والبحث بدل تسريب محتوى غير مراجع.
      final status = section['status'] == 'available'
          ? KnowledgeSectionStatus.available
          : KnowledgeSectionStatus.underReview;
      final rawItems = section['items'];
      if (rawItems != null && rawItems is! List) {
        throw FormatException('knowledge section $id items is not a list');
      }
      final items = <KnowledgeItem>[];
      for (final rawItem in (rawItems as List? ?? const [])) {
        if (rawItem is! Map<String, dynamic>) {
          throw FormatException('knowledge item in $id is not an object');
        }
        final item = KnowledgeItem(
          id: reqText(rawItem, 'id', 'item in $id'),
          title: reqText(rawItem, 'title', 'item in $id'),
          text: reqText(rawItem, 'text', 'item in $id'),
          sectionId: id,
          sectionTitle: title,
          subtitle: optText(rawItem, 'subtitle', 'item in $id'),
          note: optText(rawItem, 'note', 'item in $id'),
          reference: optText(rawItem, 'reference', 'item in $id'),
        );
        if (!itemIds.add(item.id)) {
          throw FormatException('duplicate knowledge item id: ${item.id}');
        }
        items.add(item);
      }
      final attribution = optText(section, 'attribution', 'section $id');
      if (status == KnowledgeSectionStatus.available) {
        if (items.isEmpty) {
          throw FormatException('available knowledge section $id is empty');
        }
        if (attribution == null) {
          throw FormatException(
            'available knowledge section $id missing attribution',
          );
        }
      }
      sections.add(
        KnowledgeSection(
          id: id,
          title: title,
          status: status,
          subtitle: optText(section, 'subtitle', 'section $id'),
          note: optText(section, 'note', 'section $id'),
          attribution: attribution,
          unavailableReason: optText(
            section,
            'unavailableReason',
            'section $id',
          ),
          items: items,
        ),
      );
    }
    return KnowledgeData(sections: sections);
  }

  static KnowledgeData? _cached;

  /// تحميل جارٍ يُشارَك بين النداءات المتزامنة: بدونه كل نداء
  /// قبل اكتمال الأول يحلّل 2.35MB نسخةً إضافية بذاكرة عابرة
  /// مضاعفة. و[_generation] يرتفع عند الإخلاء حتى لا يعيد
  /// تحميلٌ بدأ قبله ملءَ الكاش بعد ضغط الذاكرة.
  static Future<KnowledgeData>? _loading;
  static var _generation = 0;

  /// يُحلَّل مرة واحدة ويُخزَّن: إعادة فتح الشاشة أو بناء فهرس
  /// البحث لا تعيد قراءة الـasset وتحليله.
  static Future<KnowledgeData> load() {
    if (_cached != null) return Future.value(_cached);
    final loading = _loading;
    if (loading != null) return loading;
    final future = _load(_generation);
    _loading = future;
    future.then((_) => _forget(future), onError: (_) => _forget(future));
    return future;
  }

  static void _forget(Future<KnowledgeData> future) {
    if (identical(_loading, future)) _loading = null;
  }

  static Future<KnowledgeData> _load(int generation) async {
    final raw = await rootBundle.loadString(knowledgeAssetPath);
    try {
      final data = parse(raw);
      if (generation == _generation) _cached = data;
      return data;
    } finally {
      // إخلاء النص الخام من كاش rootBundle؛ المحلَّل في _cached يكفي.
      rootBundle.evict(knowledgeAssetPath);
    }
  }

  /// إخلاء عند ضغط الذاكرة: يُسقط المرجع الثابت ونصوص البحث
  /// المطبّعة لكل مدخل (حتى لو صفحة مفتوحة تحتفظ بالبيانات)؛
  /// إعادة الفتح تعيد التحليل من الـasset.
  static void releaseCache() {
    _generation++;
    final cached = _cached;
    if (cached != null) {
      for (final section in cached.sections) {
        for (final item in section.items) {
          item.releaseHaystack();
        }
      }
    }
    _cached = null;
  }
}

/// تطبيع للبحث: حذف التشكيل والتطويل، توحيد صور الألف والياء والتاء
/// المربوطة والهمزات، وخفض حروف اللاتينية، وطيّ المسافات.
String normalizeKnowledgeText(String input) {
  // طيّ المسافات داخل الحلقة نفسها (مسافة معلّقة تُكتب فقط إن
  // تبعها حرف) بدل نسخة ثانية كاملة بـRegExp ثم trim: نصوص
  // المعرفة مجتمعة فوق مليون حرف وتُطبَّع لبناء نصوص البحث.
  // التكافؤ مع الصورة القديمة
  // `buffer.toString().toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim()`
  // مثبّت في الاختبارات على البيانات الحقيقية وحالات حدّية:
  // لا حرف يتحول بالخفض إلى مسافة أو العكس، وطيّ المسافات قبل
  // الخفض لا يغيّر سياق سيغما الأخيرة (تبقى مسافة واحدة فاصلة).
  // الحلقة على وحدات الترميز لا runes: كل الحذف والتوحيد في
  // BMP، وأزواج السوروجيت تمر كما هي فيخرج النص نفسه.
  final buffer = StringBuffer();
  var pendingSpace = false;
  for (var i = 0; i < input.length; i++) {
    final rune = input.codeUnitAt(i);
    // التشكيل (فتحة..سكون، شدة) والألف الخنجرية والتطويل وعلامات
    // الوقف القرآنية الصغيرة، حتى يطابق البحث النص المشكول.
    if ((rune >= 0x064B && rune <= 0x065F) ||
        rune == 0x0670 ||
        rune == 0x0640 ||
        (rune >= 0x0610 && rune <= 0x061A) ||
        (rune >= 0x06D6 && rune <= 0x06DC) ||
        (rune >= 0x06DF && rune <= 0x06E4) ||
        rune == 0x06E7 ||
        rune == 0x06E8 ||
        (rune >= 0x06EA && rune <= 0x06ED)) {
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
    // «١٢» نصًا فيه «12» والعكس.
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
  return buffer.toString().toLowerCase();
}
