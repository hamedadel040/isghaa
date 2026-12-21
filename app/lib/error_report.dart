// SPDX-License-Identifier: AGPL-3.0-or-later
// تقرير أخطاء تسميع غني لتطبيق «إصغاء»: يربط كل خطأ من تقرير التحليل
// (AnalysisReport في analysis_client.dart) بموضعه في كلمات الآية (نصها
// من QuranData المحلية) وبدرس التجويد المناسب من أكواد TajweedErrorType
// القائمة في tajweed.dart، ثم يعرضه بويدجت عربي RTL رحيم.
//
// لا محتوى ديني جديد هنا: أسماء الأحكام والدروس من أكواد المشروع
// القائمة، وشرح كل خطأ من رسالة الباك إند (message_ar) كما هي، ونص
// الآية من بيانات المصحف المحلية — لا يُكتب نص آية من الذاكرة أبدًا.
import 'package:material_ui/material_ui.dart';

import 'analysis_client.dart';
import 'mushaf_pages.dart' show quranFontFamily;
import 'quran_data.dart';
import 'tajweed.dart';
import 'i18n.dart';
import 'design_system.dart';

/// خطورة ملحوظة التسميع كما يرسلها النموذج (low|medium|high).
///
/// التسميات رحيمة عمدًا: الملحوظة دعوة للمراجعة بهدوء، لا حكم على
/// القارئ.
enum RecitationSeverity {
  low('ملحوظة خفيفة'),
  medium('تحتاج انتباهًا'),
  high('مهمة للمراجعة'),
  unknown('ملحوظة للمراجعة');

  const RecitationSeverity(this.labelAr);

  final String labelAr;

  String labelFor(AppLanguage language) => labelAr.tr(language);

  static RecitationSeverity parse(String value) =>
      switch (value.trim().toLowerCase()) {
        'low' => RecitationSeverity.low,
        'medium' => RecitationSeverity.medium,
        'high' => RecitationSeverity.high,
        _ => RecitationSeverity.unknown,
      };

  IconData get icon => switch (this) {
    RecitationSeverity.low => Icons.info_outline,
    RecitationSeverity.medium => Icons.flag_outlined,
    RecitationSeverity.high => Icons.priority_high,
    RecitationSeverity.unknown => Icons.info_outline,
  };
}

/// خطأ تسميع واحد بعد ربطه بموضعه في الآية وبدرس التجويد المناسب.
class LocatedRecitationError {
  const LocatedRecitationError({
    required this.source,
    required this.surah,
    required this.wordText,
    required this.locatedWordIndex,
  });

  /// الخطأ الخام كما جاء من الباك إند.
  final RecitationErrorReport source;

  /// رقم السورة التي سُمِّعت (التقرير الخام يحمل رقم الآية فقط).
  final int surah;

  /// نص الكلمة الواقع عليها الخطأ من بيانات المصحف المحلية، أو null
  /// إن لم يحدد الباك إند كلمة أو كان موضعها خارج كلمات الآية.
  final String? wordText;

  /// فهرس الكلمة (0-based) بعد التحقق أنه داخل كلمات الآية، وإلا null.
  final int? locatedWordIndex;

  int get ayah => source.ayah;

  /// كود الحكم الفعّال: كود درس التجويد من `tajweed_codes` إن
  /// أرسله الباك إند وكانت فئة `type` عامة (`tajweed` وحدها لا
  /// تربط درسًا)، وإلا `type` كما هو.
  String get code => source.effectiveCode;

  /// نوع الخطأ من أكواد التجويد القائمة، أو null لكود غير معروف بعد.
  TajweedErrorType? get type => TajweedErrorType.fromCode(code);

  /// اسم الحكم بالعربية من أكواد المشروع، أو تسمية عامة رحيمة لكود
  /// غير معروف — لا يُخترع اسم حكم.
  String get typeLabelAr => type?.labelAr ?? 'ملحوظة في التلاوة';

  String typeLabelFor(AppLanguage language) =>
      type?.labelFor(language) ?? 'ملحوظة في التلاوة'.tr(language);

  /// الدرس الذي يعالج هذا الخطأ (من TajweedErrorType.lessonId)،
  /// أو null إن كان الكود غير معروف.
  String? get lessonId => type?.lessonId;

  RecitationSeverity get severity => RecitationSeverity.parse(source.severity);

  /// شرح الخطأ: رسالة الباك إند كما هي، أو دعوة عامة للمراجعة إن
  /// خلت الرسالة — بلا شرح حكم من عندنا.
  String get explanationAr {
    final cleaned = _cleanServerText(source.messageAr, maxLength: 1000);
    return cleaned.isNotEmpty
        ? cleaned
        : 'راجع هذا الموضع بهدوء، واستمع إلى قراءة متقنة ثم أعد التسميع.';
  }

