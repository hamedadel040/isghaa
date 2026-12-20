import 'dart:collection';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'quran_data.dart' show hafsAyahCounts;
import 'safe_prefs.dart';

import 'i18n.dart';

// دروس التجويد المحلية لتطبيق «إصغاء» (رواية حفص).
//
// الشرح صياغة تعليمية مختصرة مستندة إلى متن تحفة الأطفال للجمزوري
// والمقدمة الجزرية لابن الجزري (ملك عام)، وأمثلة الآيات مراجع فقط
// (سورة/آية/موضع تركيز) يُقرأ نصها من بيانات المصحف المحلية
// assets/quran/quran.json — انظر assets/tajweed/SOURCE.md.
// كل شيء يعمل من الـasset المدمج، بلا شبكة.

const tajweedAssetPath = 'assets/tajweed/tajweed.json';

/// مستويات الدروس الثلاثة.
enum TajweedLevel {
  beginner('beginner', 'مبتدئ'),
  intermediate('intermediate', 'متوسط'),
  advanced('advanced', 'متقدم');

  const TajweedLevel(this.code, this.labelAr);

  final String code;
  final String labelAr;

  String labelFor(AppLanguage language) => labelAr.tr(language);

  static TajweedLevel fromCode(String code) => values.firstWhere(
    (level) => level.code == code,
    orElse: () => throw FormatException('مستوى تجويد غير معروف: $code'),
  );
}

/// نوع خطأ تسميع يربط الدرس والتمرين بأخطاء نموذج التصحيح لاحقًا.
///
/// [code] هو المعرف الثابت الذي تُحفظ به البيانات ويُتوقع أن يرسله
/// الباك إند في حقل `type` بتقرير الأخطاء (انظر RecitationErrorReport
/// في analysis_client.dart)؛ و[lessonId] هو الدرس الذي يعالج هذا الخطأ،
/// فيمكن توجيه المستخدم من خطأ في التسميع إلى الدرس المناسب مباشرة.
enum TajweedErrorType {
  nunIzhar('nun_izhar', 'الإظهار الحلقي', 'nun-izhar-idgham'),
  nunIdghamGhunnah('nun_idgham_ghunnah', 'الإدغام بغنة', 'nun-izhar-idgham'),
  nunIdghamNoGhunnah(
    'nun_idgham_no_ghunnah',
    'الإدغام بغير غنة',
    'nun-izhar-idgham',
  ),
  nunIqlab('nun_iqlab', 'الإقلاب', 'nun-iqlab-ikhfa'),
  nunIkhfa('nun_ikhfa', 'الإخفاء الحقيقي', 'nun-iqlab-ikhfa'),
  nunIzharMutlaq('nun_izhar_mutlaq', 'الإظهار المطلق', 'nun-iqlab-ikhfa'),
  meemIkhfaShafawi('meem_ikhfa_shafawi', 'الإخفاء الشفوي', 'meem-sakinah'),
  meemIdghamShafawi('meem_idgham_shafawi', 'الإدغام الشفوي', 'meem-sakinah'),
  meemIzharShafawi('meem_izhar_shafawi', 'الإظهار الشفوي', 'meem-sakinah'),
  maddTabii('madd_tabii', 'المد الطبيعي', 'madd-asli'),
  maddBadal('madd_badal', 'مد البدل', 'madd-asli'),
  maddIwad('madd_iwad', 'مد العوض', 'madd-asli'),
  maddMuttasil('madd_muttasil', 'المد المتصل', 'madd-muttasil-munfasil'),
  maddMunfasil('madd_munfasil', 'المد المنفصل', 'madd-muttasil-munfasil'),
  maddLazim('madd_lazim', 'المد اللازم', 'madd-lazim-arid-leen'),
  maddArid('madd_arid', 'المد العارض للسكون', 'madd-lazim-arid-leen'),
  maddLeen('madd_leen', 'مد اللين', 'madd-lazim-arid-leen'),
  makhraj('makhraj', 'مخارج الحروف', 'makharij'),
  sifat('sifat', 'صفات الحروف', 'sifat-1'),
  tafkhimTarqiq('tafkhim_tarqiq', 'التفخيم والترقيق', 'sifat-2'),
  waqf('waqf', 'الوقف', 'waqf-types'),
  ibtida('ibtida', 'الابتداء', 'waqf-how'),
  ghunnah('ghunnah', 'الغنة', 'ghunnah-idgham'),
  idghamMithlayn('idgham_mithlayn', 'إدغام المثلين', 'ghunnah-idgham'),
  idghamMutajanisayn(
    'idgham_mutajanisayn',
    'إدغام المتجانسين',
    'ghunnah-idgham',
  ),
  idghamMutaqaribayn(
    'idgham_mutaqaribayn',
    'إدغام المتقاربين',
    'ghunnah-idgham',
  );

  const TajweedErrorType(this.code, this.labelAr, this.lessonId);

  final String code;
  final String labelAr;

  String labelFor(AppLanguage language) => labelAr.tr(language);

  /// الدرس الأساسي الذي يعالج هذا النوع من الأخطاء.
  final String lessonId;

  static TajweedErrorType? fromCode(String code) {
    for (final type in values) {
      if (type.code == code) return type;
    }
    return null;
  }
}

/// مرجع مثال قرآني: لا يحمل نص الآية، بل موضعه وموضع التركيز فيه.
/// نص الآية يُقرأ من QuranData المحلية وقت العرض.
class TajweedExample {
  const TajweedExample({
    required this.surah,
    required this.ayah,
    required this.focus,
    required this.note,
  });

  final int surah; // 1-114
  final int ayah; // 1-based داخل السورة

  /// موضع الحكم داخل الآية، كما هو حرفيًا في نص المصحف المحلي.
  final String focus;

  /// شرح موجز لموضع الحكم في هذا المثال.
  final String note;

  factory TajweedExample.fromJson(Map<String, dynamic> json) {
    final surah = json['surah'];
    final ayah = json['ayah'];
    final focus = json['focus'];
    final note = json['note'];
    // حدّ الآية الأعلى بعدّ حفص نفسه: بطاقة المثال تفهرس
    // verses[ayah - 1] مباشرة، فمرجع خارج السورة انهيار عند
    // العرض لا عند التحليل إن مرّ من هنا.
    if (surah is! int ||
        surah < 1 ||
        surah > 114 ||
        ayah is! int ||
        ayah < 1 ||
        ayah > hafsAyahCounts[surah - 1] ||
        focus is! String ||
        focus.trim().isEmpty ||
        note is! String ||
        note.trim().isEmpty) {
      throw FormatException('tajweed example incomplete: $surah:$ayah');
    }
    return TajweedExample(surah: surah, ayah: ayah, focus: focus, note: note);
  }
}

/// قسم شرح داخل الدرس (قاعدة واحدة غالبًا).
class TajweedSection {
  const TajweedSection({
    required this.title,
    required this.body,
    this.letters,
    this.examples = const [],
  });

  final String title;
  final String body;

  /// حروف الحكم إن وجدت، مثل «ي ن م و».
  final String? letters;
  final List<TajweedExample> examples;

  factory TajweedSection.fromJson(Map<String, dynamic> json) {
    final title = json['title'];
    final body = json['body'];
    final letters = json['letters'];
    if (title is! String ||
        title.trim().isEmpty ||
        body is! String ||
        body.trim().isEmpty ||
        (letters != null && (letters is! String || letters.trim().isEmpty))) {
      throw FormatException('tajweed section incomplete: $title');
    }
    final rawExamples = json['examples'];
    if (rawExamples != null && rawExamples is! List) {
      throw FormatException('tajweed section examples not a list: $title');
    }
    return TajweedSection(
      title: title,
      body: body,
      letters: letters as String?,
      examples: [
        for (final example in rawExamples as List? ?? const [])
          if (example is Map<String, dynamic>)
            TajweedExample.fromJson(example)
          else
            throw FormatException('tajweed example is not an object: $title'),
      ],
    );
  }
}

/// نوع التمرين التفاعلي.
enum TajweedExerciseKind {
  /// اختيار الحكم في مثال (إظهار/إدغام/إخفاء...).
  identifyRule('identifyRule'),

  /// تمييز نوع المد في مثال.
  maddType('maddType');

  const TajweedExerciseKind(this.code);