  /// [explanationAr] in [language]: the model's own English when the
  /// server sent one; unknown server Arabic passes through unchanged.
  String explanationFor(AppLanguage language) {
    if (language == AppLanguage.en) {
      final english = _cleanServerText(source.messageEn, maxLength: 1000);
      if (english.isNotEmpty) return english;
      final arabic = _cleanServerText(source.messageAr, maxLength: 1000);
      if (arabic.isNotEmpty) return arabic;
    }
    if (language == AppLanguage.id) {
      final indonesian = _cleanServerText(source.messageId, maxLength: 1000);
      if (indonesian.isNotEmpty) return indonesian;
      // No Indonesian model explanation exists yet: a known gettext
      // translation wins, otherwise the server text stays in its
      // source language rather than being machine-invented here.
      final arabic = _cleanServerText(source.messageAr, maxLength: 1000);
      if (arabic.isNotEmpty) {
        final translated = arabic.tr(language);
        return translated != arabic ? translated : arabic;
      }
    }
    return explanationAr.tr(language);
  }

  bool get isExperimental => source.isExperimental;

  /// فهرس الكلمة عبر النطاق المطلوب من العقد الموسع، إن أرسله.
  int? get wordIndexInRange => source.wordIndexInRange;

  /// هل أُبرزت كلمة بعينها في نص الآية لهذه الملحوظة؟
  bool get hasHighlightedWord => locatedWordIndex != null;

  /// وصف الموضع للعرض: «السورة ١، الآية ٢ — كلمة «…»» أو بلا كلمة
  /// إن لم يحدد التحليل موضعًا (لا يُدّعى موضع غير مؤكد).
  String get locationAr => locationFor(AppLanguage.ar);

  String locationFor(AppLanguage language) => wordText == null
      ? 'السورة {0}، الآية {1}'.trf(language, [
          language.digits(surah),
          language.digits(ayah),
        ])
      : 'السورة {0}، الآية {1} — كلمة «{2}»'.trf(language, [
          language.digits(surah),
          language.digits(ayah),
          wordText,
        ]);
}

/// كلمة واحدة من الآية وما عليها من ملحوظات.
class AyahReportWord {
  const AyahReportWord({
    required this.index,
    required this.text,
    required this.errors,
  });

  /// فهرس الكلمة داخل الآية (0-based) كما يرسله الباك إند.
  final int index;
  final String text;
  final List<LocatedRecitationError> errors;

  bool get hasError => errors.isNotEmpty;
}

/// توكن واحد في عرض الآية: كلمة بفهرسها، أو علامة وقف/سجدة
/// منفصلة تُعرض في موضعها بلا فهرس (قاعدة العدّ المشتركة في
/// quran_data.dart: ayahWordTokens).
class AyahDisplayToken {
  const AyahDisplayToken({required this.text, required this.wordIndex});

  final String text;

  /// فهرس الكلمة (0-based) إن كان التوكن كلمة، وإلا null للعلامات.
  final int? wordIndex;

  bool get isWord => wordIndex != null;
}

/// آية واحدة في التقرير: نصها من المصحف المحلي، كلماتها، وملحوظاتها.
class AyahErrorReport {
  const AyahErrorReport({
    required this.surah,
    required this.ayah,
    required this.text,
    required this.words,
    required this.errors,
    this.displayTokens = const [],
  });

  final int surah;
  final int ayah;

  /// نص الآية من QuranData المحلية (فارغ إن تعذّر جلبه).
  final String text;

  /// كلمات الآية فقط، بفهارس الباك إند (بلا علامات الوقف/السجدة).
  final List<AyahReportWord> words;

  /// كل توكنات العرض بترتيبها، علامات الوقف/السجدة في مواضعها
  /// حتى لا تختفي من نص الآية المعروض رغم أنها ليست كلمات.
  final List<AyahDisplayToken> displayTokens;

  /// كل ملحوظات الآية، بما فيها غير المربوطة بكلمة بعينها.
  final List<LocatedRecitationError> errors;

  bool get hasErrors => errors.isNotEmpty;
  int get cleanWordCount => words.where((w) => !w.hasError).length;
}

/// مجموعة ملحوظات من نوع خطأ واحد (كود الباك إند نفسه).
class RecitationErrorGroup {
  const RecitationErrorGroup({required this.code, required this.errors});

  /// كود النوع كما أرسله الباك إند (حقل `type`).
  final String code;
  final List<LocatedRecitationError> errors;

  int get count => errors.length;

  /// نوع معروف من أكواد التجويد القائمة، أو null لكود جديد.
  TajweedErrorType? get type => errors.first.type;

  String get labelAr => errors.first.typeLabelAr;

  String labelFor(AppLanguage language) => errors.first.typeLabelFor(language);

  String? get lessonId => errors.first.lessonId;
}