  final String code;

  static TajweedExerciseKind fromCode(String code) => values.firstWhere(
    (kind) => kind.code == code,
    orElse: () => throw FormatException('نوع تمرين غير معروف: $code'),
  );
}

/// تمرين اختيار من متعدد بإجابة فورية، مرتبط بنوع خطأ تسميع.
class TajweedExercise {
  const TajweedExercise({
    required this.id,
    required this.kind,
    required this.question,
    required this.surah,
    required this.ayah,
    required this.focus,
    required this.choices,
    required this.correctIndex,
    required this.explanation,
    required this.errorType,
  });

  final String id;
  final TajweedExerciseKind kind;
  final String question;
  final int surah;
  final int ayah;

  /// موضع الحكم داخل الآية، كما هو حرفيًا في نص المصحف المحلي.
  final String focus;
  final List<String> choices;
  final int correctIndex;

  /// تعليل الإجابة الصحيحة، يظهر فور الاختيار.
  final String explanation;
  final TajweedErrorType errorType;

  bool isCorrect(int choiceIndex) => choiceIndex == correctIndex;

  factory TajweedExercise.fromJson(Map<String, dynamic> json) {
    // أنواع شاذة ترمي FormatException كعقد التحليل كله، لا
    // TypeError من cast قبل أي فحص.
    final rawErrorType = json['errorType'];
    final errorType = rawErrorType is String
        ? TajweedErrorType.fromCode(rawErrorType)
        : null;
    if (errorType == null) {
      throw FormatException('نوع خطأ غير معروف: ${json['errorType']}');
    }
    final rawChoices = json['choices'];
    final choices = rawChoices is List
        ? [
            for (final choice in rawChoices)
              if (choice is String)
                choice
              else
                throw FormatException('تمرين غير صالح: ${json['id']}'),
          ]
        : const <String>[];
    final correctIndex = json['correctIndex'];
    final id = json['id'];
    final question = json['question'];
    final surah = json['surah'];
    final ayah = json['ayah'];
    final focus = json['focus'];
    final explanation = json['explanation'];
    final rawKind = json['kind'];
    // خيار مكرر أو فارغ يجعل «الإجابة الصحيحة» ملتبسة، ومرجع
    // خارج المصحف (سورة أو آية بعدّ حفص) يكسر العرض؛ الكل
    // يُرفض عند التحليل.
    if (choices.length < 2 ||
        choices.toSet().length != choices.length ||
        choices.any((choice) => choice.trim().isEmpty) ||
        correctIndex is! int ||
        correctIndex < 0 ||
        correctIndex >= choices.length ||
        id is! String ||
        id.trim().isEmpty ||
        question is! String ||
        question.trim().isEmpty ||
        surah is! int ||
        surah < 1 ||
        surah > 114 ||
        ayah is! int ||
        ayah < 1 ||
        ayah > hafsAyahCounts[surah - 1] ||
        focus is! String ||
        focus.trim().isEmpty ||
        explanation is! String ||
        explanation.trim().isEmpty ||
        rawKind is! String) {
      throw FormatException('تمرين غير صالح: ${json['id']}');
    }
    return TajweedExercise(
      id: id,
      kind: TajweedExerciseKind.fromCode(rawKind),
      question: question,
      surah: surah,
      ayah: ayah,
      focus: focus,
      choices: choices,
      correctIndex: correctIndex,
      explanation: explanation,
      errorType: errorType,
    );
  }
}

/// درس تجويد واحد بمستواه وأقسامه وتمارينه وأنواع الأخطاء التي يعالجها.
class TajweedLesson {
  const TajweedLesson({
    required this.id,
    required this.level,
    required this.title,
    required this.summary,
    required this.minutes,
    required this.errorTypes,
    required this.sections,
    required this.exercises,
  });

  final String id;
  final TajweedLevel level;
  final String title;
  final String summary;

  /// زمن تقديري لدراسة الدرس بالدقائق.
  final int minutes;

  /// أنواع أخطاء التسميع التي يعالجها هذا الدرس.
  final List<TajweedErrorType> errorTypes;
  final List<TajweedSection> sections;
  final List<TajweedExercise> exercises;

  factory TajweedLesson.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final title = json['title'];
    final summary = json['summary'];
    final minutes = json['minutes'];
    // قوائم/عناصر بأنواع شاذة: FormatException لا TypeError.
    List<dynamic> rawList(String key) {
      final value = json[key];
      if (value is! List) {
        throw FormatException('درس تجويد غير مكتمل: $id ($key)');
      }
      return value;
    }

    final errorTypes = [
      for (final code in rawList('errorTypes'))
        if (code is String)
          TajweedErrorType.fromCode(code) ??
              (throw FormatException('نوع خطأ غير معروف: $code'))
        else
          throw FormatException('نوع خطأ غير معروف: $code'),
    ];
    final sections = [
      for (final section in rawList('sections'))
        if (section is Map<String, dynamic>)
          TajweedSection.fromJson(section)
        else
          throw FormatException('درس تجويد غير مكتمل: $id (sections)'),
    ];
    final exercises = [
      for (final exercise in rawList('exercises'))
        if (exercise is Map<String, dynamic>)
          TajweedExercise.fromJson(exercise)
        else
          throw FormatException('درس تجويد غير مكتمل: $id (exercises)'),
    ];
    final rawLevel = json['level'];
    // درس بلا أقسام أو بلا تمارين يكسر جلسة التمارين في
    // الإصدار (الـassert للتصحيح فقط)، وتمرين يعالج نوع خطأ
    // خارج درسه يضلّل ربط أخطاء التسميع بالدروس.
    if (id is! String ||
        id.trim().isEmpty ||
        title is! String ||
        title.trim().isEmpty ||
        summary is! String ||
        summary.trim().isEmpty ||
        minutes is! int ||
        minutes < 1 ||
        minutes > 240 ||
        errorTypes.isEmpty ||
        errorTypes.toSet().length != errorTypes.length ||
        sections.isEmpty ||
        exercises.isEmpty ||
        rawLevel is! String ||
        exercises.any((exercise) => !errorTypes.contains(exercise.errorType))) {
      throw FormatException('درس تجويد غير مكتمل: $id');
    }
    return TajweedLesson(
      id: id,
      level: TajweedLevel.fromCode(rawLevel),
      title: title,
      summary: summary,
      minutes: minutes,
      errorTypes: errorTypes,
      sections: sections,
      exercises: exercises,
    );
  }
}

/// بيانات الدروس كلها كما في الـasset المحلي.
class TajweedData {
  const TajweedData({
    required this.lessons,
    required this.attribution,
    this.version = 1,
  });

  final List<TajweedLesson> lessons;

  /// نص إسناد المصدر لعرضه في الدرس أو شاشة «حول». إلزامي:
  /// شرح من إعداد التطبيق بلا نسبة لمتنيه لا يُعرض.
  final String attribution;

  /// إصدار صيغة ملف البيانات كما في الـasset.
  final int version;

  List<TajweedLesson> lessonsOf(TajweedLevel level) => [
    for (final lesson in lessons)
      if (lesson.level == level) lesson,
  ];

  TajweedLesson? lessonById(String id) {
    for (final lesson in lessons) {
      if (lesson.id == id) return lesson;
    }
    return null;
  }

  /// الدرس الذي يعالج نوع خطأ تسميع، أو null إن كان النوع غير معروف.
  ///
  /// نقطة الربط مع نموذج التصحيح: مرّر كود الخطأ القادم من تقرير
  /// التسميع (حقل `type`) ليُوجَّه المستخدم إلى الدرس المناسب.
  TajweedLesson? lessonForErrorCode(String code) {
    final type = TajweedErrorType.fromCode(code);
    return type == null ? null : lessonById(type.lessonId);
  }

  /// كل الدروس التي تعالج نوع الخطأ (الأساسي أولًا إن تعددت).
  List<TajweedLesson> lessonsForErrorType(TajweedErrorType type) {
    final result = [
      for (final lesson in lessons)
        if (lesson.errorTypes.contains(type)) lesson,
    ];
    result.sort((a, b) {
      final aPrimary = a.id == type.lessonId;
      final bPrimary = b.id == type.lessonId;
      if (aPrimary == bPrimary) return 0;
      return aPrimary ? -1 : 1;
    });
    return result;
  }