/// تقرير أخطاء تسميع غني جاهز للعرض: آيات بكلمات مميزة، وملحوظات
/// مربوطة بدروسها، وملخص إيجابي، ووسم تجريبي عند الحاجة.
class TasmeeErrorReport {
  const TasmeeErrorReport({
    required this.surah,
    required this.ayahs,
    required this.isExperimental,
    this.isDemo = false,
    this.experimentalLabelAr,
    this.warnings = const [],
    this.modelName = '',
    this.unlocatedErrors = const [],
  });

  /// يبني التقرير الغني من تقرير التحليل الخام ونصوص المصحف المحلية.
  ///
  /// [ayahStart]/[ayahEnd] نطاق التسميع إن عُرف (من طلب التحليل)؛
  /// بدونهما تُعرض الآيات التي عليها ملحوظات فقط. كلمة الخطأ تُربط
  /// بفهرسها داخل كلمات الآية، وفهرس خارج النطاق يبقى ملحوظة على
  /// الآية كلها بلا تمييز كلمة خاطئة.
  factory TasmeeErrorReport.fromAnalysis({
    required AnalysisReport report,
    required int surah,
    required QuranData quran,
    int? ayahStart,
    int? ayahEnd,
  }) {
    // تجميع الأخطاء بآيتها مرة واحدة بدل مسحها لكل آية. ملحوظة
    // بسورة مختلفة عن سورة التسميع (بيانات شاذة؛ الباك إند يمنعها)
    // لا تُربط بنص هذه السورة أبدًا، لكنها تبقى ظاهرة في القائمة
    // بموضعها المعلن بدل أن تختفي بصمت.
    final errorsByAyah = <int, List<RecitationErrorReport>>{};
    final otherSurahErrors = <LocatedRecitationError>[];
    for (final error in report.errors) {
      if (error.surah != null && error.surah != surah) {
        otherSurahErrors.add(
          LocatedRecitationError(
            source: error,
            surah: error.surah!,
            wordText: null,
            locatedWordIndex: null,
          ),
        );
      } else {
        errorsByAyah.putIfAbsent(error.ayah, () => []).add(error);
      }
    }
    // النطاق المطلوب محصور بآيات السورة الفعلية وبأطول سورة
    // (286) كحد أقصى، فلا يبني نطاق شاذ آلاف البطاقات الفارغة
    // ولا يعلّق الواجهة. آيات الأخطاء نفسها تبقى كما أرسلها
    // الباك إند حتى لا تختفي ملحوظة بصمت.
    final verseCount = surah >= 1 && surah <= quran.surahs.length
        ? quran.surah(surah).verses.length
        : 286;
    final ayahNumbers = <int>{
      if (ayahStart != null && ayahEnd != null && ayahEnd >= ayahStart)
        for (
          var a = ayahStart < 1 ? 1 : ayahStart;
          a <= ayahEnd && a <= verseCount && a < ayahStart + 286;
          a++
        )
          a,
      ...errorsByAyah.keys,
    }.toList()..sort();
    final experimental =
        report.isExperimental || report.errors.any((e) => e.isExperimental);
    return TasmeeErrorReport(
      surah: surah,
      ayahs: [
        for (final ayah in ayahNumbers)
          _buildAyah(
            surah: surah,
            ayah: ayah,
            text: _ayahText(quran, surah, ayah),
            rawErrors: errorsByAyah[ayah] ?? const [],
          ),
      ],
      isExperimental: experimental,
      experimentalLabelAr: experimental
          ? (report.experimentalLabelAr ??
                'نتيجة تجريبية من نموذج وهمي للاختبار — ليست تصحيحًا '
                    'حقيقيًا لتلاوتك.')
          : null,
      warnings: [
        for (final warning in report.warnings.take(20))
          if (_displayWarning(warning).isNotEmpty) _displayWarning(warning),
      ],
      modelName: report.modelName,
      unlocatedErrors: otherSurahErrors,
    );
  }