  /// يحلّل ملف البيانات ويتحقق من الإسناد والإصدار وفرادة
  /// معرفات الدروس والتمارين (المعرفات مفاتيح تقدم وبحث
  /// وربط أخطاء؛ تكرارها يخلط درسين صامتًا).
  static TajweedData parse(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('tajweed data is not an object');
    }
    final json = decoded;
    final attribution = json['attribution'];
    if (attribution is! String || attribution.trim().isEmpty) {
      throw const FormatException('tajweed data missing attribution');
    }
    final version = json['version'];
    if (version is! int || version != 1) {
      throw FormatException('unsupported tajweed data version: $version');
    }
    final rawLessons = json['lessons'];
    if (rawLessons is! List || rawLessons.isEmpty) {
      throw const FormatException('tajweed data has no lessons');
    }
    final lessons = [
      for (final lesson in rawLessons)
        if (lesson is Map<String, dynamic>)
          TajweedLesson.fromJson(lesson)
        else
          throw const FormatException('tajweed lesson is not an object'),
    ];
    final lessonIds = <String>{};
    final exerciseIds = <String>{};
    for (final lesson in lessons) {
      if (!lessonIds.add(lesson.id)) {
        throw FormatException('duplicate tajweed lesson id: ${lesson.id}');
      }
      for (final exercise in lesson.exercises) {
        if (!exerciseIds.add(exercise.id)) {
          throw FormatException(
            'duplicate tajweed exercise id: ${exercise.id}',
          );
        }
      }
    }
    // ربط أخطاء التسميع بالدروس عقدٌ لا تلميح: كل نوع خطأ معروف
    // يجب أن يوجد درسه الأساسي في البيانات وأن يعلن الدرس نفسه
    // معالجة النوع، وإلا فتح زر «الدرس» من تقرير خطأ قائمةً عامة
    // صامتًا بدل الدرس المقصود.
    for (final type in TajweedErrorType.values) {
      TajweedLesson? primary;
      for (final lesson in lessons) {
        if (lesson.id == type.lessonId) primary = lesson;
      }
      if (primary == null || !primary.errorTypes.contains(type)) {
        throw FormatException(
          'tajweed error ${type.code} has no primary lesson '
          '${type.lessonId} treating it',
        );
      }
    }
    return TajweedData(
      lessons: lessons,
      attribution: attribution,
      version: version,
    );
  }

  static TajweedData? _cached;

  /// تحميل جارٍ يُشارَك بين النداءات المتزامنة: بدونه كل نداء
  /// قبل اكتمال الأول يحلّل الـasset نسخةً إضافية بذاكرة عابرة
  /// مضاعفة. و[_generation] يرتفع عند الإخلاء حتى لا يعيد
  /// تحميلٌ بدأ قبله ملءَ الكاش بعد ضغط الذاكرة.
  static Future<TajweedData>? _loading;
  static var _generation = 0;

  /// يُحلَّل مرة واحدة ويُخزَّن: إعادة فتح الشاشة أو بناء فهرس
  /// البحث لا تعيد قراءة الـasset وتحليله.
  static Future<TajweedData> load() {
    if (_cached != null) return Future.value(_cached);
    final loading = _loading;
    if (loading != null) return loading;
    final future = _load(_generation);
    _loading = future;
    future.then((_) => _forget(future), onError: (_) => _forget(future));
    return future;
  }

  static void _forget(Future<TajweedData> future) {
    if (identical(_loading, future)) _loading = null;
  }

  static Future<TajweedData> _load(int generation) async {
    final raw = await rootBundle.loadString(tajweedAssetPath);
    try {
      final data = parse(raw);
      if (generation == _generation) _cached = data;
      return data;
    } finally {
      // إخلاء النص الخام من كاش rootBundle؛ المحلَّل في _cached يكفي.
      rootBundle.evict(tajweedAssetPath);
    }
  }

  /// إخلاء عند ضغط الذاكرة: البيانات قابلة لإعادة التحليل من
  /// الـasset، والصفحة المفتوحة تحتفظ بمرجعها فلا تتأثر.
  static void releaseCache() {
    _generation++;
    _cached = null;
  }
}

/// تقدم درس واحد: هل أُتمّ، وأفضل نتيجة تمارين وصل إليها المستخدم.
class TajweedLessonProgress {
  const TajweedLessonProgress({
    this.completed = false,
    this.bestCorrect = 0,
    this.bestTotal = 0,
    this.attempts = 0,
  });

  final bool completed;

  /// أفضل عدد إجابات صحيحة في محاولة واحدة، من [bestTotal] تمرينًا.
  final int bestCorrect;
  final int bestTotal;

  /// عدد محاولات التمارين المنتهية.
  final int attempts;

  double get bestFraction => bestTotal == 0 ? 0 : bestCorrect / bestTotal;

  Map<String, dynamic> toJson() => {
    'completed': completed,
    'bestCorrect': bestCorrect,
    'bestTotal': bestTotal,
    'attempts': attempts,
  };

  static TajweedLessonProgress? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final bestCorrect = json['bestCorrect'];
    final bestTotal = json['bestTotal'];
    final attempts = json['attempts'];
    if (bestCorrect is! int ||
        bestTotal is! int ||
        attempts is! int ||
        bestCorrect < 0 ||
        bestTotal < 0 ||
        bestCorrect > bestTotal ||
        bestTotal > 10000 ||
        attempts < 0 ||
        attempts > 100000) {
      return null;
    }
    final completed = json['completed'] == true;
    // تركيبات مستحيلة من recordAttempt: إتمام بلا محاولة، أو
    // نتيجة بلا محاولة، أو محاولة بلا نتيجة — سجل مصنع يضخّم
    // «أتممت كذا من كذا» بلا تمرين واحد.
    if ((completed && attempts == 0) ||
        (bestTotal > 0 && attempts == 0) ||
        (attempts > 0 && (bestTotal == 0 || !completed))) {
      return null;
    }
    return TajweedLessonProgress(
      completed: completed,
      bestCorrect: bestCorrect,
      bestTotal: bestTotal,
      attempts: attempts,
    );
  }
}

/// تقدم المستخدم في دروس التجويد كلها، قابل للحفظ محليًا.
class TajweedProgress {
  TajweedProgress([Map<String, TajweedLessonProgress>? lessons])
    // نسخة دفاعية مصفّاة بحدود الاستعادة نفسها: خريطة المتصل
    // كانت تُحتفظ بمرجعها فيعدّلها من الخارج بعد البناء، ومدخل
    // مستحيل (إتمام بلا محاولة/محاولات فوق السقف) كان يُحفظ ثم
    // يسقط عند إعادة التحميل فيضيع الدرس صامتًا.
    : _lessons = {
        for (final entry in (lessons ?? const {}).entries)
          if (entry.key.isNotEmpty &&
              entry.key.length <= 128 &&
              TajweedLessonProgress.fromJson(entry.value.toJson()) != null)
            entry.key: entry.value,
      };

  final Map<String, TajweedLessonProgress> _lessons;

  /// عرض غير قابل للتعديل؛ التسجيل عبر [recordAttempt] فقط.
  Map<String, TajweedLessonProgress> get lessons =>
      UnmodifiableMapView(_lessons);

  TajweedLessonProgress of(String lessonId) =>
      lessons[lessonId] ?? const TajweedLessonProgress();

  bool isCompleted(String lessonId) => of(lessonId).completed;

  int completedCount(TajweedData data) =>
      data.lessons.where((lesson) => isCompleted(lesson.id)).length;

  double completedFraction(TajweedData data) =>
      data.lessons.isEmpty ? 0 : completedCount(data) / data.lessons.length;