  /// بيانات وهمية للمعاينة عند غياب تقرير حقيقي: ملحوظتان مثاليتان
  /// بأكواد تجويد قائمة على آية من المصحف المحلي، موسومة تجريبية في
  /// البيانات نفسها حتى لا تُعرض كتصحيح لتلاوة أحد.
  factory TasmeeErrorReport.demo({
    required QuranData quran,
    int surah = 1,
    int ayah = 2,
  }) {
    // موضع معاينة خارج المصحف المحلي يرجع للفاتحة بدل تقرير
    // بآية مستحيلة أو انهيار في الواجهة.
    if (_ayahText(quran, surah, ayah).isEmpty) {
      surah = 1;
      ayah = 2;
    }
    final text = _ayahText(quran, surah, ayah);
    final wordCount = _splitWords(text).length;
    int? at(int index) => index < wordCount ? index : null;
    RecitationErrorReport sample(
      TajweedErrorType type,
      int? wordIndex,
      String severity,
    ) => RecitationErrorReport(
      ayah: ayah,
      type: type.code,
      severity: severity,
      messageAr:
          'مثال تجريبي لعرض شكل التقرير فقط — ليست ملحوظة على تلاوتك. '
          'في التقرير الحقيقي يظهر هنا شرح النموذج لموضع «${type.labelAr}».',
      messageEn: 'Demo sample only — not a correction of your recitation.',
      messageId: 'Contoh demo saja — bukan koreksi atas bacaan Anda.',
      wordIndex: wordIndex,
      isFake: true,
      surah: surah,
      // المعاينة آية واحدة، ففهرس النطاق هو فهرس الآية نفسه.
      wordIndexInRange: wordIndex,
    );
    return TasmeeErrorReport.fromAnalysis(
      report: AnalysisReport(
        modelName: 'demo',
        isFake: true,
        errors: [
          sample(TajweedErrorType.maddTabii, at(1), 'low'),
          sample(TajweedErrorType.nunIkhfa, at(3), 'medium'),
        ],
        warnings: const [],
      ),
      surah: surah,
      quran: quran,
      ayahStart: ayah,
      ayahEnd: ayah,
    )._asDemo();
  }

  final int surah;
  final List<AyahErrorReport> ayahs;

  /// نتيجة نموذج وهمي/تجريبي: الواجهة ملزمة بوسم واضح.
  final bool isExperimental;

  /// بيانات معاينة مولّدة محليًا (لا تقرير تحليل أصلًا).
  final bool isDemo;

  /// نص الوسم التجريبي الجاهز من الباك إند إن وجد.
  final String? experimentalLabelAr;
  final List<String> warnings;
  final String modelName;

  /// ملحوظات لم تُربط بنص آية معروضة (سورة مختلفة عن التسميع):
  /// تظهر في القائمة بموضعها المعلن، بلا إبراز كلمة في نص خاطئ.
  final List<LocatedRecitationError> unlocatedErrors;

  TasmeeErrorReport _asDemo() => TasmeeErrorReport(
    surah: surah,
    ayahs: ayahs,
    isExperimental: true,
    isDemo: true,
    experimentalLabelAr:
        'بيانات تجريبية للمعاينة فقط — ليست تصحيحًا لتلاوتك، '
        'وسيظهر تقريرك الحقيقي هنا بعد التحليل.',
    warnings: warnings,
    modelName: modelName,
    unlocatedErrors: unlocatedErrors,
  );

  List<LocatedRecitationError> get errors => [
    for (final ayah in ayahs) ...ayah.errors,
    ...unlocatedErrors,
  ];

  /// الملحوظات مجمعة حسب نوع الخطأ، بترتيب أول ظهور للنوع، وداخل
  /// كل مجموعة بترتيب ورودها. أكواد غير معروفة تتجمع بكودها الخام
  /// تحت تسمية عامة رحيمة، فلا تختلط بأنواع معروفة ولا تُخترع لها
  /// أسماء أحكام.
  List<RecitationErrorGroup> get groupsByType {
    final byCode = <String, List<LocatedRecitationError>>{};
    for (final error in errors) {
      byCode.putIfAbsent(error.code, () => []).add(error);
    }
    return [
      for (final entry in byCode.entries)
        RecitationErrorGroup(code: entry.key, errors: entry.value),
    ];
  }

  bool get hasErrors => errors.isNotEmpty;
  int get errorCount => errors.length;
  int get totalWordCount =>
      ayahs.fold(0, (sum, ayah) => sum + ayah.words.length);
  int get cleanWordCount =>
      ayahs.fold(0, (sum, ayah) => sum + ayah.cleanWordCount);

  /// أكواد/أنواع الملحوظات المميزة، بترتيب أول ظهور.
  List<String> get distinctTypeLabelsAr =>
      distinctTypeLabelsFor(AppLanguage.ar);

  List<String> distinctTypeLabelsFor(AppLanguage language) {
    final seen = <String>{};
    return [
      for (final error in errors)
        if (seen.add(error.typeLabelAr)) error.typeLabelFor(language),
    ];
  }

  String? experimentalLabelFor(AppLanguage language) =>
      experimentalLabelAr?.tr(language);

  /// ملخص إيجابي رحيم يبدأ بما أُنجز، لا بما أُخطئ فيه.
  String get summaryAr => summaryFor(AppLanguage.ar);