  /// يسجل نتيجة محاولة تمارين منتهية ويحدّث أفضل نتيجة.
  /// إتمام الدرس يكون بإنهاء تمارينه كلها مرة واحدة على الأقل.
  void recordAttempt(String lessonId, int correct, int total) {
    // نتيجة مستحيلة (صحيحة أكثر من الكل أو سالبة) لا تُسجَّل
    // أصلًا: حفظها كان ينتج تقدمًا يرفضه fromJson عند إعادة
    // التحميل فيضيع الدرس كله صامتًا.
    // ونفس حدود fromJson/decode للمعرّف والمجموع: خارجها كانت
    // المحاولة تُحفظ في الذاكرة ثم تسقط عند إعادة التحميل،
    // وضرب مقارنة «الأفضل» أدناه قد يفيض بأعداد ضخمة.
    if (lessonId.isEmpty ||
        lessonId.length > 128 ||
        total <= 0 ||
        total > 10000 ||
        correct < 0 ||
        correct > total) {
      return;
    }
    final previous = of(lessonId);
    // «الأفضل» بنسبة الإجابة لا بعددها الخام: عدد التمارين قد
    // يتغير بين إصدارات البيانات، فـ6/20 ليست أفضل من 5/5
    // لمجرد أن 6 أكبر من 5. المقارنة بضرب تبادلي بلا كسور،
    // وعند تساوي النسبة يفوز المجموع الأكبر (دليل أوسع).
    final isBest =
        previous.bestTotal == 0 ||
        correct * previous.bestTotal > previous.bestCorrect * total ||
        (correct * previous.bestTotal == previous.bestCorrect * total &&
            total >= previous.bestTotal);
    _lessons[lessonId] = TajweedLessonProgress(
      completed: true,
      bestCorrect: isBest ? correct : previous.bestCorrect,
      bestTotal: isBest ? total : previous.bestTotal,
      // سقف الحفظ نفسه في fromJson: محاولة بعد 100000 كانت
      // تُحفظ 100001 فيرفضها فكّ الترميز عند الفتح التالي
      // ويضيع إتمام الدرس وأفضل نتيجته صامتًا.
      attempts: previous.attempts >= 100000 ? 100000 : previous.attempts + 1,
    );
  }

  String encode() => jsonEncode({
    'v': 1,
    'lessons': {
      for (final entry in lessons.entries) entry.key: entry.value.toJson(),
    },
  });

  static TajweedProgress decode(String? raw) {
    if (raw == null || raw.isEmpty) return TajweedProgress();
    try {
      final decoded = jsonDecode(raw);
      // إصدار غير معروف لا يُقرأ كأنه الحالي، كبقية المخازن
      // الصارمة: شكل مستقبلي مختلف كان يُنقَذ جزئيًا بصمت.
      if (decoded is! Map<String, dynamic> || decoded['v'] != 1) {
        return TajweedProgress();
      }
      final lessons = decoded['lessons'];
      if (lessons is! Map<String, dynamic>) return TajweedProgress();
      // معرّفات دروس قصيرة وعدد محصور؛ التالف يُسقَط وحده.
      final out = <String, TajweedLessonProgress>{};
      var scanned = 0;
      for (final entry in lessons.entries) {
        if (++scanned > 4000 || out.length >= 1000) break;
        if (entry.key.isEmpty || entry.key.length > 128) continue;
        final value = TajweedLessonProgress.fromJson(entry.value);
        if (value != null) out[entry.key] = value;
      }
      return TajweedProgress(out);
    } catch (_) {
      // بيانات محلية تالفة يجب ألا تمنع فتح الدروس.
      return TajweedProgress();
    }
  }
}

/// واجهة تخزين تقدم التجويد، قابلة للدمج مع تخزين التطبيق العام
/// (نفس نمط LocalStore في local_store.dart).
abstract interface class TajweedProgressStore {
  Future<TajweedProgress> load();
  Future<void> save(TajweedProgress progress);
}

/// تخزين دائم محلي عبر SharedPreferences، بلا حساب وبلا شبكة.
class SharedPrefsTajweedProgressStore implements TajweedProgressStore {
  static const _key = 'isghaa.tajweed_progress.v1';

  @override
  Future<TajweedProgress> load() async {
    final prefs = await SharedPreferences.getInstance();
    return TajweedProgress.decode(safePrefsString(prefs, _key));
  }

  @override
  Future<void> save(TajweedProgress progress) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key, progress.encode())) {
      throw StateError('tajweed progress save failed');
    }
  }
}

/// تخزين في الذاكرة للاختبارات والمعاينة.
class MemoryTajweedProgressStore implements TajweedProgressStore {
  MemoryTajweedProgressStore([TajweedProgress? initial])
    : _progress = initial ?? TajweedProgress();