  String summaryFor(AppLanguage language) {
    if (!hasErrors) {
      final text = isExperimental
          ? 'أتممت التسميع. لم يرصد هذا التحليل التجريبي ملحوظات — '
                'والحكم الحقيقي على التلاوة يكون بالعرض على شيخ متقن.'
          : 'أحسنت، أتممت التسميع ولم يرصد التحليل ملحوظات على هذه '
                'الآيات. واصل المراجعة، والعرض على شيخ متقن يزيدك إتقانًا.';
      return text.tr(language);
    }
    final clean = cleanWordCount;
    final cleanPart = clean > 0
        ? '{0} {1} بلا ملحوظات، و'.trf(language, [
            language.digits(clean),
            _wordNoun(clean).tr(language),
          ])
        : '';
    return 'أتممت التسميع، بارك الله فيك. {0}{1} {2} للمراجعة بهدوء في: {3}. كل ملحوظة خطوة نحو إتقان أجمل.'
        .trf(language, [
          cleanPart,
          language.digits(errorCount),
          _noteNoun(errorCount).tr(language),
          distinctTypeLabelsFor(language).join(language.listSeparator),
        ]);
  }

  static String _wordNoun(int count) => switch (count) {
    1 => 'كلمة',
    2 => 'كلمتان',
    >= 3 && <= 10 => 'كلمات',
    _ => 'كلمة',
  };

  static String _noteNoun(int count) => switch (count) {
    1 => 'ملحوظة',
    2 => 'ملحوظتان',
    >= 3 && <= 10 => 'ملحوظات',
    _ => 'ملحوظة',
  };

  static String _ayahText(QuranData quran, int surah, int ayah) {
    if (surah < 1 || surah > quran.surahs.length) return '';
    final verses = quran.surah(surah).verses;
    if (ayah < 1 || ayah > verses.length) return '';
    return verses[ayah - 1];
  }

  /// كلمات الآية بقاعدة العدّ المشتركة مع الباك إند (quran_data.dart):
  /// علامات الوقف/السجدة المنفصلة ليست كلمات ولا تأخذ فهرسًا.
  static List<String> _splitWords(String text) => ayahWordTokens(text);

  static AyahErrorReport _buildAyah({
    required int surah,
    required int ayah,
    required String text,
    required List<RecitationErrorReport> rawErrors,
  }) {
    final wordTexts = _splitWords(text);
    var nextWordIndex = 0;
    final displayTokens = [
      for (final token in ayahDisplayTokens(text))
        AyahDisplayToken(
          text: token,
          wordIndex: isAyahWordToken(token) ? nextWordIndex++ : null,
        ),
    ];
    // خطأ موسوم غير مؤكد الإسناد لا يُربط بكلمة أبدًا ولو حمل
    // فهرسًا (خادم قديم/شاذ): الملحوظة تبقى ظاهرة بلا إبراز كلمة
    // قد تكون خاطئة.
    int? locatedIndex(RecitationErrorReport raw) =>
        raw.alignmentUncertain != true &&
            raw.wordIndex != null &&
            raw.wordIndex! >= 0 &&
            raw.wordIndex! < wordTexts.length
        ? raw.wordIndex
        : null;
    final located = [
      for (final raw in rawErrors)
        LocatedRecitationError(
          source: raw,
          surah: surah,
          wordText: locatedIndex(raw) == null
              ? null
              : wordTexts[locatedIndex(raw)!],
          locatedWordIndex: locatedIndex(raw),
        ),
    ];
    return AyahErrorReport(
      surah: surah,
      ayah: ayah,
      text: text,
      words: [
        for (var i = 0; i < wordTexts.length; i++)
          AyahReportWord(
            index: i,
            text: wordTexts[i],
            errors: [
              for (final error in located)
                if (error.locatedWordIndex == i) error,
            ],
          ),
      ],
      errors: located,
      displayTokens: displayTokens,
    );
  }
}

/// تنقية نص قادم من الخادم قبل عرضه: لا محارف تحكم/اتجاه خادعة،
/// وسقف طول حتى لا يغرق نص شاذ الواجهة.
String _cleanServerText(String text, {required int maxLength}) {
  final cleaned = text
      .replaceAll(
        RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\u202A-\u202E\u2066-\u2069]'),
        '',
      )
      .trim();
  return cleaned.runes.length <= maxLength
      ? cleaned
      : '${String.fromCharCodes(cleaned.runes.take(maxLength))}…';
}

/// تحذير خادم بصيغة العرض: إشعار الذكاء الاصطناعي الإلزامي يبقى
/// بنصه بلا بادئة آلية، وباقي التحذيرات المرمّزة آليًا
/// (`PREDICTED_PHONEMES:` فونيمات تلاوة المستخدم الخام،
/// `FAKE_RESULT:`، إسناد غير مؤكد تشرحه البطاقات أصلًا) لا
/// تُعرض نصًا تقنيًا للمستخدم. التحذير البشري العادي يمر كما هو.
String _displayWarning(String warning) {
  final cleaned = _cleanServerText(warning, maxLength: 500);
  for (final prefix in const ['AI_ADVISORY_AR:', 'AI_ADVISORY_EN:']) {
    if (cleaned.startsWith(prefix)) {
      return cleaned.substring(prefix.length).trim();
    }
  }
  if (RegExp(r'^[A-Z][A-Z0-9_]{2,}:').hasMatch(cleaned)) return '';
  return cleaned;
}