  TajweedProgress _progress;
  int saveCount = 0;

  @override
  Future<TajweedProgress> load() async =>
      TajweedProgress.decode(_progress.encode());

  @override
  Future<void> save(TajweedProgress progress) async {
    saveCount++;
    _progress = TajweedProgress.decode(progress.encode());
  }
}

/// نتيجة الإجابة عن تمرين واحد داخل جلسة التمارين.
class TajweedAnswerResult {
  const TajweedAnswerResult({
    required this.exercise,
    required this.choiceIndex,
    required this.isCorrect,
  });

  final TajweedExercise exercise;
  final int choiceIndex;
  final bool isCorrect;
}

/// جلسة تمارين درس واحد: إجابة فورية لكل تمرين، ثم ملخص في النهاية.
///
/// لا يمكن تغيير إجابة بعد اختيارها، ولا الانتقال للتمرين التالي قبل
/// الإجابة عن الحالي، حتى تكون النتيجة صادقة.
class TajweedQuizSession {
  TajweedQuizSession(this.lesson) {
    // درس مبني يدويًا بلا تمارين أو بتمرين مستحيل (خيارات أقل
    // من اثنين/مكررة/فارغة أو مؤشر صواب خارجها) كان ينهار عند
    // current في الإصدار (الـassert للتصحيح فقط) أو يجعل
    // الصواب غير قابل للبلوغ؛ بيانات الـasset يرفضها التحليل
    // أصلًا، والرفض هنا صريح قبل بدء الجلسة كجلسة المسابقات.
    if (lesson.exercises.isEmpty) {
      throw ArgumentError.value(lesson.id, 'lesson', 'الدرس بلا تمارين');
    }
    for (final exercise in lesson.exercises) {
      if (exercise.choices.length < 2 ||
          exercise.choices.any((choice) => choice.trim().isEmpty) ||
          exercise.choices.toSet().length != exercise.choices.length ||
          exercise.correctIndex < 0 ||
          exercise.correctIndex >= exercise.choices.length) {
        throw ArgumentError.value(
          exercise.id,
          'lesson',
          'تمرين بخيارات/مؤشر صواب غير صالح',
        );
      }
    }
  }

  final TajweedLesson lesson;
  final List<TajweedAnswerResult> _results = [];
  int _index = 0;

  int get index => _index;
  int get total => lesson.exercises.length;
  TajweedExercise get current => lesson.exercises[_index];
  List<TajweedAnswerResult> get results => List.unmodifiable(_results);

  /// إجابة التمرين الحالي إن أُجيب عنه، وإلا null.
  TajweedAnswerResult? get currentResult =>
      _results.length > _index ? _results[_index] : null;

  bool get answeredCurrent => currentResult != null;
  bool get isLast => _index == total - 1;
  bool get finished => _results.length == total && isLast && answeredCurrent;

  int get correctCount => _results.where((r) => r.isCorrect).length;
  double get fraction => total == 0 ? 0 : correctCount / total;

  /// أنواع أخطاء التمارين التي أخطأ فيها المستخدم في هذه الجلسة،
  /// لربطها بدروسها أو بعرضها في ملخص النتيجة.
  List<TajweedErrorType> get missedErrorTypes => [
    for (final result in _results)
      if (!result.isCorrect) result.exercise.errorType,
  ];

  /// يجيب عن التمرين الحالي ويعيد النتيجة فورًا، أو null إن كان
  /// التمرين مجابًا عنه أصلًا أو الاختيار خارج النطاق.
  TajweedAnswerResult? answer(int choiceIndex) {
    if (answeredCurrent) return null;
    if (choiceIndex < 0 || choiceIndex >= current.choices.length) {
      return null;
    }
    final result = TajweedAnswerResult(
      exercise: current,
      choiceIndex: choiceIndex,
      isCorrect: current.isCorrect(choiceIndex),
    );
    _results.add(result);
    return result;
  }

  /// ينتقل للتمرين التالي؛ يعيد false إن لم يُجب عن الحالي أو انتهت
  /// التمارين.
  bool next() {
    if (!answeredCurrent || isLast) return false;
    _index++;
    return true;
  }

  void reset() {
    _results.clear();
    _index = 0;
  }
}