/// تنبيه ثابت أسفل كل تقرير: الذكاء الاصطناعي مساعد لا بديل عن شيخ.
const String kAiNotSheikhDisclaimerAr =
    'تنبيه: التصحيح بالذكاء الاصطناعي مساعد للمراجعة والتدرب، وليس '
    'بديلًا عن شيخ متقن تُعرض عليه التلاوة ويُتلقى عنه القرآن. '
    'قد يخطئ النموذج، فلا تعتمد عليه وحده في الحكم على قراءتك.';

/// رد فعل فتح درس تجويد من ملحوظة: [lessonId] من أكواد المشروع
/// القائمة، و[type] نوع الخطأ إن كان معروفًا. الواجهة المضيفة تقرر
/// التنقل (مثلًا TajweedPage(initialLessonId: lessonId)).
typedef OpenTajweedLessonCallback = void Function(
  String lessonId,
  TajweedErrorType? type,
);

/// ويدجت تقرير أخطاء التسميع: نص الآية مميزة كلماته ذات الملحوظات،
/// وقائمة ملحوظات رحيمة بزر درس لكل منها، وملخص إيجابي.
///
/// مرّر [report] الحقيقي، أو اتركه null مع [quran] لعرض بيانات
/// تجريبية موسومة بوضوح حتى يصل تقرير حقيقي. [tajweed] اختياري
/// لعرض عنوان الدرس بدل اسم الحكم على زر الدرس.
class ErrorReportView extends StatelessWidget {
  const ErrorReportView({
    super.key,
    this.report,
    this.quran,
    this.tajweed,
    this.demoSurah = 1,
    this.demoAyah = 2,
    this.onOpenLesson,
  });

  final TasmeeErrorReport? report;

  /// لازمة فقط لبناء المعاينة التجريبية عند غياب [report].
  final QuranData? quran;
  final TajweedData? tajweed;
  final int demoSurah;
  final int demoAyah;
  final OpenTajweedLessonCallback? onOpenLesson;

  @override
  Widget build(BuildContext context) {
    final effective =
        report ??
        (quran == null
            ? null
            : TasmeeErrorReport.demo(
                quran: quran!,
                surah: demoSurah,
                ayah: demoAyah,
              ));
    return Directionality(
      textDirection: context.language.textDirection,
      child: effective == null
          ? const _NoReportYet()
          : _ReportBody(
              report: effective,
              tajweed: tajweed,
              onOpenLesson: onOpenLesson,
            ),
    );
  }
}

class _NoReportYet extends StatelessWidget {
  const _NoReportYet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.hourglass_empty,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: DsSpacing.sm),
                Expanded(
                  child: Text(
                    'لا يوجد تقرير تحليل بعد. سمّع وسجّل، وسيظهر تقرير الملحوظات هنا بعد اكتمال التحليل.'
                        .tr(context.language),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: DsSpacing.md),
            const _Disclaimer(),
          ],
        ),
      ),
    );
  }
}

class _ReportBody extends StatelessWidget {
  const _ReportBody({
    required this.report,
    required this.tajweed,
    required this.onOpenLesson,
  });

  final TasmeeErrorReport report;
  final TajweedData? tajweed;
  final OpenTajweedLessonCallback? onOpenLesson;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (report.isExperimental) ...[
          _ExperimentalBanner(report: report),
          const SizedBox(height: DsSpacing.md),
        ],
        Semantics(liveRegion: true, child: _SummaryCard(report: report)),
        for (final ayah in report.ayahs) ...[
          const SizedBox(height: DsSpacing.md),
          _AyahCard(ayah: ayah),
        ],
        const SizedBox(height: DsSpacing.lg),
        Semantics(
          header: true,
          child: Text(
            report.hasErrors
                ? 'ملحوظات للمراجعة'.tr(context.language)
                : 'النتيجة'.tr(context.language),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(height: DsSpacing.sm),
        if (!report.hasErrors)
          const _NoErrorsCard()
        else ...[
          // رسالة رحيمة صريحة: ملحوظات مساعدة قد تخطئ، لا حكم نهائي
          // ولا ادعاء دقة — المراجعة بهدوء واحدة واحدة.
          Text(
            'راجعها واحدة واحدة بهدوء؛ هذه ملحوظات مساعدة من التحليل قد تصيب وقد تخطئ، وليست حكمًا نهائيًا على تلاوتك.'
                .tr(context.language),
            style: theme.textTheme.bodyMedium?.copyWith(
              height: 1.6,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: DsSpacing.md),
          // مجمعة حسب نوع الخطأ حتى تُراجع كل قاعدة معًا.
          for (final group in report.groupsByType) ...[
            _ErrorGroupHeader(group: group),
            const SizedBox(height: DsSpacing.sm),
            for (final error in group.errors) ...[
              _ErrorCard(
                error: error,
                lessonTitle: _lessonTitle(error, context.language),
                onOpenLesson: onOpenLesson,
              ),
              const SizedBox(height: DsSpacing.sm),
            ],
            const SizedBox(height: DsSpacing.xs),
          ],
        ],
        if (report.warnings.isNotEmpty) ...[
          const SizedBox(height: DsSpacing.xs),
          for (final warning in report.warnings)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Text(warning)),
                ],
              ),
            ),
        ],
        const SizedBox(height: DsSpacing.sm),
        const _Disclaimer(),
      ],
    );
  }

  String? _lessonTitle(LocatedRecitationError error, AppLanguage language) {
    final lessonId = error.lessonId;
    if (lessonId == null) return null;
    // Lesson titles are Arabic lesson content and stay in Arabic; the
    // fallback rule name is interface text and localizes.
    return tajweed?.lessonById(lessonId)?.title ?? error.typeLabelFor(language);
  }
}

class _ExperimentalBanner extends StatelessWidget {
  const _ExperimentalBanner({required this.report});

  final TasmeeErrorReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label =
        report.experimentalLabelFor(context.language) ??
        'نتيجة تجريبية من نموذج وهمي للاختبار — ليست تصحيحًا حقيقيًا لتلاوتك.'
            .tr(context.language);
    return Card(
      color: theme.colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.science_outlined,
              color: theme.colorScheme.onTertiaryContainer,
            ),
            const SizedBox(width: DsSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    report.isDemo
                        ? 'بيانات تجريبية للمعاينة'.tr(context.language)
                        : 'نتيجة تجريبية'.tr(context.language),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            Chip(
              avatar: const Icon(Icons.science_outlined, size: 16),
              label: Text('تجريبي'.tr(context.language)),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.report});

  final TasmeeErrorReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  report.hasErrors
                      ? Icons.favorite_outline
                      : Icons.check_circle_outline,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
                const SizedBox(width: DsSpacing.sm),
                Expanded(
                  child: Text(
                    report.summaryFor(context.language),
                    style: theme.textTheme.bodyLarge?.copyWith(
                      height: 1.6,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            if (report.totalWordCount > 0) ...[
              const SizedBox(height: DsSpacing.md),
              Wrap(
                spacing: DsSpacing.sm,
                runSpacing: DsSpacing.sm,
                children: [
                  Chip(
                    avatar: const Icon(Icons.check, size: 16),
                    label: Text(
                      '{0} كلمة بلا ملحوظات'.trf(context.language, [
                        context.digits(report.cleanWordCount),
                      ]),
                    ),
                  ),
                  Chip(
                    avatar: const Icon(Icons.flag_outlined, size: 16),
                    label: Text(
                      '{0} ملحوظة للمراجعة'.trf(context.language, [
                        context.digits(report.errorCount),
                      ]),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AyahCard extends StatelessWidget {
  const _AyahCard({required this.ayah});

  final AyahErrorReport ayah;

  /// توكنات العرض، أو الكلمات وحدها لتقرير بُني يدويًا بلا توكنات.
  List<AyahDisplayToken> get _tokens => ayah.displayTokens.isNotEmpty
      ? ayah.displayTokens
      : [
          for (final word in ayah.words)
            AyahDisplayToken(text: word.text, wordIndex: word.index),
        ];

  TextSpan _tokenSpan(
    BuildContext context,
    AyahDisplayToken token,
    TextStyle baseStyle,
    TextStyle errorStyle,
  ) {
    // فهرس شاذ (تقرير مبني يدويًا/بيانات تالفة) لا ينهار به
    // العرض ولا يُنسب لغير كلمته: يُعرض التوكن بلا تمييز،
    // والبحث بفهرس الكلمة المعلن لا بموضعها في القائمة.
    final word = token.wordIndex == null
        ? null
        : ayah.words.where((w) => w.index == token.wordIndex).firstOrNull;
    return TextSpan(
      text: token.text,
      style: (word?.hasError ?? false) ? errorStyle : baseStyle,
      semanticsLabel: (word?.hasError ?? false)
          ? '{0}، عليها ملحوظة: {1}'.trf(context.language, [
              word!.text,
              word.errors
                  .map((e) => e.typeLabelFor(context.language))
                  .join(context.language.listSeparator),
            ])
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseStyle = TextStyle(
      fontFamily: quranFontFamily,
      fontSize: 24,
      height: 1.9,
      color: theme.colorScheme.onSurface,
    );
    // التمييز لا يعتمد على اللون وحده: تسطير مموّج + خط عريض + خلفية،
    // ووسم دلالي لقارئ الشاشة، ودليل مكتوب أسفل الآية.
    final errorStyle = baseStyle.copyWith(
      color: theme.colorScheme.error,
      fontWeight: FontWeight.w800,
      backgroundColor: theme.colorScheme.errorContainer.withValues(alpha: 0.55),
      decoration: TextDecoration.underline,
      decorationStyle: TextDecorationStyle.wavy,
      decorationColor: theme.colorScheme.error,
      decorationThickness: 2,
    );
    final tokens = _tokens;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'الآية {0}'.trf(context.language, [context.digits(ayah.ayah)]),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: DsSpacing.sm),
            if (ayah.words.isEmpty)
              Text(
                'تعذّر عرض نص الآية من بيانات المصحف المحلية.'.tr(
                  context.language,
                ),
                style: theme.textTheme.bodyMedium,
              )
            else
              // العرض بتوكنات الآية كلها: علامات الوقف/السجدة تظهر
              // في مواضعها بلا تظليل ولا فهرس، والكلمات وحدها
              // تحمل ملحوظاتها بفهرس الباك إند.
              Text.rich(
                TextSpan(
                  children: [
                    for (var i = 0; i < tokens.length; i++) ...[
                      if (i > 0) const TextSpan(text: ' '),
                      _tokenSpan(context, tokens[i], baseStyle, errorStyle),
                    ],
                  ],
                ),
                textDirection: TextDirection.rtl,
              ),
            if (ayah.hasErrors) ...[
              const SizedBox(height: DsSpacing.sm),
              Row(
                children: [
                  Icon(
                    Icons.flag_outlined,
                    size: 16,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'الكلمات المسطّرة بخط مموّج عليها ملحوظة للمراجعة في القائمة أسفل.'
                          .tr(context.language),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NoErrorsCard extends StatelessWidget {
  const _NoErrorsCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(DsSpacing.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.check_circle,
              color: theme.colorScheme.primary,
              size: 28,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'لا ملحوظات في هذا التقرير. أحسنت، وواصل التسميع والمراجعة؛ فالإتقان يثبت بالتكرار والعرض على شيخ متقن.'
                    .tr(context.language),
                style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// عنوان مجموعة نوع واحد: اسم الحكم وعدد ملحوظاته (أيقونة ونص،
/// لا لون وحده).
class _ErrorGroupHeader extends StatelessWidget {
  const _ErrorGroupHeader({required this.group});

  final RecitationErrorGroup group;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Row(
        children: [
          Icon(
            Icons.category_outlined,
            size: 20,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              group.labelFor(context.language),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          Chip(
            label: Text(
              '{0} ملحوظة للمراجعة'.trf(context.language, [
                context.digits(group.count),
              ]),
            ),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({
    required this.error,
    required this.lessonTitle,
    required this.onOpenLesson,
  });

  final LocatedRecitationError error;
  final String? lessonTitle;
  final OpenTajweedLessonCallback? onOpenLesson;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lessonId = error.lessonId;
    final severityColor = switch (error.severity) {
      RecitationSeverity.low => theme.colorScheme.primary,
      RecitationSeverity.medium => theme.colorScheme.tertiary,
      RecitationSeverity.high => theme.colorScheme.error,
      RecitationSeverity.unknown => theme.colorScheme.onSurfaceVariant,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(error.severity.icon, color: severityColor, size: 22),
                const SizedBox(width: DsSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        error.typeLabelFor(context.language),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        error.locationFor(context.language),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: DsSpacing.sm),
            // الشريحة في سطرها حتى لا تفيض البطاقة عند تكبير الخط
            // أو ضيق الشاشة؛ أيقونة ونص، لا لون وحده.
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Chip(
                avatar: Icon(error.severity.icon, size: 16),
                label: Text(error.severity.labelFor(context.language)),
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(height: DsSpacing.sm),
            Text(
              error.explanationFor(context.language),
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
            ),
            if (!error.hasHighlightedWord) ...[
              const SizedBox(height: 6),
              // بلا موضع كلمة مؤكد: لا إبراز مخترع، دعوة لمراجعة
              // الآية كلها بهدوء.
              Text(
                'لم يحدد التحليل كلمة بعينها هنا، فراجع الآية كلها بهدوء واستمع لقراءة متقنة.'
                    .tr(context.language),
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.6,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (lessonId != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: onOpenLesson == null
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.menu_book_outlined,
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'الدرس المناسب: {0}'.trf(context.language, [
                                lessonTitle ??
                                    error.typeLabelFor(context.language),
                              ]),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      )
                    : FilledButton.tonalIcon(
                        onPressed: () => onOpenLesson!(lessonId, error.type),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                        icon: const Icon(Icons.menu_book_outlined),
                        label: Text(
                          'درس: {0}'.trf(context.language, [
                            lessonTitle ?? error.typeLabelFor(context.language),
                          ]),
                        ),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Disclaimer extends StatelessWidget {
  const _Disclaimer();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.person_outline,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            kAiNotSheikhDisclaimerAr.tr(context.language),
            style: theme.textTheme.bodySmall?.copyWith(
              height: 1.6,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
